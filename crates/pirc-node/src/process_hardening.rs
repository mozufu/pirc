//! What the node process sets on itself before it starts a thread or a
//! child (`run_role`), so no child inherits less and nothing is left to a
//! later first use (the browser's launch):
//!
//! - a soft `RLIMIT_CORE` of 0: a crash leaves no core file of a process
//!   holding the node's token and its sessions' capabilities, and the
//!   children inherit the limit (a user's terminal may raise it again up to
//!   the hard limit, which is left alone);
//! - on Linux, `PR_SET_DUMPABLE` 0: no core dump however `core_pattern`
//!   is set, and no other process of the account can read the node's
//!   `/proc/<pid>` memory, environment or descriptors, or attach to it. The
//!   flag is the node's own: `execve` resets it, so children are
//!   dumpable as usual. The node reads only its own `/proc/self` entries
//!   (allowed whatever the flag) and ones the kernel leaves world-readable
//!   (`stat`, `status`) of its children; a child never opens a
//!   `/proc/<node pid>` entry (bubblewrap's long mount list reaches it on
//!   an inherited descriptor, not through the node's `/proc` directory).

use nix::sys::resource::{Resource, getrlimit, setrlimit};

/// Apply both settings; the error lists what could not be set (the other
/// setting is still applied).
pub fn apply() -> Result<(), String> {
    let mut failures = Vec::new();
    if let Err(error) = getrlimit(Resource::RLIMIT_CORE)
        .and_then(|(_, hard)| setrlimit(Resource::RLIMIT_CORE, 0, hard))
    {
        failures.push(format!("RLIMIT_CORE: {error}"));
    }
    #[cfg(target_os = "linux")]
    if let Err(error) = nix::sys::prctl::set_dumpable(false) {
        failures.push(format!("PR_SET_DUMPABLE: {error}"));
    }
    if failures.is_empty() {
        Ok(())
    } else {
        Err(failures.join("; "))
    }
}
