//! The ChatGPT account of OpenAI's official sign-in.
//!
//! Its record is `oauth["openai-chatgpt"]` in `settings.json`, beside the
//! record `oauth["openai-codex"]` of a sign-in made before it. Both serve the
//! provider `oauth:openai-codex`, so saved choices keep naming it, and the
//! older one counts while it is there; a new sign-in removes it.
//!
//! A Gateway from before the official sign-in refuses a settings file with
//! unknown keys or an account without `access`, `refresh` and `expires`, and
//! passes unknown accounts through. So the record is an account of its own
//! that always has those three, signed in or not; such a Gateway shows the
//! sign-in as signed out.

use indexmap::IndexMap;
use pirc_llm::oauth::chatgpt::{ListedModel, Registration, SignedIn, Tokens};
use pirc_protocol::{Model, ModelApi, Provider};
use serde_json::{Map, Value, json};

use super::Credentials;
use crate::catalog::{CatalogModel, catalog_models};

/// The key of the account record.
pub(super) const ACCOUNT: &str = "openai-chatgpt";
/// The provider it serves (`oauth:openai-codex`).
pub(super) const PROVIDER: &str = "openai-codex";
/// Set in the provider's `compat`: its requests use the official endpoint.
pub(crate) const PLAN_COMPAT: &str = "chatgptPlan";

/// The reply when the session is over and only a new sign-in helps.
pub(crate) const SESSION_ENDED: &str =
    "Your ChatGPT sign-in ended. Sign in again in Settings, under model providers.";
/// The reply when the tokens could not be renewed just now.
pub(crate) const RENEWAL_FAILED: &str =
    "The ChatGPT sign-in could not be renewed (network or service problem). Try again shortly.";

/// How old the model list may grow before it is read again.
pub(super) const MODELS_STALE_MS: u64 = 6 * 60 * 60 * 1000;
/// How soon after a failed read the next one may start.
pub(super) const MODELS_RETRY_MS: u64 = 5 * 60 * 1000;

/// What `access` and `refresh` hold while there is no session.
const NO_TOKEN: &str = "signed-out";

fn text<'a>(record: &'a Credentials, key: &str) -> Option<&'a str> {
    record
        .get(key)
        .and_then(Value::as_str)
        .filter(|value| !value.is_empty())
}

fn flag(record: &Credentials, key: &str) -> bool {
    record.get(key).and_then(Value::as_bool) == Some(true)
}

fn put(record: &mut Credentials, key: &str, value: impl Into<Value>) {
    record.insert(key.to_owned(), value.into());
}

/// Whether `record` is one of the official sign-in.
pub(super) fn is_official(record: &Credentials) -> bool {
    text(record, "method") == Some("chatgpt")
}

pub(super) fn signed_in(record: &Credentials) -> bool {
    !flag(record, "signedOut")
}

/// Whether OpenAI ended the session, as opposed to a sign-out here.
pub(super) fn ended(record: &Credentials) -> bool {
    flag(record, "ended")
}

pub(super) fn host_id(record: &Credentials) -> Option<&str> {
    text(record, "hostId")
}

pub(super) fn client_id(record: &Credentials) -> Option<&str> {
    text(record, "clientId")
}

/// The record of a host that has not signed in.
pub(super) fn unsigned(host_id: &str) -> Credentials {
    let mut record = Map::new();
    put(&mut record, "access", NO_TOKEN);
    put(&mut record, "refresh", NO_TOKEN);
    put(&mut record, "expires", 0);
    put(&mut record, "method", "chatgpt");
    put(&mut record, "hostId", host_id);
    put(&mut record, "signedOut", true);
    record
}

/// The registered client kept in `record`.
pub(super) fn registration(record: &Credentials) -> Option<Registration> {
    Some(Registration {
        client_id: client_id(record)?.to_owned(),
        subject: text(record, "subject").map(str::to_owned),
        id_token: text(record, "idToken").map(str::to_owned),
        consent: flag(record, "consent"),
    })
}

/// Keep a registered client in `record`, leaving its session as it is.
pub(super) fn keep_registration(record: &mut Credentials, registration: &Registration) {
    put(record, "clientId", registration.client_id.clone());
    if let Some(subject) = &registration.subject {
        put(record, "subject", subject.clone());
    }
    if let Some(id_token) = &registration.id_token {
        put(record, "idToken", id_token.clone());
    }
    if registration.consent {
        put(record, "consent", true);
    } else {
        record.shift_remove("consent");
    }
}

