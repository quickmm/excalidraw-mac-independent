import {layout} from 'dagre-d3-es/src/dagre/layout.js';
import {Graph} from 'dagre-d3-es/src/graphlib/index.js';
import {components} from 'dagre-d3-es/src/graphlib/alg/components.js';

const styles = {
  start:    ['ellipse',   '#087f5b', '#c3fae8'],
  process:  ['rectangle', '#3768b7', '#dbeafe'],
  decision: ['diamond',   '#bd6810', '#ffecb5'],
  end:      ['ellipse',   '#7048c9', '#e5dbff'],
};
const segmenter = new Intl.Segmenter('zh', {granularity:'grapheme'});

// Measure with the same local typefaces as the editor. The estimate also works
// in Node and when a canvas context is unavailable.
function textMeasure() {
  const ctx = globalThis.document?.createElement('canvas').getContext('2d');
  if (!ctx) return (text,size) => Array.from(text).reduce((n,c) => n + (/^[\x00-\x7f]$/.test(c) ? 0.65 : 1),0) * size;
  return (text,size) => {
    ctx.font = `${size}px Excalifont, Xiaolai, sans-serif`;
    return ctx.measureText(text).width;
  };
}

function wrap(text, size, limit, measure) {
  const lines = [];
  for (const paragraph of text.trim().split(/\r?\n/)) {
    let line = '';
    for (const word of paragraph.match(/[a-zA-Z0-9_]+|[^a-zA-Z0-9_]+/g) || []) {
      if (/^[a-zA-Z0-9_]/.test(word) && line && measure(word,size) <= limit && measure(line+word,size) > limit) {
        lines.push(line.trimEnd());
        line = '';
      }
      for (const {segment} of segmenter.segment(word)) {
        if (line && measure(line+segment,size) > limit) {
          lines.push(line.trimEnd());
          line = '';
        }
        if (line || segment.trim()) line += segment;
      }
    }
    lines.push(line.trimEnd());
  }
  return {
    text: lines.join('\n'),
    width: Math.ceil(Math.max(...lines.map(s=>measure(s,size)))),
    height: Math.ceil(lines.length * size * 1.25),
  };
}

function nodeBox(node, measure) {
  const [type, strokeColor, backgroundColor] = styles[node.type];
  const {text, width, height} = wrap(node.label, 20, type==='diamond' ? 160 : 224, measure);
  // Excalidraw confines bound text to a rectangle inscribed in each shape.
  const [w,h] = type==='diamond' ? [Math.max(212,2*(width+22)), Math.max(118,2*(height+22))] :
                type==='ellipse' ? [Math.max(144,1.45*(width+26)), Math.max(68,1.45*(height+18))] :
                [Math.max(174,width+42), Math.max(68,height+32)];
  return {
    type, width:Math.ceil(w), height:Math.ceil(h), strokeColor, backgroundColor,
    fillStyle:'solid', strokeWidth:2, roughness:0, roundness:type==='rectangle' ? {type:3} : null,
    label:{text,fontSize:20,fontFamily:5,strokeColor:'#1f3048'},
  };
}

// Dagre clips at the outer bounding box. Clip the same ray against the
// actual shape and leave room for the native arrowhead and binding gap.
function endpoint(shape, toward) {
  const dx = toward.x-shape.x, dy = toward.y-shape.y;
  const a = Math.abs(2*dx/shape.width), b = Math.abs(2*dy/shape.height);
  const radius = shape.type==='ellipse' ? Math.hypot(a,b) : shape.type==='diamond' ? a+b : Math.max(a,b);
  const scale = 1/radius + 7/Math.hypot(dx,dy);
  return {x:shape.x+scale*dx, y:shape.y+scale*dy};
}

// A very wide fan-out can send a diagonal through a sibling on the same
// rank. Test the segment against padded rectangles on its three axes.
function crosses(a,b,box) {
  const w = box.width/2+8, h = box.height/2+8;
  if (Math.min(a.x,b.x)>box.x+w || Math.max(a.x,b.x)<box.x-w ||
      Math.min(a.y,b.y)>box.y+h || Math.max(a.y,b.y)<box.y-h) return false;
  const dx = b.x-a.x, dy = b.y-a.y;
  return Math.abs(dx*(box.y-a.y)-dy*(box.x-a.x)) < Math.abs(dx)*h+Math.abs(dy)*w;
}

function route(source,dest,edge,boxes,direction) {
  const middle = edge.points.slice(1,-1);
  function exit(node,waypoint) {
    const blocked = boxes.some(box=>box!==source && box!==dest && crosses(node,waypoint,box));
    if (!blocked) return [endpoint(node,waypoint)];
    // Turn inside the empty inter-rank lane, short of the edge labels.
    const horizontal = direction==='LR';
    const axis = horizontal ? 'x' : 'y', side = horizontal ? 'y' : 'x';
    const gap = middle.length===1 ? (horizontal ? edge.width : edge.height)/2+16 : 16;
    const turn = waypoint[axis] - Math.sign(waypoint[axis]-node[axis])*gap;
    const near = {[axis]:turn,[side]:node[side]};
    const far = {[axis]:turn,[side]:waypoint[side]};
    return [endpoint(node,near),near,far];
  }
  const start = exit(source,middle[0]), end = exit(dest,middle.at(-1));
  // Excalidraw puts bound labels on the middle vertex. If only one end
  // needed a detour, subdivide the other without changing its geometry.
  if (edge.text && start.length!==end.length) {
    const line = start.length===1 ? start : end;
    const a = line[0], b = line===start ? middle[0] : middle.at(-1);
    for (const t of [1/3,2/3]) line.push({x:a.x+t*(b.x-a.x),y:a.y+t*(b.y-a.y)});
  }
  return [...start,...middle,...end.reverse()];
}

