import {test} from 'node:test';
import assert from 'node:assert/strict';
import {layoutFlow} from '../Web/flow.mjs';
import {readFlow,materialize,avoidOverlap,sidebarView,viewAfterEdit} from '../Web/flowScene.mjs';

const node = (id,label,type='process') => ({id,label,type});
const link = (from,to,label='') => ({from,to,label});
const example = {
  title:'采购申请',
  nodes:[
    node('s','开始','start'), node('a','提交申请'), node('d','符合预算？','decision'),
    node('b','生成订单'), node('c','转主管审批'), node('e','归档','end'),
    node('constructor','独立备注'), node('__proto__','复查记录'),
  ],
  edges:[
    link('s','a'),link('a','d'),link('d','b','是'),link('d','c','否'),
    link('b','e'),link('c','e'),link('c','a','退回修改'),link('d','d','复核'),
    link('constructor','__proto__'),
  ],
};

function checkLayout(graph,direction) {
  const result = layoutFlow(graph,direction);
  const boxes = result.filter(s=>s.id);
  const arrows = result.filter(s=>s.type==='arrow');
  assert.equal(boxes.length,graph.nodes.length);
  assert.equal(arrows.length,graph.edges.length);
  const ids = new Set(boxes.map(s=>s.id));
  assert.equal(ids.size,boxes.length);
  for (const box of boxes) {
    assert.ok(box.width>0 && box.height>0 && Number.isFinite(box.x) && Number.isFinite(box.y));
    for (const other of boxes) {
      if (box===other) continue;
      assert.ok(box.x+box.width<=other.x || other.x+other.width<=box.x ||
                box.y+box.height<=other.y || other.y+other.height<=box.y,'overlapping nodes');
    }
  }
  for (const a of arrows) {
    assert.ok(ids.has(a.start.id) && ids.has(a.end.id));
    assert.deepEqual(a.points[0],[0,0]);
    assert.ok(a.points.length>=2 && a.points.flat().every(Number.isFinite));
    const obstacles = boxes.filter(b=>b.id!==a.start.id && b.id!==a.end.id);
    for (let i=1;i<a.points.length;i++) {
      const [x0,y0] = a.points[i-1], [x1,y1] = a.points[i];
      const steps = Math.ceil(Math.hypot(x1-x0,y1-y0)/4);
      assert.ok(steps>0);
      for (let k=0;k<=steps;k++) {
        const x=a.x+x0+(x1-x0)*k/steps, y=a.y+y0+(y1-y0)*k/steps;
        assert.ok(!obstacles.some(b=>x>b.x && x<b.x+b.width && y>b.y && y<b.y+b.height),
          `connector ${a.start.id} → ${a.end.id} passes through an unrelated node`);
      }
    }
  }
  return {boxes,arrows,result};
}

for (const direction of ['TB','LR']) {
  test(`${direction}: branches, joins, feedback, self-loops and disconnected components`,()=>{
    const {boxes,arrows,result} = checkLayout(example,direction);
    const axis = direction==='TB' ? 'y' : 'x';
    assert.ok(boxes[0][axis] < boxes[1][axis] && boxes[1][axis] < boxes[2][axis]);
    assert.equal(boxes[3][axis],boxes[4][axis]);
    assert.deepEqual(boxes.slice(0,6).map(b=>b.type),
      ['ellipse','rectangle','diamond','rectangle','rectangle','ellipse']);
    assert.equal(new Set(boxes.map(b=>b.backgroundColor)).size,4);
    assert.equal(result.find(s=>s.type==='text').text,example.title);
    assert.deepEqual(arrows.map(a=>a.label?.text??''),example.edges.map(e=>e.label));
    assert.equal(arrows[6].strokeStyle,'dashed');
    assert.equal(arrows[7].start.id,arrows[7].end.id);
    assert.ok(arrows[7].points.length>=5);
  });

  test(`${direction}: a long diagonal avoids the adjacent decision`,()=>{
    checkLayout({
      nodes:[node('a','填写采购申请'),node('b','是否申请复核','decision'),
             node('c','预算是否充足','decision'),node('d','审批完成','end')],
      edges:[link('a','c','是'),link('b','b','否'),link('b','c','重新提交'),
             link('a','d','是'),link('a','c','重新提交'),link('c','d','是')],
    },direction);
  });

  test(`${direction}: wide branches, parallel links and 30 nodes / 50 edges`,()=>{
    const nodes = Array.from({length:30},(_,i)=>node(String(i),'处理步骤 '+i,i%4===1?'decision':'process'));
    const edges = [];
    for (let i=1;i<=14;i++) {
      edges.push(link('0',String(i)),link(String(i),String(i+14)),link(String(i+14),'29'));
      if (i<=8) edges.push(link('0',String(i),'进入下一步'));
    }
    checkLayout({nodes,edges},direction);
  });
}

