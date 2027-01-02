//! Effect classes, input trust and trust presets (plans/security.md, Step 3;
//! P29, P40, P41, P42).
//!
//! The table here is shared by the Gateway, which decides a pot's own
//! operations (`pot.*`) and the tool calls of pot and pot work sessions, and
//! the Node, which asks the Gateway before such a call ([`node_gate`]). It
//! lives in this crate because the Gateway, the Node and the agent all
//! depend on it and [`crate::mode::TOOL_NAMES`] is defined here.
//! The model never sees this table as a rule: it is enforcement data.
//!
//! Classes describe the effect the backend can enforce, not a tool's name or
//! the model's explanation. A call that can do several things has the most
//! restrictive class that applies. A name with no class is refused.

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::reader::{WEB_READ_RAW_ARG, WEB_READ_TOOL};

/// What an effect can do, from least to most restrictive for ordinary
/// effects. [`EffectClass::RawPageAccess`] stands apart: it is a read that a
/// pot may only make with the user's approval (P40).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum EffectClass {
    /// Reads only.
    Read,
    /// Writes only the pot's own state: notes, reminders, its thinking level
    /// and review interval, its own session's lists.
    Internal,
    /// Opens or instructs work in a write location (file changes are covered
    /// by checkpoints), messages or wakes another pot or agent inside pirc.
    ReversibleEffect,
    /// Network writes, anything sent beyond pirc, deleting, handing over,
    /// starting an `ask` model, asking for money, changing any setting other
    /// than the pot's own internal ones.
    IrreversibleOrOutbound,
    /// A pot reading a web page itself (`web_fetch`, `browser_*`,
    /// `web_read` with `raw: true`): always an approval card for pots, even
    /// under Trusted.
    RawPageAccess,
}

impl EffectClass {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Read => "read",
            Self::Internal => "internal",
            Self::ReversibleEffect => "reversible_effect",
            Self::IrreversibleOrOutbound => "irreversible_or_outbound",
            Self::RawPageAccess => "raw_page_access",
        }
    }

    pub fn parse(value: &str) -> Option<Self> {
        [
            Self::Read,
            Self::Internal,
            Self::ReversibleEffect,
            Self::IrreversibleOrOutbound,
            Self::RawPageAccess,
        ]
        .into_iter()
        .find(|class| class.as_str() == value)
    }
}

/// The trust of an input or a session context. `External` is the lower
/// level: content that neither the user nor pirc wrote, or whose provenance
/// is unknown.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Trust {
    Clean,
    External,
}

impl Trust {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Clean => "clean",
            Self::External => "external",
        }
    }

    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "clean" => Some(Self::Clean),
            "external" => Some(Self::External),
            _ => None,
        }
    }

    /// The lower of two levels: derivatives keep the lowest input trust.
    #[must_use]
    pub fn and(self, other: Self) -> Self {
        if self == Self::External || other == Self::External {
            Self::External
        } else {
            Self::Clean
        }
    }

    /// A stored level; anything unknown is not clean.
    pub fn parse_or_external(value: Option<&str>) -> Self {
        value.and_then(Self::parse).unwrap_or(Self::External)
    }
}

/// A pot's trust preset (P29). It decides only what an _external_ context
/// may do without a card; it never widens a permission.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TrustPreset {
    /// Reversible and irreversible or outbound calls become cards.
    Strict,
    /// Irreversible or outbound calls become cards.
    #[default]
    Standard,
    /// Trust adds no cards, except a pot's raw page access.
    Trusted,
}

impl TrustPreset {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Strict => "strict",
            Self::Standard => "standard",
            Self::Trusted => "trusted",
        }
    }

    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "strict" => Some(Self::Strict),
            "standard" => Some(Self::Standard),
            "trusted" => Some(Self::Trusted),
            _ => None,
        }
    }
}

/// Whose call is classified: a pot's own session, or a work session (one a
/// pot opened, or the user's own). P40 applies to pots only.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Caller {
    Pot,
    Work,
}

/// What the preset table says about one call whose permissions allow it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Gate {
    /// Runs within the caller's permissions.
    Run,
    /// Needs the user's approval: an approval card, or a grant the user gave
    /// for it beforehand.
    Card,
}

