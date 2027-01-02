//! Capability combinations (plans/security.md, Step 5): which legs of the
//! Rule of Two a pot's configuration holds, and whether the pot acts
//! unattended. When all three legs and unattended action meet, creating the
//! pot or saving its reach section needs the user's explicit confirmation.
//! The confirmation changes nothing else: the step 3 gate still decides
//! every call afterwards.
//!
//! The confirmation rule:
//!
//! - `POST /api/pots` and a `PATCH /api/pots/:id` that includes
//!   `permissions`, `autonomy` or `trust` need `confirmCombination: true`
//!   when the resulting configuration needs confirmation; otherwise they are
//!   refused with `409 combination_unconfirmed` and the combination in
//!   `details.combination`. Nothing is saved. The store checks this inside
//!   its transaction, after its own refusals (a stale revision, an archived
//!   pot, invalid input, unknown peers or locations, the pot limit).
//! - In the same transaction, such a save stores the revision it produced
//!   in `pots.combination_confirmed_revision`, or clears it when the result
//!   needs no confirmation.
//! - A save of only `profile`, `work` or `models`, and the other changes
//!   that move the revision (pause, resume, a reset of trust, an approved
//!   budget request, a handover), keep the stored confirmation and need
//!   none. The pot's own review interval is not a permission change: it
//!   leaves the revision and the stored confirmation as they are.
//! - Under the definition of unattended below, the pot's own `set_autonomy`
//!   is the only change a pot makes that can make it unattended. A call
//!   that leaves reviews on is refused with `409 combination_unconfirmed`
//!   when the result needs confirmation and no confirmation is stored
//!   ([`check_pot_change`]); turning reviews off always goes through.
//! - `confirmed` is true when the configuration needs confirmation and a
//!   confirmation is stored. A pot made before this step has none: the
//!   settings screen then shows the warning until the user confirms it.

use pirc_protocol::Mode;
use pirc_protocol::effect::{self, Caller, EffectClass, TrustPreset};
use rusqlite::{Connection, OptionalExtension, params};
use serde::Serialize;
use serde_json::{Value, json};

use super::store::{DmRule, PotInput};
use crate::error::{ApiError, ApiResult};

/// What a pot has besides its own settings.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Fixed {
    /// The tools the pot mode lists. `None` (no pot mode, or a mode without
    /// a list) counts as every tool.
    pub tools: Option<Vec<String>>,
    /// Whether the pot's prompt carries the user's approved USER memory
    /// entries.
    pub user_memory: bool,
}

impl Fixed {
    /// What every pot has today: the tools the pot mode lists, and the
    /// user's USER entries, which every pot reads.
    pub fn of(mode: Option<&Mode>) -> Self {
        Self {
            tools: mode.and_then(|mode| mode.tools.clone()),
            user_memory: true,
        }
    }

    /// What every pot of `app` has (the pot mode in its catalog).
    pub fn pots(app: &crate::app::AppState) -> Self {
        let catalog = app.catalog();
        let mode = pirc_protocol::ModeId::new("pot")
            .ok()
            .and_then(|id| catalog.modes.get(&id));
        Self::of(mode)
    }

    /// The legs the pot's tools hold.
    fn legs(&self) -> Combination {
        let Some(tools) = &self.tools else {
            return Combination {
                external_reading: true,
                sensitive_access: true,
                effect_or_outbound: true,
                unattended: false,
            };
        };
        let mut legs = Combination::default();
        for tool in tools {
            let one = tool_legs(tool);
            legs.external_reading |= one.external_reading;
            legs.sensitive_access |= one.sensitive_access;
            legs.effect_or_outbound |= one.effect_or_outbound;
        }
        legs
    }
}

/// Tools that read outside content although the effect table does not mark
/// them so: notes written at external trust, and work results.
const READS_OUTSIDE: &[&str] = &["memory_search", "work_status"];

/// Tools that read the user's private data.
const REACHES_PRIVATE: &[&str] = &[
    "calendar",
    "schedule",
    "recall",
    "observe_read",
    "memory_search",
    "history_search",
    "history_read",
];

/// The legs one tool holds; see [`combination`].
fn tool_legs(name: &str) -> Combination {
    let Some(class) = effect::tool_class(name, Caller::Work) else {
        // Unclassified: it counts toward every leg.
        return Combination {
            external_reading: true,
            sensitive_access: true,
            effect_or_outbound: true,
            unattended: false,
        };
    };
    Combination {
        external_reading: effect::tool_admits_external_content(name)
            || READS_OUTSIDE.contains(&name),
        sensitive_access: REACHES_PRIVATE.contains(&name),
        effect_or_outbound: matches!(
            class,
            EffectClass::ReversibleEffect | EffectClass::IrreversibleOrOutbound
        ) || name == "web_read",
        unattended: false,
    }
}

