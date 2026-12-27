'use strict';
const assert=require('node:assert/strict');
const configFile=JSON.parse(require('node:fs').readFileSync(process.env.POCKETMAC_PROFILES||require('node:path').join(__dirname,'../WindowProfiles.json'),'utf8'));
const {apps}=configFile;
const {historyHit,location,viewport,midpoint,railState,visibleRail}=require('../DesktopWeb/Client/touch.js');
const near=(a,b)=>assert.ok(Math.abs(a-b)<1e-6);
let count=0;
for(const [app,rule] of Object.entries(apps))for(const [w,h] of [[320,480],[375,640],[390,700],[430,790],[844,320],[1024,690]]){
  for(const width of [390,500,582,724,960,1440])for(const density of [1,1.25,1.5,2]){
    const iw=1920*density,ih=1080*density;
    const r={x:80/1920,y:30/1080,w:width/1920,h:900/1080};
    const body=viewport(w,h,iw,ih,1,r,midpoint(r));
    assert.ok(body.left+body.width*r.x>=-1e-6&&body.left+body.width*(r.x+r.w)<=w+1e-6);
    assert.ok(body.top+body.height*r.y>=-1e-6&&body.top+body.height*(r.y+r.h)<=h+1e-6);
    const strip=width<=rule.compactUntil?rule.width:rule.wideWidth;
    for(const zoom of [1,2,4]){
      for(const dx of [strip*.5,(strip+width)*.5]){
        const x=r.x+dx/1920,y=r.y+420/1080;
        const view=viewport(w,h,iw,ih,zoom,r,{x,y});
        const phone={x:view.left+x*view.width,y:view.top+y*view.height};
        assert.ok(phone.x>=0&&phone.x<=w&&phone.y>=0&&phone.y<=h);
        const pos=location(view,phone);near(pos.x,x);near(pos.y,y);
        assert.equal(historyHit(pos,r,width,strip),dx<strip);
        near(view.width,body.width*zoom);near(view.height,body.height*zoom);
        if(rule.trigger==='toggleLeft'&&zoom===1){
          const bx=r.x+rule.x/1920,by=r.y+rule.y/1080;
          const at=location(view,{x:view.left+view.width*bx,y:view.top+view.height*by});
          near(at.x,bx);near(at.y,by);
        }
        count++;
      }
    }
  }
}
assert.equal(railState(()=>[0,0,0]),undefined);
// Small geometric contrast patterns, no saved screenshots or user content.
for(const dark of [false,true])for(const density of [.75,1,1.5,2]){
  for(const mode of ['closed','drawer','blank','covered','noButton']){
    const shown=mode==='drawer';
    const ink=dark?230:65,bg=dark?30:250;
    const marks=shown?[[104,23],[22,64],[45,64],[69,64],[24,101]]:
      mode==='blank'?[[99,23]]:[[99,23],[128,23],[157,23],[187,23]];
    const pixels=(x,y)=>{
      if(mode==='covered')return [bg,bg,bg];
      const lights=[[252,78,72],[255,198,0],[44,197,75]];
      for(let k=0;k<3;k++)if(Math.hypot(x-(shown?23:18)-23*k,y-22)<6)return lights[k];
      const gray=marks.some(([u,v])=>!(mode==='noButton'&&u===99)&&Math.hypot(x-u,y-v)<3)?ink:bg;
      return [gray,gray,gray];
    };
    const canvas={width:1920*density,height:1080*density,getContext:()=>({
      getImageData(x,y,width,height){
        assert.equal(x,120*density);assert.equal(y,24*density);
        const data=new Uint8ClampedArray(4*width*height);
        for(let j=0;j<height;j++)for(let i=0;i<width;i++)
          data.set(pixels(i/density,j/density),4*(j*width+i));
        return {data,width,height};
      }
    })};
    const result=visibleRail(canvas,{x:120/1920,y:24/1080,w:700/1920,h:957/1080},700,957,
      'ChatGPT',{buttonX:100,buttonY:23});
    assert.equal(result,shown?true:mode==='closed'?false:undefined,mode);
  }
}
console.log('ChatGPT: open and closed title bars, missing button, blocked and incomplete frames at four densities passed');
console.log(count+' configured sidebar variants passed (6 device sizes, 6 window widths, 4 pixel densities)');