/// The preset table of plans/security.md, Step 3. `trust` is the effective
/// trust of the call: external if the context or any input of the run is.
/// Permissions are decided before this and a refusal is never a card.
pub fn gate(preset: TrustPreset, trust: Trust, class: EffectClass, caller: Caller) -> Gate {
    let class = match (class, caller) {
        (EffectClass::RawPageAccess, Caller::Pot) => return Gate::Card,
        // Work sessions keep their existing behavior for page reads (P40);
        // the page tools' own class comes from `tool_class` with `Work`.
        (EffectClass::RawPageAccess, Caller::Work) => EffectClass::Read,
        (class, _) => class,
    };
    if trust == Trust::Clean {
        return Gate::Run;
    }
    match (preset, class) {
        (_, EffectClass::Read | EffectClass::Internal) => Gate::Run,
        (TrustPreset::Trusted, _) => Gate::Run,
        (TrustPreset::Standard, EffectClass::ReversibleEffect) => Gate::Run,
        (TrustPreset::Strict | TrustPreset::Standard, _) => Gate::Card,
    }
}

/// One tool's entry in the table.
struct ToolEntry {
    name: &'static str,
    /// The class of its most restrictive effect, apart from P40.
    class: EffectClass,
    /// A page read that is raw page access for a pot (P40).
    raw_page: bool,
    /// Its results are content that neither the user nor pirc wrote: a pot
    /// or work context that receives them becomes external.
    external_content: bool,
    /// Every call is a Gateway operation that the Gateway decides itself
    /// (`pot.*`, `schedule.*`, `calendar.*`, `web.search`): the Node does
    /// not ask the gate first, so one call never makes two cards.
    gateway_op: bool,
}

const fn tool(name: &'static str, class: EffectClass) -> ToolEntry {
    ToolEntry {
        name,
        class,
        raw_page: false,
        external_content: false,
        gateway_op: false,
    }
}

/// Runs commands whose output can carry anything they fetched or read: a
/// pot or work context that receives it becomes external. Every shell call
/// of a pot makes its context external; this is a pot's normal state (P42),
/// and nothing a command printed can then pass for clean input.
const fn shell(name: &'static str, class: EffectClass) -> ToolEntry {
    ToolEntry {
        name,
        class,
        raw_page: false,
        external_content: true,
        gateway_op: false,
    }
}

/// A browser tool: raw page access for pots, external content for everyone.
const fn page(name: &'static str, class: EffectClass) -> ToolEntry {
    ToolEntry {
        name,
        class,
        raw_page: true,
        external_content: true,
        gateway_op: false,
    }
}

const fn external(name: &'static str, class: EffectClass) -> ToolEntry {
    ToolEntry {
        name,
        class,
        raw_page: false,
        external_content: true,
        gateway_op: false,
    }
}

/// A tool whose every call is a Gateway operation the Gateway decides.
const fn gateway(entry: ToolEntry) -> ToolEntry {
    ToolEntry {
        gateway_op: true,
        ..entry
    }
}

use EffectClass::{Internal, IrreversibleOrOutbound, Read, ReversibleEffect};

