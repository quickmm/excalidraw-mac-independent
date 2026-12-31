import {readFileSync} from 'node:fs';
import {webcrypto} from 'node:crypto';
import {inflateSync} from 'node:zlib';
import assert from 'node:assert/strict';
const test=JSON.parse(readFileSync('build/share-test.json','utf8'));
const b=Buffer.from(test.bytes,'base64');
function split(data){
  assert.equal(data.readUInt32BE(0),1);
  const chunks=[];
  for(let i=4;i<data.length;){
    const n=data.readUInt32BE(i);i+=4;
    assert(i+n<=data.length);
    chunks.push(data.subarray(i,i+n));i+=n;
  }
  return chunks;
}
const [meta,iv,content]=split(b);
assert.deepEqual(JSON.parse(meta),{version:2,encryption:'AES-GCM',compression:'pako@1'});
const keyText=test.url.split(',')[1];
assert.equal(keyText.length,22);
const key=await webcrypto.subtle.importKey('jwk',{alg:'A128GCM',ext:true,k:keyText,key_ops:['decrypt'],kty:'oct'},{name:'AES-GCM'},false,['decrypt']);
const opened=await webcrypto.subtle.decrypt({name:'AES-GCM',iv},key,content);
const [header,scene]=split(inflateSync(Buffer.from(opened)));
assert.equal(JSON.parse(header),null);
assert.equal(JSON.parse(scene).type,'excalidraw');
assert(JSON.parse(scene).elements.length>=10);
console.log('PASS: offline Excalidraw v2 decoding with Web Crypto and zlib');
