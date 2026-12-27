'use strict';

// A keystroke may have side effects. Never replay on reconnect or timeout.
// Serialize commands so Return cannot overtake a composition or follow a rejected input.
function createKeyboard(transmit,notice,progress=()=>{}){
  let serial=0,waiting=[],timeout=0;
  function reset(){clearTimeout(timeout);waiting=[]}
  function reject(reason){
    const batch=waiting;
    reset();
    notice(reason);progress(reason,false);
    for(const item of batch)item.done?.(false,reason);
  }
  function pump(){
    const next=waiting[0];
    if(!next)return;
    if(performance.now()-next.at>1800){reject('输入等待过久，请检查 Mac 画面');return}
    progress("传输中");
    if(!transmit(next.op,{...next.data,request:next.id})){reject('输入未发出，请检查连接和键鼠状态');return}
    timeout=setTimeout(()=>reject('Mac 未确认，请先检查画面，避免重复输入'),2200);
  }
  function submit(op,data,done){
    if(waiting.length>=48){
      const why='输入太快，请等 Mac 处理完成';
      notice(why);done?.(false,why);return;
    }
    waiting.push({id:++serial,op,data,done,at:performance.now()});
    if(waiting.length===1)pump();
  }
  function accept(result){
    if(!waiting.length||waiting[0].id!==result.request)return;
    if(!result.ok){reject(result.reason||'Mac 未接受输入，请先点选输入框');return}
    clearTimeout(timeout);
    const item=waiting.shift();
    progress(result.verified?"已输入":"已投递",true,result);
    if(waiting.length)pump();
    item.done?.(true);
  }
  function text(value,done,paste=false){
    if(!value||value.length>512||value.includes('\0')){
      const why='每次请提交 1 至 512 个字符，表情可能占多个字符';
      notice(why);done?.(false,why);return;
    }
    submit('text',paste?{value,paste:true}:{value},done);
  }
  function key(code,mods=0,done){submit('key',{code,mods},done)}
  function interrupt(reason){if(waiting.length)reject(reason)}
  return {text,key,accept,reset,interrupt};
}

