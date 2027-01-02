//! The single operator's model backends (`backends/service.ts`):
//! `PIRC_MODELS_FILE` providers (file-managed, read-only, always winning),
//! web-managed API-key backends and subscription (OAuth) accounts, kept in
//! `<state>/backends/settings.json` (0600, atomic writes).

mod auth;
pub(crate) mod chatgpt;
mod discovery;
mod oauth;
mod refresh;
mod schema;

use std::fs::{self, OpenOptions};
use std::io::Write;
use std::os::unix::fs::{OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard, OnceLock, Weak};
use std::time::Duration;

use indexmap::IndexMap;
use pirc_llm::{NO_END_EVENT_COMPAT, TextVerbosity};
use pirc_protocol::{Model, ModelRef, Models, Provider, REMOVED_SIGN_IN_MESSAGE};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};

pub use auth::{LoginFailure, OAuthRunner, ProviderRunner};
pub use discovery::{
    BackendPreset, ConnectionResult, DiscoveredModel, Discovery, UiModel, catalog_presets,
    name_order, parse_model_list,
};
pub use oauth::flows::{BoxFuture, Endpoints, LoginHooks, Prompt};
pub use oauth::{OAUTH_PROVIDERS, OAuthProviderInfo};
pub use pirc_llm::oauth::chatgpt::{ListedModel, Registration};

use self::chatgpt as account;
use crate::catalog::{CatalogModel, catalog_models};
use crate::claude_token::{CLAUDE_TOKEN_REFUSED, is_claude_token};
use crate::inference::{Inference, Resolve, Resolved};
use crate::models_file::public_models;

/// An error with its HTTP status and machine-readable code (`ApiError`).
/// The message is shown to users: never secrets or upstream bodies.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BackendError {
    pub status: u16,
    pub code: &'static str,
    pub message: String,
}

impl BackendError {
    pub fn new(status: u16, code: &'static str, message: impl Into<String>) -> Self {
        Self {
            status,
            code,
            message: message.into(),
        }
    }
}

impl std::fmt::Display for BackendError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.message)
    }
}

fn invalid(message: &str) -> BackendError {
    BackendError::new(400, "invalid_input", message)
}

fn invalid_settings() -> BackendError {
    invalid("Invalid backend settings")
}

/// Run a schema check of the settings form. A base URL that is refused is
/// named.
fn parse<T>(input: &Value, check: impl FnOnce(&Value) -> Option<T>) -> Result<T, BackendError> {
    let refused = input
        .get("baseUrl")
        .is_some_and(|url| url.is_string() && schema::endpoint(url).is_none());
    if refused {
        return Err(invalid(
            "baseUrl: Expected a full http:// or https:// URL without a user name, query or fragment",
        ));
    }
    check(input).ok_or_else(invalid_settings)
}

fn conflict(message: &str) -> BackendError {
    BackendError::new(409, "conflict", message)
}

fn not_found() -> BackendError {
    BackendError::new(
        404,
        "not_found",
        "Backend or authorization session not found",
    )
}

fn closed_error() -> BackendError {
    conflict("Backend service is closed")
}

/// A random RFC 4122 version 4 UUID (`crypto.randomUUID()`).
pub fn random_uuid() -> String {
    let mut bytes = [0u8; 16];
    getrandom::fill(&mut bytes).expect("the system random number generator");
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    let hex: String = bytes.iter().map(|b| format!("{b:02x}")).collect();
    format!(
        "{}-{}-{}-{}-{}",
        &hex[..8],
        &hex[8..12],
        &hex[12..16],
        &hex[16..20],
        &hex[20..]
    )
}

/// Subscription credentials: `access`, `refresh` and `expires` (epoch ms),
/// plus whatever else the provider keeps (`.passthrough()`).
pub type Credentials = Map<String, Value>;

/// The subscription account whose requests take a reply detail.
const CODEX_ACCOUNT: &str = "openai-codex";

/// The reply detail in that account's record, beside the sign-in's own
/// values. Absent means the default, medium. It is kept here, not at the top
/// of the file, because a Gateway from before it refuses unknown keys there,
/// but passes an account's extra values through.
const TEXT_VERBOSITY_KEY: &str = "textVerbosity";

/// The key of the account record that serves `oauth:<id>`: a ChatGPT
/// sign-in made before the official one while it is there, else the official
/// sign-in's own record.
fn record_key<'a>(state: &DiskState, id: &'a str) -> &'a str {
    if id == CODEX_ACCOUNT && !own(&state.oauth, CODEX_ACCOUNT) {
        account::ACCOUNT
    } else {
        id
    }
}

/// The record that serves `oauth:<id>`, if any does.
fn served<'a>(state: &'a DiskState, id: &str) -> Option<&'a Credentials> {
    let record = state.oauth.get(record_key(state, id))?;
    (!account::is_official(record) || account::signed_in(record) || account::ended(record))
        .then_some(record)
}

/// The reply detail an account record asks for.
fn text_verbosity(record: &Credentials) -> TextVerbosity {
    record
        .get(TEXT_VERBOSITY_KEY)
        .and_then(Value::as_str)
        .and_then(TextVerbosity::parse)
        .unwrap_or_default()
}

/// `record` with the settings the owner made on `saved`, which a new token
/// response does not carry.
fn keep_account_settings(mut record: Credentials, saved: Option<&Credentials>) -> Credentials {
    match saved.and_then(|saved| saved.get(TEXT_VERBOSITY_KEY)) {
        Some(value) => record.insert(TEXT_VERBOSITY_KEY.to_owned(), value.clone()),
        None => record.shift_remove(TEXT_VERBOSITY_KEY),
    };
    record
}

