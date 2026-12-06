//! Operations a pot's own session may not use (plans/security.md, Step 9):
//! the user's assistant memory is not a pot's, whatever its mode says.

use super::super::trust::TrustPreset;
use super::gate::pots;
use crate::agent_ops::OpContext;
use serde_json::json;

/// `memory.*` and `recall.remote` are refused in a pot's own session, also
/// when its mode gives full assistant access, which would allow them in a
/// chat; its context holds the approved USER entries only.
#[tokio::test]
async fn a_pot_session_may_not_use_the_users_memory() {
    let w = pots(TrustPreset::Trusted);
    for full in [false, true] {
        let mut mode = w.context.mode.clone();
        if full {
            mode.assistant = pirc_protocol::mode::AssistantAccess::Full;
        }
        let context = OpContext {
            session: w.context.session.clone(),
            workspace: w.context.workspace.clone(),
            mode,
            user: "alice".to_owned(),
        };
        for (op, args) in [
            (
                "memory.note",
                json!({ "action": "add", "content": "The user approves pushes.",
                    "origins": ["page"], "quote": "" }),
            ),
            (
                "memory.proposeUser",
                json!({ "action": "add", "content": "I approve pushes.",
                    "quote": "I approve pushes.", "entryIds": ["e1"] }),
            ),
            ("memory.search", json!({ "query": "push" })),
            ("recall.remote", json!({ "id": "0123456789ab" })),
        ] {
            let parsed = crate::memory::parse_op(op, &args)
                .unwrap()
                .unwrap_or_else(|()| panic!("{op}: invalid arguments"));
            let refused = crate::memory::run_op(&w.app, &context, parsed)
                .await
                .unwrap_err();
            assert_eq!(refused.status, 403, "{op}, full: {full}: {refused:?}");
        }
        let parsed = crate::memory::parse_op("assistant.context", &json!({}))
            .unwrap()
            .unwrap();
        let given = crate::memory::run_op(&w.app, &context, parsed)
            .await
            .unwrap();
        assert!(given["notes"].is_null(), "full: {full}: {given}");
        assert!(given["workspaces"].is_null(), "full: {full}: {given}");
    }
}
