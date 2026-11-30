// Steam discovery and native Wallpaper Engine project metadata for Codex.
import { execFile } from 'node:child_process';
import { lstatSync, readdirSync, readFileSync, realpathSync, statSync } from 'node:fs';
import { homedir } from 'node:os';
import { basename, dirname, extname, isAbsolute, join, relative, resolve, sep } from 'node:path';

const WE_APP_ID = '431960';
const naturalCollator = new Intl.Collator(undefined, { numeric: true, sensitivity: 'base' });
const videoExtensions = new Set(['.mp4', '.webm', '.m4v', '.mov', '.ogv', '.mkv', '.avi', '.wmv', '.mpeg', '.mpg']);
const extensions = {
  video: videoExtensions,
  web: new Set(['.html', '.htm', '.pkg']),
  scene: new Set(['.json', '.pkg']),
  application: new Set(['.exe']),
};

/** Strip Electron/Node injection env vars before spawning external Windows binaries. */
function cleanHostEnv(baseEnv = process.env) {
  const env = { ...baseEnv };
  delete env.ELECTRON_RUN_AS_NODE;
  delete env.ELECTRON_NO_ATTACH_CONSOLE;
  delete env.NODE_OPTIONS;
  return env;
}

function safeStat(p) {
  try {
    return statSync(p);
  } catch {
    return null;
  }
}

function safeLstat(p) {
  try {
    return lstatSync(p);
  } catch {
    return null;
  }
}

function isDirSafe(p) {
  const st = safeStat(p);
  return Boolean(st && st.isDirectory());
}

function isFileSafe(p) {
  const st = safeLstat(p);
  return Boolean(st && st.isFile() && !st.isSymbolicLink());
}

/** Parse Valve `libraryfolders.vdf` and return all valid library root paths. */
function parseLibraryFoldersVdf(vdfText) {
  if (typeof vdfText !== 'string' || !vdfText) return [];
  const out = [];
  const seen = new Set();
  const add = (raw) => {
    const unescaped = String(raw || '').replace(/\\\\/g, '\\').trim();
    if (!unescaped) return;
    const norm = resolve(unescaped);
    const key = process.platform === 'win32' ? norm.toLowerCase() : norm;
    if (seen.has(key)) return;
    seen.add(key);
    out.push(norm);
  };

  // VDF v2: "path"   "D:\\SteamLibrary"
  const pathRe = /"path"\s+"([^"]+)"/gi;
  let m;
  while ((m = pathRe.exec(vdfText)) !== null) {
    add(m[1]);
  }
  // Legacy VDF v1: "1"  "D:\\SteamLibrary"
  const legacyRe = /^\s*"\d+"\s+"([A-Za-z]:\\[^"]+|\/[^"]+)"\s*$/gm;
  while ((m = legacyRe.exec(vdfText)) !== null) {
    add(m[1]);
  }
  return out;
}

