import {layoutFlow, palette} from './flow.mjs';

const isShape = e => e && ['rectangle','ellipse','diamond'].includes(e.type);
const mark = e => e?.customData?.deskFlow;
const chartID = e => typeof mark(e)?.chart==='string' && /^[a-f0-9]{32}$/.test(mark(e).chart) ? mark(e).chart : '';
const cleanText = e => (e?.originalText || e?.text || '').replace(/([\u3400-\u9fff])\n(?=[\u3400-\u9fff])/g,'$1').replace(/\s+/g,' ').trim();
const newID = () => Array.from(crypto.getRandomValues(new Uint8Array(16)),b=>b.toString(16).padStart(2,'0')).join('');
const changed = '等待回复时，左边的流程图已发生变化。已保留你的修改，请按「重试」更新。';
const missing = '找不到原流程图。可以先撤销、选择其他流程图，或点右上角新建对话。';
const connected = '有连线通往图外。请在画布框选完整流程，再点「编辑选中」。';
const uncertain = '画布上有重复的流程图标记。请框选一张完整流程图，再点「编辑选中」。';

export class FlowError extends Error {}

// The opaque reference stays on this Mac. Only the checked graph and selected logical node
// IDs leave the client. Bound text is read from the scene, never from a cached model answer.
export function readFlow(visible,selected={},target='') {
  if (!target) return null;
  const byID = new Map(visible.map(e=>[e.id,e]));
  const picked = visible.filter(e=>selected[e.id]===true).map(e=>byID.get(e.containerId) || e);
  if (target==='auto' || target==='selected') {
    const tags = new Set(picked.map(chartID).filter(Boolean));
    if (target==='auto') {
      if (!tags.size && !picked.length) for (const e of visible) if (chartID(e)) tags.add(chartID(e));
      if (tags.size!==1) return null;
      target = [...tags][0];
    } else {
      if (!picked.length) throw new FlowError('先在画布中选一个 AI 节点，或框选一张完整流程图。');
      if (tags.size>1) throw new FlowError('一次只能编辑一张流程图。');
      const tagged = [...tags][0];
      const all = visible.filter(e=>tagged && chartID(e)===tagged && isShape(e));
      const duplicates = new Set(all.map(e=>mark(e).id)).size!==all.length;
      const untagged = picked.some(e=>isShape(e) && !chartID(e));
      if (tagged && !duplicates && !untagged) target = tagged;
      else {
        const shapes = [...new Set(picked.filter(isShape).map(e=>e.id))];
        const headings = picked.filter(e=>e.type==='text' && !e.containerId);
        if (!shapes.length || shapes.length>30 || headings.length>1) {
          throw new FlowError('请选中 1 至 30 个带文字的流程节点，最多可包含一个独立标题。');
        }
        if (tagged && !duplicates && all.some(e=>!shapes.includes(e.id))) throw new FlowError(connected);
        target = 'selection:'+JSON.stringify([...shapes,...headings.map(e=>e.id)]);
      }
    }
  }
  const explicit = target.startsWith('selection:');
  const requested = explicit ? new Set(JSON.parse(target.slice(10))) : null;
  const members = visible.filter(e=>explicit ? requested.has(e.id) : chartID(e)===target);
  const shapes = members.filter(isShape);
  if (!shapes.length) throw new FlowError(missing);
  if (shapes.length>30) throw new FlowError('当前流程图超过 30 个节点，请拆分后再编辑。');
  const headings = members.filter(e=>e.type==='text' && !e.containerId);
  if (headings.length>1) throw new FlowError(uncertain);
  const heading = headings[0];
  const labels = new Map(visible.filter(e=>e.type==='text' && e.containerId).map(e=>[e.containerId,e]));
  const nodeIDs = new Map(), reserved = new Set();
  let i=0;
  for (const shape of shapes) {
    const id = mark(shape)?.id;
    if (typeof id==='string' && /^[a-zA-Z0-9_-]{1,32}$/.test(id) && !['__proto__','constructor','prototype'].includes(id)) {
      if (reserved.has(id)) throw new FlowError(uncertain);
      reserved.add(id);
      nodeIDs.set(shape.id,id);
    }
  }
  const nodes = shapes.map(shape=>{
    let id=nodeIDs.get(shape.id);
    if (!id) {
      do { id='n'+(++i) } while (reserved.has(id));
      reserved.add(id);
      nodeIDs.set(shape.id,id);
    }
    const data = mark(shape);
    const type = shape.type==='ellipse' ? (data?.kind==='end' || (!data && shapes.length>1 && shape===shapes.at(-1)) ? 'end' : 'start') :
                 shape.type==='diamond' ? 'decision' : 'process';
    const label = cleanText(labels.get(shape.id));
    if (!label || label.length>64) throw new FlowError('每个节点都需要 1 至 64 个字的文字，请先在画布上调整。');
    const color = Object.hasOwn(palette,data?.color) && palette[data.color][1]===shape.backgroundColor ? data.color : null;
    return {id,label,type,...(color && {color})};
  });
  const arrows = [], edges = [];
  for (const arrow of visible) {
    if (arrow.type!=='arrow') continue;
    const from = nodeIDs.get(arrow.startBinding?.elementId), to = nodeIDs.get(arrow.endBinding?.elementId);
    if (!from && !to && (explicit || chartID(arrow)!==target)) continue;
    if (!from || !to) throw new FlowError(connected);
    const label = cleanText(labels.get(arrow.id));
    if (label.length>20) throw new FlowError('分支文字请控制在 20 个字以内。');
    arrows.push(arrow);
    edges.push({from,to,label});
  }
  if (edges.length>50) throw new FlowError('流程图超过 50 条连线，请拆分后再编辑。');
  const title=cleanText(heading) || '流程图';
  if (title.length>60) throw new FlowError('请将流程图标题缩短到 60 个字以内。');
  const base = [...shapes,...arrows,...(heading?[heading]:[])];
  const elements = [...base,...base.map(e=>labels.get(e.id)).filter(Boolean)];
  const ids = new Set(elements.map(e=>e.id));
  if (elements.some(e=>e.locked || e.frameId || e.groupIds?.length)) {
    throw new FlowError('请先解锁流程图、取消编组或将图形移出画框。');
  }
  if (elements.some(e=>e.boundElements?.some(b=>byID.has(b.id) && !ids.has(b.id)))) throw new FlowError(connected);
  const selection = [...new Set(picked.map(e=>nodeIDs.get(e.id)).filter(Boolean))];
  const revision = JSON.stringify(elements.map(e=>[e.id,e.version,e.versionNonce]));
  const direction = mark(shapes[0])?.axis==='LR' ? 'LR' : 'TB';
  const graph = {title,nodes,edges};
  const info = {target,revision,graph:JSON.stringify(graph),selection,title,count:nodes.length,direction};
  return {info,graph,elements,ids,shapes,arrows,heading,labels};
}

