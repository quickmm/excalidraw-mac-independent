// Offline integration test using a disposable signing identity and dummy data.
// This fixture is never packaged. No user keychain access or network needed.
import {generateKeyPairSync} from 'node:crypto';
import {mkdtempSync,writeFileSync,readFileSync,rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {execFileSync} from 'node:child_process';
import assert from 'node:assert/strict';
const dir=mkdtempSync(join(tmpdir(),'mac-release-check-'));
const {privateKey,publicKey}=generateKeyPairSync('ed25519');
const secret=Buffer.from(privateKey.export({format:'jwk'}).d,'base64url').toString('base64');
const pub=Buffer.from(publicKey.export({format:'jwk'}).x,'base64url').toString('base64');
const version=JSON.parse(readFileSync('package.json')).version;
try {
  const archive=join(dir,'Excalidraw-'+version+'.dmg');
  writeFileSync(archive,'test only');
  execFileSync('python3',['Tools/sign-release.py',dir,'--repository','example/independent-client'],{
    env:{...process.env,SPARKLE_PUBLIC_KEY:pub},input:secret,stdio:['pipe','inherit','inherit']
  });
  const xml=readFileSync(join(dir,'appcast.xml'),'utf8');
  assert(xml.includes('<sparkle:bundleIdentifier>com.sketchdesk.mac</sparkle:bundleIdentifier>'));
  assert(xml.includes('/releases/download/v'+version+'/Excalidraw-'+version+'.dmg'));
  assert(xml.includes('sparkle:edSignature='));
  assert(!xml.includes(secret));
  assert(xml.includes('sparkle:minimumSystemVersion>13.0'));
  console.log('Signed feed test passed.');
} finally {rmSync(dir,{recursive:true,force:true})}
