# Updater envelope fixtures (P69)

The outer layer of the updater envelope is fixed from 0.11.0 on. Every release
before 1.0 must keep reading these files exactly as they are; a change to one
of them is a change to the wire contract and needs the owner's decision.

- `register.json`: a 0.11.0 node's `register` frame, announcing `updater.envelope`.
- `register-later-protocol.json`: a frame of a later node protocol whose other
  fields a Gateway cannot read; `updater.envelope` is still read from it.
- `node-message.json`, `gateway-message.json`: an `updater` message in each direction.
- `update-only.json`: the Gateway's answer to a node whose node protocol differs.
- `refused.json`: a relay that could not pass a message on.