function edgeKeys(edges) {
  const seen = new Map();
  return edges.map(({from,to})=>{
    const pair = JSON.stringify([from,to]);
    const n = seen.get(pair) || 0;
    seen.set(pair,n+1);
    return pair+n;
  });
}

function matchElements(previous,fresh,graph) {
  const pairs = new Map();
  if (!previous) return pairs;
  const shapes = new Map(previous.graph.nodes.map((n,i)=>[n.id,previous.shapes[i]]));
  const arrows = new Map(edgeKeys(previous.graph.edges).map((key,i)=>[key,previous.arrows[i]]));
  const keys=edgeKeys(graph.edges);
  let node=0,edge=0;
  for (const e of fresh) {
    const old = isShape(e) ? shapes.get(graph.nodes[node++].id) : e.type==='arrow' ? arrows.get(keys[edge++]) :
                e.type==='text' && !e.containerId ? previous.heading : null;
    if (old && old.type===e.type) pairs.set(e.id,old);
  }
  for (const e of fresh) {
    const label=previous.labels.get(pairs.get(e.containerId)?.id);
    if (label) pairs.set(e.id,label);
  }
  return pairs;
}

// Reuse element IDs, local styles, links and hand-positioned nodes when the new labels still fit.
// Structural edits re-run Dagre once, retaining the target's origin and existing element bindings.
export function materialize(previous,fresh,graph,axis,chart,offset) {
  const pairs = matchElements(previous,fresh,graph);
  const oldGraph = previous?.graph;
  const oldNodes = new Map(oldGraph?.nodes.map(n=>[n.id,n]));
  const keepLayout = previous && previous.info.direction===axis && graph.nodes.length===oldGraph.nodes.length &&
    graph.edges.length===oldGraph.edges.length && fresh.every(e=>{
      const old=pairs.get(e.id);
      if (!old) return false;
      if (isShape(e)) return e.width<=old.width+1 && e.height<=old.height+1;
      if (e.type==='text' && e.containerId && previous.arrows.some(a=>a.id===old.containerId)) {
        return e.width<=old.width+2 && e.height<=old.height+2;
      }
      return true;
    });
  const remap = id=>pairs.get(id)?.id || id;
  const mapBinding = b=>b && {...b,elementId:remap(b.elementId)};
  const style = ['strokeColor','backgroundColor','fillStyle','strokeWidth','strokeStyle','roughness','opacity','roundness'];
  let index=0;
  return fresh.map(e=>{
    const old=pairs.get(e.id);
    const node = isShape(e) && graph.nodes[index++];
    const tag = node ? {chart,id:node.id,kind:node.type,axis,...(node.color && {color:node.color})} : {chart};
    const output = {...e,id:remap(e.id),index:old?.index || null,x:e.x+offset.x,y:e.y+offset.y};
    if (e.boundElements) output.boundElements=e.boundElements.map(b=>({...b,id:remap(b.id)}));
    if (e.type==='arrow') {
      output.startBinding=mapBinding(e.startBinding);
      output.endBinding=mapBinding(e.endBinding);
    }
    if (e.containerId) output.containerId=remap(e.containerId);
    if (old) {
      const before = oldNodes.get(node?.id);
      const recolor = node && node.color!==before?.color;
      for (const key of style) if (!(recolor && ['strokeColor','backgroundColor','fillStyle'].includes(key))) output[key]=old[key];
      output.link=old.link;
      output.seed=old.seed;
      if (keepLayout) {
        if (e.type==='text') {
          if (cleanText(e)===cleanText(old)) Object.assign(output,old);
          else {
            output.x=old.x+(old.width-e.width)/2;
            output.y=old.y+(old.height-e.height)/2;
            output.angle=old.angle;
          }
        } else {
          for (const key of ['x','y','width','height','angle']) output[key]=old[key];
          if (e.type==='arrow') {
            for (const key of ['points','startBinding','endBinding','startArrowhead','endArrowhead','elbowed','fixedSegments']) {
              if (key in old) output[key]=old[key];
            }
          }
        }
      }
    }
    if (!e.containerId) output.customData={...old?.customData,deskFlow:tag};
    else if (old?.customData) output.customData=old.customData;
    return output;
  });
}

