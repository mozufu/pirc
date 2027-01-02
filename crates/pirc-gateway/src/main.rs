//! `pirc-gateway`, rewritten in Rust (docs/development/historical-records.md): the
//! central daemon. It authenticates browsers (forward auth), indexes
//! sessions, buffers their events and routes every session request to the
//! node that owns it. It never runs agents, terminals or workspace
//! inspection itself.

mod agent_ops;
mod agent_preferences;
mod antigravity;
mod app;
mod auth;
mod backends;
mod calendar;
mod capabilities;
mod chat_files;
mod checkpoints;
mod claude_code;
mod clients;
mod conversation_bindings;
mod conversation_submissions;
mod db;
mod device_revocations;
mod devices;
mod dispatch;
mod error;
mod events;
mod external;
mod features;
mod files;
mod hints;
mod host_folders;
mod http;
mod images;
mod interaction_answers;
mod log;
mod management;
mod me;
mod memory;
mod memory_records;
mod node_events;
mod nodes;
mod pots;
mod proposals;
mod push;
mod reader;
mod request_log;
mod request_shape;
mod response_types;
mod routes;
mod run_checks;
mod schedules;
mod slots;
mod sockets;
mod standalone_work;
mod sweeps;
#[cfg(test)]
mod test_support;
mod trash;
mod updates;
mod upload_references;
mod usage;
mod util;
mod web_search;
mod workspace_removal;
mod ws;

use std::net::SocketAddr;
use std::process::ExitCode;
use std::sync::Arc;

use pirc_config::{Env, GatewayConfig};

use crate::db::{Db, Store};

const USAGE: &str = "Usage: pirc-gateway [--help | --version | modes --print-defaults]\n\nStarts the gateway with no arguments. Configuration is read from the environment.\n";

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.as_slice() == ["modes", "--print-defaults"] {
        for (name, text) in pirc_config::modes::DEFAULT_MODE_FILES {
            println!("# {name}\n{text}");
        }
        return ExitCode::SUCCESS;
    }
    if args.len() > 1 {
        eprint!("Unknown argument: {}\n\n{USAGE}", args[1]);
        return ExitCode::from(2);
    }
    match args.first().map(String::as_str) {
        Some("version" | "--version") => {
            println!("{}", env!("CARGO_PKG_VERSION"));
            return ExitCode::SUCCESS;
        }
        Some("help" | "--help" | "-h") => {
            print!("{USAGE}");
            return ExitCode::SUCCESS;
        }
        Some(other) => {
            eprint!("Unknown command: {other}\n\n{USAGE}");
            return ExitCode::from(2);
        }
        None => {}
    }
    let config = match GatewayConfig::load(&Env::from_process()) {
        Ok(config) => config,
        Err(error) => {
            eprintln!("pirc-gateway: {error}");
            return ExitCode::FAILURE;
        }
    };
    log::init_file(config.log_dir.as_deref(), log::FILE);
    log::log_panics();
    let runtime = match tokio::runtime::Builder::new_multi_thread()
        .enable_all()
        .build()
    {
        Ok(runtime) => runtime,
        Err(error) => {
            eprintln!("pirc-gateway: cannot start the runtime: {error}");
            return ExitCode::FAILURE;
        }
    };
    let code = match runtime.block_on(run(config, Env::from_process())) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("pirc-gateway: {error}");
            ExitCode::FAILURE
        }
    };
    log::flush();
    code
}

