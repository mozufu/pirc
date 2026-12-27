# 14 Embedded Tailscale

Status: ready-for-agent

Blocked by: none

The original M12, unchanged and complete; only its place moved (P81). The specification
is in [client.md](../../client.md#embedded-tailscale) (P16). 0.11.0 ships the `standard`
APK only. `v0.11.1` ships both.

## 1. Spike

**Want.** Measure binary size, battery use with the node idle, start-up time from a
push, and the behaviour when the system's Tailscale app is on too.

**Done when.** The numbers are in the comments and the owner has decided to go on.

## 2. The `tailscale` variant

**Want.** A userspace tailnet node on the official Tailscale service inside the app,
with a loopback proxy used by the Dart HTTP client and the Kotlin background client, and
sign-in through Tailscale's page inside the app. Both variants can be installed side by
side; the `standard` one must not link the native library. The node's keys are stored
encrypted with a Keystore key.

**Done when.** CI builds both variants; tests for sign-in, a push that starts the node
with a time limit, sign-out and removed devices. The licences are in the notices.

**Owner checks.** Use inside the owner's tailnet with the system's app off and on.

## Owner checks

- This boundary is reviewed for security before `v0.11.1`.
