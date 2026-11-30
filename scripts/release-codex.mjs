import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const pkg = JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8'));
const manifest = JSON.parse(readFileSync(new URL('../.codex-plugin/plugin.json', import.meta.url), 'utf8'));
assert.equal(manifest.name, 'codex-wallpaper-prism');
assert.equal(pkg.name, manifest.name);
assert.equal(pkg.version, manifest.version);
assert.match(manifest.version, /^\d+\.\d+\.\d+$/);
const tag = 'codex-v' + manifest.version;
const args = process.argv.slice(2);
if (args.length === 1 && args[0] === '--check-version') {
  console.log('Codex Wallpaper Prism ' + manifest.version);
} else if (args.length === 2 && args[0] === '--verify-tag') {
  assert.equal(args[1], tag, 'The Git tag must match the Codex plugin version');
  console.log('Verified ' + tag);
} else if (args.length === 0) {
  const changes = execFileSync('git', ['status', '--porcelain'], { cwd: root, encoding: 'utf8' });
  assert.equal(changes.trim(), '', 'Commit the release changes before publishing a tag');
  execFileSync('git', ['push', 'origin', 'HEAD:refs/tags/' + tag], { cwd: root, stdio: 'inherit' });
  console.log('The GitHub Release workflow builds and publishes ' + tag + '. An existing tag can be retried from Actions.');
} else {
  throw new Error('Usage: npm run release [-- --check-version | --verify-tag codex-vX.Y.Z]');
}
