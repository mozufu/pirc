# pirc_render

See [plans/client.md](../../plans/client.md).

Check formatting from `packages/pirc_render`. The compact catalog written
by `tool/generate_l10n.dart` is generated, not hand-formatted:

```sh
find lib test -name '*.dart' ! -name 'catalogs.g.dart' -print0 | xargs -0 dart format --output=none --set-exit-if-changed
```
