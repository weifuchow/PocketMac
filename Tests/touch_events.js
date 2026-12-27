'use strict';
// Exercise the production handlers in isolation. No browser, network, screen data or host input.
const assert = require('node:assert/strict');
const fs = require('node:fs'),vm = require('node:vm'),path = require('node:path');
const source=fs.readFileSync(path.join(__dirname,'../DesktopWeb/Client/keyboard.js'),'utf8')+'\n'+fs.readFileSync(path.join(__dirname,'../DesktopWeb/Client/touch.js'),'utf8');
const events=[],timers=new Map(),frames=new Map(),elements=new Map();
let clock=1000,id=0;
function element(name){
  if(!elements.has(name))elements.set(name,{
    name,value:'',handlers:{},style:{setProperty(){},removeProperty(){}},classList:{toggle(){},remove(){},add(){}},
    append(...children){for(const item of children){
      if(item.parent)item.parent.children=item.parent.children.filter(c=>c!==item);
      item.parent=this;(this.children??=[]).push(item);
    }},
    firstElementChild:{style:{}},clientWidth:390,clientHeight:260,offsetHeight:52,hidden:false,
    addEventListener(event,fn){this.handlers[event]=fn},
    getBoundingClientRect(){return {left:0,top:52}},
    querySelector(key){return element(name+' '+key)},querySelectorAll(){return []},
    setAttribute(key,value){this[key]=value},close(){this.open=false},showModal(){this.open=true},focus(){},blur(){}
  });
  return elements.get(name);
}
const canvas=element('screen'),port=element('viewport'),pad=element('pad');
canvas.width=1600;canvas.height=900;element('stage').clientHeight=800;
const c={canvas,window:element('window'),document:{body:element('body'),hidden:false},$:element,
  innerWidth:390,innerHeight:800,matchMedia:()=>Object.assign(element('media'),{matches:true}),
  getComputedStyle:()=>({paddingTop:'0px',paddingBottom:'0px'}),
  performance:{now:()=>clock},setTimeout:(fn,ms)=>{timers.set(++id,{fn,at:clock+ms});return id},
  clearTimeout:n=>timers.delete(n),requestAnimationFrame:fn=>{frames.set(++id,fn);return id},
  cancelAnimationFrame:n=>frames.delete(n),connection:'live',active:true,canControl:true,stream:true,
  movement:null,wheel:null,tip(){},schedule(){},send(op){events.push({op});return true},
  input(op,args){if(!c.active)return false;events.push({op,...args});return true},
  flush(){if(c.movement)c.input('move',c.movement);if(c.wheel)c.input('wheel',c.wheel);c.wheel=c.movement=null},
  release(){c.touch.cancel();c.send('release')}
};
c.keyboard={key(code,mods){events.push({op:'key',code,mods})},text(value,done){events.push({op:'text',value});done(true)}};
vm.runInNewContext(source+'\nthis.touch=createTouch()',c);
function tick(ms){
  clock+=ms;
  for(const [key,t] of timers)if(clock>=t.at){timers.delete(key);t.fn()}
  for(const [key,fn] of [...frames]){frames.delete(key);fn(clock)}
}
function touch(target,op,...points){
  tick(16);
  target.handlers['touch'+op]({touches:points.map(([x,y])=>({clientX:x,clientY:y+52})),cancelable:true,preventDefault(){}});
}
function ops(...expected){assert.deepEqual(events.map(e=>e.op),expected);events.length=0}
function tap(target,p){touch(target,'start',p);touch(target,'end')}
const a=[195,130],b=[245,130];
assert.equal(element('padBlock').hidden,true);
element('padToggle').onclick();
assert.equal(element('padBlock').hidden,false);
assert.equal(element('padToggle')['aria-pressed'],'true');
touch(port,'start',a);ops();touch(port,'end');
assert.equal(events[0].count,1);assert.equal(events[0].x,.5);assert.equal(events[0].y,.5);ops('down','up');
tap(port,a);assert.equal(events[0].count,2);ops('down','up');
touch(port,'start',a);tick(555);touch(port,'end');assert.equal(events[0].button,2);ops('down','up');
touch(port,'start',a);touch(port,'move',b);touch(port,'end');ops('down','move','up');
touch(port,'start',a);touch(port,'move',b);touch(port,'cancel');tick(800);ops('down','release');
touch(port,'start',a);touch(port,'start',a,b);touch(port,'move',[145,130],[295,130]);
touch(port,'end',a);touch(port,'end');tick(600);ops();
assert.equal(element('zoom span').textContent,'300%');
touch(port,'start',a);touch(port,'move',b);touch(port,'end');ops();
element('zoom').onclick();assert.equal(element('zoom span').textContent,'适应');
touch(port,'start',a,b);touch(port,'move',[195,100],[245,100]);touch(port,'end',a);touch(port,'end');
assert.ok(events.length>0&&events.every(e=>e.op==='wheel'&&e.dy>0));events.length=0;
c.touch.cancel();tick(50);ops();
touch(pad,'start',a);touch(pad,'move',b);touch(pad,'end');c.flush();ops('move');
element('holdKey').onclick();touch(pad,'start',a);touch(pad,'move',b);touch(pad,'end');c.flush();
c.window.handlers.orientationchange();ops('down','move','release');
assert.equal(element('holdKey')['aria-pressed'],'false');
element('checkInfo').hidden=true;
element('touchKeys').onclick();ops('release');assert.equal(element('padBlock').hidden,true);
assert.equal(element('miniKeys').hidden,false);assert.equal(element('quickRow').hidden,true);
const html=fs.readFileSync(path.join(__dirname,'../DesktopWeb/Client/index.html'),'utf8');
assert.ok(!/id="(mobileText|typingMode|keyboardSwitch|composeBox|commit|pasteOnce)"/.test(html));
element('inputSource').onclick();element('inputSource').onclick();
assert.equal(events[0].code,'Space');assert.equal(events[0].mods,2);ops('key');
element('returnKey').onclick();assert.equal(events[0].code,'Enter');ops('key');
const space=element('spaceKey');
tick(90);ops('anchor');
tap(space,a);space.onclick();assert.equal(events[0].code,'Space');ops('key');
touch(space,'start',a);touch(space,'move',b);touch(space,'end');space.onclick();
assert.equal(events[0].code,'ArrowRight');ops('key');
touch(space,'start',b);touch(space,'move',a);touch(space,'end');assert.equal(events[0].code,'ArrowLeft');ops('key');
touch(space,'start',a);touch(space,'move',[190,195]);touch(space,'end');ops();
touch(space,'start',a);touch(space,'cancel');touch(space,'end');ops();
c.document.hidden=true;tick(450);element('inputSource').onclick();element('returnKey').onclick();ops();c.document.hidden=false;
element('hideKeys').onclick();tick(16);assert.equal(element('padBlock').hidden,false);
c.active=false;c.touch.report();tick(16);assert.equal(element('padBlock').hidden,true);
tap(port,a);touch(port,'start',a);tick(600);touch(port,'end');ops();
console.log('Touch handlers passed: click, double-click, long press, drag, interruption, pinch, pan, glide, pad, rotation, Mac keyboard, read-only');

