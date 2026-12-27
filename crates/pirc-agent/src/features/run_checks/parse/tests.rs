//! The five first-round runners on fixture output, with passes, failures and
//! skips, the ways a summary stops being trustworthy, and output nothing reads.

use super::*;

fn counts(passed: u32, failed: u32, skipped: u32) -> Counts {
    Counts {
        passed,
        failed,
        skipped,
    }
}

fn read(runner: Runner, output: &str, exit: i32) -> Option<Counts> {
    super::counts(runner, &plain(output), false, Some(exit))
}

const CARGO_FAIL: &str = "\
   Compiling pirc-gateway v0.11.0
    Finished `test` profile [unoptimized + debuginfo] target(s) in 4.2s
     Running unittests src/lib.rs (target/debug/deps/pirc_gateway-abc)

running 30 tests
test a::b ... ok
test a::c ... FAILED
test a::d ... ignored

failures:

---- a::c stdout ----
thread 'a::c' panicked at src/a.rs:9:5:
assertion `left == right` failed

test result: FAILED. 27 passed; 2 failed; 1 ignored; 0 measured; 4 filtered out; finished in 0.31s

     Running tests/api.rs (target/debug/deps/api-def)

running 5 tests
test result: ok. 5 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.02s

   Doc-tests pirc_gateway

running 0 tests

test result: ok. 0 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.00s

error: 1 target failed:
    `-p pirc-gateway --lib`
";

#[test]
fn cargo_test_adds_up_every_binary() {
    assert_eq!(read(Runner::Cargo, CARGO_FAIL, 101), Some(counts(32, 2, 1)));
    let passing = "test result: ok. 12 passed; 0 failed; 3 ignored; 0 measured; 0 filtered out; finished in 1s\n\
                   test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 1s\n";
    assert_eq!(read(Runner::Cargo, passing, 0), Some(counts(13, 0, 3)));
}

#[test]
fn cargo_gives_nothing_without_a_summary_or_with_a_cut_head() {
    let compile_error =
        "error[E0432]: unresolved import `x`\nerror: could not compile `a` (lib test)\n";
    assert_eq!(read(Runner::Cargo, compile_error, 101), None);
    // A summed total is wrong once the head of the output is gone.
    assert_eq!(
        super::counts(Runner::Cargo, &plain(CARGO_FAIL), true, Some(101)),
        None
    );
}

const FLUTTER_FAIL: &str = "\
00:00 +0: loading test/a_test.dart
00:01 +1: loading test/b_test.dart
00:02 +30 ~2 -3: test/b_test.dart: renders the list [E]
  Expected: <3>
    Actual: <2>

00:03 +32 ~2 -3: Some tests failed.
";

#[test]
fn flutter_and_dart_read_the_final_progress_line() {
    assert_eq!(
        read(Runner::Flutter, FLUTTER_FAIL, 1),
        Some(counts(32, 3, 2))
    );
    assert_eq!(read(Runner::Dart, FLUTTER_FAIL, 1), Some(counts(32, 3, 2)));
    assert_eq!(
        read(Runner::Dart, "00:05 +35: All tests passed!\n", 0),
        Some(counts(35, 0, 0))
    );
    assert_eq!(
        read(Runner::Flutter, "01:02:03 +4 ~1: All tests passed!\n", 0),
        Some(counts(4, 0, 1))
    );
}

#[test]
fn flutter_progress_drawn_with_carriage_returns_is_still_read() {
    let drawn = "00:00 +0: loading a\r00:01 +5: a\r00:02 +5 -1: Some tests failed.\n";
    assert_eq!(read(Runner::Flutter, drawn, 1), Some(counts(5, 1, 0)));
    let colored = "\x1b[1m00:02 +7: All tests passed!\x1b[0m\n";
    assert_eq!(read(Runner::Dart, colored, 0), Some(counts(7, 0, 0)));
}

#[test]
fn a_dart_run_that_stopped_before_its_final_line_gives_nothing() {
    // A progress line that is not the last one is not a result.
    assert_eq!(
        read(
            Runner::Dart,
            "00:02 +30 ~2 -3: test/b_test.dart: x [E]\n",
            1
        ),
        None
    );
}

