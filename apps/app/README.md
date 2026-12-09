# pirc app

The Flutter client for Android, Web and macOS. See [plans/client.md](../../plans/client.md).

## Web build

```sh
flutter pub get          # at the repository root (a Dart workspace)
cd apps/app
tool/build_web.sh        # writes build/web: what the release archives and the Nix package ship
```

`tool/build_web.sh` is the one place for the production flags (self-hosted CanvasKit, no
generated service worker) and checks the result. Pass `--no-pub` after `flutter pub get`.
The page's content security policy is in `web/index.html` (no inline scripts; the loader's
configuration is `web/flutter_bootstrap.js`). The engine's fallback fonts are mirrored in
`web/fonts`; after a Flutter upgrade run `tool/mirror_web_fonts.py --update`. To try it:
serve `build/web` with any static server behind the Gateway's `/api/` (see
[Reverse proxy](../../docs/deploy/reverse-proxy.md#web-bundle)).
