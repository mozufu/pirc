# Security policy

## Reporting a vulnerability

Report security problems privately through GitHub:
[Report a vulnerability](https://github.com/iceice666/pirc/security/advisories/new).
Do not open a public issue, discussion or pull request for a security problem.

Include what you found, the version or commit, how to reproduce it, and what an
attacker gains. Use synthetic data only; do not send real credentials, private
repositories or other people's data.

This is a one-person project. You get an answer when the report has been read,
usually within a week. A fix is released as soon as it is ready. A published
GitHub security advisory credits you, unless you ask not to be named.

## Supported versions

Only the latest release gets security fixes. Older releases do not get backports.

The release index planned for pirc 0.11.0 (milestone M10) will list the
supported versions and every published advisory. This section will link to it
when it exists.

## In scope

- The Gateway, the Node, the agent and their sandbox (Seatbelt on macOS,
  bubblewrap on Linux) and network proxy.
- Authentication, pairing, device and session tokens, and management grants.
- Pots: their permissions, approvals, trust levels and what an agent can be led
  to do by content it reads (prompt injection that crosses a boundary pirc
  enforces).
- The Flutter client (Android and Web) and how it renders agent content.
- Release archives, the Nix packages and the NixOS module.

## Out of scope

- Behavior documented as an accepted trade-off in
  [Security decisions](docs/architecture/security-decisions.md), such as the
  single-person trust boundary, panel terminals and approved `unsandboxed_bash`.
- A model following injected text where no pirc boundary is crossed. pirc
  assumes a model can be misled; a report is in scope when the backend lets the
  misled model do something it should refuse.
- Attacks that need control of the host, the owner's accounts or the GitHub
  repository.
- Problems in third-party services or model providers themselves.
- Denial of service through resource use by an authenticated owner.