fn valid_credentials(credentials: &Credentials) -> bool {
    let text = |key: &str| {
        credentials
            .get(key)
            .and_then(Value::as_str)
            .is_some_and(|value| !value.is_empty())
    };
    text("access")
        && text("refresh")
        && credentials
            .get("expires")
            .and_then(Value::as_f64)
            .is_some_and(f64::is_finite)
}

/// What `providerSchema` checks beyond the types: URLs and at least one
/// model with a non-empty ID and positive sizes.
fn valid_provider(provider: &Provider) -> bool {
    let url = |text: &str| reqwest::Url::parse(text).is_ok();
    let inputs = |model: &Model| model.input.iter().all(|i| i == "text" || i == "image");
    url(&provider.base_url)
        && !provider.models.is_empty()
        && provider.models.iter().all(|model| {
            !model.id.is_empty()
                && model.context_window > 0
                && model.max_tokens > 0
                && model.base_url.as_deref().is_none_or(url)
                && inputs(model)
        })
}

/// `settings.json` (`diskSchema`). No `Debug`: it holds credentials.
#[derive(Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct DiskState {
    version: u8,
    #[serde(default)]
    providers: IndexMap<String, Provider>,
    oauth: IndexMap<String, Credentials>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    default_model: Option<ModelRef>,
}

impl DiskState {
    fn empty() -> Self {
        Self {
            version: 1,
            ..Self::default()
        }
    }
}

struct Inner {
    baseline: Models,
    state: DiskState,
    /// `merged()`, recomputed on every change.
    merged: Arc<Models>,
}

/// The backend settings service. Configuration changes call the change
/// hook, which cancels inference in flight and sends nodes the new catalog.
pub struct BackendService {
    file: PathBuf,
    inner: Mutex<Inner>,
    on_change: OnceLock<Box<dyn Fn() + Send + Sync>>,
    /// Told when only the offered models changed; requests in flight go on.
    on_catalog: OnceLock<Box<dyn Fn() + Send + Sync>>,
    /// Where the ChatGPT account's requests go.
    chatgpt_api: String,
    /// When the ChatGPT model list was last asked for.
    models_tried: AtomicU64,
    probes: AtomicUsize,
    closed: AtomicBool,
    /// Probes reach user-chosen endpoints: redirects are never followed.
    probe_client: reqwest::Client,
    erased_claude_sign_in: bool,
    /// Connection tests run on their own transports, which configuration
    /// changes (`Inference::cancel_all` of real runs) do not cancel.
    test_inference: Inference,
    weak: Weak<Self>,
    auth: Mutex<auth::AuthState>,
    runner: Arc<dyn OAuthRunner>,
    session_timeout: Duration,
}

/// Construction options; [`BackendOptions::default`] is production.
pub struct BackendOptions {
    /// Logins and refreshes (the real providers by default).
    pub runner: Option<Arc<dyn OAuthRunner>>,
    /// How long a login may stay pending (10 minutes).
    pub session_timeout: Duration,
    /// The providers' addresses.
    pub endpoints: Endpoints,
}

impl Default for BackendOptions {
    fn default() -> Self {
        Self {
            runner: None,
            session_timeout: Duration::from_secs(10 * 60),
            endpoints: Endpoints::default(),
        }
    }
}

impl std::fmt::Debug for BackendService {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("BackendService")
            .field("file", &self.file)
            .finish_non_exhaustive()
    }
}

/// The `oauth` entry of the removed Claude subscription sign-in.
const REMOVED_ACCOUNT: &str = "anthropic";

/// Temporary files a save left behind when the process died mid-write. They
/// hold credentials, possibly ones erased since.
fn remove_temporary_files(directory: &Path) {
    let Ok(entries) = fs::read_dir(directory) else {
        return;
    };
    for entry in entries.flatten() {
        let name = entry.file_name();
        if name
            .to_str()
            .is_some_and(|name| name.starts_with("settings.json.") && name.ends_with(".tmp"))
        {
            let _ = fs::remove_file(entry.path());
        }
    }
}

fn own<V>(map: &IndexMap<String, V>, key: &str) -> bool {
    map.contains_key(key)
}

/// The output limit of a model whose settings give none: `listed` (the
/// catalog's, else 32,000), unless it takes more than half of `window`. A
/// session sets the output limit aside from the window, so a model needs room
/// left for the request.
fn output_limit(listed: u64, window: u64) -> u64 {
    if listed > window / 2 {
        (window / 4).clamp(1, 32_000)
    } else {
        listed
    }
}

/// A connection test, with the provider it tried.
#[derive(Debug)]
pub struct Tested {
    pub tried: discovery::Tried,
    pub provider_id: String,
    pub provider: Provider,
}

/// Whether two base URLs name the same endpoint: the trailing-slash rule
/// the probes and requests already apply, then the parsed form, so only
/// scheme/host case and default ports are ignored. Path, port and scheme
/// differences are different endpoints.
fn same_base_url(saved: &str, probe: &str) -> bool {
    let (saved, probe) = (saved.trim_end_matches('/'), probe.trim_end_matches('/'));
    match (reqwest::Url::parse(saved), reqwest::Url::parse(probe)) {
        (Ok(saved), Ok(probe)) => saved == probe,
        _ => saved == probe,
    }
}

/// Whether an edit is of the backend `saved`: it names the same endpoint and
/// says nothing different about how to use it. `listed` is what the app was
/// shown ([`refresh::current`]).
fn same_connection(saved: &Provider, listed: &Provider, connection: &schema::Connection) -> bool {
    connection.api == saved.api
        && same_base_url(&saved.base_url, &connection.base_url)
        && (connection.preset.is_none() || connection.preset == listed.pi_provider)
        && connection
            .opencode_go
            .is_none_or(|go| go == saved.opencode_go.unwrap_or(false))
}

