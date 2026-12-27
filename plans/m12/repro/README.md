# Tests that show a defect

Each patch adds tests that fail (or print the measured numbers) because of a defect named
in a ticket. They apply to `327fdb9fb`. Checked there on 2026-12-27: on macOS unless the
table says Linux.

1. `git apply plans/m12/repro/<name>.patch`
2. Run the command from the folder in the table. For `cargo` build the programs first
   (`cargo build --locked -p pirc-gateway -p pirc-node`) and set
   `PIRC_CONFORMANCE_BIN_DIR=$PWD/target/debug`.
3. Fix the defect, keep the tests that describe the wanted behaviour, and name and place
   them like their neighbours. A measurement becomes a test with a limit. Tests whose
   names start with `control_` show that the test's surroundings work.

Apply one patch at a time. `recovery-panel-continue` and `delete-with-recovery-copy` add to
the same file, and so do `memory-unstarted-conversation` and `ledger-read-back`. When a
patch no longer applies because the code changed, carry its test over by hand.

| Patch                            | Folder                                             | Command                                                                                                                         | Shows                                                         |
| -------------------------------- | -------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------- |
| `web-push-replace`               | `apps/app`                                         | `flutter test test/web_push_replace_test.dart`                                                                                  | Turning Web Push on again removes the entry it just made      |
| `web-push-overlap`               | `apps/app`                                         | `flutter test test/web_push_overlap_test.dart --name 'Retry pressed'`                                                           | A retry overlaps the first attempt                            |
| `orderly-node-stop`              | root                                               | `cargo test --locked -p pirc-conformance --test orderly_node_stop -- --test-threads=3`                                          | A Node that stops in order reports the wrong end of a run     |
| `attachment-without-pirc-folder` | root, Linux, bubblewrap                            | `cargo test --locked -p pirc-conformance --test later_attachment`                                                               | The first attachment of a running conversation cannot be read |
| `answer-ends-the-wait`           | root                                               | `cargo test --locked -p pirc-conformance --test answered_question -- --include-ignored --test-threads=3`                        | An answered question still holds its schedule or pot          |
| `pot-question-visible`           | root                                               | `cargo test --locked -p pirc-conformance --test pot_question`                                                                   | A pot's question is not shown                                 |
| `question-expiry`                | root                                               | `cargo test --locked -p pirc-conformance --test question_expiry -- --include-ignored --test-threads=3`                          | An expired question goes on waiting                           |
| `snapshot-event-gap`             | root                                               | `cargo test --locked -p pirc-conformance --test snapshot_event_gap -- --test-threads=1`                                         | An event between snapshot and stream is lost                  |
| `folded-code-copy`               | `packages/pirc_render`                             | `flutter test test/folded_code_test.dart`                                                                                       | Copy in a folded message takes part of the code               |
| `management-claim`               | `apps/app`                                         | `flutter test test/management_access_test.dart`                                                                                 | An approval is not picked up                                  |
| `duplicate-item-ids`             | root                                               | `cargo test --locked -p pirc-providers --test switch_to_openai`                                                                 | Item IDs repeat after a change of provider                    |
| `terminal-cut`                   | `apps/app`                                         | `flutter test test/terminal_cut_test.dart`                                                                                      | A cut terminal connection                                     |
| `early-reconnect`                | `apps/app`                                         | `flutter test test/early_retry_test.dart`                                                                                       | The app waits although the network is back                    |
| `second-tab-control`             | `apps/app`                                         | `flutter test test/second_tab_test.dart test/second_tab_terminal_test.dart test/second_tab_lost_reply_test.dart`                | Two clients and the control of one conversation               |
| `delete-pot-host-away`           | root                                               | `cargo test --locked -p pirc-conformance --test delete_pot_host_away -- --test-threads=2`                                       | Deleting a pot while its host is away                         |
| `mixed-case-checkpoint`          | root, file system that tells upper from lower case | `cargo test --locked -p pirc-node --test mixed_case_directory`                                                                  | Checkpoints and names that differ in case                     |
| `recovery-panel-continue`        | root, Linux, bubblewrap, `flutter` in the path     | `PIRC_CHECKPOINT_NATIVE_REQUIRED=1 RECOVERY_APP=$PWD/apps/app cargo test --locked -p pirc-conformance --test checkpoints panel` | The panel cannot finish a recovery                            |
| `delete-with-recovery-copy`      | root, Linux, bubblewrap                            | `PIRC_CHECKPOINT_NATIVE_REQUIRED=1 cargo test --locked -p pirc-conformance --test checkpoints recovery`                         | A conversation with a recovery copy cannot be deleted         |
| `budget-increase`                | root                                               | `python3 crates/pirc-conformance/tests/pot_budget_driver.py --bin-dir target/debug --repeat 2 approve`                          | An approved increase does not help                            |
| `memory-unstarted-conversation`  | root                                               | `cargo test --locked -p pirc-node --lib -- workspace_memory::tests::learning_goes_on_beside`                                    | Memory stops learning                                         |
| `append-read-back`               | root, Linux                                        | `cargo test --locked -p pirc-node --test session_append -- --test-threads=1 --nocapture`                                        | Bytes read for each appended record                           |
| `ledger-read-back`               | root, Linux                                        | `cargo test --locked -p pirc-node --lib workspace_memory::tests::ledger_cost:: -- --test-threads=1 --nocapture`                 | Bytes read for each memory operation                          |
| `pot-list-statements`            | root                                               | `cargo test --locked -p pirc-gateway --bin pirc-gateway pots::tests::list_cost:: -- --test-threads=1 --nocapture`               | Statements for one list of pots                               |

`mixed-case-checkpoint` did not fail on the owner's Mac, whose file system ignores case.
The five patches marked Linux were run on Linux on an earlier
commit (`b2ec2653`), not again on `327fdb9fb`.
