//! The core tools.

use std::fs;
use std::os::unix::fs::symlink;

use pirc_protocol::Message;
use serde_json::{Value, json};

use super::bash::{BashTool, ShellOptions, run_shell};
use super::testing::{self, args, text_of};
use super::*;
use crate::signal::{AbortController, AbortSignal};

/// The text of an OS error, as the tools quote it.
fn io_text(code: i32) -> String {
    std::io::Error::from_raw_os_error(code).to_string()
}

struct Fixture {
    _dir: tempfile::TempDir,
    root: String,
}

impl Fixture {
    fn new() -> Self {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap().display().to_string();
        let ws = format!("{root}/ws");
        fs::create_dir_all(format!("{ws}/src/deep")).unwrap();
        fs::create_dir_all(format!("{ws}/node_modules/x")).unwrap();
        fs::create_dir_all(format!("{ws}/_u")).unwrap();
        fs::create_dir_all(format!("{ws}/B")).unwrap();
        fs::write(format!("{ws}/hello.txt"), "line one\nline two\n").unwrap();
        fs::write(format!("{ws}/a.txt"), "alpha\nbeta\ngamma\nbeta\n").unwrap();
        fs::write(
            format!("{ws}/src/lib.rs"),
            "pub fn answer() -> u32 {\n    42\n}\n",
        )
        .unwrap();
        fs::write(format!("{ws}/src/notes.md"), "notes\nTODO: x\n").unwrap();
        fs::write(format!("{ws}/src/deep/x.ts"), "deep TODO\n").unwrap();
        fs::write(format!("{ws}/node_modules/x/i.js"), "TODO hidden\n").unwrap();
        fs::write(format!("{ws}/bin.dat"), "bin\0ary TODO").unwrap();
        fs::write(format!("{ws}/bad.txt"), b"\xff\xfeTODO bad utf8\n").unwrap();
        for file in [".hidden", "Zeta", "zeta", "_u/f", "B/f"] {
            fs::write(format!("{ws}/{file}"), "").unwrap();
        }
        symlink("hello.txt", format!("{ws}/link")).unwrap();
        Self { _dir: dir, root }
    }

    fn ws(&self) -> String {
        format!("{}/ws", self.root)
    }

    fn context(&self) -> testing::Context {
        testing::context(testing::config(&self.ws(), json!({})), AbortSignal::never())
    }

    fn context_with_rpc_limit(&self, limit: usize) -> testing::Context {
        let mut config = testing::config(&self.ws(), json!({}));
        config.limits.rpc_max_line_bytes = limit;
        testing::context(config, AbortSignal::never())
    }

    async fn call(&self, name: &str, request: Value) -> Result<ToolResult, String> {
        let tools = builtin_tools();
        let tool = tools.iter().find(|tool| tool.name() == name).unwrap();
        tool.execute(args(request), self.context().ctx).await
    }

    async fn text(&self, name: &str, request: Value) -> String {
        text_of(&self.call(name, request).await.unwrap())
    }

    async fn data(&self, name: &str, request: Value) -> Value {
        Value::Object(self.call(name, request).await.unwrap().data.unwrap())
    }
}

/// A bash for systems without `/bin/bash`.
fn bash() -> String {
    std::env::var("PATH")
        .unwrap_or_default()
        .split(':')
        .map(|dir| format!("{dir}/bash"))
        .find(|path| std::path::Path::new(path).exists())
        .expect("bash on PATH")
}

#[test]
fn lists_the_builtin_tools_in_order() {
    let names: Vec<String> = builtin_tools()
        .iter()
        .map(|tool| tool.name().to_owned())
        .collect();
    assert_eq!(
        names,
        ["read", "write", "edit", "bash", "ls", "find", "grep"]
    );
    assert!(builtin_tools().iter().all(|tool| tool.ptc()));
}

#[tokio::test]
async fn reads_text_with_line_numbers_and_typed_data() {
    let f = Fixture::new();
    assert_eq!(
        f.text("read", json!({ "path": "hello.txt" })).await,
        "1\tline one\n2\tline two\n3\t"
    );
    let result = f
        .call("read", json!({ "path": "a.txt", "offset": 2, "limit": 2 }))
        .await
        .unwrap();
    assert_eq!(
        text_of(&result),
        "2\tbeta\n3\tgamma\n\n[Showing lines 2-3 of 5. Use offset=4 to continue.]"
    );
    assert_eq!(
        Value::Object(result.data.unwrap()),
        json!({
            "kind": "text", "path": "a.txt", "content": "beta\ngamma", "contentTruncated": false,
            "offset": 2, "lines": 2, "totalLines": 5, "nextOffset": 4, "truncated": false,
        })
    );
    assert_eq!(
        f.text(
            "read",
            json!({ "path": "a.txt", "offset": 2.7, "limit": 0 })
        )
        .await,
        "2\tbeta\n\n[Showing lines 2-2 of 5. Use offset=3 to continue.]"
    );
    assert_eq!(
        f.data("read", json!({ "path": "a.txt", "offset": 10 }))
            .await["nextOffset"],
        Value::Null
    );
    assert_eq!(
        f.text("read", json!({ "path": "bad.txt" })).await,
        "1\t\u{FFFD}\u{FFFD}TODO bad utf8\n2\t"
    );
    assert_eq!(
        f.text("read", json!({ "path": "link" })).await,
        "1\tline one\n2\tline two\n3\t"
    );
}

#[tokio::test]
async fn refuses_read_results_that_would_exceed_the_rpc_line_limit() {
    let f = Fixture::new();
    fs::write(format!("{}/big.txt", f.ws()), "x".repeat(2000)).unwrap();
    let mut png = b"\x89PNG\r\n\x1a\n".to_vec();
    png.resize(1008, 0);
    fs::write(format!("{}/big.png", f.ws()), png).unwrap();
    let tools = builtin_tools();
    let read = &tools[0];
    for path in ["big.txt", "big.png"] {
        let error = read
            .execute(
                args(json!({ "path": path })),
                f.context_with_rpc_limit(512).ctx,
            )
            .await
            .unwrap_err();
        assert!(error.contains("too large"), "{error}");
        assert!(error.contains("512"), "{error}");
        assert!(error.contains("PIRC_RPC_MAX_LINE_BYTES"), "{error}");
        assert!(error.contains(path), "{error}");
        // The default limit still reads both.
        let result = read
            .execute(args(json!({ "path": path })), f.context().ctx)
            .await
            .unwrap();
        assert!(!result.content.is_empty());
    }
    // The file was not changed by a refused read.
    assert_eq!(
        fs::read_to_string(format!("{}/big.txt", f.ws())).unwrap(),
        "x".repeat(2000)
    );
}

