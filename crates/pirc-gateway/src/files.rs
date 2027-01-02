//! Files of a conversation in Work, to and from its host (P91). They travel
//! in pieces of 1 MiB, so that neither this process nor the node link holds a
//! large one whole. The node keeps them (`crates/pirc-node/src/incoming.rs`,
//! `panels/outgoing.rs`) and decides what it takes and gives.
//!
//! - `POST /api/sessions/{id}/transfers` announces a file, `PUT
//!   …/transfers/{transfer}?offset=` sends the next piece, `DELETE` ends it.
//! - `GET /api/sessions/{id}/files/download?path=`, `GET
//!   …/uploads/{upload}/content` and `GET …/archives/{archive}/content` are
//!   downloads. They take `Range` with `If-Range`, so that a broken one goes
//!   on. Their type is always `application/octet-stream`, as an attachment:
//!   a browser never opens what an agent wrote as a page of this origin.
//! - `POST /api/sessions/{id}/archives` has the node make a zip of a folder.
//!
//! Announced as `features.largeFiles`. A node before the feature answers 409
//! `large_files_unsupported`.

use axum::extract::{Extension, Path, State};
use axum::http::{HeaderMap, Uri, header};
use axum::response::{IntoResponse, Response};
use axum::routing::{get, post, put};
use base64::{Engine as _, engine::general_purpose::STANDARD};
use pirc_protocol::{FILE_PIECE_BYTES, HttpMethod, NodeHttpRequest, NodeHttpResponse};
use serde_json::{Value, json};
use url::form_urlencoded;

use crate::app::{AppState, Claimed, ReqBody, forward, query_map};
use crate::auth::Identity;
use crate::error::{ApiError, ApiResult};
use crate::http::{Body, no_content};
use crate::routes::{Fail, Handled, node_url, status, urlencoding_component};

pub fn routes() -> axum::Router<AppState> {
    axum::Router::new()
        .route("/api/sessions/{id}/transfers", post(begin))
        .route(
            "/api/sessions/{id}/transfers/{transfer}",
            put(piece).delete(cancel),
        )
        .route("/api/sessions/{id}/files/download", get(file))
        .route(
            "/api/sessions/{id}/uploads/{upload_id}/content",
            get(upload),
        )
        .route("/api/sessions/{id}/archives", post(begin_archive))
        .route(
            "/api/sessions/{id}/archives/{archive}",
            get(archive).delete(end_archive),
        )
        .route("/api/sessions/{id}/archives/{archive}/content", get(zip))
}

/// An upload of the session on its host.
pub(crate) fn host_upload(
    app: &AppState,
    identity: Identity,
    session: &str,
    upload: &str,
) -> ApiResult<HostFile> {
    let rest = format!("/uploads/{}/content", segment(upload)?);
    HostFile::of(app, identity, session, rest, Vec::new())
}

/// The routes that take a piece of a file, whatever one request may upload.
pub fn takes_piece(path: &str) -> bool {
    if path.starts_with("/api/threads/") && path.contains("/files/") {
        return true;
    }
    (path.starts_with("/api/sessions/") && path.contains("/transfers/"))
        || (path.starts_with("/api/conversation-submissions/") && path.contains("/attachments/"))
}

/// Whether the path is one of a file to save, which a browser asks for itself.
pub fn saves(path: &str) -> bool {
    if path
        .strip_prefix("/api/threads/")
        .is_some_and(|rest| rest.contains("/files/") && rest.ends_with("/content"))
    {
        return true;
    }
    path.strip_prefix("/api/sessions/")
        .and_then(|rest| rest.split_once('/'))
        .is_some_and(|(_, rest)| {
            rest == "files/download"
                || ((rest.starts_with("uploads/") || rest.starts_with("archives/"))
                    && rest.ends_with("/content"))
        })
}

pub fn unsupported() -> ApiError {
    ApiError::new(
        409,
        "large_files_unsupported",
        "This host runs an older version of pirc, which cannot do this with files",
    )
}

/// Left free beside what is counted.
const MARGIN: u64 = 64 * 1024 * 1024;

/// Whether this Gateway's disk has room for `bytes` more in `dir`.
pub fn require_room(dir: &std::path::Path, bytes: u64) -> ApiResult<()> {
    let free = rustix::fs::statvfs(dir)
        .ok()
        .and_then(|space| space.f_bavail.checked_mul(space.f_frsize));
    if free.is_some_and(|free| free < bytes.saturating_add(MARGIN)) {
        return Err(ApiError::new(
            507,
            "gateway_no_space",
            "The disk of the Gateway has no room for the file",
        ));
    }
    Ok(())
}