const PYTEST_FAIL: &str = "\
============================= test session starts ==============================
collected 36 items

tests/test_a.py ....F.s                                                  [ 20%]

=================================== FAILURES ===================================
______________________________ test_something ________________________________
E   assert 1 == 2

=========================== short test summary info ============================
FAILED tests/test_a.py::test_something - assert 1 == 2
=============== 3 failed, 32 passed, 1 skipped, 2 warnings in 4.56s ================
";

#[test]
fn pytest_reads_the_last_line() {
    assert_eq!(read(Runner::Pytest, PYTEST_FAIL, 1), Some(counts(32, 3, 1)));
    assert_eq!(
        read(Runner::Pytest, "....\n4 passed in 0.02s\n", 0),
        Some(counts(4, 0, 0))
    );
    assert_eq!(
        read(
            Runner::Pytest,
            "== 1 failed, 2 passed, 1 error, 1 xfailed, 1 xpassed in 1.00s (0:00:01) ==\n",
            1
        ),
        Some(counts(3, 2, 1))
    );
    assert_eq!(
        read(Runner::Pytest, "====== no tests ran in 0.01s ======\n", 5),
        None
    );
    assert_eq!(
        read(Runner::Pytest, "==== 3 deselected in 0.01s ====\n", 5),
        None
    );
}

const JEST_FAIL: &str = "\
 FAIL  src/list.test.ts
  ● renders the list

Test Suites: 1 failed, 3 passed, 4 total
Tests:       1 failed, 2 skipped, 1 todo, 32 passed, 36 total
Snapshots:   0 total
Time:        2.3 s
";

#[test]
fn jest_counts_a_todo_as_skipped_and_wants_the_parts_to_add_up() {
    assert_eq!(read(Runner::Jest, JEST_FAIL, 1), Some(counts(32, 1, 3)));
    assert_eq!(
        read(Runner::Jest, "Tests:       5 passed, 5 total\n", 0),
        Some(counts(5, 0, 0))
    );
    assert_eq!(
        read(Runner::Jest, "Tests:       5 passed, 9 total\n", 0),
        None
    );
}