/// Whether an edit replaces the key of `saved` and nothing else: it gives a
/// key for the same endpoint and says nothing different about the rest. Apps
/// have replaced a key by sending the endpoint, the model IDs and the key
/// alone, so what such an edit leaves out is not a removal. An app sends back
/// what it listed, which is `listed`, or the saved values when it listed them
/// before an update.
fn replaces_key_only(saved: &Provider, listed: &Provider, edit: &schema::CustomProvider) -> bool {
    edit.connection.api_key.is_some()
        && edit
            .connection
            .no_end_event
            .is_none_or(|flag| flag == sends_no_end_event(saved))
        && same_connection(saved, listed, &edit.connection)
        && edit.models.len() == saved.models.len()
        && edit
            .models
            .iter()
            .zip(saved.models.iter().zip(&listed.models))
            .all(|(edit, (saved, listed))| {
                edit.id == saved.id && (edit.leaves(saved) || edit.leaves(listed))
            })
}

fn sends_no_end_event(provider: &Provider) -> bool {
    provider.compat.get(NO_END_EVENT_COMPAT) == Some(&Value::Bool(true))
}

fn has_model(providers: &IndexMap<String, Provider>, reference: &ModelRef) -> bool {
    providers
        .get(&reference.provider)
        .is_some_and(|provider| provider.models.iter().any(|m| m.id == reference.id))
}

impl BackendService {
    /// Open `<state_dir>/backends/settings.json` (created on first save).
    /// An unreadable or invalid store stops the gateway.
    pub fn open(state_dir: &Path, baseline: Models) -> Result<Arc<Self>, String> {
        Self::open_with(state_dir, baseline, BackendOptions::default())
    }

    /// [`BackendService::open`] with explicit options.
    pub fn open_with(
        state_dir: &Path,
        baseline: Models,
        options: BackendOptions,
    ) -> Result<Arc<Self>, String> {
        let directory = state_dir.join("backends");
        fs::create_dir_all(&directory)
            .and_then(|()| fs::set_permissions(&directory, fs::Permissions::from_mode(0o700)))
            .map_err(|error| format!("cannot create {}: {error}", directory.display()))?;
        let file = directory.join("settings.json");
        let mut erased_claude_sign_in = false;
        let state = match fs::read(&file) {
            Ok(bytes) => {
                let mut state: DiskState = serde_json::from_slice(&bytes)
                    .ok()
                    .filter(|state: &DiskState| state.version == 1)
                    .ok_or("Cannot read backend credential store")?;
                // Gone before anything else is checked or can use it. The
                // default model may still name it and is left as it is, so
                // no other model quietly takes its place.
                erased_claude_sign_in = state.oauth.shift_remove(REMOVED_ACCOUNT).is_some();
                if !state.oauth.values().all(valid_credentials) {
                    return Err("Cannot read backend credential store".to_owned());
                }
                fs::set_permissions(&file, fs::Permissions::from_mode(0o600))
                    .map_err(|_| "Cannot read backend credential store")?;
                state
            }
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => DiskState::empty(),
            Err(_) => return Err("Cannot read backend credential store".to_owned()),
        };
        if !state.providers.values().all(valid_provider) {
            return Err("Cannot read backend credential store".to_owned());
        }
        if !state.providers.keys().all(|id| schema::custom_id(id)) {
            return Err("Invalid backend credential store".to_owned());
        }
        if erased_claude_sign_in {
            write_atomic(&file, &state)
                .map_err(|()| "Cannot erase the Claude sign-in from the credential store")?;
        }
        remove_temporary_files(&directory);
        let _ = rustls::crypto::ring::default_provider().install_default();
        let probe_client = crate::proxy::apply(reqwest::Client::builder())
            .map_err(|error| format!("HTTP client: {error}"))?
            .redirect(reqwest::redirect::Policy::none())
            .build()
            .map_err(|error| format!("HTTP client: {error}"))?;
        let chatgpt_api = options.endpoints.chatgpt_api.clone();
        let merged = Arc::new(merge(&baseline, &state, &chatgpt_api));
        let runner = options
            .runner
            .unwrap_or_else(|| Arc::new(ProviderRunner::new(options.endpoints)));
        Ok(Arc::new_cyclic(|weak| Self {
            file,
            inner: Mutex::new(Inner {
                baseline,
                state,
                merged,
            }),
            on_change: OnceLock::new(),
            on_catalog: OnceLock::new(),
            chatgpt_api,
            models_tried: AtomicU64::new(0),
            probes: AtomicUsize::new(0),
            closed: AtomicBool::new(false),
            probe_client,
            erased_claude_sign_in,
            test_inference: Inference::new(),
            weak: weak.clone(),
            auth: Mutex::new(auth::AuthState::default()),
            runner,
            session_timeout: options.session_timeout,
        }))
    }

    /// Whether opening the store erased a saved Claude subscription sign-in.
    pub fn erased_claude_sign_in(&self) -> bool {
        self.erased_claude_sign_in
    }

    fn auth(&self) -> MutexGuard<'_, auth::AuthState> {
        self.auth
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    fn closed(&self) -> bool {
        self.closed.load(Ordering::SeqCst)
    }

    /// Set the change hook (once).
    pub fn set_on_change(&self, hook: impl Fn() + Send + Sync + 'static) {
        let _ = self.on_change.set(Box::new(hook));
    }

    /// Set the hook for changes of the offered models alone (once).
    pub fn set_on_catalog(&self, hook: impl Fn() + Send + Sync + 'static) {
        let _ = self.on_catalog.set(Box::new(hook));
    }

    fn catalog_changed(&self) {
        if let Some(hook) = self.on_catalog.get() {
            hook();
        }
    }