#[test]
fn read_result_size_matches_its_message_and_event_and_includes_nested_parent() {
    let f = Fixture::new();
    let result = ToolResult {
        content: vec![
            UserBlock::Text {
                text: "Image photo.png (2000 bytes)".to_owned(),
                text_signature: None,
            },
            UserBlock::Image {
                data: "A".repeat(2000),
                mime_type: "image/png".to_owned(),
            },
        ],
        ..ToolResult::default()
    };
    let timestamp = crate::now_ms();
    let message = Message::ToolResult {
        tool_call_id: "call-1".to_owned(),
        tool_name: "read".to_owned(),
        content: result.content.clone(),
        details: None,
        is_error: false,
        timestamp,
    };
    let event = json!({
        "type": "tool_execution_end",
        "toolCallId": "call-1",
        "toolName": "read",
        "result": result.to_json(),
        "isError": false,
    });
    let expected = crate::messages::json_len(&event).max(crate::messages::json_len(
        &json!({"type": "message_start", "message": &message}),
    ));
    let direct = f.context_with_rpc_limit(expected).ctx;
    assert!(
        super::files::check_read_result_limit_with(&direct, "photo.png", &result, false).is_ok()
    );
    let tight = f.context_with_rpc_limit(expected - 1).ctx;
    let error = super::files::check_read_result_limit_with(&tight, "photo.png", &result, false)
        .unwrap_err();
    assert!(
        error.contains(&format!("{expected} bytes exceeds")),
        "{error}"
    );

    let mut nested = f.context_with_rpc_limit(expected + 100).ctx;
    nested.parent_tool_call_id = Some("p".repeat(200));
    let error = super::files::check_read_result_limit_with(&nested, "photo.png", &result, false)
        .unwrap_err();
    assert!(error.contains("node RPC line limit"), "{error}");
}

#[test]
fn remote_read_result_over_session_write_limit_is_refused_with_a_useful_error() {
    let f = Fixture::new();
    let result = |chars: usize| ToolResult {
        content: vec![
            UserBlock::Text {
                text: "Image photo.png (5000000 bytes)".to_owned(),
                text_signature: None,
            },
            UserBlock::Image {
                data: "A".repeat(chars),
                mime_type: "image/png".to_owned(),
            },
        ],
        ..ToolResult::default()
    };
    let ctx = f.context().ctx;
    // base64 of a 5,000,000-byte image; over the 6 MiB session record limit.
    let too_big = result(6_666_668);
    let error =
        super::files::check_read_result_limit_with(&ctx, "photo.png", &too_big, true).unwrap_err();
    assert!(error.contains("session write limit"), "{error}");
    assert!(error.contains("6 MiB"), "{error}");
    assert!(error.contains("photo.png"), "{error}");
    // A standalone local session keeps accepting the same tool result.
    assert!(super::files::check_read_result_limit_with(&ctx, "photo.png", &too_big, false).is_ok());
    // Under the remote record limit (and RPC line limit) it is accepted.
    let fits = result(6_000_000);
    assert!(super::files::check_read_result_limit_with(&ctx, "photo.png", &fits, true).is_ok());
}

#[tokio::test]
async fn reports_read_errors_like_bun() {
    let f = Fixture::new();
    let ws = f.ws();
    assert_eq!(
        f.call("read", json!({ "path": "missing.txt" }))
            .await
            .unwrap_err(),
        format!("stat '{ws}/missing.txt': {}", io_text(2))
    );
    assert_eq!(
        f.call("read", json!({ "path": "src" })).await.unwrap_err(),
        "src is a directory; use ls"
    );
    assert_eq!(
        f.call("read", json!({ "path": "a.txt", "offset": "x" }))
            .await
            .unwrap_err(),
        "offset must be a number"
    );
    assert_eq!(
        f.call("read", json!({ "path": "" })).await.unwrap_err(),
        "path must be a non-empty string"
    );
}

#[tokio::test]
async fn reads_images_as_images() {
    let f = Fixture::new();
    fs::write(format!("{}/pixel.PNG", f.ws()), [0x89, b'P', b'N', b'G']).unwrap();
    let result = f
        .call("read", json!({ "path": "pixel.PNG" }))
        .await
        .unwrap();
    assert_eq!(text_of(&result), "Image pixel.PNG (4 bytes)");
    assert_eq!(
        result.content[1],
        pirc_protocol::UserBlock::Image {
            data: "iVBORw==".to_owned(),
            mime_type: "image/png".to_owned()
        }
    );
    assert_eq!(
        Value::Object(result.data.unwrap()),
        json!({ "kind": "image", "path": "pixel.PNG", "mimeType": "image/png", "bytes": 4 })
    );
}

#[tokio::test]
async fn says_how_to_read_a_pdf() {
    let f = Fixture::new();
    fs::write(format!("{}/report", f.ws()), b"%PDF-1.7\n\xff\xfe").unwrap();
    let error = f
        .call("read", json!({ "path": "report" }))
        .await
        .unwrap_err();
    assert!(error.contains("pdftotext -layout"), "{error}");
}

/// The fixture's `zeta` next to its `Zeta`, unless the file system folds
/// case (macOS's default APFS: the second write reused `Zeta`).
fn lower_zeta(f: &Fixture) -> &'static str {
    let names: Vec<_> = fs::read_dir(f.ws())
        .unwrap()
        .map(|entry| entry.unwrap().file_name())
        .collect();
    if names.iter().any(|name| name == "zeta") {
        "zeta\n"
    } else {
        ""
    }
}