fn segment(text: &str) -> ApiResult<&str> {
    if !text.is_empty()
        && text.len() <= 100
        && text
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
    {
        Ok(text)
    } else {
        Err(ApiError::invalid_input())
    }
}

fn answer(response: NodeHttpResponse) -> Handled {
    if crate::standalone_work::unknown_route(&response) {
        return Err(unsupported().into());
    }
    Ok(forward(response))
}

async fn relay(
    app: &AppState,
    identity: &Identity,
    claimed: &Claimed,
    method: HttpMethod,
    rest: &str,
    payload: Option<Value>,
) -> Handled {
    answer(
        app.relay(
            &claimed.node_id,
            identity,
            method,
            node_url(claimed, rest),
            payload,
        )
        .await?,
    )
}

async fn begin(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session): Path<String>,
    ReqBody(body): ReqBody,
) -> Handled {
    let claimed = app.claim(&identity, &session)?;
    app.require_writable(&claimed.session)?;
    let body: Value = body.parse()?;
    if body["byteSize"]
        .as_u64()
        .is_some_and(|size| size > app.config.file_max_bytes)
    {
        return Err(too_large(app.config.file_max_bytes).into());
    }
    relay(
        &app,
        &identity,
        &claimed,
        HttpMethod::Post,
        "/transfers",
        Some(body),
    )
    .await
}

pub fn too_large(max: u64) -> ApiError {
    ApiError::new(413, "file_too_large", "The file is larger than can be sent")
        .with_details(json!({ "maxBytes": max }))
}

/// The bytes of a piece, and where it starts.
pub fn piece_of(uri: &Uri, body: Body) -> ApiResult<(u64, axum::body::Bytes)> {
    let query = query_map(uri);
    let offset = match query.get("offset").map(Vec::as_slice) {
        Some([offset]) => offset.parse().map_err(|_| ApiError::invalid_input())?,
        _ => return Err(ApiError::invalid_input()),
    };
    let bytes = match body {
        Body::Raw { bytes, .. } => bytes,
        Body::None => axum::body::Bytes::new(),
        Body::Json(_) => return Err(ApiError::invalid_input()),
    };
    if bytes.len() > FILE_PIECE_BYTES {
        return Err(ApiError::payload_too_large());
    }
    Ok((offset, bytes))
}

async fn piece(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((session, transfer)): Path<(String, String)>,
    uri: Uri,
    ReqBody(body): ReqBody,
) -> Handled {
    let claimed = app.claim(&identity, &session)?;
    app.require_writable(&claimed.session)?;
    let (offset, bytes) = piece_of(&uri, body)?;
    let rest = format!("/transfers/{}?offset={offset}", segment(&transfer)?);
    answer(
        app.nodes
            .request(
                &claimed.node_id,
                NodeHttpRequest {
                    method: HttpMethod::Put,
                    url: node_url(&claimed, &rest),
                    user: identity.user.clone(),
                    payload: None,
                    body_base64: Some(STANDARD.encode(&bytes)),
                    content_type: Some("application/octet-stream".into()),
                },
            )
            .await?,
    )
}

async fn cancel(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((session, transfer)): Path<(String, String)>,
) -> Handled {
    let claimed = app.claim(&identity, &session)?;
    let rest = format!("/transfers/{}", segment(&transfer)?);
    relay(&app, &identity, &claimed, HttpMethod::Delete, &rest, None).await
}

async fn begin_archive(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session): Path<String>,
    ReqBody(body): ReqBody,
) -> Handled {
    let claimed = app.claim(&identity, &session)?;
    let body = Some(body.parse()?);
    relay(
        &app,
        &identity,
        &claimed,
        HttpMethod::Post,
        "/archives",
        body,
    )
    .await
}

async fn archive(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((session, archive)): Path<(String, String)>,
) -> Handled {
    let claimed = app.claim(&identity, &session)?;
    let rest = format!("/archives/{}", segment(&archive)?);
    relay(&app, &identity, &claimed, HttpMethod::Get, &rest, None).await
}

async fn end_archive(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((session, archive)): Path<(String, String)>,
) -> Handled {
    let claimed = app.claim(&identity, &session)?;
    let rest = format!("/archives/{}", segment(&archive)?);
    relay(&app, &identity, &claimed, HttpMethod::Delete, &rest, None).await
}

async fn file(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path(session): Path<String>,
    headers: HeaderMap,
    uri: Uri,
) -> Handled {
    let path = match query_map(&uri).get("path").map(Vec::as_slice) {
        Some([path]) if !path.is_empty() && path.len() <= 4096 => path.clone(),
        _ => return Err(ApiError::invalid_input().into()),
    };
    let query = vec![("path", path)];
    let source = HostFile::of(&app, identity, &session, "/files/download".into(), query)?;
    download(Source::Host(Box::new(source)), &headers).await
}

