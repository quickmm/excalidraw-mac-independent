// Run from the repository root. The default command is read-only.
// --apply prepares a candidate. No credentials, Git writes or release uploads here.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import {appendFileSync, mkdtempSync, readFileSync, rmSync, writeFileSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join, resolve} from 'node:path';
import {fileURLToPath} from 'node:url';

const editor = '@excalidraw/excalidraw';
const registry = 'https://registry.npmjs.org/';
const stable = /^(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})\.(0|[1-9]\d{0,8})$/;
const sri = /^sha512-[A-Za-z0-9+/]{86}==$/;
const json = value => JSON.stringify(value, null, 2) + '\n';
const read = file => readFileSync(file, 'utf8');

function version(value) {
  assert(typeof value === 'string' && stable.test(value), 'Expected a stable three-part version');
  return value.split('.').map(Number);
}

export function newer(current, candidate) {
  const old = version(current);
  const next = version(candidate);
  for (let i = 0; i < 3; ++i) {
    if (next[i] !== old[i]) return next[i] > old[i];
  }
  return false;
}

export async function latest() {
  const result = await fetch(registry + '@excalidraw%2fexcalidraw/latest', {
    redirect: 'error', signal: AbortSignal.timeout(25000),
  });
  if (!result.ok) throw Error('npm latest request failed (HTTP ' + result.status + ')');
  const pkg = await result.json();
  assert.equal(pkg.name, editor);
  version(pkg.version);
  assert.equal(pkg.dist.tarball, registry + editor + '/-/excalidraw-' + pkg.version + '.tgz');
  assert(sri.test(pkg.dist.integrity), 'Missing npm SHA-512 integrity');
  return pkg;
}

// Resolve in a fresh directory containing only the manifests. No local dependency
// tree, lifecycle scripts, project .npmrc, or package-provided binaries participate.
function resolveLock(pkg, lock) {
  const cwd = mkdtempSync(join(tmpdir(), 'excalidraw-lock-'));
  try {
    writeFileSync(join(cwd,'package.json'), json(pkg));
    writeFileSync(join(cwd,'package-lock.json'), json(lock));
    // Older npm versions lack the source-type flags. Disable Git there too.
    // In either case checkLock rejects every non-registry result before npm ci.
    const supported = execFileSync('npm', ['config', 'get', 'allow-git'],
      {cwd, encoding: 'utf8'}).trim() !== 'undefined';
    const sources = supported
      ? ['--allow-git=none', '--allow-file=none', '--allow-directory=none', '--allow-remote=none']
      : ['--git=/usr/bin/false'];
    execFileSync('npm', [
      'install', '--package-lock-only', '--ignore-scripts', '--no-audit', '--no-fund',
      '--registry=' + registry, ...sources,
    ], {cwd, timeout: 180000});
    return JSON.parse(read(join(cwd, 'package-lock.json')));
  } finally {
    rmSync(cwd, {recursive:true, force:true});
  }
}

function checkLock(lock, pkg, release) {
  assert.equal(lock.lockfileVersion, 3);
  assert.equal(lock.version, pkg.version);
  assert.equal(lock.packages[''].version, pkg.version);
  assert.deepEqual(lock.packages[''].dependencies, pkg.dependencies);
  assert.deepEqual(lock.packages[''].devDependencies, pkg.devDependencies);
  const record = lock.packages['node_modules/' + editor];
  assert.equal(record.version, release.version);
  assert.equal(record.resolved, release.dist.tarball);
  assert.equal(record.integrity, release.dist.integrity);
  for (const [location, entry] of Object.entries(lock.packages)) {
    if (!location) continue;
    assert(entry.resolved?.startsWith(registry) && sri.test(entry.integrity),
      'Only integrity-pinned npm registry packages may be released automatically');
  }
}

function bumpPlist(text, from, to, editorVersion) {
  const short = /(<key>CFBundleShortVersionString<\/key>\s*<string>)([^<]+)(<\/string>)/;
  const build = /(<key>CFBundleVersion<\/key>\s*<string>)(\d+)(<\/string>)/;
  assert.equal(text.match(short)?.[2], from, 'Info.plist and package.json disagree');
  const number = Number(text.match(build)?.[2]);
  assert(Number.isSafeInteger(number + 1) && number > 0, 'Invalid CFBundleVersion');
  return text.replace(short, (_,a,b,c) => a + to + c)
    .replace(build, (_,a,b,c) => a + (number + 1) + c)
    .replace(/(<key>ExcalidrawEditorVersion<\/key>\s*<string>)[^<]*(<\/string>)/,
      (_,a,b) => a + editorVersion + b);
}

