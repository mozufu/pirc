//! The version of the host Chromium and the release's minimum for it (P53).
//!
//! The version is read before a browser starts, with `<chromium> --version`:
//! Chromium answers it in its first moments, without a profile, a window or a
//! renderer, so a Chromium that is too old is never started, and the answer
//! costs no second launch. The CDP `Browser.getVersion` would say the same
//! only after the browser is up. The text is
//! `Chromium 131.0.6778.85 built on Debian…`, `Google Chrome 131.0.6778.86`,
//! `Microsoft Edge 131.0.2903.51` or, from a snap's wrapper, `Chromium
//! 131.0.6778.85 snap`: the one word of four dot-separated numbers is the
//! version. Brave prints its own version (`131.1.73.101`) there, whose first
//! number is Chromium's major version and whose others are not, so a Brave
//! older than the minimum by its second number only can pass.
//!
//! A version that cannot be read (the program prints nothing like a version,
//! fails, hangs or is a wrapper that does not pass `--version` on) is not
//! trusted: the browser tools fail, as for a version that is too old, with a
//! reason that says what to do.

use std::collections::BTreeMap;
use std::fmt;
use std::path::Path;
use std::time::Duration;

use pirc_protocol::{ChromiumReport, ChromiumStatus};

/// The oldest host Chromium this release's node starts (P53).
///
/// A node whose Chromium is older does not start it: the browser tools and
/// `web_read` page reads (each starts the same Chromium) fail with the reason
/// and About shows it; the node keeps working otherwise, and `web_search`,
/// which starts no browser, is not affected. The release lists the same
/// value as `chromiumMinimum` in `pirc-release.json`, for display; the
/// release workflow reads it from this declaration, so keep it the only one
/// under `crates/pirc-node/src/`, on one line, with a string literal of one
/// to four dot-separated numbers.
///
/// To raise it, change the string to a Chromium version as
/// `chromium --version` prints it (`major.minor.build.patch`; `<major>.0.<build>.0`
/// is the first build of a release line), say why in `CHANGELOG.md` and
/// release. The value is the first one this release starts, not the last it
/// refuses.
pub const CHROMIUM_MINIMUM: &str = "131.0.6778.0";

/// How long `--version` may take before it counts as unreadable.
const PROBE_TIMEOUT: Duration = Duration::from_secs(5);
/// How much of the output is read: a version is on its first line.
const OUTPUT_MAX_BYTES: usize = 4096;

/// A Chromium version: `major.minor.build.patch`, compared number by number
/// (`131.0.6778.9` is older than `131.0.6778.85`).
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct ChromiumVersion([u64; 4]);

impl ChromiumVersion {
    /// Exactly four dot-separated numbers of at most nine digits.
    pub fn parse(text: &str) -> Option<Self> {
        let mut parts = [0u64; 4];
        let mut count = 0;
        for part in text.split('.') {
            let slot = parts.get_mut(count)?;
            if part.is_empty() || part.len() > 9 || !part.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            *slot = part.parse().ok()?;
            count += 1;
        }
        (count == 4).then_some(Self(parts))
    }

    /// The version in what a Chromium prints for `--version`: the first word
    /// that is a version.
    pub fn from_output(output: &str) -> Option<Self> {
        output
            .split_whitespace()
            .find_map(|word| Self::parse(word.trim_matches(|c: char| !c.is_ascii_digit())))
    }

    /// This release's minimum ([`CHROMIUM_MINIMUM`]).
    pub fn minimum() -> Self {
        Self::parse(CHROMIUM_MINIMUM).expect("CHROMIUM_MINIMUM is four numbers")
    }
}

impl fmt::Display for ChromiumVersion {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let [a, b, c, d] = self.0;
        write!(f, "{a}.{b}.{c}.{d}")
    }
}

/// What reading the host Chromium's version came to, against a minimum.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Verdict {
    /// The version is the minimum or newer.
    Fine(ChromiumVersion),
    /// Older than the minimum.
    TooOld(ChromiumVersion),
    /// The version could not be read; the reason is one line.
    Unknown(String),
}

impl Verdict {
    /// Judge a read `version` against `minimum`.
    pub fn of(version: Result<ChromiumVersion, String>, minimum: ChromiumVersion) -> Self {
        match version {
            Ok(version) if version >= minimum => Self::Fine(version),
            Ok(version) => Self::TooOld(version),
            Err(reason) => Self::Unknown(reason),
        }
    }

    /// Why the browser must not start, as one line for "Could not start the
    /// browser: …"; `None` when it may.
    pub fn refusal(&self, minimum: ChromiumVersion) -> Option<String> {
        match self {
            Self::Fine(_) => None,
            Self::TooOld(found) => Some(format!(
                "this node's Chromium {found} is older than {minimum}, the oldest this release \
                 of pirc starts; update Chromium or set PIRC_BROWSER_EXECUTABLE to a newer one"
            )),
            Self::Unknown(reason) => Some(format!(
                "the version of this node's Chromium could not be read ({reason}) and this \
                 release of pirc starts only Chromium {minimum} or newer; set \
                 PIRC_BROWSER_EXECUTABLE to a Chromium that prints its version for --version"
            )),
        }
    }