export function focusFlow(api,elements) {
  const {height}=api.getAppState();
  const viewportZoomFactor = Math.min(0.84,Math.max(0.72,1-175/height));
  api.scrollToContent(elements,{fitToContent:true,animate:false,viewportZoomFactor});
}

// Respect a chart's original placement. If an edit makes it grow into its neighbours,
// slide just this chart along the nearest free axis. Never move unrelated drawings.
export function avoidOverlap(before,after,obstacles) {
  const intersects=(a,b)=>a[0]<b[2] && a[2]>b[0] && a[1]<b[3] && a[3]>b[1];
  const others=obstacles.filter(b=>!intersects(before,b));
  if (!others.some(b=>intersects(after,b))) return [0,0];
  const gap=48;
  const options=[];
  for (const axis of [0,1]) {
    const cross=1-axis;
    const intervals=others.filter(b=>after[cross]<b[cross+2]+gap && after[cross+2]>b[cross]-gap)
      .map(b=>[b[axis]-gap-after[axis+2],b[axis+2]+gap-after[axis]]).sort((a,b)=>a[0]-b[0]);
    let start=-Infinity, end=-Infinity;
    for (const [lo,hi] of intervals) {
      if (lo>end) {
        if (end>=0) break;
        start=lo;
      }
      end=Math.max(end,hi);
    }
    for (const d of [start,end]) options.push(axis ? [0,d] : [d,0]);
  }
  return options.sort((a,b)=>Math.hypot(...a)-Math.hypot(...b))[0];
}