function releaseNotes(app, last, next) {
  return [
    'Excalidraw 独立 Mac 客户端 ' + app, '',
    '内置白板编辑器已从 ' + last + ' 升级到 ' + next + ' 正式版。',
    '更新后仍可打开原来的 .excalidraw 文件。安装前请先保存正在编辑的画稿。', '',
    '- [查看编辑器 ' + next + ' 的发布说明](https://github.com/excalidraw/excalidraw/releases/tag/v' + next + ')',
    '- [对比这两个版本的改动](https://github.com/excalidraw/excalidraw/compare/v' + last + '...v' + next + ')',
    '- [查看 npm 发布包](https://www.npmjs.com/package/@excalidraw/excalidraw/v/' + next + ')', '',
  ].join('\n');
}

// Construct the exact allowlist in memory and validate before writing anything.
export function candidate(files, release, resolveDependencies = resolveLock) {
  const pkg = JSON.parse(files['package.json']);
  const from = pkg.dependencies[editor], to = release.version;
  if (!newer(from, to)) return null;
  const oldApp = pkg.version;
  const [major, minor, patch] = version(oldApp);
  pkg.version = [major, minor, patch + 1].join('.');
  version(pkg.version);
  pkg.dependencies[editor] = to;
  const lock = resolveDependencies(pkg, JSON.parse(files['package-lock.json']));
  checkLock(lock, pkg, release);
  assert(files['Guide.txt'].startsWith('Excalidraw ' + oldApp), 'Stale user guide');
  return {
    'package.json': json(pkg),
    'package-lock.json': json(lock),
    'Info.plist': bumpPlist(files['Info.plist'], oldApp, pkg.version, to),
    'Guide.txt': files['Guide.txt'].replace('Excalidraw ' + oldApp, 'Excalidraw ' + pkg.version),
    'README.md': files['README.md'].replaceAll('Excalidraw ' + from, 'Excalidraw ' + to)
      .replaceAll('Excalidraw for Mac ' + oldApp, 'Excalidraw for Mac ' + pkg.version),
    'RELEASE_NOTES.md': releaseNotes(pkg.version, from, to),
  };
}

export function digest(files) {
  return createHash('sha256').update(JSON.stringify(files)).digest('hex');
}

function output(key, value) {
  if (process.env.GITHUB_OUTPUT) appendFileSync(process.env.GITHUB_OUTPUT, key + '=' + value + '\n');
}

async function run(args) {
  assert(args.length === 0 || (args.length === 1 && args[0] === '--apply'),
    'Usage: node Tools/upstream.mjs [--apply]');
  const pkg = JSON.parse(read('package.json'));
  const current = pkg.dependencies[editor];
  const release = await latest();
  const available = newer(current, release.version);
  console.log('内置编辑器 ' + current + '，npm 正式版 ' + release.version);
  output('available', available);
  output('version', release.version);
  if (!args.length) {
    if (process.env.GITHUB_STEP_SUMMARY) {
      const status = available ? '发现新版本，等待构建和测试。' : '没有更高的正式版本。';
      appendFileSync(process.env.GITHUB_STEP_SUMMARY,
        '内置编辑器 ' + current + '，npm 正式版 ' + release.version + '。' + status + '\n');
    }
    return;
  }
  if (process.env.EXPECTED_EDITOR) {
    assert.equal(release.version, process.env.EXPECTED_EDITOR, 'npm release changed. Retry the workflow.');
    assert(available, 'Editor is no longer newer');
  }
  if (!available) return;
  const names = ['package.json', 'package-lock.json', 'Info.plist', 'Guide.txt', 'README.md'];
  const updated = candidate(Object.fromEntries(names.map(name => [name,read(name)])), release);
  const hash = digest(updated);
  if (process.env.EXPECTED_DIGEST) {
    assert.equal(hash, process.env.EXPECTED_DIGEST, 'Candidate differs from tested contents');
  }
  for (const [file, text] of Object.entries(updated)) writeFileSync(file, text);
  output('digest', hash);
  console.log('候选版本已准备完毕，请执行构建和测试。');
}

if (process.argv[1] && fileURLToPath(import.meta.url) === resolve(process.argv[1])) {
  await run(process.argv.slice(2));
}
