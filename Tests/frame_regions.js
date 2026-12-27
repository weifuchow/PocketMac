'use strict';
const assert=require('node:assert/strict');
const vm=require('node:vm'),fs=require('node:fs'),path=require('node:path');
const js=fs.readFileSync(path.join(__dirname,'../DesktopWeb/Client/web.js'),'utf8');
const code=js.slice(js.indexOf('let viewRevision='),js.indexOf('function mods('));
const presented=[],sent=[],draws=[],errors=[],paints=[];
const canvas={width:1,height:1},resolution={};
let decodedWidth=1000,decodedHeight=1800,closed=0;
let clock=0;
const c={Blob,performance:{now:()=>clock},canvas,ctx:{drawImage(pic,...p){draws.push(p)},clearRect(){draws.push('blank')}},
  touch:{scope:0,noteUse(){},applyFocus(m){this.scope=m.scope}},$:()=>resolution,
  queue:null,revision:1,decoding:false,epoch:7,stream:true,active:true,count:0,document:{hidden:false},
  fit(){},connection:'live',send(op,params){if(op==='ack'&&params.drawn)presented.push(params.id);
    sent.push([op,params.id]);return true},tip(e){errors.push(e)},
  requestAnimationFrame(f){paints.push(f)},async createImageBitmap(blob){
    assert.equal(blob.type,new Uint8Array(await blob.arrayBuffer())[0]===137?'image/png':'image/jpeg');
    return {width:decodedWidth,height:decodedHeight,close(){closed++}};
  }};