async fn upload(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((session, upload)): Path<(String, String)>,
    headers: HeaderMap,
) -> Handled {
    let source = host_upload(&app, identity, &session, &upload)?;
    download(Source::Host(Box::new(source)), &headers).await
}

async fn zip(
    State(app): State<AppState>,
    Extension(identity): Extension<Identity>,
    Path((session, archive)): Path<(String, String)>,
    headers: HeaderMap,
) -> Handled {
    let rest = format!("/archives/{}/content", segment(&archive)?);
    let source = HostFile::of(&app, identity, &session, rest, Vec::new())?;
    download(Source::Host(Box::new(source)), &headers).await
}

/// A file to save, read a piece at a time.
pub(crate) enum Source {
    Host(Box<HostFile>),
    Kept(Kept),
}

impl Source {
    async fn read(&self, offset: u64, version: Option<&str>) -> Result<Piece, Fail> {
        match self {
            Self::Host(file) => file.read(offset, version).await,
            Self::Kept(file) => Ok(file.read(offset).await?),
        }
    }
}

/// A file this Gateway keeps.
#[derive(Clone)]
pub(crate) struct Kept {
    pub path: std::path::PathBuf,
    pub name: String,
    pub size: u64,
    pub version: String,
}

impl Kept {
    async fn read(&self, offset: u64) -> ApiResult<Piece> {
        let file = self.clone();
        let bytes = tokio::task::spawn_blocking(move || piece_at(&file.path, offset))
            .await
            .map_err(|_| ApiError::internal())?
            .map_err(|_| ApiError::not_found("File not found"))?;
        Ok(Piece {
            name: self.name.clone(),
            size: self.size,
            version: self.version.clone(),
            bytes,
        })
    }
}

/// The piece of the file at `path` that starts at `offset`.
pub(crate) fn piece_at(path: &std::path::Path, offset: u64) -> std::io::Result<Vec<u8>> {
    use std::io::{Read as _, Seek as _, SeekFrom};
    let mut file = std::fs::File::open(path)?;
    file.seek(SeekFrom::Start(offset))?;
    let mut bytes = Vec::new();
    file.take(FILE_PIECE_BYTES as u64).read_to_end(&mut bytes)?;
    Ok(bytes)
}