// A leading marker lets iOS report Backspace even when there is no local draft.
// The marker never goes to the host. Composition text stays local until committed.
function bindTyping(field,keyboard,options){
  const marker='\u200b';
  let composing=false,finalizer=0,enabled=false,draft=false,revision=0,sending=false;
  let swallow='',guardTimer=0;
  const value=()=>!draft&&field.value.startsWith(marker)?field.value.slice(1):field.value;
  const update=()=>options.change?.({draft,empty:!value(),composing,sending});
  function write(text=''){
    field.value=(draft?'':marker)+text;
    if(!draft)field.setSelectionRange?.(field.value.length,field.value.length);
    update();
  }
  function reset(){
    revision++;clearTimeout(finalizer);clearTimeout(guardTimer);swallow='';
    composing=sending=enabled=draft=false;finalizer=0;field.readOnly=false;field.value='';
  }
  function open(buffered=false){reset();enabled=true;draft=buffered;write()}
  function recover(text){
    if(!options.allowDraft||!text)return;
    const unsent=draft?field.value:value();
    draft=true;write(unsent+text);
  }
  function drain(){
    if(!enabled||composing||draft)return;
    clearTimeout(finalizer);finalizer=0;
    const text=value();write();
    if(!text)return;
    const rev=revision;
    keyboard.text(text,ok=>{if(!ok&&enabled&&revision===rev)recover(text)});
  }
  function commit(thenCode,mods=0,paste=false){
    if(!enabled||composing||sending)return;
    if(!draft){drain();if(thenCode&&!draft)keyboard.key(thenCode,mods);return}
    const text=field.value;
    if(!text){if(thenCode)keyboard.key(thenCode,mods);return}
    const rev=revision;
    sending=true;update();
    keyboard.text(text,ok=>{
      if(!enabled||rev!==revision)return;
      sending=false;field.readOnly=false;
      if(ok){
        if(field.value===text){write();if(thenCode)keyboard.key(thenCode,mods)}
        else if(field.value.startsWith(text))write(field.value.slice(text.length));
        else update();
      }
      else update();
    },paste);
  }
  function shortcut(code,mods=0){
    if(!enabled||composing||sending)return;
    if(draft&&field.value){
      if(code==='Enter'){commit(code,mods);return}
      if(code==='Backspace'&&!mods){
        const end=field.selectionEnd??field.value.length,start=field.selectionStart??end;
        const prefix=field.value.slice(0,start);
        const index=start!==end?start:Math.max(0,start-(Array.from(prefix).pop()?.length||0));
        field.setRangeText('',index,end,'end');update();return;
      }
      options.notice?.('请先输入整段文字或清空草稿');return;
    }
    if(!draft)drain();
    if(!draft||!field.value)keyboard.key(code,mods);
  }
  function toggle(){
    if(!enabled||!options.allowDraft||composing||sending)return;
    if(draft&&value()){options.notice?.('请先输入整段文字或清空草稿');return}
    if(!draft)drain();
    draft=!draft;write();
  }
  field.oncompositionstart=()=>{if(enabled){composing=true;clearTimeout(finalizer);finalizer=0;update()}};
  field.oncompositionend=e=>{
    if(!enabled)return;
    composing=false;
    if(!draft){
      // WebKit may emit the last input event after compositionend.
      if(!value()&&e.data)field.value=marker+e.data;
      clearTimeout(finalizer);finalizer=setTimeout(drain,0);
    }
    update();
  };
  const special=type=>({insertParagraph:'Enter',insertLineBreak:'Enter',
    deleteContentBackward:'Backspace',deleteContentForward:'Delete'})[type];
  function guard(code){
    swallow=code;clearTimeout(guardTimer);guardTimer=setTimeout(()=>swallow='',0);
  }
  field.onkeydown=e=>{
    if(!enabled||composing||e.isComposing||e.key==='Process'||e.key==='Dead')return;
    if(['Shift','Control','Meta','Alt','CapsLock','Unidentified'].includes(e.key))return;
    if(draft&&e.key!=='Enter')return;
    if(!e.metaKey&&!e.altKey&&!e.ctrlKey&&Array.from(e.key).length===1)return;
    if(e.key==='Escape'&&options.allowFullscreenExit?.())return;
    const code=e.code||e.key;
    if(!code)return;
    e.preventDefault();guard(code);
    shortcut(code,(e.shiftKey?1:0)|(e.ctrlKey?2:0)|(e.altKey?4:0)|(e.metaKey?8:0));
  };
  field.onbeforeinput=e=>{
    if(!enabled||composing||e.isComposing)return;
    if(sending){if(e.cancelable)e.preventDefault();return}
    const code=special(e.inputType);
    if(!code||(draft&&code!=='Enter'))return;
    if(e.cancelable===false)return;
    e.preventDefault();
    if(swallow!==code)shortcut(code);
    guard(code);
  };
  field.oninput=e=>{
    if(!enabled||composing||e.isComposing||sending)return;
    if(draft){update();return}
    if(finalizer)return;
    const code=special(e.inputType);
    if(code){write();if(swallow!==code)shortcut(code);return}
    drain();
  };
  field.onpaste=e=>{
    if(!enabled||draft||composing||!e.clipboardData)return;
    const text=e.clipboardData.getData('text/plain');
    if(!text)return;
    e.preventDefault();write(text);drain();
  };
  // A loss of window focus may complete a native IME composition on blur.
  // Keep that text local. Never commit it automatically to a restored window.
  function hold(){
    if(!enabled||draft)return;
    clearTimeout(finalizer);finalizer=0;
    const text=value();draft=true;write(text);
  }
  return {open,reset,hold,toggle,commit,shortcut,get busy(){return composing||sending},get unsent(){return enabled&&!!value()}};
}
if(typeof module!=='undefined')module.exports={createKeyboard,bindTyping};
