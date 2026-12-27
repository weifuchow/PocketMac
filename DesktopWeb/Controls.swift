import AppKit
import Carbon.HIToolbox

// Input is opt-in on the Mac for the current, user-selected display only.
final class DesktopInput {
    private var held:CGMouseButton?
    private var point = CGPoint.zero
    private var clicks:Int64 = 1
    private(set) var bounds:CGRect = .zero
    private(set) var display:CGDirectDisplayID?
    var valid:Bool {
        guard let display, CGDisplayIsActive(display) != 0 else { return false }
        return CGDisplayBounds(display).equalTo(bounds)
    }
    var cursor:[String:Double]? {
        guard valid, let p = CGEvent(source:nil)?.location, bounds.contains(p) else {return nil}
        return ["x":(p.x-bounds.minX)/bounds.width,"y":(p.y-bounds.minY)/bounds.height]
    }
    func select(_ id:CGDirectDisplayID?) {
        release();display = id; bounds = id.map(CGDisplayBounds) ?? .zero
    }
    func release() {
        if let button = held { mouse(button == .right ? .rightMouseUp : .leftMouseUp,button:button) }
        held = nil;clicks = 1
    }
    @discardableResult
    private func mouse(_ type:CGEventType,button:CGMouseButton,flags:CGEventFlags=[])->Bool {
        guard let e = CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:point,mouseButton:button) else {return false}
        e.flags = flags
        e.setIntegerValueField(.mouseEventClickState,value:clicks)
        e.post(tap:.cghidEventTap)
        return true
    }
    // No click count, button transition, drag, keyboard modifier or AX action.
    static func hoverEvent(at point:CGPoint)->CGEvent? {
        let event=CGEvent(mouseEventSource:nil,mouseType:.mouseMoved,mouseCursorPosition:point,mouseButton:.left)
        event?.flags=[]
        return event
    }
    private func idle(at target:CGPoint)->Bool {
        held==nil && valid && bounds.contains(target) && CGPreflightPostEventAccess() &&
        !IsSecureEventInputEnabled() &&
        !CGEventSource.buttonState(.combinedSessionState,button:.left) &&
        !CGEventSource.buttonState(.combinedSessionState,button:.right) &&
        !CGEventSource.buttonState(.combinedSessionState,button:.center)
    }
    static func singleClick(at point:CGPoint)->[CGEvent]? {
        guard let down=CGEvent(mouseEventSource:nil,mouseType:.leftMouseDown,mouseCursorPosition:point,mouseButton:.left),
              let up=CGEvent(mouseEventSource:nil,mouseType:.leftMouseUp,mouseCursorPosition:point,mouseButton:.left)
        else {return nil}
        for event in [down,up] {
            event.flags=[]
            event.setIntegerValueField(.mouseEventClickState,value:1)
        }
        return [down,up]
    }
    func clickTitle(at target:CGPoint)->Bool {
        guard idle(at:target),let pair=Self.singleClick(at:target) else {return false}
        point=target
        for event in pair {event.post(tap:.cghidEventTap)}
        return true
    }
    func hover(at target:CGPoint)->Bool {
        guard idle(at:target),let event=Self.hoverEvent(at:target) else {return false}
        point=target
        event.post(tap:.cghidEventTap)
        return true
    }
    // Limit typing to the selected display even if an app cannot expose a focused AX window.
    private func windowAllowed(_ app:AXUIElement,pid:pid_t)->Bool {
        if let win = Self.element(app,kAXFocusedWindowAttribute) {
            AXUIElementSetMessagingTimeout(win,0.12)
            var pos:CFTypeRef?,size:CFTypeRef?,p=CGPoint.zero,s=CGSize.zero
            if AXUIElementCopyAttributeValue(win,kAXPositionAttribute as CFString,&pos) == .success,
               AXUIElementCopyAttributeValue(win,kAXSizeAttribute as CFString,&size) == .success,
               let pos,let size,CFGetTypeID(pos)==AXValueGetTypeID(),CFGetTypeID(size)==AXValueGetTypeID(),
               AXValueGetValue(pos as! AXValue,.cgPoint,&p),AXValueGetValue(size as! AXValue,.cgSize,&s),
               s.width>0,s.height>0 {
                return bounds.contains(CGPoint(x:p.x+s.width/2,y:p.y+s.height/2))
            }
        }
        // With no AX geometry, require a single, unambiguous visible window on this display.
        guard let windows=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID)
                as? [[String:Any]] else {return false}
        let owned=windows.filter {
            ($0[kCGWindowOwnerPID as String] as? Int32)==pid && ($0[kCGWindowLayer as String] as? Int)==0
        }
        guard owned.count==1,let rect=owned.first?[kCGWindowBounds as String] as? NSDictionary,
              let frame=CGRect(dictionaryRepresentation:rect),!frame.isEmpty else {return false}
        return bounds.contains(CGPoint(x:frame.midX,y:frame.midY))
    }
    private static func element(_ ax:AXUIElement,_ name:String)->AXUIElement? {
        var value:CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax,name as CFString,&value) == .success,
              let value,CFGetTypeID(value)==AXUIElementGetTypeID() else {return nil}
        return (value as! AXUIElement)
    }
    private static func attribute(_ ax:AXUIElement,_ name:String)->String? {
        var value:CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax,name as CFString,&value) == .success else {return nil}
        return value as? String
    }
    func type(_ packet:Message, expectedPID:pid_t?=nil)->String? {
        guard valid,CGPreflightPostEventAccess(),AXIsProcessTrusted() else {return "请检查 Mac 的辅助功能授权和共享屏幕"}
        guard !IsSecureEventInputEnabled() else {return "Mac 正在使用安全输入，请退出安全输入框"}
        guard let app=NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              app.bundleIdentifier != "com.apple.loginwindow" else {return "先在远程画面点选目标应用的输入框"}
        let pid=app.processIdentifier
        if let expectedPID,pid != expectedPID {return "应用已切换，请等待窗口恢复"}
        let ax=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(ax,0.12)
        guard windowAllowed(ax,pid:pid) else {return "无法确认输入窗口，请点选共享屏幕内的目标窗口"}
        guard let command=KeyboardCommand(packet) else {return "此按键不支持，或文字超过 512 个字符"}
        let field=Self.element(ax,kAXFocusedUIElementAttribute)
        if let field {
            AXUIElementSetMessagingTimeout(field,0.12)
            if Self.attribute(field,kAXSubroleAttribute)==kAXSecureTextFieldSubrole {return "密码框不接受远程输入"}
        }
        func stillFocused()->Bool {
            valid && !IsSecureEventInputEnabled() && NSWorkspace.shared.frontmostApplication?.processIdentifier==pid
        }
        // Only an explicit, confirmed one-shot paste may overwrite the Mac clipboard.
        if packet["paste"] as? Bool==true,let text=command.text {
            guard stillFocused(),let paste=KeyboardCommand(["op":"key","code":"KeyV","mods":8]) else {
                return "焦点已切换，请重新选择目标"
            }
            let board=NSPasteboard.general
            board.clearContents()
            guard board.setString(text,forType:.string),stillFocused(),paste.post(to:pid) else {
                return "粘贴未完成，请先核对 Mac 剪贴板和焦点"
            }
            return nil
        }
        // An AX write can return success without a rich text editor processing the
        // edit. Use the ordinary keyboard path for key strokes and Unicode input.
        // Do not post to the application if focus moved during validation.
        guard stillFocused(),let events=command.events() else {return "焦点已改变，请重新点选输入框"}
        for (index,event) in events.enumerated() {
            if index.isMultiple(of:2) && !stillFocused() {return "焦点已切换，请核对已输入的内容"}
            event.post(tap:.cghidEventTap)
        }
        return nil
    }
    @discardableResult
    func handle(_ packet:Message)->Bool {
        guard valid, CGPreflightPostEventAccess(),let op = packet["op"] as? String else {return false}
        if op == "release" { release(); return false }
        let flags = KeyboardCommand.modifiers(packet)
        guard let x=packet["x"] as? Double,let y=packet["y"] as? Double,
              (0...1).contains(x),(0...1).contains(y) else {return false}
        point = CGPoint(x:bounds.minX+min(x*bounds.width,bounds.width-1),
                        y:bounds.minY+min(y*bounds.height,bounds.height-1))
        switch op {
        case "move":
            let type:CGEventType = held == .left ? .leftMouseDragged : held == .right ? .rightMouseDragged : .mouseMoved
            return mouse(type,button:held ?? .left,flags:flags)
        case "down":
            guard held == nil else {return false}
            let button:CGMouseButton = (packet["button"] as? Int)==2 ? .right : .left
            clicks = (packet["count"] as? Int)==2 ? 2 : 1
            guard mouse(button == .right ? .rightMouseDown : .leftMouseDown,button:button,flags:flags) else {return false}
            held=button
            return true
        case "up":release()
        case "wheel":
            func delta(_ name:String)->Int32 { Int32(-max(-1400,min(1400,packet[name] as? Int ?? 0))) }
            guard let event = CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:2,wheel1:delta("dy"),wheel2:delta("dx"),wheel3:0) else {return false}
            event.location = point; event.flags = flags;event.post(tap:.cghidEventTap)
            return true
        default:break
        }
        return false
    }
}


