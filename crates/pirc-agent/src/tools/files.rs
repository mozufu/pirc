//! `read`, `write`, `edit`, `ls`, `find`, `grep` (`agent/tools/files.ts`).

use std::fs;
use std::io::BufReader;
use std::os::unix::fs::MetadataExt;
use std::sync::atomic::AtomicBool;
use std::time::{Duration, Instant};

use base64::Engine;
use pirc_policy::truncate_output;
use pirc_protocol::UserBlock;
use serde_json::{Map, Value, json};

use super::glob::Glob;
use super::js::{self, fs_error};
use super::replace::replace_file;
use super::result_schema::{arr, bool_, fields, int, nullable, obj, one_of_strings, str_};
use super::search::{
    Lines, SEARCHED_LINE_BYTES, check, linear_regex, open_regular, read_all, stop_flag,
};
use super::{
    ToolContext, ToolResult, ToolSpec, blocking, optional_number, require_string, spec_tool,
    string_or, typed,
};

/// Characters of one line `read` shows.
const READ_LINE_UNITS: usize = 4000;

/// Bytes of `content` (as JSON) a `read` result carries at most.
const READ_CONTENT_BYTES: usize = 4 * 1024 * 1024;

fn image_type(file: &str) -> Option<&'static str> {
    match js::extname(file).to_lowercase().as_str() {
        ".png" => Some("image/png"),
        ".jpg" | ".jpeg" => Some("image/jpeg"),
        ".gif" => Some("image/gif"),
        ".webp" => Some("image/webp"),
        _ => None,
    }
}

/// Bytes one character takes in a JSON string.
fn json_char_len(c: char) -> usize {
    match c {
        '"' | '\\' | '\u{08}' | '\u{0C}' | '\n' | '\r' | '\t' => 2,
        c if (c as u32) < 0x20 => 6,
        c => c.len_utf8(),
    }
}

fn json_len(text: &str) -> usize {
    2 + text.chars().map(json_char_len).sum::<usize>()
}

/// `cutJson`: the longest prefix of `text` whose JSON encoding fits `bytes`.
fn cut_json(text: &str, bytes: usize) -> &str {
    let mut used = 2;
    for (index, c) in text.char_indices() {
        used += json_char_len(c);
        if used > bytes {
            return &text[..index];
        }
    }
    text
}

/// Room for tool ids, event/message wrappers and a timestamp in the text bound.
const SMALL_TEXT_RESULT_OVERHEAD: usize = 2048;

/// A plain-text result whose worst-case JSON footprint is safely below both
/// limits skips exact serialization.
fn small_text_fits(ctx: &ToolContext, result: &ToolResult, limit: usize, remote: bool) -> bool {
    if result.details.is_some() {
        return false;
    }
    let mut bound = SMALL_TEXT_RESULT_OVERHEAD
        .saturating_add(crate::messages::json_len(&ctx.tool_call_id))
        .saturating_add(
            ctx.parent_tool_call_id
                .as_ref()
                .map_or(0, crate::messages::json_len),
        );
    for block in &result.content {
        match block {
            UserBlock::Text {
                text,
                text_signature,
            } => {
                bound = bound.saturating_add(text.len().saturating_mul(6).saturating_add(32));
                if let Some(signature) = text_signature {
                    bound =
                        bound.saturating_add(signature.len().saturating_mul(6).saturating_add(32));
                }
            }
            UserBlock::Image { .. } => return false,
        }
    }
    if bound > limit {
        return false;
    }
    if remote && !crate::messages::remote_record_fits(bound) {
        return false;
    }
    true
}

/// Refuse a `read` result whose recorded message or emitted
/// `tool_execution_end` event would exceed the node RPC line limit, or whose
/// session record would exceed the node persistence write limit. Sizes are
/// counted straight to a byte counter from the borrowed blocks.
fn check_read_result_limit(
    ctx: &ToolContext,
    requested: &str,
    result: &ToolResult,
) -> Result<(), String> {
    check_read_result_limit_with(ctx, requested, result, crate::state_io::config().is_some())
}

