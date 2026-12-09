use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;

use super::*;

fn settings(vars: &[(&str, &str)]) -> Result<ProxySettings, String> {
    let map: HashMap<String, String> = vars
        .iter()
        .map(|(name, value)| ((*name).to_owned(), (*value).to_owned()))
        .collect();
    ProxySettings::from_lookup(&|name| map.get(name).cloned())
}

fn pair(vars: &[(&str, &str)]) -> (Option<String>, Option<String>) {
    let settings = settings(vars).unwrap();
    (
        settings.proxy_for("https").map(str::to_owned),
        settings.proxy_for("http").map(str::to_owned),
    )
}

#[test]
fn no_variables_means_no_proxy() {
    assert_eq!(pair(&[]), (None, None));
}

#[test]
fn scheme_specific_variables_beat_all_proxy() {
    let (https, http) = pair(&[
        ("HTTPS_PROXY", "http://secure.example:1"),
        ("HTTP_PROXY", "http://plain.example:2"),
        ("ALL_PROXY", "http://all.example:3"),
    ]);
    assert_eq!(https.as_deref(), Some("http://secure.example:1"));
    assert_eq!(http.as_deref(), Some("http://plain.example:2"));
}

#[test]
fn all_proxy_fills_in_for_both_schemes() {
    let (https, http) = pair(&[("ALL_PROXY", "http://all.example:3")]);
    assert_eq!(https.as_deref(), Some("http://all.example:3"));
    assert_eq!(http.as_deref(), Some("http://all.example:3"));
    // Only the unset scheme falls back.
    let (https, http) = pair(&[
        ("HTTPS_PROXY", "http://secure.example:1"),
        ("all_proxy", "http://all.example:3"),
    ]);
    assert_eq!(https.as_deref(), Some("http://secure.example:1"));
    assert_eq!(http.as_deref(), Some("http://all.example:3"));
}

#[test]
fn lowercase_names_work_and_uppercase_wins() {
    let (https, http) = pair(&[
        ("https_proxy", "http://lower.example:1"),
        ("http_proxy", "http://lower.example:2"),
    ]);
    assert_eq!(https.as_deref(), Some("http://lower.example:1"));
    assert_eq!(http.as_deref(), Some("http://lower.example:2"));
    let (https, _) = pair(&[
        ("https_proxy", "http://lower.example:1"),
        ("HTTPS_PROXY", "http://upper.example:1"),
    ]);
    assert_eq!(https.as_deref(), Some("http://upper.example:1"));
}

#[test]
fn empty_values_count_as_unset() {
    let (https, http) = pair(&[
        ("HTTPS_PROXY", ""),
        ("https_proxy", "  "),
        ("HTTP_PROXY", ""),
        ("ALL_PROXY", ""),
        ("all_proxy", "http://all.example:3"),
    ]);
    // An empty upper-case value does not hide a lower-case one.
    assert_eq!(https.as_deref(), Some("http://all.example:3"));
    assert_eq!(http.as_deref(), Some("http://all.example:3"));
    assert_eq!(
        pair(&[("HTTPS_PROXY", ""), ("ALL_PROXY", "")]),
        (None, None)
    );
}

#[test]
fn a_value_without_a_scheme_is_http() {
    let (https, _) = pair(&[("HTTPS_PROXY", "proxy.example:3128")]);
    assert_eq!(https.as_deref(), Some("http://proxy.example:3128"));
}

#[test]
fn no_proxy_extends_the_always_exempt_loopback() {
    assert_eq!(settings(&[]).unwrap().no_proxy, LOOPBACK);
    assert_eq!(
        settings(&[("NO_PROXY", "internal.example,10.0.0.0/8")])
            .unwrap()
            .no_proxy,
        format!("internal.example,10.0.0.0/8,{LOOPBACK}")
    );
    assert_eq!(
        settings(&[("no_proxy", "lower.example")]).unwrap().no_proxy,
        format!("lower.example,{LOOPBACK}")
    );
    assert_eq!(
        settings(&[("NO_PROXY", ""), ("no_proxy", "lower.example")])
            .unwrap()
            .no_proxy,
        format!("lower.example,{LOOPBACK}")
    );
}

#[test]
fn an_invalid_proxy_is_refused_by_variable_name_without_its_value() {
    for (vars, name) in [
        (
            vec![("HTTPS_PROXY", "socks5://user:secret@host:1080")],
            "HTTPS_PROXY",
        ),
        (vec![("http_proxy", "ftp://user:secret@host")], "http_proxy"),
        (vec![("ALL_PROXY", "http://")], "ALL_PROXY"),
        (vec![("HTTP_PROXY", "http://bad host:1")], "HTTP_PROXY"),
    ] {
        let error = settings(&vars).unwrap_err();
        assert!(error.starts_with(name), "{error}");
        assert!(!error.contains("secret"), "{error}");
    }
}