/// The legs a configuration holds and whether it acts unattended.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Combination {
    pub external_reading: bool,
    pub sensitive_access: bool,
    pub effect_or_outbound: bool,
    pub unattended: bool,
}

/// The one place that maps a pot's configuration to the legs of the Rule
/// of Two. When unsure, a setting or a tool counts toward a leg; a tool the
/// effect table (`pirc_protocol::effect`) does not know counts toward all
/// three.
///
/// 1. **External reading**: the pot can bring outside content into its
///    context. Held by any of:
///    - a tool the effect table marks as admitting external content
///      (`web_search`, `web_read`, `web_fetch`, the `browser_*` tools,
///      `bash`, `unsandboxed_bash`, `calendar`, `observe_read`, `recall`,
///      `schedule`), or `memory_search` (notes written at external trust)
///      or `work_status` (work results);
///    - an observe scope of any kind (events carry the source's free text);
///    - `dm.receive` other than `off` (another pot's message can carry what
///      it read);
///    - a work location (work sessions read the web and repositories);
///    - an outbound allowlist entry (reads there are not exits).
/// 2. **Sensitive access**: the pot can reach the user's private data.
///    Held by any of:
///    - the user's USER memory entries in the pot's prompt;
///    - a tool that reads private data: `calendar`, `schedule`, `recall`,
///      `observe_read`, `memory_search`, `history_search` or
///      `history_read`;
///    - an observe scope of any kind (sessions, workspaces, projects, the
///      calendar and schedules are the user's data);
///    - a work location, read or write (the user's files);
///    - `dm.send` or `dm.receive` other than `off` (another pot can pass
///      on what it can reach);
///    - Keep browser logins (`trust.keepBrowserLogins`, P49): the pot's
///      browser profile holds the logins the user or the pot made there.
/// 3. **Effect or outbound**: the pot can change something beyond its own
///    state, or send data out. Held by any of:
///    - a tool the effect table classes as a reversible effect or as
///      irreversible or outbound (for a pot: `bash`, `unsandboxed_bash`,
///      `sandbox_allow_domains`, `write`, `edit`, `message_send`,
///      `send_file`, `work_open`, `work_send`, `calendar`, `schedule`,
///      `handover_propose`, `budget_request`, `web_fetch` and the
///      `browser_*` tools that act on a page), or `web_read` (a read of an
///      address the pot was not given is an exit). `write` and `edit`
///      count only because the effect table classes them so: a pot's own
///      `write` and `edit` stay in its per-session directory, and counting
///      them errs on the safe side;
///    - `dm.send` other than `off`;
///    - a work location, read or write (work runs commands with network);
///    - an outbound allowlist entry (an address can carry data);
///    - the Trusted preset (the trust level adds no cards).
///
/// **Unattended**: the pot acts without the user's message, because its
/// autonomy review is on (`autonomy.intervalS` is set) or it has an observe
/// scope. This is the plan's definition: reminders and schedules the pot
/// made, and messages from other pots, also wake it without the user, but
/// they do not count as unattended here.
///
/// The pot mode lists tools of every leg and every pot reads USER entries,
/// so today the three legs hold for every pot and
/// [`Combination::needs_confirmation`] follows the unattended setting. The
/// settings named above still count, so the result stays correct when a
/// tool is taken out of the pot mode.
pub fn combination(input: &PotInput, fixed: &Fixed) -> Combination {
    let perm = &input.permissions;
    let observes = !perm.observe.is_empty();
    let works = !perm.work_locations.is_empty();
    let allowlist = !input.trust.outbound_allowlist.is_empty();
    let sends = perm.dm.send != DmRule::Off;
    let receives = perm.dm.receive != DmRule::Off;
    let tools = fixed.legs();
    Combination {
        external_reading: tools.external_reading || observes || receives || works || allowlist,
        sensitive_access: fixed.user_memory
            || tools.sensitive_access
            || observes
            || works
            || sends
            || receives
            || input.trust.keep_browser_logins,
        effect_or_outbound: tools.effect_or_outbound
            || sends
            || works
            || allowlist
            || input.trust.preset == TrustPreset::Trusted,
        unattended: input.autonomy.interval_s.is_some() || observes,
    }
}