c.active=true;c.touch.resetView();c.touch.report();tick(16);
const region={x:.25,y:.1,w:.3,h:.7};
c.touch.applyFocus({scope:0,mobileDisplay:true,displayWidth:540});
assert.equal(element('sourceTitle').textContent,'手机扩展屏');
assert.equal(element('desktopLabel').textContent,'整个扩展屏');
touch(port,'start',a);tick(16);touch(port,'move',[198,100]);touch(port,'end');
assert.equal(events.length,1);assert.equal(events[0].op,'wheel');
assert.equal(events[0].dx,0);assert.ok(Math.abs(events[0].dy-30*540/390)<0.01);events.length=0;
touch(port,'start',a);ops('wheel'); // Last coast frame before touchstart.
touch(port,'end');tick(32);ops(); // Braking must not click through.
tap(port,a);ops('down','up');
touch(port,'start',a);touch(port,'move',[240,132]);touch(port,'end');c.touch.cancel();
assert.ok(events.length&&events.every(e=>e.op==='wheel'&&e.dx<0&&e.dy===0));events.length=0;
function coastDistance(width,travel,delay){
  c.touch.applyFocus({scope:0,mobileDisplay:true,displayWidth:width});
  touch(port,'start',a);tick(delay);touch(port,'move',[a[0],a[1]-travel]);touch(port,'end');
  for(let n=0;n<40;n++)tick(16);
  const total=events.reduce((sum,e)=>sum+e.dy,0)*390/width;
  assert.ok(events.every(e=>e.op==='wheel'&&e.dx===0&&e.dy>0));
  events.length=0;
  return total;
}
for(const width of [540,780,980]){
  assert.ok(Math.abs(coastDistance(width,95,0)-coastDistance(540,95,0))<.001);
  assert.ok(Math.abs(coastDistance(width,10,35)-10)<.001,'slow gesture must not coast');
}
console.log('Phone inertia: 540, 780, 980 pt, slow drag, fast fling and stop in screen coordinates passed');
console.log('Independent phone display: one-finger scrolling, pixel gain, axis lock, brake and follow-up tap passed');
assert.equal(element('adaptPanel').hidden,true);
const focus={app:'Test',rect:region,scope:1,reply:true};
c.touch.applyFocus(focus);tick(16);ops('release');
assert.equal(element('sourceTitle').textContent,'桌面设置');
assert.equal(element('focusApp span').textContent,'Test');
assert.equal(c.touch.scope,1);
tap(port,[5,130]);ops(); // black border is outside the selected window
tap(port,a);assert.ok(Math.abs(events[0].x-.4)<1e-8&&Math.abs(events[0].y-.45)<1e-8);ops('down','up');
touch(port,'start',a);touch(port,'move',[195,97]);touch(port,'end');c.touch.cancel();
assert.ok(events.length&&events.every(e=>e.op==='wheel'&&e.dy>0));events.length=0;
element('touchKeys').onclick();tick(125);
const anchor=events.at(-1);ops('release','anchor');
const old=canvas.style.transform;
port.clientHeight=109;
c.touch.resize();
c.touch.receiveAnchor({request:anchor.request,scope:1,point:{x:.52,y:.794}});
const translation=canvas.style.transform.match(/,(-?[.\d]+)px,/);
const caretY=Number(translation[1])+.794*parseFloat(canvas.style.height);
assert.ok(caretY<=port.clientHeight-16&&caretY>=16);
const next=canvas.style.transform;
assert.notEqual(old,next);
c.touch.receiveAnchor({request:anchor.request,scope:0,point:{x:.27,y:.11}});
assert.equal(canvas.style.transform,next);
element('hideKeys').onclick();port.clientHeight=260;tick(16);
c.touch.applyFocus({...focus,reply:false,scope:2,blocked:true});ops('release');
assert.ok(c.touch.paused);tap(port,a);ops();
element('backDesktop').onclick();ops('release','focus');
c.touch.applyFocus({scope:3,reply:true});tick(16);ops('release');
assert.equal(canvas.style.clipPath,'none');
tap(port,a);assert.equal(events[0].x,.5);ops('down','up');
console.log('Focus gestures: cropped taps, borders, scroll, caret tracking, stale anchors, focus loss and desktop return passed');