#[tokio::test]
async fn lists_directories_in_name_order() {
    let f = Fixture::new();
    assert_eq!(
        f.text("ls", json!({})).await,
        format!(
            ".hidden\n_u/\na.txt\nB/\nbad.txt\nbin.dat\nhello.txt\nlink\nnode_modules/\nsrc/\n{}Zeta",
            lower_zeta(&f)
        )
    );
    let data = f.data("ls", json!({ "path": "src" })).await;
    assert_eq!(
        data,
        json!({
            "entries": [
                { "name": "deep", "type": "directory" },
                { "name": "lib.rs", "type": "file" },
                { "name": "notes.md", "type": "file" },
            ],
            "total": 3,
            "truncated": false,
        })
    );
    fs::create_dir(format!("{}/empty", f.ws())).unwrap();
    assert_eq!(f.text("ls", json!({ "path": "empty" })).await, "(empty)");
    assert_eq!(
        f.call("ls", json!({ "path": "missing" }))
            .await
            .unwrap_err(),
        format!("scandir '{}/missing': {}", f.ws(), io_text(2))
    );
    assert_eq!(
        f.call("ls", json!({ "path": "hello.txt" }))
            .await
            .unwrap_err(),
        format!("scandir '{}/hello.txt': {}", f.ws(), io_text(20))
    );
}

#[tokio::test]
async fn finds_files_by_glob_skipping_dependency_dirs() {
    let f = Fixture::new();
    assert_eq!(
        f.text("find", json!({ "pattern": "**/*.ts" })).await,
        "src/deep/x.ts"
    );
    assert_eq!(
        f.text("find", json!({ "pattern": "*.{md,rs}", "path": "src" }))
            .await,
        "lib.rs\nnotes.md"
    );
    assert_eq!(
        format!("{}\n", f.text("find", json!({ "pattern": "*" })).await),
        format!(
            ".hidden\nZeta\na.txt\nbad.txt\nbin.dat\nhello.txt\n{}",
            lower_zeta(&f)
        )
    );
    assert_eq!(
        f.text("find", json!({ "pattern": "nothing" })).await,
        "No matches"
    );
    assert_eq!(
        f.data("find", json!({ "pattern": "*", "path": "missing" }))
            .await,
        json!({ "paths": [], "truncated": false })
    );
}

#[tokio::test]
async fn greps_with_javascript_regexes() {
    let f = Fixture::new();
    let all = f.text("grep", json!({ "pattern": "TODO" })).await;
    let mut lines: Vec<&str> = all.lines().collect();
    lines.sort_unstable();
    assert_eq!(
        lines,
        [
            "bad.txt:1: \u{FFFD}\u{FFFD}TODO bad utf8",
            "src/deep/x.ts:1: deep TODO",
            "src/notes.md:2: TODO: x",
        ]
    );
    assert_eq!(
        f.text(
            "grep",
            json!({ "pattern": "todo", "ignoreCase": true, "glob": "*.md" })
        )
        .await,
        "src/notes.md:2: TODO: x"
    );
    assert_eq!(
        f.data("grep", json!({ "pattern": "TODO", "path": "src/notes.md" }))
            .await,
        json!({
            "matches": [{ "path": "notes.md", "line": 2, "text": "TODO: x" }],
            "truncated": false,
        })
    );
    assert_eq!(
        f.text(
            "grep",
            json!({ "pattern": "beta", "path": "a.txt", "limit": 1 })
        )
        .await,
        "a.txt:2: beta\n[limit 1 reached]"
    );
    // Look-around would need backtracking, which no time limit can stop.
    let error = f
        .call("grep", json!({ "pattern": "(?<=a)l", "path": "a.txt" }))
        .await
        .unwrap_err();
    assert!(error.contains("without look-around"), "{error}");
    assert_eq!(
        f.call("grep", json!({ "pattern": "(" })).await.unwrap_err(),
        "Invalid regular expression: Unbalanced parenthesis"
    );
    assert_eq!(
        f.call("grep", json!({ "pattern": "x", "path": "missing" }))
            .await
            .unwrap_err(),
        format!("stat '{}/missing': {}", f.ws(), io_text(2))
    );
}

#[tokio::test]
async fn edits_files_and_reports_a_diff() {
    let f = Fixture::new();
    assert_eq!(
        f.call(
            "edit",
            json!({ "path": "a.txt", "oldText": "beta", "newText": "B" })
        )
        .await
        .unwrap_err(),
        "oldText matches 2 times in a.txt; add context or set replaceAll"
    );
    assert_eq!(
        f.call(
            "edit",
            json!({ "path": "a.txt", "oldText": "zzz", "newText": "B" })
        )
        .await
        .unwrap_err(),
        "oldText not found in a.txt"
    );
    let result = f
        .call(
            "edit",
            json!({ "path": "a.txt", "oldText": "beta", "newText": "B", "replaceAll": true }),
        )
        .await
        .unwrap();
    assert_eq!(text_of(&result), "Edited a.txt (2 replacements)");
    let diff = "--- a.txt\n+++ a.txt\n@@ -1 +1 @@\n alpha\n-beta\n-gamma\n-beta\n+B\n+gamma\n+B\n ";
    assert_eq!(result.details, Some(json!({ "diff": diff })));
    assert_eq!(
        Value::Object(result.data.unwrap()),
        json!({ "path": "a.txt", "replacements": 2, "diff": diff })
    );
    assert_eq!(
        fs::read_to_string(format!("{}/a.txt", f.ws())).unwrap(),
        "alpha\nB\ngamma\nB\n"
    );
    let one = f
        .call(
            "edit",
            json!({ "path": "hello.txt", "oldText": "line one", "newText": "first\nsecond" }),
        )
        .await
        .unwrap();
    assert_eq!(text_of(&one), "Edited hello.txt (1 replacement)");
    assert_eq!(
        one.details.unwrap()["diff"],
        "--- hello.txt\n+++ hello.txt\n@@ -1 +1 @@\n-line one\n+first\n+second\n line two\n "
    );
    assert_eq!(
        f.call(
            "edit",
            json!({ "path": "src", "oldText": "a", "newText": "b" })
        )
        .await
        .unwrap_err(),
        format!("read: {}", io_text(21))
    );
}

