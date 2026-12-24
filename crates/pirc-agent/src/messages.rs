//! Message types (`agent/messages.ts`): the wire types of `pirc-protocol`,
//! and the agent's token estimate.

pub mod js;

pub use pirc_protocol::{
    AssistantContent, AssistantDelta, AssistantMessage, Message, StopReason, Usage, UserBlock,
    UserContent,
};

/// Characters an image counts as.
const IMAGE_CHARS: usize = 4800;

/// Whether `c` is a Han, Kana, Hangul or Bopomofo scalar.
fn is_cjk(c: char) -> bool {
    matches!(
        u32::from(c),
        0x1100..=0x11FF
            | 0x2E80..=0x2FDF
            | 0x3005
            | 0x3007
            | 0x3040..=0x30FF
            | 0x3100..=0x312F
            | 0x3130..=0x318F
            | 0x31A0..=0x31BF
            | 0x31C0..=0x31EF
            | 0x31F0..=0x31FF
            | 0x3400..=0x4DBF
            | 0x4E00..=0x9FFF
            | 0xA960..=0xA97F
            | 0xAC00..=0xD7AF
            | 0xD7B0..=0xD7FF
            | 0xF900..=0xFAFF
            | 0xFF66..=0xFFDC
            | 0x1AFF0..=0x1B16F
            | 0x20000..=0x2EE5F
            | 0x2F800..=0x2FA1F
            | 0x30000..=0x3347F
    )
}

/// Character units for the token estimate: ASCII returns its byte length,
/// other non-CJK text keeps its UTF-16 length, and each CJK scalar counts as
/// four units (one token). Images count separately as [`IMAGE_CHARS`].
pub(crate) fn weighted_text_units(text: &str) -> usize {
    if text.is_ascii() {
        return text.len();
    }
    text.chars()
        .map(|c| if is_cjk(c) { 4 } else { c.len_utf16() })
        .sum()
}

pub(crate) fn units_to_tokens(units: usize) -> u64 {
    units.div_ceil(4) as u64
}

/// `textOf(content)`: the text blocks joined.
pub fn text_of(content: &UserContent) -> String {
    match content {
        UserContent::Text(text) => text.clone(),
        UserContent::Blocks(blocks) => blocks_text(blocks),
    }
}

/// `textOf` of tool result blocks.
pub fn blocks_text(blocks: &[UserBlock]) -> String {
    blocks
        .iter()
        .filter_map(|block| match block {
            UserBlock::Text { text, .. } => Some(text.as_str()),
            UserBlock::Image { .. } => None,
        })
        .collect()
}

fn blocks_units(blocks: &[UserBlock]) -> usize {
    blocks
        .iter()
        .map(|block| match block {
            UserBlock::Text { text, .. } => weighted_text_units(text),
            UserBlock::Image { .. } => IMAGE_CHARS,
        })
        .sum()
}

fn message_units(message: &Message) -> usize {
    match message {
        Message::User { content, .. } => match content {
            UserContent::Text(text) => weighted_text_units(text),
            UserContent::Blocks(blocks) => blocks_units(blocks),
        },
        Message::Assistant(assistant) => assistant
            .content
            .iter()
            .map(|part| match part {
                AssistantContent::Text { text, .. } => weighted_text_units(text),
                AssistantContent::Thinking { thinking, .. } => weighted_text_units(thinking),
                AssistantContent::ToolCall {
                    name, arguments, ..
                } => {
                    weighted_text_units(name)
                        + weighted_text_units(&js::stringify(&serde_json::Value::Object(
                            arguments.clone(),
                        )))
                }
            })
            .sum(),
        Message::ToolResult { content, .. } => blocks_units(content),
        Message::Custom { content, .. } => weighted_text_units(content),
        Message::CompactionSummary { summary, .. } => weighted_text_units(summary),
    }
}

/// `estimateTokens(message)`: ASCII and other non-CJK text keep their UTF-16
/// estimate rounded up per four units, images count as 4800 units, and each
/// Han, Kana, Hangul or Bopomofo scalar counts as at least one token.
pub fn estimate_tokens(message: &Message) -> u64 {
    units_to_tokens(message_units(message))
}

/// `estimateTokens` of a plain text (a user message of it).
pub fn text_tokens(text: &str) -> u64 {
    units_to_tokens(weighted_text_units(text))
}

