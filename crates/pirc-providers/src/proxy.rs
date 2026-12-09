//! The one outbound proxy rule of the gateway.
//!
//! Every HTTP connection the gateway makes (model calls, provider logins and
//! the model probe, web search, Web Push, update checks) starts from
//! [`apply`] and so follows the same rule:
//!
//! - https requests use `HTTPS_PROXY` (or `https_proxy`), http requests use
//!   `HTTP_PROXY` (or `http_proxy`); when the scheme's own variable is unset,
//!   `ALL_PROXY` (or `all_proxy`) is used for it. The upper-case name wins
//!   over the lower-case one; an empty value counts as unset.
//! - `NO_PROXY` (or `no_proxy`) lists hosts that are connected to directly.
//! - Loopback (`localhost`, `127.0.0.0/8`, `::1`) is always connected to
//!   directly, whatever the variables say, so a proxy in the environment can
//!   never capture the gateway's own or a test's local traffic.
//! - A value with no scheme (`proxy.example:3128`) means `http://`. Only
//!   `http://` and `https://` proxies are supported. A value that is not such
//!   a URL is an error, never a silent direct connection: [`check`] reports
//!   it at startup, naming the variable (not its value, which may carry
//!   credentials).
//!
//! The connection to a node is a websocket the node opens itself and does not
//! use a proxy.

const LOOPBACK: &str = "localhost,127.0.0.0/8,::1";

/// The proxy settings read from an environment.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ProxySettings {
    https: Option<String>,
    http: Option<String>,
    no_proxy: String,
}

impl ProxySettings {
    /// Reads the settings through `get` (a process environment lookup, or a
    /// test's). The first invalid variable is returned, by name.
    pub fn from_lookup(get: &dyn Fn(&str) -> Option<String>) -> Result<Self, String> {
        let variable = |names: &[&'static str]| {
            names.iter().find_map(|&name| {
                get(name)
                    .map(|value| value.trim().to_owned())
                    .filter(|value| !value.is_empty())
                    .map(|value| (name, value))
            })
        };
        let proxy = |names: &[&'static str]| -> Result<Option<String>, String> {
            let Some((name, value)) = variable(names) else {
                return Ok(None);
            };
            let url = if value.contains("://") {
                value
            } else {
                format!("http://{value}")
            };
            match reqwest::Url::parse(&url) {
                Ok(parsed)
                    if matches!(parsed.scheme(), "http" | "https") && parsed.host().is_some() =>
                {
                    Ok(Some(url))
                }
                _ => Err(format!(
                    "{name} is not a valid proxy URL (expected http://host:port or \
                     https://host:port); fix or unset it"
                )),
            }
        };
        let https = proxy(&["HTTPS_PROXY", "https_proxy", "ALL_PROXY", "all_proxy"])?;
        let http = proxy(&["HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"])?;
        let no_proxy = match variable(&["NO_PROXY", "no_proxy"]) {
            Some((_, list)) => format!("{list},{LOOPBACK}"),
            None => LOOPBACK.to_owned(),
        };
        Ok(Self {
            https,
            http,
            no_proxy,
        })
    }

    /// Reads the process environment.
    pub fn from_env() -> Result<Self, String> {
        Self::from_lookup(&|name| std::env::var(name).ok())
    }

    /// The proxy URL for `scheme` (`http` or `https`), when there is one.
    pub fn proxy_for(&self, scheme: &str) -> Option<&str> {
        match scheme {
            "https" => self.https.as_deref(),
            "http" => self.http.as_deref(),
            _ => None,
        }
    }

    /// `builder`, connecting by these settings. Its other settings are kept.
    pub fn apply(&self, builder: reqwest::ClientBuilder) -> Result<reqwest::ClientBuilder, String> {
        let mut builder = builder.no_proxy();
        let exceptions = reqwest::NoProxy::from_string(&self.no_proxy);
        let invalid = |error: reqwest::Error| format!("proxy setting: {}", error.without_url());
        if let Some(url) = &self.https {
            let proxy = reqwest::Proxy::https(url).map_err(invalid)?;
            builder = builder.proxy(proxy.no_proxy(exceptions.clone()));
        }
        if let Some(url) = &self.http {
            let proxy = reqwest::Proxy::http(url).map_err(invalid)?;
            builder = builder.proxy(proxy.no_proxy(exceptions));
        }
        Ok(builder)
    }
}

/// Refuses an invalid proxy variable in the process environment. The gateway
/// calls this before it starts, so [`apply`] cannot fail later.
pub fn check() -> Result<(), String> {
    ProxySettings::from_env().map(|_| ())
}

/// `builder`, connecting by the rule above, from the process environment.
pub fn apply(builder: reqwest::ClientBuilder) -> Result<reqwest::ClientBuilder, String> {
    ProxySettings::from_env()?.apply(builder)
}

#[cfg(test)]
mod tests;