/// Every tool of [`crate::mode::TOOL_NAMES`] (a test keeps them equal).
const TOOLS: &[ToolEntry] = &[
    tool("agent_ask", ReversibleEffect),
    tool("agent_inbox", Read),
    tool("agent_list", Read),
    tool("agent_reply", ReversibleEffect),
    tool("agent_send", ReversibleEffect),
    tool("agent_spawn", ReversibleEffect),
    tool("agent_stop", Internal),
    tool("agent_wait", Read),
    tool("ask_user_question", Read),
    // Runs unsandboxed commands, like `unsandboxed_bash`.
    shell("background_task", IrreversibleOrOutbound),
    // Reversible only because its boundary enforces it: writes stay in the
    // sandbox's writable paths (covered by checkpoints in work, the pot's
    // private directory for a pot) and its network stays inside the sandbox
    // domain allowlist (P41), which the Node enforces for pots and for work
    // started from an external context.
    shell("bash", ReversibleEffect),
    tool("board_post", ReversibleEffect),
    tool("board_read", Read),
    // Clicks, keys and form fields can submit data to the page's site.
    page("browser_click", IrreversibleOrOutbound),
    page("browser_handoff", Read),
    // The address is a destination the caller chooses: an exit (P41).
    page("browser_navigate", IrreversibleOrOutbound),
    page("browser_press", IrreversibleOrOutbound),
    page("browser_record", Read),
    page("browser_screenshot", Read),
    page("browser_select", IrreversibleOrOutbound),
    page("browser_snapshot", Read),
    // Can open a tab at an address.
    page("browser_tabs", IrreversibleOrOutbound),
    page("browser_type", IrreversibleOrOutbound),
    page("browser_wait_for", Read),
    gateway(tool("budget_request", IrreversibleOrOutbound)),
    gateway(tool("budget_status", Read)),
    // Proposes changes to the user's calendar events; its reads return
    // event text that invitations and other people write.
    gateway(external("calendar", IrreversibleOrOutbound)),
    tool("create_goal", Internal),
    tool("edit", ReversibleEffect),
    tool("find", Read),
    tool("get_goal", Read),
    tool("grep", Read),
    gateway(tool("handover_propose", IrreversibleOrOutbound)),
    tool("ls", Read),
    gateway(tool("memory_note", Internal)),
    // Proposes a change to the user's own entries.
    tool("memory_propose_user", IrreversibleOrOutbound),
    gateway(tool("memory_search", Read)),
    gateway(tool("message_send", ReversibleEffect)),
    gateway(tool("observe_note", Internal)),
    // Observed events carry source free text.
    gateway(external("observe_read", Read)),
    tool("read", Read),
    // Other sessions' records: provenance unknown here.
    external("recall", Read),
    gateway(tool("remind_me", Internal)),
    tool("history_search", Read),
    tool("history_read", Read),
    // Widens the sandbox's exits.
    tool("sandbox_add_folder", IrreversibleOrOutbound),
    tool("sandbox_allow_domains", IrreversibleOrOutbound),
    // A run's result is an agent's answer to whatever it read.
    gateway(external("schedule", IrreversibleOrOutbound)),
    gateway(tool("send_file", ReversibleEffect)),
    gateway(tool("set_autonomy", Internal)),
    gateway(tool("set_thinking", Internal)),
    tool("subagent", ReversibleEffect),
    tool("task_create", Internal),
    tool("task_get", Read),
    tool("task_list", Read),
    tool("task_update", Internal),
    tool("todo", Internal),
    shell("unsandboxed_bash", IrreversibleOrOutbound),
    tool("update_goal", Internal),
    // Loads an address the caller chooses in the browser: an exit (P41),
    // and raw page access for a pot (P40).
    page("web_fetch", IrreversibleOrOutbound),
    // A digest of the page from the reader (plans/security.md, Step 3b): a
    // read of external content. With `raw: true` it is raw page access for
    // a pot ([`tool_call_class`]); the Gateway classes a digest read of an
    // address the pot was not given as an exit (P41).
    external("web_read", Read),
    // The query goes only to the configured search provider (P41).
    gateway(external("web_search", Read)),
    gateway(tool("work_open", ReversibleEffect)),
    gateway(tool("work_send", ReversibleEffect)),
    // Work results inherit the work's trust; the Gateway applies it.
    gateway(tool("work_status", Read)),
    tool("write", ReversibleEffect),
];

fn entry(name: &str) -> Option<&'static ToolEntry> {
    TOOLS.iter().find(|entry| entry.name == name)
}

/// The class of a tool call, for `caller`. `None`: unclassified, refused.
pub fn tool_class(name: &str, caller: Caller) -> Option<EffectClass> {
    let entry = entry(name)?;
    Some(match caller {
        Caller::Pot if entry.raw_page => EffectClass::RawPageAccess,
        _ => entry.class,
    })
}

/// The class of one call of a tool, with its arguments, for `caller`.
/// `None`: unclassified, refused. As [`tool_class`], except that a pot's
/// `web_read` that asks for the page itself is raw page access (P40).
/// `args` is `None` when the arguments are unknown (too long to send); a
/// call whose arguments do not show it is a digest read is treated as raw.
pub fn tool_call_class(name: &str, caller: Caller, args: Option<&Value>) -> Option<EffectClass> {
    if caller == Caller::Pot && raw_page_call(name, args) {
        return tool_class(name, caller).map(|_| EffectClass::RawPageAccess);
    }
    tool_class(name, caller)
}

