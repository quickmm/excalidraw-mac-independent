import fs from 'node:fs';
import path from 'node:path';
import {build} from 'esbuild';

const read = filename => fs.readFileSync(filename, 'utf8');
const dir = 'build/Web';
const engine = 'node_modules/@excalidraw/excalidraw/dist/prod';
fs.mkdirSync(dir, {recursive:true});
for (const name of ['index.html','desk.css','start.js']) fs.copyFileSync('Web/'+name, dir+'/'+name);
fs.copyFileSync(engine+'/index.css',dir+'/editor.css');
for (const family of fs.readdirSync(engine+'/fonts')) {
  if (family !== 'Liberation') fs.cpSync(engine+'/fonts/'+family, dir+'/fonts/'+family, {recursive:true});
}
const result = await build({
  entryPoints:['Web/desk.jsx'],bundle:true,minify:true,metafile:true,legalComments:'eof',
  format:'iife',target:'safari16',outfile:dir+'/desk.js',conditions:['production'],
  define:{'__DESK_TESTING__':JSON.stringify(process.argv[2]==='test'),'process.env.NODE_ENV':'"production"','import.meta.url':'"desk://local/desk.js"'},
  loader:{'.svg':'dataurl'},
  logLevel:'warning'
});
const used = new Set(Object.keys(result.metafile.inputs).filter(k=>k.startsWith('node_modules/'))
  .map(file=>file.match(/^(.*node_modules\/(?:@[^/]+\/)?[^/]+)/)[1]));
const notices = [read('LICENSE'), read('Tools/IconNotice.txt'), read('Tools/FontNotices.txt')];
const included = new Set();
for(const folder of [...used].sort()){
  const pkg = JSON.parse(read(path.join(folder,'package.json')));
  const heading = pkg.name+' '+pkg.version;
  if(included.has(heading)) continue;
  included.add(heading);
  const names=fs.readdirSync(folder).filter(s=>/^(licen[cs]e|copying|notice)(\.|-|$)/i.test(s) && fs.statSync(path.join(folder,s)).isFile());
  let license=names.map(s=>read(path.join(folder,s))).join('\n');
  if (!license) {
    const author = pkg.name.startsWith('@radix-ui/')?'2022 WorkOS':
      ['strictdom','fastdom'].includes(pkg.name)?'Wilson Page':null;
    if(pkg.name==='@excalidraw/excalidraw') license=read('Tools/Excalidraw-LICENSE.txt');
    else if(author && pkg.license==='MIT') license=read('LICENSE').replace('2026 SketchDesk contributors',author);
    else throw Error('Check license for '+heading);
  }
  notices.push(heading+'\n'+license);
}
fs.writeFileSync('build/Notices.txt', notices.join('\n\n'+'─'.repeat(56)+'\n\n'));
console.log('Web bundle, fonts and '+included.size+' package notices ready.');