/// A fake HTTP proxy: records each request line and answers it (a `CONNECT`
/// is refused, which is enough to see that it arrived).
async fn fake_proxy() -> (u16, Arc<Mutex<Vec<String>>>) {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    let seen = Arc::new(Mutex::new(Vec::new()));
    let log = seen.clone();
    tokio::spawn(async move {
        loop {
            let Ok((mut stream, _)) = listener.accept().await else {
                return;
            };
            let log = log.clone();
            tokio::spawn(async move {
                let mut request = Vec::new();
                let mut chunk = [0u8; 1024];
                while !request.windows(4).any(|window| window == b"\r\n\r\n") {
                    match stream.read(&mut chunk).await {
                        Ok(0) | Err(_) => return,
                        Ok(read) => request.extend_from_slice(&chunk[..read]),
                    }
                }
                let text = String::from_utf8_lossy(&request).into_owned();
                let line = text.lines().next().unwrap_or_default().to_owned();
                let reply = if line.starts_with("CONNECT ") {
                    "HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                } else {
                    "HTTP/1.1 200 OK\r\nContent-Length: 9\r\nConnection: close\r\n\r\nvia-proxy"
                };
                log.lock().unwrap().push(line);
                let _ = stream.write_all(reply.as_bytes()).await;
            });
        }
    });
    (port, seen)
}

/// A fake origin on `address` that answers `direct`.
async fn fake_origin(address: &str) -> Option<u16> {
    let listener = TcpListener::bind(address).await.ok()?;
    let port = listener.local_addr().unwrap().port();
    tokio::spawn(async move {
        loop {
            let Ok((mut stream, _)) = listener.accept().await else {
                return;
            };
            tokio::spawn(async move {
                let mut chunk = [0u8; 1024];
                let _ = stream.read(&mut chunk).await;
                let _ = stream
                    .write_all(
                        b"HTTP/1.1 200 OK\r\nContent-Length: 6\r\nConnection: close\r\n\r\ndirect",
                    )
                    .await;
            });
        }
    });
    Some(port)
}

fn client(vars: &[(&str, &str)]) -> reqwest::Client {
    let _ = rustls::crypto::ring::default_provider().install_default();
    settings(vars)
        .unwrap()
        .apply(reqwest::Client::builder().timeout(Duration::from_secs(3)))
        .unwrap()
        .build()
        .unwrap()
}

async fn body(client: &reqwest::Client, url: &str) -> Result<String, String> {
    let response = client.get(url).send().await.map_err(|e| e.to_string())?;
    response.text().await.map_err(|e| e.to_string())
}

#[tokio::test]
async fn http_requests_go_through_the_http_proxy() {
    let (port, seen) = fake_proxy().await;
    let proxy = format!("http://127.0.0.1:{port}");
    let client = client(&[("HTTP_PROXY", &proxy)]);
    let reply = body(&client, "http://upstream.example:81/path?q=1").await;
    assert_eq!(reply.as_deref(), Ok("via-proxy"));
    let seen = seen.lock().unwrap();
    assert_eq!(seen.len(), 1);
    assert!(
        seen[0].starts_with("GET http://upstream.example:81/path?q=1 HTTP/1.1"),
        "{seen:?}"
    );
}

#[tokio::test]
async fn https_requests_connect_through_the_all_proxy_fallback() {
    let (port, seen) = fake_proxy().await;
    let proxy = format!("http://127.0.0.1:{port}");
    let client = client(&[("all_proxy", &proxy)]);
    assert!(body(&client, "https://upstream.example/").await.is_err());
    let seen = seen.lock().unwrap();
    assert_eq!(*seen, ["CONNECT upstream.example:443 HTTP/1.1"]);
}

#[tokio::test]
async fn the_scheme_specific_proxy_is_used_not_all_proxy() {
    let (specific, seen_specific) = fake_proxy().await;
    let (all, seen_all) = fake_proxy().await;
    let specific_url = format!("http://127.0.0.1:{specific}");
    let all_url = format!("http://127.0.0.1:{all}");
    let client = client(&[("HTTP_PROXY", &specific_url), ("ALL_PROXY", &all_url)]);
    assert_eq!(
        body(&client, "http://upstream.example/").await.as_deref(),
        Ok("via-proxy")
    );
    assert_eq!(seen_specific.lock().unwrap().len(), 1);
    assert!(seen_all.lock().unwrap().is_empty());
}

#[tokio::test]
async fn loopback_is_never_proxied() {
    let (port, seen) = fake_proxy().await;
    let proxy = format!("http://127.0.0.1:{port}");
    let client = client(&[
        ("HTTP_PROXY", &proxy),
        ("HTTPS_PROXY", &proxy),
        ("ALL_PROXY", &proxy),
    ]);
    let origin = fake_origin("127.0.0.1:0").await.unwrap();
    for host in ["127.0.0.1", "localhost"] {
        assert_eq!(
            body(&client, &format!("http://{host}:{origin}/"))
                .await
                .as_deref(),
            Ok("direct"),
            "{host}"
        );
    }
    // IPv6 loopback, where the machine has it.
    if let Some(origin) = fake_origin("[::1]:0").await {
        assert_eq!(
            body(&client, &format!("http://[::1]:{origin}/"))
                .await
                .as_deref(),
            Ok("direct")
        );
    }
    assert!(
        seen.lock().unwrap().is_empty(),
        "{:?}",
        seen.lock().unwrap()
    );
}

#[tokio::test]
async fn no_proxy_hosts_are_connected_to_directly() {
    let (port, seen) = fake_proxy().await;
    let proxy = format!("http://127.0.0.1:{port}");
    let client = client(&[("HTTP_PROXY", &proxy), ("NO_PROXY", "192.0.2.0/24")]);
    // TEST-NET-1 is not routable: the direct attempt fails or times out, and
    // the proxy never hears of it.
    assert!(body(&client, "http://192.0.2.7:9/").await.is_err());
    assert!(seen.lock().unwrap().is_empty());
    assert_eq!(
        body(&client, "http://198.51.100.7:9/").await.as_deref(),
        Ok("via-proxy")
    );
}