#[tokio::test]
async fn writes_files_creating_parents_and_taking_the_lease() {
    let f = Fixture::new();
    let context = f.context();
    let tools = builtin_tools();
    let write = &tools[1];
    let result = write
        .execute(
            args(json!({ "path": "sub/dir/new.txt", "content": "héllo" })),
            context.ctx.clone(),
        )
        .await
        .unwrap();
    assert_eq!(text_of(&result), "Wrote 6 bytes to sub/dir/new.txt");
    assert_eq!(
        Value::Object(result.data.unwrap()),
        json!({ "path": "sub/dir/new.txt", "bytes": 6 })
    );
    assert_eq!(
        fs::read_to_string(format!("{}/sub/dir/new.txt", f.ws())).unwrap(),
        "héllo"
    );
    assert_eq!(
        *context.leases.borrow(),
        [format!("{}/sub/dir/new.txt", f.ws())]
    );
    // A refused lease writes nothing.
    *context.refuse.borrow_mut() = Some("busy elsewhere".to_owned());
    assert_eq!(
        write
            .execute(
                args(json!({ "path": "other/b.txt", "content": "x" })),
                context.ctx.clone()
            )
            .await
            .unwrap_err(),
        "busy elsewhere"
    );
    assert!(!std::path::Path::new(&format!("{}/other", f.ws())).exists());
    assert_eq!(
        f.call("write", json!({ "path": "n.txt", "content": 1 }))
            .await
            .unwrap_err(),
        "content must be a string"
    );
    assert_eq!(
        f.call("write", json!({ "path": "src", "content": "x" }))
            .await
            .unwrap_err(),
        format!("open '{}/src': {}", f.ws(), io_text(21))
    );
}

#[tokio::test]
async fn keeps_writes_inside_the_writable_paths() {
    let f = Fixture::new();
    let outside = format!("{}/outside", f.root);
    fs::create_dir(&outside).unwrap();
    fs::write(format!("{outside}/notes.txt"), "readable").unwrap();
    symlink(&outside, format!("{}/escape", f.ws())).unwrap();
    // Reads anywhere.
    assert_eq!(
        f.text("read", json!({ "path": format!("{outside}/notes.txt") }))
            .await,
        "1\treadable"
    );
    let refused = f
        .call("write", json!({ "path": "escape/new.txt", "content": "x" }))
        .await
        .unwrap_err();
    assert!(refused.contains("outside the writable paths"), "{refused}");
    assert!(!std::path::Path::new(&format!("{outside}/new.txt")).exists());
    // A dangling link is refused, a link to an outside file is re-checked.
    symlink(format!("{outside}/missing"), format!("{}/dangling", f.ws())).unwrap();
    assert_eq!(
        f.call("write", json!({ "path": "dangling", "content": "x" }))
            .await
            .unwrap_err(),
        "dangling is a symbolic link to a missing target; refusing to write through it"
    );
    symlink(
        format!("{outside}/notes.txt"),
        format!("{}/out-link", f.ws()),
    )
    .unwrap();
    let refused = f
        .call(
            "edit",
            json!({ "path": "out-link", "oldText": "r", "newText": "x" }),
        )
        .await
        .unwrap_err();
    assert!(refused.contains("outside the writable paths"), "{refused}");
    assert_eq!(
        fs::read_to_string(format!("{outside}/notes.txt")).unwrap(),
        "readable"
    );
    let refused = f
        .call(
            "write",
            json!({ "path": ".pirc/config.json", "content": "{}" }),
        )
        .await
        .unwrap_err();
    assert!(refused.contains("protected"), "{refused}");
}

#[tokio::test]
async fn runs_shell_commands_with_exit_codes_and_timeouts() {
    let f = Fixture::new();
    let context = f.context();
    let tool = BashTool::with_shell(&bash());
    let result = tool
        .execute(
            args(json!({ "command": "cat a.txt; exit 3" })),
            context.ctx.clone(),
        )
        .await
        .unwrap();
    assert_eq!(text_of(&result), "alpha\nbeta\ngamma\nbeta\n[exit 3]");
    assert!(result.is_error);
    assert_eq!(
        result.details,
        Some(json!({ "exitCode": 3, "truncated": false }))
    );
    assert_eq!(
        Value::Object(result.data.unwrap()),
        json!({
            "output": "alpha\nbeta\ngamma\nbeta\n", "exitCode": 3, "timedOut": false,
            "aborted": false, "truncated": false,
        })
    );
    assert!(!context.updates.borrow().is_empty());
    let ok = tool
        .execute(
            args(json!({ "command": "printf hi >&2" })),
            context.ctx.clone(),
        )
        .await
        .unwrap();
    assert_eq!(text_of(&ok), "hi\n[exit 0]");
    assert!(!ok.is_error);
    let quiet = tool
        .execute(args(json!({ "command": "true" })), context.ctx.clone())
        .await
        .unwrap();
    assert_eq!(text_of(&quiet), "[exit 0]");
    let started = std::time::Instant::now();
    let slow = tool
        .execute(
            args(json!({ "command": "sleep 5", "timeout": 0.3 })),
            context.ctx.clone(),
        )
        .await
        .unwrap();
    assert!(started.elapsed() < std::time::Duration::from_secs(3));
    assert_eq!(text_of(&slow), "[timed out]");
    assert!(slow.is_error);
    assert_eq!(slow.data.unwrap()["exitCode"], Value::Null);
}