vm.runInNewContext(code,c);
function packet(seq,scope=null,epoch=7){
  const data=new ArrayBuffer(48),v=new DataView(data);
  const header=[epoch,seq];
  if(scope!==null)header.push(0x504D5231,scope,3840,2160,80,88,1000,1800);
  header.forEach((field,i)=>v.setUint32(i*4,field));
  v.setUint8(header.length*4,scope==null?255:137);
  return data;
}
const next=()=>new Promise(f=>setImmediate(f));
async function paint(){await next();paints.shift()();await next()}
(async()=>{
  const msg={scope:1,window:'one',partial:true,rect:{x:80/3840,y:88/2160,w:1000/3840,h:1800/2160}};
  c.frame(packet(1));await paint();
  c.updateView(msg);
  assert.equal(c.input('down'),false);
  c.frame(packet(2,1));await paint();
  assert.equal(canvas.width,3840);assert.equal(canvas.height,2160);
  assert.equal(resolution.textContent,'1000 × 1800 · 无损');
  assert.deepEqual(draws,[[0,0],'blank',[80,88,1000,1800]]);
  c.frame(packet(3,1));c.frame(packet(4,1));c.frame(packet(5,1));
  c.updateView({...msg,scope:2,window:'two'});
  await next();assert.equal(paints.length,0,'obsolete decode scheduled a display tick');
  assert.equal(draws.at(-1),'blank');
  c.frame(packet(6,1));await next();assert.equal(paints.length,0);
  c.frame(packet(7,2));await paint();
  assert.equal(c.input('down'),true);
  assert.deepEqual(draws.at(-1),[80,88,1000,1800]);
  c.frame(packet(8,1,6));assert.equal(paints.length,0);
  c.updateView({scope:3});c.frame(packet(9));await paint();
  assert.deepEqual(draws.at(-1),[0,0]);
  assert.equal(canvas.width,1000);
  assert.deepEqual(sent.filter(e=>e[0]==='ack').map(e=>e[1]).sort(),[1,2,3,4,5,6,7,9]);
  assert.deepEqual(presented,[1,2,7,9]);
  const overflow=packet(10,3);new DataView(overflow).setUint32(24,3840);
  assert.throws(()=>c.frameRegion(new DataView(overflow)));
  // Compatibility path on the phone: focus changes geometry, the
  // last full frame remains valid while newer frames are in transit.
  const beforeFocus=draws.length;
  c.updateView({...msg,window:'ChatGPT',scope:4,partial:false});
  assert.equal(c.input('down'),true);
  c.frame(packet(10));await next();
  c.updateView({...msg,window:'Antigravity',scope:5,partial:false});
  await paint();
  assert.equal(draws.length,beforeFocus);
  c.frame(packet(11));await paint();
  assert.deepEqual(draws.slice(beforeFocus),[[0,0]]);
  assert.ok(sent.some(([op,id])=>op==='ack'&&id===10));
  // Change only the transport while the same window remains selected.
  c.updateView({...msg,scope:6});
  c.frame(packet(12,6));await paint();
  c.frame(packet(13,6));await next();
  c.updateView({...msg,scope:7,partial:false});
  await paint();
  c.frame(packet(14));await paint();
  assert.deepEqual(draws.at(-1),[0,0]);
  assert.equal(c.input('down'),true);
  assert.ok(sent.some(([op,id])=>op==='ack'&&id===13));
  console.log('Compatibility: full frame retained across focus switches, in-flight region discarded on live crop disable, input restored');
  assert.deepEqual(errors,[]);
  function patch(id,base,x=12,y=20){
    const b=packet(id,base);
    [0x504D4431,base,1000,1800,x,y,120,48].forEach((v,i)=>new DataView(b).setUint32(8+i*4,v));
    return b;
  }
  decodedWidth=120;decodedHeight=48;
  c.frame(patch(15,14));await paint();
  assert.deepEqual(draws.at(-1),[12,20,120,48]);assert.equal(canvas.width,1000);
  assert.equal(resolution.textContent,'1000 × 1800 · 局部更新');
  c.frame(patch(16,15));await paint();
  const at=draws.length;
  c.frame(patch(17,14));await next();
  c.frame(patch(18,16));await next();
  assert.equal(draws.length,at);assert.equal(paints.length,0);
  assert.throws(()=>c.frameRegion(new DataView(patch(17,16,960))));
  decodedHeight=49;c.frame(patch(17,16));await next();
  assert.equal(draws.length,at);assert.equal(paints.length,0);
  decodedWidth=1000;decodedHeight=1800;
  const closeCount=closed;
  c.frame(packet(19));await next();clock+=30;c.frame(packet(20));await next();
  assert.equal(paints.length,1);assert.equal(closed,closeCount+1);
  await paint();
  assert.equal(presented.at(-1),20);assert.ok(!presented.includes(19));
  assert.equal(closed,closeCount+2);
  c.frame(packet(21));await next();c.dropPaint();c.revision++;
  c.frame(packet(22));await next();
  assert.equal(paints.length,2);await paint();assert.equal(presented.at(-1),20);
  await paint();assert.equal(presented.at(-1),22);
  c.frame(packet(23));await next();clock+=14;c.frame(packet(24));await next();
  await paint();await paint();assert.deepEqual(presented.slice(-2),[23,24]);
  c.frame(packet(25));await next();clock+=10;c.frame(packet(26));await next();
  clock+=25;await paint();assert.equal(presented.at(-1),26);assert.ok(!presented.includes(25));
  function scroll(id,dy){
    const b=packet(id,id-1),v=new DataView(b);
    [0x504D5331,id-1,1000,1800,111,92,705,1300,dy].forEach((v32,i)=>v.setUint32(8+i*4,v32));
    v.setUint8(44,137);
    return b;
  }
  decodedWidth=705;decodedHeight=7;
  c.frame(scroll(27,7));await paint();
  assert.deepEqual(draws.slice(-2),[[111,92,705,1293,111,99,705,1293],[111,92]]);
  c.frame(scroll(28,-7));await paint();
  assert.deepEqual(draws.slice(-2),[[111,99,705,1293,111,92,705,1293],[111,1385]]);
  assert.equal(vm.runInNewContext('paintMeter.sample(2).copies',c),2);
  assert.equal(vm.runInNewContext('paintMeter.sample(0).copies',c),0);
  const good=draws.length;
  for(const dy of [0,161,-161,0x80000000])assert.throws(()=>c.frameRegion(new DataView(scroll(29,dy))));
  c.frame(scroll(29,8));await next(); // decoded strip has the wrong height
  c.frame(scroll(30,7));await next(); // requires an unpainted frame
  assert.equal(draws.length,good);assert.equal(paints.length,0);
  decodedWidth=1000;decodedHeight=1800;
  console.log('Scroll: both directions, fixed panes, strip dimensions, stale base and signed displacement limits passed');
  const n=closed;
  c.frame(packet(31));await next();c.frame(packet(32));await next();
  c.dropPaint();c.revision++;await paint();
  assert.equal(closed,n+2);assert.equal(presented.at(-1),28);
  assert.deepEqual(errors,[]);
  console.log('Phone: chained patch, missing base, skipped sequence, invalid dimensions, superseded decode, ACK and stale refresh passed');
  console.log('Browser: desktop, window switch during decode, stale scope, coalescing, ACK, bounds, full-screen restore passed');
})().catch(e=>{console.error(e);process.exitCode=1});
