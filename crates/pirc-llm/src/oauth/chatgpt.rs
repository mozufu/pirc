//! OpenAI's "Sign in with ChatGPT" for open-source apps
//! (`developers.openai.com/siwc/token-sharing-open-source`): dynamic client
//! registration with PKCE on a loopback redirect, ID token checks, rotating
//! refresh tokens, revocation and the account's model list.
//!
//! Nothing is saved here: the caller keeps the registration and the tokens,
//! and runs one refresh of a session at a time. The injected client must not
//! follow redirects. No error or `Debug` output of this module holds a reply,
//! a token or an address.

use std::fmt;
use std::time::Duration;

use base64::Engine;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use ring::signature;
use serde_json::Value;

use super::{
    CallbackReply, CallbackServer, Endpoints, LoginHooks, error_html, form, now_ms, pkce,
    render_page, send,
};

/// The scopes every sign-in asks for.
pub const SCOPE: &str =
    "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct";
/// The scope that grants use of the ChatGPT plan.
pub const PLAN_SCOPE: &str = "chatgpt.tokens.use.direct";
/// The resource the tokens are for.
pub const RESOURCE: &str = "https://api.openai.com/v1";
/// The client ID that asks for a first registration. It is never saved and
/// never sent to the token endpoint.
pub const DYNAMIC_CLIENT_ID: &str = "dynamic_agent_client";

const APP_NAME: &str = "pirc";
const CALLBACK_PATH: &str = "/auth/callback";
/// A refresh token OpenAI will never take again.
const ENDING_CODES: [&str; 6] = [
    "invalid_grant",
    "invalid_refresh_token",
    "token_expired",
    "refresh_token_expired",
    "refresh_token_invalidated",
    "refresh_token_reused",
];
/// How far the Gateway's clock may run ahead of the issuer's.
const CLOCK_LEEWAY_SECONDS: u64 = 300;
const REVOKE_ATTEMPTS: u32 = 3;
const REVOKE_TIMEOUT: Duration = Duration::from_secs(5);
/// The most models one account's list may hold.
const MAX_MODELS: usize = 500;

/// Whether a space-separated `scope` grants use of the plan.
pub fn grants_plan_use(scope: &str) -> bool {
    scope.split_whitespace().any(|part| part == PLAN_SCOPE)
}

/// A client registered by an earlier sign-in from this host.
#[derive(Clone, Default, PartialEq, Eq)]
pub struct Registration {
    pub client_id: String,
    /// The account the client is bound to.
    pub subject: Option<String>,
    /// Sent back as `id_token_hint`.
    pub id_token: Option<String>,
    /// Ask for consent again: an earlier sign-in did not get plan use.
    pub consent: bool,
}

impl fmt::Debug for Registration {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("Registration")
            .field("consent", &self.consent)
            .finish_non_exhaustive()
    }
}

/// What one sign-in attempt starts from.
#[derive(Clone, Debug)]
pub struct Attempt {
    /// `urn:uuid:...`, random and stable for this host.
    pub host_id: String,
    /// `None` registers a new client.
    pub registration: Option<Registration>,
}

/// The tokens of a session.
#[derive(Clone, PartialEq)]
pub struct Tokens {
    pub access: String,
    pub refresh: String,
    /// When the access token ends, in epoch milliseconds.
    pub expires_ms: f64,
    pub scope: String,
}

impl fmt::Debug for Tokens {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Tokens(<redacted>)")
    }
}

#[derive(Clone, Debug)]
pub struct SignedIn {
    /// The issued client and its account, to be kept for later sign-ins.
    pub registration: Registration,
    pub tokens: Tokens,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SignInError {
    /// The user refused at OpenAI.
    Declined,
    /// The callback belongs to another attempt.
    State,
    /// The callback or ID token names another account than the registration.
    AnotherAccount,
    /// Signed in without use of the plan. The registration is good, and the
    /// next attempt asks for consent again.
    PlanNotGranted(Box<Registration>),
    /// The ID token did not check out.
    Verification,
    /// Anything else: cancelled, unreachable or refused.
    Failed,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RefreshError {
    /// The session is over: clear the tokens and sign in again.
    Ended,
    /// Keep the tokens and try later.
    Temporary,
}

/// A model of the account's list.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ListedModel {
    pub id: String,
    pub name: Option<String>,
}

fn random_hex() -> String {
    let mut bytes = [0u8; 16];
    getrandom::fill(&mut bytes).expect("the system random number generator");
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn decode(part: &str) -> Option<Vec<u8>> {
    URL_SAFE_NO_PAD.decode(part.trim_end_matches('=')).ok()
}

fn token_url(endpoints: &Endpoints) -> String {
    format!(
        "{}/api/accounts/oauth/token",
        endpoints.chatgpt_issuer.trim_end_matches('/')
    )
}

fn text<'a>(value: &'a Value, key: &str) -> Option<&'a str> {
    value
        .get(key)
        .and_then(Value::as_str)
        .filter(|text| !text.is_empty())
}

