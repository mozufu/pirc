# Upgrades

[Deployment guide](README.md)

## pirc 0.11.0: fresh start from 0.10.x or earlier

pirc 0.11.0 does not migrate state from 0.10.x or earlier.

- The Gateway and every Node refuse a database created by an earlier release, with
  a message naming the file. Stop the old services, move each state directory away
  after making a backup, and start 0.11.0 on empty state directories.
- Pair every phone again, log in to subscription backends again and recreate
  workspaces, projects, schedules and pots. Configuration files (`models.json`, a
  Node's `config.json`, role files, skills) are read as before; check them against
  the current guides.
- Old Web pages and apps are refused with `426 client_upgrade_required`; reload the
  page or install the matching app. An app names the release that matches the
  Gateway and links its page.
- Upgrade the Gateway, the chat node, every coding node and every client together:
  only matching versions talk to each other.

Later updates from an installed 0.11.0 keep data through supported forward
migrations ([update plan](../../plans/updates.md#step-3--schema-migrations-from-the-release-on)).
Upgrade notes for older releases are in [historical records](../development/historical-records.md#upgrade-notes-before-0110).

## Upgrade order and the node protocol

The Gateway and every node (the chat node, each coding node, local and remote) must run the same node protocol. The number is `NODE_PROTOCOL_VERSION` in `crates/pirc-protocol/src/lib.rs`; it is 22 in this release. Both executables carry it.

**What happens on a mismatch.** The node connects and sends a `register` message with its protocol. If it differs from the Gateway's, the Gateway closes the link with code `4426` and the reason `node protocol <n> != daemon 22`. For a node that sends no protocol, the reason names protocol 1. The Gateway does not register the node and logs a warning naming the node and both protocols (at most once a minute per node). Until the node is fixed:

- the node is missing from `GET /api/nodes`, and its sessions answer `503 node_offline`;
- the node logs this line, at level 50 (error) the first time and at level 40 (warn) after that, and tries again after a delay that doubles from 6 seconds up to 5 minutes:
  `daemon rejected this node protocol version; upgrade the daemon and node together: node protocol 21 != daemon 22; retrying in 6 s`

Only the Gateway checks the version; the node does not check the Gateway's. No data changes: when the versions match again, the node registers on its next try.

**Order.**

1. Take a [backup](backup-and-recovery.md#taking-a-backup) of the Gateway and of each node. A newer executable migrates its database in place on start (see Downgrade below).
2. Install the new `pirc-gateway` and restart it.
3. Install the new `pirc-node` on every machine, then restart each node (and the chat node). A node that still runs the old executable stays disconnected until then.

Either side may go first, because the check happens when a node connects. Doing the Gateway first leaves the old nodes offline until their turn, so keep that window short. A NixOS flake bump upgrades the co-located Gateway and node together; remote nodes must follow in the same window ([NixOS](nixos.md#upgrading-the-module)).

To see what runs where, read `GET /api/updates`: `gateway.nodeProtocol` is the Gateway's protocol, and each entry of `nodes` shows the `version` that node reported.

**Downgrade.** An older executable does not read a database that a newer one has migrated. It stops at start with an error, and nothing is changed:

- Gateway: `pirc-gateway: <path> has schema version <n>, newer than this gateway's <m>`
- Node: `pirc-node: <path> has schema version <n>, which this node (<m>) does not know`

To go back, stop the Gateway and every node, restore the backups you took before the upgrade, and start the old executables. Run the Gateway and all nodes on the older release, since a mix of releases fails on the node protocol as above. Sessions and settings made after the backup are lost.

## TLS trust update: October 2026

The Rust gateway's outbound HTTPS and the node's `wss://` connection use
Rustls with `rustls-platform-verifier`. On macOS, it delegates certificate
trust evaluation to Security.framework and Apple's current trust policy. On
Linux, it discovers the host CA bundle and WebPKI validates certificate paths
against those roots. Keep the operating system's trust data current as well as
the pirc dependencies.

The October 2026 eMudhra incident led to [RUSTSEC-2026-0382](https://rustsec.org/advisories/RUSTSEC-2026-0382.html),
which covers acceptance of paths through distrusted emSign intermediates, and
[RUSTSEC-2026-0383](https://rustsec.org/advisories/RUSTSEC-2026-0383.html),
which covers the bundled roots that allowed such paths. This update locks the
patched releases `rustls-webpki` 0.103.16 and `webpki-root-certs` 1.0.10. See
the [incident report](https://emudhra.we-have-a-problem.com/) for the CA event.
Build from the updated lockfile (`nix build .#pirc-gateway .#pirc-node` from
the pirc checkout, or use your deployment's equivalent builder), then replace
and restart the gateway and every chat and coding node, including remote nodes;
a reload does not replace the running TLS verifier.

On NixOS, the pirc repository's pinned flake inputs control its build and
development environment, while the running host's Linux CA bundle comes from
the host's NixOS generation. Updating the project flake alone does not refresh
that host bundle; update and verify the host's CA package and trust policy
separately. External tools such as `gh`, `git`, `curl` and Python have their
own TLS implementations and CA bundles; update them separately. Variables such
as `SSL_CERT_FILE` only affect clients that honor them; see the [sandbox `gh`
setup](sandbox-and-browser.md#https-with-a-token). The Android app uses its
separate OkHttp and Android trust path; this Rust dependency update does not
change it.

The offline regression test is
`cargo test --locked -p pirc-providers --test tls_distrust`. It explicitly trusts
the legacy fixture roots and requires the twelve public incident chains,
including AAA cross-signs, to fail with `CertDistrusted` at a fixed time within
their validity periods. A valid local test CA must still pass. On Linux this
also exercises the platform verifier; on macOS and Windows it exercises WebPKI
rather than the native OS trust service. This test does not validate the
deployed host's CA updates or any external command-line tool's trust store.
