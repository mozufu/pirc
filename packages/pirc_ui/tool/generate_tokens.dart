import 'dart:convert';
import 'dart:io';

part 'source_support.dart';
part 'token_generator.dart';
part 'geometry_validation.dart';
part 'geometry_generator.dart';

/// Generates `lib/src/tokens.g.dart` and `lib/src/pot_geometry.g.dart` from
/// `docs/design/tokens.json` and `docs/design/data/pot-avatar.json`.
///
/// Run from packages/pirc_ui: `dart run tool/generate_tokens.dart`.
/// `test/tokens_test.dart` and `test/pot_geometry_test.dart` fail when the
/// generated files are stale.
void main() {
  writeGeneratedOutputs(
    tokensSource: File(tokensPath).readAsStringSync(),
    geometrySource: File(geometryPath).readAsStringSync(),
    tokenOutputPath: tokenOutputPath,
    geometryOutputPath: geometryOutputPath,
  );
}

const tokensPath = '../../docs/design/tokens.json';
const geometryPath = '../../docs/design/data/pot-avatar.json';
const tokenOutputPath = 'lib/src/tokens.g.dart';
const geometryOutputPath = 'lib/src/pot_geometry.g.dart';

/// Validates both sources, generates both outputs in memory, and only then
/// writes them so invalid geometry can never overwrite valid token output.
void writeGeneratedOutputs({
  required String tokensSource,
  required String geometrySource,
  required String tokenOutputPath,
  required String geometryOutputPath,
  bool formatOutputs = true,
}) {
  validateTokenGeometryConsistency(tokensSource, geometrySource);
  final tokenText = generateTokens(tokensSource);
  final geometryText = generateGeometry(geometrySource);
  File(tokenOutputPath).writeAsStringSync(tokenText);
  File(geometryOutputPath).writeAsStringSync(geometryText);
  if (!formatOutputs) return;
  final format = Process.runSync(Platform.resolvedExecutable, [
    'format',
    tokenOutputPath,
    geometryOutputPath,
  ]);
  if (format.exitCode != 0) throw StateError('${format.stderr}');
}
