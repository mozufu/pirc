# First-send acceptance

First-send is the only way to create a session. No live client acceptance fixture
exists today: the Flutter app's Dart and Kotlin suites, the conformance tests
against real Gateway, Node and Agent executables, and the owner's device
acceptance are separate evidence.

## Retired Web client fixture

The live Web acceptance (the Svelte client's `FirstSend`, HTTP transport and
IndexedDB against isolated real executables) was retired when `apps/web` was
deleted on 2026-12-10. Its helper scripts, conformance test and instructions
remain in the last commit that had them, described in
[historical records](historical-records.md#removed-svelte-web-client). The
Flutter Web build is not covered by an equivalent fixture yet.

## Retired native JVM fixtures

The paired-native JVM acceptance and the Web/native takeover, lost-reply and
offline-Node cases were retired with the old Android client at the M8 cutover.
Their old helper, native conformance test and instructions remain in the
pre-cutover commit described in
[historical records](historical-records.md#old-android-client-m8-cutover). No live
native-client acceptance fixture replaces them yet; the Flutter app's Dart and
Kotlin suites and the owner's device acceptance are separate evidence.

## Capability changes, connection replacement and authority races

Gateway unit coverage exercises accepted and ready inputs against a missing
capability route, unknown capability version, missing Stop/receipt support and
reduced upload limits. It also revokes the paired device, removes the workspace
or loses control while a probe is pending. Allocation/admission cannot proceed,
and the original operation/input/files remain available to authorized recovery.
A replaced connection cannot receive requests based on its predecessor's proof;
a replacement detected before reservation creates no command or retry record.
Retry requires the full workflow as well as retry support. Blank release after
confirmed Stop does not apply old attachment limits or promote original bytes.

```sh
cargo build --locked -p pirc-gateway -p pirc-node
cargo test --locked -p pirc-gateway --bin pirc-gateway
INSTA_UPDATE=no PIRC_CONFORMANCE_BIN_DIR="$PWD/target/debug" \
  cargo test --locked -p pirc-conformance --test conversation_admission \
  --test conversation_submission --test conversation_stop \
  --test conversation_gateway_retry --test node_link
```

Run from the repository root with Cargo's default target directory. The
conversation tests exercise admission, restart, Stop and retry. The unit
responders simulate capability and connection changes. The normal Node
protocol test uses real Gateway sockets; it does not run an old Node executable.
Keep this evidence separate from historical-binary rolling upgrades,
the full permission matrix and actual Android OS/device acceptance.

## Cleanup and remaining gates

Conformance tests stop their processes and remove their private state. The
commands above use the workspace's shared build output; keep it for later runs.
Keep this proof separate from the remaining permission/device-race, Stop/delete, actual-device,
migration/rollback and activation gates recorded in
[the architecture plan](historical-records.md#retired-plans-2026-11-24).
