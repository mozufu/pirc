//! Gateway-only model execution (`GatewayInference` in
//! `backends/inference.ts`). No provider configuration comes from a node.

use std::future::Future;
use std::sync::LazyLock;

use pirc_protocol::{
    AssistantDelta, AssistantMessage, InferenceRequest, Model, ModelApi, Models, Provider,
    RequestPurpose, StopReason, ThinkingLevel, Usage,
};
use serde_json::Value;
use sha2::{Digest, Sha256};
use tokio::sync::watch;

use crate::backends::chatgpt::PLAN_COMPAT;
use crate::claude_token::{CLAUDE_TOKEN_REFUSED, carries_claude_token};
use crate::errors::{safe_inference_error, unavailable_message, with_provider_reason};
use pirc_llm::{
    Auth, Context, RequestOptions, ResolvedEndpoint, ResolvedModel, Route, RunRequest, Termination,
    TextVerbosity, Transport, api_name, assistant,
};

mod provenance;

const CANCELLED: &str = "Model request cancelled";

// Host fingerprinting belongs to the pirc adapter, not the reusable transport.
/// `os.platform()` and `os.arch()` names.
fn node_platform() -> &'static str {
    match std::env::consts::OS {
        "macos" => "darwin",
        "windows" => "win32",
        other => other,
    }
}

fn node_arch() -> &'static str {
    match std::env::consts::ARCH {
        "x86_64" => "x64",
        "aarch64" => "arm64",
        "x86" => "ia32",
        "powerpc64" => "ppc64",
        "loongarch64" => "loong64",
        other => other,
    }
}

/// `os.release()`: the kernel release, read once (`/proc` on Linux; the
/// system's own `uname -r` by absolute path elsewhere, never one found
/// through `PATH`).
fn os_release() -> &'static str {
    static RELEASE: LazyLock<String> = LazyLock::new(|| {
        let release = std::fs::read_to_string("/proc/sys/kernel/osrelease").ok();
        let release = release.or_else(|| {
            let output = std::process::Command::new("/usr/bin/uname")
                .arg("-r")
                .env_clear()
                .output()
                .ok()?;
            String::from_utf8(output.stdout).ok()
        });
        release.unwrap_or_default().trim().to_owned()
    });
    &RELEASE
}

/// `pi (${os.platform()} ${os.release()}; ${os.arch()})`.
fn user_agent() -> String {
    format!("pi ({} {}; {})", node_platform(), os_release(), node_arch())
}

/// The reply detail of one request. The owner's choice is for answers
/// someone reads: turns (Work, Chat, pots, subagents) and recaps. The other
/// purposes ask for output of a fixed shape and size, and stay short: a
/// title of a few words, a classifier's verdict, the reader's digest (longer
/// facts and answers are dropped), and the compaction and memory records,
/// which have to fit a budget that this route cannot send as an output cap.
fn reply_detail(purpose: RequestPurpose, chosen: TextVerbosity) -> TextVerbosity {
    match purpose {
        RequestPurpose::Turn | RequestPurpose::Recap => chosen,
        RequestPurpose::Title
        | RequestPurpose::Classifier
        | RequestPurpose::Compaction
        | RequestPurpose::Memory
        | RequestPurpose::Reader
        | RequestPurpose::ConnectionTest => TextVerbosity::Low,
    }
}

/// What a provider knows one session by, for its prompt cache and routing: a
/// hash that names no node, session or provider, and is within the 64
/// characters OpenAI accepts.
fn cache_identity(node_id: &str, session_id: &str, provider_name: &str) -> String {
    let parts = serde_json::to_string(&[node_id, session_id, provider_name]).unwrap_or_default();
    let digest = Sha256::digest(parts.as_bytes());
    let hex: String = digest[..16]
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect();
    format!("pirc-{hex}")
}