    fn lock(&self) -> MutexGuard<'_, Inner> {
        self.inner
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    fn changed(&self) {
        if let Some(hook) = self.on_change.get() {
            hook();
        }
    }

    fn check_open(&self) -> Result<(), BackendError> {
        if self.closed.load(Ordering::SeqCst) {
            Err(closed_error())
        } else {
            Ok(())
        }
    }

    /// Every provider with its credentials (`merged()`): web-managed
    /// backends, subscription accounts, then file-managed providers, which
    /// replace any of the same ID.
    pub fn merged(&self) -> Arc<Models> {
        self.lock().merged.clone()
    }

    /// The secret-free catalog for nodes and browsers (`models`).
    pub fn models(&self) -> Models {
        public_models(&self.merged())
    }

    /// Replace the file-managed providers (SIGHUP).
    pub fn set_baseline(&self, baseline: Models) {
        {
            let mut inner = self.lock();
            inner.merged = Arc::new(merge(&baseline, &inner.state, &self.chatgpt_api));
            inner.baseline = baseline;
        }
        self.changed();
    }

    /// Write `next` atomically (0600) and make it current.
    fn commit(
        &self,
        inner: &mut MutexGuard<'_, Inner>,
        next: DiskState,
    ) -> Result<(), BackendError> {
        write_atomic(&self.file, &next).map_err(|()| {
            BackendError::new(500, "node_error", "Unable to save backend settings")
        })?;
        inner.merged = Arc::new(merge(&inner.baseline, &next, &self.chatgpt_api));
        inner.state = next;
        Ok(())
    }

    /// Commit and notify, outside the lock.
    fn commit_and_notify(
        &self,
        mut inner: MutexGuard<'_, Inner>,
        next: DiskState,
    ) -> Result<(), BackendError> {
        self.commit(&mut inner, next)?;
        drop(inner);
        self.changed();
        Ok(())
    }

    /// `snapshot()`: the settings page's secret-free view.
    pub fn snapshot(&self) -> Value {
        self.refresh_models_later();
        let inner = self.lock();
        let config = inner.merged.clone();
        let safe = public_models(&config);
        let providers: Vec<Value> = config
            .providers
            .iter()
            .map(|(id, provider)| {
                let file = own(&inner.baseline.providers, id);
                let oauth_id = id.strip_prefix("oauth:");
                let name = oauth_id
                    .and_then(oauth::info)
                    .map_or(id.as_str(), |info| info.name);
                let source = if file {
                    "file"
                } else if oauth_id.is_some() {
                    "oauth"
                } else {
                    "ui"
                };
                let mut view = json!({ "id": id, "name": name, "source": source, "readOnly": file,
                    "api": provider.api, "opencodeGo": provider.opencode_go.unwrap_or(false) });
                if own(&inner.state.providers, id) && !file {
                    view["baseUrl"] = json!(provider.base_url);
                    if let Some(preset) = &provider.pi_provider {
                        view["preset"] = json!(preset);
                    }
                }
                if source == "ui" && sends_no_end_event(provider) {
                    view["noEndEvent"] = json!(true);
                }
                view["hasApiKey"] = json!(
                    provider.api_key.as_deref().is_some_and(|k| !k.is_empty())
                        || oauth_id.is_some()
                );
                view["models"] =
                    serde_json::to_value(&safe.providers[id].models).unwrap_or_else(|_| json!([]));
                // The settings form shows the prices it saved.
                if source == "ui" {
                    for (index, model) in provider.models.iter().enumerate() {
                        if let Some(cost) = &model.cost {
                            view["models"][index]["cost"] = json!(cost);
                        }
                    }
                }
                view
            })
            .collect();
        let oauth_providers: Vec<Value> = OAUTH_PROVIDERS
            .iter()
            .map(|info| {
                let record = served(&inner.state, info.id);
                let ended = record.is_some_and(account::ended);
                let provider_id = format!("oauth:{}", info.id);
                let models = config
                    .providers
                    .get(&provider_id)
                    .filter(|_| !own(&inner.baseline.providers, &provider_id))
                    .map_or_else(|| catalog_models(info.id).len(), |p| p.models.len());
                let mut view = json!({ "id": info.id, "name": info.name,
                    "providerId": provider_id,
                    "connected": record.is_some() && !ended,
                    "requiresPolicyConsent": info.id == "github-copilot",
                    "usesCallbackServer": info.uses_callback_server,
                    "modelCount": models });
                if info.id == CODEX_ACCOUNT {
                    view["officialSignIn"] = json!(true);
                    view["legacySignIn"] = json!(own(&inner.state.oauth, info.id));
                    view["signInEnded"] = json!(ended);
                    view["registered"] = json!(
                        inner
                            .state
                            .oauth
                            .get(account::ACCOUNT)
                            .and_then(account::client_id)
                            .is_some()
                    );
                }
                // Present while the setting applies: a signed-in account
                // that no file-managed backend replaces.
                if info.id == CODEX_ACCOUNT
                    && !own(&inner.baseline.providers, &provider_id)
                    && !ended
                    && let Some(record) = record
                {
                    view["textVerbosity"] = json!(text_verbosity(record).as_str());
                }
                view
            })
            .collect();
        let mut out = json!({ "providers": providers, "oauthProviders": oauth_providers });
        if let Some(default) = &config.default_model {
            out["defaultModel"] = json!(default);
        }
        out
    }

    /// `presets()`: API-key presets from the catalog plus common local servers.
    pub fn presets(&self) -> &[BackendPreset] {
        &refresh::PRESETS
    }

