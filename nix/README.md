# Nix integration

- `packages.<system>.pirc-gateway`: `rustPlatform.buildRustPackage`, native
  `bin/pirc-gateway` plus the static web bundle at `share/pirc/web`, the Flutter Web
  build of `apps/app` (also default).
- `packages.<system>.pirc-node`: native `bin/pirc-node`; `pirc-node chat` selects
  the chat role. No separate chat package, Bun/Node runtime, srt or Playwright
  package. On Linux its wrapper supplies bubblewrap on PATH.
- `overlays.default`: `pkgs.pirc-gateway` and `pkgs.pirc-node`.
- `nixosModules.pirc` / `.default`: gateway and optional local node service.
- `devShells.default`: Rust, clippy/rustfmt, Bun, Node, Flutter (with its Dart SDK) and
  JDK 17; Linux also has bubblewrap and Chromium for native tests.

```sh
nix develop
nix build .#pirc-gateway -o result-gateway
nix build .#pirc-node -o result-node
./result-gateway/bin/pirc-gateway --version
./result-node/bin/pirc-node --help
# Set separate gateway/node environments before starting services:
./result-node/bin/pirc-node chat
```

The gateway depends on the web build output, not its build tools. Server
sources are explicitly limited to `Cargo.toml`, `Cargo.lock` and `crates/`; local
credentials/state never enter that build. The web source (the Dart workspace:
`apps/app` and the packages it uses) is separately allowlisted in `web.nix`. The
bundle is built with `flutter344.buildFlutterApplication` for the Web target, from the
hosted packages `pubspec.lock` names, by the same `apps/app/tool/build_web.sh` that CI
and the release script run (self-hosted CanvasKit and fonts, the app's own service worker).
Reading `pubspec.lock` is import-from-derivation, so evaluation builds a small
YAML-to-JSON step.

## Module

See [example.nix](example.nix) and the [NixOS deployment guide](../docs/deploy/nixos.md).
Set `gatewayPackage` and `nodePackage` as needed. `services.pirc.chat = true` adds
`chat` to the local node's command; `chatPackage` is removed with a diagnostic.
The unit names stay `pirc` and `pirc-node`.

The gateway runs as `pirc-gateway`, separately from the node account (`pirc` by
default). The generated local-node token is passed to the node as a systemd
credential; proxy secrets and provider credentials remain gateway-only. Explicit
identity, Host, Origin and trusted-proxy allowlists are required. nginx can serve
the web output behind forward auth; device tokens and remote-node routing remain
explicit opt-ins. With `nginx.deviceTokens` the two pairing routes are also
proxied without forward auth, unless `nginx.exposePairingRoutes = false`
([Pairing routes](../docs/deploy/reverse-proxy.md#pairing-routes)). Keep credentials out of Nix expressions/store paths.

`localNode.enable = false` makes a routing-only gateway. Chat nodes require empty
`workspaces`; coding nodes use the explicit workspace allowlist. `extraPackages`
provides programs for tools; browser Chromium and ffmpeg packages are configurable.
The native sandbox is mandatory. Linux needs unprivileged user namespaces;
side-panel terminals are not sandboxed. `MemoryDenyWriteExecute` remains off for
Chromium/user tools, not because the servers embed a JIT.

### Chromium acceptance

On an x86_64 Linux host with KVM, run
`nix build --print-build-logs .#checks.x86_64-linux.browser-sandbox-nixos`,
or dispatch **NixOS browser renderer sandbox** in GitHub Actions. The disposable
VM uses the actual module, its packaged Chromium, and the shipped Node, which
starts Chromium with its renderer sandbox on. It asserts renderer PID namespace
and seccomp isolation, a working browser stream on a local fixture, and no saved
fixture download. Re-run it after a change to Chromium's switches or the node
service's restrictions. It does not test outbound network confinement.

### Pairing routes through nginx

On an x86_64 Linux host with KVM, run
`nix build --print-build-logs .#checks.x86_64-linux.pairing-proxy-nixos`; the
same workflow runs it. The VM uses the module's nginx in front of the shipped
Gateway and checks which requests reach it without forward auth, what they carry,
the body and rate limits and that no log holds a pairing secret. Re-run it after a
change to the module's locations.

## Cutover and dependency hashes

**0.4.0 requires fresh state**, including when using Nix generations. Choose a new
`stateDirectory` and retain the old release/state for rollback. Never switch an
old binary onto the new databases. See [Upgrades](../docs/deploy/upgrades.md).

- After `Cargo.lock` changes, refresh `cargoHash` in `package.nix`; build gateway
  and node to verify it.
- The web bundle has no hash of its own. If `pubspec.lock` ever gains a Git
  dependency, add its hash to `gitHashes` in `web.nix` (temporarily use `lib.fakeHash`,
  build `.#pirc-gateway.web`, and take the hash from the `got:` line). Updating Flutter
  means updating the pinned nixpkgs input or the `flutter344` attribute to the same
  version as the Client workflow's SDK commit, and running
  `apps/app/tool/mirror_web_fonts.py --update` (see `apps/app/web/fonts`).
- `nix build .#pirc-gateway .#pirc-node` checks packaging (including the Flutter Web
  build) and CLI install checks.
  The full network/process/browser suite runs through `bun run check`, outside
  Nix's build sandbox; it is not silently replaced by the install checks.
