import test from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

test('Expo fingerprint generation honors ignore patterns', () => {
  const project = fileURLToPath(new URL('../', import.meta.url));
  const cli = fileURLToPath(new URL('../node_modules/@expo/fingerprint/bin/cli.js', import.meta.url));
  const output = execFileSync(process.execPath, [
    cli, 'fingerprint:generate', '--platform', 'ios', '--ignore-path', 'assets/**',
  ], { cwd: project, encoding: 'utf8' });
  const fingerprint = JSON.parse(output);
  assert.ok(fingerprint.hash);
  const icon = fingerprint.sources.find((source) => source.filePath === 'assets/icon.png');
  assert.ok(icon);
  assert.equal(icon.hash, null);
});