// Exercise all current and future bundle overrides, including the fallback.
const {defaults={},overrides={}}=configFile;
let presets=0;
for(const patch of [{},...Object.values(overrides)]){
  const config={...defaults,...patch};
  for(const [w,h] of [[320,480],[375,640],[390,700],[430,790],[844,320],[1024,690]]){
    for(const width of [390,500,582,724,960,1440])for(const density of [1,1.25,1.5,2]){
      const iw=1920*density,ih=1080*density;
      const r={x:80/1920,y:30/1080,w:width/1920,h:900/1080};
      const full=viewport(w,h,iw,ih,1,r,midpoint(r));
      for(const v of config.views||[]){
        const focal={x:r.x+r.w*v.x,y:r.y+r.h*v.y};
        const view=viewport(w,h,iw,ih,w/(full.width*r.w*v.width),r,focal);
        assert.ok(view.scale>=1&&view.scale<=6);
        const px=view.left+view.width*focal.x,py=view.top+view.height*focal.y;
        assert.ok(px>=-1e-6&&px<=w+1e-6&&py>=-1e-6&&py<=h+1e-6);
        const phone={x:w/2,y:h/2};
        const dest=location(view,phone);
        near(view.left+dest.x*view.width,phone.x);
        near(view.top+dest.y*view.height,phone.y);
        presets++;
      }
    }
  }
}
console.log(presets+' local zoom variants passed across defaults and '+Object.keys(overrides).length+' app overrides');

// Use the exact merged client payload produced by the Swift loader when available.
const {layoutFor,dockItems,layoutModeFor}=require('../DesktopWeb/Client/touch.js');
const payload=process.env.POCKETMAC_UI_CHECK?JSON.parse(require('node:child_process').execFileSync(
  require('node:path').join(__dirname,'../.build/ProfilesTest'),['--client-json'],{encoding:'utf8'})):null;
if(payload){
  let variants=0;
  for(const [app,rule] of Object.entries({'':payload.defaults,...payload.overrides})){
    const chat=['com.openai.codex','com.openai.chat','com.google.antigravity'].includes(app);
    const reader=app==='com.apple.TextEdit'||app.startsWith('com.openai.');
    for(const [w,h] of [[320,540],[360,640],[390,700],[430,780],[700,390],[1024,768],
                        [rule.compactWidth,1000],[rule.compactWidth+1,1000]]){
      const mode=layoutModeFor(rule,w,h),ui=layoutFor(rule,w,h);
      assert.equal(mode,w>h?'landscape':w<=rule.compactWidth?'compact':'base');
      assert.deepEqual(ui,{...rule.layout.base,...rule.layout[mode]});
      const items=dockItems(ui,chat,reader,rule.views);
      assert.equal(new Set(items.map(i=>i.action)).size,items.length);
      assert.ok(items.every(b=>b.title.trim()&&(!['history','content'].includes(b.action)||chat)));
      assert.ok(!items.length||(w-12-(items.length-1)*(ui.gap??3))/items.length>=44);
      variants++;
    }
  }
  console.log(variants+' Swift-to-browser layout variants passed across all configured applications');
}

const {appCards,paneViews}=require('../DesktopWeb/Client/touch.js');
const entries=[
  {app:'飞书',group:'a',main:true,id:'lark'},
  {app:'编辑器',group:'b',id:'doc1',icon:'test'},
  {app:'编辑器',group:'b',id:'doc2',current:true},
  {app:'编辑器',group:'c',id:'separate'}
];
const grouped=appCards(entries,false);
assert.equal(grouped.count,3);
assert.deepEqual(grouped.cards.map(x=>x.id),['lark','doc2','separate']);
assert.equal(grouped.cards[0].title,'飞书');
assert.equal(grouped.cards[1].icon,'test');
assert.deepEqual(appCards(entries,true).cards.map(x=>x.id),['lark','doc1','doc2','separate']);
assert.equal(appCards([],true).cards.length,0);
const split={views:[{y:0},{y:1}],splitAt:370,splitOverlap:6};
assert.equal(paneViews(split,0),null);
assert.equal(paneViews({...split,splitAt:0},974),null);
for(const width of [750,850,974,1280,1600]){
  const [list,detail]=paneViews(split,width);
  near(list.width*width,376);near((1-detail.width)*width,364);
}
console.log('App grouping: app tokens, active document, icon, expanding, five split widths passed');