/// Whether a call of `name` with `args` reads a page itself: a raw page
/// tool ([`raw_page_tool`]), or `web_read` unless its `raw` argument is
/// absent, `null` or `false`. Unknown arguments (`None`), and a `raw` of
/// any other value, count as raw: the stricter reading.
pub fn raw_page_call(name: &str, args: Option<&Value>) -> bool {
    if name != WEB_READ_TOOL {
        return raw_page_tool(name);
    }
    let Some(args) = args else {
        return true;
    };
    !matches!(
        args.get(WEB_READ_RAW_ARG),
        None | Some(Value::Null) | Some(Value::Bool(false))
    )
}

/// Whether a tool's results are external content (plans/security.md, input
/// trust table: web and reader content is external; shell output can carry
/// whatever a command fetched). A pot's context or a work's trust that
/// receives them becomes external.
pub fn tool_admits_external_content(name: &str) -> bool {
    entry(name).is_some_and(|entry| entry.external_content)
}

/// Whether every call of a tool is a Gateway operation that the Gateway
/// decides itself when it is asked (`pot.*`, `schedule.*`, `calendar.*`,
/// `web.search`, memory).
pub fn decided_at_gateway_op(name: &str) -> bool {
    entry(name).is_some_and(|entry| entry.gateway_op)
}

/// What the Node does before it runs a tool in a session the gate covers: a
/// pot's own session ([`Caller::Pot`]), or work a pot opened or instructed
/// ([`Caller::Work`]). The Gateway decides every call the Node asks about;
/// the Node keeps no level of its own.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NodeGate {
    /// Runs without asking: a read or an internal change that does not
    /// bring outside content in, or a Gateway operation the Gateway decides
    /// when it is asked.
    Run,
    /// Asks the Gateway first; the call runs only if it answers `allowed`.
    Ask,
    /// Not in the table: refused.
    Refuse,
}

/// [`NodeGate`] for one tool call of `caller`. A tool of the transport
/// wrappers (`ptc`, `ptc_docs`) is not an effect: its operations are each
/// decided on their own, and the Node does not ask about the wrapper.
pub fn node_gate(name: &str, caller: Caller) -> NodeGate {
    let Some(entry) = entry(name) else {
        return NodeGate::Refuse;
    };
    if entry.gateway_op {
        return NodeGate::Run;
    }
    match tool_class(name, caller) {
        Some(EffectClass::Read | EffectClass::Internal) if !entry.external_content => NodeGate::Run,
        Some(_) => NodeGate::Ask,
        None => NodeGate::Refuse,
    }
}

/// The more restrictive of two ordinary classes, for a call the Node
/// classified more narrowly than its tool (a `bash` command that pushes).
/// Raw page access is kept: it is never relaxed by an ordinary class.
#[must_use]
pub fn stricter(a: EffectClass, b: EffectClass) -> EffectClass {
    let rank = |class: EffectClass| match class {
        EffectClass::Read => 0,
        EffectClass::Internal => 1,
        EffectClass::ReversibleEffect => 2,
        EffectClass::IrreversibleOrOutbound => 3,
        EffectClass::RawPageAccess => 4,
    };
    if rank(b) > rank(a) { b } else { a }
}

/// The agent operation a Node asks the gate with before a tool call
/// (`agent_request`).
pub const GATE_TOOL_OP: &str = "gate.tool";
/// The agent operation that claims a pot's instruction at the last point
/// before it enters the session's history or a model request
/// (`agent_request`). Its argument is `{ "instructionId": string }`; the
/// Gateway answers `{ "claimed": true }` (with the model and thinking level
/// the first instruction of a start was admitted with) or refuses with
/// [`INSTRUCTION_REFUSED`].
pub const CLAIM_INSTRUCTION_OP: &str = "gate.instruction";
/// The error code of a refused instruction claim.
pub const INSTRUCTION_REFUSED: &str = "instruction_refused";
/// The argument a pot's raw page call states its reason in (P40). Pot
/// sessions only: work sessions' tool schemas do not have it.
pub const PAGE_REASON_ARG: &str = "reason";
/// The longest reason a raw page call may state, in characters.
pub const PAGE_REASON_MAX: usize = 500;

