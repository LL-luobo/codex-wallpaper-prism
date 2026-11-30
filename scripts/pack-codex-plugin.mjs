// Build the Codex ZIP from the shared Windows sources; keep the skill portable.
import { randomUUID } from 'node:crypto';
import { lstatSync, mkdirSync, readFileSync, realpathSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createDeterministicZip, validateSafeRelPath } from './zip.mjs';

const repo = fileURLToPath(new URL('../', import.meta.url));
const skill = 'skills/codex-wallpaper-prism';
const metadata = ['.codex-plugin/plugin.json', 'assets/logo.svg', skill + '/SKILL.md'];
// The installed archive and the per-user startup copy must carry the same runtime.
const runtimeManifest = 'scripts/codex-runtime.json';

export function buildCodexPluginZip() {
  const runtime = JSON.parse(readFileSync(join(repo, runtimeManifest), 'utf8'));
  if (!Array.isArray(runtime) || !runtime.includes(runtimeManifest) || new Set(runtime).size !== runtime.length) {
    throw new Error('Invalid Codex runtime file list.');
  }
  for (const file of runtime) {
    if (validateSafeRelPath(file) !== file || metadata.includes(file)) throw new Error('Invalid runtime path: ' + file);
  }
  const included = [...metadata, ...runtime];
  const root = realpathSync(repo);
  const entries = new Map();
  for (const file of included) {
    const path = resolve(root, file);
    if (!lstatSync(path).isFile() || realpathSync(path) !== path) throw new Error('Expected a regular plugin file: ' + file);
    const name = metadata.includes(file) ? file : skill + '/runtime/' + file;
    entries.set(name, readFileSync(path));
  }
  return createDeterministicZip(entries);
}

if (import.meta.url === pathToFileURL(resolve(process.argv[1] || '')).href) {
  const zip = buildCodexPluginZip();
  const destination = join(repo, 'dist', 'codex-wallpaper-prism.zip');
  const temp = destination + '.' + randomUUID() + '.tmp';
  mkdirSync(dirname(destination), { recursive: true });
  try {
    writeFileSync(temp, zip, { flag: 'wx' });
    renameSync(temp, destination);
  } finally {
    rmSync(temp, { force: true });
  }
  console.log(destination + ' (' + zip.length + ' bytes)');
}
