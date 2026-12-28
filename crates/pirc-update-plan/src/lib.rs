//! The update plan (M10 step 6): one immutable plan per attempt, owned by
//! the coordinator (the updater on the Gateway host), shown by the Gateway
//! and approved by digest (6b). This crate holds what both sides must agree
//! on: the plan's fields, its digest, the states a plan moves through and
//! the messages of the updater's control socket ([`socket`]). The
//! coordinator's journal, which records the states, is the updater's.

pub mod participant;
pub mod socket;

use std::fmt;

use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};
use sha2::{Digest, Sha256};

/// The plan format this crate writes. A plan or journal of a higher format
/// is not acted on.
pub const FORMAT: u32 = 1;

/// What a plan does to the install.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Action {
    /// To a release the updater checked on GitHub.
    Update,
    /// Back to the components recorded as previous.
    Rollback,
}

/// How the owner approved the plan.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Consent {
    /// The owner ran the updater by hand (step 5d): starting it is the
    /// consent. Such a plan has no drain and no backup, so it may go from
    /// `ready` straight to `swapping`.
    OwnerCli,
    /// The owner approved the plan's digest through a bound management grant
    /// (6b, P37). Such a plan must be consented, drained and backed up
    /// before anything is swapped.
    BoundGrant,
    /// The plan is a participant's own record of a plan the coordinator on
    /// the Gateway host approved (step 6a, P48), or of a catch-up the
    /// coordinator offered. The Gateway drains for the coordinator, never
    /// for a node host, so such a plan backs up straight from `ready` and
    /// goes from `committed` to `done`; only the coordinator's answers move
    /// it past the swap.
    Participant,
}

/// Where the plan applies.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum Install {
    /// A Docker Compose install: its project and the directory it was
    /// started from.
    Compose { project: String, dir: String },
    /// A native archive install (step 6a): `releases/<version>/` under
    /// `root` and the `current` link the services start from.
    Native {
        mode: NativeMode,
        root: String,
        /// The archive's platform, as the release file names it
        /// (`linux-x86_64`, `linux-arm64`, `macos-arm64`).
        platform: String,
        /// The services on this host the plan restarts.
        services: Vec<Service>,
    },
}

/// Who runs the native updater (P46).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum NativeMode {
    /// The user who runs pirc (systemd user units, LaunchAgents): no
    /// privilege separation.
    User,
    /// A dedicated `pirc-updater` account owns the install; the services
    /// run as `pirc`.
    System,
}

/// A service a native plan restarts: what it runs and its unit (systemd)
/// or label (launchd).
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Service {
    pub role: Role,
    pub name: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Role {
    Gateway,
    Chat,
    Node,
}

/// One component the plan replaces, from one artifact to another (for
/// Compose, the images of the services `gateway`, `chat` and `web`, by
/// digest).
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Change {
    pub component: String,
    pub from: String,
    pub to: String,
}

/// The release a plan installs, as the updater read it on GitHub.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Release {
    pub tag: String,
    /// GitHub's `published_at` (RFC 3339).
    pub published_at: String,
}

/// The plan's fixed fields: everything the owner approves. States, snapshot
/// IDs and receipts are recorded beside it, never in it.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Plan {
    pub format: u32,
    /// `upd_` and 32 lower-case hex digits.
    pub id: String,
    pub action: Action,
    pub consent: Consent,
    pub install: Install,
    /// The installed version and the version the plan leads to.
    pub from_version: String,
    pub to_version: String,
    /// The checked release, for an update; none for a rollback.
    pub release: Option<Release>,
    pub changes: Vec<Change>,
    /// When the plan was made (RFC 3339).
    pub created_at: String,
}

/// SHA-256 in lower-case hex.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(transparent)]
pub struct PlanDigest(pub String);

impl fmt::Display for PlanDigest {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

impl Plan {
    /// The digest the owner approves: SHA-256 of the plan's JSON with object
    /// keys sorted and integral numbers written as integers, the same rule
    /// as the Gateway's `payload_hash`, so the Gateway's bound grant (6b) and
    /// the updater compute the same value.
    pub fn digest(&self) -> PlanDigest {
        let value = serde_json::to_value(self).expect("a plan serializes");
        PlanDigest(hex(&Sha256::digest(sorted(&value).to_string())))
    }

