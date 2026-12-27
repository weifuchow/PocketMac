'use strict';
const assert=require('node:assert/strict');
const vm=require('node:vm'),fs=require('node:fs'),path=require('node:path');
const js=fs.readFileSync(path.join(__dirname,'../DesktopWeb/Client/web.js'),'utf8');
const code=js.slice(js.indexOf('let viewRevision='),js.indexOf('function mods('));
const sent=[],draws=[],errors=[],paints=[];
const canvas={width:1,height:1},resolution={};
const c={Blob,canvas,ctx:{drawImage(pic,...p){draws.push(p)},clearRect(){draws.push('blank')}},
  touch:{scope:0,noteUse(){},applyFocus(m){this.scope=m.scope}},$:()=>resolution,
  queue:null,revision:1,decoding:false,epoch:7,stream:true,active:true,count:0,document:{hidden:false},
  fit(){},connection:'live',send(op,params){sent.push([op,params.id]);return true},tip(e){errors.push(e)},
  requestAnimationFrame(f){paints.push(f)},async createImageBitmap(blob){
    assert.equal(blob.type,new Uint8Array(await blob.arrayBuffer())[0]===137?'image/png':'image/jpeg');
    return {width:1000,height:1800,close(){}};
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
  console.log('Browser: desktop, window switch during decode, stale scope, coalescing, ACK, bounds, full-screen restore passed');
})().catch(e=>{console.error(e);process.exitCode=1});
