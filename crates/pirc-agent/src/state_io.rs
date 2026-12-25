//! Private state writes through the node, while subprocesses see read-only state.
use base64::Engine;
use pirc_protocol::InferenceConfig;
use serde_json::json;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::sync::OnceLock;
use std::time::Duration;
static CONFIG: OnceLock<InferenceConfig> = OnceLock::new();

/// Largest serialized `session_append` payload the node persistence channel
/// accepts (6 MiB); its base64 request body must also fit the transport frame.
const MAX_SESSION_APPEND_PAYLOAD_BYTES: usize = 6 * 1024 * 1024;

/// The preflight refusal for a record too large for the node persistence
/// channel. It is produced before any I/O, so it is a proven rejection.
pub const SESSION_RECORD_TOO_LARGE: &str =
    "Session record is too large: it exceeds the 6 MiB write limit";

/// Whether `error` is the proven preflight size refusal.
pub fn is_record_too_large(error: &str) -> bool {
    error == SESSION_RECORD_TOO_LARGE
}
pub fn config() -> Option<&'static InferenceConfig> {
    CONFIG.get()
}
pub fn configure(config: Option<InferenceConfig>) -> Result<(), String> {
    if let Some(c) = config {
        if c.socket_path.is_empty() || c.token.is_empty() {
            return Err("Invalid persistence transport".into());
        }
        CONFIG
            .set(c)
            .map_err(|_| "Persistence already configured")?;
    }
    Ok(())
}
fn request(op: &str, path: &Path, to: Option<&Path>, data: &[u8]) -> io::Result<()> {
    exchange(op, path, to, data).map(|_| ())
}
fn request_body(op: &str, path: &Path, to: Option<&Path>, data: &[u8]) -> io::Result<Vec<u8>> {
    serde_json::to_vec(
        &json!({"op":op,"path":path,"to":to,"data":base64::engine::general_purpose::STANDARD.encode(data)}),
    )
    .map_err(Into::into)
}

fn exchange(
    op: &str,
    path: &Path,
    to: Option<&Path>,
    data: &[u8],
) -> io::Result<serde_json::Value> {
    let body = request_body(op, path, to, data)?;
    exchange_body(&body)
}

fn exchange_body(body: &[u8]) -> io::Result<serde_json::Value> {
    let config = CONFIG
        .get()
        .ok_or_else(|| io::Error::other("Persistence unavailable"))?;
    let address = pirc_protocol::SocketPath::new(Path::new(&config.socket_path))?;
    let mut stream = UnixStream::connect(&address.path)?;
    drop(address);
    stream.set_read_timeout(Some(Duration::from_secs(15)))?;
    stream.set_write_timeout(Some(Duration::from_secs(15)))?;
    write!(
        stream,
        "POST /persistence HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer {}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        config.token,
        body.len()
    )?;
    stream.write_all(body)?;
    let mut response = Vec::new();
    stream.take(64 * 1024).read_to_end(&mut response)?;
    let body = response
        .windows(4)
        .position(|p| p == b"\r\n\r\n")
        .map(|i| &response[i + 4..])
        .ok_or_else(|| io::Error::other("persistence_response_unknown"))?;
    let value: serde_json::Value = serde_json::from_slice(body)
        .map_err(|_| io::Error::other("persistence_response_unknown"))?;
    if !response.starts_with(b"HTTP/1.1 200 ") {
        return Err(io::Error::other(
            value
                .get("error")
                .and_then(serde_json::Value::as_str)
                .unwrap_or("persistence_refused"),
        ));
    }
    Ok(value)
}

fn record_too_large() -> io::Error {
    io::Error::new(io::ErrorKind::InvalidInput, SESSION_RECORD_TOO_LARGE)
}
pub fn create_dir_all(path: &Path) -> io::Result<()> {
    if CONFIG.get().is_some() {
        if path.is_dir() {
            return Ok(());
        }
        request("mkdir", path, None, &[])
    } else {
        fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(path)
    }
}
pub fn create_dir(path: &Path) -> io::Result<()> {
    if CONFIG.get().is_some() {
        if path.exists() {
            return Err(io::ErrorKind::AlreadyExists.into());
        }
        request("mkdir_new", path, None, &[])
    } else {
        fs::DirBuilder::new().mode(0o700).create(path)
    }
}
pub fn write(path: &Path, data: &[u8]) -> io::Result<()> {
    write_mode(path, data, "write")
}
pub fn append(path: &Path, data: &[u8]) -> io::Result<()> {
    write_mode(path, data, "append")
}
fn write_mode(path: &Path, data: &[u8], op: &str) -> io::Result<()> {
    if CONFIG.get().is_some() {
        if data.is_empty() {
            return request(op, path, None, data);
        }
        for (i, chunk) in data.chunks(256 * 1024).enumerate() {
            request(if i == 0 { op } else { "append" }, path, None, chunk)?;
        }
        Ok(())
    } else {
        let mut options = OpenOptions::new();
        options.write(true).create(true).mode(0o600);
        if op == "append" {
            options.append(true);
        } else {
            options.truncate(true);
        }
        options.open(path)?.write_all(data)
    }
}
pub fn rename(from: &Path, to: &Path) -> io::Result<()> {
    if CONFIG.get().is_some() {
        request("rename", from, Some(to), &[])
    } else {
        fs::rename(from, to)
    }
}
pub fn remove_file(path: &Path) -> io::Result<()> {
    if CONFIG.get().is_some() {
        request("remove", path, None, &[])
    } else {
        fs::remove_file(path)
    }
}
pub enum Writer {
    Local(File),
    Remote(PathBuf),
}
pub fn create_new(path: &Path) -> io::Result<Writer> {
    if CONFIG.get().is_some() {
        request("create", path, None, &[])?;
        Ok(Writer::Remote(path.to_path_buf()))
    } else {
        OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(path)
            .map(Writer::Local)
    }
}
impl Writer {
    pub fn sync_all(&self) -> io::Result<()> {
        match self {
            Self::Local(f) => f.sync_all(),
            Self::Remote(_) => Ok(()),
        }
    }
}
impl Write for Writer {
    fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
        match self {
            Self::Local(f) => f.write(bytes),
            Self::Remote(p) => {
                append(p, bytes)?;
                Ok(bytes.len())
            }
        }
    }
    fn flush(&mut self) -> io::Result<()> {
        match self {
            Self::Local(f) => f.flush(),
            Self::Remote(_) => Ok(()),
        }
    }
}