#[tokio::test]
async fn aborts_shell_commands_and_caps_output() {
    let f = Fixture::new();
    let controller = AbortController::new();
    let signal = controller.signal();
    let ws = f.ws();
    let shell = bash();
    let local = tokio::task::LocalSet::new();
    let result = local
        .run_until(async move {
            let run = tokio::task::spawn_local(async move {
                run_shell(
                    &shell,
                    "sleep 5 & sleep 5",
                    ShellOptions {
                        cwd: &ws,
                        env: &[],
                        timeout_ms: 60_000,
                        max_bytes: 1000,
                        ends_with_shell: false,
                        max_escaped_bytes: usize::MAX,
                        signal: &signal,
                        on_output: None,
                    },
                )
                .await
            });
            tokio::time::sleep(std::time::Duration::from_millis(200)).await;
            controller.abort();
            run.await.unwrap().unwrap()
        })
        .await;
    assert!(result.aborted);
    assert_eq!(result.exit_code, None);

    let big = run_shell(
        &bash(),
        "head -c 5000 /dev/zero | tr '\\0' x; echo; echo end",
        ShellOptions {
            cwd: &f.ws(),
            env: &[("PIRC_X".to_owned(), "1".to_owned())],
            timeout_ms: 60_000,
            max_bytes: 1000,
            ends_with_shell: false,
            max_escaped_bytes: usize::MAX,
            signal: &AbortSignal::never(),
            on_output: None,
        },
    )
    .await
    .unwrap();
    // 1,000 of the 5,005 bytes are kept; the marker counts all the others.
    assert!(big.truncated);
    assert!(
        big.output.contains("[… 4005 bytes truncated …]"),
        "{}",
        big.output
    );
    assert!(big.output.ends_with("end\n"));
    let env = run_shell(
        &bash(),
        "echo $PIRC_X",
        ShellOptions {
            cwd: &f.ws(),
            env: &[("PIRC_X".to_owned(), "from-env".to_owned())],
            timeout_ms: 60_000,
            max_bytes: 1000,
            ends_with_shell: false,
            max_escaped_bytes: usize::MAX,
            signal: &AbortSignal::never(),
            on_output: None,
        },
    )
    .await
    .unwrap();
    assert_eq!(env.output, "from-env\n");
    assert_eq!(env.exit_code, Some(0));
}

/// Output that ends inside a UTF-8 sequence shows it as a replacement
/// character, and only output that was cut is reported as truncated.
#[tokio::test]
async fn output_ending_inside_a_character_is_kept_and_not_called_cut() {
    let f = Fixture::new();
    for (command, expected) in [
        ("printf 'ab\\344\\270'", "ab\u{FFFD}"),
        ("printf 'ab\\377c'", "ab\u{FFFD}c"),
    ] {
        let result = run_shell(
            &bash(),
            command,
            ShellOptions {
                cwd: &f.ws(),
                env: &[],
                timeout_ms: 60_000,
                max_bytes: 1000,
                ends_with_shell: false,
                max_escaped_bytes: usize::MAX,
                signal: &AbortSignal::never(),
                on_output: None,
            },
        )
        .await
        .unwrap();
        assert_eq!(result.output, expected);
        assert!(!result.truncated, "{command}");
    }
}

/// A shell command whose output is also held open by a helper in a session
/// of its own, blocked on a FIFO. The shell itself exits after the helper
/// has entered its session and written its pid.
fn detached_holder_command() -> &'static str {
    "echo before\n\
     python3 -c 'import os; os.setsid(); f=open(\"child.pid\", \"w\"); \
f.write(str(os.getpid())); f.close(); open(\"gate\", \"rb\").read(1)' &\n\
     while [ ! -s child.pid ]; do sleep 0.01; done\n"
}

/// Owns the detached helper of one test and always ends it.
struct DetachedHolder {
    gate: std::path::PathBuf,
    pid_file: std::path::PathBuf,
}

fn process_alive(pid: i32) -> bool {
    nix::sys::signal::kill(nix::unistd::Pid::from_raw(pid), None) != Err(nix::errno::Errno::ESRCH)
}

fn wait_gone(pid: i32, timeout: std::time::Duration) -> bool {
    let started = std::time::Instant::now();
    while process_alive(pid) && started.elapsed() < timeout {
        std::thread::sleep(std::time::Duration::from_millis(5));
    }
    !process_alive(pid)
}

impl DetachedHolder {
    fn new(dir: &str) -> Self {
        let gate = std::path::Path::new(dir).join("gate");
        let pid_file = std::path::Path::new(dir).join("child.pid");
        nix::unistd::mkfifo(&gate, nix::sys::stat::Mode::from_bits_truncate(0o600)).unwrap();
        Self { gate, pid_file }
    }
    fn pid(&self) -> Option<i32> {
        std::fs::read_to_string(&self.pid_file)
            .ok()?
            .trim()
            .parse()
            .ok()
    }
    fn release_gate(&self, timeout: std::time::Duration) {
        let started = std::time::Instant::now();
        while started.elapsed() < timeout {
            use std::os::unix::fs::OpenOptionsExt;
            let mut options = std::fs::OpenOptions::new();
            let options = options.write(true).custom_flags(nix::libc::O_NONBLOCK);
            if let Ok(mut gate) = options.open(&self.gate)
                && std::io::Write::write_all(&mut gate, b"go\n").is_ok()
            {
                return;
            }
            std::thread::sleep(std::time::Duration::from_millis(5));
        }
    }
    /// Lets the blocked reader finish and checks that it is gone.
    fn finish(&self) {
        let pid = self.pid().expect("the detached helper wrote its pid");
        assert!(process_alive(pid), "the detached helper exited early");
        self.release_gate(std::time::Duration::from_secs(5));
        assert!(
            wait_gone(pid, std::time::Duration::from_secs(5)),
            "the detached helper was not cleaned up"
        );
    }
}

impl Drop for DetachedHolder {
    fn drop(&mut self) {
        let Some(pid) = self.pid() else {
            return;
        };
        if !process_alive(pid) {
            return;
        }
        self.release_gate(std::time::Duration::from_millis(200));
        if !wait_gone(pid, std::time::Duration::from_millis(200)) {
            let _ = nix::sys::signal::kill(
                nix::unistd::Pid::from_raw(pid),
                nix::sys::signal::Signal::SIGKILL,
            );
            let _ = wait_gone(pid, std::time::Duration::from_secs(5));
        }
    }
}