/// An endpoint of the discovery document, only on the issuer's own origin
/// (HTTPS on `auth.openai.com` in production).
fn on_issuer(endpoints: &Endpoints, url: &str) -> Option<String> {
    let issuer = reqwest::Url::parse(&endpoints.chatgpt_issuer).ok()?;
    let parsed = reqwest::Url::parse(url).ok()?;
    (parsed.origin() == issuer.origin()
        && parsed.username().is_empty()
        && parsed.password().is_none())
    .then(|| url.to_owned())
}

/// The reply of `request` as JSON, only of a success.
async fn json_of(request: reqwest::RequestBuilder) -> Option<Value> {
    let (status, body) = send(request).await.ok()?;
    status
        .is_success()
        .then(|| serde_json::from_str(&body).ok())
        .flatten()
}

async fn discovery(client: &reqwest::Client, endpoints: &Endpoints) -> Option<Value> {
    let url = format!(
        "{}/.well-known/openid-configuration",
        endpoints.chatgpt_issuer.trim_end_matches('/')
    );
    json_of(client.get(url).header("Accept", "application/json")).await
}

/// Whether `signature` over `message` is one of the key `jwk`, for the two
/// algorithms an ID token may use here.
fn verifies(algorithm: &str, jwk: &Value, message: &[u8], sig: &[u8]) -> bool {
    let part = |key: &str| text(jwk, key).and_then(decode);
    match (algorithm, text(jwk, "kty")) {
        ("RS256", Some("RSA")) => {
            let (Some(n), Some(e)) = (part("n"), part("e")) else {
                return false;
            };
            let start = n.iter().position(|&b| b != 0).unwrap_or(n.len());
            signature::RsaPublicKeyComponents {
                n: &n[start..],
                e: e.as_slice(),
            }
            .verify(&signature::RSA_PKCS1_2048_8192_SHA256, message, sig)
            .is_ok()
        }
        ("ES256", Some("EC")) => {
            let (Some(x), Some(y)) = (part("x"), part("y")) else {
                return false;
            };
            let point = [&[4u8][..], &x, &y].concat();
            signature::UnparsedPublicKey::new(&signature::ECDSA_P256_SHA256_FIXED, point)
                .verify(message, sig)
                .is_ok()
        }
        _ => false,
    }
}

/// The subject of an ID token of `jwks`, issued to `client_id` by `issuer`,
/// unexpired at `now` (epoch seconds) and carrying this attempt's `nonce`.
fn verify_id_token(
    token: &str,
    jwks: &Value,
    issuer: &str,
    client_id: &str,
    nonce: &str,
    now: u64,
) -> Option<String> {
    let mut parts = token.split('.');
    let (header, payload, sig) = (parts.next()?, parts.next()?, parts.next()?);
    if parts.next().is_some() {
        return None;
    }
    let head: Value = serde_json::from_slice(&decode(header)?).ok()?;
    let algorithm = text(&head, "alg")?;
    let kid = text(&head, "kid");
    let message = &token[..header.len() + 1 + payload.len()];
    let sig = decode(sig)?;
    let signed = jwks.get("keys")?.as_array()?.iter().any(|jwk| {
        kid.is_none_or(|kid| text(jwk, "kid") == Some(kid))
            && verifies(algorithm, jwk, message.as_bytes(), &sig)
    });
    let claims: Value = serde_json::from_slice(&decode(payload)?).ok()?;
    let audience = match claims.get("aud")? {
        Value::String(audience) => audience == client_id,
        Value::Array(list) => list.iter().any(|item| item.as_str() == Some(client_id)),
        _ => false,
    };
    let expires = claims.get("exp").and_then(Value::as_f64)?;
    (signed
        && audience
        && text(&claims, "iss") == Some(issuer)
        && expires + CLOCK_LEEWAY_SECONDS as f64 > now as f64
        && text(&claims, "nonce") == Some(nonce))
    .then(|| text(&claims, "sub").map(str::to_owned))
    .flatten()
}