pub(super) fn check_read_result_limit_with(
    ctx: &ToolContext,
    requested: &str,
    result: &ToolResult,
    remote: bool,
) -> Result<(), String> {
    let limit = ctx.config.limits.rpc_max_line_bytes;
    if small_text_fits(ctx, result, limit, remote) {
        return Ok(());
    }
    let content_len = crate::messages::json_len(&result.content);
    let details_len = result.details.as_ref().map(crate::messages::json_len);
    let error_len = crate::messages::json_len(&result.is_error);
    let id_len = crate::messages::json_len(&ctx.tool_call_id);

    let mut observed = crate::messages::JsonSize::new();
    observed.raw("{\"content\":").add(content_len);
    if let Some(details_len) = details_len {
        observed.raw(",\"details\":").add(details_len);
    }
    if result.is_error || result.is_error_set {
        observed.raw(",\"isError\":").add(error_len);
    }
    observed.raw("}");

    let mut event = crate::messages::JsonSize::new();
    event
        .raw("{\"type\":\"tool_execution_end\",\"toolCallId\":")
        .add(id_len)
        .raw(",\"toolName\":\"read\",\"result\":")
        .add(observed.len())
        .raw(",\"isError\":")
        .add(error_len);
    if let Some(parent) = &ctx.parent_tool_call_id {
        event
            .raw(",\"parentToolCallId\":")
            .add(crate::messages::json_len(parent));
    }
    event.raw("}");

    let timestamp = crate::now_ms();
    let mut message = crate::messages::JsonSize::new();
    message
        .raw("{\"role\":\"toolResult\",\"toolCallId\":")
        .add(id_len)
        .raw(",\"toolName\":\"read\",\"content\":")
        .add(content_len);
    if let Some(details_len) = details_len {
        message.raw(",\"details\":").add(details_len);
    }
    message
        .raw(",\"isError\":")
        .add(error_len)
        .raw(",\"timestamp\":")
        .value(&timestamp)
        .raw("}");

    let needed = event.len().max(
        message
            .len()
            .saturating_add(crate::messages::MESSAGE_EVENT_OVERHEAD),
    );
    if needed > limit {
        let advice = if result
            .content
            .iter()
            .any(|block| matches!(block, UserBlock::Image { .. }))
        {
            "Use a smaller image or raise PIRC_RPC_MAX_LINE_BYTES."
        } else {
            "Read fewer lines with offset and limit, or raise PIRC_RPC_MAX_LINE_BYTES."
        };
        return Err(format!(
            "The read result for {requested} is too large for the node RPC line limit: {needed} bytes exceeds {limit} bytes. {advice}"
        ));
    }
    if remote && !crate::messages::remote_record_fits(message.len()) {
        let payload = crate::messages::remote_record_payload_len(message.len());
        return Err(format!(
            "The read result for {requested} is too large for the session write limit: its record needs about {payload} bytes and exceeds the 6 MiB write limit. Use a smaller image or read fewer lines."
        ));
    }
    Ok(())
}

/// `fs.stat`.
fn stat(path: &str) -> Result<fs::Metadata, String> {
    fs::metadata(path).map_err(|error| fs_error(&error, "stat", Some(path)))
}

/// `fs.realpath`.
fn realpath(path: &str) -> Result<String, String> {
    fs::canonicalize(path)
        .map(|real| real.display().to_string())
        .map_err(|error| fs_error(&error, "lstat", Some(path)))
}

pub struct ReadTool {
    spec: ToolSpec,
}

impl Default for ReadTool {
    fn default() -> Self {
        Self::new()
    }
}

impl ReadTool {
    pub fn new() -> Self {
        let text = fields(
            vec![
                ("kind", json!({ "const": "text" })),
                ("path", str_(Some("The path as requested"))),
                (
                    "content",
                    str_(Some("The lines read, without line numbers (at most 4 MiB)")),
                ),
                (
                    "contentTruncated",
                    bool_(Some("content was cut at 4 MiB; read fewer lines")),
                ),
                ("offset", int(Some("1-based first line returned"))),
                ("lines", int(Some("Lines returned"))),
                ("totalLines", int(None)),
                (
                    "nextOffset",
                    nullable(int(Some(
                        "Offset of the next unread line, or null at the end",
                    ))),
                ),
                ("truncated", bool_(Some("text was cut to the output limit"))),
            ],
            &[],
        );
        let image = fields(
            vec![
                ("kind", json!({ "const": "image" })),
                ("path", str_(None)),
                ("mimeType", str_(None)),
                ("bytes", int(None)),
            ],
            &[],
        );
        Self {
            spec: ToolSpec::new(
                "read",
                json!({
                    "type": "object",
                    "properties": {
                        "path": { "type": "string", "description": "File path, relative to the workspace or absolute" },
                        "offset": { "type": "number", "description": "1-based first line" },
                        "limit": { "type": "number", "description": "Maximum lines to return" },
                    },
                    "required": ["path"],
                    "additionalProperties": false,
                }),
                Some(json!({ "oneOf": [text, image] })),
            ),
        }
    }