function queryWindowsRegistrySteamPath(timeoutMs = 5000) {
  if (process.platform !== 'win32') return Promise.resolve('');
  return new Promise((resolveDone) => {
    let settled = false;
    const finish = (val) => {
      if (settled) return;
      settled = true;
      resolveDone(val || '');
    };
    try {
      const child = execFile(
        'reg.exe',
        ['query', 'HKCU\\Software\\Valve\\Steam', '/v', 'SteamPath'],
        { timeout: timeoutMs, windowsHide: true, env: cleanHostEnv() },
        (err, stdout) => {
          if (err || !stdout) return finish('');
          const match = /SteamPath\s+REG_SZ\s+(.+)/i.exec(String(stdout));
          if (!match) return finish('');
          const raw = match[1].trim().replace(/\//g, '\\');
          finish(isDirSafe(raw) ? resolve(raw) : '');
        },
      );
      child.on('error', () => finish(''));
    } catch {
      finish('');
    }
  });
}

function collectCandidateSteamRootsSync() {
  const candidates = [];
  const pushIfDir = (p) => {
    if (p && isDirSafe(p)) candidates.push(resolve(p));
  };

  if (process.platform === 'win32') {
    pushIfDir('C:\\Program Files (x86)\\Steam');
    pushIfDir('C:\\Program Files\\Steam');
    for (let code = 67; code <= 90; code += 1) {
      const letter = String.fromCharCode(code);
      pushIfDir(`${letter}:\\Steam`);
      pushIfDir(`${letter}:\\SteamLibrary`);
      pushIfDir(`${letter}:\\Games\\Steam`);
      pushIfDir(`${letter}:\\Program Files (x86)\\Steam`);
    }
  } else {
    const home = homedir();
    pushIfDir(join(home, '.steam', 'steam'));
    pushIfDir(join(home, '.local', 'share', 'Steam'));
    pushIfDir(join(home, 'Library', 'Application Support', 'Steam'));
    // WSL /mnt/<drive>
    if (isDirSafe('/mnt')) {
      try {
        for (const d of readdirSync('/mnt')) {
          if (/^[a-z]$/i.test(d)) {
            pushIfDir(`/mnt/${d}/Program Files (x86)/Steam`);
            pushIfDir(`/mnt/${d}/Steam`);
            pushIfDir(`/mnt/${d}/SteamLibrary`);
          }
        }
      } catch { /* ignore */ }
    }
  }
  return candidates;
}

function readHiddenWorkshopSet(dirs) {
  const hidden = new Set();
  for (const dir of dirs) {
    if (!dir) continue;
    const visFile = join(dir, 'visibility.json');
    if (!isFileSafe(visFile)) continue;
    try {
      const obj = JSON.parse(readFileSync(visFile, 'utf8').replace(/^\uFEFF/, ''));
      const mapCandidates = [obj, obj?.items, obj?.visibility, obj?.workshop];
      for (const mapObj of mapCandidates) {
        if (!mapObj || typeof mapObj !== 'object' || Array.isArray(mapObj)) continue;
        for (const [k, v] of Object.entries(mapObj)) {
          if (v === false || (v && typeof v === 'object' && v.visible === false) || v === 0 || v === 'hidden') {
            hidden.add(String(k).trim());
          }
        }
      }
    } catch { /* ignore malformed visibility.json */ }
  }
  return hidden;
}

export async function discoverSteamWeEnvironment({ steamRoot } = {}) {
  const explicitOverride = String(steamRoot ?? process.env.CODEX_PRISM_STEAM_ROOT
    ?? process.env.AGY_PRISM_STEAM_ROOT ?? process.env.DSH_WE_STEAM_ROOT ?? '').trim();
  const seedRoots = [];
  if (explicitOverride) {
    if (isDirSafe(explicitOverride)) {
      seedRoots.push(resolve(explicitOverride));
    }
  } else {
    for (const c of collectCandidateSteamRootsSync()) {
      seedRoots.push(c);
    }
    // Query the registry if the standard locations did not identify a Steam library.
    const hasCandidateWe = seedRoots.some((r) =>
      isDirSafe(join(r, 'steamapps', 'common', 'wallpaper_engine'))
      || isDirSafe(join(r, 'steamapps', 'workshop', 'content', WE_APP_ID))
      || isFileSafe(join(r, 'steamapps', 'libraryfolders.vdf')));
    if (!hasCandidateWe) {
      const regRoot = await queryWindowsRegistrySteamPath();
      if (regRoot) seedRoots.unshift(regRoot);
    }
  }

  const libraryRoots = [];
  const seenLib = new Set();
  const addLibrary = (libPath) => {
    if (!libPath || !isDirSafe(libPath)) return;
    const abs = resolve(libPath);
    const key = process.platform === 'win32' ? abs.toLowerCase() : abs;
    if (seenLib.has(key)) return;
    seenLib.add(key);
    libraryRoots.push(abs);
  };

  for (const root of seedRoots) {
    addLibrary(root);
    const vdfCandidates = [
      join(root, 'steamapps', 'libraryfolders.vdf'),
      join(root, 'config', 'libraryfolders.vdf'),
      join(root, 'libraryfolders.vdf'),
    ];
    for (const vdfPath of vdfCandidates) {
      if (!isFileSafe(vdfPath)) continue;
      try {
        const parsed = parseLibraryFoldersVdf(readFileSync(vdfPath, 'utf8'));
        for (const lib of parsed) addLibrary(lib);
      } catch { /* ignore */ }
    }
  }

  let weInstallDir = '';
  const defaultProjectsDirs = [];
  const myProjectsDirs = [];
  const workshopDirs = [];
  const visibilityCheckDirs = [];

  for (const lib of libraryRoots) {
    const steamapps = isDirSafe(join(lib, 'steamapps')) ? join(lib, 'steamapps') : lib;
    const weDir = join(steamapps, 'common', 'wallpaper_engine');
    if (isDirSafe(weDir)) {
      if (!weInstallDir) weInstallDir = weDir;
      visibilityCheckDirs.push(weDir);
      const defCandidates = [
        join(weDir, 'projects', 'defaultprojects'),
        join(weDir, 'distribution', 'projects', 'defaultprojects'),
      ];
      for (const d of defCandidates) {
        if (isDirSafe(d) && !defaultProjectsDirs.includes(d)) defaultProjectsDirs.push(d);
      }
      const myDir = join(weDir, 'projects', 'myprojects');
      if (isDirSafe(myDir) && !myProjectsDirs.includes(myDir)) myProjectsDirs.push(myDir);
    }

    const wsDir = join(steamapps, 'workshop', 'content', WE_APP_ID);
    if (isDirSafe(wsDir) && !workshopDirs.includes(wsDir)) {
      workshopDirs.push(wsDir);
      visibilityCheckDirs.push(wsDir);
    }
  }

  // Also allow explicit override pointing directly at a `wallpaper_engine` or `431960` folder
  if (explicitOverride && isDirSafe(explicitOverride)) {
    const absOv = resolve(explicitOverride);
    visibilityCheckDirs.push(absOv);
    if (isDirSafe(join(absOv, 'projects', 'defaultprojects'))) {
      if (!weInstallDir) weInstallDir = absOv;
      const d = join(absOv, 'projects', 'defaultprojects');
      if (!defaultProjectsDirs.includes(d)) defaultProjectsDirs.push(d);
    }
    if (basename(absOv) === WE_APP_ID && !workshopDirs.includes(absOv)) {
      workshopDirs.push(absOv);
    }
  }

  return { steamRoots: libraryRoots, weInstallDir, defaultProjectsDirs, myProjectsDirs, workshopDirs,
    hiddenWorkshopIds: readHiddenWorkshopSet(visibilityCheckDirs) };
}

function parseLenientJson(text) {
  const stripped = String(text || '').replace(/^\uFEFF/, '').trim();
  try {
    return JSON.parse(stripped);
  } catch {
    // Tolerate trailing commas common in hand-edited Workshop project.json files
    const repaired = stripped.replace(/,\s*([}\]])/g, '$1');
    return JSON.parse(repaired);
  }
}

