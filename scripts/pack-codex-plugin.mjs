// Build the Codex ZIP from the shared Windows sources; keep the skill portable.
import { randomUUID } from 'node:crypto';
import { mkdirSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { collectDirectoryFilesMap, createDeterministicZip } from './pack-release.mjs';

const repo = fileURLToPath(new URL('../', import.meta.url));
const skill = 'skills/codex-wallpaper-prism';
const metadata = ['.codex-plugin/plugin.json', 'assets/logo.svg', skill + '/SKILL.md'];
// Explicit allowlist: only code used by the Windows controller is distributed.
const runtime = [
  'Start-Prism.ps1',
  'scripts/prism-control.ps1', 'scripts/codex-library.mjs',
  'src/PrismCommands.ps1', 'src/PrismEngine.ps1', 'src/PrismEngineNative.cs', 'src/PrismLibrary.ps1',
  'src/PrismLibraryPicker.ps1', 'src/PrismNative.cs', 'src/PrismPanel.ps1',
  'src/PrismSettings.ps1', 'src/PrismWallpaper.ps1',
  'src/engine/scanner.mjs', 'src/engine/pkg-scene.mjs', 'src/engine/mp4-vfs.mjs',
];

export function buildCodexPluginZip() {
  const included = [...metadata, ...runtime];
  const sources = collectDirectoryFilesMap(repo, included, { excludeFilter: null });
  const entries = new Map();
  for (const file of included) {
    if (!sources.has(file)) throw new Error('Missing Codex plugin file: ' + file);
    const name = metadata.includes(file) ? file : skill + '/runtime/' + file;
    entries.set(name, sources.get(file));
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