#[tokio::test]
async fn a_timed_out_shell_run_is_bounded_when_a_detached_reader_holds_its_output() {
    let f = Fixture::new();
    let ws = f.ws();
    let holder = DetachedHolder::new(&ws);
    let shell = bash();
    let never = AbortSignal::never();
    let result = tokio::time::timeout(std::time::Duration::from_secs(9), async {
        let run = run_shell(
            &shell,
            detached_holder_command(),
            ShellOptions {
                cwd: &ws,
                env: &[],
                timeout_ms: 2_000,
                max_bytes: 1000,
                ends_with_shell: false,
                max_escaped_bytes: usize::MAX,
                signal: &never,
                on_output: None,
            },
        );
        tokio::pin!(run);
        loop {
            tokio::select! {
                result = &mut run => {
                    panic!("the shell run ended before its helper started: {result:?}");
                }
                () = tokio::time::sleep(std::time::Duration::from_millis(10)) => {
                    if holder.pid().is_some() {
                        break;
                    }
                }
            }
        }
        run.await
    })
    .await
    .expect("the time limit ends the run although a detached reader holds the output")
    .unwrap();
    assert!(
        process_alive(holder.pid().unwrap()),
        "the detached reader must survive the command's process group"
    );
    holder.finish();
    assert!(result.timed_out);
    assert_eq!(result.exit_code, None);
    assert!(result.output.contains("before"), "{}", result.output);
}

#[tokio::test]
async fn an_aborted_shell_run_is_bounded_when_a_detached_reader_holds_its_output() {
    let f = Fixture::new();
    let ws = f.ws();
    let holder = DetachedHolder::new(&ws);
    let shell = bash();
    let controller = AbortController::new();
    let signal = controller.signal();
    let local = tokio::task::LocalSet::new();
    let result = tokio::time::timeout(
        std::time::Duration::from_secs(9),
        local.run_until(async {
            let run = run_shell(
                &shell,
                detached_holder_command(),
                ShellOptions {
                    cwd: &ws,
                    env: &[],
                    timeout_ms: 60_000,
                    max_bytes: 1000,
                    ends_with_shell: false,
                    max_escaped_bytes: usize::MAX,
                    signal: &signal,
                    on_output: None,
                },
            );
            tokio::pin!(run);
            loop {
                tokio::select! {
                    result = &mut run => {
                        panic!("the shell run ended before its Stop: {result:?}");
                    }
                    () = tokio::time::sleep(std::time::Duration::from_millis(10)) => {
                        if holder.pid().is_some() {
                            break;
                        }
                    }
                }
            }
            controller.abort();
            run.await
        }),
    )
    .await
    .expect("Stop ends the run although a detached reader holds the output")
    .unwrap();
    assert!(
        process_alive(holder.pid().unwrap()),
        "the detached reader must survive the command's process group"
    );
    holder.finish();
    assert!(result.aborted);
    assert_eq!(result.exit_code, None);
    assert!(result.output.contains("before"), "{}", result.output);
}

