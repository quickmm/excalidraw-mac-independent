import {execFileSync} from 'node:child_process';
import {readFileSync} from 'node:fs';

const plist = process.argv[2];
const pkg = JSON.parse(readFileSync('package.json'));
const editor = JSON.parse(readFileSync('node_modules/@excalidraw/excalidraw/package.json')).version;
if (pkg.dependencies['@excalidraw/excalidraw'] !== editor) {
  throw Error('Installed editor does not match package.json. Reinstall with npm ci.');
}
function string(key, value) {
  execFileSync('/usr/bin/plutil', ['-replace', key, '-string', value, plist]);
}
function secureURL(value) {
  const url = new URL(value);
  if (url.protocol !== 'https:' || url.username || url.password || url.hash || url.search)
    throw Error('Public update endpoints must use HTTPS and contain no credentials, query or fragment.');
  return url.href;
}
const {SPARKLE_FEED_URL: feed, SPARKLE_PUBLIC_KEY: key, SPARKLE_RELEASES_URL: releases} = process.env;
string('ExcalidrawEditorVersion', editor);
if (feed || key) {
  if (!feed || !key) throw Error('Set SPARKLE_FEED_URL and SPARKLE_PUBLIC_KEY together.');
  const bytes = Buffer.from(key, 'base64');
  if (bytes.length !== 32 || bytes.toString('base64') !== key || bytes.every(x => !x))
    throw Error('Invalid SPARKLE_PUBLIC_KEY. Use only the 32-byte public key in Base64.');
  string('SUFeedURL', secureURL(feed));
  string('SUPublicEDKey', key);
} else {
  console.log('No Sparkle feed configured. Building without automatic client updates.');
}
if (releases) string('ExcalidrawReleasesURL', secureURL(releases));
