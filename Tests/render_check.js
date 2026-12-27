// Only bundled into the offline WebKit test, never into the host.
(async()=>{
  epoch=1;stream=screenMode=canControl=true;
  show('live');setActive(true);fit();
  const tick=()=>new Promise(resolve=>requestAnimationFrame(resolve));
  const verify=(v,step)=>{if(!v)throw Error(step)};
  const testImage=async (data,width=3840)=>{
    const b=Uint8Array.from(atob(data),c=>c.charCodeAt(0));
    const packet=new Uint8Array(b.length+8);
    const view=new DataView(packet.buffer);
    view.setUint32(0,epoch);view.setUint32(4,1);packet.set(b,8);
    frame(packet.buffer);
    for(let i=0;i<120&&(decoding||queue);i++)await tick();
    verify(!decoding&&canvas.width===width&&canvas.height===width*9/16,'画布大小 '+width);
    const sample=(x,y)=>ctx.getImageData(x,y,1,1).data;
    if(width!==3840){verify(sample(80,88)[0]>235&&sample(108,850)[2]>235,'动态画面未黑屏');return}
    verify(sample(80,88)[0]>235&&sample(1079,1887)[2]>235,'窗口边缘与方向');
    if(data===calibration.desktop)verify(sample(79,88)[0]>235&&sample(1080,1887)[2]>235,'兼容整帧');
    else verify(sample(79,88)[0]<5&&sample(1080,1887)[2]<5,'窗口外边界');
  };
  const bounds={x:80/3840,y:88/2160,w:1000/3840,h:1800/2160};
  const state={scope:4,window:'chart',app:'画面检查',phone:true,width:500,height:900,partial:true,rect:bounds};
  updateView({...state,render:{fit:"whole"}});await tick();
  await testImage(calibration.jpeg);await testImage(calibration.png);
  verify($('resolution').textContent==='1000 × 1800 · 无损','无损解码');
  const port=$('viewport').getBoundingClientRect(),screen=canvas.getBoundingClientRect();
  verify(screen.left+screen.width*bounds.x>=port.left-1&&screen.left+screen.width*(bounds.x+bounds.w)<=port.right+1&&
    screen.top+screen.height*bounds.y>=port.top-1&&screen.top+screen.height*(bounds.y+bounds.h)<=port.bottom+1,'窗口可见范围');
  let index=4,n=0;
  for(const settings of [{},...Object.values(calibration.overrides)]){
    const render={...calibration.defaults,...settings};
    updateView({...state,scope:++index,render});await tick();
    $('touchMore').click();await tick();
    const menu=$('touchMenu');
    verify(menu.open&&menu.scrollWidth<=menu.clientWidth+1,'菜单宽度');
    for(const [i,v] of (render.views||[]).entries()){
      const button=$('view'+i);
      verify(!button.hidden&&button.textContent===v.name&&button.clientWidth>0,'切换局部视图');
      n++;
    }
    menu.close();
  }
  const measure=()=>{
    const frame=canvas.getBoundingClientRect(),area=$('viewport').getBoundingClientRect();
    return JSON.stringify([canvas.width,canvas.height,canvas.style.clipPath,
      frame.x,frame.y,frame.width,frame.height,area.x,area.y,area.width,area.height]);
  };
  for(const [name,bundle] of [['ChatGPT','com.openai.chat'],['ChatGPT','com.openai.codex'],['Antigravity','com.google.antigravity']]){
    const configured=calibration.overrides[bundle]??calibration.defaults;
    const chat={...state,app:name,window:bundle,conversation:name,reader:name==='ChatGPT'?name:null,
      partial:false,render:configured,profile:calibration.apps[name]};
    const switchTo=async sidebar=>{
      updateView({...chat,scope:++index,sidebar,reply:true});await tick();
      verify($(sidebar?'chatSide':'chatBody').getAttribute('aria-pressed')==='true',name+' 选中项');
    };
    await switchTo(false);await testImage(calibration.desktop);
    const buttons=Array.from($('chatDock').querySelectorAll('button'));
    const activeLayout=TouchGeometry.layoutFor(configured,innerWidth,innerHeight);
    const expected=TouchGeometry.dockItems(activeLayout,true,chat.reader,configured.views);
    verify(buttons.length===expected.length&&buttons.every((b,i)=>b.textContent===expected[i].title),name+' 配置入口');
    verify(buttons.every(b=>b.offsetHeight===(activeLayout.buttonHeight??44)&&b.offsetWidth>=44&&
      Math.abs(buttons[0].offsetWidth-b.offsetWidth)<=1),name+' 触控宽度');
    verify(!document.getElementById('sideNav')&&$('panelNav').hidden,name+' 无额外导航');
    const initial=measure();
    $('reopen').click();await tick();verify(measure()===initial,name+' 浮动工具栏');
    for(const scale of [1,2]){
      if(scale===2){$('zoom').click();await tick();verify(measure()!==initial,name+' 手动缩放')}
      const before=measure();
      for(const side of [2880,1920,3840]){
        await testImage(side===3840?calibration.desktop:calibration[side],side);
        verify(JSON.stringify(JSON.parse(measure()).slice(2))===JSON.stringify(JSON.parse(before).slice(2)),name+' 动静画面取景一致 '+side);
      }
      for(const sidebar of [true,true,false]){
        await switchTo(sidebar);
        verify(measure()===before,name+' 切换前后同位置同尺寸');
        verify(ctx.getImageData(85,88,1,1).data[0]>235,name+' 切换未清屏');
        await testImage(calibration.desktop);
        verify(measure()===before,name+' 刷新帧后同位置同尺寸');
      }
    }
    $('touchMore').click();await tick();
    verify($('touchMenu').open&&!$('chatActions').hidden&&$('chatKeys').offsetWidth>0&&
      $('chatRead').hidden===(name!=='ChatGPT'),name+' 更多操作');
    $('touchMenu').close();
    const beforeLayout=measure();
    const layout={base:{...activeLayout,position:'top',icons:false,buttonHeight:52,
      buttons:[{action:'content',title:'内容'},{action:'history',title:'历史'},{action:'fit',title:'全窗'}]}};
    updateView({...chat,scope:++index,render:{...configured,layout}});await tick();
    const dock=$('chatDock'),changedButtons=Array.from(dock.querySelectorAll('button'));
    verify(changedButtons.map(b=>b.textContent).join('|')==='内容|历史|全窗'&&
      changedButtons.every(b=>b.offsetHeight===52)&&dock.getBoundingClientRect().bottom<=$('viewport').getBoundingClientRect().top+1,
      name+' 动态按钮、顺序、高度与位置');
    if($('touchBar').offsetHeight)verify($('touchBar').getBoundingClientRect().top>=dock.getBoundingClientRect().bottom,name+' 工具栏不遮盖');
    await switchTo(false);
    verify(measure()===beforeLayout,name+' 配置还原');
  }
  updateView({...state,scope:++index,partial:false,render:calibration.defaults});await tick();
  // Use the actual picker DOM and event handlers, never enumerate real apps.
  $('appMenu').showModal();
  const testRows=[
    {group:'lark',app:'飞书',main:true,id:'main',width:974,height:957,rect:bounds},
    {group:'other',app:'窗口检查',id:'one',width:640,height:480,rect:bounds},
    {group:'other',app:'窗口检查',id:'two',width:640,height:480,rect:bounds}];
  touch.listApps(testRows);await tick();
  const cards=()=>$('appItems').querySelectorAll('button');
  verify(cards().length===2&&cards()[0].querySelector('strong').textContent==='飞书'&&
    $('cardCount').textContent==='2 个应用'&&$('appMenu').scrollWidth<=$('appMenu').clientWidth+1,'聚焦应用分组');
  $('expandWindows').click();await tick();
  verify(cards().length===3&&$('cardCount').textContent==='3 个窗口','展开其他窗口');
  $('expandWindows').click();await tick();verify(cards().length===2,'收回窗口');
  $('appMenu').close();await tick();
  // A geometry-only check against the two window regions. No app content is loaded.
  const lark=calibration.overrides['com.electron.lark'];
  let splitOK=false;
  if(lark&&lark.views.length===2&&lark.views[0].name==='左侧列表'&&lark.views[1].name==='内容详情'){
    for(const [width,height] of [[850,820],[974,957]]){
    const parts={x:160/3840,y:100/2160,w:width*2/3840,h:height*2/2160};
    updateView({...state,app:'飞书',window:'lark'+width,scope:++index,rect:parts,width,height,partial:false,render:lark});
    await tick();await tick();
    const bar=$('chatDock'),items=[...bar.querySelectorAll('button')];
    verify(!bar.hidden&&items.map(el=>el.textContent).join('|')==='左侧列表|内容详情','飞书两栏入口');
    const vp=$('viewport').getBoundingClientRect();
    const area=()=>{
      const screen=canvas.getBoundingClientRect();
      return {start:(vp.left-screen.left-screen.width*parts.x)/(screen.width*parts.w),
        end:(vp.right-screen.left-screen.width*parts.x)/(screen.width*parts.w),
        top:screen.top+screen.height*parts.y-vp.top,bottom:screen.top+screen.height*(parts.y+parts.h)-vp.bottom};
    };
    const first=area();
    const panes=TouchGeometry.paneViews(lark,width)??lark.views;
    const leftEnd=panes[0].width,rightStart=1-panes[1].width;
    verify(Math.abs(first.start)<.005&&Math.abs(first.end-leftEnd)<.005&&first.top>=-1,'飞书初始列表');
    for(const i of [1,0,1,0]){
      items[i].click();await tick();
      if(lark.splitAt)verify(items[i].getAttribute('aria-pressed')==='true','飞书选中状态');
      const a=area();
      verify(i===0?Math.abs(a.start)<.005&&Math.abs(a.end-leftEnd)<.005&&a.top>=-1:
        Math.abs(a.start-rightStart)<.005&&Math.abs(a.end-1)<.005&&a.bottom<=1,'飞书列表顶部和详情输入区');
    }
    }
    splitOK=true;
  }
  const wx=calibration.overrides['com.tencent.xinWeChat']||calibration.defaults;
  updateView({...state,app:'微信',window:'geometry',scope:++index,partial:false,render:wx});await tick();
  const beforeKeys=measure();
  $('touchKeys').click();await tick();await tick();
  const editor=$('touchEditor');
  verify(!editor.hidden&&!$('miniKeys').hidden&&!$('inputSource').hidden,'Mac 键盘可见');
  verify(!editor.querySelector('textarea,input,[contenteditable]')&&!document.activeElement.matches('textarea,input'),'无手机文本框');
  verify(editor.scrollWidth<=editor.clientWidth+1&&$('returnKey').getBoundingClientRect().right<=innerWidth,'键盘宽度');
  const configured=TouchGeometry.layoutFor(wx,innerWidth,innerHeight);
  const digits=configured.numberRow&&innerHeight>=580;
  verify($('miniKeys').children.length===(digits?4:3),'选词数字行');
  const changed={...wx,layout:{base:{numberRow:!digits,keyHeight:36,inputShortcut:'controlOptionSpace'}}};
  updateView({...state,app:'微信',window:'geometry',scope:++index,partial:false,render:changed});await tick();
  verify($('inputSource').getAttribute('aria-label').includes('Option')&&
      $('miniKeys').querySelector('button').offsetHeight===36,'打开时热更新快捷键和键高');
  $('hideKeys').click();await tick();await tick();
  verify(editor.hidden&&measure()===beforeKeys,'收起键盘恢复画面');
  // Same aspect and size as the native two-window check. Exercise actual CSS
  // transforms, the keyboard buttons and a change of encoder resolution.
  const small={x:.3,y:.26,w:500/1920,h:292/1080};
  updateView({...state,app:'输入窗口',window:'keyboard-edges',scope:++index,width:500,height:292,
    rect:small,partial:false,render:{fit:'whole'}});
  await tick();await tick();
  const checkEdges=step=>{
    const area=$('viewport').getBoundingClientRect(),frame=canvas.getBoundingClientRect();
    const l=frame.left+frame.width*small.x-area.left;
    const r=frame.left+frame.width*(small.x+small.w)-area.right;
    verify(Math.abs(l)<1&&Math.abs(r)<1,step+' 左右偏移 '+l.toFixed(2)+' / '+r.toFixed(2));
  };
  checkEdges('打开前');
  const original=measure();
  for(const x of [.005,.5,.995]){
    touch.setPosition({x:small.x+x*small.w,y:small.y+.17*small.h});
    $('touchKeys').click();await tick();await tick();
    verify(!editor.hidden,'显示键盘');
    checkEdges('展开键盘');
    await testImage(calibration[1920],1920);await tick();checkEdges('运动帧');
    await testImage(calibration.desktop);await tick();checkEdges('高清帧');
    $('hideKeys').click();await tick();await tick();
    verify(editor.hidden&&measure()===original,'收起后精确还原');
  }
  const result=document.createElement('p');
  result.setAttribute('role','status');
  result.textContent='通过 · '+innerWidth+' px · JPEG / PNG · 1000 × 1800 · 四边完整 · '+n+' 个局部视图 · 2880 → 1920 → 3840 取景不变 · ChatGPT 和 Antigravity 等比例切换通过 · 兼容整帧 · 布局热更新与还原 · Mac 键盘检查通过 · 键盘两侧完整'+(splitOK?' · 应用分组 · 飞书 850 / 974 列表和详情切换通过':'');
  $('touchMenu').prepend(result);$('touchMore').click();
  // The title-bar button hides the real NSWindow. Observe native visibility
  // transitions. No socket, session proof, grant or remote content is used.
  const summary=result.textContent;
  let backgroundAt=0;
  document.addEventListener('visibilitychange',()=>{
    if(document.hidden&&hiddenPage)backgroundAt=Date.now();
    else if(!document.hidden&&backgroundAt){
      const elapsed=Math.round((Date.now()-backgroundAt)/1000);
      result.textContent=summary+' · WebKit 隐藏 '+elapsed+' 秒 · '+(hiddenPage?'未返回':'已返回前台');
      backgroundAt=0;
    }
  });
})().catch(e=>{document.body.textContent='检查失败 · '+e.message});

