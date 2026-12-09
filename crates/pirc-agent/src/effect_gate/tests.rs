use super::*;

#[test]
fn only_reads_and_gateway_operations_skip_the_question() {
    for tool in [
        "read",
        "grep",
        "todo",
        "schedule",
        "calendar",
        "message_send",
    ] {
        assert!(!asks(tool, Caller::Pot), "{tool}");
    }
    for tool in ["bash", "write", "web_fetch", "browser_snapshot", "made_up"] {
        assert!(asks(tool, Caller::Pot), "{tool}");
        assert!(asks(tool, Caller::Work), "{tool}");
    }
}

/// A pot's `web_read` is asked about with its arguments as given: the
/// Gateway classes a raw read as raw page access and binds the approval to
/// the page and the reason in them (P40).
#[test]
fn a_pots_web_read_is_asked_about_with_its_exact_arguments() {
    assert!(asks("web_read", Caller::Pot));
    for args in [
        json!({ "url": "https://example.com/", "raw": true,
            "reason": "The digest leaves out the table", "offset": 40000 }),
        json!({ "url": "https://example.com/", "question": "When?" }),
    ] {
        let args = args.as_object().unwrap().clone();
        let sent = request("web_read", &args, &Hint::default());
        assert_eq!(sent["tool"], "web_read");
        assert_eq!(sent["args"], json!(args));
        assert!(sent.get("class").is_none());
    }
}

#[test]
fn long_arguments_are_left_out_and_hints_are_sent() {
    let small = json!({ "command": "git push" })
        .as_object()
        .unwrap()
        .clone();
    let hint = Hint::shell("git push", None);
    assert_eq!(hint.class, Some(EffectClass::IrreversibleOrOutbound));
    let sent = request("bash", &small, &hint);
    assert_eq!(sent["args"], json!(small));
    assert_eq!(sent["class"], "irreversible_or_outbound");
    assert_eq!(sent["what"], "git push");
    assert!(sent.get("destination").is_none());
    let sent = request("bash", &small, &Hint::shell("git push origin main", None));
    assert_eq!(sent["destination"], "remote origin");
    let large = json!({ "content": "x".repeat(ARGS_MAX_BYTES) })
        .as_object()
        .unwrap()
        .clone();
    let sent = request("write", &large, &Hint::default());
    assert!(sent.get("args").is_none());
    assert!(sent.get("class").is_none());
    // The static rules' danger counts too; a plain command keeps its class.
    assert_eq!(
        Hint::shell("chmod -R 777 /", Some("changes permissions"))
            .what
            .as_deref(),
        Some("changes permissions")
    );
    assert_eq!(Hint::shell("cargo test", None), Hint::default());
}

#[test]
fn only_an_allowed_answer_runs_the_call() {
    assert_eq!(answer("bash", Ok(json!({ "decision": "allowed" }))), Ok(()));
    for result in [
        Ok(json!({ "decision": "refused", "message": "no" })),
        Ok(json!({ "decision": "awaiting_approval", "message": "asked" })),
        Ok(json!({})),
        Ok(json!("allowed")),
        Err(ChannelError::coded("gateway_closed", "closed")),
    ] {
        assert!(answer("bash", result).is_err());
    }
}

#[test]
fn the_page_reason_is_added_once_and_required() {
    let parameters = json!({ "type": "object", "properties": { "url": { "type": "string" } },
        "required": ["url"], "additionalProperties": false });
    let with = with_page_reason(parameters.as_object().unwrap()).unwrap();
    assert_eq!(with["required"], json!(["url", "reason"]));
    assert_eq!(with["properties"]["reason"]["maxLength"], json!(500));
    assert!(with_page_reason(&with).is_none());
}

#[test]
fn a_childs_request_is_relayed_as_the_parents() {
    let runtime = tokio::runtime::Builder::new_current_thread()
        .build()
        .unwrap();
    runtime.block_on(async {
        let transport: GateTransport = Rc::new(|args, _| {
            Box::pin(async move { Ok(json!({ "decision": "allowed", "tool": args["tool"] })) })
        });
        let answer = relay_request(
            true,
            Some(transport.clone()),
            &json!({ "args": { "tool": "bash" } }),
            AbortSignal::never(),
        )
        .await;
        assert_eq!(answer["result"]["tool"], "bash");
        assert_eq!(
            relay_request(true, None, &json!({ "args": {} }), AbortSignal::never()).await["error"]
                ["code"],
            "unavailable"
        );
        // A parent outside the gate allows its child's call itself, with or
        // without a way to the Gateway.
        for transport in [None, Some(transport)] {
            let answer = relay_request(
                false,
                transport,
                &json!({ "args": { "tool": "bash" } }),
                AbortSignal::never(),
            )
            .await;
            assert_eq!(answer["result"]["decision"], "allowed");
        }
        // Answered as an error value, then read as one by the child.
        let error = relayed(json!({ "error": { "code": "unavailable", "message": "none" } }));
        assert!(answer_is_error(error));
    });
}

fn answer_is_error(result: Result<Value, ChannelError>) -> bool {
    answer("bash", result).is_err()
}

/// A Gateway error or timeout, and an abort while waiting, never run the
/// call.
#[test]
fn errors_timeouts_and_aborts_stop_the_call() {
    for error in [
        ChannelError::coded("gateway_timeout", "The gateway did not answer"),
        ChannelError::coded("forbidden", "This session may not use the gateway"),
        ChannelError::Plain("Aborted".to_owned()),
    ] {
        let text = answer("bash", Err(error)).unwrap_err().text;
        assert!(text.contains("Nothing was done"), "{text}");
    }
}

/// Only a card waiting for the user is "not run yet"; a refusal, an error
/// and an answer it cannot read are other stops.
#[test]
fn only_a_waiting_card_is_awaiting_approval() {
    let waiting = answer(
        "bash",
        Ok(
            json!({ "decision": "awaiting_approval", "message": "The user is asked.",
            "effectApprovalId": "eappr_1" }),
        ),
    )
    .unwrap_err();
    assert!(waiting.awaiting_approval);
    assert_eq!(
        waiting.text,
        "bash did not run yet. The user is asked. (approval eappr_1)"
    );
    for result in [
        Ok(json!({ "decision": "refused", "message": "no" })),
        Ok(json!({})),
        Err(ChannelError::coded("gateway_closed", "closed")),
    ] {
        assert!(!answer("bash", result).unwrap_err().awaiting_approval);
    }
}
