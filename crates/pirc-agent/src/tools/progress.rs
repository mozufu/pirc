//! What a `tool_execution_update` carries of a command's growing output.
//!
//! The content is the end of the output, which any client can show. `appended`
//! is only what is new since the update before; the Gateway sends a device one
//! of the two.

use std::cell::Cell;

use serde_json::{Value, json};

use pirc_protocol::UserBlock;

use super::{ToolResult, js};

/// The `details` field in which a command says how much it has written, in
/// UTF-16 units.
pub const OUTPUT_UNITS: &str = "outputUnits";
/// The most an update's content holds of the output.
pub const TAIL_UNITS: usize = 8_192;
/// The most an update appends; a command that writes more between two updates
/// leaves a gap, which `appended.from` shows.
const APPEND_UNITS: usize = 65_536;

/// The `partialResult` of an update. `sent` is what the updates before this one
/// covered.
pub fn result(partial: ToolResult, sent: &Cell<usize>) -> Value {
    let Some(written) = partial
        .details
        .as_ref()
        .and_then(|details| details[OUTPUT_UNITS].as_u64())
    else {
        return partial.to_json();
    };
    let written = written as usize;
    let output = match partial.content.first() {
        Some(UserBlock::Text { text, .. }) => text.as_str(),
        _ => "",
    };
    let new = written.saturating_sub(sent.get()).min(APPEND_UNITS);
    let appended = js::tail16(output, new);
    let from = written - js::len16(&appended);
    sent.set(written);
    let mut shortened = ToolResult::text(js::tail16(output, TAIL_UNITS));
    shortened.details = partial.details;
    let mut value = shortened.to_json();
    value["appended"] = json!({ "from": from, "text": appended });
    value
}

#[cfg(test)]
mod tests {
    use super::*;

    fn update(output: &str, sent: &Cell<usize>) -> Value {
        let mut partial = ToolResult::text(output);
        partial.details = Some(json!({ (OUTPUT_UNITS): js::len16(output) }));
        result(partial, sent)
    }

    #[test]
    fn an_update_appends_what_is_new_and_shows_the_end() {
        let sent = Cell::new(0);
        let first = update("one\n", &sent);
        assert_eq!(first["appended"], json!({ "from": 0, "text": "one\n" }));
        let second = update("one\ntwo\n", &sent);
        assert_eq!(second["appended"], json!({ "from": 4, "text": "two\n" }));
        assert_eq!(second["content"][0]["text"], "one\ntwo\n");
    }

    /// Ten seconds of a command that writes 20 KB each 100 ms: what the node
    /// sends stays below twice the output, and what a device that appends is
    /// sent stays just above the output.
    #[test]
    fn ten_seconds_of_output_stay_below_twice_the_output_on_the_wire() {
        let sent = Cell::new(0);
        let mut output = String::new();
        let (mut node, mut appended) = (0, 0);
        for update_number in 0..100 {
            output.push_str(&format!("{update_number:0>19999}\n"));
            let value = update(&output, &sent);
            node += value.to_string().len();
            appended += value["appended"].to_string().len();
        }
        assert!(node < 2 * output.len(), "{node} bytes for {}", output.len());
        assert!(appended < output.len() * 11 / 10, "{appended} bytes");
    }
}