// Losing focus while typing cancels a pending swipe and blocks all keys. Recovery
// is limited to one raise per interaction. It must never send a click or Return.
const current={...focus,window:'win-one',scope:4};
c.touch.applyFocus(current);ops('release');
element('touchKeys').onclick();ops('release');
touch(space,'start',a);
const background={...current,scope:5,reply:false,blocked:true,reason:'background'};
c.touch.applyFocus(background);
assert.ok(element('touchEditor').inert);assert.ok(c.touch.paused);ops('release');
tick(640);assert.equal(events.at(-1).id,'resume');ops('release','focus');
c.touch.applyFocus({...background,reply:true});tick(4000);ops();
touch(space,'end');element('inputSource').onclick();element('returnKey').onclick();ops();
c.touch.applyFocus({...current,scope:6,reply:false});
assert.ok(!element('touchEditor').inert&&!c.touch.paused);ops('release');
c.touch.applyFocus({...background,scope:7});tick(800);ops('release');
element('refocus').onclick();assert.equal(events.at(-1).id,'resume');ops('release','focus');
c.touch.applyFocus({...current,scope:8,reply:true});ops('release');
c.touch.applyFocus({...current,window:'win-two',scope:9});ops('release');
assert.equal(element('touchEditor').hidden,true);element('returnKey').onclick();ops();
tick(13000);c.touch.applyFocus({...background,window:'win-two',scope:10});tick(900);ops('release');
c.touch.applyFocus({...current,scope:11});ops('release');
c.document.hidden=true;c.touch.applyFocus({...background,scope:12});tick(1000);ops('release');
c.document.hidden=false;c.touch.applyFocus({...current,scope:13});ops('release');
c.touch.applyFocus({...background,scope:14,reason:'missing'});tick(1000);ops('release');
assert.equal(element('refocus').textContent,'重新选择');
console.log('Background: one raise, manual recovery, blocking keys while inactive and no autofire while idle, hidden or missing passed');

// The editor acknowledgement must match a primary tap in the same view.
// Neither a double tap, an old response, a rejected tap nor manual mode opens it.
c.touch.applyFocus({...current,scope:15});tick(500);ops('release');
function primaryTap(){
  tick(500);tap(port,a);
  const request=events[0].tap;
  assert.ok(Number.isInteger(request));assert.equal(events[1].tap,request);
  ops('down','up');return {tap:request,scope:c.touch.scope};
}
const edit=primaryTap();
assert.ok(element('touchEditor').hidden);
c.touch.receiveEditor({...edit,scope:14});c.touch.receiveEditor({...edit,tap:edit.tap-1});ops();
assert.ok(element('touchEditor').hidden);
c.touch.receiveEditor(edit);ops('release');
assert.ok(!element('touchEditor').hidden&&!element('miniKeys').hidden);
element('hideKeys').onclick();tick(510);c.touch.receiveEditor(edit);ops();
assert.ok(element('touchEditor').hidden);
const double=primaryTap();tap(port,a);assert.equal(events[0].count,2);ops('down','up');
c.touch.receiveEditor(double);ops();assert.ok(element('touchEditor').hidden);
const late=primaryTap();tick(900);c.touch.receiveEditor(late);ops();assert.ok(element('touchEditor').hidden);
const hidden=primaryTap();c.document.hidden=true;c.touch.receiveEditor(hidden);c.document.hidden=false;
assert.ok(element('touchEditor').hidden);
element('autoKeysOff').onclick();tick(500);tap(port,a);assert.equal(events[0].tap,undefined);ops('down','up');
element('autoKeysOn').onclick();
const lost=primaryTap();c.touch.applyFocus({...background,scope:16});c.touch.receiveEditor(lost);
assert.ok(element('touchEditor').hidden);ops('release');
c.touch.applyFocus({...current,scope:17});ops('release');
const miss=primaryTap();c.touch.miss({...miss,cause:'covered'});c.touch.receiveEditor(miss);
assert.ok(element('touchEditor').hidden&&!element('coverNotice').hidden);
element('coverDesktop').onclick();assert.equal(events.at(-1).id,'');ops('release','focus');
c.touch.applyFocus({scope:18,reply:true});tick(16);ops('release');
const screen=primaryTap();c.touch.receiveEditor(screen);ops('release');
assert.ok(!element('touchEditor').hidden);
console.log('Auto keyboard: focused and desktop taps, opt-out, wrong scope, double tap, hidden, late, blocked and desktop action passed');

element('hideKeys').onclick();tick(20);
port.clientHeight=790;
const smart={app:'TextEdit',scope:19,phone:true,width:820,window:'phone',reply:true,reader:'TextEdit',
  rect:{x:.05,y:.05,w:.5125,h:.78}};