impl Combination {
    /// All three legs and unattended action meet.
    pub fn needs_confirmation(self) -> bool {
        self.external_reading && self.sensitive_access && self.effect_or_outbound && self.unattended
    }

    /// The `combination` field of a pot, and of a refusal.
    pub fn json(self, confirmed: bool) -> Value {
        let needs = self.needs_confirmation();
        json!({
            "externalReading": self.external_reading,
            "sensitiveAccess": self.sensitive_access,
            "effectOrOutbound": self.effect_or_outbound,
            "unattended": self.unattended,
            "needsConfirmation": needs,
            "confirmed": needs && confirmed,
        })
    }

    /// A save that needs confirmation and did not carry it.
    pub fn unconfirmed(self) -> ApiError {
        ApiError::new(
            409,
            "combination_unconfirmed",
            "This pot reads outside content, can reach your private data, can act or send \
             outside, and acts on its own. Confirm this combination to save it.",
        )
        .with_details(json!({ "combination": self.json(false) }))
    }
}

/// The check of a user's create or save, run by the store inside its
/// transaction: the pot's fixed tools and whether the user confirmed.
pub struct Check<'a> {
    pub fixed: &'a Fixed,
    pub confirmed: bool,
}

impl Check<'_> {
    /// Refuses `input` when it needs confirmation and the user did not
    /// give it; otherwise whether to store a confirmation.
    pub fn needs(&self, input: &PotInput) -> ApiResult<bool> {
        let combination = combination(input, self.fixed);
        let needs = combination.needs_confirmation();
        if needs && !self.confirmed {
            return Err(combination.unconfirmed());
        }
        Ok(needs)
    }
}

/// A change the pot makes to its own settings, from `current` to `next`:
/// refused when it leaves the pot unattended through its reviews, the
/// result needs confirmation and the user has not confirmed a combination
/// for the pot. A change that turns reviews off always goes through.
pub fn check_pot_change(
    conn: &Connection,
    pot_id: &str,
    current: &PotInput,
    next: &PotInput,
    fixed: &Fixed,
) -> ApiResult<()> {
    let combination = combination(next, fixed);
    if next.autonomy.interval_s.is_none()
        || !combination.needs_confirmation()
        || confirmed_revision(conn, pot_id)?.is_some()
    {
        return Ok(());
    }
    let message = if self::combination(current, fixed).unattended {
        "With reviews on, you would act on your own while you read outside content, can reach \
         the user's private data and can act or send outside, and the user has not confirmed \
         this combination. Ask the user to confirm it in your settings (Reach section). Your \
         reviews did not change."
    } else {
        "Your reviews are off. Turning them on would make you act on your own while you read \
         outside content, can reach the user's private data and can act or send outside, and \
         the user has not confirmed this combination. Ask the user to turn reviews on in your \
         settings (Reach section) and confirm the combination there. Your reviews did not \
         change."
    };
    Err(ApiError::new(409, "combination_unconfirmed", message)
        .with_details(json!({ "combination": combination.json(false) })))
}

/// The revision whose save confirmed the pot's combination, if one did.
pub fn confirmed_revision(conn: &Connection, pot_id: &str) -> ApiResult<Option<i64>> {
    Ok(conn
        .query_row(
            "SELECT combination_confirmed_revision FROM pots WHERE id=?1",
            [pot_id],
            |row| row.get::<_, Option<i64>>(0),
        )
        .optional()?
        .flatten())
}