/// A provider and model a request runs against, with the key to send.
#[derive(Clone)]
pub struct Resolved {
    pub provider: Provider,
    pub model: Model,
    pub api_key: Option<String>,
    /// The reply detail set for this provider; low unless the owner chose
    /// another. Only the Codex route sends it.
    pub text_verbosity: TextVerbosity,
}

/// `BackendResolver`: finds the provider and model of a request. Errors
/// are reported to the node through [`safe_inference_error`].
pub trait Resolve: Sync {
    fn resolve(
        &self,
        provider: &str,
        model: &str,
    ) -> impl Future<Output = Result<Resolved, String>> + Send;
}

/// The providers of a `models.json` alone.
impl Resolve for Models {
    async fn resolve(&self, provider_name: &str, model_id: &str) -> Result<Resolved, String> {
        let provider = self.providers.get(provider_name);
        let model = provider.and_then(|p| p.models.iter().find(|m| m.id == model_id));
        match (provider, model) {
            (Some(provider), Some(model)) => Ok(Resolved {
                provider: provider.clone(),
                model: model.clone(),
                api_key: provider.api_key.clone(),
                text_verbosity: TextVerbosity::default(),
            }),
            _ => Err("Backend or authorization session not found".to_owned()),
        }
    }
}

/// A fixed answer (the settings page's connection test).
impl Resolve for Resolved {
    async fn resolve(&self, _: &str, _: &str) -> Result<Resolved, String> {
        Ok(self.clone())
    }
}

/// Runs inference requests; [`Inference::cancel_all`] ends every run in
/// flight.
pub struct Inference {
    transport: Transport,
    long_cache: bool,
    generation: watch::Sender<u64>,
}

impl Default for Inference {
    fn default() -> Self {
        Self::new()
    }
}

impl Inference {
    /// Reads `PI_CACHE_RETENTION` (pi-ai's prompt-cache switch) once.
    pub fn new() -> Self {
        let long = std::env::var("PI_CACHE_RETENTION").is_ok_and(|value| value == "long");
        Self::with_cache_retention(long)
    }

    /// Whether requests ask providers to keep their cache for longer, which
    /// costs more where writes are charged.
    pub fn long_cache_retention(&self) -> bool {
        self.long_cache
    }

    /// As [`Inference::new`], with `PI_CACHE_RETENTION=long` given explicitly.
    pub fn with_cache_retention(long: bool) -> Self {
        // ring, not aws-lc: no C toolchain for cmake/NASM, smaller binary.
        let _ = rustls::crypto::ring::default_provider().install_default();
        let client = crate::proxy::apply(reqwest::Client::builder())
            .expect("the proxy variables were checked at startup")
            .build()
            .expect("the HTTP client builds with the ring provider installed");
        Self {
            transport: Transport::new(client, long),
            long_cache: long,
            generation: watch::Sender::new(0),
        }
    }

    /// `cancelAll`: configuration and account changes invalidate in-flight
    /// requests, which end as aborted ("Model request cancelled").
    pub fn cancel_all(&self) {
        self.generation.send_modify(|generation| *generation += 1);
    }

    /// `GatewayInference.run`. Errors are folded into the message
    /// (`stopReason: "error"`); dropping the future aborts the HTTP request.
    pub async fn run<R: Resolve>(
        &self,
        resolver: &R,
        request: &InferenceRequest,
        node_id: &str,
        on_delta: &mut (dyn FnMut(&AssistantDelta, &AssistantMessage) + Send),
    ) -> AssistantMessage {
        let mut ignore_usage = |_: &Usage| {};
        self.run_with_usage(resolver, request, node_id, on_delta, &mut ignore_usage)
            .await
    }