    async fn run(&self, args: Map<String, Value>, ctx: ToolContext) -> Result<ToolResult, String> {
        let requested = require_string(&args, "path")?.to_owned();
        let file = ctx.guard.resolve(&requested, false)?;
        let info = {
            let file = file.clone();
            blocking(move || stat(&file)).await?
        };
        if info.is_dir() {
            return Err(format!("{requested} is a directory; use ls"));
        }
        if let Some(mime) = image_type(&file) {
            if info.size() > 5 * 1024 * 1024 {
                return Err("Image is larger than 5 MiB".to_owned());
            }
            let stop = stop_flag(&ctx.signal);
            let bytes = blocking(move || read_all(&file, &stop)).await?;
            let data = base64::engine::general_purpose::STANDARD.encode(&bytes);
            let result = ToolResult {
                content: vec![
                    UserBlock::Text {
                        text: format!("Image {requested} ({} bytes)", info.size()),
                        text_signature: None,
                    },
                    UserBlock::Image {
                        data,
                        mime_type: mime.to_owned(),
                    },
                ],
                data: json!({ "kind": "image", "path": requested, "mimeType": mime, "bytes": info.size() })
                    .as_object()
                    .cloned(),
                ..ToolResult::default()
            };
            check_read_result_limit(&ctx, &requested, &result)?;
            return Ok(result);
        }
        let stop = stop_flag(&ctx.signal);
        let raw = blocking(move || read_all(&file, &stop)).await?;
        if raw.starts_with(b"%PDF-") {
            return Err(format!(
                "{requested} is a PDF, not text. `pdftotext -layout <file> -` in bash prints its text, and `pdftoppm -png -r 80 <file> <name>` makes pictures of its pages; both come with poppler"
            ));
        }
        let raw = String::from_utf8_lossy(&raw);
        let lines: Vec<&str> = raw.split('\n').collect();
        let offset = optional_number(&args, "offset")?
            .unwrap_or(1.0)
            .floor()
            .max(1.0);
        let limit = optional_number(&args, "limit")?
            .unwrap_or(2000.0)
            .floor()
            .max(1.0);
        let total = lines.len() as f64;
        let start = (offset - 1.0).min(total) as usize;
        let stop = (offset - 1.0 + limit).min(total) as usize;
        let slice = &lines[start..stop.max(start)];
        let width = js::float_text(offset + slice.len() as f64).len();
        let cut_lines: Vec<String> = slice
            .iter()
            .enumerate()
            .filter(|(_, line)| js::head16(line, READ_LINE_UNITS).len() < line.len())
            .map(|(index, _)| js::float_text(offset + index as f64))
            .collect();
        let mut body = slice
            .iter()
            .enumerate()
            .map(|(index, line)| {
                let number = js::float_text(offset + index as f64);
                format!("{number:>width$}\t{}", js::head16(line, READ_LINE_UNITS))
            })
            .collect::<Vec<_>>()
            .join("\n");
        let end = offset - 1.0 + slice.len() as f64;
        let more = end < total;
        if more {
            body.push_str(&format!(
                "\n\n[Showing lines {}-{} of {}. Use offset={} to continue.]",
                js::float_text(offset),
                js::float_text(end),
                lines.len(),
                js::float_text(end + 1.0)
            ));
        }
        if let Some(first) = cut_lines.first() {
            body.push_str(&format!(
                "\n\n[{} cut at {READ_LINE_UNITS} characters: {}{}. See the rest with bash, e.g. \
                 sed -n '{first}p' FILE | cut -c{}-]",
                if cut_lines.len() == 1 {
                    "Line"
                } else {
                    "Lines"
                },
                cut_lines[..cut_lines.len().min(20)].join(", "),
                if cut_lines.len() > 20 { ", ..." } else { "" },
                READ_LINE_UNITS + 1,
            ));
        }
        let (mut shown, truncated) =
            truncate_output(&body, (ctx.config.limits.tool_output_bytes * 2) as usize);
        if truncated {
            shown.push_str("\n[Read fewer lines with offset and limit to see the part left out.]");
        }
        let content = slice.join("\n");
        let content_truncated = json_len(&content) > READ_CONTENT_BYTES;
        let content = if content_truncated {
            cut_json(&content, READ_CONTENT_BYTES).to_owned()
        } else {
            content
        };
        let result = typed(
            shown,
            json!({
                "kind": "text",
                "path": requested,
                "content": content,
                "contentTruncated": content_truncated,
                "offset": offset as u64,
                "lines": slice.len(),
                "totalLines": lines.len(),
                "nextOffset": if more { json!((end + 1.0) as u64) } else { Value::Null },
                "truncated": truncated,
            }),
            None,
            false,
        );
        check_read_result_limit(&ctx, &requested, &result)?;
        Ok(result)
    }
}

