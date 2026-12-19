//! Which machine this node runs on (P77), so the Gateway can tell that a chat
//! node and a work node share one. A node reports a hash, never the machine
//! ID the operating system keeps: the lowercase hex SHA-256 of [`PREFIX`]
//! followed by the ID with surrounding whitespace removed. The ID is read
//! once, from `/etc/machine-id` (then `/var/lib/dbus/machine-id`) on Linux and
//! from the hardware UUID (`IOPlatformUUID`, by `ioreg`) on macOS. A node that
//! cannot read one says nothing about its machine.

#[cfg(any(target_os = "linux", test))]
use std::path::Path;

/// Mixed into the hash so it matches no other use of the machine ID.
const PREFIX: &str = "pirc-machine-v1\n";

/// What the node reports as `machine` in its host report, read once.
pub async fn report() -> Option<String> {
    static MACHINE: tokio::sync::OnceCell<Option<String>> = tokio::sync::OnceCell::const_new();
    MACHINE
        .get_or_init(|| async { read_id().await.as_deref().and_then(hash) })
        .await
        .clone()
}

/// The hash for a machine ID, or `None` when there is none to use.
fn hash(id: &str) -> Option<String> {
    let id = id.trim();
    // systemd writes this before the first boot has made an ID.
    if id.is_empty() || id == "uninitialized" || id.len() > 256 || id.chars().any(char::is_control)
    {
        return None;
    }
    Some(crate::util::sha256_hex(format!("{PREFIX}{id}")))
}

#[cfg(target_os = "linux")]
async fn read_id() -> Option<String> {
    tokio::task::spawn_blocking(|| linux_id(|path| std::fs::read_to_string(path).ok()))
        .await
        .ok()
        .flatten()
}

/// The first of the two files that holds an ID. `read` is the file system.
#[cfg(any(target_os = "linux", test))]
fn linux_id(read: impl Fn(&Path) -> Option<String>) -> Option<String> {
    ["/etc/machine-id", "/var/lib/dbus/machine-id"]
        .into_iter()
        .filter_map(|path| read(Path::new(path)))
        .find(|id| hash(id).is_some())
}

#[cfg(target_os = "macos")]
async fn read_id() -> Option<String> {
    use std::process::Stdio;
    let output = tokio::process::Command::new("/usr/sbin/ioreg")
        .args(["-rd1", "-c", "IOPlatformExpertDevice"])
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .kill_on_drop(true)
        .output();
    let output = tokio::time::timeout(std::time::Duration::from_secs(5), output)
        .await
        .ok()?
        .ok()?;
    if !output.status.success() {
        return None;
    }
    hardware_uuid(&String::from_utf8_lossy(&output.stdout))
}

#[cfg(not(any(target_os = "linux", target_os = "macos")))]
async fn read_id() -> Option<String> {
    None
}

/// The `IOPlatformUUID` of `ioreg -rd1 -c IOPlatformExpertDevice` output:
/// the line `"IOPlatformUUID" = "<uuid>"`.
#[cfg(any(target_os = "macos", test))]
fn hardware_uuid(output: &str) -> Option<String> {
    output.lines().find_map(|line| {
        let (key, value) = line.split_once('=')?;
        (key.trim() == "\"IOPlatformUUID\"").then_some(())?;
        let value = value.trim().strip_prefix('"')?.strip_suffix('"')?;
        Some(value.to_owned())
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE: &str = "+-o Root  <class IORegistryEntry>\n  +-o MacBookPro  <class IOPlatformExpertDevice>\n    {\n      \"IOPlatformSerialNumber\" = \"XXXX\"\n      \"IOPlatformUUID\" = \"01234567-89AB-CDEF-0123-456789ABCDEF\"\n      \"manufacturer\" = <\"Apple Inc.\">\n    }\n";

    #[test]
    fn the_hash_is_a_sha256_of_the_prefix_and_the_trimmed_id() {
        let expected = crate::util::sha256_hex(b"pirc-machine-v1\nabc");
        assert_eq!(hash("abc").as_deref(), Some(expected.as_str()));
        // A trailing newline, as the file has it, changes nothing.
        assert_eq!(hash(" abc\n").as_deref(), Some(expected.as_str()));
        assert_eq!(expected.len(), 64);
        assert!(
            expected
                .bytes()
                .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
        );
        // The raw ID is not in it, and another ID gives another hash.
        assert!(!expected.contains("abc"));
        assert_ne!(hash("abd"), hash("abc"));
        // The prefix matters: a bare SHA-256 of the ID is not the report.
        assert_ne!(hash("abc"), Some(crate::util::sha256_hex(b"abc")));
    }

    #[test]
    fn no_usable_id_means_no_hash() {
        for id in ["", "  \n", "uninitialized\n", "a\0b", &"x".repeat(257)] {
            assert_eq!(hash(id), None, "{id:?}");
        }
    }

    #[test]
    fn linux_reads_the_machine_id_then_the_dbus_copy() {
        let files = |first: Option<&'static str>, second: Option<&'static str>| {
            move |path: &Path| match path.to_str() {
                Some("/etc/machine-id") => first.map(str::to_owned),
                Some("/var/lib/dbus/machine-id") => second.map(str::to_owned),
                other => panic!("an unexpected file {other:?}"),
            }
        };
        assert_eq!(
            linux_id(files(Some("one\n"), Some("two\n"))).as_deref(),
            Some("one\n")
        );
        assert_eq!(
            linux_id(files(None, Some("two\n"))).as_deref(),
            Some("two\n")
        );
        // An empty or uninitialized file falls through to the next.
        assert_eq!(
            linux_id(files(Some("\n"), Some("two\n"))).as_deref(),
            Some("two\n")
        );
        assert_eq!(
            linux_id(files(Some("uninitialized\n"), Some("two\n"))).as_deref(),
            Some("two\n")
        );
        assert_eq!(linux_id(files(None, None)), None);
    }

    #[test]
    fn macos_reads_the_hardware_uuid_from_ioreg() {
        assert_eq!(
            hardware_uuid(SAMPLE).as_deref(),
            Some("01234567-89AB-CDEF-0123-456789ABCDEF")
        );
        assert_eq!(hardware_uuid("no uuid here\n"), None);
        assert_eq!(hardware_uuid("\"IOPlatformUUID\" = \n"), None);
        assert_eq!(hardware_uuid(""), None);
    }
}
