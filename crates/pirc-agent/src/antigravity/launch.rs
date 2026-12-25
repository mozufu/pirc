//! `agy`'s command line and its environment.

use std::ffi::OsString;
use std::path::Path;

/// Variables `agy` gets from the adapter's environment besides the
/// operator's `env` entries: who it runs as, and what the sandbox set for
/// the network and its temporary files. The session bus and the runtime
/// directory are not among them: the system keyring stays closed.
const KEPT: &[&str] = &[
    "USER",
    "LOGNAME",
    "PATH",
    "LANG",
    "LC_ALL",
    "TZ",
    "TERM",
    "TMPDIR",
    "SANDBOX_RUNTIME",
    "SSL_CERT_FILE",
    "SSL_CERT_DIR",
    "NIX_SSL_CERT_FILE",
    // The sandbox's proxy.
    "NO_PROXY",
    "no_proxy",
    "HTTP_PROXY",
    "HTTPS_PROXY",
    "http_proxy",
    "https_proxy",
    "ALL_PROXY",
    "all_proxy",
    "GRPC_PROXY",
    "grpc_proxy",
    "FTP_PROXY",
    "ftp_proxy",
    "RSYNC_PROXY",
    "DOCKER_HTTP_PROXY",
    "DOCKER_HTTPS_PROXY",
    "CLOUDSDK_PROXY_TYPE",
    "CLOUDSDK_PROXY_ADDRESS",
    "CLOUDSDK_PROXY_PORT",
    "CLOUDSDK_PROXY_USERNAME",
    "CLOUDSDK_PROXY_PASSWORD",
    "GIT_CONFIG_GLOBAL",
    "GIT_CONFIG_PARAMETERS",
    "GIT_SSH_COMMAND",
    // The sandbox's private caches.
    "XDG_CACHE_HOME",
    "CARGO_HOME",
    "BUN_INSTALL_CACHE_DIR",
    "npm_config_cache",
    "NPM_CONFIG_CACHE",
    "YARN_CACHE_FOLDER",
    "PIP_CACHE_DIR",
    "GOCACHE",
    "GOMODCACHE",
    "GRADLE_USER_HOME",
];

/// The variables that would lead to the system keyring or away from the
/// home pirc keeps.
const CLOSED: &[&str] = &[
    "DBUS_SESSION_BUS_ADDRESS",
    "XDG_RUNTIME_DIR",
    "XDG_CONFIG_HOME",
    "XDG_DATA_HOME",
    "XDG_STATE_HOME",
];

/// Whether a variable never reaches `agy`.
fn removed(name: &str) -> bool {
    name.starts_with("PIRC_") || CLOSED.contains(&name)
}

/// `agy`'s environment from the adapter's and the operator's `env` entries of
/// the node's `config.json`. Its home and its updater are pirc's to set.
pub fn environment(
    inherited: impl IntoIterator<Item = (String, String)>,
    configured: &[(String, String)],
    home: &Path,
) -> Vec<(String, String)> {
    let inherited: Vec<(String, String)> = inherited.into_iter().collect();
    // The commands of a conversation keep the user's git identity.
    let git = inherited
        .iter()
        .find(|(name, _)| name == "HOME")
        .map(|(_, home)| Path::new(home).join(".gitconfig"))
        .filter(|path| path.is_file());
    let mut env: Vec<(String, String)> = inherited
        .into_iter()
        .filter(|(name, _)| KEPT.contains(&name.as_str()))
        .collect();
    if let Some(git) = git.as_deref().and_then(Path::to_str)
        && !env.iter().any(|(name, _)| name == "GIT_CONFIG_GLOBAL")
    {
        env.push(("GIT_CONFIG_GLOBAL".to_owned(), git.to_owned()));
    }
    let forced = [
        ("HOME".to_owned(), home.display().to_string()),
        ("AGY_CLI_DISABLE_AUTO_UPDATE".to_owned(), "true".to_owned()),
    ];
    for (name, value) in configured.iter().cloned().chain(forced) {
        env.retain(|(kept, _)| *kept != name);
        env.push((name, value));
    }
    env.retain(|(name, _)| !removed(name));
    env
}

/// The certificate list that comes with macOS.
pub const MACOS_CERTIFICATES: &str = "/etc/ssl/cert.pem";

/// Name `list` as `agy`'s certificate list unless `env` names one: inside
/// the macOS sandbox it cannot ask the system's trust service, and without a
/// list no connection is accepted.
pub fn with_certificates(
    mut env: Vec<(String, String)>,
    list: Option<&str>,
) -> Vec<(String, String)> {
    let named = env
        .iter()
        .any(|(name, value)| name.starts_with("SSL_CERT_") && !value.is_empty());
    if let Some(list) = list
        && !named
    {
        env.retain(|(name, _)| name != "SSL_CERT_FILE");
        env.push(("SSL_CERT_FILE".to_owned(), list.to_owned()));
    }
    env
}

/// The command line of a conversation. Never
/// `--dangerously-skip-permissions`.
pub fn arguments() -> Vec<OsString> {
    ["acp", "--disable-telemetry"]
        .into_iter()
        .map(OsString::from)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_home_is_pircs_and_the_keyring_has_no_address() {
        let pair = |name: &str, value: &str| (name.to_owned(), value.to_owned());
        let env = environment(
            [
                pair("HOME", "/home/alice"),
                pair("PATH", "/usr/bin"),
                pair("DBUS_SESSION_BUS_ADDRESS", "unix:path=/run/user/1000/bus"),
                pair("XDG_RUNTIME_DIR", "/run/user/1000"),
                pair("PIRC_NODE_TOKEN", "t"),
                pair("GEMINI_API_KEY", "not passed on"),
            ],
            &[
                pair("HOME", "/elsewhere"),
                pair("DBUS_SESSION_BUS_ADDRESS", "x"),
            ],
            Path::new("/state/antigravity/home"),
        );
        assert_eq!(
            env,
            vec![
                pair("PATH", "/usr/bin"),
                pair("HOME", "/state/antigravity/home"),
                pair("AGY_CLI_DISABLE_AUTO_UPDATE", "true"),
            ]
        );
        assert_eq!(arguments(), ["acp", "--disable-telemetry"]);
    }

    #[test]
    fn a_certificate_list_is_named_unless_the_operator_named_one() {
        let env = |name: &str, value: &str| vec![(name.to_owned(), value.to_owned())];
        assert_eq!(with_certificates(Vec::new(), None), Vec::new());
        let list = env("SSL_CERT_FILE", MACOS_CERTIFICATES);
        for unset in [Vec::new(), env("SSL_CERT_FILE", "")] {
            assert_eq!(with_certificates(unset, Some(MACOS_CERTIFICATES)), list);
        }
        for own in [
            env("SSL_CERT_FILE", "/own.pem"),
            env("SSL_CERT_DIR", "/certs"),
        ] {
            assert_eq!(
                with_certificates(own.clone(), Some(MACOS_CERTIFICATES)),
                own
            );
        }
    }
}
