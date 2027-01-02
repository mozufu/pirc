//! `file.send`: an agent hands a file of its folder over (P91). The node
//! opens it the way the Files panel does and keeps a copy, so that what the
//! agent does to the file later changes nothing.
//!
//! - In Work the copy stays here as an upload of the conversation; the card in
//!   the conversation saves it (`GET …/uploads/:upload/content`).
//! - A pot's file goes to the Gateway with its message: `pot.file.send` is
//!   asked until the Gateway has fetched all of it, and the copy is removed.

use std::fs::{self, File, OpenOptions};
use std::io::{Read as _, Write as _};
use std::os::unix::fs::OpenOptionsExt as _;
use std::sync::Arc;
use std::time::Duration;

use serde_json::{Map, Value, json};
use sha2::{Digest as _, Sha256};

use super::process::Runner;
use crate::agent_gateway::{AgentAnswer, agent_error};
use crate::error::{ApiError, ApiResult};
use crate::services::Node;
use crate::store::{Store as _, UploadKind, UploadRow};
use crate::util::{hex, prefix_uuid, random_bytes};

/// Longest way of one file to the Gateway.
const GOES_FOR: Duration = Duration::from_secs(15 * 60);

/// What is told of the copy.
fn described(upload: &UploadRow, name: &str) -> Value {
    json!({
        "uploadId": upload.id,
        "name": name,
        "mimeType": upload.mime_type,
        "byteSize": upload.byte_size,
        "sha256": upload.sha256,
    })
}

/// A copy of the file `path` of the session's folder.
fn copy(node: &Node, session_id: &str, path: &str) -> ApiResult<(UploadRow, String)> {
    let session = node.db.lock().get_session(session_id)?;
    let user = session.owner_user.clone().unwrap_or_default();
    let (file, name) = crate::panels::outgoing::open_for(node, session_id, &user, path)?;
    let meta = file.metadata().map_err(|_| ApiError::internal())?;
    if !meta.is_file() {
        return Err(ApiError::bad_request("Not a file"));
    }
    let most = node.config.file_max_bytes;
    let too_large = || {
        ApiError::new(
            413,
            "file_too_large",
            format!("The file is over {} MiB", most / (1024 * 1024)),
        )
    };
    if meta.len() > most {
        return Err(too_large());
    }
    let uploads = &node.config.uploads_dir;
    crate::incoming::require_room(uploads, meta.len())?;
    let storage_name = format!("{}.bin", hex(&random_bytes::<24>()));
    let stored = uploads.join(&storage_name);
    let written = write_copy(file, &stored, most);
    let (byte_size, sha256, head) = match written {
        Ok(Some(written)) => written,
        Ok(None) => {
            let _ = fs::remove_file(&stored);
            return Err(too_large());
        }
        Err(error) => {
            let _ = fs::remove_file(&stored);
            return Err(crate::incoming::written(&error));
        }
    };
    // Pictures are told by what is in them, other files by their name.
    let mime_type =
        crate::app::sniff_image(&head).map_or_else(|| mime_of(&name).to_owned(), str::to_owned);
    let upload = UploadRow {
        id: prefix_uuid("upload"),
        owner_user: user,
        mime_type,
        byte_size: byte_size as i64,
        storage_name,
        sha256,
        kind: UploadKind::File,
        filename: Some(name.clone()),
        workspace_id: Some(session.workspace_id.clone()),
        session_id: Some(session.id.clone()),
    };
    let db = node.db.lock();
    if let Err(error) = db
        .require_session_available(&session.id)
        .and_then(|()| db.create_upload(&upload))
    {
        let _ = fs::remove_file(&stored);
        return Err(error);
    }
    Ok((upload, name))
}

/// The size of the copy as a picture, if it is one a conversation shows.
fn picture_size(node: &Node, upload: &UploadRow) -> Option<(u32, u32)> {
    if !upload.mime_type.starts_with("image/")
        || upload.byte_size > pirc_protocol::picture::SHOWN_MAX_BYTES as i64
    {
        return None;
    }
    let stored = node.config.uploads_dir.join(&upload.storage_name);
    pirc_protocol::picture::shown_size(&fs::read(stored).ok()?)
}

type Written = (u64, String, Vec<u8>);

