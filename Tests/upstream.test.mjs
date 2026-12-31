import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {test} from 'node:test';
import {candidate, digest, latest, newer} from '../Tools/upstream.mjs';

const editor = '@excalidraw/excalidraw';
const fixture = {
  name: editor, version:'0.19.0',
  dist:{
    tarball:'https://registry.npmjs.org/@excalidraw/excalidraw/-/excalidraw-0.19.0.tgz',
    integrity:'sha512-' + 'a'.repeat(86) + '==',
  },
};
const pkg = {version:'1.1.0', dependencies:{[editor]:'0.18.1'}};
const input = {
  'package.json':JSON.stringify(pkg),
  'package-lock.json':'{}',
  'Info.plist':'<key>CFBundleShortVersionString</key><string>1.1.0</string>\n' +
    '<key>CFBundleVersion</key><string>4</string>\n' +
    '<key>ExcalidrawEditorVersion</key><string>0.18.1</string>',
  'Guide.txt':'Excalidraw 1.1.0  ·  Mac 使用与分享说明',
  'README.md':'内置 Excalidraw 0.18.1。'
};

function syntheticLock(manifest) {
  return {version: manifest.version, lockfileVersion:3, packages:{
    '':manifest,
    ['node_modules/' + editor]: {version:fixture.version,
      resolved:fixture.dist.tarball, integrity:fixture.dist.integrity}
  }};
}

test('stable numeric version order, no downgrades or untrusted values', () => {
  assert(newer('0.9.10', '0.10.0'));
  assert(newer('0.19.9', '0.19.10'));
  assert(!newer('1.1.0', '1.0.999'));
  for (const version of ['0.20.0-next.2','latest','1.1','1.2.3\nother=true','2.0.0+3','01.2.3']) {
    assert.throws(() => newer('0.18.1',version));
  }
  for (const version of ['0.18.0','0.18.1']) {
    assert.equal(candidate(input, {version}, () => assert.fail('Unexpected npm install')), null);
  }
});

test('npm stable endpoint checks package identity, metadata and HTTP status', async t => {
  const fetch = t.mock.method(globalThis, 'fetch');
  const metadata = (reply,status=200) => fetch.mock.mockImplementationOnce(
    () => Response.json(reply,{status}));
  metadata(fixture);
  assert.deepEqual(await latest(), fixture);
  for (const change of [
    {version:'1.0.0-alpha'}, {name:'excalidraw-test'},
    {dist:{...fixture.dist, tarball:'https://invalid.example/not-npm.tgz'}},
    {dist:{...fixture.dist, integrity:'missing'}}
  ]) {
    metadata({...fixture,...change});
    await assert.rejects(() => latest());
  }
  metadata({}, 502);
  await assert.rejects(() => latest(), /HTTP 502/);
});

test('candidate version numbers, release notes, file allowlist and deterministic digest', () => {
  const files = candidate(input, fixture, syntheticLock);
  assert.deepEqual(Object.keys(files).sort(),[...Object.keys(input),'RELEASE_NOTES.md'].sort());
  assert.equal(JSON.parse(files['package.json']).dependencies[editor],fixture.version);
  assert.equal(JSON.parse(files['package-lock.json']).version,'1.1.1');
  assert.match(files['Info.plist'],/CFBundleVersion<\/key><string>5</);
  assert.match(files['Info.plist'],/ExcalidrawEditorVersion<\/key><string>0\.19\.0</);
  assert(files['Guide.txt'].startsWith('Excalidraw 1.1.1'));
  assert(files['README.md'].includes('0.19.0'));
  assert(files['RELEASE_NOTES.md'].includes('compare/v0.18.1...v0.19.0'));
  assert.equal(digest(files), digest(candidate(input,fixture,syntheticLock)));
  assert.notEqual(digest(files), digest({...files, 'Info.plist':'other'}));
});

test('fail closed on metadata conflicts and nonregistry lock dependencies', () => {
  assert.throws(() => candidate({...input,'Info.plist':''},fixture,syntheticLock));
  assert.throws(() => candidate(input,fixture,p => {
    const lock = syntheticLock(p);
    lock.packages['node_modules/' + editor].integrity='sha512-' + 'b'.repeat(86) + '==';
    return lock;
  }));
  assert.throws(() => candidate(input,fixture,p => {
    const lock = syntheticLock(p);
    lock.packages['node_modules/other']={resolved:'file:local', integrity:fixture.dist.integrity};
    return lock;
  }));
});

test('installed project manifests agree and support a future bump', () => {
  const current = Object.fromEntries(Object.keys(input).map(name =>
    [name, readFileSync(new URL('../' + name,import.meta.url),'utf8')]));
  const manifest=JSON.parse(current['package.json']);
  const lock=JSON.parse(current['package-lock.json']);
  assert.equal(lock.version, manifest.version);
  assert.equal(lock.packages['node_modules/' + editor].version, manifest.dependencies[editor]);
  const next = {version:'999999999.0.0', dist:{...fixture.dist}};
  const files = candidate(current, next, p => {
    const temp=syntheticLock(p);
    temp.packages['node_modules/' + editor].version = next.version;
    return temp;
  });
  assert(files['Guide.txt'].includes(JSON.parse(files['package.json']).version));
});
