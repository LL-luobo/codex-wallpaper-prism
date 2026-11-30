import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, relative } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';
import { inflateRawSync } from 'node:zlib';
import { buildCodexPluginZip } from '../scripts/pack-codex-plugin.mjs';
import { crc32, validateSafeRelPath } from '../scripts/zip.mjs';

const repo = fileURLToPath(new URL('../', import.meta.url));
const skill = 'skills/codex-wallpaper-prism';
const prefix = skill + '/runtime/';

// Inspect the ZIP's directory and local records independently of the writer.
function readZip(zip) {
  const end = zip.length - 22;
  assert.equal(zip.readUInt32LE(end), 0x06054b50);
  let offset = zip.readUInt32LE(end + 16);
  const files = new Map();
  for (let i = 0; i < zip.readUInt16LE(end + 10); i++) {
    assert.equal(zip.readUInt32LE(offset), 0x02014b50);
    const nameLength = zip.readUInt16LE(offset + 28);
    const name = zip.toString('utf8', offset + 46, offset + 46 + nameLength);
    assert.equal(name, validateSafeRelPath(name));
    assert.ok(!files.has(name), 'Duplicate ZIP entry: ' + name);
    const local = zip.readUInt32LE(offset + 42);
    assert.equal(zip.readUInt32LE(local), 0x04034b50);
    assert.equal(zip.toString('utf8', local + 30, local + 30 + zip.readUInt16LE(local + 26)), name);
    const start = local + 30 + zip.readUInt16LE(local + 26) + zip.readUInt16LE(local + 28);
    const compressed = zip.subarray(start, start + zip.readUInt32LE(offset + 20));
    const method = zip.readUInt16LE(offset + 10);
    assert.ok(method === 0 || method === 8);
    assert.equal(zip.readUInt16LE(local + 8), method);
    const raw = method === 0 ? compressed : inflateRawSync(compressed);
    assert.equal(raw.length, zip.readUInt32LE(offset + 24));
    assert.equal(crc32(raw), zip.readUInt32LE(offset + 16));
    assert.equal(crc32(raw), zip.readUInt32LE(local + 14));
    files.set(name, raw);
    offset += 46 + nameLength + zip.readUInt16LE(offset + 30) + zip.readUInt16LE(offset + 32);
  }
  assert.equal(offset, end);
  return files;
}