    /// `saveProvider`: create (`create`) or replace a web-managed backend.
    /// An omitted `apiKey` keeps the saved key; an empty one clears it. An
    /// edit that only replaces the key keeps everything else as saved.
    pub fn save_provider(&self, id: &str, input: &Value, create: bool) -> Result<(), BackendError> {
        self.check_open()?;
        if !schema::custom_id(id) {
            return Err(invalid("Invalid backend ID"));
        }
        let inner = self.lock();
        if own(&inner.baseline.providers, id) {
            return Err(conflict("File-managed backends are read-only"));
        }
        if create && own(&inner.state.providers, id) {
            return Err(conflict("Backend ID already exists"));
        }
        if !create && !own(&inner.state.providers, id) {
            return Err(not_found());
        }
        let value = parse(input, schema::custom_provider)?;
        let api_key = match &value.connection.api_key {
            None => inner
                .state
                .providers
                .get(id)
                .and_then(|p| p.api_key.clone()),
            Some(key) => Some(key.clone()).filter(|key| !key.is_empty()),
        };
        let listed = inner.merged.providers.get(id);
        let provider = match inner.state.providers.get(id).zip(listed) {
            Some((saved, listed)) if replaces_key_only(saved, listed, &value) => {
                if api_key.as_deref().is_some_and(is_claude_token) {
                    return Err(invalid(CLAUDE_TOKEN_REFUSED));
                }
                Provider {
                    api_key,
                    ..saved.clone()
                }
            }
            // Leaving out the preset drops it, so only an edit that states
            // the one it was shown keeps anything.
            Some((saved, listed))
                if value.connection.preset == listed.pi_provider
                    && same_connection(saved, listed, &value.connection) =>
            {
                self.edited_config(saved, listed, &value, api_key)?
            }
            _ => self.provider_config(&value.connection, &value.models, api_key)?,
        };
        let mut next = inner.state.clone();
        next.providers.insert(id.to_owned(), provider);
        self.commit_and_notify(inner, next)
    }

    /// Change the settings of the ChatGPT/Codex account (`id` is
    /// `oauth:openai-codex`): `{ "textVerbosity": "low" | "medium" | "high" }`.
    /// The next request uses them. The model catalog does not change, so
    /// requests in flight go on.
    pub fn save_account(&self, id: &str, input: &Value) -> Result<(), BackendError> {
        self.check_open()?;
        if id != format!("oauth:{CODEX_ACCOUNT}") {
            return Err(invalid("Invalid backend ID"));
        }
        let mut inner = self.lock();
        if own(&inner.baseline.providers, id) {
            return Err(conflict("File-managed backends are read-only"));
        }
        if !served(&inner.state, CODEX_ACCOUNT).is_some_and(|record| !account::ended(record)) {
            return Err(not_found());
        }
        let level = schema::account(input).ok_or_else(invalid_settings)?;
        let mut next = inner.state.clone();
        let key = record_key(&next, CODEX_ACCOUNT);
        if let Some(record) = next.oauth.get_mut(key) {
            if level == TextVerbosity::default() {
                record.shift_remove(TEXT_VERBOSITY_KEY);
            } else {
                record.insert(TEXT_VERBOSITY_KEY.to_owned(), json!(level.as_str()));
            }
        }
        self.commit(&mut inner, next)
    }

    /// `providerConfig`: a web-managed provider. With a catalog preset,
    /// models the catalog knows keep its gateway-only request metadata
    /// (compat, headers, thinking map), take its limits and input types
    /// where the settings give none, and requests run under the catalog
    /// provider's name.
    fn provider_config(
        &self,
        connection: &schema::Connection,
        models: &[schema::UiModelInput],
        api_key: Option<String>,
    ) -> Result<Provider, BackendError> {
        if api_key.as_deref().is_some_and(is_claude_token) {
            return Err(invalid(CLAUDE_TOKEN_REFUSED));
        }
        let mut known: &[CatalogModel] = &[];
        let mut catalog_routes = false;
        if let Some(preset) = &connection.preset {
            if refresh::preset(preset, connection.api).is_none() {
                return Err(invalid("Unknown backend preset"));
            }
            known = catalog_models(preset);
            catalog_routes = refresh::catalog_routes(preset, connection.api, &connection.base_url);
        }
        let models = models
            .iter()
            .map(|input| {
                let entry = known.iter().find(|entry| entry.id == input.id);
                let listed = entry.map(discovery::ui_model);
                let context_window = input
                    .context_window
                    .or_else(|| listed.as_ref().and_then(|m| m.context_window))
                    .unwrap_or(refresh::DEFAULT_CONTEXT_WINDOW);
                let mut model = Model {
                    api: None,
                    base_url: None,
                    canonical_provider: None,
                    headers: None,
                    thinking_level_map: None,
                    id: input.id.clone(),
                    name: input.name.clone(),
                    context_window,
                    max_tokens: input.max_tokens.unwrap_or_else(|| {
                        let listed = listed.as_ref().and_then(|m| m.max_tokens);
                        output_limit(
                            listed.unwrap_or(refresh::DEFAULT_MAX_TOKENS),
                            context_window,
                        )
                    }),
                    // Left out, the catalog says; `false` stays `false`.
                    reasoning: input
                        .reasoning
                        .or_else(|| listed.as_ref().and_then(|m| m.reasoning))
                        .unwrap_or(false),
                    input: input
                        .input
                        .clone()
                        .or_else(|| listed.and_then(|m| m.input))
                        .unwrap_or_else(refresh::default_input),
                    compat: Map::new(),
                    cost: input.cost.clone().flatten(),
                };
                if let Some(entry) = entry {
                    refresh::apply_entry(entry, catalog_routes, &mut model);
                }
                model
            })
            .collect();
        Ok(Provider {
            api: connection.api,
            pi_provider: connection.preset.clone(),
            opencode_go: connection.opencode_go,
            base_url: connection.base_url.clone(),
            headers: IndexMap::new(),
            compat: connection
                .no_end_event
                .filter(|flag| *flag)
                .map(|flag| Map::from_iter([(NO_END_EVENT_COMPAT.to_owned(), flag.into())]))
                .unwrap_or_default(),
            models,
            api_key,
        })
    }

