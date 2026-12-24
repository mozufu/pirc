//! Updating the updater of a Compose install (plans/updates.md, 6a). It is
//! never part of a plan: a plan replaces the Gateway's and the chat node's
//! images and keeps `PIRC_UPDATER_IMAGE`. When the plan is prepared the
//! updater records the updater image the release lists (checked on GitHub
//! with the rest); once the plan is done, it starts a one-off container of
//! the `updater` service from **that** image (`docker compose run`), which
//! takes the install lock, reads the journal (an updater must read the
//! previous release's), writes the new `PIRC_UPDATER_IMAGE`, recreates
//! `updater` and waits up to [`HEALTHY_WITHIN`] for it to answer `status`
//! on the socket. If it does not, the helper writes the previous image back
//! and recreates `updater` again. `pirc-images.env.previous`, the services'
//! way back, is not touched.

use std::path::Path;
use std::time::{Duration, Instant};

use crate::images::{ImageRef, Images};
use crate::journal::Journal;
use crate::native::write_private;
use pirc_update_plan::State;

/// The new updater must answer on its socket this soon after it is
/// recreated.
pub const HEALTHY_WITHIN: Duration = Duration::from_secs(60);
/// The updater image of the release a plan installs: `<version>` and
/// `<name>@<digest>`, one per line.
pub const NEXT_FILE: &str = "updater-next";
/// The last updater image tried and how it went, so a failed try is not
/// repeated.
pub const ATTEMPT_FILE: &str = "updater-attempt";
/// The one-off container's name: one at a time.
pub const HELPER: &str = "pirc-updater-swap";

/// Records the updater image of `version`'s release.
pub fn record_next(state_dir: &Path, version: &str, image: &ImageRef) -> Result<(), String> {
    write_private(&state_dir.join(NEXT_FILE), &format!("{version}\n{image}\n"))
}

/// The recorded updater image and the version whose release lists it.
pub fn recorded_next(state_dir: &Path) -> Option<(String, ImageRef)> {
    let text = std::fs::read_to_string(state_dir.join(NEXT_FILE)).ok()?;
    let mut lines = text.lines();
    let version = lines.next()?.to_owned();
    let image = ImageRef::parse(lines.next()?).ok()?;
    Some((version, image))
}

/// The updater image to move to: the one recorded for the release of the
/// last plan, when that plan is done, none is under way, the install runs
/// another updater image and that image was not tried already.
pub fn due(state_dir: &Path, journal: &Journal, current: &Images) -> Option<ImageRef> {
    if journal.active().ok()?.is_some() {
        return None;
    }
    let last = journal.last().ok()??;
    let (version, image) = recorded_next(state_dir)?;
    if last.state != State::Done || last.plan.to_version != version || image == current.updater {
        return None;
    }
    let tried = std::fs::read_to_string(state_dir.join(ATTEMPT_FILE)).unwrap_or_default();
    if tried.lines().next() == Some(image.to_string().as_str()) {
        return None;
    }
    Some(image)
}

/// The helper's work, with Docker and the socket behind closures.
pub struct Swap<'a> {
    pub state_dir: &'a Path,
    /// Writes `PIRC_UPDATER_IMAGE` in `pirc-images.env`.
    pub write: &'a dyn Fn(&ImageRef) -> Result<(), String>,
    /// Recreates the `updater` service from the image file.
    pub recreate: &'a dyn Fn() -> Result<(), String>,
    /// The updater answers `status` on its socket.
    pub healthy: &'a dyn Fn() -> bool,
    pub within: Duration,
    pub pause: Duration,
}

impl Swap<'_> {
    pub fn run(
        &self,
        journal: &Journal,
        current: &ImageRef,
        to: &ImageRef,
    ) -> Result<String, String> {
        if journal.active()?.is_some() {
            return Err("a plan is under way: the updater updates itself after it".to_owned());
        }
        // This updater must read what the previous one wrote.
        journal.last()?;
        if current == to {
            return Ok(format!("the updater already runs {to}"));
        }
        match recorded_next(self.state_dir) {
            Some((_, recorded)) if recorded == *to => {}
            _ => {
                return Err(format!(
                    "{to} is not the updater of the last release the updater checked"
                ));
            }
        }
        let record = |outcome: &str| {
            write_private(
                &self.state_dir.join(ATTEMPT_FILE),
                &format!("{to}\n{outcome}\n"),
            )
        };
        record("trying")?;
        (self.write)(to)?;
        if self.recreated_and_healthy() {
            record("done")?;
            return Ok(format!("the updater now runs {to}"));
        }
        (self.write)(current)?;
        let back = self.recreated_and_healthy();
        record("rolled back")?;
        Err(format!(
            "the updater {to} did not answer within {} s; {}",
            self.within.as_secs(),
            if back {
                format!("{current} runs again")
            } else {
                format!(
                    "{current} does not answer either: run docker compose --env-file \
                     pirc-images.env up -d updater"
                )
            }
        ))
    }

    fn recreated_and_healthy(&self) -> bool {
        if (self.recreate)().is_err() {
            return false;
        }
        let started = Instant::now();
        loop {
            if (self.healthy)() {
                return true;
            }
            if started.elapsed() >= self.within {
                return false;
            }
            std::thread::sleep(self.pause);
        }
    }
}

