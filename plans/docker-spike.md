# Docker spike (M10 step 5a)

Whether the chat node can run with its agent sandbox inside a container, and with
which settings. The owner chooses step 5's Compose file from these numbers
([updates.md](updates.md), step 5a). The harness is in
[deploy/docker/spike/](../deploy/docker/spike/README.md); the workflow
`.github/workflows/docker-spike.yml` runs it on GitHub's Linux runners.

**Status (2026-12-09).** Measured on one host: OrbStack on macOS (Linux
7.0.5 arm64 VM, rootful Docker 29.4, seccomp, no AppArmor), bubblewrap 0.12.0,
Chromium 156. Not yet measured: Linux x86_64 and arm64 on Ubuntu 24.04 (AppArmor,
its user-namespace restriction), rootless Docker, Podman. Those are the workflow's
job; their tables go here when it has run. OrbStack is not a supported Docker host
(a VM, like Docker Desktop): its numbers show what the container settings do, not
what a Linux host allows.

## Method

- `pirc-node` and its test binaries are built on Ubuntu 24.04 and run in a
  Debian trixie image (both pinned by digest), as uid 10001. Per level of
  container settings, the image runs:
  - the Linux sandbox tests: CI's `sandbox-podman` list (`sandbox_native`,
    `sandbox_registry`, `sandbox_persistence`, `agent_process_privacy`,
    `sandbox_linux_uid0`, `_readonly`, `_agent`, `_panel_git`, `_processes`,
    `sandbox_network`) plus `sandbox_linux_ssh_agent` and `sandbox_launch_guard`,
    with `PIRC_PROCESS_SCOPE_REQUIRED=1`. A test that does not find bubblewrap
    prints "skipped" and passes, so skips are counted; the only skips allowed are
    nested podman, no name-service socket and not WSL;
  - `pirc-node chat` against no Gateway: its start-up probe says "agent sandbox
    ready" or "no agent can start", and whether the node is still running after;
  - Chromium's renderer-sandbox probe (M9), under `setpriv --no-new-privs`.
- **Pass mark:** every test passes unchanged, no other skip, the probe says ready.
- The seccomp levels are Docker's default profile (moby/profiles
  `seccomp/v0.3.0`, pinned by SHA-256) with named calls allowed: added as an allow
  rule and taken out of the default's refusing rules. The default allows namespace
  and mount calls only with `CAP_SYS_ADMIN`, which bubblewrap does not have: it
  builds the sandbox as an unprivileged user.
- "Hygiene" is `--read-only`, `--cap-drop ALL`, `--security-opt no-new-privileges`,
  and tmpfs `/tmp` and home. The `narrow` levels include it.
- The result files, with the tests' output, are kept in
  `deploy/docker/spike/results/` (not committed).

## Results on OrbStack (arm64, rootful Docker)

| Level                                  | Sandbox tests (12) | Chat node probe | Chromium |
| -------------------------------------- | ------------------ | --------------- | -------- |
| Docker defaults                        | 9 fail, 1 skip     | refused         | fail     |
| Hygiene only                           | 9 fail, 1 skip     | refused         | fail     |
| `seccomp=unconfined`                   | 10 fail            | refused         | pass     |
| `systempaths=unconfined` (unmask)      | 9 fail, 1 skip     | refused         | fail     |
| `seccomp=unconfined` + unmask          | pass               | ready           | pass     |
| **narrow**: hygiene + unmask + 6 calls | pass               | ready           | pass     |
| narrow with `/proc` masked             | 10 fail            | refused         | pass     |