    /// What the node tells the Gateway.
    pub fn report(&self, minimum: ChromiumVersion) -> ChromiumReport {
        let (status, version) = match self {
            Self::Fine(version) => (ChromiumStatus::Ok, Some(version)),
            Self::TooOld(version) => (ChromiumStatus::TooOld, Some(version)),
            Self::Unknown(_) => (ChromiumStatus::Unknown, None),
        };
        ChromiumReport {
            minimum: minimum.to_string(),
            version: version.map(ToString::to_string),
            status,
        }
    }
}

/// `executable --version`, with `env` as its whole environment (the browser's
/// own: no secrets). The error is one line.
pub async fn read_version(
    executable: &Path,
    env: &BTreeMap<String, String>,
) -> Result<ChromiumVersion, String> {
    use std::process::Stdio;
    use tokio::io::AsyncReadExt as _;

    let mut command = tokio::process::Command::new(executable);
    command
        .arg("--version")
        .env_clear()
        .envs(env)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .kill_on_drop(true);
    let run = async {
        let mut child = command.spawn().map_err(|error| error.to_string())?;
        let mut output = Vec::new();
        if let Some(stdout) = child.stdout.take() {
            stdout
                .take(OUTPUT_MAX_BYTES as u64)
                .read_to_end(&mut output)
                .await
                .map_err(|error| error.to_string())?;
        }
        // A program that printed enough is not waited for further.
        let _ = child.kill().await;
        Ok::<_, String>(String::from_utf8_lossy(&output).into_owned())
    };
    let output = tokio::time::timeout(PROBE_TIMEOUT, run)
        .await
        .map_err(|_| "--version did not answer in time".to_owned())??;
    ChromiumVersion::from_output(&output).ok_or_else(|| {
        let first = output.lines().next().unwrap_or_default().trim();
        if first.is_empty() {
            "--version printed nothing".to_owned()
        } else {
            let shown: String = first.chars().take(60).collect();
            format!("--version printed \"{shown}\"")
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn version(text: &str) -> ChromiumVersion {
        ChromiumVersion::parse(text).unwrap_or_else(|| panic!("{text}"))
    }

    #[test]
    fn a_version_is_four_numbers() {
        assert_eq!(version("131.0.6778.85").to_string(), "131.0.6778.85");
        for bad in [
            "",
            "131",
            "131.0",
            "131.0.6778",
            "131.0.6778.85.1",
            "131.0.6778.",
            "131..6778.1",
            "131.0.6778.x",
            "-1.0.0.0",
            "+1.0.0.0",
            "1.0.0.1234567890",
            " 131.0.6778.85",
        ] {
            assert_eq!(ChromiumVersion::parse(bad), None, "{bad:?}");
        }
    }

    /// Each number is compared as a number, from the left.
    #[test]
    fn versions_compare_number_by_number() {
        assert!(version("131.0.6778.9") < version("131.0.6778.85"));
        assert!(version("9.0.0.0") < version("131.0.0.0"));
        assert!(version("131.0.6778.85") > version("131.0.6778.0"));
        assert!(version("131.0.6778.0") == version("131.0.6778.0"));
        assert!(version("130.0.9999.999") < version("131.0.0.0"));
        assert!(version("131.1.0.0") > version("131.0.9999.9999"));
        assert!(version("132.0.0.0") > ChromiumVersion::minimum());
    }

    #[test]
    fn the_minimum_is_a_version() {
        assert_eq!(ChromiumVersion::minimum().to_string(), CHROMIUM_MINIMUM);
    }

    /// The release workflow reads the minimum from the source: exactly one
    /// declaration under `src/`, on one line, a plain string literal.
    #[test]
    fn the_minimum_is_declared_once_where_the_release_script_reads_it() {
        const NAME: &str = "CHROMIUM_MINIMUM";
        fn collect(dir: &Path, found: &mut Vec<String>) {
            for entry in std::fs::read_dir(dir).unwrap() {
                let path = entry.unwrap().path();
                if path.is_dir() {
                    collect(&path, found);
                } else if path.extension().is_some_and(|ext| ext == "rs") {
                    let text = std::fs::read_to_string(&path).unwrap();
                    let needle = format!("{} {}", "const", NAME);
                    found.extend(
                        text.lines()
                            .filter(|line| line.contains(&needle))
                            .map(|line| format!("{}: {}", path.display(), line.trim())),
                    );
                }
            }
        }
        let mut found = Vec::new();
        collect(
            &Path::new(env!("CARGO_MANIFEST_DIR")).join("src"),
            &mut found,
        );
        assert_eq!(found.len(), 1, "{found:?}");
        // (Spelled in pieces: this test's own text is not a declaration.)
        let declaration = format!("pub {} {}: &str = \"{CHROMIUM_MINIMUM}\";", "const", NAME);
        assert!(found[0].ends_with(&declaration), "{found:?}");
        let parts: Vec<&str> = CHROMIUM_MINIMUM.split('.').collect();
        assert_eq!(parts.len(), 4, "{CHROMIUM_MINIMUM}");
        assert!(parts.iter().all(|part| part.parse::<u64>().is_ok()));
    }

    #[test]
    fn the_version_is_found_in_what_chromium_prints() {
        for (output, wanted) in [
            (
                "Chromium 131.0.6778.85 built on Debian GNU/Linux 12 (bookworm)\n",
                "131.0.6778.85",
            ),
            ("Google Chrome 131.0.6778.86 \n", "131.0.6778.86"),
            ("Chromium 131.0.6778.85 snap\n", "131.0.6778.85"),
            ("Microsoft Edge 131.0.2903.51 \n", "131.0.2903.51"),
            ("HeadlessChrome/131.0.6778.85", "131.0.6778.85"),
            ("Chromium 120.0.6099.109 Fedora Project\n", "120.0.6099.109"),
            ("\n\nGoogle Chrome 99.0.4844.51\n", "99.0.4844.51"),
        ] {
            assert_eq!(
                ChromiumVersion::from_output(output),
                Some(version(wanted)),
                "{output:?}"
            );
        }
        for output in [
            "",
            "\n",
            "Mozilla Firefox 130.0\n",
            "Chromium 131\n",
            "Command '/usr/bin/chromium-browser' requires the chromium snap to be installed.\n",
            "131.0.6778\n",
            "error: no display\n",
        ] {
            assert_eq!(ChromiumVersion::from_output(output), None, "{output:?}");
        }
    }

    #[test]
    fn only_a_version_below_the_minimum_or_an_unread_one_is_refused() {
        let minimum = version("131.0.6778.0");
        let fine = Verdict::of(Ok(version("131.0.6778.0")), minimum);
        assert_eq!(fine, Verdict::Fine(version("131.0.6778.0")));
        assert_eq!(fine.refusal(minimum), None);
        assert_eq!(
            fine.report(minimum),
            ChromiumReport {
                minimum: "131.0.6778.0".into(),
                version: Some("131.0.6778.0".into()),
                status: ChromiumStatus::Ok,
            }
        );

        let old = Verdict::of(Ok(version("120.0.6099.109")), minimum);
        let reason = old.refusal(minimum).expect("refused");
        assert!(reason.contains("120.0.6099.109") && reason.contains("131.0.6778.0"));
        assert!(!reason.contains('\n'));
        assert_eq!(old.report(minimum).status, ChromiumStatus::TooOld);
        assert_eq!(
            old.report(minimum).version.as_deref(),
            Some("120.0.6099.109")
        );

        let unknown = Verdict::of(Err("--version printed nothing".into()), minimum);
        let reason = unknown.refusal(minimum).expect("refused");
        assert!(reason.contains("--version printed nothing") && reason.contains("131.0.6778.0"));
        assert!(!reason.contains('\n'));
        assert_eq!(unknown.report(minimum).status, ChromiumStatus::Unknown);
        assert_eq!(unknown.report(minimum).version, None);
    }

    #[tokio::test]
    async fn the_version_is_read_from_the_program() {
        let scratch = tempfile::tempdir().unwrap();
        let program = |name: &str, body: &str| {
            let path = scratch.path().join(name);
            crate::test_support::executable(&path, &format!("#!/bin/sh\n{body}\n"));
            path
        };
        let env = BTreeMap::new();
        let good = program(
            "good",
            r#"[ "$1" = "--version" ] && echo "Chromium 131.0.6778.85 snap""#,
        );
        assert_eq!(
            read_version(&good, &env).await,
            Ok(version("131.0.6778.85"))
        );

        let silent = program("silent", "exit 0");
        assert_eq!(
            read_version(&silent, &env).await,
            Err("--version printed nothing".into())
        );
        let odd = program("odd", "echo 'requires the chromium snap'");
        let error = read_version(&odd, &env).await.unwrap_err();
        assert!(error.starts_with("--version printed \"requires"), "{error}");
        let missing = scratch.path().join("absent");
        assert!(read_version(&missing, &env).await.is_err());
    }

    /// The probe runs with the browser's environment only.
    #[tokio::test]
    async fn the_program_gets_only_the_environment_it_is_given() {
        let scratch = tempfile::tempdir().unwrap();
        let path = scratch.path().join("env");
        // The test process has a `HOME`; the program must not.
        crate::test_support::executable(
            &path,
            "#!/bin/sh\n[ -z \"$HOME\" ] && echo \"Chromium 131.0.${BUILD}.2\"\n",
        );
        assert!(std::env::var_os("HOME").is_some());
        let env = BTreeMap::from([("BUILD".to_owned(), "6778".to_owned())]);
        assert_eq!(read_version(&path, &env).await, Ok(version("131.0.6778.2")));
    }
}