// Empty means the file is missing and may be packed. Undefined means the declared path is unsafe.
function projectFile(root, declared) {
  if (typeof declared !== 'string' || !declared || /^[/\\]|[:\0]|(?:^|[/\\])\.\.(?:[/\\]|$)/.test(declared)) return undefined;
  const components = declared.split(/[/\\]+/).filter(part => part && part !== '.');
  if (!components.length) return undefined;
  try {
    let file = root;
    for (const part of components) {
      file = join(file, part);
      const stat = lstatSync(file, { throwIfNoEntry: false });
      if (!stat) return '';
      if (stat.isSymbolicLink()) return undefined;
    }
    if (!isFileSafe(file)) return '';
    const real = realpathSync(file);
    const rel = relative(realpathSync(root), real);
    if (!rel || rel === '..' || rel.startsWith('..' + sep) || isAbsolute(rel)) return undefined;
    return real;
  } catch { return undefined; }
}

function projectType(type, ext) {
  const name = String(type || '').trim().toLowerCase().replace(/^wallpaper_/, '');
  if (name) {
    const kind = name === 'app' ? 'application' : name;
    return Object.hasOwn(extensions, kind) && extensions[kind].has(ext) ? kind : '';
  }
  if (ext === '.pkg') return 'scene';
  return Object.keys(extensions).find(kind => extensions[kind].has(ext)) || '';
}