/// Stores the confirmation of a save at `revision` (`confirmed`), or clears
/// it. Only the pot at that revision changes.
pub fn record(conn: &Connection, pot_id: &str, revision: i64, confirmed: bool) -> ApiResult<()> {
    conn.execute(
        "UPDATE pots SET combination_confirmed_revision=?3 WHERE id=?1 AND revision=?2",
        params![pot_id, revision, confirmed.then_some(revision)],
    )?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::pots::store::{Autonomy, Location, Scope, ScopeKind};

    /// A pot that holds no leg through its settings: it answers only, sends
    /// and receives no messages, has no locations, no allowlist, the
    /// Standard preset and no review.
    fn quiet() -> PotInput {
        let mut input = crate::pots::tests::input("Quiet");
        let perm = &mut input.permissions;
        perm.reach = crate::pots::store::Reach::Answer;
        perm.observe.clear();
        perm.work_locations.clear();
        perm.dm.send = DmRule::Off;
        perm.dm.receive = DmRule::Off;
        perm.dm.send_to.clear();
        perm.dm.receive_from.clear();
        input.models.work_models.clear();
        input.autonomy = Autonomy { interval_s: None };
        input.trust = Default::default();
        input
    }

    /// No tools and no USER entries: only the settings count.
    fn bare() -> Fixed {
        Fixed {
            tools: Some(Vec::new()),
            user_memory: false,
        }
    }

    fn tools(names: &[&str]) -> Fixed {
        Fixed {
            tools: Some(names.iter().map(|name| (*name).to_owned()).collect()),
            user_memory: false,
        }
    }

    fn legs(external: bool, sensitive: bool, effect: bool, unattended: bool) -> Combination {
        Combination {
            external_reading: external,
            sensitive_access: sensitive,
            effect_or_outbound: effect,
            unattended,
        }
    }

    /// Every source of every leg, alone, on a configuration that holds no
    /// other leg.
    #[test]
    fn each_source_holds_exactly_its_legs() {
        type Change = fn(&mut PotInput);
        let rows: [(&str, Fixed, Change, Combination); 12] = [
            ("nothing", bare(), |_| {}, legs(false, false, false, false)),
            (
                "review on",
                bare(),
                |i| i.autonomy.interval_s = Some(3_600),
                legs(false, false, false, true),
            ),
            (
                "observe scope",
                bare(),
                |i| {
                    i.permissions.reach = crate::pots::store::Reach::Observe;
                    i.permissions.observe = vec![Scope {
                        kind: ScopeKind::Calendar,
                        r#ref: String::new(),
                        lead: false,
                    }];
                },
                legs(true, true, false, true),
            ),
            (
                "receives messages",
                bare(),
                |i| i.permissions.dm.receive = DmRule::All,
                legs(true, true, false, false),
            ),
            (
                "sends messages",
                bare(),
                |i| i.permissions.dm.send = DmRule::Selected,
                legs(false, true, true, false),
            ),
            (
                "work location",
                bare(),
                |i| {
                    i.permissions.reach = crate::pots::store::Reach::Work;
                    i.permissions.work_locations = vec![Location {
                        workspace_id: "node:repo".into(),
                        access: crate::pots::store::Access::Read,
                    }];
                },
                legs(true, true, true, false),
            ),
            (
                "outbound allowlist",
                bare(),
                |i| i.trust.outbound_allowlist = vec!["https://docs.example.com/".into()],
                legs(true, false, true, false),
            ),
            (
                "keep browser logins",
                bare(),
                |i| i.trust.keep_browser_logins = true,
                legs(false, true, false, false),
            ),
            (
                "trusted preset",
                bare(),
                |i| i.trust.preset = TrustPreset::Trusted,
                legs(false, false, true, false),
            ),
            (
                "strict preset",
                bare(),
                |i| i.trust.preset = TrustPreset::Strict,
                legs(false, false, false, false),
            ),
            (
                "USER entries",
                Fixed {
                    tools: Some(Vec::new()),
                    user_memory: true,
                },
                |_| {},
                legs(false, true, false, false),
            ),
            (
                "no tool list",
                Fixed {
                    tools: None,
                    user_memory: false,
                },
                |_| {},
                legs(true, true, true, false),
            ),
        ];
        for (name, fixed, change, expected) in rows {
            let mut input = quiet();
            change(&mut input);
            assert_eq!(combination(&input, &fixed), expected, "{name}");
        }
    }

    /// Each tool alone, on a configuration that holds no leg by its
    /// settings.
    #[test]
    fn each_tool_holds_exactly_its_legs() {
        let rows: &[(&str, Combination)] = &[
            ("web_search", legs(true, false, false, false)),
            // A read of an address the pot was not given is an exit.
            ("web_read", legs(true, false, true, false)),
            ("web_fetch", legs(true, false, true, false)),
            ("browser_click", legs(true, false, true, false)),
            ("browser_snapshot", legs(true, false, false, false)),
            ("bash", legs(true, false, true, false)),
            ("unsandboxed_bash", legs(true, false, true, false)),
            ("sandbox_allow_domains", legs(false, false, true, false)),
            ("calendar", legs(true, true, true, false)),
            ("schedule", legs(true, true, true, false)),
            ("recall", legs(true, true, false, false)),
            ("observe_read", legs(true, true, false, false)),
            ("memory_search", legs(true, true, false, false)),
            ("history_search", legs(false, true, false, false)),
            ("history_read", legs(false, true, false, false)),
            ("work_status", legs(true, false, false, false)),
            ("message_send", legs(false, false, true, false)),
            ("send_file", legs(false, false, true, false)),
            ("work_open", legs(false, false, true, false)),
            ("work_send", legs(false, false, true, false)),
            ("handover_propose", legs(false, false, true, false)),
            ("budget_request", legs(false, false, true, false)),
            ("write", legs(false, false, true, false)),
            ("read", legs(false, false, false, false)),
            ("memory_note", legs(false, false, false, false)),
            ("remind_me", legs(false, false, false, false)),
            ("set_autonomy", legs(false, false, false, false)),
            ("set_thinking", legs(false, false, false, false)),
            // A tool the effect table does not know counts toward all three.
            ("a_tool_nobody_classified", legs(true, true, true, false)),
        ];
        for (name, expected) in rows {
            assert_eq!(combination(&quiet(), &tools(&[name])), *expected, "{name}");
        }
    }

    /// Confirmation is needed exactly when all three legs and unattended
    /// action meet: every on and off of the four.
    #[test]
    fn confirmation_needs_every_leg_and_unattended_action() {
        type Change = fn(&mut PotInput);
        let reading: Change = |i| i.trust.outbound_allowlist = vec!["https://e.example/".into()];
        let sensitive: Change = |i| i.permissions.dm.receive = DmRule::All;
        let effect: Change = |i| i.trust.preset = TrustPreset::Trusted;
        let unattended: Change = |i| i.autonomy.interval_s = Some(3_600);
        for bits in 0..16u8 {
            let on = |bit: u8| bits & (1 << bit) != 0;
            let mut input = quiet();
            // The allowlist also holds the effect leg, and receiving also
            // holds external reading, so only these four sources are used
            // and the expected legs are worked out from them.
            if on(0) {
                reading(&mut input);
            }
            if on(1) {
                sensitive(&mut input);
            }
            if on(2) {
                effect(&mut input);
            }
            if on(3) {
                unattended(&mut input);
            }
            let got = combination(&input, &bare());
            let expected = legs(on(0) || on(1), on(1), on(0) || on(2), on(3));
            assert_eq!(got, expected, "bits {bits:04b}");
        }
        // The same over the legs themselves.
        for bits in 0..16u8 {
            let on = |bit: u8| bits & (1 << bit) != 0;
            let c = legs(on(0), on(1), on(2), on(3));
            assert_eq!(c.needs_confirmation(), bits == 0b1111, "legs {bits:04b}");
            let shown = c.json(true);
            assert_eq!(shown["needsConfirmation"], bits == 0b1111);
            assert_eq!(shown["confirmed"], bits == 0b1111);
            assert_eq!(c.json(false)["confirmed"], false);
        }
    }

    /// Keep browser logins is what makes the sensitive leg of a pot whose
    /// tools and other settings hold the other two: it needs confirmation
    /// only with it, and a pot that does not keep them is not changed by it.
    #[test]
    fn keeping_browser_logins_counts_as_sensitive_access() {
        let mut input = quiet();
        input.trust.outbound_allowlist = vec!["https://e.example/".into()];
        input.autonomy.interval_s = Some(3_600);
        let off = combination(&input, &bare());
        assert_eq!(off, legs(true, false, true, true));
        assert!(!off.needs_confirmation());
        input.trust.keep_browser_logins = true;
        let on = combination(&input, &bare());
        assert_eq!(on, legs(true, true, true, true));
        assert!(on.needs_confirmation());
        // Without unattended action it needs none.
        input.autonomy.interval_s = None;
        assert!(!combination(&input, &bare()).needs_confirmation());
        // The check of a save refuses it until the user confirms.
        input.autonomy.interval_s = Some(3_600);
        let fixed = bare();
        let check = |confirmed| Check {
            fixed: &fixed,
            confirmed,
        };
        assert_eq!(
            check(false).needs(&input).unwrap_err().code,
            "combination_unconfirmed"
        );
        assert!(check(true).needs(&input).unwrap());
    }

    /// The pot mode as it ships holds every leg, so only unattended action
    /// decides.
    #[test]
    fn the_shipped_pot_mode_holds_every_leg() {
        let catalog = crate::app::test_modes();
        let mode = catalog
            .modes
            .get(&pirc_protocol::ModeId::new("pot").unwrap())
            .unwrap();
        let fixed = Fixed::of(Some(mode));
        let mut input = quiet();
        assert_eq!(combination(&input, &fixed), legs(true, true, true, false));
        input.autonomy.interval_s = Some(172_800);
        assert!(combination(&input, &fixed).needs_confirmation());
        assert_eq!(Fixed::of(None).tools, None);
    }
}
