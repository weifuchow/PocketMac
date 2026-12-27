'use strict';
// Preserve a point in normalized Mac coordinates when the phone viewport changes.
const TouchGeometry=(()=>{
  const clamp=(v,lo=0,hi=1)=>Math.min(hi,Math.max(lo,v));
  function layout(w,h,imageW,imageH,ratio,focus={x:.5,y:.5},anchor={x:w/2,y:h/2}){
    const scale=clamp(ratio,1,6),fit=Math.min(w/imageW,h/imageH);
    const width=imageW*fit*scale,height=imageH*fit*scale;
    const offset=(space,size,q,target)=>size<=space?(space-size)/2:clamp(target-q*size,space-size,0);
    return {w,h,width,height,scale,left:offset(w,width,focus.x,anchor.x),top:offset(h,height,focus.y,anchor.y)};
  }
  const screenRect={x:0,y:0,w:1,h:1};
  const midpoint=r=>({x:r.x+r.w/2,y:r.y+r.h/2});
  function clip(r,p){
    // Leave a subpixel inset for the exclusive right/bottom edge in Quartz.
    const inset=1e-7;
    return {x:clamp(p.x,r.x+inset,r.x+r.w-inset),y:clamp(p.y,r.y+inset,r.y+r.h-inset)};
  }
  function viewport(w,h,iw,ih,ratio,r,focus,anchor,editing=false){
    // Work in the cropped window first. Convert back once to global canvas coordinates
    // for every gesture and every encoder resolution. Never resize the Mac window.
    const xPad=editing?Math.min(14,w*.05):0;
    const yPad=editing?Math.min(44,h*.16):0;
    const local={x:(focus.x-r.x)/r.w,y:(focus.y-r.y)/r.h};
    const pivot=anchor?{x:anchor.x-xPad,y:anchor.y-yPad}:undefined;
    const fit=layout(w-2*xPad,h-2*yPad,iw*r.w,ih*r.h,ratio,local,pivot);
    const width=fit.width/r.w,height=fit.height/r.h;
    // Caret padding is for panning a magnified window. If the whole region
    // fits, keep both edges on screen even when the caret touches one edge.
    const left=editing&&fit.width<=w+1e-6?(w-fit.width)/2:xPad+fit.left;
    return {w,h,width,height,scale:fit.scale,left:left-r.x*width,
            top:yPad+fit.top-r.y*height,region:r};
  }
  function location(box,point,extrapolate=false){
    const x=(point.x-box.left)/box.width,y=(point.y-box.top)/box.height;
    if(box.region){
      const r=box.region;
      if(!extrapolate&&(x<r.x||x>r.x+r.w||y<r.y||y>r.y+r.h))return null;
      return clip(r,{x,y});
    }
    if(!extrapolate&&(x<0||x>1||y<0||y>1))return null;
    return {x:clamp(x),y:clamp(y)};
  }
  const distance=(a,b)=>Math.hypot(a.x-b.x,a.y-b.y);
  const mid=(a,b)=>({x:(a.x+b.x)/2,y:(a.y+b.y)/2});
  function decide(initialSpan,span,travel,canScroll){
    const delta=Math.abs(span-initialSpan);
    if(delta>=Math.max(5,initialSpan*.04)&&delta>travel*.7)return 'zoom';
    if(travel>=8&&travel>delta*1.3)return canScroll?'scroll':'zoom';
    return 'pending';
  }
  function padHeight(w,h){
    if(w>=h||h<380)return 0;
    return Math.min(160,Math.floor(h*.29));
  }
  function glide(speed,ms){
    // Exponential decay integrated over the frame interval, independent of refresh rate.
    const decay=Math.exp(-ms/138);
    return {delta:speed*138*(1-decay),speed:speed*decay};
  }
  function readingScale(w,h,iw,ih,logicalWidth,preference){
    if(preference==='fit'||!logicalWidth||Math.min(w,h,iw,ih)<=0)return 1;
    const fit=Math.min(w/iw,h/ih);
    const desired=logicalWidth*(preference==='big'?1.29:1.02);
    // Never hide the top or bottom in automatic mode. Preserve horizontal
    // panning and use two-finger pinch for closer inspection.
    return clamp(Math.min(desired/(iw*fit),h/(ih*fit),preference==='big'?2.4:1.85),1,6);
  }
  // The rail only affects gesture routing. It never defines a viewport.
  function historyHit(p,r,logicalWidth,points){
    return !!p&&logicalWidth>0&&p.y>=r.y&&p.y<r.y+r.h&&
      p.x>=r.x&&p.x<r.x+r.w*Math.min(1,points/logicalWidth);
  }
  // A small, transient crop of the already displayed frame. Only return a
  // boolean if the Mac traffic lights, navigation arrow and left-side icons
  // have a consistent layout. No pixels or text leave this function.
  function railState(rgb,kind="Antigravity",profile){
    function lights(x,y){
      const [red,green,blue]=rgb(x,y),[yr,yg,yb]=rgb(x+23,y),[gr,gg,gb]=rgb(x+46,y);
      return red-green>=60&&red-blue>=50&&yr-yb>=65&&yg-yb>=50&&gg-gr>=50&&gg-gb>=35;
    }
    function contrast(x,y,hw,hh){
      let low=255,high=0;
      for(let j=y-hh;j<=y+hh;j++)for(let i=x-hw;i<=x+hw;i++){
        const [r,g,b]=rgb(i,j),v=(r+2*g+b)/4;
        low=Math.min(low,v);high=Math.max(high,v);
      }
      return high-low;
    }
    if(kind==='ChatGPT'){
      // The collapsed title bar has back/forward arrows and a compose
      // icon. The open drawer has a wordmark plus left-hand controls.
      // Require affirmative evidence for either state, never infer "closed"
      // from a blank, obscured, or still-loading view.
      const x=Math.round(profile?.buttonX??102),y=Math.round(profile?.buttonY??23);
      if(![18,21,23].some(left=>[22,19,14].some(top=>lights(left,top))))return;
      if(contrast(x,y,9,10)<38)return;
      const mark=[23,45,68].filter(i=>contrast(i,64,9,8)>54).length;
      const icons=[101,132].filter(i=>contrast(24,i,10,10)>49).length;
      const back=contrast(129,23,7,8)>36,compose=contrast(187,23,10,9)>40;
      if(mark===3&&icons>=1&&!(back&&compose))return true;
      if(back&&compose&&contrast(157,23,7,8)>18)return false;
      return;
    }
    if(kind!=='Antigravity'||!lights(19,19))return;
    if(contrast(102,20,9,9)<42||contrast(134,20,8,7)<42)return;
    const icons=[56,91,123].map(y=>contrast(26,y,9,9));
    if(icons.filter(v=>v>63).length>=2)return true;
    if(icons.every(v=>v<42))return false;
  }
  function visibleRail(canvas,rect,w,h,kind,profile){
    if(!canvas.getContext||!(w>=320&&h>=160))return;
    const sx=rect.w*canvas.width/w,sy=rect.h*canvas.height/h;
    if(sx<0.6||sy<0.6)return;
    try{
      const area=canvas.getContext('2d').getImageData(Math.floor(rect.x*canvas.width),Math.floor(rect.y*canvas.height),
        Math.ceil((kind==='ChatGPT'?204:150)*sx)+2,Math.ceil(146*sy)+2);
      return railState((x,y)=>{
        const i=4*(Math.round(y*sy)*area.width+Math.round(x*sx));
        return area.data.subarray(i,i+3);
      },kind,profile);
    }catch{return}
  }
  // Physical split in Mac points. Window widths can change after activation
  // (minimum size, another screen, manual resize); never scale a stale fraction.
  function paneViews(render,width){
    const views=render?.views||[],split=render?.splitAt;
    if(!split||views.length!==2||width<split+100)return null;
    const pad=render.splitOverlap??6;
    return views.map((v,i)=>({...v,x:i,width:clamp((i?width-split+pad:split+pad)/width,.15,1)}));
  }
  function appCards(items,expanded){
    const groups=new Map();
    for(const item of items){
      const id=item.group||item.app;
      if(!groups.has(id))groups.set(id,[]);
      groups.get(id).push(item);
    }
    const cards=[];
    for(const rows of groups.values()){
      const chosen=rows.find(r=>r.current)||rows.find(r=>r.front)||rows[0];
      const visible=expanded?rows:[chosen];
      for(const [i,r] of visible.entries())cards.push({...r,icon:r.icon||rows[0].icon,
        title:r.app+(expanded&&rows.length>1?' · '+(i+1):''),
        status:r.current?'当前窗口':r.front?'前台':r.main?'主窗口':!expanded&&rows.length>1?rows.length+' 窗口':'切换'});
    }
    return {cards,count:groups.size};
  }
  // Safari toolbar animations change height; a split view or rotation
  // changes width. Ignore small jitter, zoom and temporary editing layouts.
  function needsRefit(oldWidth,wasPortrait,w,h){
    if(!oldWidth||Math.min(w,h)<200)return false;
    if(wasPortrait!==(w<h))return true;
    return w<h&&Math.abs(w-oldWidth)>=Math.max(36,oldWidth*.1);
  }
  function layoutModeFor(render,w,h){
    return w>h?'landscape':w<=(render?.compactWidth??360)?'compact':'base';
  }
  function layoutFor(render,w,h){
    const group=render?.layout,mode=layoutModeFor(render,w,h);
    return {...group?.base,...group?.[mode]};
  }
  function dockItems(layout,chat,reader,views){
    const defaults=[{action:'history',title:'会话历史'},{action:'content',title:'话题内容'}];
    return (layout.buttons??defaults).filter(({action})=>{
      if(action==='history'||action==='content')return chat;
      if(action==='reader')return !!reader;
      if(/^view[0-2]$/.test(action))return !!views?.[Number(action[4])];
      return ['keyboard','more','fit'].includes(action);
    });
  }
  return {appCards,paneViews,needsRefit,layoutModeFor,layoutFor,dockItems,railState,visibleRail,historyHit,readingScale,clamp,layout,viewport,screenRect,midpoint,clip,location,distance,mid,decide,padHeight,glide};
})();
if(typeof module!=='undefined')module.exports=TouchGeometry;

