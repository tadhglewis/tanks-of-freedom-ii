// Finds the Godot this game is built with, and fetches it on a Linux build machine that has none. GODOT=<path> uses another.
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { chmodSync, existsSync, mkdirSync, renameSync, writeFileSync } from 'node:fs';
import path from 'node:path';
import { inflateRawSync } from 'node:zlib';

const VERSION = '4.7.2';
const FROM = `https://github.com/godotengine/godot/releases/download/${VERSION}-stable/`;
const DIR = path.resolve(import.meta.dirname, '.engine');
/** The official builds, with the sha256 of each zip. */
const BUILDS = {
  x64: [`Godot_v${VERSION}-stable_linux.x86_64`, 'cadd3204e728a35d3f13adb7fd0d7902636b79f6b95c40c265eb73b6c35329e4'],
  arm64: [`Godot_v${VERSION}-stable_linux.arm64`, '5dd0d86405cf7e8adf79fb6377b38ba682a2846cb378ffe5364f38c01ad29b9d'],
};

const isRight = (file) => {
  try {
    return execFileSync(file, ['--headless', '--version'], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }).startsWith(`${VERSION}.stable`);
  } catch {
    return false;
  }
};

/** The one file with this name in a zip. */
function unzip(zip, name) {
  let end = zip.length - 22;
  while (end >= 0 && zip.readUInt32LE(end) !== 0x06054b50) end--;
  if (end < 0) throw new Error('not a zip file');
  let at = zip.readUInt32LE(end + 16);
  for (let left = zip.readUInt16LE(end + 10); left > 0; left--) {
    const length = zip.readUInt16LE(at + 28);
    if (zip.toString('utf8', at + 46, at + 46 + length) === name) {
      const head = zip.readUInt32LE(at + 42);
      const start = head + 30 + zip.readUInt16LE(head + 26) + zip.readUInt16LE(head + 28);
      const data = zip.subarray(start, start + zip.readUInt32LE(at + 20));
      return zip.readUInt16LE(at + 10) ? inflateRawSync(data) : data;
    }
    at += 46 + length + zip.readUInt16LE(at + 30) + zip.readUInt16LE(at + 32);
  }
  throw new Error(`${name} is not in the zip`);
}

export async function engine() {
  if (process.env.GODOT) return process.env.GODOT;
  const [name, sum] = (process.platform === 'linux' && BUILDS[process.arch]) || [];
  const own = name && path.join(DIR, name);
  for (const file of ['/Applications/Godot.app/Contents/MacOS/Godot', own, 'godot']) if (file && isRight(file)) return file;
  if (!name) throw new Error(`Install Godot ${VERSION} from https://godotengine.org/download, or say where it is with GODOT=<path>`);
  console.log(`fetching Godot ${VERSION}`);
  const answer = await fetch(`${FROM}${name}.zip`);
  if (!answer.ok) throw new Error(`${answer.status} for ${answer.url}`);
  const zip = Buffer.from(await answer.arrayBuffer());
  const is = createHash('sha256').update(zip).digest('hex');
  if (is !== sum) throw new Error(`${name}.zip is not the file it should be: ${is}`);
  mkdirSync(DIR, { recursive: true });
  writeFileSync(`${own}.new`, unzip(zip, name));
  chmodSync(`${own}.new`, 0o755);
  renameSync(`${own}.new`, own);
  if (!existsSync(own) || !isRight(own)) throw new Error(`${own} does not run here`);
  return own;
}