async fn run(config: GatewayConfig, env: Env) -> Result<(), String> {
    // Every outbound client follows one proxy rule; an invalid variable
    // refuses the start here rather than silently connecting directly.
    pirc_providers::proxy::check()?;
    pirc_config::registry::register_gateway(&config, &env)
        .map_err(|error| format!("cannot register gateway private directories: {error}"))?;
    // An invalid models file at startup is fatal; a missing one means no
    // providers. It is read before the database is opened and recovered, so
    // a bad file fails at once with its own message.
    let models = pirc_providers::load_models_file(
        &config.models_file,
        &|name| env.get(name).map(str::to_owned),
        &env.home(),
    )?
    .unwrap_or_else(app::empty_models);
    // Everything that can be refused is checked, and the state directory and
    // the port are taken, before the database is opened: a start that fails
    // (a second Gateway among them) changes and recovers nothing.
    pirc_config::modes::initialize_modes(&config.modes_dir).map_err(|e| e.to_string())?;
    let catalog = pirc_config::modes::load_modes(&config.modes_dir).map_err(|e| e.to_string())?;
    for warning in &catalog.warnings {
        log::warn(&warning.to_string());
    }
    let default_database = config.state_dir.join("gateway.sqlite");
    if default_database != config.database_path {
        db::refuse_earlier_database(&default_database)?;
    }
    let _state = lock_state(&config.state_dir)?;
    let (host, port) = (config.host.clone(), config.port);
    let listener = tokio::net::TcpListener::bind((host.as_str(), port))
        .await
        .map_err(|error| format!("cannot listen on {}:{}: {error}", host, port))?;
    let db = Arc::new(Db::open(&config.database_path)?);
    let recovery = db
        .lock()
        .recover_startup()
        .map_err(|error| format!("startup recovery: {error}"))?;
    log::info(&format!(
        "daemon startup recovery complete: {}",
        serde_json::to_string(&recovery).unwrap_or_default()
    ));
    if config.auth.proxy_secret.is_none() {
        log::warn(
            "PIRC_PROXY_SECRET_REQUIRED=false: running without a proxy secret, so any process that \
             can reach the gateway port from a trusted proxy address (PIRC_TRUSTED_PROXIES) can \
             claim to be any allowed user. Use this only for development.",
        );
    }
    let backends = pirc_providers::backends::BackendService::open(&config.state_dir, models)?;
    if backends.erased_claude_sign_in() {
        log::info(
            "the Claude subscription sign-in was removed from pirc: its saved credentials were \
             erased",
        );
    }
    let app = app::App::try_new(config, db, backends, catalog).map_err(|e| e.to_string())?;
    app.warn_refused_models();
    features::start(&app)?;
    app.devices.start_sweeper();
    run_checks::start(&app);
    device_revocations::start_retry(&app);
    conversation_submissions::start_cleanup(&app);
    conversation_bindings::transitions::start_recovery(&app);
    let address = listener
        .local_addr()
        .map_err(|error| format!("listener address: {error}"))?;
    tokio::spawn(reload_on_hangup(app.clone()));
    log::info_event("listening", format!("listening on http://{address}")).emit();
    axum::serve(
        listener,
        app::router(app.clone()).into_make_service_with_connect_info::<SocketAddr>(),
    )
    .with_graceful_shutdown({
        let app = app.clone();
        async move {
            shutdown().await;
            app.backends.close();
            app.inference.cancel_all();
            app.nodes.close_all();
        }
    })
    .await
    .map_err(|error| format!("server failed: {error}"))
}

/// The state directory, held while this Gateway runs.
fn lock_state(state_dir: &std::path::Path) -> Result<std::fs::File, String> {
    use std::os::unix::fs::{DirBuilderExt, OpenOptionsExt};
    let failed = |error: std::io::Error| {
        format!(
            "cannot lock the state directory {}: {error}",
            state_dir.display()
        )
    };
    std::fs::DirBuilder::new()
        .recursive(true)
        .mode(0o700)
        .create(state_dir)
        .map_err(failed)?;
    let file = std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .mode(0o600)
        .open(state_dir.join("gateway.lock"))
        .map_err(failed)?;
    match file.try_lock() {
        Ok(()) => Ok(file),
        Err(std::fs::TryLockError::WouldBlock) => Err(format!(
            "another pirc-gateway is running on the state directory {}",
            state_dir.display()
        )),
        Err(std::fs::TryLockError::Error(error)) => Err(failed(error)),
    }
}