/// The tokens of a token response. A refresh may leave out what does not
/// change; `previous` supplies it.
fn tokens(reply: &Value, previous: Option<&Tokens>) -> Option<Tokens> {
    let kept = |value: Option<&str>, old: Option<&String>| {
        value.map(str::to_owned).or_else(|| old.cloned())
    };
    let seconds = reply.get("expires_in").and_then(Value::as_f64)?;
    Some(Tokens {
        access: text(reply, "access_token")?.to_owned(),
        refresh: kept(
            text(reply, "refresh_token"),
            previous.map(|old| &old.refresh),
        )?,
        expires_ms: now_ms() as f64 + seconds * 1000.0,
        scope: kept(text(reply, "scope"), previous.map(|old| &old.scope)).unwrap_or_default(),
    })
}

fn issued_client_id(id: &str) -> bool {
    id != DYNAMIC_CLIENT_ID
        && (1..=200).contains(&id.len())
        && id
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '-' | '.'))
}

fn authorize_url(
    endpoints: &Endpoints,
    attempt: &Attempt,
    redirect_uri: &str,
    state: &str,
    nonce: &str,
    challenge: &str,
) -> Result<reqwest::Url, SignInError> {
    let mut url =
        reqwest::Url::parse(&endpoints.chatgpt_authorize).map_err(|_| SignInError::Failed)?;
    {
        let mut query = url.query_pairs_mut();
        query
            .append_pair("response_type", "code")
            .append_pair(
                "client_id",
                attempt
                    .registration
                    .as_ref()
                    .map_or(DYNAMIC_CLIENT_ID, |kept| kept.client_id.as_str()),
            )
            .append_pair("redirect_uri", redirect_uri)
            .append_pair("scope", SCOPE)
            .append_pair("resource", RESOURCE)
            .append_pair("state", state)
            .append_pair("nonce", nonce)
            .append_pair("code_challenge", challenge)
            .append_pair("code_challenge_method", "S256")
            .append_pair("ext_agent_host_id", &attempt.host_id);
        match &attempt.registration {
            None => {
                query.append_pair("agent_name_hint", APP_NAME);
            }
            Some(kept) => {
                if let Some(id_token) = &kept.id_token {
                    query.append_pair("id_token_hint", id_token);
                }
                if kept.consent {
                    query.append_pair("prompt", "consent");
                }
            }
        }
    }
    Ok(url)
}

fn pairs(url: &reqwest::Url) -> Vec<(String, String)> {
    url.query_pairs()
        .map(|(key, value)| (key.into_owned(), value.into_owned()))
        .collect()
}

/// The callback server's answer to one request; a callback of this attempt
/// hands over its query.
fn callback_reply(url: &reqwest::Url, state: &str) -> CallbackReply {
    let param = |name: &str| super::query(url, name).filter(|value| !value.is_empty());
    let reply = |status, html, query: Option<String>| CallbackReply {
        status,
        html,
        code: query.map(|query| (query, None)),
    };
    let query = url.query().unwrap_or_default().to_owned();
    if url.path() != CALLBACK_PATH {
        reply(404, error_html("Callback route not found.", None), None)
    } else if param("state").as_deref() != Some(state) {
        reply(400, error_html("State mismatch.", None), None)
    } else if param("error").is_some() {
        reply(
            400,
            error_html("Sign-in was not completed.", None),
            Some(query),
        )
    } else if param("code").is_none() {
        reply(400, error_html("Missing authorization code.", None), None)
    } else {
        reply(
            200,
            render_page(
                "Sign-in received",
                "You can close this window and return to pirc.",
                None,
            ),
            Some(query),
        )
    }
}

