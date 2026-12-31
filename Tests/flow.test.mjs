import {test} from 'node:test';
import assert from 'node:assert/strict';
import {layoutFlow} from '../Web/flow.mjs';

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
