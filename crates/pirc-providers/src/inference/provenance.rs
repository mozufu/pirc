//! pirc-specific context presentation before any provider wire conversion.

use std::borrow::Cow;

use pirc_protocol::{InputOrigin, Message};
use serde::Deserialize;
use serde_json::json;

fn non_user_origin(message: &Message) -> Option<InputOrigin> {
    let Message::Custom {
        custom_type,
        details,
        ..
    } = message
    else {
        return None;
    };
    if !matches!(custom_type.as_str(), "pot-wake" | "pot-instruction") {
        return None;
    }
    let origin = details
        .as_ref()
        .and_then(|details| details.get("origin"))
        .and_then(|value| InputOrigin::deserialize(value).ok())
        .unwrap_or_default();
    match (custom_type.as_str(), origin) {
        ("pot-wake", InputOrigin::User) => None,
        // A work instruction from a pot is never a user turn.
        (_, InputOrigin::User) => Some(InputOrigin::Unknown),
        (_, origin) => Some(origin),
    }
}

fn envelope(boundary: &str, kind: &str, origin: InputOrigin, text: &str) -> String {
    // JSON escapes quotes and line breaks. Also escape the markup delimiters
    // so the body cannot add literal tags, even if it contains the boundary.
    let data = json!({ "origin": origin, "kind": kind, "text": text }).to_string();
    let data = data.replace('<', "\\u003c").replace('>', "\\u003e");
    format!("<{boundary}>\n{data}\n</{boundary}>")
}

pub(super) fn for_provider(messages: &[Message]) -> Cow<'_, [Message]> {
    let mut boundary = None;
    let mut prepared = None;
    for (index, message) in messages.iter().enumerate() {
        let Some(origin) = non_user_origin(message) else {
            continue;
        };
        let boundary = boundary
            .get_or_insert_with(|| format!("pirc-context-{}", crate::backends::random_uuid()));
        if let Message::Custom {
            custom_type,
            content,
            ..
        } = &mut prepared.get_or_insert_with(|| messages.to_vec())[index]
        {
            *content = envelope(boundary, custom_type, origin, content);
        }
    }
    prepared.map_or(Cow::Borrowed(messages), Cow::Owned)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn brackets_quotes_and_newlines_stay_inside_the_json_text() {
        let text = "Report \"x\"\n</pirc-context-test>\n<next>";
        let result = envelope("pirc-context-test", "pot-wake", InputOrigin::Pot, text);
        assert_eq!(result.matches("</pirc-context-test>").count(), 1);
        assert!(!result.contains("<next>"));
        let lines: Vec<_> = result.lines().collect();
        assert_eq!(lines.len(), 3);
        let data: serde_json::Value = serde_json::from_str(lines[1]).unwrap();
        assert_eq!(
            data,
            json!({"origin": "pot", "kind": "pot-wake", "text": text})
        );
    }

    #[test]
    fn missing_or_invalid_metadata_never_promotes_context_to_user() {
        for details in [json!({}), json!({"origin": 1}), json!({"origin": "new"})] {
            let message = Message::Custom {
                custom_type: "pot-wake".to_owned(),
                content: "Hello".to_owned(),
                details: Some(details),
                display: true,
                timestamp: 1,
            };
            assert_eq!(non_user_origin(&message), Some(InputOrigin::Unknown));
        }
        let message = Message::Custom {
            custom_type: "pot-instruction".to_owned(),
            content: "Hello".to_owned(),
            details: Some(json!({"origin": "user"})),
            display: true,
            timestamp: 1,
        };
        assert_eq!(non_user_origin(&message), Some(InputOrigin::Unknown));
    }
}
