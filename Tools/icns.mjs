import {readFileSync,writeFileSync} from 'node:fs';
function block(type,bytes) {
  const entry=Buffer.alloc(8);
  entry.write(type);entry.writeUInt32BE(8+bytes.length,4);
  return Buffer.concat([entry,bytes]);
}
const sizes={icp4:16,icp5:32,icp6:64,ic07:128,ic08:256,ic09:512,ic10:1024,ic11:32,ic12:64,ic13:256,ic14:512};
const chunks=Object.entries(sizes).map(([id,size])=>{
  const scale=(id.startsWith('ic1')||size===64)?2:1;
  const n=size/scale;
  return block(id,readFileSync('build/Excalidraw.iconset/icon_'+n+'x'+n+(scale===2?'@2x':'')+'.png'));
});
writeFileSync(process.argv[2],block('icns',Buffer.concat(chunks)));