    /// The plan from its JSON, refused when its format is newer than this
    /// reader's or a field is missing or unknown.
    pub fn from_value(value: Value) -> Result<Self, String> {
        let format = value.get("format").and_then(Value::as_u64);
        match format {
            Some(format) if format > u64::from(FORMAT) => {
                return Err(format!(
                    "the plan has format {format}; this updater reads format {FORMAT}"
                ));
            }
            Some(_) => {}
            None => return Err("the plan has no format".to_owned()),
        }
        serde_json::from_value(value).map_err(|error| format!("the plan does not parse: {error}"))
    }
}

/// Object keys sorted; integral floats as integers (the Gateway's rule).
fn sorted(value: &Value) -> Value {
    match value {
        Value::Number(number) if number.is_f64() => number
            .as_f64()
            .filter(|f| f.fract() == 0.0 && f.abs() < 9.007_199_254_740_992e15)
            .map_or_else(|| value.clone(), |f| Value::from(f as i64)),
        Value::Array(items) => items.iter().map(sorted).collect(),
        Value::Object(object) => {
            let mut entries: Vec<_> = object.iter().collect();
            entries.sort_by(|a, b| a.0.cmp(b.0));
            Value::Object(
                entries
                    .into_iter()
                    .map(|(key, item)| (key.clone(), sorted(item)))
                    .collect::<Map<_, _>>(),
            )
        }
        _ => value.clone(),
    }
}

fn hex(bytes: &[u8]) -> String {
    use std::fmt::Write;
    bytes.iter().fold(String::new(), |mut text, byte| {
        let _ = write!(text, "{byte:02x}");
        text
    })
}

/// The states of a plan (step 6), stored and shown with Activity entries.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum State {
    Preparing,
    Ready,
    Consented,
    WaitingIdle,
    Draining,
    BackingUp,
    Swapping,
    Restarting,
    Migrating,
    AllHealthy,
    /// The durable decision: from here the plan is finished, never undone
    /// by restoring a snapshot.
    Committed,
    Resuming,
    Done,
    /// Stopped before anything was swapped; nothing changed.
    Aborted,
    /// A deadline passed before anything changed: a `ready` plan was not
    /// approved in time, or a consented one did not start draining before
    /// its consent's deadline.
    Expired,
    RollingBack,
    RolledBack,
    /// An outcome is unknown; the install stays fenced until it is resolved.
    RecoveryRequired,
}