fn put_tokens(record: &mut Credentials, tokens: &Tokens) {
    put(record, "access", tokens.access.clone());
    put(record, "refresh", tokens.refresh.clone());
    put(record, "expires", tokens.expires_ms);
    put(record, "scope", tokens.scope.clone());
}

pub(super) fn tokens(record: &Credentials) -> Option<Tokens> {
    Some(Tokens {
        access: text(record, "access")?.to_owned(),
        refresh: text(record, "refresh")?.to_owned(),
        expires_ms: record.get("expires").and_then(Value::as_f64)?,
        scope: text(record, "scope").unwrap_or_default().to_owned(),
    })
}

/// The record of a new session.
pub(super) fn session(host_id: &str, signed: &SignedIn) -> Credentials {
    let mut record = unsigned(host_id);
    record.shift_remove("signedOut");
    keep_registration(&mut record, &signed.registration);
    put_tokens(&mut record, &signed.tokens);
    record
}

/// `record` with the tokens of a refresh.
pub(super) fn refreshed(mut record: Credentials, tokens: &Tokens) -> Credentials {
    put_tokens(&mut record, tokens);
    record
}

/// `record` without its session: the client stays registered for the next
/// sign-in, which starts without the ID token, as OpenAI asks after a
/// sign-out.
pub(super) fn signed_out(record: &Credentials) -> Credentials {
    let mut kept = unsigned(host_id(record).unwrap_or_default());
    if let Some(mut registration) = registration(record) {
        registration.id_token = None;
        keep_registration(&mut kept, &registration);
    }
    kept
}

/// `record` after OpenAI ended its session: the models and settings stay, so
/// that whoever uses them is told why they do not answer.
pub(super) fn after_end(mut record: Credentials) -> Credentials {
    put(&mut record, "access", NO_TOKEN);
    put(&mut record, "refresh", NO_TOKEN);
    put(&mut record, "expires", 0);
    put(&mut record, "signedOut", true);
    put(&mut record, "ended", true);
    record.shift_remove("scope");
    record
}

/// When the model list was last read.
pub(super) fn models_read_at(record: &Credentials) -> u64 {
    record
        .get("modelsReadAt")
        .and_then(Value::as_u64)
        .unwrap_or(0)
}

/// The catalog's description of a model: the public API's, else the one of
/// sign-ins made before the official one.
fn catalog_entry(id: &str) -> Option<&'static CatalogModel> {
    ["openai", PROVIDER]
        .iter()
        .find_map(|provider| catalog_models(provider).iter().find(|model| model.id == id))
}

/// Keep a freshly read model list. A list with no model pirc knows counts as
/// a failed read, so that the last good one stays.
pub(super) fn set_models(record: &mut Credentials, listed: &[ListedModel], now: u64) -> bool {
    if !listed
        .iter()
        .any(|model| catalog_entry(&model.id).is_some())
    {
        return false;
    }
    let models: Vec<Value> = listed
        .iter()
        .map(|model| match &model.name {
            Some(name) => json!({ "id": model.id, "name": name }),
            None => json!({ "id": model.id }),
        })
        .collect();
    put(record, "models", models);
    put(record, "modelsReadAt", now);
    true
}

/// Carry the model list of `from` over to `record`.
pub(super) fn keep_models(record: &mut Credentials, from: &Credentials) {
    for key in ["models", "modelsReadAt"] {
        if let Some(value) = from.get(key) {
            record.insert(key.to_owned(), value.clone());
        }
    }
}