/// SIGHUP reloads model and mode catalogs independently.
async fn reload_on_hangup(app: app::AppState) {
    use tokio::signal::unix::{SignalKind, signal};
    let Ok(mut hangup) = signal(SignalKind::hangup()) else {
        return;
    };
    while hangup.recv().await.is_some() {
        log::info("SIGHUP: reloading models and modes");
        app.reload_models();
        app.reload_modes();
    }
}

/// SIGINT or SIGTERM.
async fn shutdown() {
    use tokio::signal::unix::{SignalKind, signal};
    let (Ok(mut interrupt), Ok(mut terminate)) = (
        signal(SignalKind::interrupt()),
        signal(SignalKind::terminate()),
    ) else {
        return std::future::pending().await;
    };
    let name = tokio::select! {
        _ = interrupt.recv() => "SIGINT",
        _ = terminate.recv() => "SIGTERM",
    };
    log::info_event("shutting_down", format!("{name}: shutting down")).emit();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn an_invalid_models_file_fails_before_the_database_is_opened() {
        let dir = tempfile::tempdir().unwrap();
        let state = dir.path().join("state");
        let models = dir.path().join("models.json");
        std::fs::write(&models, "{ not json").unwrap();
        let env = Env::new(
            [
                (
                    "PIRC_NODE_TOKENS",
                    r#"{"node":"0123456789abcdef0123456789abcdef"}"#,
                ),
                ("PIRC_TRUSTED_PROXIES", "127.0.0.1"),
                ("PIRC_PROXY_SECRET_REQUIRED", "false"),
                ("PIRC_ALLOWED_ORIGINS", "https://a.example"),
                ("PIRC_ALLOWED_HOSTS", "a.example"),
                ("PIRC_ALLOWED_USERS", "alice"),
                ("PIRC_STATE_DIR", state.to_str().unwrap()),
                ("PIRC_CONFIG_DIR", dir.path().to_str().unwrap()),
                ("PIRC_MODELS_FILE", models.to_str().unwrap()),
                ("HOME", dir.path().to_str().unwrap()),
            ],
            dir.path(),
        );
        let config = GatewayConfig::load(&env).unwrap();
        let database = config.database_path.clone();
        let error = run(config, env).await.unwrap_err();
        assert!(
            error.starts_with(&format!("Invalid JSON in {}: ", models.display())),
            "{error}"
        );
        assert!(!database.exists(), "startup recovery must not have run");
    }

    #[tokio::test]
    async fn a_start_that_fails_leaves_the_database_alone() {
        let dir = tempfile::tempdir().unwrap();
        let state = dir.path().join("state");
        let taken = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let port = taken.local_addr().unwrap().port().to_string();
        let env = Env::new(
            [
                (
                    "PIRC_NODE_TOKENS",
                    r#"{"node":"0123456789abcdef0123456789abcdef"}"#,
                ),
                ("PIRC_TRUSTED_PROXIES", "127.0.0.1"),
                ("PIRC_PROXY_SECRET_REQUIRED", "false"),
                ("PIRC_ALLOWED_ORIGINS", "https://a.example"),
                ("PIRC_ALLOWED_HOSTS", "a.example"),
                ("PIRC_ALLOWED_USERS", "alice"),
                ("PIRC_HOST", "127.0.0.1"),
                ("PIRC_PORT", port.as_str()),
                ("PIRC_STATE_DIR", state.to_str().unwrap()),
                ("PIRC_CONFIG_DIR", dir.path().to_str().unwrap()),
                ("HOME", dir.path().to_str().unwrap()),
            ],
            dir.path(),
        );
        let config = GatewayConfig::load(&env).unwrap();
        let error = run(config.clone(), env.clone()).await.unwrap_err();
        assert!(error.starts_with("cannot listen on"), "{error}");
        assert!(!config.database_path.exists());
        // A second Gateway on the same state directory.
        let _first = lock_state(&config.state_dir).unwrap();
        let error = run(config.clone(), env).await.unwrap_err();
        assert!(error.contains("another pirc-gateway"), "{error}");
        assert!(!config.database_path.exists());
    }
}
