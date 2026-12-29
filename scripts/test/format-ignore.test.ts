import { expect, it } from 'bun:test';
import path from 'node:path';
import { getFileInfo } from 'prettier';

const repo = path.resolve(import.meta.dir, '../..');
const ignored = async (file: string) =>
  (
    await getFileInfo(path.join(repo, file), {
      ignorePath: [path.join(repo, '.gitignore'), path.join(repo, '.prettierignore')],
    })
  ).ignored;

it('leaves what Flutter generates out of the formatting check', async () => {
  for (const file of [
    'apps/app/build/0123abc/gen_l10n_inputs_and_outputs.json',
    'apps/app/build/unit_test_assets/FontManifest.json',
    'apps/app/.dart_tool/package_config.json',
    'packages/pirc_ui/build/native_assets/macos/native_assets.json',
  ])
    expect([file, await ignored(file)]).toEqual([file, true]);
  expect(await ignored('apps/app/web/manifest.json')).toBe(false);
});