spec_tool!(ReadTool, ptc: true);

/// The file a write to `file` (already allowed by the guard) really lands
/// in. The guard resolves a dangling symlink to its own location, so a link
/// to a missing file outside the writable roots would pass it: refuse those,
/// and re-check the target of any other link.
async fn write_target(file: String, ctx: &ToolContext, shown: &str) -> Result<String, String> {
    let link = {
        let file = file.clone();
        blocking(move || {
            fs::symlink_metadata(&file)
                .ok()
                .filter(|info| info.file_type().is_symlink())
                .map(|_| fs::canonicalize(&file).map(|real| real.display().to_string()))
        })
        .await
    };
    match link {
        None => Ok(file),
        Some(Err(_)) => Err(format!(
            "{shown} is a symbolic link to a missing target; refusing to write through it"
        )),
        Some(Ok(target)) => ctx.guard.resolve(&target, true),
    }
}

/// Write `content` to `file` once its directory exists, re-checked against
/// the guard; never through a symlink in the last component. `Ok(Some(..))`
/// says why the file was rewritten in place.
async fn write_checked(
    file: &str,
    content: Vec<u8>,
    ctx: &ToolContext,
) -> Result<Option<String>, String> {
    let dir = js::dirname(file);
    let real = blocking(move || realpath(&dir)).await?;
    ctx.guard
        .resolve(&js::join(&real, js::basename(file)), true)?;
    let file = file.to_owned();
    blocking(move || replace_file(&file, &content)).await
}

/// `text` with the note of a write that could not replace the file.
fn noted(mut text: String, note: Option<String>) -> String {
    if let Some(note) = note {
        text.push_str(". ");
        text.push_str(&note);
    }
    text
}

pub struct WriteTool {
    spec: ToolSpec,
}

impl Default for WriteTool {
    fn default() -> Self {
        Self::new()
    }
}

impl WriteTool {
    pub fn new() -> Self {
        Self {
            spec: ToolSpec::new(
                "write",
                json!({
                    "type": "object",
                    "properties": {
                        "path": { "type": "string" },
                        "content": { "type": "string" },
                    },
                    "required": ["path", "content"],
                    "additionalProperties": false,
                }),
                Some(fields(
                    vec![
                        ("path", str_(Some("The path as requested"))),
                        ("bytes", int(Some("Bytes written"))),
                    ],
                    &[],
                )),
            ),
        }
    }

    async fn run(&self, args: Map<String, Value>, ctx: ToolContext) -> Result<ToolResult, String> {
        let requested = require_string(&args, "path")?.to_owned();
        let Some(Value::String(content)) = args.get("content") else {
            return Err("content must be a string".to_owned());
        };
        let resolved = ctx.guard.resolve(&requested, true)?;
        let file = write_target(resolved, &ctx, &requested).await?;
        (ctx.acquire_write)(file.clone()).await?;
        let capture = super::checkpoints::Capture::begin(&ctx, &file, "write", None).await?;
        let dir = js::dirname(&file);
        let written = async {
            blocking(move || {
                fs::create_dir_all(&dir).map_err(|e| fs_error(&e, "mkdir", Some(&dir)))
            })
            .await?;
            write_checked(&file, content.clone().into_bytes(), &ctx).await
        }
        .await;
        super::checkpoints::Capture::finish(capture, &ctx, written.is_ok()).await;
        let note = written?;
        let bytes = content.len();
        Ok(typed(
            noted(format!("Wrote {bytes} bytes to {requested}"), note),
            json!({ "path": requested, "bytes": bytes }),
            None,
            false,
        ))
    }
}

spec_tool!(WriteTool, ptc: true);