impl State {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Preparing => "preparing",
            Self::Ready => "ready",
            Self::Consented => "consented",
            Self::WaitingIdle => "waiting_idle",
            Self::Draining => "draining",
            Self::BackingUp => "backing_up",
            Self::Swapping => "swapping",
            Self::Restarting => "restarting",
            Self::Migrating => "migrating",
            Self::AllHealthy => "all_healthy",
            Self::Committed => "committed",
            Self::Resuming => "resuming",
            Self::Done => "done",
            Self::Aborted => "aborted",
            Self::Expired => "expired",
            Self::RollingBack => "rolling_back",
            Self::RolledBack => "rolled_back",
            Self::RecoveryRequired => "recovery_required",
        }
    }

    /// The plan is over: another may start.
    pub fn is_final(self) -> bool {
        matches!(
            self,
            Self::Done | Self::Aborted | Self::Expired | Self::RolledBack
        )
    }

    /// Something may have been swapped and nothing is committed: an
    /// interrupted plan in this state is finished or rolled back, never left.
    pub fn is_changing(self) -> bool {
        matches!(
            self,
            Self::Swapping
                | Self::Restarting
                | Self::Migrating
                | Self::AllHealthy
                | Self::RollingBack
                | Self::RecoveryRequired
        )
    }

    /// Whether a plan approved by `consent` may go from `self` to `next`.
    pub fn may_become(self, next: State, consent: Consent) -> bool {
        use State::*;
        let changing_failure = matches!(next, RollingBack | RecoveryRequired);
        match self {
            Preparing => matches!(next, Ready | Aborted),
            Ready => match next {
                Consented | Aborted | Expired => true,
                // Only a plan the owner started by hand skips consent and
                // drain; it backs up first (`swapping` straight away is
                // what updaters before the backup recorded).
                BackingUp | Swapping => consent != Consent::BoundGrant,
                _ => false,
            },
            Consented => matches!(next, WaitingIdle | Draining | Aborted | Expired),
            WaitingIdle => matches!(next, Draining | Aborted | Expired),
            Draining => matches!(next, BackingUp | Aborted),
            BackingUp => matches!(next, Swapping | Aborted),
            // A participant that was backed up and has not switched its
            // release yet can still be told to leave the plan.
            Swapping => {
                next == Restarting
                    || (next == Aborted && consent == Consent::Participant)
                    || changing_failure
            }
            Restarting => matches!(next, Migrating | AllHealthy) || changing_failure,
            Migrating => next == AllHealthy || changing_failure,
            AllHealthy => next == Committed || changing_failure,
            // After the commit nothing is restored automatically.
            Committed => match next {
                Resuming => true,
                // No drain, nothing to resume.
                Done => consent != Consent::BoundGrant,
                _ => false,
            },
            Resuming => next == Done,
            RollingBack => matches!(next, RolledBack | RecoveryRequired),
            RecoveryRequired => matches!(next, RollingBack | RolledBack),
            // Renewing (P37): the owner approves the same plan again
            // without preparing it again. Only a plan that never started
            // draining expires, so nothing was changed.
            Expired => next == Ready && consent == Consent::BoundGrant,
            Done | Aborted | RolledBack => false,
        }
    }
}

impl fmt::Display for State {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    fn sample() -> Plan {
        Plan {
            format: FORMAT,
            id: "upd_0123456789abcdef0123456789abcdef".to_owned(),
            action: Action::Update,
            consent: Consent::OwnerCli,
            install: Install::Compose {
                project: "pirc".to_owned(),
                dir: "/srv/pirc".to_owned(),
            },
            from_version: "0.11.0".to_owned(),
            to_version: "0.11.1".to_owned(),
            release: Some(Release {
                tag: "v0.11.1".to_owned(),
                published_at: "2026-12-01T00:00:00Z".to_owned(),
            }),
            changes: vec![Change {
                component: "gateway".to_owned(),
                from: "ghcr.io/mozufu/pirc-gateway@sha256:11".to_owned(),
                to: "ghcr.io/mozufu/pirc-gateway@sha256:22".to_owned(),
            }],
            created_at: "2026-12-04T00:00:00Z".to_owned(),
        }
    }

    /// The value the Gateway's `payload_hash` gives for the same JSON (its
    /// own test checks the same vector): any change to the plan's fields or
    /// their encoding changes it.
    const SAMPLE_DIGEST: &str = "7130349b39d618c9d4f653286ece83a0d1288e2d96557c39638bb80407864f05";

    #[test]
    fn the_digest_is_of_sorted_json() {
        let plan = sample();
        let value = serde_json::to_value(&plan).unwrap();
        assert_eq!(
            value["install"],
            json!({"kind": "compose", "project": "pirc", "dir": "/srv/pirc"})
        );
        assert_eq!(value["consent"], "owner_cli");
        assert_eq!(value["fromVersion"], "0.11.0");
        let expected = hex(&Sha256::digest(sorted(&value).to_string()));
        assert_eq!(plan.digest().0, expected);
        assert_eq!(plan.digest().0, SAMPLE_DIGEST);
        let mut other = plan.clone();
        other.changes[0].to = "ghcr.io/mozufu/pirc-gateway@sha256:33".to_owned();
        assert_ne!(other.digest(), plan.digest());
        assert_eq!(Plan::from_value(value).unwrap(), plan);
    }