test('one node, empty title and no edges',()=>{
  const {result} = checkLayout({nodes:[node('single','提交申请')],edges:[]},'TB');
  assert.equal(result.length,1);
  assert.equal(result[0].label.text,'提交申请');
});

test('long Chinese labels, ASCII tokens and emoji wrap without losing content',()=>{
  const labels = ['申请内容'.repeat(16),'W'.repeat(64),'🧑‍💻'.repeat(12)];
  const graph = {
    title:'项目审批'.repeat(15),
    nodes:labels.map((s,i)=>node(String(i),s,['decision','process','end'][i])),
    edges:[link('0','1','提交给对应业务部门的主管完成全部审核工作'),link('1','2')],
  };
  const {boxes,arrows,result} = checkLayout(graph,'TB');
  for (const [i,b] of boxes.entries()) assert.equal(b.label.text.replaceAll('\n',''),labels[i]);
  assert.ok(boxes[0].height>200 && boxes[1].height>80);
  assert.ok(!boxes[2].label.text.includes('\u200d\n'));
  assert.equal(arrows[0].label.text.replaceAll('\n',''),graph.edges[0].label);
  assert.equal(result.at(-1).text.replaceAll('\n',''),graph.title);
  assert.deepEqual(layoutFlow(graph,'TB'),result);
});

const chartID = '1234567890abcdef'.repeat(2);

test('a growing diagram slides away from adjacent drawings without moving them',()=>{
  const before=[0,0,200,400], wider=[0,0,440,400];
  const right=[330,0,640,460], left=[-500,0,-240,400];
  assert.deepEqual(avoidOverlap(before,before,[left,right]),[0,0]);
  assert.deepEqual(avoidOverlap(before,wider,[right]),[-158,0]);
  assert.deepEqual(avoidOverlap(before,wider,[right,left]),[-158,0]);
  assert.deepEqual(avoidOverlap(before,wider,[right,[-500,0,-100,400]]),[0,-448]);
  assert.deepEqual(avoidOverlap(before,wider,[[0,100,500,160]]),[0,0]);
  assert.deepEqual(right,[330,0,640,460]);
});
const label = (containerId,text) => ({id:'t'+containerId,containerId,type:'text',text,version:1,versionNonce:10});
function fixture(chart=chartID) {
  const tag=(id,kind)=>chart ? {deskFlow:{chart,id,kind,axis:'LR'}} : {};
  return [
    {id:'left',type:'rectangle',version:1,versionNonce:11,customData:tag('n7','process'),x:100,y:100,width:175,height:68},
    label('left','提交申请'),
    {id:'right',type:'ellipse',version:1,versionNonce:12,customData:tag('n8','end'),x:500,y:100,width:144,height:68},
    label('right','发布'),
    {id:'link',type:'arrow',version:1,versionNonce:13,customData:tag(),startBinding:{elementId:'left'},endBinding:{elementId:'right'}},
    label('link','确认'),
    {id:'heading',type:'text',version:2,versionNonce:14,customData:tag(),text:'新申请'},
    {id:'elsewhere',type:'text',text:'不发送的画布内容',link:'https://example.invalid',version:1},
    {id:'photo',type:'image',fileId:'private-image-id'},
  ];
}