// macOS virtual keys and Unicode text are separate operations. Return is always a key.
struct KeyboardCommand {
    private static let codes:[String:CGKeyCode] = [
        "KeyA":0,"KeyS":1,"KeyD":2,"KeyF":3,"KeyH":4,"KeyG":5,"KeyZ":6,"KeyX":7,"KeyC":8,"KeyV":9,
        "KeyB":11,"KeyQ":12,"KeyW":13,"KeyE":14,"KeyR":15,"KeyY":16,"KeyT":17,"Digit1":18,"Digit2":19,
        "Digit3":20,"Digit4":21,"Digit6":22,"Digit5":23,"Equal":24,"Digit9":25,"Digit7":26,"Minus":27,
        "Digit8":28,"Digit0":29,"BracketRight":30,"KeyO":31,"KeyU":32,"BracketLeft":33,"KeyI":34,
        "KeyP":35,"Enter":36,"KeyL":37,"KeyJ":38,"Quote":39,"KeyK":40,"Semicolon":41,"Backslash":42,
        "Comma":43,"Slash":44,"KeyN":45,"KeyM":46,"Period":47,"Tab":48,"Space":49,"Backquote":50,
        "Backspace":51,"Escape":53,"NumpadEnter":76,"Home":115,"PageUp":116,"Delete":117,"End":119,
        "PageDown":121,"ArrowLeft":123,"ArrowRight":124,"ArrowDown":125,"ArrowUp":126]
    static func modifiers(_ packet:Message)->CGEventFlags {
        var flags = CGEventFlags()
        let mask = packet["mods"] as? Int ?? 0
        if mask & 1 != 0 { flags.insert(.maskShift) }
        if mask & 2 != 0 { flags.insert(.maskControl) }
        if mask & 4 != 0 { flags.insert(.maskAlternate) }
        if mask & 8 != 0 { flags.insert(.maskCommand) }
        return flags
    }
    let text:String?
    let strokes:[(CGKeyCode,CGEventFlags,String?)]
    init?(_ packet:Message) {
        if packet["op"] as? String=="key",let code=packet["code"] as? String,let key=Self.codes[code] {
            text=nil;strokes=[(key,Self.modifiers(packet),nil)];return
        }
        guard packet["op"] as? String=="text",let value=packet["value"] as? String,
              !value.isEmpty,value.utf16.count<=512,!value.contains("\0") else {return nil}
        text=value
        var chunks=[String](),part=""
        for char in value {
            let piece=String(char)
            guard piece.utf16.count<=20 else {return nil}
            if part.utf16.count+piece.utf16.count>20 {chunks.append(part);part=""}
            part+=piece
        }
        if !part.isEmpty {chunks.append(part)}
        strokes=chunks.map{(CGKeyCode(0),CGEventFlags(),$0)}
    }
    func events()->[CGEvent]? {
        var result=[CGEvent]()
        for (code,flags,chunk) in strokes {
            for down in [true,false] {
                guard let e=CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down) else {return nil}
                e.flags=flags
                if let chunk {
                    let units=Array(chunk.utf16)
                    units.withUnsafeBufferPointer {e.keyboardSetUnicodeString(stringLength:$0.count,unicodeString:$0.baseAddress!)}
                }
                result.append(e)
            }
        }
        return result
    }
    func post(to pid:pid_t)->Bool {
        guard let list=events() else {return false}
        for event in list {event.postToPid(pid)}
        return true
    }
}