#[tokio::test]
async fn dropping_a_shell_run_kills_its_process_group() {
    let f = Fixture::new();
    let ws = f.ws();
    let pid_file = std::path::Path::new(&ws).join("child.pid");
    let command = format!("sleep 30 & echo $! > '{}'; wait", pid_file.display());
    let (shell, never) = (bash(), AbortSignal::never());
    let run = run_shell(
        &shell,
        &command,
        ShellOptions {
            cwd: &ws,
            env: &[],
            timeout_ms: 60_000,
            max_bytes: 1000,
            ends_with_shell: false,
            max_escaped_bytes: usize::MAX,
            signal: &never,
            on_output: None,
        },
    );
    assert!(
        tokio::time::timeout(std::time::Duration::from_millis(500), run)
            .await
            .is_err()
    );
    let pid: i32 = std::fs::read_to_string(&pid_file)
        .unwrap()
        .trim()
        .parse()
        .unwrap();
    // Gone (a zombie is reaped by its new parent right away).
    let alive = || {
        nix::sys::signal::kill(nix::unistd::Pid::from_raw(pid), None)
            != Err(nix::errno::Errno::ESRCH)
    };
    for _ in 0..50 {
        if !alive() {
            return;
        }
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
    panic!("the background sleep outlived its dropped shell run");
}

#[tokio::test]
async fn reports_a_missing_shell_like_bun() {
    let f = Fixture::new();
    let tool = BashTool::with_shell("/nonexistent/bash");
    assert_eq!(
        tool.execute(args(json!({ "command": "true" })), f.context().ctx)
            .await
            .unwrap_err(),
        format!("posix_spawn '/nonexistent/bash': {}", io_text(2))
    );
}

#[test]
fn decodes_streams_like_text_decoder() {
    let mut decoder = super::bash::StreamDecoder::default();
    assert_eq!(decoder.decode(b"a\xc3"), "a");
    assert_eq!(decoder.decode(b"\xa9b\xff"), "\u{e9}b\u{FFFD}");
}

/// Bytes that are not UTF-8 are not what the edit concerns, so they stay.
#[tokio::test]
async fn an_edit_changes_only_the_replaced_bytes() {
    let f = Fixture::new();
    for (name, before, old, new, after) in [
        (
            "latin1.txt",
            &b"caf\xe9 = 1\nna\xefve = 1\n"[..],
            " = 1\nna",
            " = 2\nna",
            &b"caf\xe9 = 2\nna\xefve = 1\n"[..],
        ),
        (
            "big5.txt",
            &b"\xa4\xa4\xa4\xe5: old\r\n\xb3o\xb8\xcc\r\n"[..],
            "old",
            "new",
            &b"\xa4\xa4\xa4\xe5: new\r\n\xb3o\xb8\xcc\r\n"[..],
        ),
        (
            "blob.bin",
            &b"\0\x01\xff\xfekey=a\0\x80key=a\xc3"[..],
            "key=a",
            "key=b",
            &b"\0\x01\xff\xfekey=b\0\x80key=b\xc3"[..],
        ),
    ] {
        let path = format!("{}/{name}", f.ws());
        fs::write(&path, before).unwrap();
        f.call(
            "edit",
            json!({ "path": name, "oldText": old, "newText": new, "replaceAll": true }),
        )
        .await
        .unwrap();
        assert_eq!(fs::read(&path).unwrap(), after, "{name}");
    }
    let path = format!("{}/latin1.txt", f.ws());
    let before = fs::read(&path).unwrap();
    let error = f
        .call(
            "edit",
            json!({ "path": "latin1.txt", "oldText": "caf\u{e9}", "newText": "x" }),
        )
        .await
        .unwrap_err();
    assert!(error.contains("not UTF-8"), "{error}");
    assert_eq!(fs::read(&path).unwrap(), before);
}

#[tokio::test]
async fn a_replaced_file_keeps_its_mode_and_links() {
    use std::os::unix::fs::{MetadataExt, PermissionsExt};
    let f = Fixture::new();
    let path = format!("{}/a.txt", f.ws());
    fs::set_permissions(&path, fs::Permissions::from_mode(0o751)).unwrap();
    symlink("a.txt", format!("{}/to-a", f.ws())).unwrap();
    f.call("write", json!({ "path": "to-a", "content": "one\n" }))
        .await
        .unwrap();
    assert_eq!(fs::read_to_string(&path).unwrap(), "one\n");
    assert_eq!(
        fs::metadata(&path).unwrap().permissions().mode() & 0o7777,
        0o751
    );
    assert!(
        fs::symlink_metadata(format!("{}/to-a", f.ws()))
            .unwrap()
            .is_symlink()
    );
    // A second name of the file keeps seeing it, and the result says how.
    let other = format!("{}/second", f.ws());
    fs::hard_link(&path, &other).unwrap();
    let said = f
        .text(
            "edit",
            json!({ "path": "a.txt", "oldText": "one", "newText": "two, longer" }),
        )
        .await;
    assert!(said.contains("rewritten in place"), "{said}");
    assert_eq!(fs::read_to_string(&other).unwrap(), "two, longer\n");
    assert_eq!(fs::metadata(&path).unwrap().nlink(), 2);
    f.call("write", json!({ "path": "a.txt", "content": "3" }))
        .await
        .unwrap();
    assert_eq!(fs::read_to_string(&other).unwrap(), "3");
    // Nothing is left beside the targets.
    let left = fs::read_dir(f.ws())
        .unwrap()
        .filter(|entry| {
            let name = entry.as_ref().unwrap().file_name();
            name.to_string_lossy().starts_with(".pirc-write-")
        })
        .count();
    assert_eq!(left, 0);
}

#[tokio::test]
async fn a_read_only_file_is_not_replaced() {
    use std::os::unix::fs::PermissionsExt;
    if nix::unistd::geteuid().is_root() {
        return;
    }
    let f = Fixture::new();
    let path = format!("{}/a.txt", f.ws());
    fs::set_permissions(&path, fs::Permissions::from_mode(0o444)).unwrap();
    let error = f
        .call("write", json!({ "path": "a.txt", "content": "new" }))
        .await
        .unwrap_err();
    assert!(error.starts_with("open '"), "{error}");
    assert_eq!(
        fs::read_to_string(&path).unwrap(),
        "alpha\nbeta\ngamma\nbeta\n"
    );
}

/// The size limit of a process covers all its files, so the write runs in a
/// process of its own: the test binary again, told where.
#[test]
fn a_write_that_fails_leaves_the_old_file() {
    const WORKSPACE: &str = "PIRC_TEST_LIMITED_WRITE";
    if let Ok(ws) = std::env::var(WORKSPACE) {
        nix::sys::resource::setrlimit(nix::sys::resource::Resource::RLIMIT_FSIZE, 4096, 4096)
            .unwrap();
        let runtime = tokio::runtime::Runtime::new().unwrap();
        for name in ["plain", "linked"] {
            for (tool, request) in [
                (
                    "write",
                    json!({ "path": name, "content": "n".repeat(8000) }),
                ),
                (
                    "edit",
                    json!({ "path": name, "oldText": "old", "newText": "n".repeat(8000) }),
                ),
            ] {
                let tools = builtin_tools();
                let found = tools.iter().find(|found| found.name() == tool).unwrap();
                let ctx = testing::context(testing::config(&ws, json!({})), AbortSignal::never());
                let error = runtime
                    .block_on(found.execute(args(request), ctx.ctx))
                    .unwrap_err();
                assert!(error.starts_with("write"), "{error}");
            }
        }
        return;
    }
    let f = Fixture::new();
    for name in ["plain", "linked"] {
        fs::write(format!("{}/{name}", f.ws()), "old content\n").unwrap();
    }
    fs::hard_link(
        format!("{}/linked", f.ws()),
        format!("{}/linked-too", f.ws()),
    )
    .unwrap();
    // The signal of the limit would end the process before the error.
    // Its output goes to a pipe: the limit would also stop it from writing to
    // a log file which is already longer.
    let output = std::process::Command::new(bash())
        .args(["-c", "trap '' XFSZ; exec \"$0\" \"$@\""])
        .arg(std::env::current_exe().unwrap())
        .args([
            "--exact",
            "tools::tests::a_write_that_fails_leaves_the_old_file",
        ])
        .env(WORKSPACE, f.ws())
        .output()
        .unwrap();
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stdout)
    );
    for name in ["plain", "linked"] {
        assert_eq!(
            fs::read_to_string(format!("{}/{name}", f.ws())).unwrap(),
            "old content\n",
            "{name}"
        );
    }
}

fn pipe(path: &str) {
    nix::unistd::mkfifo(path, nix::sys::stat::Mode::S_IRWXU).unwrap();
}

#[tokio::test]
async fn special_files_are_refused_without_waiting() {
    let f = Fixture::new();
    pipe(&format!("{}/pipe", f.ws()));
    pipe(&format!("{}/pipe.png", f.ws()));
    symlink("pipe", format!("{}/to-pipe", f.ws())).unwrap();
    for (tool, request) in [
        ("read", json!({ "path": "pipe" })),
        ("read", json!({ "path": "pipe.png" })),
        ("read", json!({ "path": "to-pipe" })),
        ("grep", json!({ "path": "pipe", "pattern": "x" })),
        (
            "edit",
            json!({ "path": "pipe", "oldText": "a", "newText": "b" }),
        ),
        ("write", json!({ "path": "pipe", "content": "b" })),
    ] {
        let outcome = tokio::time::timeout(
            std::time::Duration::from_secs(1),
            f.call(tool, request.clone()),
        )
        .await
        .unwrap_or_else(|_| panic!("{tool} waits on a pipe"));
        let error = outcome.unwrap_err();
        assert!(error.contains("not a regular file"), "{request}: {error}");
    }
}

