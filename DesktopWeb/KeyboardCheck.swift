import AppKit
import Carbon.HIToolbox

// Local-only diagnostic, launched from the idle Mac dashboard. No network route,
// clipboard access, global keystrokes or input into other applications.
final class KeyboardCheck {
    private let panel = NSWindow(contentRect:NSRect(x:0,y:0,width:342,height:142),
                                styleMask:[.titled,.closable],backing:.buffered,defer:false)
    private let editor = NSTextView(frame:NSRect(x:0,y:0,width:314,height:84))
    private let tests:[(String,Message,String)] = [
        ("中英文",["op":"text","value":"Hi中文"],"Hi中文"),
        ("回车",["op":"key","code":"Enter"],"Hi中文\n"),
        ("输入",["op":"text","value":"12"],"Hi中文\n12"),
        ("左方向键",["op":"key","code":"ArrowLeft"],"Hi中文\n12"),
        ("退格",["op":"key","code":"Backspace"],"Hi中文\n2"),
        ("全选",["op":"key","code":"KeyA","mods":8],"Hi中文\n2")
    ]
    // A small click-through highlight reproduces the extra Quartz rectangle using
    // only the two windows in our own self-test. It never accepts focus or events.
    private var highlight:NSPanel?
    private var finish:((String)->Void)?
    func run(_ done:@escaping (String)->Void) {
        guard finish==nil else {return}
        finish=done
        panel.title="PocketMac 键盘自检"
        panel.isReleasedWhenClosed=false
        let label=NSTextField(labelWithString:"仅在此文本框测试，中途切换窗口将停止。")
        label.frame=NSRect(x:14,y:104,width:314,height:24)
        panel.contentView?.addSubview(label)
        editor.isRichText=false
        editor.isAutomaticTextReplacementEnabled=false
        editor.isAutomaticSpellingCorrectionEnabled=false
        editor.font = .systemFont(ofSize:16)
        // Use a document window with a viewport, as in TextEdit. A stand-alone
        // panel may expose the dashboard as AXFocusedWindow instead.
        let scroll=NSScrollView(frame:NSRect(x:14,y:14,width:314,height:84))
        scroll.documentView=editor
        panel.contentView?.addSubview(scroll)
        panel.center()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(editor)
        // Wait briefly for AppKit activation only before the first event.
        // Never refocus the app or retry a keystroke after a focus loss.
        awaitEditor(until:ProcessInfo.processInfo.systemUptime+1.5)
    }
    private func awaitEditor(until limit:TimeInterval) {
        guard panel.isVisible else {stop("已取消自检");return}
        if NSApp.isActive && panel.isKeyWindow && panel.firstResponder === editor {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.12){self.step(0)}
        } else if ProcessInfo.processInfo.systemUptime<limit {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.08){self.awaitEditor(until:limit)}
        } else {stop("测试框未取得焦点，请解锁并在前台重试")}
    }
    private func stop(_ result:String) {
        highlight?.orderOut(nil);highlight=nil
        panel.orderOut(nil)
        panel.level = .normal
        finish?(result);finish=nil
    }
    // Verify actual system hit testing against our own temporary editor. Do not
    // click, change any other window or read the text of the element at the point.
    private func showHighlight() {
        // A key window can still be covered by a different normal-level
        // document. Float only the temporary self-check, after all key events.
        guard editorFocused else {stop("键盘通过，窗口焦点已切换");return}
        panel.level = .floating
        let rect=NSRect(x:panel.frame.midX-22,y:panel.frame.midY-14,width:44,height:28)
        let layer=NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        layer.isReleasedWhenClosed=false;layer.isOpaque=false
        layer.ignoresMouseEvents=true;layer.hasShadow=false;layer.level = .floating
        layer.backgroundColor=NSColor.systemBlue.withAlphaComponent(0.18)
        layer.setAccessibilityElement(false)
        highlight=layer
        layer.orderFront(nil)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.16){self.checkHit()}
    }
    private var editorFocused:Bool {
        NSApp.isActive && panel.isVisible && panel.isKeyWindow &&
            NSApp.keyWindow === panel && panel.firstResponder === editor
    }
    private func checkHit() {
        guard editorFocused else {stop("键盘通过，窗口焦点已切换");return}
        let id=CGWindowID(panel.windowNumber)
        let pid=ProcessInfo.processInfo.processIdentifier
        let order=VisibleWindow.ordered()
        guard let window=order.first(where:{$0.pid==pid && $0.id==id}) else {
            stop("键盘通过，未取得自检窗口位置");return
        }
        let center=CGPoint(x:window.frame.midX,y:window.frame.midY)
        let receiver=VisibleWindow.receiver(at:center)
        let key=NSApp.keyWindow.flatMap{CGWindowID(exactly:$0.windowNumber)}
        let hit=window.localEditorHit(key:key,windows:order,point:center,receiver:receiver)
        guard hit == .allowed else {
            let reason:String
            switch hit {
            case .covered: reason=receiver==nil ? "系统未返回点击目标":"自检位置被其他窗口遮挡"
            case .sibling: reason="同位置有多个窗口"
            default: reason="窗口位置或焦点已变化"
            }
            stop("键盘通过，"+reason);return
        }
        // The editor and a non-editable label are in the same real panel.
        let label=CGPoint(x:window.frame.midX,y:window.frame.maxY-114)
        DispatchQueue.global(qos:.userInitiated).async {
            let editorMatch=WindowFocus.editable(at:center,pid:pid)
            let labelMatch=WindowFocus.editable(at:label,pid:pid)
            let result=WindowReader.snapshot(window,kind:"TextEdit")
            let visible=result.rows.joined()
            let readOK=visible.contains("Hi中文") && visible.contains("2")
            DispatchQueue.main.async {
                guard self.editorFocused else {self.stop("键盘通过，窗口焦点已切换");return}
                guard editorMatch && !labelMatch else {self.stop("键盘和点击通过，输入框未确认");return}
                let reason=result.reason.isEmpty ? "读取结果不完整":result.reason
                self.stop(readOK ? "键鼠、输入框和可见文字读取通过" : "键鼠和输入框通过。自检窗口"+reason)
            }
        }
    }
    private func step(_ i:Int) {
        guard panel.isVisible,panel.isKeyWindow,panel.firstResponder === editor,NSApp.isActive else {
            stop("焦点已切换，自检中止");return
        }
        guard !IsSecureEventInputEnabled() else {stop("安全输入中，无法自检");return}
        if i>0 {
            let last=tests[i-1]
            if editor.string != last.2 || (i==tests.count && editor.selectedRange().length != editor.string.utf16.count) {
                stop("未通过："+last.0);return
            }
        }
        if i==tests.count {showHighlight();return}
        guard let command=KeyboardCommand(tests[i].1),command.post(to:ProcessInfo.processInfo.processIdentifier)
        else { stop("无法生成键盘事件");return }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.17){self.step(i+1)}
    }
}

