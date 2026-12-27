//! An agent does not outlive the process that started it. Its stdin normally
//! ends with that process, but a descriptor another child holds can keep it
//! open, and a shutdown can hang.

use std::os::unix::process::parent_id;
use std::time::Duration;

use nix::sys::signal::{Signal, raise};

const POLL: Duration = Duration::from_millis(500);
/// How long the orderly shutdown gets before the process is ended.
const GRACE: Duration = Duration::from_secs(3);

/// Watch for the parent going away: `SIGTERM` to this process first, which
/// shuts it down in order, then the end of the process. A thread of its own,
/// so a blocked runtime does not hold it up.
pub(crate) fn watch() {
    // Inside a sandbox's PID namespace the parent is the bridge (or the
    // namespace's init) and ends with the whole namespace.
    let parent = parent_id();
    std::thread::spawn(move || {
        while parent_id() == parent {
            std::thread::sleep(POLL);
        }
        let _ = raise(Signal::SIGTERM);
        std::thread::sleep(GRACE);
        crate::tools::bash::kill_live_groups();
        std::process::exit(128 + 15);
    });
}