#[tokio::test]
async fn a_search_of_a_very_long_line_ends_and_says_what_it_left_out() {
    let f = Fixture::new();
    fs::write(
        format!("{}/bundle.js", f.ws()),
        "var a=1;".repeat(5 * 1024 * 1024 / 8),
    )
    .unwrap();
    // Written without its size limit so that the line is reached.
    fs::write(format!("{}/short.js", f.ws()), "x\n").unwrap();
    let request = json!({ "path": "bundle.js", "pattern": ".*Controller" });
    let started = std::time::Instant::now();
    let said = f.text("grep", request).await;
    assert!(
        started.elapsed() < std::time::Duration::from_secs(10),
        "{:?}",
        started.elapsed()
    );
    assert!(said.contains("searched only that far"), "{said}");
}

#[tokio::test]
async fn stop_ends_a_search_within_a_second() {
    let f = Fixture::new();
    // Enough long lines that the search takes far longer than the test.
    fs::write(
        format!("{}/many.js", f.ws()),
        format!("{}\n", "var a=1;".repeat(1000)).repeat(250),
    )
    .unwrap();
    for index in 0..200 {
        fs::hard_link(
            format!("{}/many.js", f.ws()),
            format!("{}/src/{index}.js", f.ws()),
        )
        .unwrap();
    }
    let controller = AbortController::new();
    let context = testing::context(testing::config(&f.ws(), json!({})), controller.signal());
    let tools = builtin_tools();
    let grep = tools.iter().find(|tool| tool.name() == "grep").unwrap();
    let search = grep.execute(args(json!({ "pattern": ".*Controller" })), context.ctx);
    tokio::pin!(search);
    let early = tokio::time::timeout(std::time::Duration::from_millis(100), &mut search).await;
    assert!(early.is_err(), "the search ended before Stop");
    let stopped = std::time::Instant::now();
    controller.abort();
    assert_eq!(search.await.unwrap_err(), "Aborted");
    assert!(stopped.elapsed() < std::time::Duration::from_secs(1));
}

#[tokio::test]
async fn a_read_names_the_lines_it_cut() {
    let f = Fixture::new();
    fs::write(
        format!("{}/long.txt", f.ws()),
        format!("short\n{}\n", "x".repeat(5000)),
    )
    .unwrap();
    let said = f.text("read", json!({ "path": "long.txt" })).await;
    assert!(said.contains("[Line cut at 4000 characters: 2."), "{said}");
    assert!(said.contains("cut -c4001-"), "{said}");
}

#[tokio::test]
async fn find_says_when_it_stopped_at_its_limit() {
    let f = Fixture::new();
    for index in 0..501 {
        fs::write(format!("{}/B/{index}.many", f.ws()), "").unwrap();
    }
    let said = f.text("find", json!({ "pattern": "**/*.many" })).await;
    assert!(
        said.ends_with("narrow the pattern or path for the rest]"),
        "{said}"
    );
}

#[tokio::test]
async fn grep_says_which_files_it_skipped_and_searches_a_named_one() {
    let f = Fixture::new();
    let large = format!("{}needle {}\n", "pad\n".repeat(600_000), "y".repeat(400));
    fs::write(format!("{}/src/large.log", f.ws()), large).unwrap();
    let said = f.text("grep", json!({ "pattern": "needle" })).await;
    assert!(
        said.contains("skipped 1 files over 2 MiB: src/large.log"),
        "{said}"
    );
    let said = f
        .text(
            "grep",
            json!({ "pattern": "needle", "path": "src/large.log" }),
        )
        .await;
    assert!(said.starts_with("large.log:600001: needle "), "{said}");
    assert!(said.ends_with(" [...]"), "{said}");
    let said = f
        .text("grep", json!({ "pattern": "TODO", "path": "bin.dat" }))
        .await;
    assert!(said.contains("a binary file, not searched"), "{said}");
}

#[tokio::test]
async fn cut_output_counts_all_that_is_left_out() {
    let dir = Fixture::new();
    let signal = AbortSignal::never();
    let result = run_shell(
        &bash(),
        "head -c 100000 /dev/zero | tr '\\0' x",
        ShellOptions {
            cwd: &dir.ws(),
            env: &[],
            timeout_ms: 20_000,
            max_bytes: 1000,
            max_escaped_bytes: 100_000,
            ends_with_shell: false,
            signal: &signal,
            on_output: None,
        },
    )
    .await
    .unwrap();
    assert!(
        result.output.contains("99000 bytes truncated"),
        "{}",
        result.output
    );
}

#[tokio::test]
async fn output_keeps_its_order_and_a_prompt_is_shown_while_the_command_waits() {
    let f = Fixture::new();
    let seen = std::cell::RefCell::new(Vec::new());
    let observe = |output: &str, _: usize| seen.borrow_mut().push(output.to_owned());
    let result = run_shell(
        &bash(),
        // The prompt follows at once on what was just reported.
        "for i in 1 2 3; do echo out$i; echo err$i >&2; done; sleep 0.3; \
         echo first; sleep 0.02; printf 'Password: '; sleep 1; echo; echo '' >&2",
        ShellOptions {
            cwd: &f.ws(),
            env: &[],
            timeout_ms: 30_000,
            max_bytes: 10_000,
            max_escaped_bytes: usize::MAX,
            ends_with_shell: false,
            signal: &AbortSignal::never(),
            on_output: Some(&observe),
        },
    )
    .await
    .unwrap();
    assert!(
        result
            .output
            .starts_with("out1\nerr1\nout2\nerr2\nout3\nerr3\n"),
        "{}",
        result.output
    );
    let seen = seen.borrow();
    assert!(
        seen.iter().any(|output| output.ends_with("Password: ")),
        "{seen:?}"
    );
}

#[tokio::test]
async fn a_command_that_leaves_a_process_running_says_that_it_was_ended() {
    let f = Fixture::new();
    let tool = BashTool::with_shell(&bash());
    let call = |command: &str| tool.execute(args(json!({ "command": command })), f.context().ctx);
    let said = text_of(&call("sleep 30 >/dev/null 2>&1 &").await.unwrap());
    assert!(
        said.contains("[exit 0]\n[Processes the command left running"),
        "{said}"
    );
    let said = text_of(&call("sleep 0.01 & wait; echo done").await.unwrap());
    assert!(said.ends_with("[exit 0]"), "{said}");
}