/// `simpleDiff`.
fn simple_diff(before: &str, after: &str, file: &str) -> String {
    let a: Vec<&str> = before.split('\n').collect();
    let b: Vec<&str> = after.split('\n').collect();
    let mut start = 0usize;
    while start < a.len() && start < b.len() && a[start] == b[start] {
        start += 1;
    }
    let mut end_a = a.len() as isize - 1;
    let mut end_b = b.len() as isize - 1;
    while end_a >= start as isize
        && end_b >= start as isize
        && a[end_a as usize] == b[end_b as usize]
    {
        end_a -= 1;
        end_b -= 1;
    }
    let from = start.saturating_sub(3);
    let mut lines = vec![
        format!("--- {file}"),
        format!("+++ {file}"),
        format!("@@ -{} +{} @@", from + 1, from + 1),
    ];
    for line in &a[from..start] {
        lines.push(format!(" {line}"));
    }
    for i in start as isize..=end_a {
        lines.push(format!("-{}", a[i as usize]));
    }
    for i in start as isize..=end_b {
        lines.push(format!("+{}", b[i as usize]));
    }
    let context_end = (a.len() as isize).min(end_a + 4);
    for i in (end_a + 1)..context_end {
        lines.push(format!(" {}", a[i as usize]));
    }
    lines.join("\n")
}

pub struct EditTool {
    spec: ToolSpec,
}

impl Default for EditTool {
    fn default() -> Self {
        Self::new()
    }
}

impl EditTool {
    pub fn new() -> Self {
        Self {
            spec: ToolSpec::new(
                "edit",
                json!({
                    "type": "object",
                    "properties": {
                        "path": { "type": "string" },
                        "oldText": { "type": "string" },
                        "newText": { "type": "string" },
                        "replaceAll": { "type": "boolean" },
                    },
                    "required": ["path", "oldText", "newText"],
                    "additionalProperties": false,
                }),
                Some(fields(
                    vec![
                        ("path", str_(Some("The path as requested"))),
                        ("replacements", int(None)),
                        ("diff", str_(Some("A unified diff of the change"))),
                    ],
                    &[],
                )),
            ),
        }
    }

    async fn run(&self, args: Map<String, Value>, ctx: ToolContext) -> Result<ToolResult, String> {
        let requested = require_string(&args, "path")?.to_owned();
        let resolved = ctx.guard.resolve(&requested, true)?;
        let file = write_target(resolved, &ctx, &requested).await?;
        let old_text = require_string(&args, "oldText")?.to_owned();
        let Some(Value::String(new_text)) = args.get("newText") else {
            return Err("newText must be a string".to_owned());
        };
        let before = {
            let file = file.clone();
            let stop = stop_flag(&ctx.signal);
            blocking(move || read_all(&file, &stop)).await?
        };
        // Matched and replaced as bytes: what is not UTF-8 elsewhere in the
        // file stays as it is.
        let found: Vec<usize> = memchr::memmem::find_iter(&before, old_text.as_bytes()).collect();
        let count = found.len();
        if count == 0 {
            return Err(if std::str::from_utf8(&before).is_ok() {
                format!("oldText not found in {requested}")
            } else {
                format!(
                    "oldText not found in {requested}. The file is not UTF-8 and only the same \
                     bytes can be replaced: read shows other bytes as U+FFFD. Use plain ASCII \
                     text of the file as oldText, or change the file with bash."
                )
            });
        }
        let replace_all = js::truthy(args.get("replaceAll"));
        if count > 1 && !replace_all {
            return Err(format!(
                "oldText matches {count} times in {requested}; add context or set replaceAll"
            ));
        }
        let mut after = Vec::with_capacity(before.len());
        let mut copied = 0;
        for at in found {
            after.extend_from_slice(&before[copied..at]);
            after.extend_from_slice(new_text.as_bytes());
            copied = at + old_text.len();
        }
        after.extend_from_slice(&before[copied..]);
        (ctx.acquire_write)(file.clone()).await?;
        let capture =
            super::checkpoints::Capture::begin(&ctx, &file, "edit", Some(&before)).await?;
        let diff = simple_diff(
            &String::from_utf8_lossy(&before),
            &String::from_utf8_lossy(&after),
            &requested,
        );
        let written = write_checked(&file, after, &ctx).await;
        super::checkpoints::Capture::finish(capture, &ctx, written.is_ok()).await;
        let note = written?;
        Ok(typed(
            noted(
                format!(
                    "Edited {requested} ({count} replacement{})",
                    if count == 1 { "" } else { "s" }
                ),
                note,
            ),
            json!({ "path": requested, "replacements": count, "diff": diff }),
            Some(json!({ "diff": diff })),
            false,
        ))
    }
}