/// The callback's parameters: from the loopback server, or from the address
/// pasted when the browser is on another machine.
async fn callback(
    server: &mut CallbackServer,
    hooks: &dyn LoginHooks,
) -> Result<Vec<(String, String)>, SignInError> {
    let pasted = |input: Result<String, String>| {
        input
            .ok()
            .and_then(|input| reqwest::Url::parse(super::trim(&input)).ok())
            .map(|url| pairs(&url))
            .ok_or(SignInError::Failed)
    };
    let mut manual = hooks.manual();
    tokio::select! {
        received = server.wait() => match received {
            Some((query, _)) => reqwest::Url::parse(&format!("http://127.0.0.1/?{query}"))
                .map(|url| pairs(&url))
                .map_err(|_| SignInError::Failed),
            None => pasted(manual.await),
        },
        input = &mut manual => pasted(input),
    }
}

/// Sign in: register a client or return to the kept one, and take the tokens.
/// Dropping the future closes the callback server.
pub async fn sign_in(
    client: &reqwest::Client,
    endpoints: &Endpoints,
    attempt: &Attempt,
    hooks: &dyn LoginHooks,
) -> Result<SignedIn, SignInError> {
    let (verifier, challenge) = pkce();
    let (state, nonce) = (random_hex(), random_hex());
    let start = |port| {
        let expected = state.clone();
        CallbackServer::start(&endpoints.callback_host, port, move |url| {
            callback_reply(url, &expected)
        })
    };
    // The preferred port may be forwarded by the user; any other works, and
    // without one the address is pasted.
    let server = match start(endpoints.chatgpt_callback_port).await {
        Ok(server) => Some(server),
        Err(_) => start(0).await.ok(),
    };
    let mut server = server.unwrap_or_else(CallbackServer::unavailable);
    let redirect_uri = format!(
        "http://127.0.0.1:{}{CALLBACK_PATH}",
        server.port().unwrap_or(endpoints.chatgpt_callback_port)
    );
    let url = authorize_url(
        endpoints,
        attempt,
        &redirect_uri,
        &state,
        &nonce,
        &challenge,
    )?;
    hooks
        .on_auth(url.as_str(), None)
        .map_err(|_| SignInError::Failed)?;
    let answer = callback(&mut server, hooks).await?;
    drop(server);
    let param = |name: &str| {
        answer
            .iter()
            .find(|(key, value)| key == name && !value.is_empty())
            .map(|(_, value)| value.as_str())
    };
    if param("state") != Some(state.as_str()) {
        return Err(SignInError::State);
    }
    if let Some(error) = param("error") {
        return Err(if error == "access_denied" {
            SignInError::Declined
        } else {
            SignInError::Failed
        });
    }
    let client_id = match (&attempt.registration, param("client_id")) {
        (None, Some(issued)) if issued_client_id(issued) => issued.to_owned(),
        (None, _) => return Err(SignInError::Failed),
        (Some(kept), Some(issued)) if issued != kept.client_id => {
            return Err(SignInError::AnotherAccount);
        }
        (Some(kept), _) => kept.client_id.clone(),
    };
    let code = param("code").ok_or(SignInError::Failed)?;
    let reply = json_of(
        client
            .post(token_url(endpoints))
            .header("Content-Type", "application/x-www-form-urlencoded")
            .body(form(&[
                ("grant_type", "authorization_code"),
                ("code", code),
                ("code_verifier", &verifier),
                ("client_id", &client_id),
                ("redirect_uri", &redirect_uri),
                ("resource", RESOURCE),
            ])),
    )
    .await
    .ok_or(SignInError::Failed)?;
    let id_token = text(&reply, "id_token").ok_or(SignInError::Verification)?;
    let tokens = tokens(&reply, None).ok_or(SignInError::Failed)?;
    let jwks_uri = discovery(client, endpoints)
        .await
        .and_then(|found| on_issuer(endpoints, text(&found, "jwks_uri")?))
        .ok_or(SignInError::Verification)?;
    let jwks = json_of(client.get(jwks_uri).header("Accept", "application/json"))
        .await
        .ok_or(SignInError::Verification)?;
    let subject = verify_id_token(
        id_token,
        &jwks,
        &endpoints.chatgpt_issuer,
        &client_id,
        &nonce,
        now_ms() / 1000,
    )
    .ok_or(SignInError::Verification)?;
    let kept_subject = attempt
        .registration
        .as_ref()
        .and_then(|kept| kept.subject.as_deref());
    if kept_subject.is_some_and(|kept| kept != subject) {
        return Err(SignInError::AnotherAccount);
    }
    let mut registration = Registration {
        client_id,
        subject: Some(subject),
        id_token: Some(id_token.to_owned()),
        consent: false,
    };
    if !grants_plan_use(&tokens.scope) {
        // The tokens are of no use here, so they are not left to live on.
        revoke(client, endpoints, &registration.client_id, &tokens.refresh).await;
        registration.consent = true;
        return Err(SignInError::PlanNotGranted(Box::new(registration)));
    }
    Ok(SignedIn {
        registration,
        tokens,
    })
}