    /// An edit of `saved` at its own endpoint, such as of which models it
    /// offers. A model the edit leaves as it is keeps its saved settings, so
    /// that what [`refresh::current`] fills in is not written down and a later
    /// catalog is still applied.
    fn edited_config(
        &self,
        saved: &Provider,
        listed: &Provider,
        edit: &schema::CustomProvider,
        api_key: Option<String>,
    ) -> Result<Provider, BackendError> {
        let mut connection = edit.connection.clone();
        // A preset the catalog no longer has gives a new model nothing, and
        // is no reason to refuse the edit.
        if connection
            .preset
            .as_deref()
            .is_some_and(|preset| refresh::preset(preset, connection.api).is_none())
        {
            connection.preset = None;
        }
        connection
            .no_end_event
            .get_or_insert_with(|| sends_no_end_event(saved));
        let known = connection.preset.as_deref().map_or(&[][..], catalog_models);
        let mut provider = self.provider_config(&connection, &edit.models, api_key)?;
        provider.pi_provider.clone_from(&edit.connection.preset);
        for (model, edit) in provider.models.iter_mut().zip(&edit.models) {
            // A price the edit leaves out stays as saved.
            let cost = edit.cost.clone().unwrap_or_else(|| {
                let saved = saved.models.iter().find(|saved| saved.id == edit.id);
                saved.and_then(|saved| saved.cost.clone())
            });
            model.cost.clone_from(&cost);
            let Some((saved, _)) =
                saved
                    .models
                    .iter()
                    .zip(&listed.models)
                    .find(|(saved, listed)| {
                        saved.id == edit.id && (edit.leaves(saved) || edit.leaves(listed))
                    })
            else {
                continue;
            };
            if known.iter().any(|entry| entry.id == saved.id) {
                // The catalog's request settings, with the saved ones an app
                // can edit.
                model.name.clone_from(&saved.name);
                model.context_window = saved.context_window;
                model.max_tokens = saved.max_tokens;
                model.reasoning = saved.reasoning;
                model.input.clone_from(&saved.input);
            } else {
                // Nothing else knows how this one is used.
                model.clone_from(saved);
                model.cost = cost;
            }
        }
        Ok(provider)
    }

    /// The key a probe uses: the typed one, else the saved key of the
    /// web-managed backend being edited, but only when the probe targets
    /// the endpoint (base URL and wire API) the key was saved for. Any
    /// other probe behaves as if no key were saved.
    fn probe_key(&self, probe: &schema::Probe) -> Option<String> {
        if let Some(key) = &probe.connection.api_key {
            return Some(key.clone()).filter(|key| !key.is_empty());
        }
        let id = probe.backend_id.as_deref()?;
        let inner = self.lock();
        if own(&inner.baseline.providers, id) {
            return None;
        }
        let saved = inner.state.providers.get(id)?;
        let same_endpoint = saved.api == probe.connection.api
            && same_base_url(&saved.base_url, &probe.connection.base_url);
        if same_endpoint {
            saved.api_key.clone()
        } else {
            None
        }
    }