    /// As [`Inference::run`], also observing every usage report the provider
    /// makes, including one that arrives before any content delta.
    pub async fn run_with_usage<R: Resolve>(
        &self,
        resolver: &R,
        request: &InferenceRequest,
        node_id: &str,
        on_delta: &mut (dyn FnMut(&AssistantDelta, &AssistantMessage) + Send),
        on_usage: &mut (dyn FnMut(&Usage) + Send),
    ) -> AssistantMessage {
        let mut cancel = self.generation.subscribe();
        let mut message = assistant(
            "",
            &request.provider_name,
            &request.model_id,
            StopReason::Error,
        );
        let fail = |mut message: AssistantMessage, cancel: &watch::Receiver<u64>, error: &str| {
            let aborted = cancel.has_changed().unwrap_or(true);
            message.stop_reason = if aborted {
                StopReason::Aborted
            } else {
                StopReason::Error
            };
            message.error_message = Some(if aborted {
                CANCELLED.to_owned()
            } else {
                safe_inference_error(error)
            });
            message
        };
        if cancel.has_changed().unwrap_or(true) {
            return fail(message, &cancel, "Aborted");
        }
        let resolved = tokio::select! {
            biased;
            resolved = resolver.resolve(&request.provider_name, &request.model_id) => Some(resolved),
            // `changed()` marks the value seen, so `fail` would no longer see it.
            _ = cancel.changed() => None,
        };
        let resolved = match resolved {
            Some(Ok(resolved)) => resolved,
            Some(Err(error)) => return fail(message, &cancel, &error),
            None => {
                message.stop_reason = StopReason::Aborted;
                message.error_message = Some(CANCELLED.to_owned());
                return message;
            }
        };
        let (provider, model) = (&resolved.provider, &resolved.model);
        if cancel.has_changed().unwrap_or(true) {
            return fail(message, &cancel, "Aborted");
        }
        // The one way out for every transport: nothing is built or sent.
        if carries_claude_token(provider, model, resolved.api_key.as_deref()) {
            return fail(message, &cancel, CLAUDE_TOKEN_REFUSED);
        }
        let api = model.api.unwrap_or(provider.api);
        // The official ChatGPT sign-in's requests are Responses requests to
        // the public API, whatever protocol the catalog gives its models.
        let chatgpt_plan = api == ModelApi::OpenaiCodexResponses
            && provider.compat.get(PLAN_COMPAT).and_then(Value::as_bool) == Some(true);
        let wire = if chatgpt_plan {
            ModelApi::OpenaiResponses
        } else {
            api
        };
        message.api = api_name(wire).to_owned();
        let use_pi = provider
            .pi_provider
            .as_deref()
            .is_some_and(|p| !p.is_empty())
            || model.api.is_some()
            || !matches!(
                provider.api,
                ModelApi::OpenaiChat | ModelApi::AnthropicMessages
            );
        let route = match (use_pi, api) {
            (false, _) if provider.api == ModelApi::OpenaiChat => Route::Chat,
            (false, _) => Route::NativeAnthropic,
            (true, ModelApi::OpenaiChat | ModelApi::OpenaiCompletions) => Route::Completions,
            (true, ModelApi::AnthropicMessages) => Route::Anthropic,
            (true, ModelApi::OpenaiResponses) => Route::Responses,
            (true, ModelApi::OpenaiCodexResponses) if chatgpt_plan => Route::ChatGptPlan,
            (true, ModelApi::OpenaiCodexResponses) => Route::Codex,
        };
        let session_id = cache_identity(node_id, &request.session_id, &request.provider_name);
        let codex_user_agent = if matches!(route, Route::Codex) {
            user_agent()
        } else {
            String::new()
        };
        let mut endpoint =
            ResolvedEndpoint::from_legacy(route, &request.provider_name, provider, model);
        endpoint.api = wire;
        let runtime_model = ResolvedModel::from(model);
        // These APIs have no unsolicited tool-result role. Keep the origin in
        // the payload for every route without inventing a preceding tool call.
        // On the pi completions route a model that takes no images is shown a
        // placeholder in the tool result itself, so nothing moves for it. The
        // native chat route sends images whatever the model's input says.
        let messages = provenance::for_provider(
            &request.messages,
            node_id,
            &request.session_id,
            match route {
                Route::Chat => true,
                Route::Completions => model.input.iter().any(|input| input == "image"),
                _ => false,
            },
        );
        let stream_request = RunRequest {
            provider_name: &request.provider_name,
            endpoint: &endpoint,
            model: &runtime_model,
            auth: resolved.api_key.as_deref().map_or(Auth::None, Auth::Key),
            context: Context {
                system_prompt: &request.system_prompt,
                messages: &messages,
                tools: &request.tools,
            },
            options: RequestOptions {
                thinking: if model.reasoning {
                    request.thinking
                } else {
                    ThinkingLevel::Off
                },
                session_id: &session_id,
                codex_user_agent: &codex_user_agent,
                text_verbosity: reply_detail(request.purpose, resolved.text_verbosity),
                max_tokens: request.max_tokens,
                tool_choice: request.tool_choice,
                resolve_variable: &|name| std::env::var(name).ok(),
            },
        };
        let native = matches!(route, Route::Chat | Route::NativeAnthropic);
        let outcome = self
            .transport
            .run_request_with_usage(route, &stream_request, cancel, on_delta, on_usage)
            .await;
        let (status, diagnostics) = match &outcome.termination {
            Termination::Failed(error) => (error.status(), error.diagnostics().map(str::to_owned)),
            _ => (None, None),
        };
        let mut message = outcome.into_legacy_message();
        // Native errors may contain upstream bodies; only fixed classifications
        // leave the gateway. Pi paths retain their compatibility classifications.
        if native
            && message.stop_reason != StopReason::Aborted
            && let Some(error) = message.error_message.as_ref().filter(|e| !e.is_empty())
        {
            message.error_message = Some(safe_inference_error(error));
        }
        if message.stop_reason == StopReason::Error {
            if let Some(own) = status.and_then(|status| {
                let body = diagnostics.as_deref().unwrap_or_default();
                unavailable_message(status, body, &model.id)
            }) {
                message.error_message = Some(own.to_owned());
            }
            let secrets: Vec<&str> = resolved
                .api_key
                .as_deref()
                .into_iter()
                .chain(endpoint.headers.values().map(String::as_str))
                .collect();
            if let Some(explained) = message
                .error_message
                .as_deref()
                .zip(diagnostics.as_deref())
                .and_then(|(error, body)| with_provider_reason(error, body, &secrets))
            {
                message.error_message = Some(explained);
            }
        }
        message
    }
}