#[test]
fn go_counts_json_events_or_verbose_result_lines() {
    let json = "\
{\"Time\":\"t\",\"Action\":\"run\",\"Package\":\"p\",\"Test\":\"TestA\"}
{\"Time\":\"t\",\"Action\":\"pass\",\"Package\":\"p\",\"Test\":\"TestA\",\"Elapsed\":0}
{\"Time\":\"t\",\"Action\":\"fail\",\"Package\":\"p\",\"Test\":\"TestB\",\"Elapsed\":0}
{\"Time\":\"t\",\"Action\":\"skip\",\"Package\":\"p\",\"Test\":\"TestC\",\"Elapsed\":0}
{\"Time\":\"t\",\"Action\":\"fail\",\"Package\":\"p\",\"Elapsed\":0.1}
not json at all
";
    assert_eq!(read(Runner::Go, json, 1), Some(counts(1, 1, 1)));
    let verbose = "\
=== RUN   TestA
--- PASS: TestA (0.00s)
=== RUN   TestB
    --- FAIL: TestB/sub (0.00s)
--- FAIL: TestB (0.00s)
--- SKIP: TestC (0.00s)
FAIL
FAIL\tp\t0.01s
";
    assert_eq!(read(Runner::Go, verbose, 1), Some(counts(1, 2, 1)));
}

#[test]
fn go_without_verbose_output_gives_nothing() {
    assert_eq!(
        read(Runner::Go, "ok  \tp\t0.012s\nok  \tq\t0.3s\n", 0),
        None
    );
    assert_eq!(read(Runner::Go, "FAIL\tp [build failed]\n", 2), None);
}

#[test]
fn counts_that_the_exit_code_contradicts_are_dropped() {
    // A failing exit with no failed test, and a clean exit with one.
    assert_eq!(read(Runner::Pytest, "4 passed in 0.02s\n", 1), None);
    assert_eq!(
        read(Runner::Pytest, "1 failed, 4 passed in 0.02s\n", 0),
        None
    );
    // Timed out or stopped: no exit code, no counts.
    assert_eq!(
        super::counts(Runner::Pytest, "4 passed in 0.02s\n", false, None),
        None
    );
}

#[test]
fn output_nothing_reads_gives_nothing() {
    for runner in [
        Runner::Cargo,
        Runner::Flutter,
        Runner::Dart,
        Runner::Pytest,
        Runner::Go,
        Runner::Jest,
    ] {
        assert_eq!(read(runner, "", 0), None, "{runner:?}");
        assert_eq!(read(runner, "something else entirely\nok\n", 0), None);
        assert_eq!(read(runner, "\u{1b}[31m\u{0}\n", 1), None);
    }
}

#[test]
fn a_command_names_a_runner_only_when_it_says_so() {
    let named = |command: &str| detect(command);
    assert_eq!(
        named("cargo test --locked -p pirc-gateway"),
        Some(Runner::Cargo)
    );
    assert_eq!(named("cargo +nightly test"), Some(Runner::Cargo));
    assert_eq!(
        named("RUST_LOG=debug cargo test 2>&1 | tail -n 50"),
        Some(Runner::Cargo)
    );
    assert_eq!(named("cd app && flutter test"), Some(Runner::Flutter));
    assert_eq!(named("dart test -r expanded"), Some(Runner::Dart));
    assert_eq!(named("pytest -q"), Some(Runner::Pytest));
    assert_eq!(named("python -m pytest tests/"), Some(Runner::Pytest));
    assert_eq!(named("uv run pytest"), Some(Runner::Pytest));
    assert_eq!(named("go test -json ./..."), Some(Runner::Go));
    assert_eq!(named("npx jest --ci"), Some(Runner::Jest));
    assert_eq!(named("pnpm exec jest"), Some(Runner::Jest));
    assert_eq!(named("/usr/local/bin/cargo test"), Some(Runner::Cargo));
    // Names no runner: a script, another subcommand, another tool.
    for command in [
        "npm test",
        "make test",
        "cargo clippy --all-targets",
        "cargo build && cargo fmt --check",
        "bash ./scripts/test.sh",
        "go vet ./...",
        "echo cargo test",
        "",
    ] {
        assert_eq!(named(command), None, "{command}");
    }
}

#[test]
fn several_runners_in_one_command_name_none_unless_they_add_up() {
    assert_eq!(detect("cargo test -p a && flutter test"), None);
    assert_eq!(detect("pytest a && pytest b"), None);
    assert_eq!(
        detect("cargo test -p a && cargo test -p b"),
        Some(Runner::Cargo)
    );
    assert_eq!(detect("go test -v ./a; go test -v ./b"), Some(Runner::Go));
    assert_eq!(detect("cargo test && cargo clippy"), Some(Runner::Cargo));
}

#[test]
fn cargo_gives_nothing_when_a_test_binary_died_without_its_summary() {
    let output = "\
     Running unittests src/lib.rs (target/debug/deps/a-abc)

running 1 test
test a ... ok

test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.01s

     Running tests/crash.rs (target/debug/deps/crash-def)

running 3 tests

error: test failed, to rerun pass `--test crash`

Caused by:
  process didn't exit successfully: `target/debug/deps/crash-def` (signal: 11, SIGSEGV)
";
    assert_eq!(read(Runner::Cargo, output, 101), None);
}

#[test]
fn output_cut_by_a_pipe_is_not_whole() {
    for command in [
        "cargo test 2>&1 | tail -n 50",
        "cd app && flutter test | grep -v loading",
        "cargo test |& head",
        "pytest | tee log.txt | tail -n 1",
    ] {
        assert!(!whole_output(command), "{command}");
    }
    for command in [
        "cargo test --locked",
        "cargo test || echo failed",
        "cargo test 2>&1 | tee log.txt",
        "cat list | xargs true; cargo test",
    ] {
        assert!(whole_output(command), "{command}");
    }
}
