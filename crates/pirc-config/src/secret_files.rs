//! Secrets given as files: `<NAME>_FILE` names a file whose contents are the
//! value of `<NAME>`, for the secrets in [`FILE_SECRETS`] only. Docker and
//! Compose mount secrets as files (`/run/secrets/<name>`), and a value in a
//! file stays out of `docker inspect` and the process environment's
//! listings (plans/updates.md, step 5b).
//!
//! A fixed list, not every name that ends in `_FILE`: `PIRC_MODELS_FILE`,
//! `SSL_CERT_FILE` and `FONTCONFIG_FILE` already name files that are used as
//! files. The values are read once, when the [`Env`] is made; a problem is
//! kept and reported by [`Env::check_secret_files`], which both
//! configurations call first, so a start with a missing or unreadable file
//! fails with the variable's name.

use std::fs::File;
use std::io::Read;
use std::path::PathBuf;

use crate::{ConfigError, Env};

/// The variables that may be given as `<NAME>_FILE`.
pub const FILE_SECRETS: &[&str] = &[
    "PIRC_NODE_TOKENS",
    "PIRC_NODE_TOKEN",
    "PIRC_PROXY_SECRET",
    "PIRC_VAPID_PRIVATE_KEY",
    "EXA_API_KEY",
];

/// A secret file larger than this is refused (a node-token map of many
/// nodes is a few KiB).
const MAX_BYTES: u64 = 64 * 1024;

impl Env {
    /// Reads every `<NAME>_FILE` of [`FILE_SECRETS`] into `<NAME>`. A relative
    /// path is resolved against the working directory. Trailing line breaks
    /// are removed (`openssl rand … > file` ends with one); a file that is
    /// empty after that leaves `<NAME>` unset, as an empty variable does.
    /// Setting both `<NAME>` and `<NAME>_FILE`, or a file that cannot be read,
    /// is an error for [`Env::check_secret_files`].
    pub fn with_secret_files(mut self) -> Self {
        for name in FILE_SECRETS {
            let file_var = format!("{name}_FILE");
            let Some(path) = self.secret_file(name) else {
                continue;
            };
            if self.get(name).is_some_and(|value| !value.is_empty()) {
                self.secret_file_errors
                    .push(format!("Set {name} or {file_var}, not both"));
                continue;
            }
            match read_secret(&path) {
                Ok(Some(value)) => {
                    self.vars.insert((*name).to_owned(), value);
                }
                Ok(None) => {}
                Err(reason) => self.secret_file_errors.push(format!(
                    "{file_var}: cannot read {}: {reason}",
                    path.display()
                )),
            }
        }
        self
    }

    /// The first problem [`Env::with_secret_files`] found, if any.
    pub fn check_secret_files(&self) -> Result<(), ConfigError> {
        match self.secret_file_errors.first() {
            Some(message) => Err(ConfigError(message.clone())),
            None => Ok(()),
        }
    }

    /// The files named by `<NAME>_FILE`, resolved: the node closes them to
    /// the processes it starts, wherever they are.
    pub fn secret_files(&self) -> Vec<PathBuf> {
        FILE_SECRETS
            .iter()
            .filter_map(|name| self.secret_file(name))
            .collect()
    }

    fn secret_file(&self, name: &str) -> Option<PathBuf> {
        self.get(&format!("{name}_FILE"))
            .filter(|path| !path.is_empty())
            .map(|path| self.resolve(path))
    }
}