// Route unrelated components separately. Include all bends in their bounds,
// since feedback paths can extend beyond Dagre's reported graph dimensions.
function arrange(graph, direction) {
  const blocks = components(graph).map(ids => {
    const part = graph.filterNodes(id=>ids.includes(id));
    part.setGraph({rankdir:direction, ranksep:80, nodesep:64, edgesep:46});
    layout(part);
    const points = part.edges().flatMap(e=>part.edge(e).points);
    const xs = points.map(p=>p.x), ys = points.map(p=>p.y);
    const left = Math.min(0,...xs), top = Math.min(0,...ys);
    return {part,left,top,width:Math.max(part.graph().width,...xs)-left,height:Math.max(part.graph().height,...ys)-top};
  });
  const gap = 88;
  const target = Math.sqrt(1.6*blocks.reduce((sum,b)=>sum+(b.width+gap)*(b.height+gap),0));
  let x=0, y=0, rowHeight=0, width=0;
  for (const block of blocks) {
    if (x && x+block.width > target) {
      x = 0;
      y += rowHeight + gap;
      rowHeight = 0;
    }
    const {part,left,top} = block;
    const move = p => { p.x += x-left; p.y += y-top; };
    part.nodes().forEach(id=>move(part.node(id)));
    part.edges().forEach(e=>part.edge(e).points.forEach(move));
    width = Math.max(width,x+block.width);
    rowHeight = Math.max(rowHeight,block.height);
    x += block.width + gap;
  }
  return width;
}

// The ids below are local to a skeleton. Conversion regenerates all of them,
// including the references on arrows and bound text.
export function layoutFlow({title='',nodes,edges}, direction='TB') {
  const measure = textMeasure();
  const ids = new Map(nodes.map((n,i)=>[n.id,'n'+i]));
  const graph = new Graph({multigraph:true});
  for (const node of nodes) graph.setNode(ids.get(node.id),nodeBox(node,measure));
  edges.forEach(({from,to,label},i)=>{
    const caption = label?.trim() ? wrap(label,16,144,measure) : null;
    graph.setEdge(ids.get(from),ids.get(to),{
      width:caption ? caption.width+16 : 0, height:caption ? caption.height+12 : 0,
      labelpos:'c', text:caption?.text,
    },'e'+i);
  });
  const width = arrange(graph,direction);
  const elements = graph.nodes().map(id=>{
    const box = graph.node(id);
    return {...box,id,x:box.x-box.width/2,y:box.y-box.height/2};
  });
  const boxes = graph.nodes().map(id=>graph.node(id));
  for (const edge of graph.edges()) {
    const source = graph.node(edge.v), dest = graph.node(edge.w);
    const {text} = graph.edge(edge);
    const points = route(source,dest,graph.edge(edge),boxes,direction);
    const {x,y} = points[0];
    const back = direction==='LR' ? dest.x<=source.x : dest.y<=source.y;
    const path = points.map(p=>[p.x-x,p.y-y]);
    // A bound arrow label follows the middle vertex, the space reserved by
    // Dagre. Keep it on bends, even if some neighboring vertices line up.
    if (!text && (path.every(p=>p[0]===0) || path.every(p=>p[1]===0))) path.splice(1,path.length-2);
    elements.push({
      type:'arrow', x,y, points:path, start:{id:edge.v}, end:{id:edge.w},
      endArrowhead:'arrow', strokeWidth:2, roughness:0, roundness:null,
      strokeColor:back ? '#8060be' : '#536782', strokeStyle:back ? 'dashed' : 'solid',
      ...(text && {label:{text,fontSize:16,fontFamily:5,strokeColor:back ? '#7048ad' : '#334b6c'}}),
    });
  }
  if (title.trim()) {
    const heading = wrap(title,28,Math.max(440,Math.min(980,width)),measure);
    elements.push({type:'text',text:heading.text,x:width/2,y:-heading.height-40,textAlign:'center',
      fontSize:28,fontFamily:5,strokeColor:'#332d55'});
  }
  return elements;
}

export async function insertFlow(api,graph,direction) {
  const {convertToExcalidrawElements,CaptureUpdateAction,getCommonBounds} = await import('@excalidraw/excalidraw');
  const chars = [graph.title,...graph.nodes.map(n=>n.label),...graph.edges.map(e=>e.label)].join('');
  await Promise.all(['Excalifont','Xiaolai'].map(font=>document.fonts.load('20px '+font,chars).catch(()=>[])));
  const skeleton = layoutFlow(graph,direction);
  const fresh = convertToExcalidrawElements(skeleton,{regenerateIds:true});
  const [left,top] = getCommonBounds(fresh);
  // Read the current scene after loading fonts so simultaneous insertions
  // cannot overwrite one another. Retain deleted elements for undo/redo.
  const current = api.getSceneElementsIncludingDeleted();
  const visible = current.filter(e=>!e.isDeleted);
  const [,oldTop,right] = getCommonBounds(visible);
  const dx = (visible.length ? right+128 : 0)-left;
  const dy = oldTop-top;
  const added = fresh.map(e=>({...e,index:null,x:e.x+dx,y:e.y+dy}));
  api.updateScene({
    elements:[...current,...added],
    appState:{selectedElementIds:{},selectedGroupIds:{},editingGroupId:null},
    captureUpdate:CaptureUpdateAction.IMMEDIATELY,
  });
  // Leave space for Excalidraw's toolbar and the insertion message.
  const {height} = api.getAppState();
  const viewportZoomFactor = Math.min(0.82,Math.max(0.55,1-206/height));
  api.scrollToContent(added,{fitToContent:true,animate:false,viewportZoomFactor});
  return graph.nodes.length;
}
