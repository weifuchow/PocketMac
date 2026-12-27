'use strict';
const assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path');
const {layout,location,decide,padHeight,glide}=require('../DesktopWeb/Client/touch.js');
const near=(a,b)=>assert.ok(Math.abs(a-b)<1e-7, a+' != '+b);
const {needsRefit}=require('../DesktopWeb/Client/touch.js');
assert.equal(needsRefit(390,true,390,665),false);
assert.equal(needsRefit(390,true,410,700),false);
assert.equal(needsRefit(390,true,520,700),true);
assert.equal(needsRefit(390,true,812,338),true);
assert.equal(needsRefit(390,true,390,138),false);
const dims=[[320,568],[375,667],[390,844],[393,852],[430,932],[768,1024]];
let cases=0;
for(const [small,big] of dims)for(const [w,h] of [[small,big-110],[big-84,small-67],[small,big-412],[big-84,small-244]]){
  for(const [iw,ih] of [[1600,900],[2160,1440],[1440,2160],[1365,768],[2340,980]]){
    const ph=padHeight(w,h,iw/ih);
    if(w>=h||h<380)assert.equal(ph,0);
    if(ph)assert.ok(ph>=110&&ph<=160&&ph<=h*.29);
    const viewH=h-ph;
    for(const scale of [.4,1,1.8,3,5,6,12]){
      const b=layout(w,viewH,iw,ih,scale,{x:.23,y:.82});
      near(b.width/b.height,iw/ih);
      assert.ok(b.scale>=1&&b.scale<=6);
      for(const [start,size,space] of [[b.left,b.width,w],[b.top,b.height,viewH]]){
        if(size<=space)near(start*2+size,space);
        else assert.ok(start<=1e-6&&start+size>=space-1e-6);
      }
      for(const x of [.02,.34,.5,.7,.97])for(const y of [.05,.44,.98]){
        const p=location(b,{x:b.left+b.width*x,y:b.top+b.height*y});
        near(x,p.x);near(y,p.y);cases++;
      }
      assert.equal(location(b,{x:b.left-1,y:b.top+1}),null);
      assert.deepEqual(location(b,{x:b.left-1,y:b.top-1},true),{x:0,y:0});
    }
  }
}
const anchor={x:147,y:124};
const focus=location(layout(390,260,1600,900,1),anchor);
const zoom=layout(390,260,1600,900,3,focus,anchor);
near(location(zoom,anchor).x,focus.x);near(location(zoom,anchor).y,focus.y);
const rotated=layout(750,300,1600,900,3,focus);
const after=location(rotated,{x:375,y:150});
near(after.x,focus.x);near(after.y,focus.y);
assert.equal(decide(100,103,2,true),'pending');
assert.equal(decide(100,112,6,true),'zoom');
assert.equal(decide(140,104,5,true),'zoom');
assert.equal(decide(120,122,14,true),'scroll');
assert.equal(decide(120,122,14,false),'zoom');
function run(hz){
  let speed=2,total=0;
  for(let i=0;i<hz/2;i++){
    const step=glide(speed,1000/hz);
    assert.ok(step.speed>0&&step.speed<speed);total+=step.delta;speed=step.speed;
  }
  return total;
}
near(run(60),run(120));
const read=file=>fs.readFileSync(path.join(__dirname,'../DesktopWeb/Client',file),'utf8');
const html=read('index.html');
const ids=[...html.matchAll(/\bid="([^"]+)"/g)].map(m=>m[1]);
assert.equal(ids.length,new Set(ids).size);
for(const m of (read('web.js')+read('touch.js')+read('keyboard.js')).matchAll(/\$\('([^']+)'\)/g))
  assert.ok(ids.includes(m[1]),'missing id '+m[1]);
for(const m of html.matchAll(/href="#([^"]+)"/g))assert.ok(ids.includes(m[1]),'missing icon '+m[1]);
assert.ok(html.indexOf('src="/keyboard.js"')>=0);
assert.ok(html.indexOf('src="/touch.js"')<html.indexOf('src="/web.js"'));
console.log(cases+' transformations, 6 device sizes, rotation, keyboard, gesture thresholds, 60/120 Hz glide and browser element checks passed');

// Work in coordinates of the shared display, even for a cropped window.
const {viewport,screenRect}=require('../DesktopWeb/Client/touch.js');
// The 500 × 292 pt native Window Target drifted 14 CSS px horizontally when
// the keyboard opened with the insertion point near the left or right edge.
const target={x:.3,y:.26,w:500/1920,h:292/1080};
let edges=0;
for(const w of [320,375,390,430])for(const iw of [1920,2880,3840])for(const ax of [.005,.5,.995]){
  const p={x:target.x+ax*target.w,y:target.y+.17*target.h};
  const frame=ratio=>viewport(w,568,iw,iw*9/16,ratio,target,p,undefined,true);
  const ratio=(w/target.w)/frame(1).width;
  const b=frame(ratio);
  near(b.left+target.x*b.width,0);
  near(b.left+(target.x+target.w)*b.width,w);
  const actual=location(b,{x:w*ax,y:b.top+b.height*p.y});
  near(actual.x,p.x);near(actual.y,p.y);
  const zoom=frame(ratio*2),px=zoom.left+p.x*zoom.width;
  assert.ok(px>=14&&px<=w-14);
  edges++;
}
console.log(edges+' keyboard fit-width checks preserve both edges, tap mapping and zoomed caret margins');
let anchored=0;
for(const [small,big] of dims)for(const [w,h] of [[small,big-99],[small,big-421],[big-76,small-247]]){
  for(const r of [screenRect,{x:.43,y:.04,w:.23,h:.91},{x:.1,y:.4,w:.7,h:.56},{x:.8,y:.73,w:.2,h:.27}]){
    for(const factor of [1,1.2,2.3,5.99])for(const ax of [.005,.5,.997])for(const ay of [.01,.44,.995]){
      const p={x:r.x+r.w*ax,y:r.y+r.h*ay};
      const b=viewport(w,h,1920,1080,factor,r,p,undefined,true);
      const pos={x:b.left+b.width*p.x,y:b.top+b.height*p.y};
      const actual=location(b,pos);
      near(actual.x,p.x);near(actual.y,p.y);
      assert.ok(pos.y>=Math.min(44,h*.16)-1e-6&&pos.y<=h-Math.min(44,h*.16)+1e-6);
      assert.ok(pos.x>=0&&pos.x<=w);
      assert.equal(location(b,{x:b.left+b.width*r.x-1,y:pos.y}),null);
      const still=viewport(w,h,3840,2160,factor,r,p,undefined,true);
      near(still.left,b.left);near(still.height,b.height);anchored++;
    }
  }
}
console.log(anchored+' caret positions visible above the keyboard in portrait and landscape, including app edges');
const {readingScale}=require('../DesktopWeb/Client/touch.js');
let adaptive=0;
for(const [w,h] of dims){
  for(const [iw,ih] of [[390,812],[760,810],[1210,710],[1940,1200],[1024,500]]){
    let last=0;
    for(const pref of ['fit','smart','big']){
      const value=readingScale(w,h,iw,ih,iw,pref);
      assert.ok(value>=1 && value>=last-1e-6);
      const box=layout(w,h,iw,ih,value);
      assert.ok(box.height<=h+1e-5);
      const center=location(box,{x:w/2,y:h/2});near(center.x,.5);near(center.y,.5);
      last=value;adaptive++;
    }
  }
}
console.log(adaptive+' reading layouts preserve vertical access and center coordinates');

const {historyHit}=require('../DesktopWeb/Client/touch.js');
const dockMarkup=html.split('id="chatDock"')[1].split('</div>')[0];
assert.deepEqual([...dockMarkup.matchAll(/<button id="([^"]+)"/g)].map(m=>m[1]),['chatSide','chatBody']);
assert.ok(dockMarkup.includes('会话历史')&&dockMarkup.includes('话题内容')&&!ids.includes('sideNav'));
let sidebarCases=0;
for(const [w,h] of dims)for(const width of [500,582,660,960,1440,2048,2560,3440])for(const density of [.5,1,1.5,2]){
  const r={x:.08,y:.05,w:width/3840,h:900/1080};
  const box=viewport(w,h,3840*density,1080*density,1,r,{x:r.x+r.w/2,y:r.y+r.h/2});
  const rail=width===500?192:width<=700?260:306;
  for(const dx of [1,rail-1,rail+1,width-1]){
    const x=r.x+dx/3840,y=r.y+350/1080;
    const p=location(box,{x:box.left+x*box.width,y:box.top+y*box.height});
    near(p.x,x);near(p.y,y);
    assert.equal(historyHit(p,r,width,rail),dx<rail);
    sidebarCases++;
  }
  assert.equal(historyHit(null,r,width,rail),false);
}
console.log(sidebarCases+' sidebar and topic coordinates at the same scale passed');