spec_tool!(EditTool, ptc: true);

pub struct LsTool {
    spec: ToolSpec,
}

impl Default for LsTool {
    fn default() -> Self {
        Self::new()
    }
}

impl LsTool {
    pub fn new() -> Self {
        Self {
            spec: ToolSpec::new(
                "ls",
                json!({
                    "type": "object",
                    "properties": { "path": { "type": "string", "description": "Default: workspace root" } },
                    "additionalProperties": false,
                }),
                Some(fields(
                    vec![
                        (
                            "entries",
                            arr(
                                obj(
                                    vec![
                                        ("name", str_(None)),
                                        (
                                            "type",
                                            one_of_strings(
                                                &["file", "directory", "symlink", "other"],
                                                None,
                                            ),
                                        ),
                                    ],
                                    &[],
                                ),
                                Some("Sorted by name; at most 1000"),
                            ),
                        ),
                        ("total", int(Some("Entries in the directory"))),
                        ("truncated", bool_(None)),
                    ],
                    &[],
                )),
            ),
        }
    }

    async fn run(&self, args: Map<String, Value>, ctx: ToolContext) -> Result<ToolResult, String> {
        let dir = ctx.guard.resolve(string_or(&args, "path", "."), false)?;
        let mut entries = blocking(move || {
            let read = fs::read_dir(&dir).map_err(|e| fs_error(&e, "scandir", Some(&dir)))?;
            Ok::<_, String>(
                read.filter_map(Result::ok)
                    .map(|entry| {
                        let name = entry.file_name().to_string_lossy().into_owned();
                        let kind = match entry.file_type() {
                            Ok(t) if t.is_dir() => "directory",
                            Ok(t) if t.is_file() => "file",
                            Ok(t) if t.is_symlink() => "symlink",
                            _ => "other",
                        };
                        (name, kind)
                    })
                    .collect::<Vec<_>>(),
            )
        })
        .await?;
        entries.sort_by(|a, b| js::name_order(&a.0, &b.0));
        let names: Vec<String> = entries
            .iter()
            .map(|(name, kind)| {
                if *kind == "directory" {
                    format!("{name}/")
                } else {
                    name.clone()
                }
            })
            .collect();
        let shown = &names[..names.len().min(1000)];
        let mut text = shown.join("\n");
        if names.len() > shown.len() {
            text.push_str(&format!("\n[{} more]", names.len() - shown.len()));
        }
        if text.is_empty() {
            text = "(empty)".to_owned();
        }
        let listed: Vec<Value> = entries
            .iter()
            .take(1000)
            .map(|(name, kind)| json!({ "name": name, "type": kind }))
            .collect();
        Ok(typed(
            text,
            json!({ "entries": listed, "total": entries.len(), "truncated": entries.len() > 1000 }),
            None,
            false,
        ))
    }
}

spec_tool!(LsTool, ptc: true);

const SKIP_DIRS: [&str; 6] = [
    ".git",
    "node_modules",
    ".direnv",
    "result",
    "dist",
    "target",
];

/// `walk(root, {left})`: files depth-first (the last directory found
/// first), skipping `SKIP_DIRS`, at most `left`; `visit` returns false to
/// stop. `true` when files were left because of `left`.
fn walk(
    root: &str,
    stop: &AtomicBool,
    mut left: i64,
    mut visit: impl FnMut(String) -> Result<bool, String>,
) -> Result<bool, String> {
    let mut stack = vec![root.to_owned()];
    while left > 0 {
        check(stop)?;
        let Some(dir) = stack.pop() else {
            break;
        };
        let Ok(read) = fs::read_dir(&dir) else {
            continue;
        };
        for entry in read.filter_map(Result::ok) {
            let name = entry.file_name().to_string_lossy().into_owned();
            let full = js::join(&dir, &name);
            let Ok(kind) = entry.file_type() else {
                continue;
            };
            if kind.is_dir() {
                if !SKIP_DIRS.contains(&name.as_str()) {
                    stack.push(full);
                }
            } else if kind.is_file() {
                if left <= 0 {
                    return Ok(true);
                }
                left -= 1;
                if !visit(full)? {
                    return Ok(false);
                }
            }
        }
    }
    Ok(!stack.is_empty())
}