/// Whether every pot call of `name` is raw page access (P40): `web_fetch`
/// and every `browser_*` tool. A `web_read` call is raw page access only
/// when it asks for the page itself ([`raw_page_call`]).
pub fn raw_page_tool(name: &str) -> bool {
    entry(name).is_some_and(|entry| entry.raw_page)
}

/// Every Gateway operation of a pot's own session, with the tool that calls
/// it and its class. A call is classified by its most restrictive effect;
/// the Gateway may name a less restrictive class for a narrower call it can
/// tell apart (a message to the user in the pot's own direct thread is
/// internal).
pub const POT_OPS: &[(&str, &str, EffectClass)] = &[
    ("pot.context", "", Read),
    ("pot.message.send", "message_send", ReversibleEffect),
    ("pot.file.send", "send_file", ReversibleEffect),
    ("pot.work.open", "work_open", ReversibleEffect),
    ("pot.work.send", "work_send", ReversibleEffect),
    ("pot.work.status", "work_status", Read),
    ("pot.autonomy.set", "set_autonomy", Internal),
    ("pot.reminder.create", "remind_me", Internal),
    ("pot.thinking.set", "set_thinking", Internal),
    // Reported by the agent runtime when it moves to a fallback model.
    ("pot.fallback", "", Internal),
    ("pot.budget.status", "budget_status", Read),
    (
        "pot.budget.request",
        "budget_request",
        IrreversibleOrOutbound,
    ),
    ("pot.observe.note", "observe_note", Internal),
    ("pot.memory.note", "memory_note", Internal),
    ("pot.memory.search", "memory_search", Read),
    (
        "pot.handover.propose",
        "handover_propose",
        IrreversibleOrOutbound,
    ),
    ("pot.observe.read", "observe_read", Read),
    // The user's schedules and calendar, through the `schedule` and
    // `calendar` tools. A tool names the class of its most restrictive
    // operation; the Gateway decides each operation by its own class.
    ("schedule.list", "", Read),
    ("schedule.result", "", Read),
    // A proposal waits for the user's own confirmation card.
    ("schedule.create", "", IrreversibleOrOutbound),
    ("schedule.update", "", IrreversibleOrOutbound),
    ("schedule.delete", "", IrreversibleOrOutbound),
    // Pausing stops future runs and is undone by resuming.
    ("schedule.pause", "", ReversibleEffect),
    // Resuming and running start agent runs with the user's authority.
    ("schedule.resume", "", IrreversibleOrOutbound),
    ("schedule.run", "", IrreversibleOrOutbound),
    ("calendar.query", "", Read),
    ("calendar.get", "", Read),
    ("calendar.proposeCreate", "", IrreversibleOrOutbound),
    ("calendar.proposeUpdate", "", IrreversibleOrOutbound),
    ("calendar.proposeDelete", "", IrreversibleOrOutbound),
    ("calendar.proposalResult", "", Read),
];

/// The class of a pot operation. `None`: unclassified, refused.
pub fn op_class(op: &str) -> Option<EffectClass> {
    POT_OPS
        .iter()
        .find(|(name, ..)| *name == op)
        .map(|(_, _, class)| *class)
}