/// The models the account lists and the catalog knows. Before the list was
/// ever read, those of the sign-in made before the official one.
fn models(record: &Credentials, base_url: &str) -> Vec<Model> {
    let model = |entry: &CatalogModel, name: Option<&str>| Model {
        api: Some(ModelApi::OpenaiCodexResponses),
        base_url: Some(base_url.to_owned()),
        canonical_provider: Some(PROVIDER.to_owned()),
        headers: None,
        thinking_level_map: entry.thinking_level_map.clone(),
        id: entry.id.clone(),
        name: Some(name.unwrap_or(&entry.name).to_owned()),
        context_window: entry.context_window,
        max_tokens: entry.max_tokens,
        reasoning: entry.reasoning,
        input: entry.input.clone(),
        compat: Map::new(),
        cost: None,
    };
    let listed: Vec<Model> = record
        .get("models")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|listed| {
            let entry = catalog_entry(listed.get("id")?.as_str()?)?;
            Some(model(entry, listed.get("name").and_then(Value::as_str)))
        })
        .collect();
    if !listed.is_empty() {
        return listed;
    }
    catalog_models(PROVIDER)
        .iter()
        .map(|entry| model(catalog_entry(&entry.id).unwrap_or(entry), None))
        .collect()
}

/// The account as the provider `oauth:openai-codex`, unless signed out here.
pub(super) fn provider(record: &Credentials, base_url: &str) -> Option<Provider> {
    if !signed_in(record) && !ended(record) {
        return None;
    }
    let mut compat = Map::new();
    compat.insert(PLAN_COMPAT.to_owned(), Value::Bool(true));
    Some(Provider {
        api: ModelApi::OpenaiCodexResponses,
        pi_provider: Some(PROVIDER.to_owned()),
        opencode_go: None,
        base_url: base_url.to_owned(),
        headers: IndexMap::new(),
        compat,
        models: models(record, base_url),
        api_key: None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn listed(ids: &[&str]) -> Vec<ListedModel> {
        ids.iter()
            .map(|id| ListedModel {
                id: (*id).to_owned(),
                name: Some(format!("Name of {id}")),
            })
            .collect()
    }

    #[test]
    fn serves_the_listed_models_the_catalog_knows() {
        let mut record = unsigned("urn:uuid:x");
        record.shift_remove("signedOut");
        let ids = |record: &Credentials| -> Vec<String> {
            provider(record, "https://api.example/v1")
                .unwrap()
                .models
                .iter()
                .map(|model| model.id.clone())
                .collect()
        };
        // Nothing read yet.
        assert_eq!(ids(&record).len(), catalog_models(PROVIDER).len());
        let known = &catalog_models(PROVIDER)[0].id;
        assert!(set_models(
            &mut record,
            &listed(&["not-in-the-catalog", known]),
            7
        ));
        assert_eq!(ids(&record), [known.as_str()]);
        assert_eq!(models_read_at(&record), 7);
        let model = provider(&record, "https://api.example/v1")
            .unwrap()
            .models
            .remove(0);
        assert_eq!(model.name, Some(format!("Name of {known}")));
        assert_eq!(model.base_url.as_deref(), Some("https://api.example/v1"));
        // Lists with nothing usable leave the last good one.
        for useless in [listed(&[]), listed(&["not-in-the-catalog"])] {
            assert!(!set_models(&mut record, &useless, 9));
            assert_eq!(ids(&record), [known.as_str()]);
            assert_eq!(models_read_at(&record), 7);
        }
    }

    #[test]
    fn a_signed_out_record_keeps_only_the_registration() {
        let signed = SignedIn {
            registration: Registration {
                client_id: "oaiapp_1".to_owned(),
                subject: Some("user".to_owned()),
                id_token: Some("id-token".to_owned()),
                consent: false,
            },
            tokens: Tokens {
                access: "a".to_owned(),
                refresh: "r".to_owned(),
                expires_ms: 5.0,
                scope: "s".to_owned(),
            },
        };
        let record = session("urn:uuid:x", &signed);
        assert!(signed_in(&record) && is_official(&record));
        let kept = signed_out(&record);
        assert!(!signed_in(&kept) && !ended(&kept));
        assert_eq!(client_id(&kept), Some("oaiapp_1"));
        assert_eq!(host_id(&kept), Some("urn:uuid:x"));
        assert_eq!(
            registration(&kept),
            Some(Registration {
                id_token: None,
                ..signed.registration
            })
        );
        assert_eq!(kept["access"], NO_TOKEN);
        assert!(provider(&kept, "https://api.example/v1").is_none());
        let over = after_end(record);
        assert!(!signed_in(&over) && ended(&over));
        assert_eq!(over["refresh"], NO_TOKEN);
        assert!(provider(&over, "https://api.example/v1").is_some());
    }
}
