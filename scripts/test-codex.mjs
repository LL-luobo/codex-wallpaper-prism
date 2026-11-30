import { execFileSync } from 'node:child_process';
import { readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const tests = readdirSync(new URL('../tests/', import.meta.url)).sort();
const options = { cwd: root, stdio: 'inherit', windowsHide: true };
execFileSync(process.execPath, ['--test', ...tests.filter(name => name.endsWith('.test.mjs')).map(name => 'tests/' + name)], options);

if (process.platform === 'win32') {
  // The first two need a licensed engine or a real Codex window. The last two
  // exercise the normal single-instance companion in the integration suite.
  const separate = new Set(['Test-Engine.ps1', 'Test-LiveWindow.ps1', 'Test-Controls.ps1', 'Test-PluginControls.ps1']);
  for (const name of tests.filter(name => /^Test-.+\.ps1$/.test(name) && !separate.has(name))) {
    console.log(name);
    execFileSync('powershell.exe', ['-NoLogo', '-NoProfile', '-STA', '-ExecutionPolicy', 'Bypass', '-File', 'tests/' + name], options);
  }
} else {
  console.log('Windows desktop fixtures run on Windows with PowerShell 5.1.');
}