/// `emptyUsage()`.
pub fn empty_usage() -> Usage {
    Usage {
        input: 0,
        output: 0,
        cache_read: 0,
        cache_write: 0,
        total_tokens: 0,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn message(value: serde_json::Value) -> Message {
        serde_json::from_value(value).unwrap()
    }

    #[test]
    fn estimates_characters_over_four() {
        let user = message(json!({"role": "user", "content": "abcde", "timestamp": 1}));
        assert_eq!(estimate_tokens(&user), 2);
        let blocks = message(json!({"role": "user", "content": [
            {"type": "text", "text": "abcd"},
            {"type": "image", "data": "x", "mimeType": "image/png"}
        ], "timestamp": 1}));
        assert_eq!(estimate_tokens(&blocks), 1201);
        // UTF-16 code units, as `string.length` counts them.
        let emoji = message(json!({"role": "user", "content": "😀😀😀", "timestamp": 1}));
        assert_eq!(estimate_tokens(&emoji), 2);
        let assistant = message(json!({
            "role": "assistant",
            "content": [
                {"type": "text", "text": "hi"},
                {"type": "thinking", "thinking": "hmm"},
                {"type": "toolCall", "id": "c", "name": "ptc", "arguments": {"n": 1.0}}
            ],
            "api": "a", "provider": "p", "model": "m",
            "usage": {"input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0},
            "stopReason": "toolUse", "timestamp": 1
        }));
        // 2 + 3 + 3 + len('{"n":1}') = 15
        assert_eq!(estimate_tokens(&assistant), 4);
        let result = message(json!({
            "role": "toolResult", "toolCallId": "c", "toolName": "t",
            "content": [{"type": "text", "text": "123456789"}], "isError": false, "timestamp": 1
        }));
        assert_eq!(estimate_tokens(&result), 3);
        let custom = message(json!({
            "role": "custom", "customType": "x", "content": "", "display": true, "timestamp": 1
        }));
        assert_eq!(estimate_tokens(&custom), 0);
        let summary = message(json!({
            "role": "compactionSummary", "summary": "x".repeat(400), "tokensBefore": 1, "timestamp": 1
        }));
        assert_eq!(estimate_tokens(&summary), 100);
    }

    #[test]
    fn estimates_cjk_scalars_as_tokens_and_keeps_the_rest_of_the_scale() {
        // Han, Kana and Hangul scalars each count at least once; CJK
        // extensions are included.
        assert_eq!(text_tokens("你好"), 2);
        assert_eq!(text_tokens("こんにちは"), 5);
        assert_eq!(text_tokens("안녕하세요"), 5);
        assert_eq!(text_tokens("\u{3400}"), 1);
        assert_eq!(text_tokens("\u{20000}"), 1);
        assert_eq!(text_tokens("ㄅㄆㄇ"), 3);
        assert_eq!(text_tokens("你好こんにちは안녕하세요"), 12);
        // Mixed text keeps UTF-16 rounding for the non-CJK part.
        assert_eq!(text_tokens("abcd你"), 2);
        assert_eq!(text_tokens("abcde你"), 3);
        assert_eq!(text_tokens("abcde"), 2);

        let user = message(json!({"role": "user", "content": "你好", "timestamp": 1}));
        assert_eq!(estimate_tokens(&user), 2);
        let blocks = message(json!({"role": "user", "content": [
            {"type": "text", "text": "你好"},
            {"type": "image", "data": "x", "mimeType": "image/png"}
        ], "timestamp": 1}));
        assert_eq!(estimate_tokens(&blocks), 1202);
        let assistant = message(json!({
            "role": "assistant",
            "content": [
                {"type": "text", "text": "你好"},
                {"type": "thinking", "thinking": "思考"},
                {"type": "toolCall", "id": "c", "name": "读", "arguments": {"path": "文件"}}
            ],
            "api": "a", "provider": "p", "model": "m",
            "usage": {"input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0},
            "stopReason": "toolUse", "timestamp": 1
        }));
        // 2 + 2 + 1 + (11 ASCII units + 2 CJK * 4 = 19 -> 5 tokens) = 10.
        assert_eq!(estimate_tokens(&assistant), 10);
        let result = message(json!({
            "role": "toolResult", "toolCallId": "c", "toolName": "t",
            "content": [{"type": "text", "text": "结果"}], "isError": false, "timestamp": 1
        }));
        assert_eq!(estimate_tokens(&result), 2);
    }
}