    /// A native plan: its own vector, so its encoding is fixed too.
    #[test]
    fn a_native_plan_has_a_fixed_encoding() {
        let mut plan = sample();
        plan.install = Install::Native {
            mode: NativeMode::User,
            root: "/home/pirc/.local/pirc".to_owned(),
            platform: "linux-x86_64".to_owned(),
            services: vec![
                Service {
                    role: Role::Gateway,
                    name: "pirc-gateway.service".to_owned(),
                },
                Service {
                    role: Role::Chat,
                    name: "pirc-chat.service".to_owned(),
                },
            ],
        };
        plan.changes = vec![Change {
            component: "archive".to_owned(),
            from: "v0.11.0".to_owned(),
            to: "sha256:22".to_owned(),
        }];
        let value = serde_json::to_value(&plan).unwrap();
        assert_eq!(
            value["install"],
            json!({
                "kind": "native", "mode": "user", "root": "/home/pirc/.local/pirc",
                "platform": "linux-x86_64",
                "services": [
                    {"role": "gateway", "name": "pirc-gateway.service"},
                    {"role": "chat", "name": "pirc-chat.service"}
                ]
            })
        );
        assert_eq!(plan.digest().0, NATIVE_DIGEST);
        assert_eq!(Plan::from_value(value).unwrap(), plan);
    }

    const NATIVE_DIGEST: &str = "19a4ff940a6543e1b7d327b5ae3cb105f08916fdb0ae520103b74ee76331a4a1";

    #[test]
    fn newer_or_unknown_plans_are_refused() {
        let mut value = serde_json::to_value(sample()).unwrap();
        value["format"] = json!(2);
        assert!(
            Plan::from_value(value.clone())
                .unwrap_err()
                .contains("format 2")
        );
        value["format"] = json!(1);
        value["extra"] = json!(true);
        assert!(Plan::from_value(value).is_err());
    }

    #[test]
    fn transitions() {
        use State::*;
        let cli = Consent::OwnerCli;
        let grant = Consent::BoundGrant;
        for (from, to) in [
            (Preparing, Ready),
            (Ready, BackingUp),
            (BackingUp, Swapping),
            (Ready, Swapping),
            (Swapping, Restarting),
            (Restarting, AllHealthy),
            (AllHealthy, Committed),
            (Committed, Done),
        ] {
            assert!(from.may_become(to, cli), "{from} → {to}");
        }
        // A granted plan must be consented, drained and backed up first.
        assert!(!Ready.may_become(Swapping, grant));
        assert!(!Ready.may_become(BackingUp, grant));
        // A participant's own record backs up from `ready` and finishes at
        // the commit, as a run by hand does.
        let part = Consent::Participant;
        assert!(Ready.may_become(BackingUp, part));
        assert!(Committed.may_become(Done, part));
        assert!(Swapping.may_become(Aborted, part));
        assert!(!Swapping.may_become(Aborted, grant));
        assert!(!Committed.may_become(Done, grant));
        for (from, to) in [
            (Ready, Consented),
            (Consented, WaitingIdle),
            (WaitingIdle, Draining),
            (Draining, BackingUp),
            (BackingUp, Swapping),
            (Swapping, Restarting),
            (Restarting, Migrating),
            (Migrating, AllHealthy),
            (AllHealthy, Committed),
            (Committed, Resuming),
            (Resuming, Done),
        ] {
            assert!(from.may_become(to, grant), "{from} → {to}");
        }
        // Before swapping a failure aborts; after it, it rolls back.
        assert!(Draining.may_become(Aborted, grant));
        assert!(!Swapping.may_become(Aborted, cli));
        assert!(Restarting.may_become(RollingBack, cli));
        // Nothing is restored after the commit.
        assert!(!Committed.may_become(RollingBack, cli));
        for state in [Done, Aborted, Expired, RolledBack] {
            assert!(state.is_final());
            assert!(!state.may_become(Preparing, cli));
        }
        // Only an expired plan approved through a bound grant is renewed.
        assert!(Expired.may_become(Ready, grant));
        assert!(!Expired.may_become(Ready, cli));
        assert!(!Expired.may_become(Consented, grant));
        assert!(!Aborted.may_become(Ready, grant));
        assert!(!RecoveryRequired.is_final());
    }
}