test('live snapshot follows selected shapes and bound text and excludes other drawings, links and images',()=>{
  const all=fixture();
  const current=readFlow(all,{tright:true,elsewhere:true},chartID);
  assert.deepEqual(current.info.selection,['n8']);
  assert.deepEqual(current.graph.nodes,[node('n7','提交申请'),node('n8','发布','end')]);
  assert.deepEqual(current.graph.edges,[link('n7','n8','确认')]);
  assert.equal(current.info.direction,'LR');
  assert.equal(current.info.target,chartID);
  assert.equal(current.elements.length,7);
  assert.doesNotMatch(current.info.graph,/example\.invalid|画布内容|private-image|deskFlow|versionNonce/);
  all.at(-2).version++;
  assert.equal(readFlow(all,{},chartID).info.revision,current.info.revision);
  all[1].text='提交修改后的申请';
  all[1].version++;
  const next=readFlow(all,{},chartID);
  assert.notEqual(next.info.revision,current.info.revision);
  assert.equal(next.graph.nodes[0].label,all[1].text);
  assert.equal(readFlow(all,{},'auto').info.target,chartID);
  assert.equal(readFlow(all,{left:true},'selected').info.target,chartID);
  assert.equal(readFlow(all,{},''),null);
});

test('untagged legacy diagrams require explicit selection and stable references survive deselection',()=>{
  const all=fixture(null);
  assert.equal(readFlow(all,{},'auto'),null);
  assert.throws(()=>readFlow(all,{left:true},'selected'),/完整流程/);
  const old=readFlow(all,{left:true,right:true,heading:true},'selected');
  assert.equal(old.info.title,'新申请');
  assert.equal(old.graph.edges.length,1);
  assert.equal(old.info.count,2);
  assert.doesNotMatch(old.info.graph,/画布内容|private-image/);
  assert.deepEqual(readFlow(all,{},old.info.target).graph,old.graph);
});

test('unexpected bindings, locks, copies and missing targets never expand the editing scope',()=>{
  const all=fixture();
  assert.throws(()=>readFlow(all,{},'selected'),/选/);
  assert.throws(()=>readFlow(all,{},'0'.repeat(32)),/找不到/);
  assert.throws(()=>readFlow([...all,{...all[0],id:'clone'}],{},chartID),/重复/);
  assert.throws(()=>readFlow([...all,{type:'arrow',id:'foreign',startBinding:{elementId:'left'},endBinding:{elementId:'photo'}}],{},chartID),/完整流程/);
  const two=[...all,{...all[0],id:'other',customData:{deskFlow:{chart:'f'.repeat(32),id:'n3'}}},label('other','独立流程')];
  assert.equal(readFlow(two,{},'auto'),null);
  assert.throws(()=>readFlow(two,{left:true,other:true},'selected'),/一张/);
  all[0].locked=true;
  assert.throws(()=>readFlow(all,{},chartID),/解锁/);
  all[0].locked=false;
  all[1].text='文'.repeat(65);
  assert.throws(()=>readFlow(all,{},chartID),/64/);
});

