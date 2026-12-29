// The API version a client states is written three times: the Gateway, the Dart
// client, and the Kotlin client of the background work and notifications.
import { describe, expect, it } from 'bun:test';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');

function version(file: string, pattern: RegExp): number {
  const match = pattern.exec(readFileSync(path.join(repo, file), 'utf8'));
  if (!match) throw new Error(`no API version in ${file}`);
  return Number(match[1]);
}

describe('the client API version', () => {
  const gateway = version(
    'crates/pirc-gateway/src/capabilities.rs',
    /^pub const API_VERSION: u32 = (\d+);/m,
  );

  it('is the Gateway’s in the Dart client', () => {
    expect(
      version('packages/pirc_client/lib/pirc_client.dart', /^const int apiVersion = (\d+);/m),
    ).toBe(gateway);
  });

  it('is the Gateway’s in the Kotlin client', () => {
    expect(
      version(
        'apps/app/android/app/src/main/kotlin/org/mozufu/pirc/background/GatewayHttp.kt',
        /^ *const val API_VERSION = (\d+)$/m,
      ),
    ).toBe(gateway);
  });
});
