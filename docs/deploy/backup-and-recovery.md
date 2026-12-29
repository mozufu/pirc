# Backup and recovery

**0.11.0 fresh start:** 0.11.0 does not read state from 0.10.x or earlier. Do not restore a backup from an older release into it. A backup restores into the release that made it or a newer one; an older executable refuses a newer database ([Upgrades](upgrades.md#upgrade-order-and-the-node-protocol)).

## What to back up

Two kinds of state exist, and they are not interchangeable.

### Gateway (`$PIRC_STATE_DIR` of `pirc-gateway`)

| Path                                | Holds                                                                                                                                                                                                                                           | Loss means                                                                                                                               |
| ----------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------- |
| `gateway.sqlite` (+ `-wal`, `-shm`) | Session index and ownership, pins/settled flags, leases, command outcomes, device tokens, assistant memory (USER/MEMORY, proposals, tombstones), schedules and run history, push subscriptions, workspace-memory mirror, workspace capabilities | Sessions vanish from every client until nodes re-register them (see below); memory, schedules, pairings and push subscriptions are gone. |
| `backends/settings.json`            | Web-managed backends and subscription OAuth tokens                                                                                                                                                                                              | Log in / re-enter keys.                                                                                                                  |
| `vapid.json`                        | Push signing key                                                                                                                                                                                                                                | Every device must re-enable notifications.                                                                                               |
| `agent-preferences.json`            | Settings for how agents work (compaction and the like)                                                                                                                                                                                          | Set them again.                                                                                                                          |
| `local-node-token` (NixOS)          | The local node's secret                                                                                                                                                                                                                         | Regenerated on next start; nothing else to do.                                                                                           |

### Node (`$PIRC_STATE_DIR` of each `pirc-node` or `pirc-node chat`)

| Path                          | Holds                                                                                     | Loss means                                                                                                |
| ----------------------------- | ----------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------- |
| `sessions/<id>/session.jsonl` | **The conversations.** The node is the source of truth; the gateway holds only the index. | Those sessions cannot be opened or resumed.                                                               |
| `gateway.sqlite`              | The node's session metadata, runs, interactions, uploads, web-added workspaces            | Sessions become unknown to the node even if their JSONL survives.                                         |
| `uploads/`                    | Uploaded files                                                                            | Images in old messages no longer load.                                                                    |
| `workspace-memory/`           | Per-repository memory ledgers                                                             | New sessions lose their cross-session notes (the gateway's mirror keeps searchable copies without paths). |
| `chat/` (chat node)           | The `pots` workspace and each pot session's working directory                             | Pots lose their local files and sessions.                                                                 |
| `browser/`                    | Browser profiles (logins)                                                                 | Log in again in the agent's browser.                                                                      |

Workspaces (repositories) are not pirc state; back them up as you already do. `<workspace>/.pirc/` holds project config, uploads copied for the agent and recordings.

## Taking a backup

SQLite runs in WAL mode; copy it with `sqlite3`'s backup API or after stopping the service, not with a bare `cp` of a live file.

```sh
# gateway host, NixOS (nodes reconnect afterwards)
systemctl stop pirc
tar -C /var/lib/pirc -czf pirc-daemon-$(date +%F).tgz daemon
systemctl start pirc

# gateway host and node, plain Linux (systemd): use your own unit names and PIRC_STATE_DIR
systemctl stop pirc-gateway
tar -C /var/lib -czf pirc-gateway-$(date +%F).tgz pirc-gateway    # PIRC_STATE_DIR=/var/lib/pirc-gateway
systemctl start pirc-gateway
systemctl stop pirc-node
tar -C /var/lib -czf pirc-node-$(date +%F).tgz pirc-node          # PIRC_STATE_DIR=/var/lib/pirc-node
systemctl start pirc-node

# online alternative for the database alone; the subshell makes the file private (0600)
(umask 077 && sqlite3 /var/lib/pirc/daemon/gateway.sqlite ".backup '/backup/gateway-$(date +%F).sqlite'")

# a node on macOS
launchctl bootout gui/$(id -u)/dev.pirc.node-agent
tar -C ~/.local/state -czf pirc-node-$(date +%F).tgz pirc-node   # PIRC_STATE_DIR
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/dev.pirc.node-agent.plist
```

The `tar` archives are created with your `umask` too. Run the commands under `umask 077`, or `chmod 600` the archives, and keep the target directory private.

A backup holds secrets: conversations, memory, device-token hashes, OAuth tokens and the push signing key (and, on a node, the browser profiles with their logins). Encrypt them and keep them off any world-readable share. Both databases open with SQLite's `secure_delete`, so deleted and overwritten rows are zeroed in the database file; measured on a representative write mix, it adds under 1% WAL bytes and no measurable time. It does not clean WAL frames written before the zeroing reached the file (until the next checkpoint overwrites them), copies, backups, or the tombstones kept on purpose: a backup is not a redaction boundary.

## Restoring

1. Stop the process.
2. Replace the state directory (or the database file plus its `-wal`/`-shm`, if any) with the backup, keeping the service account as owner (`chown -R pirc-gateway: /var/lib/pirc/daemon`, `chown -R pirc: /var/lib/pirc/node`) and mode `0700`.
3. Start the process. At startup, unfinished runs become `interrupted`, pending questions `stale`, leases are dropped, and dispatched-but-unacknowledged commands become `outcome_unknown`. Nothing is retried automatically.

### Gateway restored from an older backup

Nodes re-register their workspaces on reconnect. Sessions the gateway does not know about stay on the node's disk; they are not re-imported automatically. Inspect the node's `sessions` table to find them and decide whether to keep or archive them.

### Node restored from an older backup

The Gateway may list sessions missing from the node. Check the mapping below
and recover the matching node backup if possible. Do not erase the index to
make it match a partial restore.

### Moving a node to another machine

Stop the old node first: while it is connected, the gateway refuses the new one (`node_identity_in_use`). Copy the node's state directory and `PIRC_CONFIG_DIR`, keep the same `PIRC_NODE_ID` and token, and make sure workspace paths resolve to the same real paths (web-added workspaces are stored by canonical path). A different `PIRC_NODE_ID` makes every session a stranger to the gateway: workspace IDs are `<nodeId>:<workspaceId>`.

## Inspecting a restore by hand

Work in a private directory with **copies** of the two SQLite backups, named
`gateway.sqlite` and `node.sqlite` here. Do not open the live databases.
Both services enable foreign keys on their own connections. That setting
does not carry over to the SQLite shell. Check each copy separately:

```sh
sqlite3 -readonly -bail gateway.sqlite <<'SQL'
PRAGMA foreign_keys=ON;
PRAGMA foreign_keys;
PRAGMA integrity_check;
PRAGMA foreign_key_check;
SELECT id,workspace_id,node_id,pi_session_id FROM sessions ORDER BY id;
SQL

sqlite3 -readonly -bail node.sqlite <<'SQL'
PRAGMA foreign_keys=ON;
PRAGMA foreign_keys;
PRAGMA integrity_check;
PRAGMA foreign_key_check;
SELECT id,workspace_id,private_session_path FROM sessions ORDER BY id;
SQL
```

Expect `1`, `ok`, no foreign-key violations, then the session rows. If
either check fails, keep both backups and investigate before restoring.
Match the Gateway's `node_id` to the host and `pi_session_id` to the node's
`sessions.id`. An unmapped session can have no remote id yet. These checks
cannot establish that the two backups correspond or that transcripts exist.

The node holds `runs`, `interactions` and `uploads`; the Gateway has its
own `commands`, `leases` and `gateway_interaction_answers`. Do not delete
rows or rename transcripts by hand. Use the app to delete a conversation
or revoke a device. Session deletion also fences late events, updates
schedule history and clears proposals. A foreign-key check alone cannot
verify those operations. For the full schema see `db/schema.rs` in
`pirc-gateway` and `store/schema.rs` in `pirc-node`.

## Retention limits to know

- Schedule run history keeps the newest 50 runs per schedule (open and missed runs are never pruned).
- Forgetting an assistant memory entry deletes it and its history but keeps a hash tombstone so the same text is not re-added; the chats it came from stay on the chat node.
- Sessions do not expire; the state directories grow with use. Deleting a session removes its files and rows, but not the copies in backups or old WAL frames.