pub struct FindTool {
    spec: ToolSpec,
}

impl Default for FindTool {
    fn default() -> Self {
        Self::new()
    }
}

impl FindTool {
    pub fn new() -> Self {
        Self {
            spec: ToolSpec::new(
                "find",
                json!({
                    "type": "object",
                    "properties": {
                        "pattern": { "type": "string" },
                        "path": { "type": "string", "description": "Directory to search (default workspace)" },
                    },
                    "required": ["pattern"],
                    "additionalProperties": false,
                }),
                Some(fields(
                    vec![
                        (
                            "paths",
                            arr(
                                str_(None),
                                Some(
                                    "Matching files relative to the searched directory, sorted; at most 500",
                                ),
                            ),
                        ),
                        ("truncated", bool_(Some("Not all files were listed"))),
                    ],
                    &[],
                )),
            ),
        }
    }

    async fn run(&self, args: Map<String, Value>, ctx: ToolContext) -> Result<ToolResult, String> {
        let root = ctx.guard.resolve(string_or(&args, "path", "."), false)?;
        let glob = Glob::new(require_string(&args, "pattern")?);
        // TS walked synchronously and could not be stopped; an abort here
        // ends the walk, as grep's does.
        let aborted = stop_flag(&ctx.signal);
        let (mut matches, unwalked) = blocking(move || {
            let mut matches = Vec::new();
            walk(&root, &aborted, 200_000, |file| {
                check(&aborted)?;
                let relative = js::relative(&root, &file);
                if glob.is_match(&relative) {
                    matches.push(relative);
                }
                Ok(matches.len() < 500)
            })
            .map(|unwalked| (matches, unwalked))
        })
        .await?;
        matches.sort();
        let text = if matches.is_empty() {
            "No matches".to_owned()
        } else {
            matches.join("\n")
        };
        let full = matches.len() >= 500;
        let mut text = text;
        if full {
            text.push_str("\n[stopped at 500 files; narrow the pattern or path for the rest]");
        } else if unwalked {
            text.push_str("\n[stopped after 200000 files; search a narrower path]");
        }
        let truncated = full || unwalked;
        Ok(typed(
            text,
            json!({ "paths": matches, "truncated": truncated }),
            None,
            false,
        ))
    }
}

spec_tool!(FindTool, ptc: true);

/// A file `grep` comes across and searches; a named file is searched always.
const WALKED_FILE_BYTES: u64 = 2 * 1024 * 1024;

/// The longest one `grep` call searches.
const SEARCH_TIME: Duration = Duration::from_secs(60);

#[derive(Default)]
struct Found {
    results: Vec<String>,
    matches: Vec<Value>,
    cut_lines: usize,
    out_of_time: bool,
    unwalked: bool,
    /// The named file is not text.
    binary: bool,
    /// Files walked past because of their size.
    large: Vec<String>,
}

pub struct GrepTool {
    spec: ToolSpec,
}

impl Default for GrepTool {
    fn default() -> Self {
        Self::new()
    }
}

impl GrepTool {
    pub fn new() -> Self {
        Self {
            spec: ToolSpec::new(
                "grep",
                json!({
                    "type": "object",
                    "properties": {
                        "pattern": { "type": "string" },
                        "path": { "type": "string" },
                        "glob": { "type": "string" },
                        "ignoreCase": { "type": "boolean" },
                        "limit": { "type": "number", "description": "Maximum matches (default 200)" },
                    },
                    "required": ["pattern"],
                    "additionalProperties": false,
                }),
                Some(fields(
                    vec![
                        (
                            "matches",
                            arr(
                                obj(
                                    vec![
                                        ("path", str_(Some("Relative to the searched directory"))),
                                        ("line", int(Some("1-based"))),
                                        ("text", str_(Some("The line, cut at 300 characters"))),
                                    ],
                                    &[],
                                ),
                                None,
                            ),
                        ),
                        ("truncated", bool_(Some("Matches may be missing"))),
                    ],
                    &[],
                )),
            ),
        }
    }

