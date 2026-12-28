//! The step to 1143 (`usage/estimated.sql`): usage rows say whether their
//! counts are estimated. No row is rewritten.

use super::*;

#[test]
fn rows_recorded_before_the_step_are_not_estimates() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("gateway.sqlite");
    let old = Connection::open(&path).unwrap();
    old.execute_batch(&format!(
        "{SCHEMA}\n{MODEL_APPROVAL_SCOPE}\n{POT_TRUST}\n{TOOL_GATE}\n{READER}\n{PROVENANCE}\n{COMBINATION}\n{BROWSER_LOGINS}\n{INSTRUCTION_CLAIMS}\n{APPROVAL_BROWSER_LOGINS}\n{WORK_TOMBSTONES}\n{THINKING_MAX}\n{ORIGIN_RECORDS}\n{DEVICE_REVOCATIONS}\n{UPDATES}\n{DRAIN_FENCE}\n{POT_APPEARANCE}\n{POT_REPLIES}\n{POT_MESSAGE_HANDOVERS}\n{RUN_CHECKS}\n{COMMAND_DOMAINS}\n{INTERACTION_ANSWERS}\nPRAGMA user_version = {INTERACTION_ANSWERS_SCHEMA_VERSION};
         INSERT INTO usage_events(at,node_id,node_session,actor_kind,provider,model,auth_kind,
           input_tokens,output_tokens,cache_read_tokens,cache_write_tokens,outcome)
         VALUES(1,'n','s','user','p','m','api_key',2,3,0,0,'ok');"
    ))
    .unwrap();
    drop(old);
    let db = Db::open(&path).unwrap();
    let conn = db.lock();
    let version: i64 = conn
        .pragma_query_value(None, "user_version", |row| row.get(0))
        .unwrap();
    assert_eq!(version, SCHEMA_VERSION);
    let estimated: i64 = conn
        .query_row("SELECT estimated FROM usage_events", [], |row| row.get(0))
        .unwrap();
    assert_eq!(estimated, 0);
    // And, from the step after it, each still stands for one request.
    let requests: i64 = conn
        .query_row("SELECT requests FROM usage_events", [], |row| row.get(0))
        .unwrap();
    assert_eq!(requests, 1);
}