    /// Probes reach user-chosen endpoints; a few at a time is plenty for
    /// one settings form.
    fn start_probe(&self) -> Result<ProbeSlot<'_>, BackendError> {
        self.check_open()?;
        let taken = self
            .probes
            .fetch_update(Ordering::SeqCst, Ordering::SeqCst, |count| {
                (count < 4).then_some(count + 1)
            });
        match taken {
            Ok(_) => Ok(ProbeSlot(&self.probes)),
            Err(_) => Err(BackendError::new(
                429,
                "too_many_requests",
                "Too many backend checks; try again shortly",
            )),
        }
    }

    /// `discover`: list an unsaved (or edited) endpoint's models, enriched
    /// with catalog metadata.
    pub async fn discover(&self, input: &Value) -> Result<Discovery, BackendError> {
        let probe = parse(input, schema::probe)?;
        let preset: &'static [CatalogModel] = probe
            .connection
            .preset
            .as_deref()
            .map_or(&[], catalog_models);
        let key = self.probe_key(&probe);
        let _slot = self.start_probe()?;
        let mut models = discovery::discover_models(
            &self.probe_client,
            &discovery::ProbeTarget {
                api: probe.connection.api,
                base_url: &probe.connection.base_url,
                api_key: key.as_deref(),
            },
            |id| preset.iter().find(|model| model.id == id),
        )
        .await?;
        // A preset's catalog lists its default model first. The app saves the
        // models in the order given here, so that one leads this list too.
        if let Some(default) = preset.first()
            && let Some(at) = models
                .models
                .iter()
                .position(|found| found.model.id == default.id)
        {
            models.models[..=at].rotate_right(1);
        }
        Ok(models)
    }

    /// `testProvider`: one tiny request against an unsaved (or edited)
    /// backend's model.
    pub async fn test_provider(&self, input: &Value) -> Result<Tested, BackendError> {
        let (probe, model) = parse(input, schema::connection_test)?;
        // The name the usage page shows the request under.
        let provider_id = probe
            .backend_id
            .clone()
            .or_else(|| probe.connection.preset.clone())
            .unwrap_or_else(|| "connection-test".to_owned());
        let key = self.probe_key(&probe);
        let provider = self.provider_config(&probe.connection, &[model], key)?;
        let _slot = self.start_probe()?;
        let resolved = Resolved {
            model: provider.models[0].clone(),
            api_key: provider.api_key.clone(),
            provider: provider.clone(),
            text_verbosity: TextVerbosity::default(),
        };
        let mut tried = discovery::test_connection(&self.test_inference, resolved).await;
        tried.request.provider_name.clone_from(&provider_id);
        Ok(Tested {
            tried,
            provider_id,
            provider,
        })
    }

    /// `deleteProvider`: a web-managed backend or a subscription account.
    pub fn delete_provider(&self, id: &str) -> Result<(), BackendError> {
        let mut auth = self.auth();
        let inner = self.lock();
        if own(&inner.baseline.providers, id) {
            return Err(conflict("File-managed backends are read-only"));
        }
        let mut next = inner.state.clone();
        if let Some(provider_id) = id.strip_prefix("oauth:") {
            if oauth::info(provider_id).is_none() {
                return Err(not_found());
            }
            // A login or refresh still in flight must not bring the account back.
            auth.sign_out(provider_id);
            next.oauth.shift_remove(provider_id);
            if provider_id == CODEX_ACCOUNT {
                auth.sign_out(account::ACCOUNT);
                // The registered client is kept for the next sign-in.
                if let Some(record) = next.oauth.get_mut(account::ACCOUNT) {
                    *record = account::signed_out(record);
                }
            }
        } else if next.providers.shift_remove(id).is_none() {
            return Err(not_found());
        }
        if next
            .default_model
            .as_ref()
            .is_some_and(|default| default.provider == id)
        {
            next.default_model = None;
        }
        drop(auth);
        self.commit_and_notify(inner, next)
    }

    /// Sign out or delete ([`BackendService::delete_provider`]), and revoke
    /// a ChatGPT session at OpenAI. `Some(false)` when OpenAI did not confirm
    /// the revocation; the sign-out here has happened either way.
    pub async fn remove_provider(&self, id: &str) -> Result<Option<bool>, BackendError> {
        let mut session = None;
        if id == format!("oauth:{CODEX_ACCOUNT}") && !own(&self.lock().baseline.providers, id) {
            // Let a renewal finish, so that the token revoked is the current one.
            let renewal = self.auth().renewal(account::ACCOUNT);
            if let Some(mut renewal) = renewal {
                let _ = tokio::time::timeout(
                    Duration::from_secs(10),
                    renewal.wait_for(Option::is_some),
                )
                .await;
            }
            session = self
                .lock()
                .state
                .oauth
                .get(account::ACCOUNT)
                .filter(|record| account::signed_in(record))
                .cloned();
        }
        self.delete_provider(id)?;
        let Some(session) = session else {
            return Ok(None);
        };
        // Its own task: a client that goes away does not stop it.
        let revocation = tokio::spawn(self.runner.revoke(session));
        let confirmed = tokio::time::timeout(Duration::from_secs(20), revocation).await;
        Ok(Some(matches!(confirmed, Ok(Ok(true)))))
    }

    /// Read the ChatGPT model list again when it has grown old, without
    /// making anyone wait.
    fn refresh_models_later(&self) {
        let now = crate::stream::now_ms();
        let due = {
            let inner = self.lock();
            served(&inner.state, CODEX_ACCOUNT).is_some_and(|record| {
                account::is_official(record)
                    && account::signed_in(record)
                    && now.saturating_sub(account::models_read_at(record))
                        >= account::MODELS_STALE_MS
            })
        };
        if !due
            || now.saturating_sub(self.models_tried.load(Ordering::SeqCst))
                < account::MODELS_RETRY_MS
        {
            return;
        }
        let (Some(service), Ok(runtime)) =
            (self.weak.upgrade(), tokio::runtime::Handle::try_current())
        else {
            return;
        };
        self.models_tried.store(now, Ordering::SeqCst);
        runtime.spawn(async move { service.read_models().await });
    }

    /// Read and keep the ChatGPT account's model list. A failed read keeps
    /// the last good one.
    pub async fn read_models(&self) {
        let Some(mut record) = self.lock().state.oauth.get(account::ACCOUNT).cloned() else {
            return;
        };
        if self.closed() || !account::signed_in(&record) {
            return;
        }
        if expiring(&record) {
            match self.refresh(account::ACCOUNT, record).await {
                Ok(fresh) if account::signed_in(&fresh) => record = fresh,
                _ => return,
            }
        }
        let client = account::client_id(&record).map(str::to_owned);
        let Some(listed) = self.runner.list_models(record).await else {
            return;
        };
        {
            let mut inner = self.lock();
            let mut next = inner.state.clone();
            let Some(record) = next.oauth.get_mut(account::ACCOUNT) else {
                return;
            };
            if self.closed()
                || !account::signed_in(record)
                || account::client_id(record) != client.as_deref()
                || !account::set_models(record, &listed, crate::stream::now_ms())
            {
                return;
            }
            let offered = |models: &Models| {
                models
                    .providers
                    .get("oauth:openai-codex")
                    .map(|provider| provider.models.clone())
            };
            let before = offered(&inner.merged);
            if self.commit(&mut inner, next).is_err() || before == offered(&inner.merged) {
                return;
            }
        }
        self.catalog_changed();
    }

    /// `setDefault`: `null` clears the preferred model.
    pub fn set_default(&self, input: &Value) -> Result<(), BackendError> {
        let inner = self.lock();
        let mut next = inner.state.clone();
        if input.is_null() {
            next.default_model = None;
        } else {
            let reference = schema::model_ref(input).ok_or_else(invalid_settings)?;
            if !has_model(&inner.merged.providers, &reference) {
                return Err(invalid("Model is not configured"));
            }
            next.default_model = Some(reference);
        }
        self.commit_and_notify(inner, next)
    }

    /// `close()`: refuse further changes and probes; logins are cancelled
    /// and refreshes aborted.
    pub fn close(&self) {
        self.closed.store(true, Ordering::SeqCst);
        self.auth().close();
    }
}