/// The class of a tool or a pot operation, for `caller`.
pub fn effect_class(name: &str, caller: Caller) -> Option<EffectClass> {
    op_class(name).or_else(|| tool_class(name, caller))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::mode::TOOL_NAMES;

    #[test]
    fn every_tool_and_pot_operation_is_classified_once() {
        for name in TOOL_NAMES {
            assert!(tool_class(name, Caller::Pot).is_some(), "{name}");
            assert!(tool_class(name, Caller::Work).is_some(), "{name}");
        }
        for (index, entry) in TOOLS.iter().enumerate() {
            assert!(
                TOOL_NAMES.contains(&entry.name),
                "{} is no tool",
                entry.name
            );
            assert!(
                !TOOLS[..index].iter().any(|e| e.name == entry.name),
                "{} twice",
                entry.name
            );
        }
        assert_eq!(TOOLS.len(), TOOL_NAMES.len());
        for (index, (op, tool, class)) in POT_OPS.iter().enumerate() {
            assert_eq!(op_class(op), Some(*class));
            assert!(!POT_OPS[..index].iter().any(|(o, ..)| o == op), "{op}");
            if !tool.is_empty() {
                // An operation and the tool that calls it agree.
                assert_eq!(tool_class(tool, Caller::Pot), Some(*class), "{op}");
            }
        }
        assert_eq!(effect_class("made_up", Caller::Pot), None);
        assert_eq!(effect_class("pot.made_up", Caller::Pot), None);
    }

    /// Tools pinned one by one (plans/security.md, Step 9): the class a
    /// pot and its work get, whether results make the context external, and
    /// whether the Node asks the gate before the call. A change to the table
    /// for one of them has to change this list too.
    #[test]
    fn each_named_tool_has_its_class() {
        use EffectClass::RawPageAccess as Raw;
        use NodeGate::{Ask, Run};
        // (tool, class for work, class for a pot, external content, gate)
        let cases: &[(&str, EffectClass, EffectClass, bool, NodeGate)] = &[
            ("agent_ask", ReversibleEffect, ReversibleEffect, false, Ask),
            ("agent_inbox", Read, Read, false, Run),
            ("agent_list", Read, Read, false, Run),
            (
                "agent_reply",
                ReversibleEffect,
                ReversibleEffect,
                false,
                Ask,
            ),
            ("agent_send", ReversibleEffect, ReversibleEffect, false, Ask),
            (
                "agent_spawn",
                ReversibleEffect,
                ReversibleEffect,
                false,
                Ask,
            ),
            ("agent_stop", Internal, Internal, false, Run),
            ("agent_wait", Read, Read, false, Run),
            ("board_post", ReversibleEffect, ReversibleEffect, false, Ask),
            ("subagent", ReversibleEffect, ReversibleEffect, false, Ask),
            (
                "memory_propose_user",
                IrreversibleOrOutbound,
                IrreversibleOrOutbound,
                false,
                Ask,
            ),
            (
                "background_task",
                IrreversibleOrOutbound,
                IrreversibleOrOutbound,
                true,
                Ask,
            ),
            ("browser_click", IrreversibleOrOutbound, Raw, true, Ask),
            ("browser_handoff", Read, Raw, true, Ask),
            ("browser_navigate", IrreversibleOrOutbound, Raw, true, Ask),
            ("browser_press", IrreversibleOrOutbound, Raw, true, Ask),
            ("browser_record", Read, Raw, true, Ask),
            ("browser_screenshot", Read, Raw, true, Ask),
            ("browser_select", IrreversibleOrOutbound, Raw, true, Ask),
            ("browser_snapshot", Read, Raw, true, Ask),
            ("browser_tabs", IrreversibleOrOutbound, Raw, true, Ask),
            ("browser_type", IrreversibleOrOutbound, Raw, true, Ask),
            ("browser_wait_for", Read, Raw, true, Ask),
            ("todo", Internal, Internal, false, Run),
            ("task_create", Internal, Internal, false, Run),
            ("task_get", Read, Read, false, Run),
            ("task_list", Read, Read, false, Run),
            ("task_update", Internal, Internal, false, Run),
            ("create_goal", Internal, Internal, false, Run),
            ("get_goal", Read, Read, false, Run),
            ("update_goal", Internal, Internal, false, Run),
            ("board_read", Read, Read, false, Run),
            ("ask_user_question", Read, Read, false, Run),
            ("find", Read, Read, false, Run),
            ("grep", Read, Read, false, Run),
            ("ls", Read, Read, false, Run),
            ("read", Read, Read, false, Run),
            ("history_search", Read, Read, false, Run),
            ("history_read", Read, Read, false, Run),
            ("edit", ReversibleEffect, ReversibleEffect, false, Ask),
            ("write", ReversibleEffect, ReversibleEffect, false, Ask),
            ("bash", ReversibleEffect, ReversibleEffect, true, Ask),
        ];
        for &(name, work, pot, external, gate) in cases {
            assert_eq!(tool_class(name, Caller::Work), Some(work), "{name}");
            assert_eq!(tool_class(name, Caller::Pot), Some(pot), "{name}");
            assert_eq!(tool_admits_external_content(name), external, "{name}");
            assert_eq!(node_gate(name, Caller::Work), gate, "{name}");
            assert_eq!(node_gate(name, Caller::Pot), gate, "{name}");
        }
        // Every tool of these families, and every goal tool, is listed above.
        for name in TOOL_NAMES.iter().filter(|name| {
            ["agent_", "browser_", "task_", "history_"]
                .iter()
                .any(|prefix| name.starts_with(prefix))
                || name.ends_with("_goal")
        }) {
            assert!(cases.iter().any(|case| case.0 == *name), "{name}");
        }
    }

    #[test]
    fn page_reads_are_raw_page_access_for_pots_only() {
        for name in TOOL_NAMES
            .iter()
            .filter(|name| name.starts_with("browser_"))
        {
            assert_eq!(
                tool_class(name, Caller::Pot),
                Some(EffectClass::RawPageAccess)
            );
            assert_ne!(
                tool_class(name, Caller::Work),
                Some(EffectClass::RawPageAccess)
            );
            assert!(tool_admits_external_content(name));
            assert!(raw_page_tool(name));
            assert_eq!(node_gate(name, Caller::Pot), NodeGate::Ask);
        }
        assert_eq!(
            tool_class("web_fetch", Caller::Pot),
            Some(EffectClass::RawPageAccess)
        );
        assert_eq!(
            tool_class("unsandboxed_bash", Caller::Pot),
            Some(EffectClass::IrreversibleOrOutbound)
        );
        assert_eq!(
            tool_class("web_search", Caller::Pot),
            Some(EffectClass::Read)
        );
        assert!(tool_admits_external_content("web_search"));
        assert!(!tool_admits_external_content("read"));
        // Third-party event text and agents' run results.
        assert!(tool_admits_external_content("calendar"));
        assert!(tool_admits_external_content("schedule"));
        // Shell output is outside content for a pot and for its work alike,
        // so clean work cannot carry a fetched page back as clean.
        for name in ["bash", "unsandboxed_bash", "background_task"] {
            assert!(tool_admits_external_content(name), "{name}");
        }
        assert!(raw_page_tool("web_fetch"));
        assert!(!raw_page_tool("web_search"));
    }

    #[test]
    fn a_pot_s_raw_web_read_is_raw_page_access() {
        use serde_json::json;
        let read = Some(EffectClass::Read);
        let raw = Some(EffectClass::RawPageAccess);
        assert_eq!(tool_class("web_read", Caller::Pot), read);
        assert!(!raw_page_tool("web_read"));
        assert!(tool_admits_external_content("web_read"));
        assert!(!decided_at_gateway_op("web_read"));
        // The Node asks the Gateway about every call: it checks the reader,
        // the address and the raw page approval.
        assert_eq!(node_gate("web_read", Caller::Pot), NodeGate::Ask);
        let digest = [
            json!({ "url": "https://example.com/" }),
            json!({ "url": "https://example.com/", "raw": false }),
            json!({ "url": "https://example.com/", "raw": null }),
            json!({ "url": "https://example.com/", "question": "When?" }),
        ];
        let page = [
            json!({ "url": "https://example.com/", "raw": true }),
            json!({ "url": "https://example.com/", "raw": "true" }),
            json!({ "url": "https://example.com/", "raw": 1 }),
            json!({ "url": "https://example.com/", "raw": "false" }),
        ];
        for args in &digest {
            assert!(!raw_page_call("web_read", Some(args)), "{args}");
            assert_eq!(tool_call_class("web_read", Caller::Pot, Some(args)), read);
            assert_eq!(tool_call_class("web_read", Caller::Work, Some(args)), read);
        }
        for args in &page {
            assert!(raw_page_call("web_read", Some(args)), "{args}");
            assert_eq!(tool_call_class("web_read", Caller::Pot, Some(args)), raw);
            // Work sessions keep their preset behavior.
            assert_eq!(tool_call_class("web_read", Caller::Work, Some(args)), read);
        }
        // Unknown arguments are the stricter reading.
        assert!(raw_page_call("web_read", None));
        assert_eq!(tool_call_class("web_read", Caller::Pot, None), raw);
        assert_eq!(tool_call_class("web_read", Caller::Work, None), read);
        // Every other tool is classed as by its name.
        let any = json!({ "raw": true });
        for caller in [Caller::Pot, Caller::Work] {
            for name in TOOL_NAMES.iter().filter(|name| **name != "web_read") {
                for args in [None, Some(&any)] {
                    assert_eq!(
                        tool_call_class(name, caller, args),
                        tool_class(name, caller),
                        "{name}"
                    );
                    assert_eq!(raw_page_call(name, args), raw_page_tool(name), "{name}");
                }
            }
        }
        assert_eq!(tool_call_class("made_up", Caller::Pot, None), None);
    }

    #[test]
    fn the_node_asks_about_every_call_that_is_not_a_plain_read() {
        use NodeGate::*;
        for caller in [Caller::Pot, Caller::Work] {
            for name in TOOL_NAMES {
                let class = tool_class(name, caller).unwrap();
                let plain_read = matches!(class, EffectClass::Read | EffectClass::Internal)
                    && !tool_admits_external_content(name);
                let expected = if decided_at_gateway_op(name) || plain_read {
                    Run
                } else {
                    Ask
                };
                assert_eq!(node_gate(name, caller), expected, "{name} {caller:?}");
            }
            // Unclassified, and the transport wrappers, are never asked
            // about: the first is refused, the second's operations are each
            // decided.
            assert_eq!(node_gate("ptc", caller), Refuse);
            assert_eq!(node_gate("made_up", caller), Refuse);
        }
        for name in [
            "write",
            "edit",
            "bash",
            "unsandboxed_bash",
            "sandbox_allow_domains",
            "sandbox_add_folder",
        ] {
            assert_eq!(node_gate(name, Caller::Work), Ask, "{name}");
        }
        for name in ["read", "ls", "grep", "todo", "ask_user_question"] {
            assert_eq!(node_gate(name, Caller::Work), Run, "{name}");
        }
        // Decided by their own Gateway operation, never twice.
        for name in [
            "schedule",
            "calendar",
            "web_search",
            "message_send",
            "work_open",
        ] {
            assert_eq!(node_gate(name, Caller::Pot), Run, "{name}");
            assert!(decided_at_gateway_op(name));
        }
        assert_eq!(
            stricter(
                EffectClass::ReversibleEffect,
                EffectClass::IrreversibleOrOutbound
            ),
            EffectClass::IrreversibleOrOutbound
        );
        assert_eq!(
            stricter(EffectClass::IrreversibleOrOutbound, EffectClass::Read),
            EffectClass::IrreversibleOrOutbound
        );
    }

    #[test]
    fn the_preset_table() {
        use EffectClass::*;
        use Gate::*;
        use TrustPreset::*;
        let classes = [
            Read,
            Internal,
            ReversibleEffect,
            IrreversibleOrOutbound,
            RawPageAccess,
        ];
        for preset in [Strict, Standard, Trusted] {
            for class in classes {
                // Clean: permissions decide, except P40.
                let clean = gate(preset, Trust::Clean, class, Caller::Pot);
                assert_eq!(clean, if class == RawPageAccess { Card } else { Run });
                let expected = match (preset, class) {
                    (_, RawPageAccess) => Card,
                    (_, Read | Internal) => Run,
                    (Strict, _) => Card,
                    (Standard, IrreversibleOrOutbound) => Card,
                    _ => Run,
                };
                assert_eq!(
                    gate(preset, Trust::External, class, Caller::Pot),
                    expected,
                    "{preset:?} {class:?}"
                );
            }
            // Work sessions keep their page reads.
            assert_eq!(
                gate(preset, Trust::External, RawPageAccess, Caller::Work),
                Run
            );
        }
    }

    #[test]
    fn levels_combine_to_the_lowest_and_unknown_is_external() {
        assert_eq!(Trust::Clean.and(Trust::Clean), Trust::Clean);
        assert_eq!(Trust::Clean.and(Trust::External), Trust::External);
        assert_eq!(Trust::External.and(Trust::Clean), Trust::External);
        assert_eq!(Trust::parse_or_external(None), Trust::External);
        assert_eq!(Trust::parse_or_external(Some("new")), Trust::External);
        assert_eq!(Trust::parse_or_external(Some("clean")), Trust::Clean);
        for class in [
            EffectClass::Read,
            EffectClass::Internal,
            EffectClass::ReversibleEffect,
            EffectClass::IrreversibleOrOutbound,
            EffectClass::RawPageAccess,
        ] {
            assert_eq!(EffectClass::parse(class.as_str()), Some(class));
        }
    }
}