/// Atomic session operations are validated and synchronized by the node, never by a tool.
pub fn session_open(path: &Path) -> io::Result<Vec<u8>> {
    for attempt in 0..3 {
        let reply = exchange(
            if attempt == 0 {
                "session_open"
            } else {
                "session_snapshot"
            },
            path,
            None,
            &[],
        )?;
        let raw = fs::read(path).or_else(|e| {
            if e.kind() == io::ErrorKind::NotFound {
                Ok(Vec::new())
            } else {
                Err(e)
            }
        })?;
        if reply.get("hash").and_then(serde_json::Value::as_str)
            == Some(&crate::journal::digest(&raw))
        {
            return Ok(raw);
        }
    }
    Err(io::Error::other("writer_busy"))
}
fn session_append_body(
    path: &Path,
    expected: &str,
    entry: &serde_json::Value,
) -> io::Result<Vec<u8>> {
    let data = serde_json::to_vec(&json!({"expected":expected,"entry":entry}))?;
    if data.len() > MAX_SESSION_APPEND_PAYLOAD_BYTES {
        return Err(record_too_large());
    }
    // The request body base64-encodes the decoded payload once more, so the
    // outer frame limit can be reached before the decoded limit.
    let body = request_body("session_append", path, None, &data)?;
    if body.len() > pirc_protocol::INFERENCE_REQUEST_MAX_BYTES {
        return Err(record_too_large());
    }
    Ok(body)
}

pub fn session_append(path: &Path, expected: &str, entry: &serde_json::Value) -> io::Result<()> {
    let body = session_append_body(path, expected, entry)?;
    exchange_body(&body).map(|_| ())
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{Value, json};

    fn image_entry(data_chars: usize) -> Value {
        json!({
            "type": "message",
            "message": {
                "role": "user",
                "content": [
                    {"type": "text", "text": "look"},
                    {"type": "image", "data": "A".repeat(data_chars), "mimeType": "image/png"}
                ],
                "timestamp": 1
            },
            "id": "abcd",
            "parentId": "head",
            "timestamp": 1
        })
    }

    fn expected() -> String {
        "0".repeat(64)
    }

    #[test]
    fn session_append_refuses_serialized_payloads_over_the_record_limit() {
        let path = std::path::Path::new("/session/session.jsonl");
        let expected = expected();
        let empty = image_entry(0);
        let overhead = serde_json::to_vec(&json!({"expected":expected.as_str(),"entry":empty}))
            .unwrap()
            .len();
        let data_chars = MAX_SESSION_APPEND_PAYLOAD_BYTES - overhead;
        let at_inner_limit = image_entry(data_chars);
        let inner =
            serde_json::to_vec(&json!({"expected":expected.as_str(),"entry":at_inner_limit}))
                .unwrap();
        assert_eq!(inner.len(), MAX_SESSION_APPEND_PAYLOAD_BYTES);

        // The decoded payload fits the 6 MiB limit, but its base64 outer frame
        // does not fit the transport's 8 MiB body limit.
        let outer = request_body("session_append", path, None, &inner).unwrap();
        assert!(outer.len() > pirc_protocol::INFERENCE_REQUEST_MAX_BYTES);
        let error = session_append_body(path, &expected, &at_inner_limit).unwrap_err();
        assert_eq!(error.to_string(), SESSION_RECORD_TOO_LARGE);
        assert!(is_record_too_large(&error.to_string()));

        let over = image_entry(data_chars + 1);
        let error = session_append_body(path, &expected, &over).unwrap_err();
        assert_eq!(error.to_string(), SESSION_RECORD_TOO_LARGE);

        let under = image_entry(data_chars - 600);
        let body = session_append_body(path, &expected, &under).unwrap();
        assert!(body.len() <= pirc_protocol::INFERENCE_REQUEST_MAX_BYTES);
    }

    #[test]
    fn session_append_refuses_the_two_reported_image_messages() {
        use base64::Engine;
        let path = std::path::Path::new("/session/session.jsonl");
        let expected = expected();
        let encode =
            |bytes: usize| base64::engine::general_purpose::STANDARD.encode(vec![0u8; bytes]);
        for sizes in [vec![5_000_000], vec![700_000; 7]] {
            let parts: Vec<Value> = sizes
                .iter()
                .map(|size| json!({"type":"image","data":encode(*size),"mimeType":"image/png"}))
                .collect();
            let entry = json!({
                "type": "message",
                "message": {"role": "user", "content": parts, "timestamp": 1},
                "id": "abcd",
                "parentId": "head",
                "timestamp": 1
            });
            // No persistence configuration is present in this test process: the
            // refusal happens before any connection is attempted.
            let error = session_append(path, &expected, &entry).unwrap_err();
            assert_eq!(error.to_string(), SESSION_RECORD_TOO_LARGE);
        }
    }
}