#[cfg(test)]
mod fingerprint_tests {
    use super::*;

    #[test]
    fn the_cache_identity_is_short_and_stable() {
        let node = "n".repeat(64);
        let key = cache_identity(&node, "0123456789abcdef", "a provider with a long name");
        assert_eq!(key.len(), 37);
        assert_eq!(
            key,
            cache_identity(&node, "0123456789abcdef", "a provider with a long name")
        );
        for other in [
            cache_identity("other", "0123456789abcdef", "a provider with a long name"),
            cache_identity(&node, "fedcba9876543210", "a provider with a long name"),
            cache_identity(&node, "0123456789abcdef", "another"),
        ] {
            assert_ne!(key, other);
        }
    }

    #[test]
    fn codex_fingerprint_preserves_the_pi_format() {
        let agent = user_agent();
        assert_eq!(
            agent,
            format!("pi ({} {}; {})", node_platform(), os_release(), node_arch())
        );
        assert!(agent.starts_with("pi ("), "{agent}");
        assert!(agent.ends_with(')'), "{agent}");
        #[cfg(target_os = "linux")]
        if let Ok(release) = std::fs::read_to_string("/proc/sys/kernel/osrelease") {
            assert!(agent.contains(release.trim()), "{agent}");
        }
        #[cfg(target_arch = "x86_64")]
        assert!(agent.ends_with("; x64)"), "{agent}");
        #[cfg(target_arch = "aarch64")]
        assert!(agent.ends_with("; arm64)"), "{agent}");
    }
}