The two tests that pass at every level (`agent_process_privacy`,
`sandbox_launch_guard`) do not use bubblewrap. The skip is `sandbox_linux_uid0`'s
namespace cases, which skip when no user namespace can be made. In every failing
level all 39 failures in the logs are the sandbox refusing to start ("bubblewrap
cannot sandbox", `runner_unavailable`, a status that is not active), not a test
finding a leak.

Removing one call at a time from a candidate of 16 (all that the default keeps
for `CAP_SYS_ADMIN`, and `chroot`; the candidate itself passes everything):

- without `clone` (with namespace flags), `unshare`, `mount`, `umount2` or
  `pivot_root`, every bubblewrap test fails or skips and the node refuses;
- Chromium fails without `chroot` (its zygote; the default allows it only with
  `CAP_SYS_CHROOT`), `clone` or `unshare`;
- without any of the other ten (`clone3`, `setns`, `sethostname`, `setdomainname`,
  `fsopen`, `fsconfig`, `fsmount`, `move_mount`, `open_tree`, `mount_setattr`)
  everything still passes. `clone3` stays refused in the narrow profile (the
  default answers it with ENOSYS, and callers fall back to `clone`).

## What the unmasked `/proc` opens

Measured with the narrow settings, by a one-byte read and an open for writing
that writes nothing (the open is what AppArmor checks). "Masked" is the engine's `/dev/null` or empty tmpfs over the path.

| Path                                                           | masked `/proc`        | unmasked, uid 10001 | unmasked, uid 0 (no capabilities) |
| -------------------------------------------------------------- | --------------------- | ------------------- | --------------------------------- |
| `/proc/keys`                                                   | masked                | readable            | readable                          |
| `/proc/timer_list`                                             | masked                | not readable        | readable                          |
| `/sys/firmware`                                                | masked                | readable            | readable                          |
| `/proc/sys/kernel/core_pattern`, `/proc/sys/kernel/modprobe`   | read-only             | read-only           | **writable**                      |
| `/proc/sys/vm/drop_caches`, `/proc/sysrq-trigger`              | not writable          | not writable        | **writable**                      |
| `/proc/kcore`, `/proc/sched_debug`, `/proc/acpi`, `/proc/scsi` | absent on this kernel | absent              | absent                            |

As root, even without capabilities, the container could open the host's
`core_pattern` and `modprobe` for writing (no write was tried): a known way out of
a container. The kernel gives root the owner's permission on `/proc/sys`; this
holds on rootful engines, where root in the container is root on the host. As uid 10001 nothing there is
writable. So the unmasked `/proc` is only acceptable with a non-root user that
cannot become root (`no-new-privileges`, no setuid helper), or with an AppArmor
profile that keeps Docker's `/proc` write denials (`apparmor-pirc-bwrap` keeps
them by its rules, to be measured by the workflow; `apparmor=unconfined` does
not). Docker's CLI and Compose have no narrower switch
than unmasking all (Podman has `unmask=/proc/*`).

## Findings

- **The sandbox can run in a container** with the same tests passing unchanged:
  no `--privileged`, no added capability (all dropped), a non-root user,
  `no-new-privileges`, a read-only root file system.
- **It needs two settings** beyond Docker's defaults, both measured as necessary:
  1. a seccomp profile: Docker's default plus `clone`, `unshare`, `mount`,
     `umount2`, `pivot_root`, and `chroot` for Chromium. This lets any process
     in the container create user namespaces and mounts: the kernel code that
     Docker's default keeps out of reach. It is the same surface a native Linux
     host opens for the sandbox (unprivileged user namespaces), now open to
     everything in the container too.
  2. an unmasked `/proc`, with the conditions above.
- **It failed closed on this host.** Without the settings the node kept running,
  said why, and its probe refused agents: with Docker's seccomp, "No permissions
  to create a new namespace"; with a masked `/proc`, "Can't mount proc on /proc".
  Before every agent, terminal or command start the node consults its probe
  and answers 503 while the sandbox is unavailable
  (`crates/pirc-node/src/sandbox/linux.rs:458`); a failed probe is tried again
  after 30 s.
  Ubuntu's AppArmor and userns restriction are still to be seen.
- **Chromium's renderer sandbox** starts with `chroot`, `clone` and `unshare`
  allowed; it does not need the unmasked `/proc`.
- **AppArmor:** Docker's default profile refuses every mount, so the narrow
  settings run with `apparmor-pirc-bwrap` (Docker's default plus `mount`,
  `pivot_root` and `userns`) or unconfined. Not measured on this host.
- **The updater path works on rootful Docker:** the Compose CLI
  (`docker:29-cli`) in a container with the socket recreated one service from a
  changed image-digest file, left the other's container alone, and went back from
  the previous file (`compose-check.sh`, output in `results/compose-docker.txt`).

## Still to measure (the workflow)

- Ubuntu 24.04 on x86_64 and arm64: rootful Docker with the userns restriction
  on (as installed) and off, with `apparmor-pirc-bwrap`; rootless Docker; Podman
  rootless and rootful; the Compose path on rootless Docker.

## The choice (owner)

- **A. The chat node joins the Compose file** with the narrow settings: the
  seccomp profile above, the unmasked `/proc`, a fixed non-root user with
  `no-new-privileges`, and `apparmor-pirc-bwrap` where the host has AppArmor,
  if the workflow confirms them on the Linux hosts.
- **B. The Compose file holds only the Gateway**, and the docs say to run the chat
  node natively.