test('deterministic plugin archive resolves its manifest, skill, assets and controller', () => {
  const archive = buildCodexPluginZip();
  assert.deepEqual(archive, buildCodexPluginZip());
  const files = readZip(archive);
  const manifest = JSON.parse(files.get('.codex-plugin/plugin.json').toString('utf8'));
  assert.equal(manifest.name, 'codex-wallpaper-prism');
  const declaredSkills = [manifest.skills].flat().map(path => path.replace(/^\.\//, '').replace(/\/$/, ''));
  assert.ok(declaredSkills.includes(skill) || declaredSkills.includes('skills'));
  assert.ok(files.has(manifest.interface.logo.replace(/^\.\//, '')));
  assert.ok(files.has(manifest.interface.composerIcon.replace(/^\.\//, '')));
  assert.ok(files.get(skill + '/SKILL.md').toString('utf8').includes('prism-control.ps1'));
  const runtimeFiles = JSON.parse(files.get(prefix + 'scripts/codex-runtime.json').toString('utf8'));
  assert.deepEqual([...files.keys()].filter(name => name.startsWith(prefix)).map(name => name.slice(prefix.length)).sort(),
    [...runtimeFiles].sort());
  for (const path of ['src/PrismAutostart.ps1', 'src/PrismDock.ps1', 'src/PrismDockNative.cs',
    'src/PrismDockTheme.ps1', 'src/PrismPanelControls.xaml', 'src/PrismPanelGlass.ps1', 'src/PrismWindowMotion.cs', 'src/PrismWindowShape.cs',
    'src/PrismLibraryPicker.xaml', 'src/PrismPathPicker.ps1', 'src/PrismPathPicker.xaml', 'src/PrismPathEntries.cs']) {
    assert.ok(files.has(prefix + path), 'Missing window/startup component: ' + path);
  }
  const allowedRoots = new Set(['.codex-plugin/plugin.json', skill + '/SKILL.md', 'assets/logo.svg']);
  for (const [name, value] of files) {
    assert.ok(allowedRoots.has(name) || name.startsWith(prefix), 'Unexpected ZIP entry: ' + name);
    const original = name.startsWith(prefix) ? name.slice(prefix.length) : name;
    assert.deepEqual(value, readFileSync(join(repo, original)));
  }

  // Windows PowerShell 5.1 can hit legacy path limits in the virtualized Store %TEMP%.
  const tempBase = process.platform === 'win32' ? join(repo, 'dist') : tmpdir();
  mkdirSync(tempBase, { recursive: true });
  const scratch = mkdtempSync(join(tempBase, 'prism-zip-'));
  try {
    const extracted = join(scratch, 'market', 'plugins', manifest.name);
    for (const [name, value] of files) {
      const path = join(extracted, name);
      mkdirSync(dirname(path), { recursive: true });
      writeFileSync(path, value);
    }
    let runtime = join(extracted, prefix);
    if (process.platform === 'win32') {
      // Exercise the npm entry point and its default archive path even on CI
      // workers without Codex, using a disposable marketplace in both cases.
      const home = join(scratch, 'profile');
      mkdirSync(home);
      const market = 'wallpaper-prism-local';
      const local = join(scratch, 'local');
      const cli = process.env.PRISM_TEST_CODEX_CLI;
      const stub = join(scratch, 'codex-test.ps1');
      const log = join(scratch, 'codex-calls.txt');
      if (!cli) writeFileSync(stub, "[IO.File]::AppendAllText($env:PRISM_INSTALL_LOG, ($args -join '|') + [Environment]::NewLine)\nexit 0\n");
      const options = { cwd: repo, encoding: 'utf8', windowsHide: true, timeout: 60000, env: {
        ...process.env, CODEX_HOME: home, PRISM_INSTALL_MARKET: relative(repo, local), PRISM_INSTALL_STUB: relative(repo, stub), PRISM_INSTALL_LOG: log,
      } };
      if (cli) {
        const pathKey = Object.keys(options.env).find(key => key.toLowerCase() === 'path') || 'PATH';
        options.env[pathKey] = dirname(cli) + ';' + (options.env[pathKey] || '');
      }
      const command = '& npm.cmd run install:local -- -MarketplaceRoot $env:PRISM_INSTALL_MARKET' +
        (cli ? '' : ' -CodexCli $env:PRISM_INSTALL_STUB') + '; exit $LASTEXITCODE';
      const install = () => execFileSync('powershell.exe', ['-NoProfile', '-Command', command], options);
      install();
      const catalog = JSON.parse(readFileSync(join(local, '.agents/plugins/marketplace.json'), 'utf8'));
      assert.equal(catalog.name, market);
      const snapshot = join(local, catalog.plugins.find(item => item.name === manifest.name).source.path);
      assert.deepEqual(readFileSync(join(snapshot, '.codex-plugin/plugin.json')), files.get('.codex-plugin/plugin.json'));
      if (cli) {
        install(); // Updating the same marketplace/ZIP is safe.
        const installed = JSON.parse(execFileSync(cli, ['plugin', 'list', '--marketplace', market, '--json'], options)).installed;
        assert.ok(installed.some(item => item.name === manifest.name && item.enabled && item.version === manifest.version));
        runtime = join(home, 'plugins/cache', market, manifest.name, manifest.version, prefix);
      } else {
        assert.deepEqual(readFileSync(log, 'utf8').trimEnd().split(/\r?\n/), [
          'plugin|marketplace|add|' + local, 'plugin|add|' + manifest.name + '@' + market,
        ]);
      }
    }
    const library = join(scratch, '431960');
    mkdirSync(library);
    const request = Buffer.from(JSON.stringify({ action: 'list', workshopRoot: [library] })).toString('base64');
    const projects = execFileSync(process.execPath, [join(runtime, 'scripts/codex-library.mjs')], {
      input: request, cwd: scratch, encoding: 'utf8',
    });
    assert.deepEqual(JSON.parse(projects), []);
    if (process.platform === 'win32') {
      const runPs = (...args) => execFileSync('powershell.exe',
        ['-NoLogo', '-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', ...args],
        { cwd: scratch, windowsHide: true, encoding: 'utf8' });
      runPs(join(runtime, 'Start-Prism.ps1'), '-Check');
      const result = JSON.parse(runPs(join(runtime, 'scripts/prism-control.ps1'), 'Presets'));
      assert.ok(result.ok && result.presets.some(p => p.id === 'Fluted'));
    }
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
});