test('editing a label or color preserves local coordinates, element IDs, manual styles and arrow bindings',()=>{
  const all=fixture();
  all[0].backgroundColor='#cccccc';
  all[0].link='https://example.invalid/local';
  const old=readFlow(all,{},chartID);
  const changed=structuredClone(old.graph);
  changed.nodes[1].color='pink';
  const fresh=structuredClone(old.elements);
  // Converted elements normally come with new unrelated IDs and their own unpositioned coordinates.
  for (const e of fresh) {
    e.id='new-'+e.id;
    if (e.containerId) e.containerId='new-'+e.containerId;
    if (e.type==='arrow') {
      e.startBinding.elementId='new-left';
      e.endBinding.elementId='new-right';
    }
    if (e.type==='ellipse') e.backgroundColor='#ffdeeb';
    if (e.type==='rectangle') { e.x=0; e.y=0; e.backgroundColor='#dbeafe'; }
  }
  for (const e of [...fresh,...old.elements]) if (e.type==='text') {e.width=45;e.height=19}
  const next=materialize(old,fresh,changed,'LR',chartID,{x:12,y:9});
  const read=readFlow(next,{},chartID);
  assert.equal(read.shapes[0].x,100);
  assert.equal(read.shapes[0].backgroundColor,'#cccccc');
  assert.equal(read.shapes[0].link,all[0].link);
  assert.equal(read.shapes[1].backgroundColor,'#ffdeeb');
  assert.equal(read.graph.nodes[1].color,'pink');
  assert.equal(read.arrows[0].endBinding.elementId,'right');
  assert.equal(read.labels.get('left').containerId,'left');
});

test('sidebar does not refit, only reveals an obscured selection and respects subsequent user navigation',()=>{
  const view={width:1250,height:740,zoom:{value:2},scrollX:0,scrollY:-10};
  const step={id:'n',type:'rectangle',x:490,y:170,width:120,height:64};
  const still={scrollX:0,anchor:null};
  assert.deepEqual(sidebarView(view,1250,870,true,null),still);
  assert.deepEqual(sidebarView(view,1250,870,true,{...step,x:190}),still);
  assert.deepEqual(sidebarView(view,1250,870,true,{...step,x:860}),still);
  assert.ok(sidebarView(view,1250,870,true,{...step,x:580}).scrollX<0);
  assert.deepEqual(sidebarView(view,1250,870,true,{...step,y:-210}),still);
  assert.deepEqual(sidebarView({...view,draggingElement:step},1250,870,true,step),still);
  const small=sidebarView(view,1250,870,true,step);
  assert.equal((step.x+step.width+small.scrollX)*view.zoom.value,870-24);
  const shifted={...view,scrollX:small.scrollX};
  const smaller=sidebarView(shifted,870,740,true,step,small.anchor);
  assert.equal((step.x+step.width+smaller.scrollX)*view.zoom.value,740-24);
  assert.deepEqual(sidebarView({...view,scrollX:smaller.scrollX},740,1250,false,step,smaller.anchor),still);
  assert.deepEqual(sidebarView({...shifted,scrollX:11},870,1250,false,step,small.anchor),{scrollX:11,anchor:null});
  assert.deepEqual(sidebarView({...shifted,zoom:{value:1.4}},870,1250,false,step,small.anchor),{scrollX:shifted.scrollX,anchor:null});
  assert.deepEqual(sidebarView(shifted,870,1250,false,{...step,id:'other'},small.anchor),{scrollX:shifted.scrollX,anchor:null});
});

test('editing an existing step preserves selection and its screen position without setting zoom',()=>{
  const all=fixture();
  const selectedElementIds={left:true};
  const before=readFlow(all,selectedElementIds,chartID);
  const view={width:820,height:710,zoom:{value:2},scrollX:-10,scrollY:24,selectedElementIds};
  const moved=structuredClone(all);
  Object.assign(moved[0],{x:315,y:455,width:185});
  const after=readFlow(moved,{},chartID);
  const next=viewAfterEdit(view,before,after,moved);
  assert.deepEqual(next,{scrollX:-230,scrollY:-331,selectedElementIds});
  assert.equal(next.zoom,undefined);
  assert.deepEqual(viewAfterEdit({...view,scrollX:-555},before,after,moved),{selectedElementIds});
  assert.deepEqual(viewAfterEdit(view,readFlow(all,{},chartID),after,moved),{selectedElementIds});
  const deleted=moved.filter(e=>['right','tright'].includes(e.id));
  assert.deepEqual(viewAfterEdit(view,before,readFlow(deleted,{},chartID),deleted),{selectedElementIds:{}});
  assert.deepEqual(viewAfterEdit(view,null,after,moved),{selectedElementIds:{},selectedGroupIds:{},editingGroupId:null});
});
