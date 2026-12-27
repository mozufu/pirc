# 26 Lasting permissions for a device

Status: ready-for-agent

Blocked by: [m12 28](../../m12/issues/28-provider-sign-in-and-grants.md)

Decision: P99 (changes P48 for these two permissions and
`docs/architecture/native-management.md`, which this ticket rewrites). One additive
schema step.

## 1. A phone must be approved again every 15 minutes

**Now.** A grant lives 15 minutes in memory.

**Want.** In the browser, Settings → Devices shows two switches for each device: "Manage
models and sign-ins" (管理模型與登入) and "Manage other devices" (管理其他裝置). They can only be
turned on in a signed-in browser and off anywhere. Unpairing removes them. Updates and
exports still ask each time. Without them the present approval stays.

**Done when.** Gateway tests: a device cannot turn on its own, off works at once on open
connections, unpairing, a restart keeps them. The device list shows them and Activity
records each change.

## Owner checks

- This boundary is part of the review before the release (M14).