const render={fit:'whole',toolbarMs:1900,views:[{name:'目录',x:0,y:0.5,width:0.35},{name:'正文',x:1,y:0.4,width:0.5}]};
c.touch.applyFocus({...smart,scope:18.1,window:'bookmark',render});tick(16);ops('release');
assert.equal(element('zoom span').textContent,'适应');
assert.equal(element('appViews').hidden,false);
assert.equal(element('view0').textContent,'目录');assert.ok(element('view2').hidden);
element('view0').onclick();tick(20);ops();
assert.notEqual(element('zoom span').textContent,'适应');
const leftPreset=canvas.style.transform;
element('view1').onclick();tick(20);ops();
assert.notEqual(canvas.style.transform,leftPreset);
tick(1910);assert.equal(element('reopen').hidden,false);
element('reopen').onclick();tick(16);
console.log('Per-app views: full fit, left/right viewport, no input, configured toolbar timeout passed');
c.touch.applyFocus(smart);tick(16);ops('release');
assert.notEqual(element('zoom span').textContent,'适应');
touch(port,'start',[180,380]);touch(port,'move',[183,320]);touch(port,'end');c.touch.cancel();
assert.ok(events.length&&events.every(e=>e.op==='wheel'));events.length=0;
const x0=canvas.style.transform;touch(port,'start',[190,380]);touch(port,'move',[120,380]);touch(port,'end');
assert.notEqual(canvas.style.transform,x0);ops();
tick(3300);assert.equal(element('reopen').hidden,false);
element('reopen').onclick();tick(16);assert.equal(element('reopen').hidden,true);
element('pinTools').onclick();tick(3500);assert.equal(element('reopen').hidden,true);
c.touch.pointerTap({clientX:180,clientY:390,button:0});
assert.equal(events[0].press,true);ops('down','up');
element('readFit').onclick();assert.equal(element('zoom span').textContent,'适应');
element('readBig').onclick();assert.notEqual(element('zoom span').textContent,'适应');
port.clientHeight-=45;c.window.handlers.resize();tick(430);ops();
port.clientWidth=448;c.window.handlers.resize();tick(250);ops();
port.clientWidth=492;c.window.handlers.resize();tick(430);
assert.equal(events.at(-1).id,'refit');ops('release','focus');
c.touch.applyFocus({...smart,scope:19});ops();
port.clientWidth=812;port.clientHeight=336;c.window.handlers.orientationchange();tick(430);
assert.equal(events.at(-1).id,'layout');assert.ok(events.at(-1).ratio>1);ops('release','focus');
c.touch.applyFocus({...smart,scope:20});ops('release');
element('windowMode').onclick();assert.equal(events.at(-1).phone,false);ops('release','focus');
c.touch.applyFocus({...smart,scope:21,phone:false});ops('release');
assert.equal(element('zoom span').textContent,'适应');
console.log('Mobile: reading zoom, scrolling while auto-scaled, horizontal pan, toolbar, pointer taps and rotation passed');

