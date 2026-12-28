//! A pot's allowance with real executables: a message the allowance does not
//! cover waits and is answered once it does.

#[allow(dead_code)]
mod pot_delivery_support;

use std::time::{Duration, Instant};

use pirc_conformance::browser_headers;
use pot_delivery_support::{World, world};
use serde_json::{Value, json};

/// Set the pot's daily token limit.
async fn limit_tokens(world: &World, tokens: u64) {
    let pot = world.get(&format!("/api/pots/{}", world.pot)).await;
    let mut permissions = pot["pot"]["permissions"].clone();
    permissions["budgetTokensDay"] = json!(tokens);
    let saved = world
        .api
        .send(
            "PATCH",
            &format!("/api/pots/{}", world.pot),
            &browser_headers(),
            Some(json!({ "revision": pot["pot"]["revision"], "permissions": permissions })),
        )
        .await;
    assert_eq!(saved.status, 200);
}

/// The pot's reply once it says why it waits.
async fn waiting(world: &World) -> Value {
    let deadline = Instant::now() + Duration::from_secs(30);
    loop {
        let replies = world.replies().await;
        if let Some(reply) = replies.iter().find(|reply| reply["waiting"] == "budget") {
            return reply.clone();
        }
        assert!(Instant::now() < deadline, "{replies:?}");
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
}

#[cfg_attr(not(conformance_enabled), ignore = "needs PIRC_CONFORMANCE_BIN_DIR")]
#[tokio::test(flavor = "multi_thread")]
async fn a_message_the_allowance_does_not_cover_waits_for_a_raise() {
    let Some(world) = world().await else {
        return;
    };
    // Some allowance, but less than one request may take.
    limit_tokens(&world, 1_000).await;
    world.say("WAITING-MARKER").await;
    waiting(&world).await;
    let told = world.messages().await;
    assert_eq!(
        told.iter()
            .filter(|message| message.contains("daily token limit has"))
            .count(),
        1,
        "{told:?}"
    );
    assert!(
        !told
            .iter()
            .any(|message| message.contains("could not answer")),
        "{told:?}"
    );
    assert!(world.cluster.llm.requests().is_empty());

    limit_tokens(&world, 10_000_000).await;
    world.sees("default reply").await;
    assert_eq!(world.cluster.llm.requests().len(), 1);
}