#[cfg(test)]
mod tests {
    use std::cell::RefCell;

    use pirc_update_plan::{Action, Change, Consent, Install, Plan};

    use super::*;
    use crate::journal::{new_id, now};

    const D1: &str = "sha256:1111111111111111111111111111111111111111111111111111111111111111";
    const D2: &str = "sha256:2222222222222222222222222222222222222222222222222222222222222222";
    const D3: &str = "sha256:3333333333333333333333333333333333333333333333333333333333333333";
    const D4: &str = "sha256:4444444444444444444444444444444444444444444444444444444444444444";

    fn image(digest: &str) -> ImageRef {
        ImageRef::new("ghcr.io/mozufu/pirc-updater", digest).unwrap()
    }

    fn images(updater: &str) -> Images {
        Images {
            gateway: ImageRef::new("ghcr.io/mozufu/pirc-gateway", D1).unwrap(),
            node: ImageRef::new("ghcr.io/mozufu/pirc-node", D2).unwrap(),
            web: None,
            updater: image(updater),
        }
    }

    fn done_plan(journal: &Journal, to: &str) {
        let plan = Plan {
            format: pirc_update_plan::FORMAT,
            id: new_id().unwrap(),
            action: Action::Update,
            consent: Consent::OwnerCli,
            install: Install::Compose {
                project: "pirc".to_owned(),
                dir: "/srv/pirc".to_owned(),
            },
            from_version: "0.11.0".to_owned(),
            to_version: to.to_owned(),
            release: None,
            changes: vec![Change {
                component: "gateway".to_owned(),
                from: D1.to_owned(),
                to: D2.to_owned(),
            }],
            created_at: now().to_rfc3339(),
        };
        let mut entry = journal.begin(plan, None, None, false).unwrap();
        for state in [
            State::Ready,
            State::Swapping,
            State::Restarting,
            State::AllHealthy,
            State::Committed,
            State::Done,
        ] {
            entry.record(state, "").unwrap();
        }
    }

    #[test]
    fn the_updater_image_of_a_done_plan_s_release_is_installed_once() {
        let dir = tempfile::tempdir().unwrap();
        let journal = Journal::open(dir.path()).unwrap();
        // Nothing recorded, nothing done: nothing to do.
        assert_eq!(due(dir.path(), &journal, &images(D3)), None);
        record_next(dir.path(), "0.11.1", &image(D4)).unwrap();
        assert_eq!(due(dir.path(), &journal, &images(D3)), None);
        done_plan(&journal, "0.11.1");
        assert_eq!(due(dir.path(), &journal, &images(D3)), Some(image(D4)));
        // Already there.
        assert_eq!(due(dir.path(), &journal, &images(D4)), None);

        // The new updater does not answer: the previous one is written back.
        let written = RefCell::new(Vec::new());
        let write = |to: &ImageRef| {
            written.borrow_mut().push(to.digest.clone());
            Ok(())
        };
        let recreated = RefCell::new(0);
        let recreate = || {
            *recreated.borrow_mut() += 1;
            Ok(())
        };
        let healthy = || written.borrow().last().map(String::as_str) == Some(D3);
        let swap = Swap {
            state_dir: dir.path(),
            write: &write,
            recreate: &recreate,
            healthy: &healthy,
            within: Duration::ZERO,
            pause: Duration::ZERO,
        };
        let error = swap.run(&journal, &image(D3), &image(D4)).unwrap_err();
        assert!(error.contains("runs again"), "{error}");
        assert_eq!(*written.borrow(), [D4, D3]);
        assert_eq!(*recreated.borrow(), 2);
        assert_eq!(due(dir.path(), &journal, &images(D3)), None);

        // Only the image recorded from the release is taken.
        assert!(
            swap.run(&journal, &image(D3), &image(D1))
                .unwrap_err()
                .contains("not the updater of the last release")
        );

        // It answers: it stays.
        std::fs::remove_file(dir.path().join(ATTEMPT_FILE)).unwrap();
        written.borrow_mut().clear();
        let healthy = || true;
        let swap = Swap {
            healthy: &healthy,
            ..swap
        };
        assert_eq!(
            swap.run(&journal, &image(D3), &image(D4)).unwrap(),
            format!("the updater now runs {}", image(D4))
        );
        assert_eq!(*written.borrow(), [D4]);
    }
}
