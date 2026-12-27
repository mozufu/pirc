//! Which pot wake each session was last handed. The Gateway asks when a
//! wake's delivery has no answer, or before it ends one the session does not
//! show: the Node holds it while it is being handed to the agent, and while
//! the run of the agent that accepted it goes on, so what it does not hold and
//! the transcript does not show never ran and may be sent again. (A run can end
//! without writing it: the agent could not prepare the run.)

use std::collections::HashMap;
use std::sync::{Mutex, MutexGuard, PoisonError};

use crate::store::Store;

#[derive(Default)]
pub(super) struct Deliveries(Mutex<HashMap<String, Handed>>);

struct Handed {
    wake: String,
    /// The runner that accepted it; `None` while it is being handed over.
    epoch: Option<i64>,
}

impl Deliveries {
    fn lock(&self) -> MutexGuard<'_, HashMap<String, Handed>> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// One delivery under way. Dropped without [`Handing::accepted`], the Node
/// holds nothing.
pub(crate) struct Handing<'a> {
    manager: &'a super::RunnerManager,
    session: String,
    wake: String,
    accepted: bool,
}

impl Handing<'_> {
    pub(crate) fn accepted(mut self) {
        let Some(runner) = self.manager.get(&self.session).filter(|r| r.alive()) else {
            return;
        };
        if let Some(handed) = self.manager.deliveries.lock().get_mut(&self.session)
            && handed.wake == self.wake
        {
            handed.epoch = Some(runner.epoch());
            self.accepted = true;
        }
    }
}

impl Drop for Handing<'_> {
    fn drop(&mut self) {
        if self.accepted {
            return;
        }
        let mut handed = self.manager.deliveries.lock();
        if handed
            .get(&self.session)
            .is_some_and(|held| held.wake == self.wake && held.epoch.is_none())
        {
            handed.remove(&self.session);
        }
    }
}

impl super::RunnerManager {
    pub(crate) fn handing(&self, session_id: &str, wake: &str) -> Handing<'_> {
        self.deliveries.lock().insert(
            session_id.to_owned(),
            Handed {
                wake: wake.to_owned(),
                epoch: None,
            },
        );
        Handing {
            manager: self,
            session: session_id.to_owned(),
            wake: wake.to_owned(),
            accepted: false,
        }
    }

    /// Whether the wake is still on its way into the session's transcript.
    pub(crate) fn holds(&self, session_id: &str, wake: &str) -> bool {
        let epoch = match self.deliveries.lock().get(session_id) {
            Some(handed) if handed.wake == wake => handed.epoch,
            _ => return false,
        };
        let Some(epoch) = epoch else {
            return true;
        };
        let at_work = self.node.upgrade().is_some_and(|node| {
            node.db
                .lock()
                .latest_run(session_id)
                .ok()
                .flatten()
                .is_some_and(|run| run.status.is_open())
        });
        at_work
            && self
                .get(session_id)
                .is_some_and(|runner| runner.alive() && runner.epoch() == epoch)
    }
}
