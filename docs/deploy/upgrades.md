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
migrations ([update plan](../../plans/updates.md#step-3--schema-migrations-from-the-release-on-done-2026-12-09)).
Upgrade notes for older releases are in [historical records](../development/historical-records.md#upgrade-notes-before-0110).

## Native installs: the updater

On a native install (a release archive run by systemd or launchd), `pirc-updater`
updates the Gateway, the chat node and nodes on the same host to a release it checks
on GitHub itself. An update waits 48 hours after the release was published, or 24
when it fixes a security advisory for the Gateway, the chat node or coding nodes,
whether or not one is connected; a fix for the Android or macOS app alone waits 48
hours. **Update now** installs a release sooner. The updater ships in every archive
as `bin/pirc-updater`. Without it, update by hand as in the next section. Nix and
NixOS installs are updated by Nix, not by the updater.

**Layout.** The updater needs the archive unpacked as `<root>/releases/<version>/`
with a link `<root>/current` to it, and every unit or LaunchAgent must start its
executable from `<root>/current/bin/`. The updater itself starts from a link of its
own, `<root>/updater`, which `install` makes. An update unpacks the new release beside the
old one, backs up the state, moves `current` to it and restarts the services, the
Gateway first. If a service does not keep running for the settle time (30 seconds),
`current` goes back and the state is restored. The two newest releases, and the one
before the last update, are kept.

**Two modes.**

- **Same-user mode** (Linux user units, macOS LaunchAgents). The updater runs as
  the user who runs pirc. It gives the drain, the backup and the rollback, but no
  separation: a pirc process can rewrite its own executables, as it can without an
  updater. This is the only mode on macOS.
- **System mode** (Linux system units; recommended for an always-on server). The
  updater runs as the `pirc-updater` account, which owns `<root>`; the services run
  as `pirc` and can only read their executables. The services keep their state
  private to `pirc` (directories `0700`, files `0600`, whatever a unit's `UMask`
  says), so the updater never reads it: the one that owns the state backs it up and
  restores it. `install` writes a one-shot unit, `pirc-updater-state.service`, that
  runs `pirc-updater native state-job` as `pirc`, and the updater restarts it for the
  backup and for a restore. The snapshots are kept in `/var/lib/pirc-snapshots` (mode
  `0700`, owned by `pirc`), so no account but `pirc` (and root) can read what they
  hold, secrets included; the updater is told only whether the job succeeded, and why
  not. The control socket `/run/pirc-updater/control.sock` (mode `0660`) lets in only
  the `pirc` group. A polkit rule lets `pirc-updater` start, stop and restart the
  registered units and restart `pirc-updater-state.service`, and nothing else. Each
  service unit must have `User=pirc`; its `UMask` does not matter to the updater.
  Snapshots are therefore as safe as the state itself: a process running as `pirc`
  could change them, as it can change its state.

**From 0.11.0-dev.2 in system mode.** Make this upgrade by hand. The old
updater expects group access to state; changing the unit's `UMask` does
not give it access to private files. With no plan in progress, stop the
updater and services, and [back up](backup-and-recovery.md#taking-a-backup)
each state directory as its owner. Unpack the verified release beside the
old one. As `pirc-updater`, point **both** `current` and `updater` at the new release:
`install` preserves an existing updater link. As root, repeat the service
registrations below with `--mode system`, keeping the
original names and state paths, using [a copy of the new updater outside
`<root>`](#running-install-as-root). Check the new state unit and polkit rule,
reload systemd, start the updater as directed by `install`, then start the
Gateway and nodes. Check their versions in About and updates.

**Register each service once.** Same-user mode, as that user:

```sh
<root>/current/bin/pirc-updater install --mode user --root <root> \
  --service gateway --name pirc-gateway.service --state <the Gateway's PIRC_STATE_DIR>
<root>/current/bin/pirc-updater install --mode user --root <root> \
  --service chat --name pirc-chat.service --state <the chat node's PIRC_STATE_DIR>
```

On macOS `--name` is the LaunchAgent's label, and the plist must be in
`~/Library/LaunchAgents/<label>.plist` and loaded
(`launchctl bootstrap gui/$(id -u) <plist>`) before `install` runs, because `install`
asks launchd about the label. An agent loaded before its executable existed is not
started again by itself once `install` has unpacked the release: start each one with
`launchctl kickstart gui/$(id -u)/<label>`. Register a coding node on the Gateway's
host with `--service node --state <its PIRC_STATE_DIR>`: in same-user mode its state
is then backed up and restored with the Gateway's. Registered without `--state`, and
always in system mode, the node is restarted but not backed up, and a rollback does
not restore it; the updates page names it. A release that changes the node's database
is refused for such a node (`422 update_refused`, naming it), because a rollback could
not bring the node back. In same-user mode, run `install` for it again with `--state`
and prepare the update again. In system mode, update that install by hand
([Updating a system-mode install by hand](#updating-a-system-mode-install-by-hand)). For system mode, create the
accounts first, then run the same commands as root with `--mode system`, using a
copy of the updater outside `<root>` ([below](#running-install-as-root)):

```sh
useradd --system --user-group --home-dir /var/lib/pirc --shell /usr/sbin/nologin pirc
useradd --system --user-group --home-dir /var/lib/pirc-updater --shell /usr/sbin/nologin pirc-updater
```

#### Running install as root

In system mode `<root>` belongs to `pirc-updater`, so root does not run a program from
it. Unpack the release archive you downloaded and verified into a directory only root
writes, and run `install` and `uninstall` from there with the same `--root`:

```sh
mkdir -m 700 /root/pirc-install
tar -xzf pirc-v<version>-<target>.tar.gz -C /root/pirc-install
/root/pirc-install/pirc-v<version>-<target>/bin/pirc-updater install --mode system \
  --root <root> --service gateway --name pirc-gateway.service --state <the Gateway's PIRC_STATE_DIR>
```

To start a new install from an archive, add `--archive
pirc-v<version>-<target>.tar.gz` to the first `install`: it unpacks the archive
into `releases/` and makes the `current` link. `install` checks that the unit
starts from `<root>/current/bin/` and that the service manager knows it, records
the registration in the updater's own state directory (`~/.local/state/pirc-updater`,
`~/Library/Application Support/pirc-updater` on macOS, `/var/lib/pirc-updater` in
system mode), and writes the updater's own unit or LaunchAgent (and in system mode
the state job's unit and the polkit rule). It starts nothing: it prints the command that starts the updater.
`pirc-updater uninstall` removes the units, the rule and the registration; the
releases, the journal and the snapshots stay (in system mode they are in
`/var/lib/pirc-snapshots`). The Gateway and the chat node must
both be registered for an update, because both are backed up.

**Other nodes.** The updater on the Gateway host coordinates; a node on another host is
updated in the same plan by the updater on that host, its participant (0.11.0). On the
node host, register the node with its state directory (the backup copies it) and start
the updater, which then runs `pirc-updater native participate` in place of a control
socket:

```sh
<root>/current/bin/pirc-updater install --mode user --root <root> \
  --service node --name pirc-node.service --state <the node's PIRC_STATE_DIR>
```

The participant checks the release against GitHub itself, downloads the archive for
its own platform, backs up the node's state, switches its release when the plan says
so, and reports when the node is registered with the new Gateway. It reaches the
Gateway through the node's owner-only participant socket
(`<state>/participant.sock`, [Node](node.md#state)), so no port is opened. A node
whose host updater is not running when a plan starts does not hold the plan back unless
the release changes the node protocol or a node's database: it is updated when its
updater returns. The catch-up window ends **14 days after commit on the
Gateway host**, not after approval or the node's last contact. The participant
receives that deadline as `until`. After it the step is `lapsed`: update the
host by hand or include it in the next approved plan. A node without a participant (a host with
no updater, or before 0.11.0) still blocks a release that changes the node protocol or a
node's database: update it by hand together with the Gateway (next section). Same-user
mode only for now: a node host in system mode is updated by hand. A node host
whose release is newer than the Gateway's and older than the target cannot take part
either: preparing or approving such an update is refused and names it.

**During a plan.** Starting at `draining`, the Gateway refuses new runs
(`409 update_draining`). Reading and Stop still work. You can cancel before
the swap starts, including during backup. The app holds a refused reply in
the composer for one retry after the update unless you edit or cancel it.
Send the first message of a new work again yourself. A plan does not start while a node host it needs is not
connected. After a rollback, a node host that has not confirmed it went back takes no
work until it does; the updates page names each host and its state.
Before the download, the backup and a restore the updater checks for room on the disk
and says how much is missing. A restore that ran out of space is tried again every
five minutes.

**If the drain stays.** Check the updater's status and logs on the Gateway
host. Restore the updater service and check that the Gateway can reach its
configured control socket. A Gateway restart keeps the fence while the
updater is unreachable or its plan cannot be read. Cancel a plan still
draining if necessary. Once the swap starts, let the updater finish or
roll back; resolve a reported recovery problem first. The Gateway lifts
the fence when it sees the plan has ended. Only if the updater has been
retired and you have verified that no update or restore is in progress,
remove `PIRC_UPDATER_SOCKET` from the Gateway configuration and restart the
Gateway to clear a leftover fence. Do not edit the database.

#### Updating a system-mode install by hand

Stop the updater, the nodes, the chat node and the Gateway, and copy every state
directory. As `pirc-updater`, unpack the new archive, move its top folder to
`<root>/releases/<version>` and point `current` at it. Then
start the Gateway, the chat node, the nodes and the updater, and check the versions in
About and updates. To go back, point `current` at the old release and put the copied
state directories back before starting anything.

**The updater itself.** A plan never replaces the updater. Once a plan is done, a
same-user updater starts a job outside its own service (a transient systemd unit, or
a process its LaunchAgent leaves running) from the new release's binary. The job
reads the registration and the journal, points `<root>/updater` at the new release,
restarts the updater and keeps it if it answers on its socket within 60 seconds;
otherwise the previous updater runs again.

In system mode the polkit rule lets the updater restart only the pirc services. The
updater checks that the new release's updater runs, points `<root>/updater` at it
under the install lock and logs the one command that is left. The administrator only
restarts the service:

```sh
sudo systemctl restart pirc-updater.service
```

The release it left stays unpacked. To put the previous updater back, run the move
as `pirc-updater`, naming both versions as the log line gives them, and restart the
service again:

```sh
sudo -u pirc-updater <root>/releases/<new version>/bin/pirc-updater \
  native update-updater --system --to <previous version>
sudo systemctl restart pirc-updater.service
```

An updater that was put back is not moved forward again for that release. If the
updater logged no such line, as one older than this release does, run the same first
command with `--to <new version>`, then restart the service.

**Update.** Set `PIRC_UPDATER_SOCKET` for the Gateway to the socket the updater
unit names (`$XDG_RUNTIME_DIR/pirc-updater/control.sock` in same-user mode on
Linux, `~/Library/Application Support/pirc-updater/control.sock` on macOS,
`/run/pirc-updater/control.sock` in system mode) and restart it. Then the App's
**Settings → About and updates → Install an update** works as on a Compose install.
By hand: `pirc-updater native update <version>`, `native status` and `native
rollback` (add `--system` in system mode, run as `pirc-updater`).

## The Android app

The Android app updates itself, from **Settings → About and updates → Update the app**. The Gateway's update check ([release information](../../plans/updates.md#release-information)) reports the release files of its own version and of every newer one; the app takes the newest release that is newer than the app and whose `apiVersion` is the Gateway's own (P71), and lists its APK in `pirc-release.json`; the app downloads that APK from the GitHub release (`https://github.com/mozufu/pirc/releases/download/<tag>/<name>`), checks its size and SHA-256 against the release file the Gateway reported, and only then hands it to Android's package installer. It follows the same rules as every update: a pre-release only while the Gateway's **Also offer pre-releases** is on, a withdrawn version never, and the waiting period holds the button back behind an extra confirmation that shows the release's age.

- **Phones.** Releases ship one APK, for 64-bit ARM (`arm64-v8a`), Android 10 or later. 32-bit ARM and x86 devices are not supported.
- **Install unknown apps.** Android keeps this off for every app until you allow it. The first time, the app opens the system setting for pirc; turn it on, come back, and the update goes on by itself. Android then asks you to confirm the install, and restarts pirc when it is done.
- **Where the file goes.** The APK is downloaded into the app's private cache, never to shared storage, and the app deletes it after handing it over, or the next time it starts. The download is never run or loaded by the app itself.
- **What is checked.** The download may only come from `github.com` and the hosts GitHub redirects release downloads to (the list the Gateway and the updater follow), over HTTPS, with no pirc credentials. A file larger than the release file's `size`, or whose SHA-256 differs, is deleted and not installed. Android checks the signing certificate itself: an APK signed with another key is refused, and the only way forward is to uninstall pirc (which removes its pairing) and install the new version.
- **Which release.** The newest release the Gateway reports whose API version equals the Gateway's, newer than the app. An app-only fix is a patch release of the same minor line that the Gateway need not install: the app is offered it, and the Gateway keeps running. An app older than an updated Gateway is offered the Gateway's own release or a newer one of the same API version. A release with another API version (a new minor that raises it) is never offered to the app, because the app and that release would not work with this Gateway; update the Gateway first. The Web app is served by the Gateway and follows its version.
- **Not offered** on the Web app, on macOS, or in the Tailscale build, which releases do not ship an APK for yet.

## Upgrade order and the node protocol

The Gateway and every node (the chat node, each coding node, local and remote) must run the same node protocol. The number is `NODE_PROTOCOL_VERSION` in `crates/pirc-protocol/src/lib.rs`; it is 22 in this release. Both executables carry it.

**What happens on a mismatch.** The node connects and sends a `register` message with its protocol. If it differs from the Gateway's, the Gateway closes the link with code `4426` and the reason `node protocol <n> != daemon 22`. For a node that sends no protocol, the reason names protocol 1. The Gateway does not register the node and logs a warning naming the node and both protocols (at most once a minute per node). Until the node is fixed:

- the node is not online in `GET /api/nodes` (missing, or, with `?includeOffline=1`, listed with `online: false` if it registered since the Gateway started), and its sessions answer `503 node_offline`;
- the node logs this line, at level 50 (error) the first time and at level 40 (warn) after that, and tries again after a delay that doubles from 6 seconds up to 5 minutes:
  `daemon rejected this node protocol version; upgrade the daemon and node together: node protocol 21 != daemon 22; retrying in 6 s`

Only the Gateway checks the version; the node does not check the Gateway's. No data changes: when the versions match again, the node registers on its next try.

**The update-only link.** From 0.11.0 a node also announces, in `register`, the versions of the updater envelope it speaks (`updater: { "envelope": [1] }`). When the node protocols differ and the Gateway accepts one of those versions, it does not close the link: it keeps it open for the updater's messages alone, logs that the link is update-only, and registers nothing. The node does no work until it runs the Gateway's node protocol, and it is not online in `GET /api/nodes`, as above. The updater on the node host uses this link to update the node with the Gateway. A node that announces no version the Gateway accepts, which includes every node before 0.11.0, is closed with `4426` as above, and `GET /api/updates` lists it with `manualUpdate: true`: update it by hand, together with the Gateway. The node's updater reaches the node through an owner-only socket, `PIRC_PARTICIPANT_SOCKET` ([Node](node.md#state)).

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
