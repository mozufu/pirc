//! The id of each API request (`X-Pirc-Request-Id`), and the line of each
//! request that failed.
//!
//! The id is the client's when it is a short lowercase word
//! ([`log::valid_request_id`]), else one the Gateway makes. It is on every
//! reply, on every line written while the request is handled, and on the
//! frames relayed to a node for it.

use std::sync::Arc;
use std::time::{Duration, Instant};

use axum::extract::{MatchedPath, Request};
use axum::http::{HeaderName, HeaderValue, Method, header};
use axum::middleware::Next;
use axum::response::{IntoResponse, Response};

use crate::error::{ApiError, ErrorCode};
use crate::log;

/// The id's header, on requests and replies.
pub static REQUEST_ID: HeaderName = HeaderName::from_static(log::REQUEST_ID_HEADER);

/// Failures of callers that did not sign in are logged once per status in
/// this time: anyone who reaches the port can cause them.
const ANONYMOUS_LOG_INTERVAL: Duration = Duration::from_secs(10);

/// The characters of an id the Gateway makes.
const ID_CHARS: &[u8] = b"abcdefghijklmnopqrstuvwxyz0123456789";

/// Put on a reply once its caller is authenticated.
#[derive(Clone, Copy)]
pub struct Authenticated;

fn new_id() -> String {
    crate::util::random_bytes::<12>()
        .iter()
        .map(|byte| char::from(ID_CHARS[usize::from(*byte) % ID_CHARS.len()]))
        .collect()
}

/// A method the line may name: any other is a text the caller chose.
fn method_name(method: &Method) -> &'static str {
    match method.as_str() {
        "GET" => "GET",
        "HEAD" => "HEAD",
        "POST" => "POST",
        "PUT" => "PUT",
        "PATCH" => "PATCH",
        "DELETE" => "DELETE",
        "OPTIONS" => "OPTIONS",
        _ => "other",
    }
}

/// What the failure line says of a request, taken before it is handled.
struct Asked {
    id: Arc<str>,
    method: &'static str,
    /// The matched route's pattern: never the path or the query.
    route: String,
    /// The session the path names, on a session's routes.
    session: Option<String>,
    started: Instant,
}

impl Asked {
    fn of(request: &Request) -> Self {
        let id = request
            .headers()
            .get(&REQUEST_ID)
            .and_then(|value| value.to_str().ok())
            .filter(|value| log::valid_request_id(value))
            .map_or_else(new_id, str::to_owned);
        let route = request
            .extensions()
            .get::<MatchedPath>()
            .map_or_else(|| "unmatched".to_owned(), |path| path.as_str().to_owned());
        let session = route
            .starts_with("/api/sessions/{id}")
            .then(|| request.uri().path().split('/').nth(3))
            .flatten()
            .map(str::to_owned);
        Self {
            id: id.into(),
            method: method_name(request.method()),
            route,
            session,
            started: Instant::now(),
        }
    }

    /// One line for a reply that failed; nothing for one that did not.
    fn report(&self, response: &Response) {
        let status = response.status().as_u16();
        if status < 400 {
            return;
        }
        let message = "an API request failed";
        let line = match status {
            500 => log::error_event("request_failed", message),
            501.. => log::warn_event("request_failed", message),
            _ => log::info_event("request_failed", message),
        };
        let authenticated = response.extensions().get::<Authenticated>().is_some();
        let mut line = line
            .field("request", &*self.id)
            .field("method", self.method)
            .field("route", self.route.as_str())
            .field("status", status)
            .duration(self.started.elapsed());
        if let Some(code) = response.extensions().get::<ErrorCode>() {
            line = line.code(&code.0);
        }
        if authenticated {
            line.maybe_id("session", self.session.as_deref()).emit();
        } else {
            line.emit_limited(
                "anonymous request",
                &status.to_string(),
                ANONYMOUS_LOG_INTERVAL,
            );
        }
    }
}

/// The outermost layer of the router. The request is handled to its end
/// even when the client goes away, so its line is written then too.
pub async fn layer(request: Request, next: Next) -> Response {
    let asked = Asked::of(&request);
    let id = asked.id.clone();
    let handled = log::with_request(Some(id.clone()), next.run(request));
    let finished = tokio::spawn(async move {
        let response = match tokio::spawn(handled).await {
            Ok(response) => response,
            Err(_) => ApiError::internal().into_response(),
        };
        asked.report(&response);
        response
    });
    let mut response = match finished.await {
        Ok(response) => response,
        Err(_) => ApiError::internal().into_response(),
    };
    // Valid: checked, or made of `ID_CHARS`.
    if let Ok(value) = HeaderValue::from_str(&id) {
        response.headers_mut().insert(REQUEST_ID.clone(), value);
    }
    response.headers_mut().insert(
        header::X_CONTENT_TYPE_OPTIONS,
        HeaderValue::from_static("nosniff"),
    );
    response
}

#[cfg(test)]
mod tests;