// Only available on the offline build. Feed JPEG data through the same frame
// queue, decoder, animation callback and drawImage as a phone, without a socket.
async function runMotionCheck(levels){
  const result=$('touchMenu').querySelector('[role="status"]');
  if(!result||document.hidden||!stream||socket)throw Error('请在离线检查完成后重试');
  const sleep=ms=>new Promise(resolve=>setTimeout(resolve,ms));
  const paint=ctx.drawImage;
  const summary=result.textContent.split(' · 滑动实测')[0];
  const report=[];
  try {
    for(const level of levels){
      const bytes=Uint8Array.from(atob(level.bytes),c=>c.charCodeAt(0));
      if(bytes.length!==level.size)throw Error('图像长度异常');
      const packet=new Uint8Array(bytes.length+8);
      packet.set(bytes,8);
      const view=new DataView(packet.buffer);
      view.setUint32(0,epoch);
      const draws=[];
      ctx.drawImage=function(...args){
        paint.apply(this,args);
        draws.push(performance.now());
      };
      // Exclude the initial resize and one-off decoder setup.
      const settle=async()=>{
        for(let i=0;i<150&&(queue||decoding);i++)await sleep(4);
        if(queue||decoding||document.hidden||!stream)throw Error('渲染中断');
      };
      frame(packet.buffer);await settle();
      if(draws.length!==1||canvas.width!==1920||canvas.height!==1080)throw Error('运动帧未渲染');
      draws.length=0;
      const start=performance.now();
      for(let i=0;i<45;i++){
        const delay=start+1000*i/30-performance.now();
        if(delay>0)await sleep(delay);
        view.setUint32(4,i+1);
        frame(packet.buffer.slice(0));
      }
      await settle();
      if(draws.length<2)throw Error('渲染样本不足');
      const gaps=draws.slice(1).map((t,i)=>t-draws[i]).sort((a,b)=>a-b);
      const gap=gaps[Math.ceil(gaps.length*.95)-1];
      report.push(level.quality.toFixed(2)+' · '+level.size+' B · '+level.median.toFixed(2)+' / '+
        level.p95.toFixed(2)+' ms · MAE '+level.mae.toFixed(2)+' · '+draws.length+'/45 帧 · 间隔 P95 '+gap.toFixed(1)+' ms');
    }
  }finally{ctx.drawImage=paint}
  result.textContent=summary+' · 滑动实测 · '+report.join(' | ');
  if(!$('touchMenu').open)$('touchMore').click();
  $('touchMenu').scrollTop=0;
  return true;
}