/// The error code of a refused token request.
fn error_code(body: &str) -> Option<String> {
    let body: Value = serde_json::from_str(body).ok()?;
    let error = body.get("error");
    error
        .and_then(Value::as_str)
        .or_else(|| error.and_then(|error| text(error, "code")))
        .or_else(|| text(&body, "code"))
        .map(str::to_owned)
}

/// New tokens for a session. The returned refresh token replaces the old one,
/// which is spent: save it before using the access token.
pub async fn refresh(
    client: &reqwest::Client,
    endpoints: &Endpoints,
    client_id: &str,
    previous: &Tokens,
) -> Result<Tokens, RefreshError> {
    let (status, body) = send(
        client
            .post(token_url(endpoints))
            .header("Content-Type", "application/x-www-form-urlencoded")
            .body(form(&[
                ("grant_type", "refresh_token"),
                ("client_id", client_id),
                ("refresh_token", &previous.refresh),
                ("resource", RESOURCE),
            ])),
    )
    .await
    .map_err(|_| RefreshError::Temporary)?;
    if !status.is_success() {
        let ended = error_code(&body).is_some_and(|code| ENDING_CODES.contains(&code.as_str()));
        return Err(if ended {
            RefreshError::Ended
        } else {
            RefreshError::Temporary
        });
    }
    serde_json::from_str(&body)
        .ok()
        .and_then(|reply| tokens(&reply, Some(previous)))
        .ok_or(RefreshError::Temporary)
}

/// Revoke a session's refresh token, with a few attempts. `false` when
/// OpenAI did not confirm it.
pub async fn revoke(
    client: &reqwest::Client,
    endpoints: &Endpoints,
    client_id: &str,
    refresh_token: &str,
) -> bool {
    for attempt in 0..REVOKE_ATTEMPTS {
        if attempt > 0 {
            tokio::time::sleep(Duration::from_millis(250 << attempt)).await;
        }
        let Some(found) = discovery(client, endpoints).await else {
            continue;
        };
        let Some(endpoint) =
            text(&found, "revocation_endpoint").and_then(|url| on_issuer(endpoints, url))
        else {
            return false;
        };
        let sent = send(
            client
                .post(endpoint)
                .header("Content-Type", "application/x-www-form-urlencoded")
                .body(form(&[
                    ("token", refresh_token),
                    ("token_type_hint", "refresh_token"),
                    ("client_id", client_id),
                ]))
                .timeout(REVOKE_TIMEOUT),
        )
        .await;
        match sent {
            Ok((status, _)) if status.is_success() => return true,
            Ok((status, _)) if !status.is_server_error() => return false,
            _ => {}
        }
    }
    false
}

/// The models the account may pick (`visibility: "list"`), or `None` when
/// the list could not be read.
pub async fn list_models(
    client: &reqwest::Client,
    endpoints: &Endpoints,
    access: &str,
) -> Option<Vec<ListedModel>> {
    let url = format!("{}/models", endpoints.chatgpt_api.trim_end_matches('/'));
    let reply = json_of(
        client
            .get(url)
            .header("Accept", "application/json")
            .header("Authorization", format!("Bearer {access}")),
    )
    .await?;
    Some(
        reply
            .get("models")?
            .as_array()?
            .iter()
            .filter(|model| text(model, "visibility") == Some("list"))
            .filter_map(|model| {
                Some(ListedModel {
                    id: text(model, "slug")?.to_owned(),
                    name: text(model, "display_name").map(str::to_owned),
                })
            })
            .filter(|model| model.id.len() <= 200)
            .take(MAX_MODELS)
            .collect(),
    )
}

#[cfg(test)]
mod tests;