/// A file on a node.
pub(crate) struct HostFile {
    app: AppState,
    identity: Identity,
    claimed: Claimed,
    rest: String,
    query: Vec<(&'static str, String)>,
}

pub(crate) struct Piece {
    pub name: String,
    pub size: u64,
    pub version: String,
    pub bytes: Vec<u8>,
}

impl HostFile {
    fn of(
        app: &AppState,
        identity: Identity,
        session: &str,
        rest: String,
        query: Vec<(&'static str, String)>,
    ) -> ApiResult<Self> {
        Ok(Self {
            claimed: app.claim(&identity, session)?,
            app: app.clone(),
            identity,
            rest,
            query,
        })
    }

    fn url(&self, offset: u64, version: Option<&str>) -> String {
        let mut query = form_urlencoded::Serializer::new(String::new());
        for (key, value) in &self.query {
            query.append_pair(key, value);
        }
        query.append_pair("offset", &offset.to_string());
        if let Some(version) = version {
            query.append_pair("version", version);
        }
        node_url(&self.claimed, &format!("{}?{}", self.rest, query.finish()))
    }

    pub(crate) async fn read(&self, offset: u64, version: Option<&str>) -> Result<Piece, Fail> {
        let response = self
            .app
            .relay(
                &self.claimed.node_id,
                &self.identity,
                HttpMethod::Get,
                self.url(offset, version),
                None,
            )
            .await?;
        if crate::standalone_work::unknown_route(&response) {
            return Err(unsupported().into());
        }
        if response.status >= 400 {
            return Err(Fail::Reply(Box::new(forward(response))));
        }
        let body = response.body.unwrap_or_default();
        let bytes = STANDARD
            .decode(body["dataBase64"].as_str().unwrap_or_default())
            .unwrap_or_default();
        match (body["size"].as_u64(), body["version"].as_str()) {
            (Some(size), Some(version))
                if version.bytes().all(|b| b.is_ascii_alphanumeric())
                    && (!bytes.is_empty() || offset >= size) =>
            {
                Ok(Piece {
                    name: body["name"].as_str().unwrap_or("file").to_owned(),
                    size,
                    version: version.to_owned(),
                    bytes,
                })
            }
            _ => Err(ApiError::new(
                502,
                "invalid_node_response",
                "The host answered with something else than the file",
            )
            .into()),
        }
    }
}

/// `bytes=<from>-` or `bytes=<from>-<to>`; any other range is not answered as
/// one.
fn range(headers: &HeaderMap) -> Option<(u64, Option<u64>)> {
    let (from, to) = headers
        .get(header::RANGE)?
        .to_str()
        .ok()?
        .strip_prefix("bytes=")?
        .split_once('-')?;
    let from = from.parse().ok()?;
    match to {
        "" => Some((from, None)),
        to => to.parse().ok().map(|to| (from, Some(to))),
    }
}

/// The name for the browser's save, with a plain one for those that read no
/// other.
fn disposition(name: &str) -> String {
    let plain: String = name
        .chars()
        .map(|c| match c {
            ' '..='~' if !matches!(c, '"' | '\\' | '%') => c,
            _ => '_',
        })
        .collect();
    let encoded = urlencoding_component(name)
        .replace('\'', "%27")
        .replace('(', "%28")
        .replace(')', "%29")
        .replace('*', "%2A");
    format!("attachment; filename=\"{plain}\"; filename*=UTF-8''{encoded}")
}

fn value(text: &str) -> ApiResult<header::HeaderValue> {
    header::HeaderValue::from_str(text).map_err(|_| ApiError::internal())
}

pub(crate) async fn download(source: Source, headers: &HeaderMap) -> Handled {
    let mut range = range(headers);
    let mut first = source.read(range.map_or(0, |(from, _)| from), None).await?;
    let etag = format!("\"{}\"", first.version);
    let same = headers
        .get(header::IF_RANGE)
        .is_none_or(|known| known.as_bytes() == etag.as_bytes());
    if !same {
        // It is another file now: all of it, from its start.
        if range.take().is_some_and(|(from, _)| from > 0) {
            first = source.read(0, Some(&first.version)).await?;
        }
    }
    let size = first.size;
    let (from, to) = match range {
        Some((from, to)) => (from, to.unwrap_or(u64::MAX).min(size.saturating_sub(1))),
        None => (0, size.saturating_sub(1)),
    };
    if range.is_some() && (from >= size || to < from) {
        let mut response = status(no_content(), 416);
        response
            .headers_mut()
            .insert(header::CONTENT_RANGE, value(&format!("bytes */{size}"))?);
        return Ok(response);
    }
    let length = if size == 0 { 0 } else { to - from + 1 };
    let disposition = value(&disposition(&first.name))?;
    let version = first.version;
    let stream = futures_util::stream::try_unfold(
        (source, version, first.bytes, from, length),
        |(source, version, mut next, at, left)| async move {
            if left == 0 {
                return Ok(None);
            }
            if next.is_empty() {
                // What breaks here breaks the connection: the client goes on
                // from what it has.
                next = source
                    .read(at, Some(&version))
                    .await
                    .map_err(|_| std::io::Error::other("the host did not send the rest"))?
                    .bytes;
            }
            next.truncate(usize::try_from(left).unwrap_or(usize::MAX));
            let sent = next.len() as u64;
            if sent == 0 {
                return Err(std::io::Error::other("the file ended early"));
            }
            Ok(Some((
                next,
                (source, version, Vec::new(), at + sent, left - sent),
            )))
        },
    );
    let mut response: Response = axum::body::Body::from_stream(stream).into_response();
    let out = response.headers_mut();
    out.insert(
        header::CONTENT_TYPE,
        header::HeaderValue::from_static("application/octet-stream"),
    );
    out.insert(
        header::X_CONTENT_TYPE_OPTIONS,
        header::HeaderValue::from_static("nosniff"),
    );
    out.insert(
        header::CACHE_CONTROL,
        header::HeaderValue::from_static("private, no-store"),
    );
    out.insert(
        header::ACCEPT_RANGES,
        header::HeaderValue::from_static("bytes"),
    );
    // A reverse proxy passes it on as it comes: otherwise it would ask for all
    // of it at once and keep it on its own disk.
    out.insert("x-accel-buffering", header::HeaderValue::from_static("no"));
    out.insert(header::CONTENT_DISPOSITION, disposition);
    out.insert(header::CONTENT_LENGTH, value(&length.to_string())?);
    out.insert(header::ETAG, value(&etag)?);
    if range.is_some() {
        out.insert(
            header::CONTENT_RANGE,
            value(&format!("bytes {from}-{to}/{size}"))?,
        );
        return Ok(status(response, 206));
    }
    Ok(response)
}

#[cfg(test)]
mod tests;