fn read_secret(path: &PathBuf) -> Result<Option<String>, String> {
    let file = File::open(path).map_err(|error| error.to_string())?;
    let metadata = file.metadata().map_err(|error| error.to_string())?;
    if !metadata.is_file() {
        return Err("not a regular file".into());
    }
    let mut bytes = Vec::new();
    file.take(MAX_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(|error| error.to_string())?;
    if bytes.len() as u64 > MAX_BYTES {
        return Err(format!("larger than {MAX_BYTES} bytes"));
    }
    let text = String::from_utf8(bytes).map_err(|_| "not UTF-8 text".to_owned())?;
    let value = text.trim_end_matches(['\n', '\r']);
    Ok((!value.is_empty()).then(|| value.to_owned()))
}

#[cfg(test)]
mod tests {
    use std::fs;

    use super::*;

    fn dir() -> tempfile::TempDir {
        tempfile::tempdir().unwrap()
    }

    #[test]
    fn a_file_gives_the_value_without_its_line_break() {
        let dir = dir();
        fs::write(
            dir.path().join("token"),
            "0123456789abcdef0123456789abcdef\n",
        )
        .unwrap();
        let env = Env::new([("PIRC_NODE_TOKEN_FILE", "token")], dir.path()).with_secret_files();
        env.check_secret_files().unwrap();
        assert_eq!(
            env.get("PIRC_NODE_TOKEN"),
            Some("0123456789abcdef0123456789abcdef")
        );
        assert_eq!(env.secret_files(), vec![dir.path().join("token")]);
    }

    #[test]
    fn crlf_and_several_line_breaks_are_removed() {
        let dir = dir();
        let file = dir.path().join("secret");
        fs::write(&file, "value\r\n\n").unwrap();
        let path = file.to_str().unwrap();
        let env = Env::new([("PIRC_PROXY_SECRET_FILE", path)], "/").with_secret_files();
        assert_eq!(env.get("PIRC_PROXY_SECRET"), Some("value"));
    }

    #[test]
    fn an_empty_file_or_variable_leaves_the_secret_unset() {
        let dir = dir();
        fs::write(dir.path().join("empty"), "\n").unwrap();
        let env = Env::new(
            [
                ("EXA_API_KEY_FILE", "empty"),
                ("PIRC_PROXY_SECRET_FILE", ""),
            ],
            dir.path(),
        )
        .with_secret_files();
        env.check_secret_files().unwrap();
        assert_eq!(env.get("EXA_API_KEY"), None);
        assert_eq!(env.get("PIRC_PROXY_SECRET"), None);
        assert_eq!(env.secret_files(), vec![dir.path().join("empty")]);
    }

    #[test]
    fn both_forms_are_refused() {
        let dir = dir();
        fs::write(dir.path().join("s"), "from-file").unwrap();
        let env = Env::new(
            [
                ("PIRC_PROXY_SECRET", "from-env"),
                ("PIRC_PROXY_SECRET_FILE", "s"),
            ],
            dir.path(),
        )
        .with_secret_files();
        let error = env.check_secret_files().unwrap_err();
        assert_eq!(
            error.0,
            "Set PIRC_PROXY_SECRET or PIRC_PROXY_SECRET_FILE, not both"
        );
        assert_eq!(env.get("PIRC_PROXY_SECRET"), Some("from-env"));
        // An empty variable is unset, so the file is used.
        let env = Env::new(
            [("PIRC_PROXY_SECRET", ""), ("PIRC_PROXY_SECRET_FILE", "s")],
            dir.path(),
        )
        .with_secret_files();
        env.check_secret_files().unwrap();
        assert_eq!(env.get("PIRC_PROXY_SECRET"), Some("from-file"));
    }

    #[test]
    fn an_unreadable_file_names_the_variable_not_the_contents() {
        let dir = dir();
        fs::create_dir(dir.path().join("a-dir")).unwrap();
        let big = "x".repeat(MAX_BYTES as usize + 1);
        fs::write(dir.path().join("big"), &big).unwrap();
        fs::write(dir.path().join("binary"), [0xff, 0xfe]).unwrap();
        for (file, reason) in [
            ("missing", "No such file"),
            ("a-dir", "not a regular file"),
            ("big", "larger than 65536 bytes"),
            ("binary", "not UTF-8 text"),
        ] {
            let env = Env::new([("PIRC_NODE_TOKENS_FILE", file)], dir.path()).with_secret_files();
            let error = env.check_secret_files().unwrap_err();
            assert!(
                error.0.starts_with("PIRC_NODE_TOKENS_FILE: cannot read ")
                    && error.0.contains(file)
                    && error.0.contains(reason)
                    && !error.0.contains("xxxx"),
                "{file}: {error}"
            );
            assert_eq!(env.get("PIRC_NODE_TOKENS"), None);
        }
    }

    #[test]
    fn only_the_listed_secrets_are_read_from_files() {
        let dir = dir();
        fs::write(dir.path().join("models.json"), "{}").unwrap();
        let env = Env::new([("PIRC_MODELS_FILE", "models.json")], dir.path()).with_secret_files();
        env.check_secret_files().unwrap();
        assert_eq!(env.get("PIRC_MODELS"), None);
        assert!(env.secret_files().is_empty());
    }
}