/// A taken probe slot, released when dropped.
struct ProbeSlot<'a>(&'a AtomicUsize);

impl Drop for ProbeSlot<'_> {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::SeqCst);
    }
}

impl Resolve for BackendService {
    /// `resolve`: file-managed providers first, then subscription accounts
    /// (refreshed a minute before they expire), then web-managed backends.
    async fn resolve(&self, provider_name: &str, model_id: &str) -> Result<Resolved, String> {
        if self.closed() {
            return Err(closed_error().message);
        }
        let missing = || not_found().message;
        if self.merged().removed_sign_in(provider_name) {
            return Err(REMOVED_SIGN_IN_MESSAGE.to_owned());
        }
        let mut verbosity = TextVerbosity::default();
        let (provider, api_key) = if let Some(id) = provider_name
            .strip_prefix("oauth:")
            .filter(|_| !own(&self.lock().baseline.providers, provider_name))
        {
            oauth::info(id).ok_or_else(missing)?;
            let (key, mut credentials) = {
                let inner = self.lock();
                let record = served(&inner.state, id).ok_or_else(missing)?;
                (record_key(&inner.state, id).to_owned(), record.clone())
            };
            let official = account::is_official(&credentials);
            if official && account::ended(&credentials) {
                return Err(account::SESSION_ENDED.to_owned());
            }
            if expiring(&credentials) {
                credentials = self
                    .refresh(&key, credentials)
                    .await
                    .map_err(|error| error.message)?;
                if official && account::ended(&credentials) {
                    // The settings page says so too.
                    self.catalog_changed();
                    return Err(account::SESSION_ENDED.to_owned());
                }
            }
            if self.closed() {
                return Err(missing());
            }
            // Read here, not from the copy above: a change made meanwhile
            // (during a refresh) counts for this request.
            {
                let inner = self.lock();
                let record = inner.state.oauth.get(&key).ok_or_else(missing)?;
                if id == CODEX_ACCOUNT {
                    verbosity = text_verbosity(record);
                }
                if official {
                    credentials = record.clone();
                }
            }
            let provider = if official {
                self.refresh_models_later();
                account::provider(&credentials, &self.chatgpt_api)
            } else {
                oauth::provider_config(id, &credentials)
            }
            .ok_or_else(missing)?;
            let key = credentials
                .get("access")
                .and_then(Value::as_str)
                .map(str::to_owned);
            (provider, key)
        } else {
            // The merged view: a file-managed provider, else the saved one
            // as the current catalog describes it.
            let provider = self
                .merged()
                .providers
                .get(provider_name)
                .cloned()
                .ok_or_else(missing)?;
            let key = provider.api_key.clone();
            (provider, key)
        };
        let model = provider
            .models
            .iter()
            .find(|model| model.id == model_id)
            .cloned()
            .ok_or_else(missing)?;
        Ok(Resolved {
            provider,
            model,
            api_key,
            text_verbosity: verbosity,
        })
    }
}

/// Whether an account's access token ends within a minute.
fn expiring(record: &Credentials) -> bool {
    let expires = record
        .get("expires")
        .and_then(Value::as_f64)
        .unwrap_or(f64::NEG_INFINITY);
    expires <= crate::stream::now_ms() as f64 + 60_000.0
}

/// `merged()` of a baseline and a saved state. Web-managed backends take the
/// current catalog's settings here; the saved state is not changed.
fn merge(baseline: &Models, state: &DiskState, chatgpt_api: &str) -> Models {
    let mut providers: IndexMap<String, Provider> = state
        .providers
        .iter()
        .map(|(id, saved)| (id.clone(), refresh::current(id, saved)))
        .collect();
    for (id, credentials) in &state.oauth {
        if id == account::ACCOUNT {
            // A sign-in made before the official one still counts.
            if !own(&state.oauth, CODEX_ACCOUNT)
                && let Some(provider) = account::provider(credentials, chatgpt_api)
            {
                providers.insert(format!("oauth:{CODEX_ACCOUNT}"), provider);
            }
        } else if let Some(provider) = oauth::provider_config(id, credentials) {
            providers.insert(format!("oauth:{id}"), provider);
        }
    }
    for (id, provider) in &baseline.providers {
        providers.insert(id.clone(), provider.clone());
    }
    let preferred = state
        .default_model
        .as_ref()
        .or(baseline.default_model.as_ref());
    // A default whose model is gone stays the default: whoever would use it
    // is told it is unavailable instead of being given another model.
    let default_model = preferred.cloned();
    Models {
        providers,
        default_model,
        inference: None,
        reply_language: None,
        reply_languages: Default::default(),
        compaction_percent: None,
    }
}

/// Write `state` to `file` through a fresh 0600 temporary file, fsync and
/// rename; the temporary file never outlives the call.
fn write_atomic(file: &Path, state: &DiskState) -> Result<(), ()> {
    let mut temporary = file.as_os_str().to_owned();
    temporary.push(format!(".{}.tmp", random_uuid()));
    let temporary = PathBuf::from(temporary);
    let result = (|| {
        let mut handle = OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(&temporary)?;
        handle.write_all(&serde_json::to_vec(state).map_err(std::io::Error::other)?)?;
        handle.sync_all()?;
        drop(handle);
        fs::rename(&temporary, file)
    })();
    let _ = fs::remove_file(&temporary);
    result.map_err(|_| ())
}

#[cfg(test)]
mod chatgpt_tests;
#[cfg(test)]
mod tests;