    async fn run(&self, args: Map<String, Value>, ctx: ToolContext) -> Result<ToolResult, String> {
        let root = ctx.guard.resolve(string_or(&args, "path", "."), false)?;
        let regex = linear_regex(
            require_string(&args, "pattern")?,
            js::truthy(args.get("ignoreCase")),
        )?;
        let filter = match args.get("glob") {
            Some(Value::String(glob)) if !glob.is_empty() => Some(Glob::new(glob)),
            _ => None,
        };
        let limit = optional_number(&args, "limit")?
            .unwrap_or(200.0)
            .floor()
            .max(1.0);
        let aborted = stop_flag(&ctx.signal);
        let found = blocking(move || {
            let info = stat(&root)?;
            if !info.is_file() && !info.is_dir() {
                open_regular(&root)?;
            }
            let base = if info.is_file() {
                js::dirname(&root)
            } else {
                root.clone()
            };
            let mut found = Found::default();
            let deadline = Instant::now() + SEARCH_TIME;
            let mut line = Vec::new();
            let mut search = |file: String| -> Result<bool, String> {
                check(&aborted)?;
                if Instant::now() > deadline {
                    found.out_of_time = true;
                    return Ok(false);
                }
                let relative = js::relative(&base, &file);
                if let Some(filter) = &filter
                    && !filter.is_match(&relative)
                    && !filter.is_match(js::basename(&file))
                {
                    return Ok(true);
                }
                let Ok(size) = fs::metadata(&file).map(|info| info.size()) else {
                    return Ok(true);
                };
                if !info.is_file() && size > WALKED_FILE_BYTES {
                    found.large.push(relative);
                    return Ok(true);
                }
                let Ok(opened) = open_regular(&file) else {
                    return Ok(true);
                };
                let mut lines = Lines::new(BufReader::new(opened));
                let kept = found.results.len();
                let mut cut = 0;
                let mut number = 0;
                while (found.results.len() as f64) < limit {
                    let Some(long) = lines.next(&mut line, SEARCHED_LINE_BYTES, &aborted)? else {
                        break;
                    };
                    number += 1;
                    cut += usize::from(long);
                    let line = String::from_utf8_lossy(&line);
                    if regex.is_match(&line) {
                        let text = js::head16(&line, 300);
                        let mark = if text.len() < line.len() {
                            " [...]"
                        } else {
                            ""
                        };
                        found
                            .results
                            .push(format!("{relative}:{number}: {text}{mark}"));
                        found
                            .matches
                            .push(json!({ "path": relative, "line": number, "text": text }));
                    }
                    if Instant::now() > deadline {
                        found.out_of_time = true;
                        break;
                    }
                }
                if lines.binary {
                    found.binary |= info.is_file();
                    found.results.truncate(kept);
                    found.matches.truncate(kept);
                } else {
                    found.cut_lines += cut;
                }
                Ok((found.results.len() as f64) < limit && !found.out_of_time)
            };
            if info.is_file() {
                search(root.clone())?;
            } else {
                found.unwalked = walk(&root, &aborted, 100_000, search)?;
            }
            Ok::<_, String>(found)
        })
        .await?;
        let Found {
            results,
            matches,
            cut_lines,
            out_of_time,
            unwalked,
            binary,
            large,
        } = found;
        let reached = results.len() as f64 >= limit;
        let text = if results.is_empty() {
            "No matches".to_owned()
        } else if reached {
            format!(
                "{}\n[limit {} reached]",
                results.join("\n"),
                js::float_text(limit)
            )
        } else {
            results.join("\n")
        };
        let mut text = text;
        if cut_lines > 0 {
            text.push_str(&format!(
                "\n[{cut_lines} lines are longer than {SEARCHED_LINE_BYTES} bytes and were \
                 searched only that far; search them with bash]"
            ));
        }
        if binary {
            text.push_str("\n[a binary file, not searched; use bash]");
        }
        if !large.is_empty() {
            text.push_str(&format!(
                "\n[skipped {} files over 2 MiB: {}{}. Name one as path to search it]",
                large.len(),
                large[..large.len().min(10)].join(", "),
                if large.len() > 10 { ", ..." } else { "" },
            ));
        }
        if unwalked {
            text.push_str("\n[stopped after 100000 files; search a narrower path]");
        }
        if out_of_time {
            text.push_str(&format!(
                "\n[stopped after {} s with files left; narrow path or glob]",
                SEARCH_TIME.as_secs()
            ));
        }
        Ok(typed(
            text,
            json!({ "matches": matches, "truncated": reached || out_of_time || unwalked }),
            None,
            false,
        ))
    }
}

spec_tool!(GrepTool, ptc: true);