// An explicitly paired keyboard trial uses a real AppKit text view, never a global event.
// Only the Mac can open the panel. No screen, clipboard, app or document is shared.
final class WebKeyboardCheck:NSObject,NSWindowDelegate {
    let panel=NSPanel(contentRect:NSRect(x:0,y:0,width:410,height:208),
                      styleMask:[.titled,.closable],backing:.buffered,defer:false)
    private let editor=NSTextView(frame:NSRect(x:18,y:50,width:374,height:108))
    private let status=NSTextField(labelWithString:"正在等待网页输入")
    private var closed:(()->Void)?
    private var busy=false
    private var count=0
    func start(_ onClose:@escaping ()->Void) {
        closed=onClose;panel.delegate=self
        panel.title="PocketMac · 网页键盘测试"
        panel.isReleasedWhenClosed=false
        let label=NSTextField(labelWithString:"在网页输入文字，结果显示在下方。关闭此窗口结束测试。")
        label.frame=NSRect(x:18,y:168,width:380,height:24)
        status.frame=NSRect(x:18,y:12,width:380,height:24)
        status.textColor = .secondaryLabelColor
        editor.font = .systemFont(ofSize:22)
        editor.isRichText=false;editor.isAutomaticTextReplacementEnabled=false
        editor.isAutomaticSpellingCorrectionEnabled=false
        editor.textContainerInset=NSSize(width:8,height:8)
        panel.contentView?.addSubview(label)
        panel.contentView?.addSubview(editor)
        panel.contentView?.addSubview(status)
        panel.center();NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(editor)
    }
    func close(){
        closed=nil;panel.delegate=nil;panel.orderOut(nil)
    }
    func windowWillClose(_ notification:Notification) {closed?()}
    func deliver(_ packet:Message,done:@escaping(String?,String)->Void){
        guard !busy,panel.isVisible,panel.firstResponder===editor,!IsSecureEventInputEnabled() else {
            done("请重新点选 Mac 上的键盘测试框","");return
        }
        let code=packet["code"] as? String ?? ""
        let mask=packet["mods"] as? Int ?? 0
        let letter=code.count==4 && code.hasPrefix("Key")
        let digit=code.count==6 && code.hasPrefix("Digit")
        guard (mask==0 || mask==1),
              packet["op"] as? String=="text" || letter || digit ||
                ["Enter","Space","Backspace","ArrowLeft","ArrowRight","ArrowDown","ArrowUp","Delete"].contains(code),
              let command=KeyboardCommand(packet) else {done("测试框仅接受文字、回车和编辑键","");return}
        guard NSApp.isActive,panel.isKeyWindow else {done("请将 Mac 测试窗口切到前台","");return}
        let before=editor.string,selection=editor.selectedRange()
        guard command.post(to:ProcessInfo.processInfo.processIdentifier) else {done("测试按键未发出","");return}
        busy=true
        DispatchQueue.main.asyncAfter(deadline:.now()+0.11){[weak self] in
            guard let self else {return}
            self.busy=false
            guard self.panel.isVisible,self.panel.firstResponder===self.editor else {done("测试框已关闭","");return}
            let text=self.editor.string
            guard before != text || selection != self.editor.selectedRange() else {done("测试框未检测到改变","");return}
            self.count+=1
            let lines=text.filter{$0=="\n"}.count
            let report="已验证 \(self.count) 次输入 · \(text.count-lines) 个字符 · \(lines) 个换行"
            self.status.stringValue=report
            done(nil,report)
        }
    }
}
