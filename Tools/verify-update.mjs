import {createPublicKey,verify} from 'node:crypto';
import {readFileSync} from 'node:fs';
import assert from 'node:assert/strict';
const [archive,signature]=process.argv.slice(2);
const x=Buffer.from(process.env.SPARKLE_PUBLIC_KEY,'base64').toString('base64url');
const key=createPublicKey({format:'jwk',key:{kty:'OKP',crv:'Ed25519',x}});
assert(verify(null,readFileSync(archive),key,Buffer.from(signature,'base64')),
  'The release signature does not match the public key included in the app.');
