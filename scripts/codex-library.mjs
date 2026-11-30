// Private stdio bridge for Windows PowerShell 5.1. No sidecar or media server is started.
import { readFileSync, statSync } from 'node:fs';
import { dirname, isAbsolute, join, resolve } from 'node:path';
import {
  discoverSteamWeEnvironment, readNativeWallpaperProject, scanNativeWallpaperProjects,
} from '../src/engine/scanner.mjs';

const request = JSON.parse(Buffer.from(readFileSync(0, 'utf8').trim(), 'base64').toString('utf8'));
const steamRoots = request.steamRoot?.length ? request.steamRoot : [undefined];
const pathKey = (path) => process.platform === 'win32' ? resolve(path).toLowerCase() : resolve(path);

function getSavedProject(environment) {
  if (!environment.weInstallDir) return null;
  let config;
  try {
    config = JSON.parse(readFileSync(join(environment.weInstallDir, 'config.json'), 'utf8').replace(/^\uFEFF/, ''));
  } catch { return null; }
  const profiles = Object.entries(config || {}).filter(([, value]) => value?.general?.wallpaperconfig);
  const account = (process.env.USERNAME || '').toLowerCase();
  const profile = profiles.find(([name]) => name.toLowerCase() === account) || (profiles.length === 1 && profiles[0]);
  const selected = profile?.[1]?.general?.wallpaperconfig?.selectedwallpapers || {};
  const roots = new Set([...environment.workshopDirs, ...environment.defaultProjectsDirs, ...environment.myProjectsDirs].map(pathKey));
  for (const [, selectedItem] of Object.entries(selected).filter(([name]) => /^Monitor\d+$/i.test(name))
    .sort(([a], [b]) => Number(a.slice(7)) - Number(b.slice(7)))) {
    const file = selectedItem?.file;
    if (typeof file !== 'string' || !isAbsolute(file)) continue;
    for (let dir = dirname(resolve(file)); dir !== dirname(dir); dir = dirname(dir)) {
      if (!roots.has(pathKey(dirname(dir)))) continue;
      const item = readNativeWallpaperProject(dir);
      if (item?.FilePath && item.Type !== 'application') return item.ProjectPath;
      break;
    }
  }
  return null;
}

async function dispatch() {
  if (request.action === 'item') {
    return readNativeWallpaperProject(request.directory, request.source || undefined);
  }
  if (request.action === 'list') {
    const groups = request.workshopRoot?.length
      ? request.workshopRoot.map((workshopRoot) => ({ workshopRoot }))
      : steamRoots.map((steamRoot) => ({ steamRoot }));
    const items = new Map();
    for (const options of groups) {
      for (const item of await scanNativeWallpaperProjects(options)) items.set(pathKey(item.Directory), item);
    }
    return [...items.values()].sort((a, b) => a.Title.localeCompare(b.Title, undefined, { numeric: true }) ||
      a.Directory.localeCompare(b.Directory));
  }
  const roots = new Map();
  for (const steamRoot of steamRoots) {
    const environment = await discoverSteamWeEnvironment({ steamRoot });
    if (request.action === 'current') {
      const project = getSavedProject(environment);
      if (project) return project;
    } else if (request.action === 'engine') {
      if (!environment.weInstallDir) continue;
      for (const name of ['wallpaper64.exe', 'wallpaper32.exe']) {
        const candidate = join(environment.weInstallDir, name);
        if (statSync(candidate, { throwIfNoEntry: false })?.isFile()) return candidate;
      }
    } else if (request.action === 'roots') {
      for (const root of environment.steamRoots) roots.set(pathKey(root), root);
    } else { throw new Error('Unknown library query.'); }
  }
  return request.action === 'roots' ? [...roots.values()] : null;
}
process.stdout.write(JSON.stringify(await dispatch()));