export async function applyFlow(api,graph,axis,target,revision) {
  const {convertToExcalidrawElements,CaptureUpdateAction,getCommonBounds,newElementWith}=await import('@excalidraw/excalidraw');
  const chars = [graph.title,...graph.nodes.map(n=>n.label),...graph.edges.map(e=>e.label)].join('');
  await Promise.all(['Excalifont','Xiaolai'].map(font=>document.fonts.load('20px '+font,chars).catch(()=>[])));
  const fresh=convertToExcalidrawElements(layoutFlow(graph,axis),{regenerateIds:true});
  // There must be no await between this live read and the commit. Preserve concurrent edits
  // anywhere else in the drawing, including deleted elements needed for Excalidraw history.
  const current=api.getSceneElementsIncludingDeleted();
  const visible=current.filter(e=>!e.isDeleted);
  const state=api.getAppState();
  if (state.editingTextElement || state.draggingElement || state.resizingElement || state.multiElement) {
    throw new FlowError('请先完成画布上的编辑，再点「重试」。');
  }
  const previous=readFlow(visible,state.selectedElementIds,target);
  if ((previous?.info.revision || '')!==revision) throw new FlowError(changed);
  const chart=previous && !target.startsWith('selection:') ? target : newID();
  const [left,top]=getCommonBounds(fresh);
  const [oldLeft,oldTop,right]=getCommonBounds(previous?.elements || visible);
  const x=previous ? oldLeft : visible.length ? right+128 : 0;
  const added=materialize(previous,fresh,graph,axis,chart,{x:x-left,y:oldTop-top});
  if (previous && visible.length>previous.elements.length) {
    const before=getCommonBounds(previous.elements), after=getCommonBounds(added);
    if (after[0]<before[0] || after[1]<before[1] || after[2]>before[2] || after[3]>before[3]) {
      const map=new Map(visible.map(e=>[e.id,e]));
      const obstacles=visible.filter(e=>!previous.ids.has(e.id)).map(e=>getCommonBounds([e],map));
      const [dx,dy]=avoidOverlap(before,after,obstacles);
      if (dx || dy) for (const e of added) { e.x+=dx; e.y+=dy; }
    }
  }
  const pending=new Map(added.map(e=>[e.id,e]));
  const elements=current.map(old=>{
    if (!previous?.ids.has(old.id)) return old;
    const match=pending.get(old.id);
    if (!match) return newElementWith(old,{isDeleted:true});
    pending.delete(old.id);
    const {id,version,versionNonce,updated,...changes}=match;
    return newElementWith(old,changes,true);
  });
  elements.push(...pending.values());
  const result=readFlow(elements.filter(e=>!e.isDeleted),{},chart);
  if (result.graph.nodes.length!==graph.nodes.length || result.graph.edges.length!==graph.edges.length) {
    throw new FlowError('节点或连线未能正确绑定，请简化描述后重试。');
  }
  api.updateScene({
    elements,
    appState:{selectedElementIds:{},selectedGroupIds:{},editingGroupId:null},
    captureUpdate:CaptureUpdateAction.IMMEDIATELY,
  });
  focusFlow(api,result.elements);
  return result.info;
}
