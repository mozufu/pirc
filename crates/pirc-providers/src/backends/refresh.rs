//! The current catalog's settings for web-managed preset backends, applied to
//! the saved settings as they are read. `settings.json` keeps what was saved,
//! so an older Gateway reads it as before.

use std::sync::LazyLock;

use pirc_protocol::{Model, ModelApi, Provider};

use super::discovery::{self, BackendPreset};
use super::{output_limit, same_base_url};
use crate::catalog::{CatalogModel, catalog_models, catalog_providers};

/// The size limits and input types of a model when nothing states them.
pub(super) const DEFAULT_CONTEXT_WINDOW: u64 = 200_000;
pub(super) const DEFAULT_MAX_TOKENS: u64 = 32_000;

pub(super) fn default_input() -> Vec<String> {
    vec!["text".to_owned()]
}

/// API-key presets from the catalog plus common local servers.
pub(super) static PRESETS: LazyLock<Vec<BackendPreset>> =
    LazyLock::new(|| discovery::catalog_presets(catalog_providers()));

/// The catalog preset `id` that speaks `api`.
pub(super) fn preset(id: &str, api: ModelApi) -> Option<&'static BackendPreset> {
    PRESETS
        .iter()
        .find(|item| item.id == id && item.catalog && item.api == api)
}

/// Whether the models of the preset `id` at `base_url` take their catalog
/// routes. Only on the preset's own endpoint: a custom proxy keeps the user's
/// endpoint and wire API, and its credentials are never sent to an implicit
/// catalog destination.
pub(super) fn catalog_routes(id: &str, api: ModelApi, base_url: &str) -> bool {
    let Some(base) = discovery::catalog_base_url(id, api) else {
        return false;
    };
    let configured = base_url.trim_end_matches('/');
    let legacy = match id {
        "opencode" => Some("https://opencode.ai/zen/v1"),
        "opencode-go" => Some("https://opencode.ai/zen/go/v1"),
        _ => None,
    };
    configured == base || Some(configured) == legacy
}

/// Give `model` the request settings of its catalog `entry`, and its route
/// when [`catalog_routes`] says so.
pub(super) fn apply_entry(entry: &CatalogModel, routes: bool, model: &mut Model) {
    discovery::catalog_metadata(entry, model);
    if routes {
        model.api = Some(entry.api);
        model.base_url = Some(entry.base_url.clone());
    }
}

/// Whether the limits and input types of `model` are the ones an app wrote
/// when it had none to write. It wrote all three together, so one that
/// differs means they were chosen, and all three are kept.
fn has_default_limits(model: &Model) -> bool {
    model.context_window == DEFAULT_CONTEXT_WINDOW
        && model.max_tokens == DEFAULT_MAX_TOKENS
        && model.input == default_input()
}

/// Whether `saved`, named `id`, is what a Gateway from before the key-only
/// edit left of the preset `id` when an app replaced its key: the preset's own
/// endpoint and API, and models with nothing but their IDs and the defaults.
fn lost_preset(id: &str, saved: &Provider) -> bool {
    preset(id, saved.api).is_some_and(|item| same_base_url(&item.base_url, &saved.base_url))
        && saved.opencode_go.is_none()
        && saved.headers.is_empty()
        && saved.compat.is_empty()
        && saved.models.iter().all(|model| {
            model.api.is_none()
                && model.base_url.is_none()
                && model.canonical_provider.is_none()
                && model.headers.is_none()
                && model.thinking_level_map.is_none()
                && model.name.is_none()
                && model.compat.is_empty()
                && model.cost.is_none()
                && !model.reasoning
                && has_default_limits(model)
        })
}

/// The web-managed provider `id` as the current catalog describes it. A model
/// the catalog knows takes its thinking map, compat, headers and route, and
/// its limits, input types and reasoning where the saved ones are defaults.
/// The key, endpoint, API, names, models and their order stay as saved.
pub(super) fn current(id: &str, saved: &Provider) -> Provider {
    let mut provider = saved.clone();
    if provider.pi_provider.is_none() && lost_preset(id, saved) {
        provider.pi_provider = Some(id.to_owned());
    }
    let Some(name) = provider
        .pi_provider
        .as_deref()
        .filter(|name| preset(name, provider.api).is_some())
    else {
        return provider;
    };
    let known = catalog_models(name);
    let routes = catalog_routes(name, provider.api, &provider.base_url);
    for model in &mut provider.models {
        let Some(entry) = known.iter().find(|entry| entry.id == model.id) else {
            continue;
        };
        apply_entry(entry, routes, model);
        if has_default_limits(model) {
            model.context_window = entry.context_window;
            model.max_tokens = output_limit(entry.max_tokens, entry.context_window);
            model.input = discovery::ui_model(entry)
                .input
                .unwrap_or_else(default_input);
            model.reasoning |= entry.reasoning;
        }
    }
    provider
}
