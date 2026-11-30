import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, rmSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { readNativeWallpaperProject, scanNativeWallpaperProjects } from '../src/engine/scanner.mjs';

test('packed web entries fall back to a regular file and cannot bypass a linked entry', async t => {
  const root = mkdtempSync(join(tmpdir(), 'prism-project-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const workshop = join(root, '431960');
  const project = join(workshop, '123');
  mkdirSync(join(project, 'scene.pkg'), { recursive: true });
  writeFileSync(join(project, 'web.pkg'), '');
  const save = file => writeFileSync(join(project, 'project.json'), JSON.stringify({ type: 'wallpaper_web', file }));
  save('site/index.html');
  const [packed] = await scanNativeWallpaperProjects({ workshopRoot: workshop });
  assert.equal(packed.FilePath, join(project, 'web.pkg'));
  assert.equal(packed.Type, 'web');
  assert.deepEqual(readNativeWallpaperProject(project), packed);

  const external = mkdirSync(join(root, 'external'), { recursive: true });
  symlinkSync(external, join(project, 'site'), process.platform === 'win32' ? 'junction' : 'dir');
  assert.equal(readNativeWallpaperProject(project), null);
  writeFileSync(join(external, 'index.html'), '');
  assert.equal(readNativeWallpaperProject(project), null);
  save('../external/index.html');
  assert.deepEqual(await scanNativeWallpaperProjects({ workshopRoot: workshop }), []);
  save('missing.html');
  rmSync(join(project, 'scene.pkg'), { recursive: true });
  symlinkSync(external, join(project, 'scene.pkg'), process.platform === 'win32' ? 'junction' : 'dir');
  assert.equal(readNativeWallpaperProject(project), null);
});
