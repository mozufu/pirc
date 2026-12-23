//! The part of a prepared sandbox's network allowlist that changes while it
//! runs: it narrows to a pot work's when the session becomes one, and loses
//! a command domain the owner removed ([`crate::command_domains`]). Both
//! only narrow. What the owner adds takes effect at the next start.

use std::collections::BTreeSet;
use std::sync::{Mutex, MutexGuard};

use pirc_policy::command_domains::entry;
use pirc_policy::session::NetworkPolicy;

use super::NetworkControl;

const CLOSED: &str = "The sandbox's control channel is closed";

pub struct Network {
    pub(super) control: Option<Box<dyn NetworkControl>>,
    /// The policy's `pot_work_domains`.
    pot_domains: Vec<String>,
    /// The entries among them that only the owner's list added.
    added: Vec<String>,
    state: Mutex<State>,
}

struct State {
    /// Whether the live allowlist is the pot list.
    pot: bool,
    /// Entries the owner has removed since this sandbox was prepared.
    withdrawn: BTreeSet<String>,
}

impl Network {
    pub(super) fn new(policy: &NetworkPolicy, control: Option<Box<dyn NetworkControl>>) -> Self {
        Self {
            control,
            pot_domains: policy.pot_work_domains.clone(),
            added: policy.command.added.clone(),
            state: Mutex::new(State {
                pot: policy.command.listed,
                withdrawn: BTreeSet::new(),
            }),
        }
    }

    fn state(&self) -> MutexGuard<'_, State> {
        self.state
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    fn without(&self, withdrawn: &BTreeSet<String>) -> Vec<String> {
        self.pot_domains
            .iter()
            .filter(|domain| !withdrawn.contains(*domain))
            .cloned()
            .collect()
    }

    fn narrow(&self, allowed: &[String]) -> Result<(), String> {
        match &self.control {
            Some(control) if control.is_open() => control.confine(allowed),
            _ => Err(CLOSED.to_owned()),
        }
    }

    /// The pot list as it is now.
    pub fn pot_domains(&self) -> Vec<String> {
        self.without(&self.state().withdrawn)
    }

    /// Narrow to the pot list: the session became a pot's work.
    pub(super) fn confine(&self) -> Result<(), String> {
        // Held while the sandbox takes it, so that a removal and this never
        // apply in the wrong order.
        let mut state = self.state();
        self.narrow(&self.without(&state.withdrawn))?;
        state.pot = true;
        Ok(())
    }

    /// Take away what the owner no longer lists; `listed` is the whole list
    /// as it is now. When the live allowlist holds a removed entry it is
    /// narrowed, which closes the connections opened before. An error means
    /// the sandbox still allows it: the caller stops the process.
    pub fn keep_command_domains(&self, listed: &[String]) -> Result<(), String> {
        let kept: BTreeSet<String> = listed.iter().map(|domain| entry(domain)).collect();
        let mut state = self.state();
        let mut withdrawn = state.withdrawn.clone();
        withdrawn.extend(
            self.added
                .iter()
                .filter(|domain| !kept.contains(*domain))
                .cloned(),
        );
        if withdrawn.len() == state.withdrawn.len() {
            return Ok(());
        }
        if state.pot {
            self.narrow(&self.without(&withdrawn))?;
        }
        state.withdrawn = withdrawn;
        Ok(())
    }
}
