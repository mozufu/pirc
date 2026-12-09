# Docker spike (M10 step 5a)

Whether the chat node can run with its agent sandbox inside a container, and with
which settings. The owner chooses step 5's Compose file from these numbers
([updates.md](updates.md), step 5a). The harness is in
[deploy/docker/spike/](../deploy/docker/spike/README.md); the workflow
`.github/workflows/docker-spike.yml` runs it on GitHub's Linux runners.

**Status (2026-12-09).** Measured on OrbStack on macOS (Linux 7.0.5 arm64 VM,
rootful Docker 29.4, seccomp, no AppArmor) and, by the workflow (runs 48138738483
and 48282678189), on GitHub's Ubuntu 24.04 runners: x86_64 (Linux 7.0.0-1018-aws)
and arm64 (7.0.0-1020-azure), rootful Docker with AppArmor, rootless Docker, and
Podman rootful and rootless. Bubblewrap 0.12.0 and Chromium 156 everywhere. Both
Linux architectures gave the same results in every row, and every level that ran
in both runs gave the same results. OrbStack is not a supported Docker host (a VM,
like Docker Desktop): its numbers show what the container settings do, not what a
Linux host allows.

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

## Results on Ubuntu 24.04 (x86_64 and arm64)

Ubuntu 24.04 as installed sets `kernel.apparmor_restrict_unprivileged_userns=1`:
a process without its own AppArmor profile that makes a user namespace loses its
capabilities in it, so bubblewrap cannot set up the sandbox. "Restricted" is that
setting, "unrestricted" is the workflow turning it off. Counts are test binaries
out of 12, as above.

| Engine, host setting  | Level                       | AppArmor   | Sandbox tests  | Probe   | Chromium |
| --------------------- | --------------------------- | ---------- | -------------- | ------- | -------- |
| Docker, restricted    | defaults, hygiene, unmask   | default    | 9 fail, 1 skip | refused | fail     |
| Docker, restricted    | `seccomp=unconfined`        | default    | 10 fail        | refused | pass     |
| Docker, restricted    | open (all three unconfined) | unconfined | 9 fail, 1 skip | refused | fail     |
| Docker, restricted    | narrow                      | unconfined | 9 fail, 1 skip | refused | fail     |
| Docker, restricted    | **narrow**                  | pirc-bwrap | pass           | ready   | pass     |
| Docker, restricted    | narrow with `/proc` masked  | pirc-bwrap | 10 fail        | refused | pass     |
| Docker, unrestricted  | defaults, unmask            | default    | 9 fail, 1 skip | refused | fail     |
| Docker, unrestricted  | `seccomp=unconfined`        | default    | 10 fail        | refused | pass     |
| Docker, unrestricted  | open; narrow                | unconfined | pass           | ready   | pass     |
| Docker, unrestricted  | narrow                      | pirc-bwrap | pass           | ready   | pass     |
| Podman rootful, both  | defaults                    | default    | 10 fail        | refused | pass     |
| Podman rootful        | open, restricted            | unconfined | 9 fail, 1 skip | refused | fail     |
| Podman rootful        | open, unrestricted          | unconfined | pass           | ready   | pass     |
| Podman rootless, both | defaults                    | none       | 10 fail        | refused | pass     |
| Podman rootless, both | open                        | none       | pass           | ready   | pass     |
| Podman rootful        | narrow, restricted          | unconfined | 9 fail, 1 skip | refused | fail     |
| Podman rootful        | narrow, unrestricted        | unconfined | pass           | ready   | pass     |
| Podman rootless, both | **narrow**                  | none       | pass           | ready   | pass     |
| Docker rootless, unr. | defaults                    | none       | 9 fail, 1 skip | refused | fail     |
| Docker rootless, unr. | **narrow**; open            | none       | pass           | ready   | pass     |

- With the restriction on, only `apparmor-pirc-bwrap` lets the sandbox start:
  its `userns,` rule gives the container's processes the right to use a user
  namespace. Unconfined, the refusal is "loopback: Failed RTM_NEWADDR: Operation
  not permitted", even with seccomp unconfined.
- Podman's default seccomp profile already allows the namespace calls, so its
  defaults fail one step later ("Can't mount proc on /proc", the masked `/proc`).
  Rootless Podman passes with the restriction on: its user namespace comes from
  Podman, which has its own AppArmor profile on Ubuntu.
- Rootful Podman with the restriction on refuses like rootful Docker unconfined.
  `apparmor-pirc-bwrap` was not tried under Podman.
- Rootless Docker needs user namespaces for itself, so it was measured only with
  the restriction off (Docker's documented alternative is an AppArmor profile for
  `rootlesskit`). Its daemon ran with the `cgroupfs` cgroup driver: the runner has
  no systemd user session. Its defaults refuse with "No permissions to create a
  new namespace" (Docker's seccomp), as rootful Docker does.
- The Compose check passed on rootful and rootless Docker on both architectures.
- The node kept running in every level, and said why it refused.

## What the unmasked `/proc` opens

Measured with the narrow settings, by a one-byte read and an open for writing
that writes nothing (the open is what AppArmor checks). "Masked" is the engine's `/dev/null` or empty tmpfs over the path.
OrbStack:

| Path                                                           | masked `/proc`        | unmasked, uid 10001 | unmasked, uid 0 (no capabilities) |
| -------------------------------------------------------------- | --------------------- | ------------------- | --------------------------------- |
| `/proc/keys`                                                   | masked                | readable            | readable                          |
| `/proc/timer_list`                                             | masked                | not readable        | readable                          |
| `/sys/firmware`                                                | masked                | readable            | readable                          |
| `/proc/sys/kernel/core_pattern`, `/proc/sys/kernel/modprobe`   | read-only             | read-only           | **writable**                      |
| `/proc/sys/vm/drop_caches`, `/proc/sysrq-trigger`              | not writable          | not writable        | **writable**                      |
| `/proc/kcore`, `/proc/sched_debug`, `/proc/acpi`, `/proc/scsi` | absent on this kernel | absent              | absent                            |

Ubuntu 24.04, rootful Docker, both architectures, the restriction on or off
(the same): with `/proc` masked nothing in the list is writable, as above. With it
unmasked:

| Path                                                         | uid 10001    | uid 0, unconfined | uid 0, pirc-bwrap |
| ------------------------------------------------------------ | ------------ | ----------------- | ----------------- |
| `/proc/keys`, `/proc/acpi`, `/proc/scsi`, `/sys/firmware`    | readable     | readable          | readable          |
| `/proc/timer_list`                                           | not readable | readable          | readable          |
| `/proc/kcore`                                                | not readable | not readable      | not readable      |
| `/proc/sys/kernel/core_pattern`, `/proc/sys/kernel/modprobe` | read-only    | **writable**      | read-only         |
| `/proc/sys/vm/drop_caches`, `/proc/sysrq-trigger`            | not writable | **writable**      | not writable      |

Podman rootful (unconfined; the restriction on or off) gave the same as Docker
unconfined. On the rootless engines (Docker and Podman, the restriction on or off)
root in the container is an ordinary user on the host: under the narrow settings
it could open none of these for writing, and could not read `/proc/timer_list`;
the rest is as for uid 10001. As uid 10001 nothing in the list was writable on any
engine.

As root, even without capabilities, a rootful container could open the host's
`core_pattern` and `modprobe` for writing (no write was tried): a known way out of
a container. The kernel gives root the owner's permission on `/proc/sys`; this
holds on rootful engines, where root in the container is root on the host. As uid
10001 nothing there is writable. `apparmor-pirc-bwrap` keeps Docker's `/proc`
write denials: under it root could open none of them for writing.
`apparmor=unconfined` does not. So the unmasked `/proc` is only acceptable with a
non-root user that cannot become root (`no-new-privileges`, no setuid helper),
and on AppArmor hosts with `apparmor-pirc-bwrap` as a second wall. Docker's CLI
and Compose have no narrower switch than unmasking all (Podman has
`unmask=/proc/*`).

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
- **It failed closed on every host.** Without the settings the node kept running,
  said why, and its probe refused agents: with Docker's seccomp, "No permissions
  to create a new namespace"; with a masked `/proc`, "Can't mount proc on /proc".
  Before every agent, terminal or command start the node consults its probe
  and answers 503 while the sandbox is unavailable
  (`crates/pirc-node/src/sandbox/linux.rs:458`); a failed probe is tried again
  after 30 s.
- **Chromium's renderer sandbox** starts with `chroot`, `clone` and `unshare`
  allowed; it does not need the unmasked `/proc`.
- **AppArmor:** Docker's default profile refuses every mount. On Ubuntu 24.04 as
  installed the narrow settings work only with `apparmor-pirc-bwrap` (Docker's
  default plus `mount`, `pivot_root` and `userns`), which the host owner must load
  with `apparmor_parser` before the container starts; unconfined works only
  where the user-namespace restriction is off. The profile also keeps root's
  `/proc` writes denied.
- **The narrow settings pass on every Linux engine measured,** given what each
  host needs: rootful Docker with `apparmor-pirc-bwrap` (or the restriction off),
  rootless Podman as installed, rootful Podman with the restriction off, rootless
  Docker (which needs the restriction off, or its own profile, for itself).
- **The updater path works on rootful and rootless Docker** (OrbStack, Ubuntu
  x86_64 and arm64): the Compose CLI
  (`docker:29-cli`) in a container with the socket recreated one service from a
  changed image-digest file, left the other's container alone, and went back from
  the previous file (`compose-check.sh`, output in `results/compose-docker*.txt`).

## Not measured

- `apparmor-pirc-bwrap` under rootful Podman, and rootless Docker with the
  restriction on (with an AppArmor profile for `rootlesskit`).
- Podman's Compose path (`podman compose` or `podman-compose`), and Podman's
  narrower `unmask=/proc/*` style options.
- Hosts other than Ubuntu 24.04 and OrbStack (Fedora with SELinux, Debian,
  Docker Desktop on Windows and macOS).

## The choice (owner)

**Chosen 2026-12-09: A (P55).**

- **A. The chat node joins the Compose file** with the narrow settings: the
  seccomp profile above, the unmasked `/proc`, a fixed non-root user with
  `no-new-privileges`, and `apparmor-pirc-bwrap` where the host has AppArmor
  (required on Ubuntu 24.04 as installed, so the install has a host step that
  loads it). Measured as passing on Linux x86_64 and arm64 with rootful and
  rootless Docker and rootless Podman, and on rootful Podman with the restriction
  off.
- **B. The Compose file holds only the Gateway**, and the docs say to run the chat
  node natively.
