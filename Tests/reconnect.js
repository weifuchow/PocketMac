'use strict';
// Execute the actual page lifecycle handlers under a deterministic clock.
// No network, desktop access, or calls into an installed application.
const fs=require('node:fs'),path=require('node:path'),vm=require('node:vm'),assert=require('node:assert/strict');
const source=fs.readFileSync(path.join(__dirname,'../DesktopWeb/Client/web.js'),'utf8');
function storage(){
  const values=new Map();
  return {getItem:key=>values.get(key),setItem:(key,v)=>values.set(key,v),removeItem:key=>values.delete(key)};
}
function client(saved=storage(),grants=storage(),start=1000){
  let time=start,serial=0,interval,restored;
  const elements=new Map(),sockets=[],timers=new Map();
  const target=()=>({listeners:{},addEventListener(k,f){this.listeners[k]=f},emit(k,event={}){this.listeners[k]?.(event)}});
  function el(id){
    if(!elements.has(id))elements.set(id,Object.assign(target(),{
      style:{},classList:{remove(){},add(){},toggle(){}},getContext(){return {clearRect(){},drawImage(){}}},
      focus(){},close(){this.open=false},querySelector(q){return el(id+q)},querySelectorAll(){return []},matches(){return false}
    }));
    return elements.get(id);
  }
  class WS {
    constructor(){sockets.push(this);this.readyState=0;this.log=[]}
    open(){this.readyState=1;this.onopen()}
    send(s){this.log.push(JSON.parse(s))}
    close(){this.readyState=3;this.onclose()}
    receive(m){this.onmessage({data:JSON.stringify(m)})}
    paired(ticket='first',remainingSeconds=3600,reconnectSeconds=1800){
      this.receive({type:'paired',ticket,direct:'saved',remainingSeconds,reconnectSeconds});
      this.receive({type:'state',epoch:3,control:true,whole:true,sharing:true,focus:{scope:5}});
    }
    joins(){return this.log.filter(m=>m.op==='join')}
  }
  const touch={enabled:true,cancel(){},resetView(){},report(){},resize(){},closeEditor(){},applyFocus(){},
    bookmark:()=>({id:'selected',pane:1}),restoreBookmark:v=>{restored=v},noteUse(){}};
  const c={document:Object.assign(target(),{hidden:false,getElementById:el}),window:target(),
    sessionStorage:saved,localStorage:grants,location:{hostname:'127.0.0.1',hash:''},WebSocket:WS,
    Date:{now:()=>time},performance:{now:()=>time},innerWidth:390,innerHeight:776,Blob,
    createKeyboard:()=>({reset(){}}),bindTyping:()=>({reset(){},open(){}}),createTouch:()=>touch,
    requestAnimationFrame:f=>f(),cancelAnimationFrame(){},createImageBitmap:async()=>({width:20,height:10,close(){}}),
    clearTimeout:id=>timers.delete(id),setTimeout:(f,ms)=>{timers.set(++serial,{f,at:time+ms});return serial},
    setInterval:f=>{interval=f}};
  vm.runInNewContext(source+'\nthis.status=()=>({connection,active,deadline});',c);
  return {sockets,el,c,saved,grants,now:()=>time,restored:()=>restored,ws:()=>sockets.at(-1),
    hide(){c.document.hidden=true;c.document.emit('visibilitychange');c.window.emit('pagehide')},
    wake(){c.document.hidden=false;c.document.emit('visibilitychange');c.window.emit('pageshow',{persisted:true})},
    tick(ms){time+=ms;for(const [id,t] of [...timers])if(t.at<=time&&timers.delete(id))t.f();interval()},
    async paint(){const b=new ArrayBuffer(9);new DataView(b).setUint32(0,3);this.ws().onmessage({data:b});await new Promise(f=>setImmediate(f))}};
}
{
  const {c}=client();
  const wheel=(dy,now,x=0.5)=>c.scrollPixels({x,y:0.7,dy,dx:0,mods:0},now).dy;
  assert.equal(Array.from({length:120},(_,i)=>wheel(0.21,i*8)).reduce((a,b)=>a+b),25);
  assert.equal(wheel(0.25,1100),0);
  assert.equal(wheel(0.26,1108,0.6),0);
  assert.equal(wheel(-0.41,1116,0.6),0);
  assert.equal(wheel(-0.11,1124,0.6),-1);
  c.release();assert.equal(wheel(-0.28,1132,0.6),0);
}
{
  const a=client(),s=a.ws();s.open();a.el('join').onclick();
  a.c.getComputedStyle=()=>({paddingTop:'24px',paddingBottom:'20px',paddingLeft:'8px',paddingRight:'8px'});
  s.paired();
  const q=s.log.find(m=>m.op==='quality');
  assert.equal(q.scrollCopy,1);assert.equal(q.patches,1);assert.equal(q.vw,374);assert.equal(q.vh,680);
}
async function begin(remaining,grace){
  const a=client(),w=a.ws();w.open();a.el('join').onclick();w.paired('first',remaining,grace);
  await a.paint();assert.equal(a.c.status().connection,'live');return a;
}
(async()=>{
  {
    const a=await begin();
    for(let i=0;i<29;i++){await a.paint()}
    a.tick(1000);
    assert.equal(a.el('liveFPS').textContent,'30 fps');
    assert.equal(a.el('liveRate').textContent,'0.0 Mbps');
    a.hide();assert.equal(a.el('liveFPS').textContent,'—');
    a.wake();a.ws().open();a.ws().paired('next');a.tick(1000);
    assert.equal(a.el('liveP95').textContent,'—');
  }
  for(const elapsed of [100,15000,60000,1799000]){
    const a=await begin(),w=a.ws();
    a.c.input('down');a.hide();assert.equal(w.log.at(-1).op,'pause');
    assert.equal(a.el('screen').width,1);assert.equal(a.c.status().active,false);
    a.tick(elapsed);assert.equal(a.sockets.length,1);a.wake();assert.equal(a.sockets.length,2);
    const next=a.ws();next.open();assert.deepEqual(next.joins(),[{op:'join',ticket:'first'}]);
    next.paired('second');w.receive({type:'ended'});assert.equal(a.saved.getItem('pm-web'),'second');
    assert.equal(a.c.input('down'),false);
    await a.paint();assert.equal(a.c.status().connection,'live');assert.equal(a.restored().pane,1);
    assert.ok(!next.log.some(m=>['down','text','key','wheel','focus'].includes(m.op)));
  }
  for(const [time,limit,grace] of [[1800000,3600,1800],[10000,10,1800],[60000,3600,60]]){
    const a=await begin(limit,grace);a.hide();a.tick(time);a.wake();a.ws().open();
    assert.equal(a.ws().joins().length,0);assert.equal(a.c.status().connection,'idle');
  }
  const a=await begin();a.el('pointer').onclick();a.hide();a.tick(90100);
  const b=client(a.saved,a.grants,a.now());b.ws().open();
  assert.deepEqual(b.ws().joins(),[{op:'join',ticket:'first'}]);
  b.ws().paired('current');await b.paint();assert.equal(b.c.status().active,false);
  b.ws().close();b.tick(301);b.ws().open();b.ws().receive({type:'ended',detail:'new owner'});
  assert.equal(b.saved.getItem('pm-web'),undefined);b.hide();b.wake();
  assert.equal(b.ws().joins().length,1);
  // Rapid task switching: Wi-Fi drops again after state but before any pixels.
  for(const pause of [true,false]){
    const a=await begin();
    if(pause)a.el('pointer').onclick();
    a.hide();a.wake();a.ws().open();a.ws().paired('second');
    assert.equal(a.c.status().connection,'recovering');
    a.hide();a.tick(500);
    const b=client(a.saved,a.grants,a.now());b.ws().open();
    assert.deepEqual(b.ws().joins(),[{op:'join',ticket:'second'}]);
    b.ws().paired('third');assert.equal(b.c.input('down'),false);
    await b.paint();
    assert.equal(b.c.status().active,!pause,'second reconnect must preserve local pause');
    assert.equal(b.restored()?.pane,1,'second reconnect must preserve detail pane');
    assert.equal(b.saved.getItem('pm-return-v1'),undefined);
    assert.ok(!b.ws().log.some(m=>['down','text','key','wheel','focus'].includes(m.op)));
  }
  // A suspended page can retain an unresolved bitmap decoder. A late decode
  // must neither block the new connection nor ACK or unlock its decoder.
  {
    const a=await begin(),bitmaps=[];
    let closed=0;
    a.c.createImageBitmap=()=>new Promise(done=>bitmaps.push(
      ()=>done({width:40,height:20,close(){closed++}})));
    await a.paint();assert.equal(bitmaps.length,1);
    a.hide();a.wake();const next=a.ws();next.open();next.paired('second');
    await a.paint();assert.equal(bitmaps.length,2,'new connection waits for old decoder');
    bitmaps[0]();await a.paint();
    assert.equal(bitmaps.length,2,'old decoder released a new job');
    assert.equal(next.log.filter(m=>m.op==='ack').length,0);
    bitmaps[1]();await new Promise(f=>setImmediate(f));
    assert.equal(a.c.status().connection,'live');assert.equal(bitmaps.length,3);
    bitmaps[2]();await new Promise(f=>setImmediate(f));
    assert.equal(closed,3);assert.equal(next.log.filter(m=>m.op==='ack').length,2);
  }
  // A responsive socket does not prove the pairing request was handled.
  for(const direct of [false,true]){
    const a=client(),old=a.ws();
    if(direct)a.grants.setItem('pm-direct-v1','saved');
    old.open();if(!direct)a.el('join').onclick();
    assert.equal(old.joins().length,1);
    a.tick(4000);old.receive({type:'pong',at:5000});a.tick(1001);
    assert.equal(old.readyState,3);assert.equal(old.log.at(-1).op,'leave');
    a.tick(301);a.ws().open();
    assert.equal(a.ws().joins().length,0);assert.match(a.el('description').textContent,/解锁/);
    old.paired('too-late');assert.equal(a.c.status().connection,'idle');
    a.el('join').onclick();
    a.ws().receive({type:'pending',digits:'1234'});a.tick(5500);
    assert.equal(a.c.status().connection,'pending');
    const stale=a.ws();a.el('cancel').onclick();a.ws().open();stale.paired();
    assert.equal(a.saved.getItem('pm-web'),undefined);
    assert.equal(a.c.status().connection,'idle');
  }
  const d=await begin();d.c.window.emit('offline');d.tick(500);const stuck=d.ws();
  d.tick(5100);assert.equal(stuck.readyState,3);d.c.window.emit('online');d.ws().open();
  assert.equal(d.ws().joins()[0].ticket,'first');assert.equal(d.el('cancel').hidden,false);d.el('cancel').onclick();
  d.ws().open();assert.equal(d.ws().joins().length,0);
  const e=await begin();e.el('stop').onclick();e.ws().close();e.tick(500);e.ws().open();
  assert.equal(e.ws().joins().length,0);
  const f=await begin();f.tick(6800);assert.equal(f.ws().readyState,3);
  f.tick(310);f.ws().open();assert.equal(f.ws().joins()[0].ticket,'first');
  console.log('Reconnect: wake to 29:59, 30:00 expiry, session cap, configured wait, reload, stale socket, offline, double interruption before paint, pause, pairing timeout, cancel and no replay passed');
})().catch(error=>{console.error(error);process.exitCode=1});
