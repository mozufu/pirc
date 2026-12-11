/** Builds the Rust release-file validator (`pirc-release-info`) the tests run, once per test file. */
import path from 'node:path';

/**
 * The path of a debug `pirc-release-info`, built with cargo unless
 * `PIRC_RELEASE_INFO_BIN` names one. Without cargo the error says what is missing
 * instead of a bare spawn failure.
 */
export function releaseInfoBinary(repo: string): string {
  const given = process.env.PIRC_RELEASE_INFO_BIN;
  if (given) return given;
  if (!Bun.which('cargo')) {
    throw new Error(
      'These tests run the Rust validator pirc-release-info and need cargo (Rust 1.98.1, see the README ' +
        'Requirements). Install Rust, or set PIRC_RELEASE_INFO_BIN to a built pirc-release-info.',
    );
  }
  const build = Bun.spawnSync(['cargo', 'build', '--locked', '-q', '-p', 'pirc-release-info'], {
    cwd: repo,
    stderr: 'inherit',
  });
  if (build.exitCode !== 0)
    throw new Error('cargo could not build pirc-release-info (see the output above)');
  const target = process.env.CARGO_TARGET_DIR ?? path.join(repo, 'target');
  return path.join(target, 'debug', 'pirc-release-info');
}
