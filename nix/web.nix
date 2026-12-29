{
  lib,
  flutter344,
  python3,
}:
let
  version = (builtins.fromJSON (builtins.readFile ../package.json)).version;
  # The Dart workspace (root pubspec.yaml): the app and the packages it builds on.
  # Only what `flutter build web` reads; tests and the other platforms stay out.
  src = lib.fileset.toSource {
    root = ../.;
    fileset = lib.fileset.unions [
      ../LICENSE
      ../pubspec.yaml
      ../pubspec.lock
      ../apps/app/pubspec.yaml
      ../apps/app/l10n.yaml
      ../apps/app/lib
      ../apps/app/assets
      ../apps/app/web
      ../apps/app/assets
      ../apps/app/tool/build_web.sh
      ../apps/app/tool/mirror_web_fonts.py
      ../apps/app/tool/generate_web_sw.py
      ../packages/pirc_client/pubspec.yaml
      ../packages/pirc_client/lib
      ../packages/pirc_render/pubspec.yaml
      ../packages/pirc_render/lib
      ../packages/pirc_render/assets
      ../packages/pirc_render_document/pubspec.yaml
      ../packages/pirc_render_document/lib
      ../packages/pirc_ui/pubspec.yaml
      ../packages/pirc_ui/lib
      ../packages/pirc_ui/assets
    ];
  };
in
# The Flutter Web build of apps/app (plans/client.md, Web build). The hosted
# packages come from pubspec.lock, which has no Git dependencies and so needs
# no hashes of its own; reading the lock file is import-from-derivation.
flutter344.buildFlutterApplication {
  pname = "pirc-web";
  inherit version src;
  targetFlutterPlatform = "web";
  autoPubspecLock = ../pubspec.lock;
  nativeBuildInputs = [ python3 ];
  # The same script CI and the release use: self-hosted CanvasKit and fonts, the
  # app's own service worker, written for the build. It runs in the app
  # directory, inside the Dart workspace.
  buildPhase = ''
    runHook preBuild
    bash apps/app/tool/build_web.sh --no-pub
    runHook postBuild
  '';
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/pirc
    cp -r apps/app/build/web $out/share/pirc/web
    cmp apps/app/assets/PORTED-NOTICES.txt $out/share/pirc/web/assets/assets/PORTED-NOTICES.txt
    install -Dm644 LICENSE $out/share/licenses/pirc-web/LICENSE
    runHook postInstall
  '';
  meta.license = lib.licenses.agpl3Only;
}
