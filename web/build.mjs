// Builds the game for browsers into web/dist: npm run build. It needs only Node, and takes about five minutes the first time.
import { spawn } from 'node:child_process';
import { copyFileSync, createReadStream, createWriteStream, mkdirSync, readdirSync, rmSync, statSync } from 'node:fs';
import path from 'node:path';
import { pipeline } from 'node:stream/promises';
import { createGzip } from 'node:zlib';
import { engine } from './engine.mjs';

const here = import.meta.dirname;
const root = path.resolve(here, '..');
const out = path.join(here, 'dist');
const godot = await engine();

/** Runs Godot on the game. A script that doesn't work stops the build. */
function run(...args) {
  return new Promise((done, fail) => {
    const child = spawn(godot, ['--headless', '--path', root, ...args]);
    let log = '';
    for (const stream of [child.stdout, child.stderr]) stream.on('data', (data) => { log += data; });
    child.on('error', fail);
    child.on('close', (code) => {
      const mistake = log.match(/.*(SCRIPT ERROR|Parse Error|Failed to load script)[^]{0,1000}/);
      if (code || mistake) fail(new Error(`Godot ${args[0]} stopped:\n${mistake?.[0] ?? log.slice(-1500)}`));
      else done();
    });
  });
}

rmSync(out, { recursive: true, force: true });
mkdirSync(out, { recursive: true });
// Under another name in web/, because the author's .gitignore leaves out every export_presets.cfg
copyFileSync(path.join(here, 'presets.cfg'), path.join(root, 'export_presets.cfg'));
console.log('importing');
await run('--import');
console.log('exporting');
await run('--export-release', 'Web', path.join(out, 'index.html'));

// unpack.js reads the packed file in the browser
const pck = path.join(out, 'index.pck');
await pipeline(createReadStream(pck), createGzip({ level: 9 }), createWriteStream(`${pck}.gz`));
rmSync(pck);
copyFileSync(path.join(here, 'unpack.js'), path.join(out, 'unpack.js'));
// The licences ask for their text and the credits to come with every copy
copyFileSync(path.join(root, 'LICENSE.md'), path.join(out, 'LICENSE.md'));
copyFileSync(path.join(root, 'docs/CREDITS.md'), path.join(out, 'CREDITS.md'));
for (const file of readdirSync(out)) console.log(statSync(path.join(out, file)).size, file);