const article=element('readingBody');
article.rows=[];article.replaceChildren=()=>article.rows=[];article.append=p=>article.rows.push(p);
c.document.createElement=tag=>({tag});element('appMenu').showModal();
element('openReader').onclick();assert.ok(element('reader').open);const req=events.at(-1).request;
ops('release','reading');
const guide=fs.readFileSync(path.join(__dirname,'../README.md'),'utf8').split('\n').filter(Boolean).slice(0,3);
c.touch.receiveReading({scope:20,request:req,rows:guide});assert.equal(article.rows.length,0);
c.touch.receiveReading({scope:21,request:req,rows:guide});assert.equal(article.rows.length,3);
assert.equal(article.rows[0].textContent,guide[0]);element('fontUp').onclick();assert.equal(article.style.fontSize,'20px');
assert.equal(element('readSize').textContent,'20');
// A global paragraph rule used to force the visible rows back to 14px.
const css=fs.readFileSync(path.join(__dirname,'../DesktopWeb/Client/web.css'),'utf8');
assert.match(css,/#readingBody\s+p\s*\{[^}]*font-size\s*:\s*inherit\b/);
for(let k=0;k<8;k++)element('fontUp').onclick();
assert.equal(element('readSize').textContent,'28');assert.equal(element('fontUp').disabled,true);
for(let k=0;k<8;k++)element('fontDown').onclick();
assert.equal(article.style.fontSize,'15px');assert.equal(element('fontDown').disabled,true);
element('refreshReader').onclick();const newer=events.at(-1).request;ops('reading');
c.touch.applyFocus({...smart,scope:22,blocked:true,reason:'background'});ops('stopReading','release');
assert.ok(!element('reader').open);assert.equal(article.rows.length,0);
c.touch.receiveReading({scope:21,request:newer,rows:guide});assert.equal(article.rows.length,0);
console.log('Reading: plain text, font control, stale requests, focus interruption and data removal passed');

// Reader failures must never leave a stale document on the screen.
c.touch.applyFocus({...smart,scope:23});ops('release');
element('appMenu').showModal();element('openReader').onclick();
const timed=events.at(-1).request;ops('release','reading');
tick(3550);
assert.match(element('readStatus').textContent,/超时/);
assert.equal(element('refreshReader').disabled,false);
c.touch.receiveReading({scope:23,request:timed,rows:guide});
assert.equal(article.rows.length,0);
element('refreshReader').onclick();const retry=events.at(-1).request;ops('reading');
c.touch.receiveReading({scope:23,request:retry,rows:guide,partial:true});
assert.match(element('readStatus').textContent,/部分内容/);
assert.equal(article.rows.length,3);
element('refreshReader').onclick();const missing=events.at(-1).request;ops('reading');
assert.equal(article.rows.length,0);
c.touch.receiveReading({scope:23,request:missing,rows:[]});
assert.equal(article.rows.length,1);assert.equal(article.rows[0].className,'readEmpty');
element('returnToScreen').onclick();ops('stopReading');
assert.equal(article.rows.length,0);assert.equal(element('reader').open,false);
assert.equal(element('readStatus').textContent,'');
console.log('Reading: timeouts, late responses, partial and empty views, return to screen passed');

// Reproduce the reference window sizes on a nonzero screen origin. Only
// the native app draws the rail. Client coordinates must not jump.
assert.ok(element('chatDock').hidden);
element('phoneMode').onclick();element('readSmart').onclick();
port.clientWidth=390;port.clientHeight=730;
canvas.width=2048;canvas.height=1067;
const chatWindow={...smart,app:'ChatGPT',reader:'ChatGPT',window:'case-reference',scope:24,profile:{trigger:'toggleLeft',buttonX:102,buttonY:23,openMs:300,closeMs:280},
  width:582,height:957,rect:{x:.06,y:.02,w:582/2048,h:957/1067}};
const antiWindow={...chatWindow,reader:null,conversation:'Antigravity',
  app:'Antigravity',window:'anti',width:500,height:900,profile:{trigger:'toggleLeft',buttonX:102,buttonY:20},
  rect:{x:220/2048,y:30/1067,w:500/2048,h:900/1067}};
const shift=()=>canvas.style.transform.match(/translate3d\(([^p]+)px,([^p]+)px,0\)/).slice(1).map(Number);
const snapshot=()=>[canvas.width,canvas.height,canvas.style.width,canvas.style.height,
  canvas.style.clipPath,element('zoom span').textContent,...shift().map(n=>n.toFixed(6))];
function swipeEdge(x1,y1,x2,y2){
  touch(port,'start',[x1,y1]);touch(port,'move',[x2,y2]);touch(port,'end');
}
// Run the actual swipe handlers with the Swift-merged profile. Measure only
// finger-down displacement. macOS apps may implement their own wheel gain.
if(process.argv.includes('--scroll-report')){
  const profile=JSON.parse(require('node:child_process').execFileSync(
    path.join(__dirname,'../.build/ProfilesTest'),['--client-json'],{encoding:'utf8'}));
  const refs=[['com.openai.chat',chatWindow],['com.openai.codex',chatWindow],['com.google.antigravity',antiWindow]];
  let revision=900;
  element('readFit').onclick();
  for(const [bundle,win] of refs){
    const render=profile.overrides[bundle]||profile.defaults;
    const app=profile.apps[win.app];
    function swipe(w,h,sidebar,frameWidth,direction){
      port.clientWidth=c.innerWidth=w;port.clientHeight=c.innerHeight=h;
      canvas.width=frameWidth;canvas.height=Math.floor(frameWidth*1067/2048);
      c.touch.applyFocus({...win,window:bundle+revision,scope:++revision,render,profile:app,sidebar});
      tick(1600);ops('release');
      const x=sidebar?Math.round(w*0.21):Math.round(w*0.68);
      const y=Math.round(h*0.5)+direction*50;
      touch(port,'start',[x,y]);
      for(let i=1;i<=10;i++){
        touch(port,'move',[x,y-i*10*direction]);
        c.flush();
      }
      touch(port,'end');c.touch.cancel();
      assert.equal(events.length,10);
      assert.ok(events.every(e=>e.op==='wheel'&&Math.sign(e.dy)===direction));
      const wheel=events.reduce((sum,e)=>sum+Math.round(e.dy),0);
      events.length=0;
      return Math.abs(wheel)*parseFloat(canvas.style.height)/1067;
    }
    for(const [w,h] of [[340,600],[375,650],[390,700],[430,775]]){
      const ranges=[false,true].map(side=>{
        const distances=[1920,2880,3840].flatMap(width=>[1,-1].map(d=>swipe(w,h,side,width,d)));
        assert.ok(Math.max(...distances)-Math.min(...distances)<1,'resolution or direction changed gain');
        return distances[0];
      });
      const [body,list]=ranges;
      console.log('Swipe '+bundle+' '+w+'x'+h+' 100 CSS px -> body '+body.toFixed(1)+' list '+list.toFixed(1));
      if(process.argv.includes('--check-tracking')){
        assert.ok(Math.abs(body-100)<=14 && Math.abs(body-list)<=15, bundle+' '+w+'px scroll speeds differ');
      }
    }
  }
  process.exit(0);
}
let rev=2400;
for(const win of [chatWindow,antiWindow]){
  const anti=win===antiWindow;
  const apply=(sidebar,patch={},delay=510)=>{
    c.touch.applyFocus({...win,scope:++rev/100,sidebar,...patch});tick(delay);ops('release');
  };
  const request=(id)=>{
    const btn=element(id==='sidebar'?'chatSide':'chatBody');
    btn.onclick();btn.onclick();
    assert.equal(events.at(-1).id,id);
    assert.ok(!('ratio' in events.at(-1))&&!('phone' in events.at(-1)));
    ops('release','focus');
    assert.equal(c.touch.paused,true);
  };
  apply(false);
  assert.equal(element('chatDock').hidden,false);
  assert.equal(element('chatActions').hidden,false);
  assert.equal(element('chatRead').hidden,anti);
  assert.equal(element('chatBody')['aria-pressed'],'true');
  assert.equal(element('zoom span').textContent,'适应');
  const initial=snapshot();
  // "Content" should also reach the host when the sidebar was already open
  // on the Mac before the first focus request.
  request('body');apply(false,{},20);element('chatSide').onclick();ops();tick(470);
  assert.equal(events.at(-1).id,'sidebar');ops('release','focus');
  // Return during the opening animation, including repeated quick taps.
  apply(true,{},25);element('chatBody').onclick();element('chatBody').onclick();ops();tick(510);
  assert.equal(events.at(-1).id,'body');ops('release','focus');
  apply(false);
  // The return tap can even arrive before the Mac acknowledges opening.
  request('sidebar');element('chatBody').onclick();ops();
  apply(true,{},15);tick(510);
  assert.equal(events.at(-1).id,'body');ops('release','focus');
  apply(false);
  request('sidebar');element('chatBody').onclick();
  c.touch.applyFocus({...win,scope:rev/100,reply:true,error:'blocked'});tick(530);ops();
  request('sidebar');apply(true,{},15);element('chatBody').onclick();
  apply(false,{reply:false,blocked:true,reason:'missing'});tick(600);ops();
  apply(false);
  assert.deepEqual(snapshot(),initial);
  request('sidebar');
  assert.deepEqual(snapshot(),initial);
  apply(true,{railWidth:anti?192:undefined},30);
  tap(port,[150,380]);element('chatBody').onclick();element('chatSide').onclick();ops();
  tick(520);
  assert.equal(element('chatSide')['aria-pressed'],'true');
  assert.equal(element('chatBody')['aria-pressed'],'false');
  assert.deepEqual(snapshot(),initial);
  // Both the first history row and the far right of the window remain usable.
  const sx=parseFloat(canvas.style.width),sy=parseFloat(canvas.style.height);
  for(const [x,y] of [[102,20],[115,355],[win.width-13,win.height-30]]){
    const dest={x:win.rect.x+x/2048,y:win.rect.y+y/1067};
    const pos=[shift()[0]+dest.x*sx,shift()[1]+dest.y*sy];
    assert.ok(pos[0]>0&&pos[0]<390&&pos[1]>0&&pos[1]<730);
    tap(port,pos);
    assert.ok(Math.abs(events[0].x-dest.x)<1e-6&&Math.abs(events[0].y-dest.y)<1e-6);
    assert.equal(events[0].press,undefined);ops('down','up');
  }
  swipeEdge(87,430,104,340);c.touch.cancel();
  assert.ok(events.length&&events.every(e=>e.op==='wheel'&&e.dx===0&&e.dy>0&&
    Math.abs(shift()[0]+e.x*sx-87)<.001&&Math.abs(shift()[1]+e.y*sy-430)<.001));
  events.length=0;
  assert.deepEqual(snapshot(),initial);
  request('sidebar');
  apply(true,{railManual:anti?'未识别侧栏宽度':undefined});
  apply(true,{reply:false,profile:{width:216,compactUntil:720,topicsTop:75,maxScale:2.2}});
  assert.deepEqual(snapshot(),initial);
  request('body');apply(false,{},20);tap(port,[150,380]);ops();tick(520);
  assert.equal(element('chatBody')['aria-pressed'],'true');
  assert.deepEqual(snapshot(),initial);
  swipeEdge(25,300,50,299);ops();
  swipeEdge(25,300,185,295);
  assert.equal(events.at(-1).id,'sidebar');ops('release','focus');
  apply(true);assert.deepEqual(snapshot(),initial);
  // Pinch and pan while history is open. Return, reopen, and compare
  // the full transform, not just the numerical zoom label.
  touch(port,'start',[100,340],[200,340]);touch(port,'move',[50,340],[250,340]);touch(port,'end');
  assert.equal(element('zoom span').textContent,'200%');
  swipeEdge(190,400,254,410);ops();
  const enlarged=snapshot();
  swipeEdge(365,250,210,246);
  assert.equal(events.at(-1).id,'body');ops('release','focus');
  apply(false);assert.deepEqual(snapshot(),enlarged);
  request('sidebar');apply(true);assert.deepEqual(snapshot(),enlarged);
  request('body');apply(false);assert.deepEqual(snapshot(),enlarged);
  request('sidebar');
  c.touch.applyFocus({...win,scope:rev/100,error:'目标不可用',reply:true});tick(500);ops();
  assert.equal(element('chatBody')['aria-pressed'],'true');assert.equal(c.touch.paused,false);
  assert.deepEqual(snapshot(),enlarged);
  if(!anti){
    element('touchMenu').showModal();element('chatRead').onclick();
    ops('release','reading');assert.equal(element('touchMenu').open,false);
    assert.equal(element('readSide').hidden,false);
    element('readSide').onclick();ops('stopReading','release','focus');
    apply(true,{blocked:true,reason:'missing'},10);
    assert.equal(element('chatDock').hidden,true);element('chatSide').onclick();ops();
  }else{
    element('chatRead').onclick();ops();
    request('sidebar');apply(true);
    touch(port,'start',[370,300]);touch(port,'move',[200,300]);
    c.touch.applyFocus({...smart,scope:28.07});touch(port,'end');ops('release');
    assert.equal(element('chatDock').hidden,true);assert.equal(element('chatActions').hidden,true);
  }
  console.log(win.app+': fixed viewport, history wheel, precise taps, repeated switch, edge gestures, pinch, pan and failure passed');
}

// Match the hot reload lifecycle without changing the executable or a real window.
const layout20={compactWidth:360,views:[{name:'列表',x:0,y:.5,width:.45}],
  layout:{base:{toolbar:'collapsed',initialZoom:1,zoomStep:2.5,buttons:[
    {action:'history',title:'会话历史'},{action:'content',title:'话题内容'}]},
    compact:{buttons:[{action:'content',title:'正文'},{action:'history',title:'历史'}]},
    landscape:{buttons:[{action:'fit',title:'全窗'},{action:'view0',title:'列表'},
      {action:'reader',title:'阅读'},{action:'more',title:'工具'}]}}};
function actions20(){return element('chatDock').children.map(b=>b['aria-label'])}
c.touch.applyFocus({...chatWindow,scope:28.071,render:layout20});tick(100);ops('release');
assert.deepEqual(actions20(),['会话历史','话题内容']);
element('zoom').onclick();assert.equal(element('zoom span').textContent,'250%');
const kept20=snapshot();
const tweak20={...layout20,layout:{...layout20.layout,base:{...layout20.layout.base,position:'top',
  buttons:[{action:'history',title:'历史'},{action:'keyboard',title:'键盘'},{action:'content',title:'内容'}]}}};
c.touch.applyFocus({...chatWindow,scope:28.072,render:tweak20,reply:false});tick(50);ops('release');
assert.deepEqual(actions20(),['历史','键盘','内容']);assert.deepEqual(snapshot(),kept20);
c.innerWidth=350;c.touch.resize();assert.deepEqual(actions20(),['正文','历史']);
c.innerWidth=824;c.innerHeight=360;c.touch.resize();assert.deepEqual(actions20(),['全窗','列表','阅读','工具']);
element('dockFit').onclick();assert.equal(element('zoom span').textContent,'适应');
element('dockView0').onclick();assert.notEqual(element('zoom span').textContent,'适应');
c.touch.applyFocus({...antiWindow,scope:28.073,render:layout20});tick(100);ops('release');
assert.deepEqual(actions20(),['全窗','列表','工具']);
c.innerWidth=390;c.innerHeight=800;c.touch.resize();assert.deepEqual(actions20(),['会话历史','话题内容']);
c.touch.applyFocus({...smart,scope:28.074,render:layout20});tick(100);ops('release');
assert.equal(element('chatDock').hidden,true);
console.log('Hot layout: app capabilities, order, compact and landscape breakpoints, actions and preserved zoom passed');

// The bounds are calibration dimensions only, never a captured conversation.
const splitConfig=JSON.parse(fs.readFileSync(process.env.POCKETMAC_PROFILES||path.join(__dirname,'../WindowProfiles.json'),'utf8')).overrides?.['com.electron.lark'];
if(splitConfig?.layout?.base?.buttons?.map(b=>b.action).join(',')==='view0,view1'&&splitConfig.views?.length===2){
  const r={x:120/2048,y:70/1067,w:850/2048,h:820/1067};
  const spec={app:'飞书',window:'lark-test',scope:28.08,width:850,height:820,phone:true,rect:r,render:splitConfig};
  c.touch.applyFocus(spec);tick(25);ops('release');
  assert.deepEqual(actions20(),splitConfig.layout.base.buttons.map(b=>b.title));
  for(const i of [0,1,0,1]){
    element('dockView'+i).onclick();tick(20);ops();
    const x=port.clientWidth/2,y=port.clientHeight/2;
    tap(port,[x,y]);const sent=events[0];ops('down','up');
    const scaleX=parseFloat(canvas.style.width),scaleY=parseFloat(canvas.style.height);
    assert.ok(Math.abs(shift()[0]+sent.x*scaleX-x)<1e-5&&Math.abs(shift()[1]+sent.y*scaleY-y)<1e-5);
    const localX=(sent.x-r.x)/r.w;
    if(splitConfig.views[i].width<.6&&splitConfig.views[i].x===i)
      assert.ok(i===0?localX<.43:localX>.44);
    touch(port,'start',[x-25,y],[x+25,y]);
    touch(port,'move',[x-25,y-48],[x+25,y-48]);touch(port,'end');c.touch.cancel();
    assert.ok(events.length&&events.every(e=>e.op==='wheel'&&e.dy>0&&Math.abs(e.x-sent.x)<1e-6));events.length=0;
  }
  if(splitConfig.splitAt>0&&splitConfig.splitAt+100<=974){
    const wide={x:100/2048,y:25/1067,w:974/2048,h:957/1067};
    c.touch.applyFocus({...spec,window:'lark-wide',scope:28.09,rect:wide,width:974,height:957});tick(16);ops('release');
    for(const i of [0,1]){
      element('dockView'+i).onclick();tick(20);ops();
      assert.equal(element('dockView'+i)['aria-pressed'],'true');
      touch(port,'start',[195,315]);touch(port,'move',[195,250]);touch(port,'end');c.touch.cancel();
      assert.ok(events.length&&events.every(e=>e.op==='wheel'&&e.dy>0&&((e.x-wide.x)/wide.w<splitConfig.splitAt/974)===(i===0)));
      events.length=0;
    }
  }
  if(splitConfig.splitAt>0&&splitConfig.splitAt+100<=850){
    c.touch.applyFocus({...spec,scope:46});tick(16);ops('release');
    element('dockView1').onclick();tick(20);ops();
    const bookmark=c.touch.bookmark();assert.equal(bookmark.pane,1);
    c.touch.resetView();tick(16);
    c.touch.applyFocus({...spec,scope:47});tick(16);ops('release');
    c.touch.restoreBookmark({...bookmark,id:'another'});tick(16);ops();
    assert.notEqual(element('dockView1')['aria-pressed'],'true');
    c.touch.restoreBookmark(bookmark);tick(16);ops();
    assert.equal(element('dockView1')['aria-pressed'],'true');
    console.log('Return view: restored the original detail pane only on matching window, no input');
  }
  console.log('Feishu: two configured panes, repeated local switches, click and two-finger scroll routing passed');
}

// A separate picker projects beyond the left edge of the main window.
// Only a deliberate tap sends down/up. No real app or user data are used here.
const wechat={...smart,app:'微信',scope:28.1,phone:true,window:'chat',reader:null,
  width:490,rect:{x:700/2048,y:100/1067,w:490/2048,h:650/1067}};
const picker={x:584/2048,y:245/1067,w:504/2048,h:453/1067};
c.touch.applyFocus(wechat);tick(30);ops('release');
assert.equal(element('panelNav').hidden,true);
c.touch.applyFocus({...wechat,picker,scope:28.2});tick(30);ops('release');
assert.equal(element('panelNav').hidden,false);
assert.equal(element('panelShow')['aria-pressed'],'true');
const pp=(x,y)=>[shift()[0]+(picker.x+x*picker.w)*parseFloat(canvas.style.width),
  shift()[1]+(picker.y+y*picker.h)*parseFloat(canvas.style.height)];
assert.ok(pp(.001,.01)[0]>0 && pp(.999,.99)[0]<390);
tap(port,pp(.04,.5));assert.ok(events[0].picker&&events[0].x<wechat.rect.x&&!events[0].press&&!events[0].tap);ops('down','up');
touch(port,'start',pp(.1,.6));touch(port,'move',pp(.16,.18));touch(port,'end');c.touch.cancel();
assert.ok(events.length&&events.every(e=>e.op==='wheel'&&e.picker&&e.dy>0&&e.dx===0));events.length=0;
touch(port,'start',pp(.85,.95));touch(port,'move',pp(.1,.89));touch(port,'end');tick(16);
assert.ok(events.length&&events.every(e=>e.op==='wheel'&&e.picker&&e.dx>0&&e.dy===0));events.length=0;
element('panelMain').onclick();tick(30);ops('release');
assert.equal(element('panelMain')['aria-pressed'],'true');
element('panelShow').onclick();tick(30);ops('release');
touch(port,'start',pp(.1,.5));c.touch.applyFocus({...wechat,scope:28.3});touch(port,'end');tick(300);ops('release');
assert.equal(element('panelNav').hidden,true);
console.log('Picker: protruding edge, vertical/horizontal scroll, no phantom tap, main view and dismissal passed');

// Drive the actual dynamically rendered mini keys and the production transmit
// queue together. No UI automation, network requests or global events.
timers.clear();frames.clear();events.length=0;
const mini=element('miniKeys'),outbound=[],problems=[];
mini.replaceChildren=()=>mini.items=[];mini.append=row=>mini.items.push(row);
c.document.createElement=tag=>({tag,items:[],append(v){this.items.push(v)},setAttribute(k,v){this[k]=v}});
c.record=(op,payload)=>{outbound.push({op,...payload});return true};
c.fail=note=>problems.push(note);
vm.runInNewContext('this.keyboard=createKeyboard(record,fail);this.touch=createTouch()',c);
c.touch.applyFocus({...chatWindow,scope:29,render:{layout:{base:{inputShortcut:'controlOptionSpace',numberRow:true}}}});tick(16);events.length=0;
element('chatKeys').onclick();tick(16);
const miniPress=label=>mini.items.flatMap(row=>row.items).find(button=>button.textContent===label).onclick();
function sequence(){miniPress('h');miniPress('i');element('returnKey').onclick()}
function confirmLast(ok=true){c.keyboard.accept({request:outbound.at(-1).request,ok})}
assert.equal(mini.items.length,4);
element('inputSource').onclick();miniPress('2');assert.equal(outbound.length,1);
assert.equal(outbound[0].code,'Space');assert.equal(outbound[0].mods,6);
confirmLast();assert.equal(outbound.at(-1).code,'Digit2');confirmLast();
element('numberKeys').onclick();assert.equal(mini.items.length,3);
element('numberKeys').onclick();assert.equal(mini.items.length,4);
c.touch.applyFocus({...chatWindow,scope:29.1,render:{layout:{base:{numberRow:false,spaceSwipe:false}}}});tick(400);
assert.equal(mini.items.length,3);
space.onclick();assert.equal(outbound.at(-1).code,'Space');assert.equal(outbound.at(-1).mods,0);confirmLast();
console.log('Mac keyboard: both input shortcuts, no mobile IME, debounce, number row, hot layout, cursor swipes and cancellation passed');
for(const delay of [0,1,16,80,240,850]){
  outbound.length=0;sequence();
  assert.deepEqual(outbound.map(m=>m.code),['KeyH']);
  tick(delay);confirmLast();const ackH=outbound[0].request;
  c.keyboard.accept({request:ackH,ok:true}); // duplicate H cannot confirm I
  assert.deepEqual(outbound.map(m=>m.code),['KeyH','KeyI']);
  tick(delay);confirmLast();tick(delay);confirmLast();tick(2350);
  assert.deepEqual(outbound.map(m=>m.code),['KeyH','KeyI','Enter']);
}
assert.equal(problems.length,0);
outbound.length=0;sequence();confirmLast();confirmLast(false);tick(2350);
assert.deepEqual(outbound.map(m=>m.code),['KeyH','KeyI']);
outbound.length=0;sequence();tick(2350);confirmLast();tick(2400);
assert.deepEqual(outbound.map(m=>m.code),['KeyH']);
outbound.length=0;sequence();c.touch.applyFocus({...smart,scope:30});confirmLast();tick(2600);
assert.deepEqual(outbound.map(m=>m.code),['KeyH']);
console.log('Mini keyboard: ordered h,i,Return at 6 acknowledgement delays, no resends after refusal, timeout or focus change');
