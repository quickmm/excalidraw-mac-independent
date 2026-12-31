import logo from '../Tools/Excalidraw.svg';
import React, {useState, useRef, useEffect} from 'react';
import {createRoot} from 'react-dom/client';
import {createPortal} from 'react-dom';
import {Excalidraw, MainMenu, serializeAsJSON, exportToBlob, exportToSvg, convertToExcalidrawElements, hashElementsVersion, CaptureUpdateAction} from '@excalidraw/excalidraw';
import {deflate} from 'pako';
import {readFlow,applyFlow,focusFlow,sidebarView,FlowError} from './flowScene.mjs';

const paths={
  sparkles:'M10 3c.5 5.8 2.9 8.3 8 9-5.1.6-7.5 3.1-8 9-.7-5.9-3-8.4-8-9 5-.7 7.3-3.2 8-9ZM19 2v6m-3-3h6m-2 11v5m-2.5-2.5h5',
  share:'M12 15V3m-4 4 4-4 4 4M7 10H5a2 2 0 0 0-2 2v7a2 2 0 0 0 2 2h14a2 2 0 0 0 2-2v-7a2 2 0 0 0-2-2h-2',
  file:'M6 3h8l5 5v12a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1ZM14 3v6h5M9 14h6M9 17h4',
  save:'M4 4h13l3 3v13H4zM8 4v6h8V4M8 20v-6h8v6',
  folder:'M3 19V6a2 2 0 0 1 2-2h5l2 3h7a2 2 0 0 1 2 2v2H6L3 19h16l3-8h-2',
  sample:'M3 5h7v6H3zM14 14h7v6h-7zM14 8h3.5v3M10 17H6.5v-3',
  copy:'M9 7h9a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H9a2 2 0 0 1-2-2V9a2 2 0 0 1 2-2ZM4 16V5a2 2 0 0 1 2-2h9M8 18l5-5 3 3 1-1 3 3',
  link:'M10 13a5 5 0 0 0 7 0l3-3a5 5 0 0 0-7-7l-2 2M14 11a5 5 0 0 0-7 0l-3 3a5 5 0 0 0 7 7l2-2',
  image:'M5 4h14a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2ZM3 17l6-6 5 5 3-3 4 4M16 8a1 1 0 1 1-2 0 1 1 0 0 1 2 0',
  arrow:'M12 4v11m-4-4 4 4 4-4M4 16v4h16v-4',
  vector:'M3 4h5v5H3zM16 15h5v5h-5zM8 6h3a7 7 0 0 1 7 7v2M6 9v3a6 6 0 0 0 6 6h4',
  new:'M5 12h14M12 5v14'
};
function Icon({name,size=18}){return <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true"><path d={paths[name]}/></svg>}
function FlowButton(){
  return <button className="flow-action" onClick={()=>notify('aiFlow')} aria-label="AI 流程图" title="打开或收起右侧 AI 对话（⇧⌘F）"><Icon name="sparkles" size={17}/><span>AI 流程图</span></button>
}
const shareItems=[
  ['copy','复制为图片','可直接粘贴到微信或文档','copy','⇧⌘C'],
  ['link','创建分享链接','上传加密快照，在浏览器打开','link'],
  null,
  ['sharePNG','分享 PNG 图片','通过隔空投送、信息等发送','share'],
  ['shareFile','分享可编辑文件','包含图片的 .excalidraw 画稿','file'],
  null,
  ['png','导出 PNG 图片',null,'image','⇧⌘E'],
  ['svg','导出 SVG 矢量图',null,'vector']
];
function Share(){
  const [rect,setRect]=useState(null);
  const anchor=useRef(null);
  useEffect(()=>{
    const close=()=>setRect(null);
    const key=e=>{if(e.key==='Escape' && rect){e.preventDefault();e.stopPropagation();close();anchor.current?.focus()}};
    addEventListener('keydown',key,true); addEventListener('resize',close);
    return ()=>{removeEventListener('keydown',key,true);removeEventListener('resize',close)};
  },[rect]);
  return <>
    <button ref={anchor} className="desk-action" aria-label="分享" title="分享" aria-expanded={!!rect} onClick={()=>setRect(anchor.current.getBoundingClientRect())}><Icon name="share" size={16}/><span>分享</span></button>
    {rect&&createPortal(<div className="desk-shade" onPointerDown={e=>{if(e.target===e.currentTarget)setRect(null)}}>
      <div className="desk-pop" role="group" aria-label="分享画稿" style={{top:rect.bottom+10,right:innerWidth-rect.right}}>
        {shareItems.map((row,i)=>row?<button key={row[0]} onClick={()=>{setRect(null);notify(row[0])}}>
          <Icon name={row[3]} size={19}/><span>{row[1]}{row[2]&&<small>{row[2]}</small>}</span>{row[4]&&<kbd>{row[4]}</kbd>}
        </button>:<hr key={i}/>)}
      </div></div>,document.body)}
  </>
}
function Welcome(){
  return <div className="desk-start">
    <img src={logo} alt="" className="desk-logo" width="96" height="96" draggable={false}/>
    <h1>Excali<span>draw</span></h1>
    <p>选择上方工具开始绘制，或拖入现有画稿</p>
    <div className="actions">
      <FlowButton/>
      <button onClick={()=>notify('open')}><Icon name="folder"/>打开画稿</button>
      <button onClick={sample}><Icon name="sample"/>试试示例</button>
    </div>
  </div>
}
let api, tipVisible = true, hideTip=()=>{}, lastMark, timer;
let chatOpen=false, lastSelection='', chatTimer, lastCommit, resizeTimer;
let editorWidth=innerWidth, panelPan=null;
async function sample(){
  if (!api || api.getSceneElements().length) return;
  const characters = "从灵感到发布记录想法画出原型分享成果收集反馈，再试一次";
  await document.fonts.load('24px Xiaolai',characters).catch(()=>[]);
  if (api.getSceneElements().length) return;
  const common={strokeWidth:2,roughness:1,roundness:{type:3}};
  const nodes=[
    {type:'text',x:10,y:0,text:'从灵感到发布',fontSize:34,strokeColor:'#332d55'},
    {type:'line',x:6,y:55,points:[[0,0],[116,-4],[212,0]],strokeColor:'#ad97fc',strokeWidth:4},
    ...['记录想法','画出原型','分享成果'].map((text,i)=>({
      type:'rectangle',id:'step'+i,x:i*290,y:121,width:175,height:92,...common,
      strokeColor:['#6741d9','#087f5b','#c56716'][i],
      backgroundColor:['#e5dbff','#c3fae8','#ffec99'][i],fillStyle:'solid',
      label:{text,fontSize:24,strokeColor:'#2d2a40'}
    })),
    ...[0,1].map(i=>({type:'arrow',x:i*290+183,y:167,points:[[0,0],[99,0]],strokeColor:'#51467d',
      start:{id:'step'+i},end:{id:'step'+(i+1)},endArrowhead:'arrow'})),
    {type:'arrow',x:670,y:232,points:[[0,0],[-30,65],[-295,72],[-556,66],[-584,0]],strokeColor:'#9177df',strokeStyle:'dashed',roundness:{type:2}},
    {type:'text',x:315,y:327,text:'收集反馈，再试一次',fontSize:19,strokeColor:'#6741d9'}
  ];
  const elements=convertToExcalidrawElements(nodes);
  api.updateScene({elements,captureUpdate:CaptureUpdateAction.IMMEDIATELY});
  api.scrollToContent(elements,{fitToContent:true,animate:false,viewportZoomFactor:0.75});
  hideTip();
}
function scene(){
  return {elements:api.getSceneElements(),appState:api.getAppState(),files:api.getFiles()};
}
function json(){const {elements,appState,files}=scene();return serializeAsJSON(elements,appState,files,'local')}
function fingerprint(elements,s){
  return [hashElementsVersion(elements),s.viewBackgroundColor,s.gridSize,s.gridStep,s.gridModeEnabled].join('/');
}
function change(elements,s){
  if (document.body.classList.contains('dark')!==(s.theme==='dark')) {
    document.body.classList.toggle('dark',s.theme==='dark');
    notify('theme',s.theme);
  }
  if(tipVisible && (elements.some(e=>!e.isDeleted)||s.activeTool.type!=='selection'||s.openSidebar||s.openMenu||s.viewBackgroundColor!=='#ffffff'))hideTip();
  if(s.isLoading || !api) return;
  const mark=fingerprint(elements,s);
  if (chatOpen) {
    const selection=JSON.stringify(s.selectedElementIds);
    if (selection!==lastSelection || mark!==lastMark) {
      lastSelection=selection;
      clearTimeout(chatTimer);
      chatTimer=setTimeout(()=>notify('flowChanged'),160);
    }
  }
  if(lastMark===undefined){
    editorWidth=innerWidth;lastMark=mark;window.editorReady=true;notify('ready');
  }else if(lastMark!==mark){
    lastMark=mark;notify('modified');
    clearTimeout(timer); timer=setTimeout(()=>notify('backup',json()),650);
  }
}
function Editor({initialData}){
  const [welcome,setWelcome]=useState(!initialData.elements?.length);
  hideTip=()=>{tipVisible=false;setWelcome(false)};
  return <>
    <Excalidraw langCode="zh-CN" initialData={initialData} excalidrawAPI={a=>api=a} onChange={change}
      handleKeyboardGlobally autoFocus validateEmbeddable={false} aiEnabled={false}
      generateIdForFile={async()=>crypto.randomUUID?.() || Array.from(crypto.getRandomValues(new Uint8Array(20)),b=>b.toString(16).padStart(2,'0')).join('')}
      onLibraryChange={items=>notify('library',JSON.stringify(items))}
      UIOptions={{canvasActions:{loadScene:false,saveToActiveFile:false,export:false,saveAsImage:false,toggleTheme:true}}}
      renderTopRightUI={()=><div className="desk-tools"><FlowButton/><Share/></div>}>
      <MainMenu>
        {[['new','新建画稿','new','⌘N'],['open','打开画稿…','folder','⌘O'],['save','保存画稿','save','⌘S'],['png','导出 PNG…','image','⇧⌘E'],['svg','导出 SVG…','vector','']].map(([action,label,icon,key])=>
          <MainMenu.Item key={action} onSelect={()=>notify(action)} icon={<Icon name={icon}/>} shortcut={key}>{label}</MainMenu.Item>)}
        <MainMenu.Item onSelect={()=>notify('aiFlow')} icon={<Icon name="sparkles"/>} shortcut="⇧⌘F">AI 流程图对话</MainMenu.Item>
        <MainMenu.Separator/>
        <MainMenu.DefaultItems.SearchMenu/><MainMenu.DefaultItems.CommandPalette/>
        <MainMenu.DefaultItems.Help/><MainMenu.DefaultItems.ClearCanvas/>
        <MainMenu.Separator/><MainMenu.DefaultItems.ToggleTheme/><MainMenu.DefaultItems.ChangeCanvasBackground/>
      </MainMenu>
    </Excalidraw>
    <div className="compact-flow"><FlowButton/></div>
    {welcome&&<Welcome/>}
  </>
}
function render(raw,library,dark){
  const input=raw?JSON.parse(raw):{elements:[]};
  let libraryItems=[];
  try{libraryItems=JSON.parse(library)}catch{}
  const data={elements:input.elements,files:input.files||{},libraryItems,
    appState:{...input.appState,theme:dark?'dark':'light',isLoading:false,viewModeEnabled:false,zenModeEnabled:false},
    scrollToContent:true};
  createRoot(document.getElementById('root')).render(<Editor initialData={data}/>);
}
function to64(bytes) {
  let s='';for(let i=0;i<bytes.length;i+=16384)s+=String.fromCharCode(...bytes.subarray(i,i+16384));
  return btoa(s);
}
function compressedSnapshot({elements,appState,files}) {
  if(elements.some(e=>e.type==='image'))throw Error('这张画稿包含图片，请选择「分享可编辑文件」保留全部图片，或直接分享 PNG。');
  const encoder=new TextEncoder();
  const data=encoder.encode(serializeAsJSON(elements,appState,files,'database'));
  const bytes=new Uint8Array(16+data.length), view=new DataView(bytes.buffer);
  view.setUint32(0,1);view.setUint32(4,4);bytes.set(encoder.encode('null'),8);
  view.setUint32(12,data.length);bytes.set(data,16);
  return to64(deflate(bytes));
}
async function output(type){
  if(document.activeElement?.matches('textarea,input,[contenteditable=true]')){
    document.activeElement.blur();
    await nextFrame();
  }
  if(type==='file')return json();
  const content=scene();
  if(!content.elements.length) throw Error('画布还是空的，先画点什么吧。');
  if(type==='link')return compressedSnapshot(content);
  const options={...content,appState:{...content.appState,exportWithDarkMode:false,exportBackground:true,exportEmbedScene:false},exportPadding:28};
  if(type==='svg')return new XMLSerializer().serializeToString(await exportToSvg(options));
  const blob=await exportToBlob({...options,mimeType:'image/png',getDimensions:(w,h)=>{
    const scale=Math.min(2,6000/Math.max(w,h),Math.sqrt(15000000/(w*h)));
    return {width:Math.max(1,Math.ceil(w*scale)),height:Math.max(1,Math.ceil(h*scale)),scale};
  }});
  return to64(new Uint8Array(await blob.arrayBuffer()));
}
addEventListener('pointerdown',e=>{
  if(tipVisible&&e.target instanceof HTMLCanvasElement)hideTip();
},true);
addEventListener('drop',async e=>{
  const file=e.dataTransfer.files[0];
  if(file && /\.excalidraw$/i.test(file.name)){
    e.stopImmediatePropagation();e.preventDefault();
    if(file.size>100*1024*1024){toast('画稿大于 100 MB');return}
    notify('import',await file.text());
  }
},true);
function toast(message){api?.setToast({message,duration:3500,closable:true})}
function undo(shiftKey){
  if(document.activeElement?.matches('textarea,input,[contenteditable=true]')) document.execCommand(shiftKey?'redo':'undo');
  else document.querySelector('.excalidraw canvas')?.dispatchEvent(new KeyboardEvent('keydown',{
    code:'KeyZ',key:shiftKey?'Z':'z',metaKey:true,shiftKey,bubbles:true,cancelable:true
  }));
}
function setFlowOpen(open) {
  chatOpen=open;
  document.body.classList.toggle('flow-open',open);
  if (!open) clearTimeout(chatTimer);
  resizeEditor();
}
function resizeEditor() {
  clearTimeout(resizeTimer);
  resizeTimer=setTimeout(()=>{
    if (!api || !window.editorReady) return;
    api.refresh();
    const state=api.getAppState();
    const ids=Object.keys(state.selectedElementIds).filter(k=>state.selectedElementIds[k]);
    const step=ids.length===1 ? api.getSceneElements().find(e=>e.id===ids[0]) : null;
    const next=sidebarView(state,editorWidth,innerWidth,chatOpen,step,panelPan);
    editorWidth=innerWidth;
    panelPan=next.anchor;
    // Refresh the responsive toolbar after WKWebView changes width. Never fit a
    // diagram, change zoom, or add an undo step in response to a sidebar resize.
    const appState=state.scrollX===next.scrollX ? {} : {scrollX:next.scrollX};
    api.updateScene({appState,captureUpdate:CaptureUpdateAction.NEVER});
  },110);
}
addEventListener('resize',resizeEditor);
// WebKit may pause animation frames in an occluded or minimized window. A hidden
// board must still finish edits, unlock the chat controls, and allow saving.
const nextFrame = ()=>new Promise(resolve=>{
  let frame;
  const fallback=setTimeout(()=>{cancelAnimationFrame(frame);resolve()},160);
  frame=requestAnimationFrame(()=>{
    frame=requestAnimationFrame(()=>{clearTimeout(fallback);resolve()});
  });
});
const sceneMark = ()=>fingerprint(api.getSceneElements(),api.getAppState());
async function flow(action,target='',revision='',raw='',direction='TB',commit='') {
  try {
    if (!api || !window.editorReady) throw new FlowError('请等待画布加载完成。');
    if (action==='undo') {
      if (!lastCommit || commit!==lastCommit.id || lastCommit.mark!==sceneMark() ||
          document.activeElement?.matches('textarea,input,[contenteditable=true]')) {
        throw new FlowError('画布已有其他修改。请在画布上用 ⌘Z 逐步撤销。');
      }
      const old=lastCommit;
      lastCommit=null;
      undo(false);
      await nextFrame();
      if (old.mark===sceneMark()) throw new FlowError('请点一下画布后按 ⌘Z 撤销。');
      target=old.before;
    }
    if (action==='apply') {
      const info=await applyFlow(api,JSON.parse(raw),direction,target,revision);
      hideTip();
      lastCommit={id:commit,before:target,mark:sceneMark()};
      return JSON.stringify({info,undo:commit});
    }
    const active=readFlow(api.getSceneElements(),api.getAppState().selectedElementIds,target);
    if (action==='locate' && active) {
      panelPan=null;
      focusFlow(api,active.elements);
    }
    const canUndo=lastCommit && lastCommit.mark===sceneMark() && lastCommit.id;
    return JSON.stringify({info:active?.info || null,undo:canUndo || ''});
  } catch(e) {
    return JSON.stringify({failure:e instanceof FlowError ? e.message : '无法更新流程图，请检查画布后再试。'});
  }
}
window.desk={render,output,toast,undo,sample,flow,setFlowOpen};
if (__DESK_TESTING__) window.desk.testScene=()=>api;
notify('boot');
