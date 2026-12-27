'use strict';
const $=k=>document.getElementById(k), canvas=$('screen'), tools=$('tools'), ctx=canvas.getContext('2d',{alpha:false});
const local=location.hostname==='127.0.0.1';
$('address').textContent=(local?'本机':'局域网')+'  ·  '+location.hostname;
$('safety').textContent=local?'仅与这台 Mac 直接连接':'局域网直连 · HTTP 未加密，请使用可信网络';
let touch=null;
let socket,retry=0,connection='offline',ticket='',epoch=-1,stream=false,canControl=false,active=false;
let screenMode=false,actual=false,count=0,restore=0,refresh=0,decoding=false,queue=null,revision=0,lastPong=0;
let scrollCarry=null;
let lastPosition=null,drag=false,movement=null,wheel=null,animation=0,lastDown=0,prevPoint=null;
const keyboard=createKeyboard(input,message=>{
  if($('inputPanel').open){
    $('inputError').textContent=message;$('inputError').hidden=false;
  }else tip(message);
},(text,ok,result)=>{
  $('keyStatus').textContent=ok===false?'失败':text;
  $('keyStatus').classList.toggle('error',ok===false);
  if(result?.sourceChanged===false)tip('未检测到输入法变化，请核对 Mac 输入源和快捷键');
  if(result?.sourceChanged===true)$('keyStatus').textContent='已切换';
  if(result?.check)$('checkReport').textContent=result.check;
});
const capture=$('desktopCapture');
const desktopTyping=bindTyping(capture,keyboard,{allowFullscreenExit:()=>!!document.fullscreenElement});
function focusKeys(e){
  if(!active||touch?.enabled||$('inputPanel').open)return;
  if(e){
    capture.style.left=Math.max(0,Math.min(innerWidth-2,e.clientX))+'px';
    capture.style.top=Math.max(0,Math.min(innerHeight-2,e.clientY))+'px';
  }
  capture.focus({preventScroll:true});
}
function remember(value){
  ticket=value;
  if(!value){forgetReturn();retrying=false}
  try{if(value)sessionStorage.setItem('pm-web',value);else sessionStorage.removeItem('pm-web')}catch{}
}
try{ticket=sessionStorage.getItem('pm-web')||''}catch{}
// Only a fresh navigation or an explicit button can request ownership.
// A background tab reconnecting its socket must never evict another page.
const grantKey='pm-direct-v1';
let invitation=/^#join=([A-F0-9-]{72})$/i.exec(location.hash)?.[1]||'';
let firstOpen=true,grant='';
if(invitation){
  try{history.replaceState(null,'',location.pathname+location.search)}catch{}
}
function savedGrant(){
  try{return localStorage.getItem(grantKey)||grant}catch{return grant}
}
function saveGrant(value,expected){
  grant=value||'';
  try{
    if(grant)localStorage.setItem(grantKey,grant);
    else if(!expected||localStorage.getItem(grantKey)===expected)localStorage.removeItem(grantKey);
  }catch{}
}
let submitted='',joinIssue='';
function requestJoin(props){
  if(!send('join',props))return false;
  const ws=socket;
  clearTimeout(watchdog);
  // A host may answer pings but never acknowledge a join. Do not leave
  // a stale socket able to complete a cancelled or timed-out pairing.
  watchdog=setTimeout(()=>{
    if(ws!==socket||connection!=='joining')return;
    joinIssue='Mac 未响应连接请求，请确认已解锁后重试。';
    send('leave');submitted='';disconnect(ws);
  },5000);
  return true;
}
function directJoin(){
  const key=invitation||savedGrant();
  if(!key||!requestJoin({direct:key}))return false;
  submitted=key;invitation='';
  show('joining','正在直连 Mac','正在切换到这个页面…');return true;
}
function send(op,props={}){
  if(socket?.readyState!==1 || socket.bufferedAmount>262144)return false;
  try{socket.send(JSON.stringify({op,...props}));return true}catch{return false}
}
function show(mode,heading,description,digits=''){
  connection=mode;
  $('stage').hidden=mode!=='live';
  $('top').hidden=$('home').hidden=mode==='live';
  $('sky').hidden=mode==='live';
  $('heading').textContent=heading||'';
  $('description').textContent=description||'';
  $('digits').hidden=!digits;$('digits').textContent=digits;
  $('join').hidden=!['idle','offline'].includes(mode);
  $('join').disabled=mode!=='idle';
  $('cancel').hidden=!['joining','pending','paired','recovering'].includes(mode);
  $('cancel').textContent=mode==='paired'?'断开连接':mode==='recovering'?'停止重连':'取消连接';
  $('macIcon').hidden=mode==='paired'||mode==='recovering';$('loading').hidden=!$('macIcon').hidden;
}
function idle(msg){
  show('idle','远程桌面',msg||'连接后，在 Mac 上选择要共享的屏幕或窗口。');
}
let detail=false,detailTimer=0;
function quality(){
  const vv=window.visualViewport,stage=$('stage');
  const style=touch?.enabled&&typeof getComputedStyle==='function'?getComputedStyle(stage):null;
  const inset=key=>parseFloat(style?.[key])||0;
  // CSS points after browser chrome and device insets. Fixed while streaming.
  const vw=Math.round((vv?.width||innerWidth)-inset('paddingLeft')-inset('paddingRight'));
  const vh=Math.round((vv?.height||innerHeight)-inset('paddingTop')-inset('paddingBottom')-(touch?.enabled?52:0));
  send('quality',{mode:$('quality').value,detail,regions:1,patches:1,scrollCopy:1,vw,vh});
}
let sizeTimer=0;
function pendingViewport(){
  clearTimeout(sizeTimer);
  if(ticket&&!stream&&!document.hidden)sizeTimer=setTimeout(()=>{
    if(ticket&&!stream&&!document.hidden)quality();
  },350);
}
window.addEventListener('resize',pendingViewport);
window.visualViewport?.addEventListener('resize',pendingViewport);
function requestDetail(on){
  if(on===detail)return;
  detail=on;clearTimeout(detailTimer);
  if($('quality').value==='auto')detailTimer=setTimeout(quality,on?80:350);
}
function release(){
  touch?.cancel();
  if(drag||active)send('release');
  drag=false;lastPosition=movement=wheel=scrollCarry=null;
  if(animation)cancelAnimationFrame(animation);animation=0;
}
function setActive(on){
  if(!on){release();keyboard.reset();desktopTyping.reset()}
  active=!!on&&canControl;
  $('pointer').classList.toggle('on',active);
  $('pointer').querySelector('span').textContent=active?'控制中':canControl?'已暂停':'只读';
  $('keyboard').disabled=!active;
  canvas.classList.toggle('active',active);
  if(!active&&$('inputPanel').open)$('inputPanel').close();
  if(active){desktopTyping.open();focusKeys()}
  touch?.report();
}
function blank(){
  keyboard.reset();desktopTyping.reset();
  touch?.closeEditor();
  if($('touchMenu').open)$('touchMenu').close();
  // An old bitmap promise or animation callback can stay suspended on iOS.
  // Only the current revision may hold or release this decoder slot.
  dropPaint();paintMeter.reset();
  for(const key of ['liveFPS','liveP95','liveRate','resolution'])$(key).textContent='—';
  revision++;decoding=false;queue=null;count=0;previousView='';partial=waitingPixels=false;canvas.width=canvas.height=1;
  $('scrollMeter').hidden=true;
  $('words').value='';$('hint').hidden=true;
  if($('inputPanel').open)$('inputPanel').close();
}
function reset(){
  detail=false;clearTimeout(detailTimer);
  $('stage').classList.remove('checking');$('checkInfo').hidden=true;
  canControl=false;setActive(false);touch?.resetView();stream=false;epoch=-1;blank();
  if(document.fullscreenElement)document.exitFullscreen().catch(()=>{});
}
// The Mac owns the expiration time. A background page keeps its one-tab
// proof and presentation state only, never a bitmap, a draft or pending input.
let backoff=300,deadline=0,sessionEnd=0,grace=1800000,watchdog=0;
let returnView=null,retrying=false,hiddenPage=false,pausedHere=false;
const returnKey='pm-return-v1';
if(ticket){
  try{
    const state=JSON.parse(sessionStorage.getItem(returnKey));
    if(state&&Number.isFinite(state.until)){
      deadline=state.until;returnView=state.view;pausedHere=state.paused===true;
    }
  }catch{}
}
function forgetReturn(){
  returnView=null;deadline=0;pausedHere=false;
  try{sessionStorage.removeItem(returnKey)}catch{}
}
function saveReturn(){
  if(!ticket||deadline)return;
  deadline=Math.min(Date.now()+grace,sessionEnd||Infinity);
  if(connection==='live'){
    returnView=touch?.bookmark();
    pausedHere=canControl&&!active;
  }
  try{sessionStorage.setItem(returnKey,JSON.stringify({until:deadline,view:returnView,paused:pausedHere}))}catch{}
}
function recovering(){
  const seconds=Math.max(0,Math.ceil((deadline-Date.now())/1000));
  const left=Math.floor(seconds/60)+' 分 '+String(seconds%60).padStart(2,'0')+' 秒';
  show('recovering','正在恢复连接','请保持在原局域网内。预计可重连时间还剩 '+left+'。');
}
function showDrop(){
  $('lamp').className='';$('online').textContent='连接中断';$('ping').textContent='';
  if(ticket)recovering();
  else show('offline','等待 Mac 上线','网络恢复后会自动检测主机。');
}
function disconnect(ws,background=false){
  if(!ws||socket!==ws)return;
  clearTimeout(watchdog);clearTimeout(retry);
  saveReturn();
  if(background&&ticket)send('pause');
  socket=null;
  if(ws.readyState<2)ws.close();
  reset();showDrop();
  if(!background&&!document.hidden&&!hiddenPage){
    retry=setTimeout(connect,backoff);
    backoff=Math.min(4000,Math.ceil(backoff*1.6));
  }
}
function connect(){
  clearTimeout(retry);
  if(hiddenPage||document.hidden||socket?.readyState===0||socket?.readyState===1)return;
  const ws=new WebSocket('ws://'+location.hostname+(local?':48767/':':48768/'),'pocketmac.v1');
  socket=ws;ws.binaryType='arraybuffer';
  watchdog=setTimeout(()=>disconnect(ws),5000);
  ws.onopen=()=>{
    if(ws!==socket)return;
    clearTimeout(watchdog);
    if(document.hidden||hiddenPage){disconnect(ws,true);return}
    lastPong=performance.now();
    $('lamp').className='good';$('online').textContent='主机在线';
    send('ping',{at:lastPong});
    const initial=firstOpen;firstOpen=false;
    // A reload of a suspended tab must not use the persistent direct grant
    // to steal control from a newer page. An explicit QR is a new invitation.
    if(initial&&invitation){remember('');if(directJoin())return}
    if(ticket){
      if(deadline&&Date.now()>=deadline){remember('');idle('已超过重连时间，请重新连接。');return}
      saveReturn();retrying=true;recovering();
      if(!send('join',{ticket})){disconnect(ws);return}
      watchdog=setTimeout(()=>disconnect(ws),4000);
    }else if(!initial||!directJoin()){idle(joinIssue);joinIssue=''}
  };
  ws.onmessage=e=>{
    if(ws!==socket)return;
    if(typeof e.data!=='string'){if(stream)paintMeter.bytes+=e.data.byteLength;frame(e.data);return}
    const m=JSON.parse(e.data);
    switch(m.type){
      case 'inputResult':
        keyboard.accept(m);
        if(m.ok&&!m.verified)touch?.seekAnchor(145);
        break;
      case 'windows':
        if(m.epoch===epoch){
          if(m.busy)$('appNotice').textContent='请稍后点刷新';
          else touch?.listApps(m.items);
        }
        break;
      case 'focus':if(m.epoch===epoch)updateView(m);break;
      case 'anchor':if(m.epoch===epoch)touch?.receiveAnchor(m);break;
      case 'reading':if(m.epoch===epoch)touch?.receiveReading(m);break;
      case 'editor':if(m.epoch===epoch)touch?.receiveEditor(m);break;
      case 'miss':
        if(m.epoch===epoch&&touch?.scope===m.scope&&!touch.paused)touch.miss(m);
        break;
      case 'pong':{
        lastPong=performance.now();
        const v=Math.max(1,Math.round(lastPong-m.at))+' ms';
        $('ping').textContent=$('latency').textContent=v;break;
      }
      case 'pairRequired':
        clearTimeout(watchdog);
        remember('');saveGrant('',submitted);submitted='';deadline=0;
        idle('直连授权已失效。请重新扫码或点「连接 Mac」核对数字。');break;
      case 'busy':
        clearTimeout(watchdog);
        if(submitted){invitation=submitted;submitted='';remember('');idle('Mac 正在处理其他操作，请点「连接 Mac」重试。');break}
        if(ticket&&Date.now()<deadline){disconnect(ws);break}
        remember('');idle('主机已有连接或正在处理其他请求。请稍后重试。');break;
      case 'pending':
        clearTimeout(watchdog);
        remember('');show('pending','核对连接码','请在 Mac 的 PocketMac Web 面板核对数字，点击「数字相同，允许连接」。',m.digits);break;
      case 'paired':
        clearTimeout(watchdog);backoff=300;
        saveGrant(m.direct);submitted='';remember(m.ticket);deadline=0;
        grace=Math.min(1800,Math.max(1,m.reconnectSeconds||1800))*1000;
        sessionEnd=Date.now()+1000*(m.remainingSeconds??3600);
        if(document.hidden||hiddenPage){disconnect(ws,true);break}
        quality();break;
      case 'state':{
        const changed=epoch!==m.epoch;
        if(changed){reset();epoch=m.epoch}
        screenMode=m.whole;stream=m.sharing;
        const old=canControl;canControl=!!(m.control||m.checking);
        updateView(m.focus);
        if(m.cursor)touch?.setPosition(m.cursor);
        const stayPaused=pausedHere&&retrying;
        // Keep the return state until a frame of this connection is drawn.
        // Another suspension can arrive between the handshake and first paint.
        if(returnView&&stream&&changed)touch?.restoreBookmark(returnView);
        if(!stream){retrying=false;forgetReturn()}
        if(m.checking){
          $('stage').classList.add('checking');$('checkInfo').hidden=false;
          if(changed)$('checkReport').textContent='等待按键';
          show('live');setActive(true);fit();reveal();
          if(touch.enabled)touch.showEditor();else focusKeys();
          break;
        }
        if(!stream){
          setActive(false);
          show('paired',m.choosing?'请在 Mac 上选择画面':'已连接 Mac',m.notice||(m.mobileDisplay?'请在 Mac 带入主窗口，再从系统选择器中选择 PocketMac Mobile。':'在 Mac 面板点击「共享屏幕」「共享窗口」或「创建手机扩展屏」。'));
        } else {
          if(changed||!old||!canControl)setActive(canControl&&!stayPaused);
          if(connection!=='live'&&!retrying)show('paired','正在接收画面','如果窗口已最小化，请在 Mac 上恢复。');
          if(old!==canControl)tip(canControl?'键鼠已开启，点击画面即可操作':'主机已关闭键鼠');
        }
        break;
      }
      case 'ended':
        clearTimeout(watchdog);submitted='';deadline=0;remember('');reset();
        idle(m.replaced?'已由新页面接管，点「连接 Mac」可以切回来。':m.detail);break;
    }
  };
  ws.onclose=()=>disconnect(ws);
}
function leave(){
  clearTimeout(watchdog);clearTimeout(retry);
  const cancelling=connection==='recovering',pairing=connection==='joining'||connection==='pending';
  send('leave');submitted='';remember('');reset();
  if(cancelling||pairing){
    const ws=socket;socket=null;ws?.close();firstOpen=false;
    joinIssue=pairing?'已取消连接。':'已停止重试。如需立即结束共享，请在 Mac 端点「断开」。';
    show('offline','远程桌面',joinIssue);
    connect();
  }else idle('已停止共享。');
}
$('endCheck').onclick=()=>send('endCheck');
$('join').onclick=()=>{
  if(connection==='idle'&&!directJoin()&&requestJoin())show('joining','正在请求连接','等待 Mac 确认。');
};
$('cancel').onclick=$('stop').onclick=leave;
$('helpOpen').onclick=()=>$('guide').showModal();$('helpClose').onclick=()=>$('guide').close();
$('quality').onchange=()=>{quality();tip('画质已切换，将在画面更新时生效')};
$('pointer').onclick=()=>{
  if(!canControl){tip(screenMode?'请在 Mac 开启键鼠控制':'单窗口仅可查看，请在 Mac 共享屏幕以控制');return}
  setActive(!active);tip(active?'键鼠已开启':'本地已暂停输入');
};
function tip(text){
  clearTimeout(refresh);$('hint').textContent=text;$('hint').hidden=false;
  refresh=setTimeout(()=>$('hint').hidden=true,3100);
}
function reveal(){
  clearTimeout(restore);tools.classList.remove('hide');
  restore=setTimeout(()=>{if($('checkInfo').hidden&&!tools.matches(':hover,:focus-within'))tools.classList.add('hide')},2800);
}
tools.addEventListener('pointerleave',reveal);tools.addEventListener('focusout',reveal);
document.addEventListener('pointermove',e=>{if(e.pointerType!=='touch'&&e.clientY<32&&!drag)reveal()});
function fit(){
  if(touch?.enabled){touch.resize();return}
  const f=actual?1:Math.min(innerWidth/canvas.width,innerHeight/canvas.height);
  canvas.style.width=Math.max(1,Math.round(canvas.width*f))+'px';
  canvas.style.height=Math.max(1,Math.round(canvas.height*f))+'px';
  $('viewport').style.placeItems=actual?'safe center':'center';
}
$('fitMode').onclick=()=>{actual=!actual;$('fitMode').querySelector('span').textContent=actual?'原大':'适应';fit();focusKeys()};
$('full').onclick=async()=>{
  try{if(document.fullscreenElement)await document.exitFullscreen();else await $('stage').requestFullscreen();focusKeys()}
  catch{tip('当前浏览器不支持全屏，请在独立浏览器打开')}
};
window.addEventListener('resize',fit);
document.addEventListener('fullscreenchange',()=>{fit();reveal()});
let viewRevision=0,previousView='',partial=false,waitingPixels=false;
// Per-connection counters only. Never store a frame, title, or input in telemetry.
const paintMeter={
  at:performance.now(),last:null,gaps:[],bytes:0,copies:0,
  reset(){this.at=performance.now();this.last=null;this.gaps=[];this.bytes=this.copies=0},
  painted(copied){
    if(copied)this.copies++;
    const now=performance.now();
    if(this.last!==null&&now>=this.last&&now-this.last<500&&this.gaps.length<180)this.gaps.push(now-this.last);
    this.last=now;
  },
  sample(n){
    const now=performance.now(),ms=Math.max(1,now-this.at);
    const fps=Math.round(n*1000/ms),mbps=this.bytes*0.008/ms;
    const p95=this.gaps.length>=10?Math.round(this.gaps.sort((a,b)=>a-b)[Math.ceil(this.gaps.length*0.95)-1]):null;
    const copies=this.copies;
    this.gaps.length=0;this.at=now;this.bytes=this.copies=0;
    return {fps,p95,mbps,copies};
  }
};
function updateView(m){
  if(!m)return;
  if(touch?.scope!==m.scope){
    viewRevision++;
    const key=JSON.stringify([m.window,m.rect,m.picker]);
    if((partial||m.partial)&&previousView!==key){
      ctx.clearRect(0,0,canvas.width,canvas.height);
      $('resolution').textContent='正在切换';
      waitingPixels=true;
    }
    partial=!!m.partial;
    previousView=key;
  }
  touch?.applyFocus(m);
}
// PMR1 is a focused area in desktop coordinates. PMD1 instead updates a
// small piece of the most recently acknowledged phone image, at 1:1 scale.
function frameRegion(view){
  if(view.byteLength<12)return null;
  const tag=view.getUint32(8),scroll=tag===0x504D5331,patch=scroll||tag===0x504D4431;
  if(!patch&&tag!==0x504D5231)return null;
  if(view.byteLength<=40)throw Error('short frame');
  const [scope,sw,sh,x,y,w,h]=[12,16,20,24,28,32,36].map(i=>view.getUint32(i));
  if(!w||!h||sw>3840||sh>3840||x+w>sw||y+h>sh)throw Error('bad region');
  // PMS1 carries a signed vertical offset and only the newly exposed rows.
  if(scroll){
    if(view.byteLength<=44)throw Error('short scroll');
    const shift=view.getInt32(40),rows=Math.abs(shift);
    if(!rows||rows>160||rows*4>h||sw*sh>2600000||w*rows>180000||view.getUint8(44)!==137)throw Error('bad scroll');
    return {patch:true,base:scope,sw,sh,x,y,w,h,shift,rows};
  }
  if(patch&&(sw*sh>2600000||w*h>180000||view.getUint8(40)!==137))throw Error('bad patch');
  return patch?{patch:true,base:scope,sw,sh,x,y,w,h}:{scope,sw,sh,x,y,w,h};
}
let lastFullID=null,readyPaint=null,nextPaint=null,paintPending=false;
function dropPaint(){
  readyPaint?.image.close();
  nextPaint?.image.close();
  readyPaint=nextPaint=null;paintPending=false;lastFullID=null;
}
function frame(buf){
  if(buf.byteLength<=8||!stream||document.hidden)return;
  const view=new DataView(buf),id=view.getUint32(4);
  if(view.getUint32(0)!==epoch)return;
  if(queue)send('ack',{id:queue.id,drawn:false});
  queue={id,buf,rev:revision,viewRev:viewRevision};
  pump();
}
function currentImage(item,area){
  if(item.rev!==revision||item.viewRev!==viewRevision||!stream||document.hidden)return false;
  if(!area)return true;
  if(!area.patch)return area.scope===touch?.scope;
  return !waitingPixels&&!partial&&lastFullID===area.base&&item.id===((area.base+1)>>>0)&&
    canvas.width===area.sw&&canvas.height===area.sh;
}
// Decode the second in-flight packet while the first waits for display.
// Preserve cadence during normal jitter, but drop stale work after a stall.
function schedulePaint(){
  if(paintPending||!readyPaint)return;
  paintPending=true;
  const rev=revision;
  requestAnimationFrame(()=>{if(rev===revision)paintLatest()});
}
function skipPaint(paint){
  paint.image.close();
  send('ack',{id:paint.item.id,drawn:false});
}
async function pump(){
  if(decoding||!queue||nextPaint)return;
  decoding=true;
  const item=queue;queue=null;
  let image,accepted=false;
  try{
    const area=frameRegion(new DataView(item.buf));
    if(!currentImage(item,area))return;
    const bytes=new Uint8Array(item.buf,area?.shift?44:area?40:8),png=bytes[0]===137;
    image=await createImageBitmap(new Blob([bytes],{type:png?'image/png':'image/jpeg'}));
    if(!currentImage(item,area)||area?.patch&&(image.width!==area.w||image.height!==(area.rows??area.h)))return;
    const decoded={item,area,png,image,at:performance.now()};
    if(readyPaint&&decoded.at-readyPaint.at<24)nextPaint=decoded;
    else{
      if(readyPaint)skipPaint(readyPaint);
      readyPaint=decoded;
    }
    accepted=true;
    schedulePaint();
  }catch{
    if(item.rev===revision&&item.viewRev===viewRevision)tip('画面解码失败，等待下一帧');
  }finally{
    if(!accepted)image?.close();
    if(item.rev===revision){
      if(!accepted)send('ack',{id:item.id,drawn:false});
      decoding=false;pump();
    }
  }
}
function paintLatest(){
  paintPending=false;
  if(!readyPaint)return;
  if(nextPaint&&performance.now()-readyPaint.at>=32){
    skipPaint(readyPaint);
    readyPaint=nextPaint;nextPaint=null;
  }
  const {item,area,png,image}=readyPaint;
  readyPaint=nextPaint;nextPaint=null;
  let drawn=false;
  try{
    if(!currentImage(item,area))return;
    const width=area?.sw??image.width,height=area?.sh??image.height;
    if(canvas.width!==width||canvas.height!==height){canvas.width=width;canvas.height=height;fit()}
    if(area?.shift){
      // Integer 1:1 self-copy. Bounds and strip size were checked before
      // touching the canvas. A failed draw invalidates this base.
      const {x,y,w,h,shift,rows}=area;
      const src=y+Math.max(-shift,0),dest=y+Math.max(shift,0);
      lastFullID=null;
      ctx.drawImage(canvas,x,src,w,h-rows,x,dest,w,h-rows);
      ctx.drawImage(image,x,shift>0?y:y+h-rows);
    }else if(area)ctx.drawImage(image,area.x,area.y,area.w,area.h);
    else ctx.drawImage(image,0,0);
    waitingPixels=false;
    lastFullID=area&&!area.patch?null:item.id;
    const suffix=area?(png?' · 无损':image.width===area.w&&image.height===area.h?' · 原尺寸':' · 缩放'):'';
    const label=area?.patch?width+' × '+height+(area.shift?' · 滚动更新':' · 局部更新'):image.width+' × '+image.height+suffix;
    if($('resolution').textContent!==label)$('resolution').textContent=label;
    drawn=true;count++;paintMeter.painted(!!area?.shift);
    if(connection!=='live'){
      show('live');fit();reveal();focusKeys();
      if(typeof retrying!=='undefined'&&retrying){
        retrying=false;forgetReturn();tip(active?'已恢复连接':canControl?'已重连 · 输入仍暂停':'已重连 · 只读');
      }else tip(canControl?(touch?.enabled?'轻点选择 · 长按右键 · 双指滚动或缩放':'点击画面操作 Mac，移到顶部显示工具栏'):screenMode?'正在查看屏幕 · 可在 Mac 上开启键鼠':'窗口共享 · 只读');
    }
  }catch{
    if(item.rev===revision)tip('画面绘制失败，等待下一帧');
  }finally{
    image.close();
    if(item.rev===revision){send('ack',{id:item.id,drawn});schedulePaint();pump()}
  }
}
function input(op,m={}){
  if((touch?.paused||waitingPixels)&&op!=='windows'&&op!=='focus')return false;
  const sent=!!(active&&connection==='live'&&!document.hidden&&send(op,{...m,epoch,scope:touch?.scope||0}));
  if(sent&&['down','wheel','text','key'].includes(op))touch?.noteUse();
  return sent;
}
function mods(e){return (e.shiftKey?1:0)|(e.ctrlKey?2:0)|(e.altKey?4:0)|(e.metaKey?8:0)}
function point(e){
  const b=canvas.getBoundingClientRect(),limit=v=>Math.min(1,Math.max(0,v));
  return {x:limit((e.clientX-b.left)/b.width),y:limit((e.clientY-b.top)/b.height),mods:mods(e)};
}
// Keep fractional trackpad travel within one uninterrupted gesture.
// Never carry residual motion across a target, direction or session change.
function scrollPixels(event,now){
  const prev=scrollCarry;
  const same=prev&&now-prev.time<=90&&prev.scope===touch?.scope&&prev.mods===event.mods&&
    prev.picker===!!event.picker&&prev.x===event.x&&prev.y===event.y;
  const amount=key=>{
    const v=event[key]||0;
    return v+(same&&v*prev[key+"Sign"]>0?prev[key]:0);
  };
  const x=amount('dx'),y=amount('dy');
  const dx=Math.round(x)||0,dy=Math.round(y)||0;
  scrollCarry={time:now,x:event.x,y:event.y,mods:event.mods,picker:!!event.picker,
    scope:touch?.scope,dx:x-dx,dy:y-dy,dxSign:Math.sign(event.dx),dySign:Math.sign(event.dy)};
  return {dx,dy};
}
function flush(){
  if(animation)cancelAnimationFrame(animation);animation=0;
  if(movement){input('move',movement);movement=null}
  if(wheel){
    const {dx,dy}=scrollPixels(wheel,performance.now());
    if((dx||dy)&&!input('wheel',{...wheel,dx,dy}))scrollCarry=null;
    wheel=null;
  }
}
function schedule(){if(!animation)animation=requestAnimationFrame(flush)}
canvas.onpointermove=e=>{if(e.pointerType==='touch'||touch?.enabled)return;if(active){movement=point(e);schedule()}};
canvas.onpointerdown=e=>{
  if(e.pointerType==='touch'||!active||drag||![0,2].includes(e.button))return;
  e.preventDefault();
  if(touch?.enabled){touch.pointerTap(e);return}
  focusKeys(e);flush();
  const now=performance.now(),second=lastDown&&now-lastDown<380&&prevPoint&&Math.hypot(e.clientX-prevPoint.x,e.clientY-prevPoint.y)<6;
  lastDown=second?0:now;prevPoint={x:e.clientX,y:e.clientY};
  canvas.setPointerCapture(e.pointerId);drag=true;input('down',{...point(e),button:e.button,count:second?2:1});
};
canvas.onpointerup=e=>{if(e.pointerType==='touch'||!drag)return;flush();input('up',point(e));drag=false};
canvas.onlostpointercapture=e=>{if(e.pointerType!=='touch'&&drag)release()};
canvas.onpointercancel=e=>{if(e.pointerType!=='touch')release()};
canvas.oncontextmenu=e=>e.preventDefault();
canvas.addEventListener('wheel',e=>{
  if(!active)return;
  e.preventDefault();
  const factor=e.deltaMode===1?18:e.deltaMode===2?innerHeight:1;
  if(touch?.nativeWheel(e,e.deltaY*factor))return;
  wheel={...point(e),dx:(wheel?.dx||0)+e.deltaX*factor,dy:(wheel?.dy||0)+e.deltaY*factor};schedule();
},{passive:false});
canvas.onkeydown=e=>{
  if(!active||e.isComposing||['Process','Dead','Unidentified','Meta','Alt','Shift','Control','CapsLock'].includes(e.key))return;
  if(e.key==='Escape'&&document.fullscreenElement)return;
  e.preventDefault();
  if(!e.ctrlKey&&!e.metaKey&&!e.altKey&&Array.from(e.key).length===1)keyboard.text(e.key);
  else keyboard.key(e.code,mods(e));
};
const panel=$('inputPanel'),words=$('words');
function panelBusy(busy){
  words.readOnly=busy;
  for(const b of panel.querySelectorAll('[data-code],#sendText'))b.disabled=busy;
}
$('keyboard').onclick=()=>{
  if(!active)return;
  if(touch?.enabled){touch.showEditor();return}
  release();panelBusy(false);$('inputError').hidden=true;panel.showModal();words.focus();
};
$('inputClose').onclick=()=>panel.close();
panel.onclose=()=>{words.value='';panelBusy(false);focusKeys()};
function desktopSubmit(code,mask=0){
  if(!active||!panel.open||words.readOnly)return;
  $('inputError').hidden=true;
  if(words.value&&code&&code!=='Enter'){
    $('inputError').textContent='请先输入文字或清空草稿';$('inputError').hidden=false;return;
  }
  const done=ok=>{if(!panel.open)return;panelBusy(false);if(ok)panel.close()};
  panelBusy(true);
  if(words.value){
    keyboard.text(words.value,ok=>{
      if(!panel.open)return;
      if(!ok||!code){done(ok);return}
      words.value='';keyboard.key(code,mask,done);
    });
  }else if(code)keyboard.key(code,mask,done);
  else {panelBusy(false);words.focus()}
}
$('sendText').onclick=()=>desktopSubmit();
for(const b of panel.querySelectorAll('[data-code]'))b.onclick=()=>desktopSubmit(b.dataset.code,Number(b.dataset.mods)||0);
window.addEventListener('blur',release);
function background(){
  if(hiddenPage)return;
  hiddenPage=true;clearTimeout(retry);
  // Release before suspending. The old socket is never trusted after wake.
  if(ticket||connection==='live')disconnect(socket,true);
}
function foreground(){
  if(document.hidden)return;
  hiddenPage=false;backoff=300;
  if(!socket||socket.readyState>=2)connect();
  else if(socket.readyState===1)send('ping',{at:performance.now()});
}
document.addEventListener('visibilitychange',()=>document.hidden?background():foreground());
window.addEventListener('pagehide',background);
window.addEventListener('pageshow',e=>{if(e.persisted)foreground()});
window.addEventListener('offline',()=>disconnect(socket));
window.addEventListener('online',foreground);
setInterval(()=>{
  if(hiddenPage||document.hidden)return;
  const {fps,p95,mbps,copies}=paintMeter.sample(count);
  $('fps').textContent=fps+' fps';
  if(stream&&touch?.enabled){
    $('liveFPS').textContent=count?fps+' fps':'无新帧';
    $('liveP95').textContent=p95===null?'—':p95+' ms';
    $('liveRate').textContent=mbps.toFixed(1)+' Mbps';
    if(copies){
      $('scrollMeter').textContent='滚动复用 '+copies+' / '+count+' 帧';
      $('scrollMeter').hidden=false;
    }else if(count)$('scrollMeter').hidden=true;
  }
  if(touch?.enabled)$('touchStats').textContent=$('latency').textContent+(innerWidth<465?'':' · '+fps+' fps');
  count=0;
  if(connection==='recovering'&&ticket&&deadline){
    if(Date.now()>=deadline){
      clearTimeout(watchdog);remember('');firstOpen=false;
      if(socket?.readyState===1)idle('重连已超时，请重新连接。');else showDrop();
    }else recovering();
  }
  if(socket?.readyState!==1)return;
  if(performance.now()-lastPong>6500)disconnect(socket);
  else send('ping',{at:performance.now()});
},1000);
touch=createTouch();
show('offline','远程桌面','正在检测主机…');connect();