function createTouch(){
  const {viewport,screenRect,midpoint,clip,location:locate,clamp,distance,mid,decide,padHeight}=TouchGeometry;
  const stage=$('stage'),port=$('viewport'),pad=$('pad'),block=$('padBlock'),menu=$('touchMenu');
  const cursor=$('cursorDot'),map=$('miniMap'),editor=$('touchEditor');
  const media=matchMedia('(any-pointer: coarse), (max-width: 740px), (max-width:1060px) and (max-height:540px)');
  const vv=window.visualViewport;
  let upper=false,numbers=false,slide=null,ignoreSpace=0,lastSwitch=-Infinity;
  const mini=$('miniKeys'),apps=$('appMenu');
  let region=screenRect,appName='',blocked=false,scope=0,switching=false;
  let selectedID='',recoveryTimer=0,lastUse=-Infinity,retried=false,loss='',blockedAt=0;
  let caret=null,anchorRequest=0,anchorTimer=0,manual=false,pickerTimer=0;
  let render=null,profile=null,chat=false,chatKind='',sidebar=false,settleUntil=0;
  const settling=()=>chat&&performance.now()<settleUntil;
  let mainRect=null,panelRect=null,showPanel=false;
  function panelView(value){
    if(!ready()||!mainRect||!panelRect||typing||document.hidden)return;
    release();lastTap=null;showPanel=value;region=value?panelRect:mainRect;
    center=pointer=midpoint(region);ratio=1;smart=true;moved=false;
    cursor.hidden=map.hidden=true;syncDock();resize();
  }
  $('panelMain').onclick=()=>panelView(false);
  $('panelShow').onclick=()=>panelView(true);
  let logicalHeight=0,railWidth=0,pane=-1,appRows=[],expanded=false;
  function markPane(index){
    pane=index;
    for(let i=0;i<2;i++)$('dockView'+i).setAttribute('aria-pressed',String(i===index));
  }
  const dock=$('chatDock'),reserve=$('dockReserve');
  const buttons={history:$('chatSide'),content:$('chatBody'),keyboard:$('dockKeyboard'),
    reader:$('dockReader'),more:$('dockMore'),fit:$('dockFit'),
    view0:$('dockView0'),view1:$('dockView1'),view2:$('dockView2')};
  let ui={},dockKey='',breakpoint='',startView='';
  // Resolve on a host revision or screen breakpoint change. No repeated
  // DOM reconstruction per video frame, and no landscape switch for the IME.
  function applyLayout(fresh=false){
    const width=vv?.width||innerWidth,height=vv?.height||innerHeight;
    const mode=TouchGeometry.layoutModeFor(render,width,height);
    if(!fresh&&breakpoint===mode)return;
    const previous=ui;
    breakpoint=mode;ui=TouchGeometry.layoutFor(render,width,height);
    stage.style.setProperty('--nav-height',(ui.buttonHeight??44)+'px');
    stage.style.setProperty('--nav-font',(ui.fontSize??14)+'px');
    stage.style.setProperty('--nav-gap',(ui.gap??3)+'px');
    if(scoped()&&!blocked&&!typing&&!showPanel){
      if(!startView||previous.toolbar!==ui.toolbar){
        immersive=autoTools&&(ui.toolbar?ui.toolbar==='collapsed':chat);
        stage.classList.toggle('immersive',immersive);
        $('reopen').hidden=!immersive;
      }
      // Apply a starting view only once per window or on a deliberate change
      // to its starting coordinates. Rail animation never resets manual zoom.
      const key=JSON.stringify([ui.initialZoom,ui.centerX,ui.centerY,render?.splitAt]);
      if(startView!==key&&(ui.initialZoom!=null||startView)){
        const panes=TouchGeometry.paneViews(render,logicalWidth);
        markPane(panes&&mode!=='landscape'?(ui.centerX>.5?1:0):-1);
        ratio=ui.initialZoom??1;smart=ui.initialZoom==null&&phone;
        center={x:region.x+region.w*(ui.centerX??.5),y:region.y+region.h*(ui.centerY??.5)};
      }
      startView=key;
    }
    if(!fresh){syncDock();armTools()}
  }
  function syncBookmarks(){
    const panes=TouchGeometry.paneViews(render,logicalWidth);
    const views=panes||render?.views||[];
    if(!panes)markPane(-1);
    $('appViews').hidden=!views.length||!scoped()||blocked||showPanel||typing;
    for(let i=0;i<3;i++){
      const button=$('view'+i),v=views[i];
      button.hidden=!v;
      button.textContent=v?.name||'';
      button.onclick=()=>{
        if(!v||!box||!ready()||typing||showPanel||!scoped())return;
        menu.close();stopGlide();smart=false;lastTap=null;
        markPane(panes?i:-1);
        // v.width is a fraction of the window, independent of display DPI.
        ratio=clamp(box.w*box.scale/(box.width*region.w*v.width),1,6);
        place({x:region.x+v.x*region.w,y:region.y+v.y*region.h},undefined,true);
        armTools();
      };
    }
  }
  function syncDock(){
    syncBookmarks();
    const items=TouchGeometry.dockItems(ui,chat,readKind,render?.views);
    const key=JSON.stringify(items.map(b=>[b.action,b.title]));
    if(key!==dockKey){
      dockKey=key;
      // Move existing buttons, with their existing handlers, into the
      // configured reading order. No HTML or event handler comes from JSON.
      reserve.append(...Object.values(buttons));
      for(const {action,title} of items){
        const button=buttons[action];
        button.querySelector('span').textContent=title;
        button.setAttribute('aria-label',title);
        dock.append(button);
      }
    }
    dock.hidden=!items.length||!active||!stream||blocked||!scoped()||!!panelRect;
    stage.classList.toggle('navTop',!dock.hidden&&ui.position==='top');
    dock.classList.toggle('noIcons',ui.icons===false||items.length>=4);
    stage.classList.toggle('chatWindow',!dock.hidden);
    $('chatActions').hidden=!chat||!active||blocked||!stream;
    $('panelNav').hidden=!panelRect||!active||!stream||blocked;
    $('panelMain').setAttribute('aria-pressed',String(!showPanel));
    $('panelShow').setAttribute('aria-pressed',String(showPanel));
    $('chatSide').setAttribute('aria-pressed',String(sidebar));
    $('chatBody').setAttribute('aria-pressed',String(!sidebar));
    $('chatRead').hidden=!readKind||!chat;
    $('readSide').hidden=!chat||!readKind;
    dock.setAttribute('aria-label',(chatKind||appName||'应用')+' 窗口');
  }
  let mobileDisplay=false,displayWidth=0;
  let preferPhone=readSetting('layout')!=='window',phone=false,logicalWidth=0;
  let readSize=['fit','smart','big'].includes(readSetting('readSize'))?readSetting('readSize'):'default';
  const effectiveSize=()=>readSize==='default'?(render?.fit==='whole'||(chat&&!render?.fit)?'fit':'smart'):readSize;
  let autoTools=readSetting('autoTools')!=='false',toolsTimer=0,rotationTimer=0,portrait=null,smart=false;
  const scoped=()=>region!==screenRect;
  function layoutOptions(){
    $('phoneMode').setAttribute('aria-pressed',String(preferPhone));
    $('windowMode').setAttribute('aria-pressed',String(!preferPhone));
    $('desktopLabel').textContent=mobileDisplay?'整个扩展屏':'整个桌面';
    $('sourceTitle').textContent=mobileDisplay?'手机扩展屏':'桌面设置';
    $('layoutInfo').textContent=mobileDisplay?'当前只共享手机扩展屏。切换布局保留窗口尺寸，可双指缩放。':preferPhone?'竖屏选中应用后临时收窄 Mac 窗口，退出聚焦时恢复。':'保留 Mac 窗口原来的宽度，双指捏合可放大。';
    for(const [key,id] of [['fit','readFit'],['smart','readSmart'],['big','readBig']])
      $(id).setAttribute('aria-pressed',String(effectiveSize()===key));
    $('autoTools').setAttribute('aria-pressed',String(autoTools));
    $('pinTools').setAttribute('aria-pressed',String(!autoTools));
  }
  function layoutMode(value){
    if(switching)return;
    preferPhone=value;storeSetting('layout',value?'phone':'window');layoutOptions();
    if(scoped()&&(phone!==value||sidebar)&&!blocked)pick('layout');
  }
  function smartView(){
    if(typing||!smart||!stream)return;
    if(showPanel){ratio=1;return}
    if(!phone)return;
    // In a narrow ChatGPT window the last column may contain Send or code.
    if((chat&&readSize==='smart')||effectiveSize()==='fit'){ratio=1;return}
    ratio=TouchGeometry.readingScale(port.clientWidth,port.clientHeight,canvas.width*region.w,
      canvas.height*region.h,logicalWidth,effectiveSize());
  }
  function useSize(value){
    readSize=value;storeSetting('readSize',value);layoutOptions();menu.close();
    if(phone){markPane(-1);smart=true;center=midpoint(region);resize()}
    else tip('在「应用」中选择手机适配后生效');
  }
  function armTools(){
    clearTimeout(toolsTimer);
    if(!autoTools||ui.toolbar==='pinned'||(!phone&&!chat)||!ready()||typing||padOpen||immersive||!enabled)return;
    toolsTimer=setTimeout(()=>{
      if(ui.toolbar==='pinned'||(!phone&&!chat)||!ready()||typing||padOpen||document.hidden||!autoTools||!enabled)return;
      if(apps.open||menu.open||reader.open||gesture||holding||inertia){armTools();return}
      full(true);
    },render?.toolbarMs??3200);
  }
  function setTools(enabled){
    autoTools=enabled;storeSetting('autoTools',enabled);layoutOptions();menu.close();
    full(false);armTools();
  }
  let fittedWidth=0;
  function rotateLayout(){
    clearTimeout(rotationTimer);
    rotationTimer=setTimeout(()=>{
      if(!phone||sidebar||panelRect||!ready()||typing||document.hidden||!stream||!enabled||apps.open||menu.open||reader.open||gesture)return;
      if((vv?.scale??1)!==1||padOpen||holding||inertia)return;
      const w=port.clientWidth,h=port.clientHeight;
      if(portrait!==null&&TouchGeometry.needsRefit(fittedWidth,portrait,w,h)){
        const rotated=portrait!==(w<h);
        portrait=w<h;fittedWidth=w;
        pick(rotated?'layout':'refit');
      }
    },420);
  }

  const ready=()=>active&&!blocked&&!switching;
  function stopAnchor(){clearTimeout(anchorTimer);anchorRequest++;caret=null}
  function seekAnchor(delay=85){
    if(!typing||!ready()||manual||!stream||!$('checkInfo').hidden)return;
    clearTimeout(anchorTimer);
    const request=++anchorRequest;
    anchorTimer=setTimeout(()=>{
      if(request===anchorRequest&&typing&&ready()&&!manual)input('anchor',{request});
    },delay);
  }
  function receiveAnchor(m){
    if(!typing||!ready()||manual||m.scope!==scope||m.request!==anchorRequest)return;
    const p=m.point;
    if(!p||!Number.isFinite(p.x)||!Number.isFinite(p.y))return;
    caret=clip(region,p);
    if(!box)return;
    const x=box.left+box.width*caret.x,y=box.top+box.height*caret.y;
    // Keep the view still while typing within a comfortable reading area.
    if(x<box.w*.14||x>box.w*.86||y<box.h*.18||y>box.h*.77)place(caret);
  }
  const reader=$('reader'),body=$('readingBody');
  let readRequest=0,readTimer=0,readKind='',readFont=Number(readSetting('font'))||18;
  function setFont(size){
    readFont=clamp(size,15,28);body.style.fontSize=readFont+'px';
    $('readSize').textContent=String(readFont);
    $('fontDown').disabled=readFont===15;$('fontUp').disabled=readFont===28;
    storeSetting('font',readFont);
  }
  function closeReader(){
    if(!reader.open)return;
    clearTimeout(readTimer);readRequest++;
    if(active)input('stopReading');
    body.replaceChildren();$('readStatus').textContent='';
    reader.close();armTools();
  }
  function refreshReader(){
    if(!reader.open||!ready()||!readKind||document.hidden)return;
    const request=++readRequest;
    clearTimeout(readTimer);body.replaceChildren();
    $('readStatus').textContent='正在读取当前窗口…';$('refreshReader').disabled=true;
    if(!input('reading',{request})){
      $('readStatus').textContent='连接不可用';$('refreshReader').disabled=false;return;
    }
    readTimer=setTimeout(()=>{
      if(readRequest!==request||!reader.open)return;
      readRequest++;$('readStatus').textContent='读取超时，请返回屏幕';$('refreshReader').disabled=false;
    },3500);
  }
  function receiveReading(m){
    if(m.request!==readRequest||!reader.open||m.scope!==scope||document.hidden||!ready())return;
    clearTimeout(readTimer);readRequest++;$('refreshReader').disabled=false;
    const rows=Array.isArray(m.rows)?m.rows.filter(s=>typeof s==='string'&&s.trim()):[];
    body.replaceChildren();
    if(!rows.length){$('readStatus').textContent='未取得正文';
      const note=document.createElement('p');note.className='readEmpty';note.textContent=m.reason||'没有可显示的文字。请返回屏幕。';body.append(note);return}
    $('readStatus').textContent=(m.partial?'部分内容':'当前可见内容')+' · '+rows.length+' 段';
    for(const text of rows){
      const p=document.createElement('p');p.textContent=text;body.append(p);
    }
    body.scrollTop=0;
  }
  function openReader(){
    if(!readKind||!ready()||typing||!stream||document.hidden||reader.open)return;
    resetPicker();release();stopRecovery();
    $('readingTitle').textContent=readKind+' · 阅读';
    setFont(readFont);reader.showModal();refreshReader();
  }
  $('openReader').onclick=()=>{if(apps.open)openReader()};
  // During a native toggle, keep only the last explicitly requested tab.
  // Never save coordinates or replay a tap into the history list.
  let railTimer=0,railFlight='',railNext='';
  function cancelRail(){
    clearTimeout(railTimer);railTimer=0;railFlight=railNext='';
  }
  function selectRail(id){
    if(!chat||!active||blocked||!stream||typing||document.hidden)return;
    if(switching){
      if(railFlight)railNext=id===railFlight?'':id;
      return;
    }
    cancelRail();
    if(settling()){
      if(profile?.trigger!=='toggleLeft'||sidebar===(id==='sidebar'))return;
      const revision=scope,deadline=settleUntil;
      railTimer=setTimeout(()=>{
        railTimer=0;
        if(scope===revision&&performance.now()<deadline+250&&ready()&&connection==='live'&&
           !apps.open&&!menu.open&&!reader.open)selectRail(id);
      },Math.ceil(deadline-performance.now())+1);
      return;
    }
    if(id==='sidebar')closeReader();
    if(id==='sidebar'||sidebar||profile?.trigger==='toggleLeft'||chatKind==='Antigravity')pick(id);
  }
  function showSidebar(){selectRail('sidebar')}
  $('readSide').onclick=$('chatSide').onclick=showSidebar;
  $('chatBody').onclick=()=>selectRail('body');
  $('chatRead').onclick=()=>{if(chat&&readKind&&ready()){menu.close();openReader()}};
  $('chatKeys').onclick=()=>{if(chat&&ready()){menu.close();showEditor()}};

  $('exitReader').onclick=$('returnToScreen').onclick=closeReader;
  $('refreshReader').onclick=refreshReader;
  $('fontUp').onclick=()=>setFont(readFont+2);$('fontDown').onclick=()=>setFont(readFont-2);
  reader.addEventListener('cancel',e=>{e.preventDefault();closeReader()});
  document.addEventListener?.('visibilitychange',()=>{if(document.hidden){cancelRail();closeReader()}});
  function resetPicker(){
    appRows=[];expanded=false;
    switching=false;clearTimeout(pickerTimer);
    if(apps.open)apps.close();
    $('appItems').replaceChildren?.();
  }
  function noteUse(){
    if(!blocked&&scoped()&&!switching){lastUse=performance.now();retried=false}
  }
  function stopRecovery(){clearTimeout(recoveryTimer);recoveryTimer=0}
  function describeLoss(note=''){
    const missing=loss==='missing';
    $('pausedName').textContent=appName+(missing?' · 找不到原窗口':' · 等待唤回');
    $('pausedInfo').textContent=note||(missing?'窗口可能已最小化、关闭或移到其他屏幕。':
      '唤回后再继续操作。若应用弹出对话框，可返回桌面处理。');
    $('refocus').textContent=missing?'重新选择':'唤回窗口';
    $('refocus').disabled=switching;
  }
  function scheduleRecovery(){
    stopRecovery();
    if(!enabled||!active||!blocked||switching||document.hidden||apps.open||menu.open||
       !['background','sibling'].includes(loss)||retried||performance.now()-lastUse>12000)return;
    describeLoss('正在尝试唤回原窗口…');
    const previous=scope;
    recoveryTimer=setTimeout(()=>{
      if(scope!==previous||!active||!blocked||switching||apps.open||menu.open||document.hidden)return;
      retried=true;
      pick('resume');
    },Math.max(240,620-(performance.now()-blockedAt)));
  }
  function applyFocus(m){
    if(!m)return;
    displayWidth=m.mobileDisplay&&Number.isFinite(m.displayWidth)?m.displayWidth:0;
    if(mobileDisplay!==!!m.mobileDisplay){
      mobileDisplay=!!m.mobileDisplay;layoutOptions();
      $('adaptPanel').hidden=mobileDisplay||!m.app||!!m.blocked;
    }
    const follow=m.reply&&!m.error&&!m.blocked&&selectedID&&selectedID===m.window&&m.app===appName&&
      railFlight&&!!m.sidebar===(railFlight==='sidebar')?railNext:'';
    if(m.reply||m.scope!==scope)cancelRail();
    if(m.reply){
      switching=false;clearTimeout(pickerTimer);
      if(m.error){$('appNotice').textContent=m.error;tip(m.error)}
      else resetPicker();
    }
    if(m.scope===scope){
      if(blocked&&m.reply)describeLoss(m.error||'窗口还未就绪，可再次唤回或返回桌面。');
      return;
    }
    stopRecovery();
    closeReader();readKind=m.reader||'';
    $('openReader').hidden=$('readInfo').hidden=!readKind||!!m.blocked;
    $('openReader').textContent=readKind+' · 手机阅读';
    $('adaptPanel').hidden=mobileDisplay||!m.app||!!m.blocked;
    $('adaptWindow').textContent=m.narrow?'恢复原宽度':'适配手机宽度';
    $('adaptWindow').onclick=()=>m.narrow&&phone?layoutMode(false):pick(m.narrow?'original':'narrow');
    const r=m.rect;
    // A transient activation change is not a switch to a different document.
    const changed=selectedID!==(m.window||'')||appName!==(m.app||'');
    const wasBlocked=blocked;
    selectedID=m.window||'';loss=m.reason||'';
    if(changed){lastUse=m.app?performance.now():-Infinity;retried=false}
    if(m.blocked&&!wasBlocked)blockedAt=performance.now();
    release();stopAnchor();lastTap=null;
    keyboard.interrupt?.('聚焦位置已变化，请核对尚未确认的输入');
    if(changed){
      keyboard.reset?.();closeEditor(false);
      ratio=1;box=null;moved=false;
    }
    slide=null;
    editor.inert=!!m.blocked;
    const old=region,oldPhone=phone,wasSidebar=sidebar;
    chatKind=m.conversation==='Antigravity'?'Antigravity':(m.conversation==='ChatGPT'||readKind==='ChatGPT')?'ChatGPT':'';
    chat=!!chatKind&&!!m.app;
    sidebar=chat&&!!m.sidebar;
    profile=m.profile||null;render=m.render||null;
    const compact=m.width<=(profile?.compactUntil??700);
    railWidth=chatKind==='Antigravity'&&m.railWidth>=130&&m.railWidth<=480?m.railWidth:
      (compact?profile?.width:profile?.wideWidth)||(chatKind==='Antigravity'?192:compact?260:306);
    const hadPanel=!!panelRect,wasPanel=showPanel;
    mainRect=r&&r.w>0&&r.h>0?r:screenRect;
    panelRect=m.picker?.w>0&&m.picker?.h>0&&!chat&&!m.blocked?m.picker:null;
    showPanel=!!panelRect&&(!hadPanel||changed||wasPanel)&&!typing;
    const sectionChanged=sidebar!==wasSidebar,viewChanged=changed||wasPanel!==showPanel;
    if(changed||!chat||m.blocked){settleUntil=0}
    if(chat&&!changed&&!m.blocked){
      // Suppress content touches while the native drawer is moving.
      if(sectionChanged||m.reply&&(sidebar||profile?.trigger==='toggleLeft'||chatKind==='Antigravity'))
        settleUntil=performance.now()+((sidebar?profile?.openMs:profile?.closeMs)??(chatKind==='Antigravity'?470:sidebar?400:220));
    }
    phone=!!(m.app&&m.phone);logicalWidth=m.width||0;
    stage.classList.toggle('phone',phone);
    // A native rail animates within the same window. Preserve even a manually
    // panned or pinched view across replies, verification and profile updates.
    if(viewChanged||phone!==oldPhone){
      smart=phone;
      if(!phone){immersive=false;stage.classList.remove('immersive');ratio=1}
      if(changed||phone!==oldPhone){
        portrait=port.clientWidth<port.clientHeight;
        fittedWidth=port.clientWidth;
      }
    }
    region=showPanel?panelRect:mainRect;
    scope=m.scope;appName=m.app||'';blocked=!!m.blocked;
    const sameRect=['x','y','w','h'].every(k=>old[k]===region[k]);
    const remap=p=>sameRect?p:clip(region,{x:region.x+(p.x-old.x)*region.w/old.w,y:region.y+(p.y-old.y)*region.h/old.h});
    center=viewChanged?midpoint(region):remap(center);
    logicalHeight=m.height||0;
    if(changed)startView='';
    applyLayout(true);if(typing)renderKeys();
    pointer=viewChanged?{...center}:remap(pointer);
    if(savedView)savedView.center=remap(savedView.center);
    if(changed)padOpen=false;
    cursor.hidden=map.hidden=true;
    stage.classList.toggle('focused',scoped());
    stage.classList.toggle('blocked',blocked);
    $('focusApp').setAttribute('aria-pressed',String(scoped()));
    $('focusApp').querySelector('span').textContent=appName||'应用';
    $('focusApp').setAttribute('aria-label',appName?'切换聚焦应用，当前为'+appName:'聚焦应用');
    $('focusPaused').hidden=!blocked;
    if(blocked){describeLoss(m.error);scheduleRecovery()}
    else if(wasBlocked&&!changed)tip('已唤回 · 请继续操作');
    $('reopen').hidden=!immersive||typing;
    if(blocked){immersive=false;stage.classList.remove('immersive');$('reopen').hidden=true}
    report();resize();armTools();
    if(follow&&profile?.trigger==='toggleLeft')selectRail(follow);
    if(!blocked&&m.error&&!m.reply)tip(m.error);
    else if(!blocked&&m.railManual&&m.reply)tip(m.railManual+'，需要时请点左上角的侧栏图标');
    if(showPanel&&!hadPanel)tip('浮窗内上下滑动，底部横滑切换分类');
    if(typing&&!blocked)seekAnchor();
    if(!chat&&!blocked&&changed&&m.reply)tip(scoped()?'已聚焦 '+appName+' · 单指滚动，捏合放大':'已返回整个桌面');
  }
  function pick(id){
    if(!active||switching)return;
    stopRecovery();
    if(id==='resume')retried=true;
    release();
    const w=port.clientWidth||stage.clientWidth,h=port.clientHeight||stage.clientHeight;
    const request=id==='sidebar'||id==='body'?{id}:{id,phone:preferPhone,ratio:w/Math.max(1,h)};
    if(chat&&profile?.trigger==='toggleLeft'&&(id==='sidebar'||id==='body')){
      const visible=TouchGeometry.visibleRail(canvas,region,logicalWidth,logicalHeight,chatKind,profile);
      if(typeof visible==='boolean')request.railVisible=visible;
    }
    if(!input('focus',request)){tip('无法切换，请检查连接');return}
    cancelRail();
    if(chat&&profile?.trigger==='toggleLeft'&&(id==='sidebar'||id==='body'))railFlight=id;
    switching=true;
    if(blocked)describeLoss('正在切回原窗口…');
    clearTimeout(pickerTimer);
    pickerTimer=setTimeout(()=>{cancelRail();switching=false;if(blocked)describeLoss();tip('未收到窗口确认，请重新选择')},3000);
  }
  function listApps(items){
    if(!apps.open||!active||switching)return;
    appRows=items;
    const {cards,count}=TouchGeometry.appCards(items,expanded);
    const toggle=$('expandWindows');
    toggle.hidden=count===items.length;
    toggle.setAttribute('aria-pressed',String(expanded));
    toggle.textContent=expanded?'按应用':'展开窗口';
    const list=$('appItems');
    list.replaceChildren();
    $('appNotice').textContent=items.length?'':'没有可聚焦的普通窗口，请在共享屏幕上打开应用后刷新。';
    $('cardCount').textContent=items.length?(expanded?cards.length+' 个窗口':count+' 个应用'):'共享屏幕';
    for(const item of cards){
      const button=document.createElement('button'),mark=document.createElement('span');
      const shape=document.createElement('i'),label=document.createElement('strong'),status=document.createElement('small');
      const image=document.createElement('canvas'),size=document.createElement('span');
      image.width=image.height=56;image.className='appIcon';image.setAttribute('aria-hidden','true');
      const ctx=image.getContext('2d');
      ctx.fillStyle='#314365';ctx.fillRect(0,0,56,56);
      ctx.fillStyle='white';ctx.font='bold 29px system-ui';ctx.textAlign='center';
      ctx.fillText(item.app.slice(0,1),28,38);
      const png=item.icon;
      if(png&&typeof createImageBitmap==='function'){
        const bytes=Uint8Array.from(atob(png),ch=>ch.charCodeAt(0));
        createImageBitmap(new Blob([bytes],{type:'image/png'})).then(icon=>{
          ctx.clearRect(0,0,56,56);ctx.drawImage(icon,0,0,56,56);icon.close();
        }).catch(()=>{});
      }
      mark.className='windowBox';mark.setAttribute('aria-hidden','true');mark.append(shape);
      const r=item.rect;
      Object.assign(shape.style,{left:r.x*100+'%',top:r.y*100+'%',width:r.w*100+'%',height:r.h*100+'%'});
      label.textContent=item.title;
      status.textContent=item.status;
      size.textContent=item.width?item.width+' × '+item.height:'';
      button.className='windowCard';button.setAttribute('aria-pressed',String(item.current));
      button.append(image,status,label,size,mark);
      button.onclick=()=>item.current&&!blocked&&phone===preferPhone?apps.close():pick(item.id);
      list.append(button);
    }
    list.scrollLeft=0;
  }
  function loadApps(){
    if(!active||switching)return;
    $('appNotice').textContent='正在获取窗口…';
    $('reloadApps').disabled=true;
    setTimeout(()=>{$('reloadApps').disabled=false},400);
    if(!input('windows'))$('appNotice').textContent='连接不可用，请稍后刷新。';
  }
  $('expandWindows').onclick=()=>{
    if(!apps.open||switching||!active)return;
    expanded=!expanded;listApps(appRows);
  };
  apps.addEventListener('close',()=>{appRows=[];expanded=false;$('appItems').replaceChildren?.()});
  $('focusApp').onclick=()=>{
    if(!active||switching||!stream)return;
    layoutOptions();stopRecovery();release();$('allScreen').setAttribute('aria-pressed',String(!scoped()));
    appRows=[];expanded=false;$('expandWindows').hidden=true;
    $('cardCount').textContent='正在获取应用…';
    $('appItems').replaceChildren();apps.showModal();loadApps();
  };
  $('phoneMode').onclick=()=>layoutMode(true);$('windowMode').onclick=()=>layoutMode(false);
  $('readFit').onclick=()=>useSize('fit');$('readSmart').onclick=()=>useSize('smart');$('readBig').onclick=()=>useSize('big');
  $('pinTools').onclick=()=>setTools(false);$('autoTools').onclick=()=>setTools(true);
  $('closeApps').onclick=()=>apps.close();
  $('allScreen').onclick=()=>scoped()?pick(''):apps.close();
  $('reloadApps').onclick=loadApps;
  $('refocus').onclick=()=>loss==='missing'?$('focusApp').onclick():pick('resume');
  $('backDesktop').onclick=()=>pick('');

  let enabled=false,typing=false,immersive=false,holding=false,padOpen=false;
  let ratio=1,box=null,center={x:.5,y:.5},pointer={...center},savedView=null;
  let gesture=null,lastTap=null,longTimer=0,cursorTimer=0,mapTimer=0,layoutRAF=0;
  let moved=false,aspect=16/9,inertia=0;
  function readSetting(key){try{return localStorage.getItem('pm.'+key)}catch{return null}}
  function storeSetting(key,value){try{localStorage.setItem('pm.'+key,String(value))}catch{}}
  let autoKeys=readSetting('autoKeys')!=='false',tapSerial=0,waitingTap=null,coverTimer=0;
  function cancelTap(){
    waitingTap=null;
    clearTimeout(coverTimer);
    $('coverNotice').hidden=true;
  }
  function setAutoKeys(on){
    autoKeys=on;
    if(!on)waitingTap=null;
    $('autoKeysOn').setAttribute('aria-pressed',String(on));
    $('autoKeysOff').setAttribute('aria-pressed',String(!on));
  }
  setAutoKeys(autoKeys);
  $('autoKeysOn').onclick=()=>{setAutoKeys(true);storeSetting('autoKeys',true)};
  $('autoKeysOff').onclick=()=>{setAutoKeys(false);storeSetting('autoKeys',false)};
  function receiveEditor(m){
    const pending=waitingTap;
    if(!pending||pending.id!==m.tap||pending.scope!==m.scope||scope!==m.scope)return;
    waitingTap=null;
    if(!autoKeys||!enabled||!ready()||!stream||typing||gesture||document.hidden||reader.open||
       menu.open||apps.open||performance.now()-pending.at>850)return;
    showEditor();
  }
  function miss(m){
    if(m.tap&&m.tap!==tapSerial)return;
    cancelTap();
    if(m.cause!=='covered'||!enabled||!scoped()){tip(m.detail||'请先核对目标窗口');return}
    $('hint').hidden=true;
    $('coverNotice').hidden=false;
    coverTimer=setTimeout(cancelTap,5500);
  }
  $('dismissCover').onclick=cancelTap;
  $('coverDesktop').onclick=()=>{
    pick('');
  };
  $('sensitivity').value=readSetting('speed')||1;
  $('quality').value=['fast','auto','sharp'].includes(readSetting('quality'))?readSetting('quality'):'auto';
  $('quality').addEventListener('change',()=>storeSetting('quality',$('quality').value));

  function moveCursor(){
    if(!box)return;
    const x=box.left+pointer.x*box.width,y=box.top+pointer.y*box.height;
    cursor.style.left=x+'px';cursor.style.top=y+'px';
  }
  function halo(){
    moveCursor();cursor.hidden=false;
    clearTimeout(cursorTimer);cursorTimer=setTimeout(()=>cursor.hidden=true,850);
  }
  function place(focus=center,anchor,animateMap=false){
    if(!enabled||!stream||blocked||canvas.width<2||canvas.height<2)return;
    const w=port.clientWidth,h=port.clientHeight;
    if(w<1||h<1)return;
    box=viewport(w,h,canvas.width,canvas.height,ratio,region,focus,anchor,typing);
    const r=box.region;
    canvas.style.clipPath=scoped()?'inset('+[r.y,1-r.x-r.w,1-r.y-r.h,r.x].map(v=>clamp(v)*100+'%').join(' ')+')':'none';
    ratio=box.scale;
    if(typeof requestDetail==='function')requestDetail(typing||scoped()||ratio>1.15);
    center=locate(box,{x:w/2,y:h/2},true);
    canvas.style.width=box.width+'px';canvas.style.height=box.height+'px';
    canvas.style.transform='translate3d('+box.left+'px,'+box.top+'px,0)';
    $('zoom').querySelector('span').textContent=ratio<1.015?'适应':String(Math.round(ratio*100))+'%';
    moveCursor();
    if(animateMap&&ratio>1.015&&!sidebar){
      const ar=aspect*r.w/r.h;
      const mw=clamp(38*ar,16,94),mh=Math.min(80,mw/ar);
      map.style.width=mw+'px';map.style.height=mh+'px';map.hidden=false;
      const thumb=map.firstElementChild.style;
      thumb.left=clamp((-box.left/box.width-r.x)/r.w)*100+'%';thumb.top=clamp((-box.top/box.height-r.y)/r.h)*100+'%';
      thumb.width=clamp(w/box.width/r.w)*100+'%';thumb.height=clamp(h/box.height/r.h)*100+'%';
      clearTimeout(mapTimer);mapTimer=setTimeout(()=>map.hidden=true,1000);
    }else if(ratio<=1.015)map.hidden=true;
  }
  function resize(){
    if(layoutRAF)cancelAnimationFrame(layoutRAF);
    layoutRAF=0;
    const next=media.matches;
    if(next!==enabled){
      cancel();enabled=next;document.body.classList.toggle('touch',enabled);
      if(!enabled){
        closeEditor(false);if(menu.open)menu.close();
        resetPicker();canvas.style.clipPath='none';
        if(scoped())pick('');
        canvas.style.removeProperty('transform');canvas.style.removeProperty('top');
        cursor.hidden=map.hidden=block.hidden=true;
        if(connection==='live')fit();
        return;
      }
      if($('inputPanel').open)$('inputPanel').close();
    }
    if(!enabled)return;
    const w=vv?.width||innerWidth,h=vv?.height||innerHeight;
    // The stage is absolute. Safari can scroll the document as well as its visual viewport.
    stage.style.setProperty('--vt',(vv?.pageTop??((window.scrollY||0)+(vv?.offsetTop||0)))+'px');
    stage.style.setProperty('--vl',(vv?.pageLeft??((window.scrollX||0)+(vv?.offsetLeft||0)))+'px');
    stage.classList.toggle('tight',h<195);
    stage.style.setProperty('--vh',h+'px');stage.style.setProperty('--vw',w+'px');
    if(connection!=='live')return;
    if(!typing)applyLayout();
    else if(!breakpoint||breakpoint!==TouchGeometry.layoutModeFor(render,w,h)){
      applyLayout();renderKeys();
    }
    if(canvas.width>1&&canvas.height>1)aspect=canvas.width/canvas.height;
    const available=stage.clientHeight-$('touchBar').offsetHeight-
      parseFloat(getComputedStyle(stage).paddingBottom)-parseFloat(getComputedStyle(stage).paddingTop);
    const room=padHeight(port.clientWidth,available);
    if(!room&&!typing)padOpen=false;
    $('padToggle').hidden=!room||!ready();
    const ph=!typing&&!immersive&&ready()&&padOpen?room:0;
    $('padToggle').setAttribute('aria-pressed',String(!!ph));
    $('padToggle').setAttribute('aria-label',ph?'收起触控板':'展开触控板');
    block.hidden=!ph;
    if(ph)block.style.setProperty('--pad-height',Math.round(ph)+'px');
    if(!ph&&holding)unhold();
    smartView();
    if(typing&&!manual&&stream){
      const w=port.clientWidth,h=port.clientHeight;
      if(w<1||h<1)return;
      const fit=viewport(w,h,canvas.width,canvas.height,1,region,pointer,undefined,true);
      // Preserve the pre-keyboard reading scale on rotation and short visual viewports.
      // On a large desktop enlarge the insertion point, without magnifying small windows again.
      const desired=Math.max(savedView?.width||0, Math.max(w*2.1,w/region.w));
      ratio=clamp(desired/fit.width,1,6);
      place(caret||pointer);
    }else{
      const v=pane>=0&&TouchGeometry.paneViews(render,logicalWidth)?.[pane];
      if(v&&!typing&&!showPanel&&canvas.width>1&&canvas.height>1&&port.clientWidth>0&&port.clientHeight>0){
        const fit=viewport(port.clientWidth,port.clientHeight,canvas.width,canvas.height,1,region,center);
        ratio=clamp(port.clientWidth/(fit.width*region.w*v.width),1,6);
        center={x:region.x+v.x*region.w,y:region.y+v.y*region.h};
      }
      place();
    }
  }
  function deferSize(){if(!layoutRAF)layoutRAF=requestAnimationFrame(resize)}
  function bookmark(){
    if(!enabled||!scoped()||blocked||switching||showPanel||!selectedID)return null;
    const p=savedView?.center??center;
    return {id:selectedID,pane,ratio:savedView?.ratio??ratio,smart,phone,mode:breakpoint,
      x:(p.x-region.x)/region.w,y:(p.y-region.y)/region.h};
  }
  function restoreBookmark(b){
    // Restore only client-side framing for this exact host-issued window ID.
    // No focus requests, editor activation, navigation or synthetic inputs.
    if(!enabled||!selectedID||selectedID!==b?.id||blocked||showPanel||
       b.phone!==phone||b.mode!==breakpoint||![b.ratio,b.x,b.y].every(Number.isFinite))return;
    const split=TouchGeometry.paneViews(render,logicalWidth);
    if(b.pane!==-1&&(!split||![0,1].includes(b.pane)))return;
    markPane(b.pane);smart=b.smart===true;ratio=clamp(b.ratio,1,6);
    center={x:region.x+region.w*clamp(b.x),y:region.y+region.h*clamp(b.y)};
    deferSize();
  }
  function resetView(){
    if(mobileDisplay){mobileDisplay=false;displayWidth=0;layoutOptions()}
    cancelRail();
    render=null;ui={};startView=breakpoint='';settleUntil=0;chatKind='';mainRect=panelRect=null;showPanel=chat=sidebar=false;syncDock();
    closeReader();readKind='';$('openReader').hidden=$('readInfo').hidden=true;
    cancel();lastTap=null;closeEditor(false);resetPicker();stopAnchor();
    stopRecovery();lastUse=-Infinity;retried=false;loss=selectedID='';editor.inert=false;
    scope=0;appName='';region=screenRect;blocked=false;
    clearTimeout(toolsTimer);clearTimeout(rotationTimer);phone=smart=false;portrait=null;fittedWidth=0;stage.classList.remove('phone');
    canvas.style.clipPath='none';stage.classList.remove('blocked','focused');
    $('focusPaused').hidden=true;$('focusApp').hidden=true;$('adaptPanel').hidden=true;
    $('focusApp').setAttribute('aria-pressed','false');$('focusApp').setAttribute('aria-label','聚焦应用');
    $('focusApp').querySelector('span').textContent='应用';
    if(menu.open)menu.close();
    ratio=1;center={x:.5,y:.5};pointer={...center};moved=false;box=null;
    padOpen=false;immersive=false;stage.classList.remove('immersive');$('reopen').hidden=true;
    cursor.hidden=map.hidden=true;
  }
  function changeScale(value){
    if(!box)return;
    stopGlide();
    const ar=aspect*region.w/region.h;
    const cover=Math.max(box.w/box.h/ar,ar*box.h/box.w);
    markPane(-1);smart=false;ratio=value==='fill'?cover:Number(value);
    place(ratio===1?midpoint(region):moved?pointer:center,undefined,true);
  }
  function report(){
    $('touchControl').classList.toggle('on',active);
    $('touchControl').querySelector('b').textContent=active?'控制中':canControl?'已暂停':'只读';
    $('focusApp').hidden=!active||!stream||!$('checkInfo').hidden;
    $('touchKeys').setAttribute('aria-disabled',String(!ready()));
    syncDock();
    if(!active){stopRecovery();resetPicker();closeReader()}
    if(!active){cancel();closeEditor();if(immersive)full(false)}else armTools()
    deferSize();
  }
  function setPosition(value){
    if(!value||!Number.isFinite(value.x)||!Number.isFinite(value.y))return;
    pointer=clip(region,value);
    moveCursor();
  }
  function track(pos){
    pointer=clip(region,pos);moved=true;halo();
    if(!box||ratio<=1||(sidebar||showPanel)&&!typing)return;
    const x=box.left+pointer.x*box.width,y=box.top+pointer.y*box.height;
    const edge=26;
    if(x<edge||x>box.w-edge||y<edge||y>box.h-edge)
      place(pointer,{x:clamp(x,edge,box.w-edge),y:clamp(y,edge,box.h-edge)},true);
  }
  function moveTo(pos){
    track(pos);movement={...pointer,mods:0};schedule();
  }
  function clickAt(pos,button=0){
    if(!ready()||settling()||!pos||holding)return;
    cancelTap();stopGlide();
    flush();track(pos);
    const now=performance.now();
    const dbl=button===0&&lastTap&&now-lastTap.at<370&&box&&
      Math.hypot((lastTap.x-pos.x)*box.width,(lastTap.y-pos.y)*box.height)<12;
    lastTap=button===0&&!dbl?{...pos,at:now}:null;
    const ask=!showPanel&&autoKeys&&button===0&&!dbl&&!typing&&stream&&$('checkInfo').hidden;
    const meta=showPanel?{picker:true}:ask?{tap:++tapSerial}:{};
    if(phone&&!sidebar&&!showPanel&&!typing&&button===0&&!dbl)meta.press=true;
    const sent=input('down',{...pos,...meta,button,count:dbl?2:1});
    if(sent&&input('up',{...pos,...meta})&&ask)waitingTap={id:meta.tap,scope,at:now};
    if(typing){manual=false;stopAnchor();deferSize();seekAnchor(130)}
  }
  function showHold(){
    $('holdKey').setAttribute('aria-pressed',String(holding));
    $('holdKey').textContent=holding?'松开':'拖动';
    block.classList.toggle('holding',holding);
  }
  function unhold(){
    if(holding){holding=false;send('release');showHold()}
  }
  function stopGlide(){
    if(inertia){cancelAnimationFrame(inertia);inertia=0;wheel=null}
  }
  function nativeWheel(e,dy){
    if(settling())return true;
    if(!enabled||typing||!box)return false;
    if(showPanel){
      const pos=locate(box,coords(e,port.getBoundingClientRect()));
      if(pos&&!reader.open&&ready()){
        const horizontal=Math.abs(e.deltaX)>Math.abs(e.deltaY);
        const dx=e.deltaX*(e.deltaMode===1?18:e.deltaMode===2?innerWidth:1);
        wheel={...pos,picker:true,dx:horizontal?(wheel?.dx||0)+dx:0,dy:horizontal?0:(wheel?.dy||0)+dy,mods:0};
        schedule();
      }
      return true;
    }
    return false;
  }
  function coast(g){
    const from=performance.now();
    // Keep the fling thresholds in phone points even on a wide Mac screen.
    const gain=g.coastGain??1;
    if(from-g.lastTime>75||Math.hypot(g.vx,g.vy)<.24*gain)return;
    let last=from;
    function step(now){
      inertia=0;
      if(!active||document.hidden||gesture||now-from>540||now-last>75)return;
      const elapsed=Math.max(0,now-last);
      last=now;
      const dx=TouchGeometry.glide(g.vx,elapsed),dy=TouchGeometry.glide(g.vy,elapsed);
      g.vx=dx.speed;g.vy=dy.speed;
      if(Math.hypot(g.vx,g.vy)<.045*gain)return;
      wheel={...g.focus,dx:dx.delta,dy:dy.delta,mods:0};
      flush();
      inertia=requestAnimationFrame(step);
    }
    inertia=requestAnimationFrame(step);
  }
  function cancel(){
    slide=null;
    cancelTap();stopGlide();
    clearTimeout(longTimer);
    if(gesture?.mode==='drag'||holding)send('release');
    if(gesture||holding){wheel=movement=null}
    gesture=null;holding=false;showHold();
  }
  function coords(t,rect){return {x:t.clientX-rect.left,y:t.clientY-rect.top}}
  function fingers(e){
    const rect=port.getBoundingClientRect();
    return Array.from(e.touches,t=>coords(t,rect));
  }
  function begin(e,fromPad){
    if(!enabled||connection!=='live'||!box||blocked||switching||settling()||reader.open||stage.classList.contains?.('checking'))return;
    if(e.cancelable)e.preventDefault();
    clearTimeout(longTimer);
    const braking=(mobileDisplay||sidebar||showPanel)&&!!inertia;
    cancelTap();stopGlide();armTools();
    const points=fingers(e),a=points[0];
    if(points.length>2){cancel();return}
    if(points.length===2){
      cancel();flush();lastTap=null;
      if(scoped()&&!fromPad&&!locate(box,mid(a,points[1])))return;
      const middle=mid(a,points[1]);
      const base=fromPad?{x:box.w/2,y:box.h/2}:middle;
      gesture={fromPad,mode:'pending',start:middle,last:middle,ratio,span:Math.max(1,distance(a,points[1])),
        vx:0,vy:0,lastTime:performance.now(),anchor:base,focus:fromPad?pointer:locate(box,base,true),two:true};
      if(showPanel&&!fromPad)gesture.focus.picker=true;
      return;
    }
    if(holding&&!fromPad){unhold();return}
    const pos=fromPad?pointer:locate(box,a);
    if((sidebar||showPanel)&&!typing&&!fromPad&&!pos&&(!sidebar||a.x<box.w-Math.min(ui.edgeWidth??54,box.w*.24)))return;
    const g=gesture={mode:'tap',start:a,last:a,fromPad,pos,braking,lastTime:performance.now()};
    if(active&&!braking&&!showPanel&&!holding&&pos&&!typing)longTimer=setTimeout(()=>{
      if(gesture!==g||g.mode!=='tap'||!active)return;
      g.mode='right';clickAt(pos,2);tip('右键');
    },550);
  }
  function motion(e){
    const g=gesture;
    if(!enabled||!g||!box)return;
    if(e.cancelable)e.preventDefault();
    const pts=fingers(e);
    if(g.two){
      if(pts.length!==2){cancel();return}
      const middle=mid(pts[0],pts[1]),span=distance(pts[0],pts[1]);
      if(g.mode==='pending')g.mode=decide(g.span,span,distance(middle,g.start),active);
      if(g.mode==='pending')return;
      if(g.mode==='zoom'){
        if(typing){manual=true;stopAnchor()}
        markPane(-1);smart=false;ratio=clamp(g.ratio*span/g.span,1,6);
        place(g.focus,{x:g.anchor.x+middle.x-g.start.x,y:g.anchor.y+middle.y-g.start.y},true);
      }else{
        const dx=g.last.x-middle.x,dy=g.last.y-middle.y;
        const now=performance.now(),dt=Math.max(8,now-g.lastTime);
        g.vx=clamp(g.vx*.45+dx*.55*1.65/dt,-3.2,3.2);
        g.vy=clamp(g.vy*.45+dy*.55*1.65/dt,-3.2,3.2);
        g.lastTime=now;
        wheel={...g.focus,dx:(wheel?.dx||0)+dx*1.65,dy:(wheel?.dy||0)+dy*1.65,mods:0};
        schedule();
      }
      g.last=middle;return;
    }
    if(pts.length!==1||g.mode==='right')return;
    const a=pts[0];
    if(g.mode==='tap'){
      if(distance(a,g.start)<(g.fromPad?3:7))return;
      clearTimeout(longTimer);lastTap=null;
      const horizontal=a.x-g.start.x,vertical=a.y-g.start.y;
      const rim=Math.min(ui.edgeWidth??54,box.w*.24);
      const fromEdge=sidebar?g.start.x>=box.w-rim&&horizontal<0:g.start.x<=rim&&horizontal>0;
      if(g.fromPad)g.mode='move';
      else if(ui.edgeSwipe!==false&&chat&&active&&!typing&&!holding&&fromEdge&&Math.abs(horizontal)>Math.abs(vertical)*1.8){
        g.mode='edge';g.scope=scope;g.opening=!sidebar;
      }
      else if(!active||!g.pos||typing)g.mode='pan';
      else if(showPanel){
        g.mode='scroll';g.focus={...g.pos,picker:true};g.vx=g.vy=0;
        g.horizontal=Math.abs(a.x-g.start.x)>Math.abs(a.y-g.start.y);
      }
      else if(sidebar&&Math.abs(vertical)>=Math.abs(horizontal)&&
              TouchGeometry.historyHit(g.pos,region,logicalWidth,railWidth)){
        g.mode='scroll';g.horizontal=false;g.focus=g.pos;g.vx=g.vy=0;
        g.listScale=logicalWidth/(box.width*region.w);
      }
      else if(pane>=0&&Math.abs(vertical)>Math.abs(horizontal)){
        // A pinned pane scrolls at its own pointer position. Start at the
        // side margin to pan an oversized viewport instead.
        if((g.start.x<24||g.start.x>box.w-24)&&box.height*region.h>box.h)g.mode='pan';
        else {g.mode='scroll';g.horizontal=false;g.focus=g.pos;g.vx=g.vy=0;
          g.listScale=logicalWidth/(box.width*region.w)}
      }
      else if(phone&&smart&&Math.abs(a.y-g.start.y)>=Math.abs(a.x-g.start.x)){
        g.mode='scroll';g.focus=g.pos;g.vx=g.vy=0;
      }
      else if(ratio>1.015)g.mode='pan';
      else if(scoped()||mobileDisplay){
        g.mode='scroll';g.focus=g.pos;g.vx=g.vy=0;
        if(mobileDisplay&&!scoped())g.horizontal=Math.abs(horizontal)>Math.abs(vertical)*1.35;
      }
      else{
        flush();input('down',{...g.pos,button:0,count:1});g.mode='drag';
      }
    }
    const dx=a.x-g.last.x,dy=a.y-g.last.y;
    if(g.mode==='move'&&active){
      const speed=Math.hypot(dx,dy)/Math.max(8,performance.now()-g.lastTime);
      const factor=+($('sensitivity').value)*clamp(.48+speed*1.32,.48,2.65);
      const units=Math.max(260,Math.min(540,box.w))*Math.sqrt(ratio)/region.w;
      moveTo({x:clamp(pointer.x+dx*factor/units),y:clamp(pointer.y+dy*factor*aspect/units)});
    }else if(g.mode==='scroll'){
      const dt=Math.max(8,performance.now()-g.lastTime);
      const scale=mobileDisplay&&displayWidth>0?clamp(displayWidth/box.width,0.5,3):clamp(1.05/region.w,1,2.2);
      const factor=g.listScale?g.listScale*(ui.historySpeed??1):scale*(ui.scrollSpeed??1);
      const x=g.horizontal===false?0:dx*factor,y=g.horizontal===true?0:dy*factor;
      g.coastGain=mobileDisplay?clamp(g.listScale??scale,.5,3):1;
      const limit=3.2*g.coastGain;
      g.vx=clamp(g.vx*.45-x*.55/dt,-limit,limit);
      g.vy=clamp(g.vy*.45-y*.55/dt,-limit,limit);
      wheel={...g.focus,dx:(wheel?.dx||0)-x,dy:(wheel?.dy||0)-y,mods:0};
      schedule();
    }else if(g.mode==='pan'){
      if(pane>=0&&!typing)markPane(-1);
      if(typing){manual=true;stopAnchor()}
      place(center,{x:box.w/2+dx,y:box.h/2+dy},true);
    }else if(g.mode==='drag')moveTo(locate(box,a,true));
    g.last=a;g.lastTime=performance.now();
  }
  function finish(e){
    if(!enabled||!gesture)return;
    if(e.cancelable)e.preventDefault();
    clearTimeout(longTimer);
    const g=gesture;gesture=null;
    if(g.mode==='edge'){
      const travel=(g.last.x-g.start.x)*(g.opening?1:-1);
      if(ready()&&chat&&!typing&&!document.hidden&&g.scope===scope&&e.touches.length===0&&
         travel>=Math.min(ui.swipeDistance??68,box.w*.45)&&travel>Math.abs(g.last.y-g.start.y)*1.65){
        if(g.opening)showSidebar();else pick('body');
      }
      return;
    }
    if(g.two||g.mode==='scroll'){
      if(g.mode==='scroll'&&active){flush();coast(g)}
      return; // Lifting the other finger must not generate an extra click.
    }
    if(g.mode==='drag'){flush();input('up',pointer);return}
    if(g.mode==='tap'&&!g.braking&&active&&e.touches.length===0){
      if(holding){unhold();return}
      clickAt(g.fromPad?pointer:g.pos);
    }
  }
  for(const target of [port,pad]){
    target.addEventListener('touchstart',e=>begin(e,target===pad),{passive:false});
    target.addEventListener('touchmove',motion,{passive:false});
    target.addEventListener('touchend',finish,{passive:false});
    target.addEventListener('touchcancel',cancel);
    target.oncontextmenu=e=>e.preventDefault();
    target.addEventListener('gesturestart',e=>{if(enabled)e.preventDefault()},{passive:false});
  }

  function canType(){
    return enabled&&typing&&ready()&&!document.hidden&&!reader.open&&!menu.open&&!apps.open;
  }
  function closeEditor(restore=true){
    cancelTap();
    if(!typing)return;
    stopAnchor();manual=false;slide=null;
    typing=false;stage.classList.remove('editing');editor.hidden=true;
    $('reopen').hidden=!immersive;
    if(restore&&savedView){ratio=savedView.ratio;center=savedView.center}
    savedView=null;deferSize();armTools();rotateLayout();
  }
  function showEditor(){
    if(!active){tip(canControl?'请先点「已暂停」恢复控制':screenMode?'请先在 Mac 面板开启键鼠控制':'请共享整个屏幕并开启键鼠，单窗口只读');return}
    if(blocked||switching){tip('请先回到要操作的应用');return}
    if((!box&&!stage.classList.contains?.('checking'))||typing)return;
    release();typing=true;
    savedView={ratio,center:{...center},width:box?.width||0};
    stage.classList.add('editing');$('reopen').hidden=true;editor.hidden=false;
    $('keyStatus').textContent='就绪';$('keyStatus').classList.remove('error');
    upper=numbers=false;mini.hidden=false;
    $('quickRow').hidden=true;$('extraKeys').setAttribute('aria-expanded','false');
    renderKeys();resize();seekAnchor(80);
  }
  function renderKeys(){
    slide=null;
    const source=$('inputSource');
    source.hidden=!$('checkInfo').hidden;
    source.setAttribute('aria-label','切换 Mac 输入法，'+(ui.inputShortcut==='controlOptionSpace'?'Control Option':'Control')+' 加空格');
    $('spaceKey').setAttribute('aria-label',ui.spaceSwipe===false?'空格':'空格，左右滑动移动光标');
    if(ui.keyHeight)mini.style.setProperty('--key-height',ui.keyHeight+'px');
    else mini.style.removeProperty('--key-height');
    $('numberKeys').textContent=numbers?'ABC':'123';
    if(!mini.replaceChildren)return;
    const rows=numbers?['1234567890','-/:;()@&"','#+=.,?!']:['qwertyuiop','asdfghjkl','zxcvbnm'];
    const digits=!numbers&&ui.numberRow&&(vv?.height||innerHeight)>=580;
    if(digits)rows.unshift('1234567890');
    mini.replaceChildren();
    rows.forEach((keys,i)=>{
      const index=i-(digits?1:0);
      const row=document.createElement('div');
      if(index===1)row.className='inset';
      if(index===-1)row.className='digits';
      const add=(label,action,special=false)=>{
        const button=document.createElement('button');
        button.type='button';button.textContent=label;
        if(special)button.className='special';
        button.onclick=()=>{if(canType())action()};
        row.append(button);return button;
      };
      if(index===2)add(numbers?'ABC':'⇧',()=>{
        if(numbers)numbers=false;else upper=!upper;
        renderKeys();
      },true).setAttribute('aria-pressed',String(upper));
      for(const char of keys){
        const label=upper?char.toUpperCase():char;
        add(label,()=>{
          if(/[a-z]/.test(char))keyboard.key('Key'+char.toUpperCase(),upper?1:0);
          else if(/[0-9]/.test(char))keyboard.key('Digit'+char);
          else keyboard.text(char);
          if(upper){upper=false;renderKeys()}
        });
      }
      if(index===2)add('⌫',()=>keyboard.key('Backspace'),true).setAttribute('aria-label','退格');
      mini.append(row);
    });
  }
  // A narrow browser or iPad with a pointing device can use the same
  // normalized tap and editor detection as direct touchscreen input.
  function pointerTap(e){
    if(!enabled||!ready()||settling()||!box||reader.open||!stream)return false;
    const pos=locate(box,coords(e,port.getBoundingClientRect()));
    if(!pos)return false;
    armTools();clickAt(pos,e.button);return true;
  }
  $('touchKeys').onclick=showEditor;
  $('hideKeys').onclick=()=>closeEditor();
  $('inputSource').onclick=()=>{
    const now=performance.now();
    if(!canType()||!$('checkInfo').hidden||now-lastSwitch<350)return;
    lastSwitch=now;
    keyboard.key('Space',ui.inputShortcut==='controlOptionSpace'?6:2);
  };
  $('numberKeys').onclick=()=>{if(canType()){numbers=!numbers;upper=false;renderKeys()}};
  $('extraKeys').onclick=()=>{
    $('quickRow').hidden=!$('quickRow').hidden;
    $('extraKeys').setAttribute('aria-expanded',String(!$('quickRow').hidden));
    deferSize();
  };
  $('returnKey').onclick=()=>{if(canType())keyboard.key('Enter')};
  for(const button of editor.querySelectorAll('button[data-code]')){
    button.onclick=()=>{if(canType())keyboard.key(button.dataset.code,Number(button.dataset.mods)||0)};
  }
  // One movement per swipe, with no trailing Space from Safari's synthetic click.
  const space=$('spaceKey');
  space.onclick=()=>{if(canType()&&performance.now()>=ignoreSpace)keyboard.key('Space')};
  space.addEventListener('touchstart',e=>{
    if(ui.spaceSwipe===false||!canType())return;
    e.preventDefault();
    const t=e.touches[0];
    slide=e.touches.length===1?{x:t.clientX,y:t.clientY,dx:0,dy:0,scope}:null;
  },{passive:false});
  space.addEventListener('touchmove',e=>{
    if(!slide)return;
    if(e.touches.length!==1){slide=null;return}
    slide.dx=e.touches[0].clientX-slide.x;slide.dy=e.touches[0].clientY-slide.y;
  });
  space.addEventListener('touchcancel',()=>{slide=null});
  space.addEventListener('touchend',e=>{
    if(ui.spaceSwipe===false)return;
    e.preventDefault();ignoreSpace=performance.now()+400;
    const s=slide;slide=null;
    if(!s||s.scope!==scope||e.touches.length||!canType())return;
    const t=e.changedTouches?.[0];
    const dx=t?t.clientX-s.x:s.dx,dy=t?t.clientY-s.y:s.dy;
    if(Math.hypot(dx,dy)<12)keyboard.key('Space');
    else if(Math.abs(dx)>=16&&Math.abs(dx)>Math.abs(dy)*1.4)keyboard.key(dx>0?'ArrowRight':'ArrowLeft');
  },{passive:false});
  $('touchControl').onclick=()=>$('pointer').click();
  $('zoom').onclick=()=>{changeScale(ratio>1.015?1:(ui.zoomStep??2));armTools()};
  $('rightKey').onclick=()=>{unhold();clickAt(pointer,2)};
  $('leftKey').onclick=()=>{if(holding)unhold();else clickAt(pointer)};
  $('holdKey').onclick=()=>{
    if(!active)return;
    if(holding){unhold();return}
    stopGlide();flush();holding=!!input('down',{...pointer,button:0,count:1});showHold();halo();
  };
  $('touchMore').onclick=()=>{
    release();layoutOptions();
    syncBookmarks();
    for(const b of menu.querySelectorAll('[data-quality]'))b.setAttribute('aria-pressed',String(b.dataset.quality===$('quality').value));
    for(const b of menu.querySelectorAll('[data-scale]'))b.setAttribute('aria-pressed',String(Math.abs(Number(b.dataset.scale)-ratio)<.01));
    menu.showModal();
  };
  const runDock=fn=>()=>{if(ready()&&!settling()&&!typing&&stream&&!document.hidden&&!dock.hidden)fn()};
  buttons.keyboard.onclick=runDock(showEditor);
  buttons.reader.onclick=runDock(openReader);
  buttons.more.onclick=runDock(()=>$('touchMore').onclick());
  buttons.fit.onclick=runDock(()=>changeScale(1));
  for(let i=0;i<3;i++)buttons['view'+i].onclick=runDock(()=>$('view'+i).onclick());
  $('menuClose').onclick=()=>menu.close();
  for(const b of menu.querySelectorAll('[data-quality]'))b.onclick=()=>{
    $('quality').value=b.dataset.quality;
    $('quality').dispatchEvent(new Event('change'));menu.close();
  };
  for(const b of menu.querySelectorAll('[data-scale]'))b.onclick=()=>{menu.close();changeScale(b.dataset.scale)};
  $('sensitivity').oninput=()=>storeSetting('speed',$('sensitivity').value);
  $('padToggle').onclick=()=>{if(!active)return;cancel();padOpen=!padOpen;resize();armTools()};
  function full(on){
    immersive=on;stage.classList.toggle('immersive',on);
    $('reopen').hidden=!on;syncDock();deferSize();
  }
  $('touchFull').onclick=()=>{menu.close();full(true)};
  let grip=null,gripAt=-Infinity;
  $('reopen').onclick=()=>{if(performance.now()-gripAt>420){full(false);armTools()}};
  $('reopen').addEventListener('touchstart',e=>{grip=e.touches.length===1?e.touches[0]:null},{passive:true});
  $('reopen').addEventListener('touchend',e=>{
    if(!grip||!e.changedTouches.length)return;
    const end=e.changedTouches[0],dx=end.clientX-grip.clientX,dy=end.clientY-grip.clientY;grip=null;
    if(Math.max(Math.abs(dx),Math.abs(dy))<14)return;
    e.preventDefault();gripAt=performance.now();full(false);armTools();
    if(Math.abs(dx)>Math.abs(dy)&&active)$('focusApp').onclick();
  },{passive:false});
  $('reopen').addEventListener('touchcancel',()=>grip=null);
  $('touchBar').addEventListener('touchstart',armTools,{passive:true});
  layoutOptions();
  $('touchEnd').onclick=()=>{menu.close();if(confirm('断开与 Mac 的连接？'))leave()};
  media.addEventListener('change',deferSize);
  window.addEventListener('resize',()=>{cancel();deferSize();rotateLayout()});
  window.addEventListener('scroll',deferSize);
  window.addEventListener('orientationchange',()=>{cancel();deferSize();rotateLayout()});
  vv?.addEventListener('resize',()=>{deferSize();rotateLayout()});vv?.addEventListener('scroll',deferSize);
  resize();
  return {resize,resetView,nativeWheel,cancel,report,miss,pointerTap,receiveReading,receiveEditor,setPosition,closeEditor,showEditor,applyFocus,listApps,receiveAnchor,seekAnchor,
    bookmark,restoreBookmark,noteUse,get scope(){return scope},get enabled(){return enabled},get paused(){return blocked||switching}};
}