/// The size, hash and first bytes of what was written; `None` over `most`
/// (the file grew meanwhile).
fn write_copy(file: File, to: &std::path::Path, most: u64) -> std::io::Result<Option<Written>> {
    let mut out = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(to)?;
    let mut from = file.take(most + 1);
    let mut hasher = Sha256::new();
    let mut head = Vec::new();
    let mut size = 0;
    let mut buffer = vec![0; 256 * 1024];
    loop {
        let read = match from.read(&mut buffer) {
            Ok(0) => break,
            Ok(read) => read,
            Err(error) if error.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(error) => return Err(error),
        };
        if size == 0 {
            head = buffer[..read.min(16)].to_vec();
        }
        size += read as u64;
        if size > most {
            return Ok(None);
        }
        hasher.update(&buffer[..read]);
        out.write_all(&buffer[..read])?;
    }
    out.sync_all()?;
    Ok(Some((size, hex(&hasher.finalize()), head)))
}

/// What a file is by its name; the card's icon and how another app opens it.
fn mime_of(name: &str) -> &'static str {
    let extension = name
        .rsplit_once('.')
        .map(|(_, extension)| extension.to_ascii_lowercase())
        .unwrap_or_default();
    match extension.as_str() {
        "pdf" => "application/pdf",
        "zip" => "application/zip",
        "gz" | "tgz" => "application/gzip",
        "json" => "application/json",
        "csv" => "text/csv",
        "md" | "markdown" => "text/markdown",
        "html" | "htm" => "text/html",
        "svg" => "image/svg+xml",
        "txt" | "log" => "text/plain",
        "docx" => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xlsx" => "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "pptx" => "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        "mp3" => "audio/mpeg",
        "wav" => "audio/wav",
        "mp4" => "video/mp4",
        _ => "application/octet-stream",
    }
}

/// Remove a copy that is at the Gateway now, or that nobody got.
fn forget(node: &Node, upload: &UploadRow) {
    let gone = node
        .db
        .lock()
        .execute("DELETE FROM uploads WHERE id=?1", [&upload.id]);
    if matches!(gone, Ok(1)) {
        let _ = fs::remove_file(node.config.uploads_dir.join(&upload.storage_name));
    }
}

fn refused(error: ApiError) -> AgentAnswer {
    agent_error(
        error.status,
        &error.code,
        &error.message,
        error.details.map(|details| *details),
    )
}

impl Runner {
    pub(super) async fn send_file(self: &Arc<Self>, args: Value) -> Result<Value, AgentAnswer> {
        let Value::Object(mut args) = args else {
            return Err(refused(ApiError::invalid_input()));
        };
        let path = match args.remove("path") {
            Some(Value::String(path)) if (1..=4096).contains(&path.len()) => path,
            _ => return Err(refused(ApiError::invalid_input())),
        };
        let pot = self.mode.pot;
        if !pot && !args.is_empty() {
            return Err(refused(ApiError::invalid_input()));
        }
        let node = self
            .node()
            .ok_or_else(|| refused(ApiError::runner_unavailable("Runner ended")))?;
        let (upload, name) = {
            let (node, session) = (node.clone(), self.session_id.clone());
            tokio::task::spawn_blocking(move || copy(&node, &session, &path))
                .await
                .unwrap_or_else(|_| Err(ApiError::internal()))
                .map_err(refused)?
        };
        let file = described(&upload, &name);
        if !pot {
            let mut file = file;
            if let Some((width, height)) = picture_size(&node, &upload) {
                file["width"] = width.into();
                file["height"] = height.into();
            }
            return Ok(json!({ "file": file }));
        }
        args.insert("file".into(), file);
        let sent = self.to_gateway(&node, args).await;
        forget(&node, &upload);
        let mut answer = sent?;
        // The copy is the Gateway's now, which shows it with the message.
        answer["file"] = json!({ "name": name, "byteSize": upload.byte_size });
        Ok(answer)
    }

    /// Ask the Gateway to fetch the file and post its message. It answers
    /// before the wait for an answer ends, and goes on when asked again.
    async fn to_gateway(
        &self,
        node: &Node,
        args: Map<String, Value>,
    ) -> Result<Value, AgentAnswer> {
        let until = tokio::time::Instant::now() + GOES_FOR;
        let args = Value::Object(args);
        loop {
            let answer = node
                .agent_gateway
                .request(&self.session_id, "pot.file.send", args.clone())
                .await;
            if !(200..300).contains(&answer.status) {
                return Err(answer);
            }
            let result = &answer.body["result"];
            if result["state"] != "fetching" {
                return Ok(result.clone());
            }
            // After a stop nothing is sent any more.
            if !self.alive() || self.lock().stopped_run.is_some() {
                return Err(refused(ApiError::conflict(
                    "Stopped; the file was not sent",
                )));
            }
            if tokio::time::Instant::now() >= until {
                return Err(agent_error(
                    504,
                    "gateway_timeout",
                    "The file took too long to reach the Gateway",
                    None,
                ));
            }
        }
    }
}

#[cfg(test)]
mod tests;