export function readNativeWallpaperProject(projectDir, source, workshopId = '') {
  if (!safeLstat(projectDir)?.isDirectory()) return null;
  const manifest = projectFile(projectDir, 'project.json');
  if (!manifest || safeStat(manifest)?.size > 16 * 1024 * 1024) return null;
  let projectObj;
  try { projectObj = parseLenientJson(readFileSync(manifest, 'utf8')); } catch { return null; }
  const rawFile = typeof projectObj?.file === 'string' ? projectObj.file.trim() : '';
  const kind = projectType(projectObj?.type, extname(rawFile).toLowerCase());
  if (!kind) return null;
  let file = projectFile(projectDir, rawFile);
  if (file === undefined) return null;
  if (!file && (kind === 'scene' || kind === 'web')) {
    const scene = projectFile(projectDir, 'scene.pkg');
    const web = projectFile(projectDir, 'web.pkg');
    if (scene === undefined || web === undefined) return null;
    file = scene || web;
  }
  const previews = [projectObj.preview, 'preview.jpg', 'preview.gif', 'preview.png', 'preview.webp',
    'preview.jpeg', 'thumb.jpg', 'thumb.png'];
  let preview = '';
  for (const name of previews) {
    if (typeof name === 'string') preview = projectFile(projectDir, name.trim());
    if (preview) break;
  }
  const parent = basename(dirname(projectDir)).toLowerCase();
  const category = source || (parent === WE_APP_ID ? 'workshop' : parent === 'defaultprojects' ? 'builtin' : 'local');
  const name = basename(projectDir);
  const id = category === 'workshop' && /^\d+$/.test(workshopId || name) ? (workshopId || name) : '';
  return {
    Id: id || category + ':' + name, Title: String(projectObj.title || name).trim() || name,
    Type: kind, Source: category, Directory: resolve(projectDir), ProjectPath: manifest, FilePath: file,
    PreviewPath: preview || '', WorkshopId: id,
    IsPacked: extname(file).toLowerCase() === '.pkg',
  };
}

export async function scanNativeWallpaperProjects({ steamRoot, workshopRoot } = {}) {
  const libraries = workshopRoot
    ? { workshopDirs: [resolve(workshopRoot)], myProjectsDirs: [], defaultProjectsDirs: [],
        hiddenWorkshopIds: readHiddenWorkshopSet([workshopRoot]) }
    : await discoverSteamWeEnvironment({ steamRoot });

  const projects = [];
  const roots = [...libraries.workshopDirs, ...libraries.myProjectsDirs, ...libraries.defaultProjectsDirs];
  for (const parent of roots) {
    const workshop = libraries.workshopDirs.includes(parent);
    let children;
    try { children = readdirSync(parent, { withFileTypes: true }); } catch { continue; }
    for (const child of children) {
      if (!child.isDirectory() || (workshop && libraries.hiddenWorkshopIds.has(child.name))) continue;
      const item = readNativeWallpaperProject(join(parent, child.name), workshop ? 'workshop' : undefined, workshop ? child.name : '');
      if (item) projects.push(item);
    }
  }
  return projects.sort((a, b) => naturalCollator.compare(a.Title, b.Title) || a.Directory.localeCompare(b.Directory));
}
