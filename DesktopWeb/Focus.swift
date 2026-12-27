import AppKit
import Carbon.HIToolbox

// Quartz and Accessibility both use global points with a top-left origin.
// Keep window identity and z-order local. Only send display-relative geometry.
struct VisibleWindow {
    let pid: pid_t
    let id: CGWindowID
    let frame: CGRect
    let layer: Int
    func matches(_ other: Self) -> Bool { pid == other.pid && id == other.id }
    private var documentSized:Bool { layer == 0 && frame.width >= 100 && frame.height >= 64 }
    // App activation is a fallback when AX cannot identify a unique window.
    // Count all displays but exclude tiny helpers that cannot appear as cards.
    // This does not relax the front-window or per-point checks for actual input.
    func onlyDocument(in order:[Self])->Bool {
        guard documentSized,order.contains(where:{matches($0)}) else {return false}
        return !order.contains(where:{$0.pid==pid && $0.id != id && $0.documentSized})
    }
    func available(on display: CGRect) -> Bool {
        documentSized &&
        display.contains(CGPoint(x: frame.midX, y: frame.midY)) &&
        pid > 0 && pid != ProcessInfo.processInfo.processIdentifier
    }
    func region(on display: CGRect) -> [String:Double] {
        let r = frame.intersection(display)
        guard !r.isEmpty else { return [:] }
        return ["x": (r.minX-display.minX)/display.width, "y": (r.minY-display.minY)/display.height,
                "w": r.width/display.width, "h": r.height/display.height]
    }
    static func ordered() -> [VisibleWindow] {
        let records = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID)
            as? [[String:Any]] ?? []
        return records.compactMap { item in
            guard let pid = item[kCGWindowOwnerPID as String] as? pid_t,
                  let id = item[kCGWindowNumber as String] as? CGWindowID,
                  let layer = item[kCGWindowLayer as String] as? Int, layer >= 0,
                  (item[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let attrs = item[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation:attrs), !frame.isEmpty else {return nil}
            return VisibleWindow(pid:pid, id:id, frame:frame, layer:layer)
        }
    }
    // Apply a bundle's card policy before the global limit. Preserve z-order
    // for equally sized candidates. Grouping never authorizes a click.
    static func cards(_ windows:[Self],on display:CGRect,rule:RenderRule)->[Self] {
        let eligible=windows.filter { $0.available(on:display) &&
            $0.frame.width>=CGFloat(rule.minCardWidth) && $0.frame.height>=CGFloat(rule.minCardHeight) }
        guard rule.windowMode == .main else {return eligible}
        guard let largest=eligible.max(by:{$0.frame.width*$0.frame.height < $1.frame.width*$1.frame.height}) else {return []}
        return [largest]
    }
    // Two Quartz surfaces may cover the exact same rectangle. Use the positive
    // OS hit only for the initial binding. Never forward input to a sibling.
    func primarySurface(in order:[Self],hit:CGWindowID?)->Self {
        guard let hit,let actual=order.first(where:{$0.id==hit && $0.pid==pid &&
                $0.layer==0 && $0.frame==frame}) else {return self}
        return actual
    }
    enum Hit: String { case allowed, background, missing, moved, outside, covered, stale, sibling }

    // AppKit answers the mouse-down question. A Quartz rectangle alone also
    // matches clear portions of windows, mouse-transparent panels and overlays.
    static func cocoaPoint(_ point:CGPoint, primaryHeight:CGFloat) -> CGPoint {
        CGPoint(x:point.x,y:primaryHeight-point.y)
    }
    static func receiver(at point:CGPoint) -> CGWindowID? {
        let screenPoint=cocoaPoint(point,primaryHeight:CGDisplayBounds(CGMainDisplayID()).height)
        let number=NSWindow.windowNumber(at:screenPoint,belowWindowWithWindowNumber:0)
        return number>0 ? CGWindowID(exactly:number) : nil
    }

    func target(front:pid_t?, windows:[Self], point:CGPoint?=nil, receiver:CGWindowID?=nil,
                confirms: (CGPoint?) -> Bool = { _ in false }) -> Hit {
        guard let current=windows.first(where:matches) else {return .missing}
        guard current.frame == frame else {return .moved}
        guard front == pid else {return .background}
        if let point,!frame.contains(point) {return .outside}
        if let top=windows.first(where:{$0.layer==0 && $0.pid==pid}), !matches(top) {
            // Do not confuse two documents that occupy exactly the same frame.
            guard top.frame != frame,confirms(nil) else {return .sibling}
        }
        if let point {
            // A positive OS hit outranks both bounding boxes and AX (which
            // can return the editor beneath a real non-activating panel).
            if let receiver {return receiver == id ? .allowed : .covered}
            guard let hit=windows.first(where:{$0.frame.contains(point)}) else {return .outside}
            if !matches(hit) {
                if hit.pid == pid && hit.layer==0 && hit.frame == frame {return .covered}
                guard confirms(point) else {return .covered}
            }
        }
        return .allowed
    }
    // Local diagnostics only. A non-key helper can precede the key editor in
    // Quartz order. AppKit can identify our own key window directly, but we
    // still require an exact OS hit. Never use this for remote input.
    func localEditorHit(key:CGWindowID?, windows:[Self], point:CGPoint, receiver:CGWindowID?) -> Hit {
        let owner=ProcessInfo.processInfo.processIdentifier
        guard pid==owner,key==id else {return .background}
        guard receiver==id else {return .covered}
        return target(front:owner,windows:windows,point:point,receiver:receiver){ probe in probe==nil }
    }
    func permits(front:pid_t?,windows:[Self],point:CGPoint?=nil)->Bool {
        target(front:front,windows:windows,point:point) == .allowed
    }

}

// A picker can be a separate NSPanel extending beyond its parent. Bind only
// a new, unambiguous panel anchored at a recent, accepted launcher tap.
// Geometry locates a candidate for display. It does NOT authorize an event.
struct PickerAnchor {
    let parent:VisibleWindow
    let point:CGPoint
    let before:Set<CGWindowID>
    let deadline:TimeInterval
    func candidate(in windows:[VisibleWindow],display:CGRect,at time:TimeInterval,
                   current:VisibleWindow?) -> VisibleWindow? {
        guard current != nil || time <= deadline, parent.frame.contains(point),
              point.y >= parent.frame.midY,
              let idx=windows.firstIndex(where:parent.matches),
              windows[idx].frame == parent.frame else {return nil}
        let options=windows.prefix(idx).filter { w in
            let f=w.frame,overlap=parent.frame.intersection(f)
            return w.pid==parent.pid && !before.contains(w.id) &&
                (current == nil || current?.matches(w)==true) &&
                w.layer>=0 && w.layer<=25 && display.contains(f) && f != parent.frame &&
                (210...700).contains(f.width) && (155...700).contains(f.height) &&
                f.minX-24<=point.x && point.x<=f.maxX+24 &&
                min(abs(f.maxY-point.y),abs(f.minY-point.y))<=75 &&
                !overlap.isEmpty && overlap.width*overlap.height>=f.width*f.height*0.25
        }
        guard options.count==1,let panel=options.first,
              !windows.prefix(idx).contains(where:{
                  $0.pid==parent.pid && $0.layer==0 && !$0.matches(panel)
              }) else {return nil}
        return panel
    }
    func check(_ panel:VisibleWindow,front:pid_t?,order:[VisibleWindow],point:CGPoint,
               receiver:CGWindowID?) -> VisibleWindow.Hit {
        guard front==parent.pid,panel.pid==parent.pid else {return .background}
        guard let i=order.firstIndex(where:panel.matches),let j=order.firstIndex(where:parent.matches),i<j,
              order[i].frame==panel.frame,order[i].layer==panel.layer,
              order[j].frame==parent.frame else {return .stale}
        guard panel.frame.contains(point) else {return .outside}
        guard receiver==panel.id,!order.prefix(j).contains(where:{
            $0.pid==parent.pid && $0.layer==0 && !$0.matches(panel)
        }) else {return .covered}
        return .allowed
    }
}

func axValue(_ el:AXUIElement, _ key:String) -> CFTypeRef? {
    var value:CFTypeRef?
    guard AXUIElementCopyAttributeValue(el,key as CFString,&value) == .success else {return nil}
    return value
}
func axRect(_ el:AXUIElement) -> CGRect? {
    var p=CGPoint.zero, s=CGSize.zero
    guard let pos=axValue(el,kAXPositionAttribute), let size=axValue(el,kAXSizeAttribute),
          CFGetTypeID(pos)==AXValueGetTypeID(), CFGetTypeID(size)==AXValueGetTypeID(),
          AXValueGetValue(pos as! AXValue,.cgPoint,&p), AXValueGetValue(size as! AXValue,.cgSize,&s),
          s.width>0, s.height>0 else {return nil}
    return CGRect(origin:p,size:s)
}

final class WindowFocus {
    private struct Choice {
        var window:VisibleWindow
        let name:String
        let app:NSRunningApplication
        let token:String
        let main:Bool
    }
    private struct Resized {
        let element:AXUIElement
        let original:CGSize
        let actual:CGSize
    }
    private var resized:Resized?
    private var pickerAnchor:PickerAnchor?
    private var picker:VisibleWindow?
    private func forgetPicker(){pickerAnchor=nil;picker=nil}
    // Called immediately before dispatch, after normal window validation.
    func watchPicker(_ packet:Message,on display:CGRect) {
        guard picker==nil,let c=selected,ready,phoneRatio != nil,
              c.app.bundleIdentifier=="com.tencent.xinWeChat",
              packet["button"] as? Int==0,packet["count"] as? Int==1,
              let x=packet["x"] as? Double,let y=packet["y"] as? Double,
              let point=Self.displayPoint(x:x,y:y,in:display) else {return}
        let existing=VisibleWindow.ordered().filter{$0.pid==c.window.pid}.map{$0.id}
        pickerAnchor=PickerAnchor(parent:c.window,point:point,before:Set(existing),deadline:now+1.6)
    }
    func cancelPickerWatch(){if picker==nil {pickerAnchor=nil}}
    private var profiles=WindowProfiles.defaults
    var render:RenderRule {profiles.render(for:selected?.app.bundleIdentifier)}
    func captureRegion(on display:CGRect)->CGRect? {
        guard let window=selected?.window else {return nil}
        return RenderRule.region(window:window.frame,popup:ready ? picker?.frame:nil,display:display)
    }
    func applyProfiles(_ next:WindowProfiles)->Bool {
        defer {profiles=next}
        guard let c=selected else {
            // Keyboard defaults also apply when viewing the entire desktop.
            guard profiles.base.layout != next.base.layout || profiles.base.compactWidth != next.base.compactWidth else {return false}
            version+=1
            return true
        }
        let bundle=c.app.bundleIdentifier
        let railChanged=ChatApp(bundleID:bundle).map{profiles[$0] != next[$0]} ?? false
        guard railChanged || render != next.render(for:bundle) else {return false}
        if railChanged {railCheck=nil;railWidth=nil}
        if !next.render(for:bundle).autoFit {pendingFit=false}
        version+=1
        return true
    }
    private var sidebar=false
    private var railWidth:CGFloat?
    private var railCheck:(scope:Int,at:TimeInterval)?
    private func resetRail(){
        sidebar=false;railWidth=nil;railCheck=nil
    }
    private var phoneRatio:Double?
    var dedicatedScreen=false
    private var pendingFit=false
    private var fittingUntil:TimeInterval=0
    private var iconCache=[pid_t:String]()
    private func icon(_ app:NSRunningApplication) -> String? {
        if let data=iconCache[app.processIdentifier] {return data}
        guard let source=app.icon,let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:56,pixelsHigh:56,
              bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
              let ctx=NSGraphicsContext(bitmapImageRep:bitmap) else {return nil}
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current=ctx
        ctx.imageInterpolation = .high
        source.draw(in:NSRect(x:0,y:0,width:56,height:56))
        NSGraphicsContext.restoreGraphicsState()
        guard let bytes=bitmap.representation(using:.png,properties:[:]),bytes.count<16000 else {return nil}
        let value=bytes.base64EncodedString()
        if iconCache.count>=48 {iconCache.removeAll()}
        iconCache[app.processIdentifier]=value
        return value
    }
    private var choices=[Choice]()
    private var selected:Choice?
    private var bindingMain=false
    private var status=VisibleWindow.Hit.missing
    private var ready:Bool { status == .allowed }
    private var pinned:AXUIElement?
    private var lastRaise:TimeInterval = -1
    private var now:TimeInterval {ProcessInfo.processInfo.systemUptime}
    private(set) var version=0
    var engaged:Bool {selected != nil}
    var name:String? {selected?.name}
    var targetPID:pid_t? {selected?.window.pid}
    private var front:pid_t? {NSWorkspace.shared.frontmostApplication?.processIdentifier}
    static func axElement(_ parent:AXUIElement,_ key:String)->AXUIElement? {
        guard let value=axValue(parent,key),CFGetTypeID(value)==AXUIElementGetTypeID() else {return nil}
        let element=value as! AXUIElement
        AXUIElementSetMessagingTimeout(element,0.055)
        return element
    }
    static func focused(_ w:VisibleWindow) -> AXUIElement? {
        let app=AXUIElementCreateApplication(w.pid)
        AXUIElementSetMessagingTimeout(app,0.06)
        guard let win=axElement(app,kAXFocusedWindowAttribute),
              let frame=axRect(win),sameFrame(frame,w.frame) else {return nil}
        return win
    }
    // Confirm the actual hit window, not just the process. Avoid querying any field
    // contents. The visible overlay must not own the hit, even within the same app.
    static func confirms(_ w:VisibleWindow, point:CGPoint?, pinned:AXUIElement?) -> Bool {
        guard let win=focused(w),pinned.map({CFEqual($0,win)}) ?? true else {return false}
        guard let point else {return true}
        let system=AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.055)
        var item:AXUIElement?,pid:pid_t=0
        guard AXUIElementCopyElementAtPosition(system,Float(point.x),Float(point.y),&item) == .success,
              let item else {return false}
        AXUIElementSetMessagingTimeout(item,0.055)
        if CFEqual(item,win) {return true}
        guard let owner=axElement(item,kAXWindowAttribute),AXUIElementGetPid(owner,&pid) == .success,
              pid==w.pid else {return false}
        return CFEqual(owner,win)
    }
    private func resolve(_ w:VisibleWindow,order:[VisibleWindow],point:CGPoint?=nil) -> VisibleWindow.Hit {
        let owner=front
        let receiver=point.flatMap { VisibleWindow.receiver(at:$0) }
        var checked=order
        if selected?.main==true,selected?.window.matches(w)==true,owner==w.pid,
           order.contains(where:{$0.pid==w.pid && $0.layer==0 && $0.frame==w.frame && !$0.matches(w)}) {
            // A confirmed native focus and an exact mouse receiver are required
            // before discounting a coincident layer. A different receiver always blocks.
            if point != nil && receiver != w.id {return .covered}
            guard Self.confirms(w,point:nil,pinned:pinned) else {return .sibling}
            checked.removeAll{$0.pid==w.pid && $0.layer==0 && $0.frame==w.frame && !$0.matches(w)}
        }
        let result=w.target(front:owner,windows:checked,point:point,receiver:receiver) { probe in
            Self.confirms(w,point:probe,pinned:self.pinned)
        }
        if result == .allowed && front != owner {return .background}
        return result
    }
    private func findWindow(_ w:VisibleWindow, app:AXUIElement) -> AXUIElement? {
        if let pinned,selected?.window.matches(w)==true,let rect=axRect(pinned),Self.sameFrame(rect,w.frame) {
            return pinned
        }
        let windows=axValue(app,kAXWindowsAttribute) as? [AXUIElement] ?? []
        var candidate:AXUIElement?
        let stop=now+0.22
        for win in windows.prefix(40) {
            guard now<stop else {return nil}
            AXUIElementSetMessagingTimeout(win,0.05)
            guard let r=axRect(win), Self.sameFrame(r,w.frame) else {continue}
            if candidate != nil {return nil}
            candidate=win
        }
        return candidate
    }

    // A raise is initiated by the paired client. No continuous focus stealing
    // and no replay of a tap, a key or a partially finished drag across a change.
    private func raise(_ c:Choice, order:[VisibleWindow]) -> String? {
        guard !c.app.isTerminated,!IsSecureEventInputEnabled() else {return "安全输入期间无法切换窗口"}
        let w=c.window,app=AXUIElementCreateApplication(w.pid)
        AXUIElementSetMessagingTimeout(app,0.09)
        var win:AXUIElement?
        if c.main {
            // The user selected the application's main surface, not a
            // numbered document. Prefer the app's own main/focused AX object.
            for key in [kAXMainWindowAttribute,kAXFocusedWindowAttribute] {
                guard let candidate=Self.axElement(app,key),let r=axRect(candidate),
                      Self.sameFrame(r,w.frame),axValue(candidate,kAXModalAttribute) as? Bool != true else {continue}
                win=candidate
                break
            }
        }
        if win==nil {win=findWindow(w,app:app)}
        // If no unique AX window can be raised, activate only the selected app.
        // refresh() still has to verify the actual target before any input.
        guard win != nil || c.main || w.onlyDocument(in:order) else {
            return "无法区分同一应用的窗口，请从整个桌面点选"
        }
        lastRaise=now
        if front != w.pid {
            _ = c.app.activate(options:[])
            if front != w.pid {
                AXUIElementSetAttributeValue(app,kAXFrontmostAttribute as CFString,kCFBooleanTrue)
            }
        }
        if let win {
            AXUIElementSetAttributeValue(win,kAXMainAttribute as CFString,kCFBooleanTrue)
            AXUIElementPerformAction(win,kAXRaiseAction as CFString)
        }
        return nil
    }
    static func phoneSize(_ old:CGSize, ratio:Double, rule:RenderRule=RenderRule()) -> CGSize {
        // Never enlarge or move a window. Let the application impose its minimum width.
        let width=max(CGFloat(rule.minWidth),min(CGFloat(rule.maxWidth),(old.height * max(rule.minAspect,min(rule.maxAspect,ratio))).rounded()))
        return CGSize(width:min(old.width,width),height:old.height)
    }
    // Refit against the *original* width so that a wider split view can
    // give space back. Never overwrite a manual Mac resize or go off-screen.
    static func refitSize(original:CGSize,actual:CGSize,current:CGRect,ratio:Double,
                          display:CGRect,rule:RenderRule)->CGSize? {
        guard ratio.isFinite,ratio>0,ratio<1,canRestore(current.size,actual),
              rule.autoFit,display.contains(current) else {return nil}
        let next=phoneSize(original,ratio:ratio,rule:rule)
        guard abs(next.width-current.width)>=12,display.contains(CGRect(origin:current.origin,size:next)) else {return nil}
        return next
    }
    func refit(_ ratio:Double,on display:CGRect) {
        guard let old=phoneRatio,old<1,ratio.isFinite,ratio>0,ratio<1,
              let c=selected,ready,!sidebar,picker==nil,!pendingFit,!c.app.isTerminated,render.autoFit,
              front==c.window.pid,resolve(c.window,order:VisibleWindow.ordered()) == .allowed else {return}
        guard let saved=resized,let current=axRect(saved.element),Self.sameFrame(current,c.window.frame),
              let focused=Self.focused(c.window),CFEqual(focused,saved.element),
              axValue(saved.element,"AXFullScreen") as? Bool != true,
              axValue(saved.element,kAXModalAttribute) as? Bool != true,
              let next=Self.refitSize(original:saved.original,actual:saved.actual,current:current,
                                      ratio:ratio,display:display,rule:render),
              setSize(saved.element,next) else {return}
        guard let after=axRect(saved.element),display.contains(after) else {
            _=setSize(saved.element,current.size);return
        }
        phoneRatio=ratio
        resized=Resized(element:saved.element,original:saved.original,actual:after.size)
        version+=1;refresh(display)
    }
    private func setSize(_ element:AXUIElement, _ size:CGSize) -> Bool {
        var target=size
        guard let val=AXValueCreate(.cgSize,&target) else {return false}
        return AXUIElementSetAttributeValue(element,kAXSizeAttribute as CFString,val) == .success
    }
    static func canRestore(_ current:CGSize, _ applied:CGSize) -> Bool {
        abs(current.width-applied.width)<1 && abs(current.height-applied.height)<1
    }
    @discardableResult
    private func restore() -> String? {
        guard let saved=resized else {return nil}
        resized=nil
        guard let current=axRect(saved.element), Self.canRestore(current.size,saved.actual),
              axValue(saved.element,"AXFullScreen") as? Bool != true else {
            return "窗口已被调整，保留现在的尺寸"
        }
        return setSize(saved.element,saved.original) ? nil : "应用未能恢复原来的宽度"
    }
    func adapt(_ ratio:Double, display:CGRect, original:Bool) -> String? {
        guard let c=selected,ready,!c.app.isTerminated,
              resolve(c.window,order:VisibleWindow.ordered()) == .allowed else {return "请先回到目标窗口"}
        if original {
            resetRail()
            let warning=restore()
            version+=1;refresh(display)
            return warning
        }
        guard resized==nil,ratio.isFinite,ratio>0,ratio<1 else {return "请在竖屏中选择适配手机宽度"}
        let app=AXUIElementCreateApplication(c.window.pid)
        AXUIElementSetMessagingTimeout(app,0.1)
        guard let v=axValue(app,kAXFocusedWindowAttribute),CFGetTypeID(v)==AXUIElementGetTypeID() else {
            return "无法确认前台窗口"
        }
        let el=v as! AXUIElement
        AXUIElementSetMessagingTimeout(el,0.18)
        var writable=DarwinBoolean(false)
        guard axValue(el,kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              axValue(el,"AXFullScreen") as? Bool != true, axValue(el,kAXModalAttribute) as? Bool != true,
              AXUIElementIsAttributeSettable(el,kAXSizeAttribute as CFString,&writable) == .success,writable.boolValue,
              let before=axRect(el),Self.sameFrame(before,c.window.frame),display.contains(before) else {
            return "此窗口暂不能调整，请退出 Mac 全屏或将窗口移入共享屏幕"
        }
        let target=Self.phoneSize(before.size,ratio:ratio,rule:render)
        guard target.width+1<before.width else {return "窗口已经适合手机宽度"}
        guard front==c.window.pid,setSize(el,target) else {return "应用不支持调整窗口大小"}
        guard let after=axRect(el),after.width+1<before.width else {
            // A failed read-back must not leave an untracked temporary change.
            _=setSize(el,before.size)
            return "应用有最小宽度限制，请用双指缩放"
        }
        resized=Resized(element:el,original:before.size,actual:after.size)
        version+=1;refresh(display)
        return nil
    }
    static func sameFrame(_ a:CGRect,_ b:CGRect) -> Bool {
        abs(a.minX-b.minX)<3 && abs(a.minY-b.minY)<3 &&
        abs(a.width-b.width)<3 && abs(a.height-b.height)<3
    }
    func clear() {
        forgetPicker();restore()
        choices.removeAll();iconCache.removeAll()
        resetRail()
        phoneRatio=nil;pendingFit=false
        if engaged {version += 1}
        selected=nil;bindingMain=false;status = .missing;pinned=nil;lastRaise = -1
    }
    func state(_ display:CGRect) -> Message {
        var result:Message=["scope":version,"render":render.client]
        if let c=selected {
            result["app"] = c.name
            result["rect"] = c.window.region(on:display)
            result["blocked"] = !ready
            result["window"] = c.token
            result["reason"] = status.rawValue
            result["narrow"] = resized != nil
            result["phone"] = phoneRatio != nil
            result["width"] = c.window.frame.intersection(display).width
            result["height"] = c.window.frame.intersection(display).height
            if let kind=readingKind {result["reader"]=kind}
            if let kind=ChatApp(bundleID:c.app.bundleIdentifier){
                result["conversation"]=kind.rawValue
                result["profile"]=profiles[kind].client
            }
            if let picker,ready {
                result["picker"]=picker.region(on:display)
            }
            if sidebar {
                result["sidebar"]=true
                if let railWidth {result["railWidth"]=railWidth}
            }
        }
        return result
    }
    func list(_ display:CGRect) -> [Message] {
        choices=[]
        var rows=[Message]()
        let current=front
        let order=VisibleWindow.ordered().filter{$0.available(on:display)}
        let groups=Dictionary(grouping:order,by:{$0.pid})
        var seen=Set<pid_t>()
        var additional=[(Choice,Message)]()
        for first in order where seen.insert(first.pid).inserted {
            guard let app=NSRunningApplication(processIdentifier:first.pid),app.activationPolicy == .regular,
                  !app.isTerminated,let label=app.localizedName,!label.isEmpty else {continue}
            let rule=profiles.render(for:app.bundleIdentifier)
            let cards=VisibleWindow.cards(groups[first.pid] ?? [],on:display,rule:rule)
            let group=UUID().uuidString
            for (index,w) in cards.prefix(48).enumerated() {
                let c=Choice(window:w,name:String(label.prefix(64)),app:app,token:UUID().uuidString,main:rule.windowMode == .main)
                let same=selected?.window.matches(w)==true || (c.main && selected?.main==true &&
                    selected?.window.pid==w.pid && selected?.window.frame==w.frame)
                var row:Message=["id":c.token,"app":c.name,"group":group,"main":c.main,
                    "rect":w.region(on:display),"current":same,"front":index==0 && current==w.pid,
                    "width":Int(w.frame.width),"height":Int(w.frame.height)]
                if index==0 {
                    if let png=icon(app) {row["icon"]=png}
                    choices.append(c);rows.append(row)
                } else if additional.count<48 {additional.append((c,row))}
            }
            if choices.count>=48 {break}
        }
        for (c,row) in additional.prefix(48-choices.count) {
            choices.append(c);rows.append(row)
        }
        return rows
    }
    func configurePhone(ratio:Double?,on display:CGRect) {
        forgetPicker()
        resetRail()
        phoneRatio=ratio.flatMap { $0.isFinite && $0>0 && $0<5 ? $0:nil }
        pendingFit = !dedicatedScreen && render.autoFit && (phoneRatio ?? 1)<1 && resized==nil
        fittingUntil=now+2.0
        if !pendingFit, (phoneRatio ?? 1)>=1 {restore()}
        version+=1
        refresh(display)
    }
    func choose(_ key:String, on display:CGRect,phone:Double?=nil) -> String? {
        if key.isEmpty {clear();return nil}
        let resuming=key=="resume"
        let choice = resuming ? selected : choices.first(where:{$0.token==key})
        let order = VisibleWindow.ordered()
        guard var c=choice,!c.app.isTerminated,
              let w=order.first(where:{$0.matches(c.window)}),w.available(on:display)
        else {return "原窗口已关闭、最小化或移出屏幕，请重新选择"}
        c.window=w
        let same=selected?.window.matches(w)==true
        if !w.permits(front:front,windows:order) || resuming {
            if resuming && now-lastRaise<0.45 {return "正在切换窗口，请稍候"}
            if let reason=raise(c,order:order) {return reason}
        }
        if !same {restore();pinned=nil}
        choices.removeAll()
        if !resuming {
            selected=c;status = .missing
            bindingMain=c.main
            if c.main {pinned=nil}
            configurePhone(ratio:phone,on:display)
        } else {refresh(display)}
        return nil
    }
    @discardableResult
    func refresh(_ display:CGRect, order:[VisibleWindow]?=nil) -> Bool {
        guard var c=selected else {return false}
        let windows=order ?? VisibleWindow.ordered()
        let old=c.window.frame
        let current=windows.first(where:{$0.matches(c.window) && $0.available(on:display)})
        if let current {
            c.window=current
            if bindingMain && c.main && front==current.pid {
                let middle=CGPoint(x:current.frame.midX,y:current.frame.midY)
                c.window=current.primarySurface(in:windows,hit:VisibleWindow.receiver(at:middle))
                bindingMain=false
                selected=c
            }
        }
        let previous=picker
        if let anchor=pickerAnchor {
            if current==nil || front != c.window.pid || c.app.isTerminated || IsSecureEventInputEnabled() {
                forgetPicker()
            } else {
                picker=anchor.candidate(in:windows,display:display,at:now,current:previous)
                if picker==nil && (previous != nil || now>anchor.deadline) {forgetPicker()}
            }
        }
        let pickerChanged=picker?.id != previous?.id || picker?.frame != previous?.frame || picker?.layer != previous?.layer
        // A level-zero picker is not a switch to a different document. This
        // exception is only for displaying it. Every hit uses the original order.
        let base=picker.map { panel in windows.filter{!panel.matches($0)} } ?? windows
        let next:VisibleWindow.Hit=current == nil || c.app.isTerminated ? .missing : resolve(c.window,order:base)
        if pendingFit && now>fittingUntil {pendingFit=false}
        guard pickerChanged || status != next || old != c.window.frame || (pendingFit && next == .allowed) else {return false}
        if next == .allowed, let focused=Self.focused(c.window),
           c.main || !windows.contains(where:{ $0.pid==c.window.pid && $0.layer==0 && !$0.matches(c.window) && Self.sameFrame($0.frame,c.window.frame) }) {
            pinned=focused
        }
        selected=c;status=next;version+=1
        if pendingFit,next == .allowed,let ratio=phoneRatio {
            pendingFit=false
            _=adapt(ratio,display:display,original:false)
        }
        return true
    }
    func check(_ packet:Message, on display:CGRect) -> VisibleWindow.Hit {
        guard (packet["scope"] as? Int ?? 0)==version else {return .stale}
        guard let c=selected else {return .allowed}
        guard !c.app.isTerminated else {return .missing}
        guard ready else {return status}
        let op=packet["op"] as? String
        let windows=VisibleWindow.ordered()
        if op=="key" || op=="text" || op=="anchor" {
            return resolve(c.window,order:windows)
        }
        guard let x=packet["x"] as? Double,let y=packet["y"] as? Double,
              let point=Self.displayPoint(x:x,y:y,in:display) else {return .outside}
        if packet["picker"] as? Bool == true {
            guard let picker,let anchor=pickerAnchor,
                  op=="wheel" || op=="down",!IsSecureEventInputEnabled() else {return .stale}
            let receiver=VisibleWindow.receiver(at:point)
            return anchor.check(picker,front:front,order:windows,point:point,receiver:receiver)
        }
        return resolve(c.window,order:windows,point:point)
    }
    // Inspect the currently focused control only after an accepted primary
    // tap. Do not read its text, a selection or any surrounding document.
    static func editable(at point:CGPoint, pid:pid_t, custom:Bool=false) -> Bool {
        guard !IsSecureEventInputEnabled() else {return false}
        let app=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.055)
        if custom,let window=axElement(app,kAXFocusedWindowAttribute),
           axValue(window,kAXModalAttribute) as? Bool == true {return false}
        guard let field=axElement(app,kAXFocusedUIElementAttribute) else {return custom}
        guard let role=axValue(field,kAXRoleAttribute) as? String,
              axValue(field,kAXSubroleAttribute) as? String != kAXSecureTextFieldSubrole,
              axValue(field,"AXProtectedContent") as? Bool != true,
              axValue(field,kAXEnabledAttribute) as? Bool != false else {return false}
        let editable=axValue(field,"AXEditable") as? Bool
        if editable == false {return false}
        if custom && ["AXApplication","AXWindow","AXGroup","AXUnknown"].contains(role) {
            return axRect(field)?.contains(point) ?? true
        }
        guard let rect=axRect(field),rect.contains(point) else {return false}
        if ["AXTextArea","AXTextField","AXComboBox","AXSearchField"].contains(role) {
            var writable=DarwinBoolean(false)
            let result=AXUIElementIsAttributeSettable(field,kAXValueAttribute as CFString,&writable)
            return editable == true || (result == .success && writable.boolValue)
        }
        return editable == true && ["AXGroup","AXWebArea"].contains(role)
    }
    func tappedEditor(_ packet:Message,on display:CGRect) -> Bool {
        guard let x=packet["x"] as? Double,let y=packet["y"] as? Double,
              let pid=front,pid != ProcessInfo.processInfo.processIdentifier,
              let point=Self.displayPoint(x:x,y:y,in:display),
              check(packet,on:display) == .allowed,
              let number=VisibleWindow.receiver(at:point),
              let target=VisibleWindow.ordered().first(where:{$0.id==number && $0.pid==pid}) else {return false}
        let custom = picker==nil && packet["picker"] as? Bool != true &&
            target.layer==0 && editorZoneHit(target,at:point)
        guard Self.editable(at:point,pid:pid,custom:custom) else {return false}
        return front==pid && !IsSecureEventInputEnabled() && VisibleWindow.receiver(at:point)==number &&
            (!custom || VisibleWindow.ordered().contains(where:{target.matches($0) && target.frame==$0.frame}))
    }
    private func editorZoneHit(_ target:VisibleWindow,at point:CGPoint)->Bool {
        if let c=selected {
            guard ready,c.window.matches(target),c.window.frame==target.frame else {return false}
            return render.editorZones.contains{$0.contains(point,in:target.frame)}
        }
        // Desktop mode lacks a pinned window. Require a matching AX window too.
        let bundle=NSRunningApplication(processIdentifier:target.pid)?.bundleIdentifier
        return profiles.render(for:bundle).editorZones.contains{$0.contains(point,in:target.frame)}
            && Self.focused(target) != nil
    }
    static func displayPoint(x:Double,y:Double,in display:CGRect) -> CGPoint? {
        guard (0...1).contains(x),(0...1).contains(y),display.width>=1,display.height>=1 else {return nil}
        return CGPoint(x:display.minX+min(x*display.width,display.width-1),
                       y:display.minY+min(y*display.height,display.height-1))
    }

    // An explicit view request keeps the phone sizing lease intact. The
    // client never supplies a screen position, button name or AX action.
    func switchChat(toSidebar opening:Bool,on display:CGRect,visible:Bool?,
                    hover:(CGPoint)->Bool,click:(CGPoint)->Bool)->String? {
        guard let c=selected,let kind=ChatApp(bundleID:c.app.bundleIdentifier),ready,!c.app.isTerminated,
              !pendingFit,!IsSecureEventInputEnabled() else {return "请先聚焦目标应用的前台窗口"}
        let win=c.window
        guard let point=kind.destination(sidebar:opening,window:win.frame,display:display,profile:profiles[kind]) else {
            return "请先将窗口左边缘和正文移入共享屏幕"
        }
        func valid()->Bool {
            !IsSecureEventInputEnabled() && !c.app.isTerminated &&
            resolve(win,order:VisibleWindow.ordered(),point:point) == .allowed &&
            VisibleWindow.receiver(at:point)==win.id && front==win.pid
        }
        guard valid() else {return "切换位置被遮挡，请移开遮挡后重试"}
        switch profiles[kind].trigger {
        case .viewOnly:railCheck=nil
        case .hoverLeft:
            guard hover(point) else {return "鼠标暂时无法移动，请松开鼠标按键再试"}
        case .toggleLeft:
            if let check=railCheck,check.scope==version,now<check.at {return "侧栏正在切换，请稍候"}
            railCheck=nil
            let probe=SidebarControl.inspect(win,at:point,kind:kind)
            let control=probe.control
            guard valid() else {return "窗口已变化，请重新选择"}
            railWidth=control?.width
            // Only a recognized control or an explicitly eligible header can
            // use the frame observation. Never infer state from the phone tab.
            let observed=control?.shown ?? (probe.allowsHeader ? visible:nil)
            switch SidebarControl.action(shown:observed,requested:opening) {
            case .keep: break
            case .manual:
                // An unconfirmed request must not highlight the wrong tab.
                return (probe.issue.isEmpty ? "未确认侧栏状态":probe.issue)+"，请手动点左上角侧栏按钮"
            case .press:
                if let control {
                    guard axRect(control.button)==control.rect,valid() else {return "侧栏按钮已移动，请重新选择"}
                    let result=AXUIElementPerformAction(control.button,kAXPressAction as CFString)
                    // An AX timeout may already have changed the UI. Never replay it.
                    guard result == .success || result == .cannotComplete else {return "请点左上角的侧栏图标"}
                } else {
                    guard probe.allowsHeader,visible != nil,
                          let root=Self.focused(win),axValue(root,"AXFullScreen") as? Bool != true,
                          axValue(root,kAXModalAttribute) as? Bool != true,
                          (axValue(root,"AXSheets") as? [AXUIElement] ?? []).isEmpty,
                          [CGPoint(x:win.frame.minX+26,y:win.frame.minY+92),
                           CGPoint(x:win.frame.minX+134,y:win.frame.minY+20)].allSatisfy({VisibleWindow.receiver(at:$0)==win.id}),
                          valid(),click(point) else {return "无法确认侧栏按钮，请在左上角手动切换"}
                }
                railCheck=(version+1,now+Double(opening ? profiles[kind].openMs:profiles[kind].closeMs)/1000)
            }
        }
        sidebar=opening
        version+=1
        return nil
    }
    // Read back once after animation. Never retry a toggle automatically.
    func verifyRail(on display:CGRect)->String? {
        guard let check=railCheck,now>=check.at else {return nil}
        railCheck=nil
        guard check.scope==version,let c=selected,ready,!c.app.isTerminated,
              let kind=ChatApp(bundleID:c.app.bundleIdentifier),profiles[kind].trigger == .toggleLeft,
              let point=kind.destination(sidebar:sidebar,window:c.window.frame,display:display,profile:profiles[kind]),
              !IsSecureEventInputEnabled(),front==c.window.pid,VisibleWindow.receiver(at:point)==c.window.id,
              resolve(c.window,order:VisibleWindow.ordered(),point:point) == .allowed,
              let control=SidebarControl.inspect(c.window,at:point,kind:kind).control,
              let actual=control.shown,front==c.window.pid else {return nil}
        railWidth=control.width
        guard actual != sidebar else {return nil}
        sidebar=actual
        version+=1
        return "侧栏未切换，已按实际画面恢复，请重试"
    }
    // A reading session only refers to the explicitly selected, frontmost window.
    // The caller discards a result if this lease no longer matches after the AX read.
    private var readingKind:String? {
        switch selected?.app.bundleIdentifier {
        case "com.openai.chat","com.openai.codex":return "ChatGPT"
        case "com.apple.TextEdit":return "TextEdit"
        default:return nil
        }
    }
    func readingWindow(on display:CGRect)->(VisibleWindow,String)? {
        guard let c=selected,let kind=readingKind,ready,!c.app.isTerminated,
              display.contains(c.window.frame),!IsSecureEventInputEnabled() else {return nil}
        let order=VisibleWindow.ordered()
        guard resolve(c.window,order:order) == .allowed,
              let index=order.firstIndex(where:c.window.matches),
              !order.prefix(index).contains(where:{$0.layer==0 && $0.frame.intersects(c.window.frame)}) else {return nil}
        return (c.window,kind)
    }
    func assistedTap(_ packet:Message,on display:CGRect)->Message {
        guard picker==nil,phoneRatio != nil,let c=selected,ready,let tap=packet["press"] as? Bool,tap,
              packet["op"] as? String=="down",packet["count"] as? Int==1,packet["button"] as? Int==0,
              let x=packet["x"] as? Double,let y=packet["y"] as? Double,
              let point=Self.displayPoint(x:x,y:y,in:display),!IsSecureEventInputEnabled(),
              let dest=TouchAssist.nearby(point,in:c.window),display.contains(dest) else {return packet}
        var revised=packet
        revised["x"]=(dest.x-display.minX)/display.width
        revised["y"]=(dest.y-display.minY)/display.height
        return revised
    }

    // Query rectangles only. Never request field values, selected text, titles or document paths.
    func anchor(on display:CGRect) -> [String:Double]? {
        guard !IsSecureEventInputEnabled(),let pid=front,pid != ProcessInfo.processInfo.processIdentifier else {return nil}
        let app=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app,0.06)
        guard let object=axValue(app,kAXFocusedUIElementAttribute),
              CFGetTypeID(object)==AXUIElementGetTypeID() else {return nil}
        let el=object as! AXUIElement
        AXUIElementSetMessagingTimeout(el,0.06)
        guard (axValue(el,kAXSubroleAttribute) as? String) != kAXSecureTextFieldSubrole,
              axValue(el,"AXProtectedContent") as? Bool != true else {return nil}
        let limit=selected?.window.frame.intersection(display) ?? display
        func location(_ rect:CGRect)->[String:Double]? {
            let center=CGPoint(x:rect.midX,y:rect.midY)
            guard rect.height>0,limit.contains(center),front==pid else {return nil}
            return ["x":(center.x-display.minX)/display.width,"y":(center.y-display.minY)/display.height]
        }
        if let range=axValue(el,kAXSelectedTextRangeAttribute),CFGetTypeID(range)==AXValueGetTypeID() {
            var bounds:CFTypeRef?, caret=CGRect.zero
            if AXUIElementCopyParameterizedAttributeValue(el,kAXBoundsForRangeParameterizedAttribute as CFString,
                range,&bounds) == .success,let bounds,CFGetTypeID(bounds)==AXValueGetTypeID(),
                AXValueGetValue(bounds as! AXValue,.cgRect,&caret),caret.height<=100,caret.width<80,
                let value=location(caret) {return value}
        }
        guard let role=axValue(el,kAXRoleAttribute) as? String,
              ["AXTextArea","AXTextField","AXComboBox"].contains(role),
              let rect=axRect(el), rect.height<=150,rect.width<=limit.width else {return nil}
        return location(rect)
    }
}

// Expand only small navigation controls into nearby blank space. Never
// redirect a direct hit, guess between neighbors or execute an AX action.
enum TouchAssist {
    static func destination(_ point:CGPoint,window:CGRect,buttons:[CGRect])->CGPoint? {
        guard window.contains(point),point.y>window.minY+36 else {return nil}
        let matches=buttons.filter { r in
            guard r.width>=8,r.height>=8,r.width<=60,r.height<=42,window.contains(r),!r.contains(point) else {return false}
            let dx=min(7,max(0,(44-r.width)*0.5)),dy=min(7,max(0,(44-r.height)*0.5))
            return r.insetBy(dx:-dx,dy:-dy).contains(point)
        }
        guard matches.count==1,let rect=matches.first else {return nil}
        return CGPoint(x:rect.midX,y:rect.midY)
    }
    static func nearby(_ point:CGPoint,in window:VisibleWindow)->CGPoint? {
        guard point.y>window.frame.minY+36 else {return nil}
        let root=AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(root,0.025)
        func hit(_ p:CGPoint)->AXUIElement? {
            var value:AXUIElement?,pid:pid_t=0
            guard AXUIElementCopyElementAtPosition(root,Float(p.x),Float(p.y),&value) == .success,
                  let value,AXUIElementGetPid(value,&pid) == .success,pid==window.pid else {return nil}
            AXUIElementSetMessagingTimeout(value,0.025)
            return value
        }
        guard let group=hit(point),let role=axValue(group,kAXRoleAttribute) as? String,
              ["AXGroup","AXToolbar","AXLayoutArea"].contains(role),
              let children=axValue(group,kAXChildrenAttribute) as? [AXUIElement],children.count<=22 else {return nil}
        let start=ProcessInfo.processInfo.systemUptime
        var candidates=[CGRect]()
        let labels:Set<String>=["back","forward","next","previous","show sidebar","hide sidebar","toggle sidebar",
            "search","zoom in","zoom out","上一个","下一个","返回","前进","显示边栏","隐藏边栏","切换边栏","搜索","放大","缩小"]
        for child in children {
            if ProcessInfo.processInfo.systemUptime-start>0.035 {return nil}
            AXUIElementSetMessagingTimeout(child,0.02)
            guard axValue(child,kAXRoleAttribute) as? String=="AXButton",let rect=axRect(child),
                  rect.insetBy(dx:-7,dy:-7).contains(point),axValue(child,kAXEnabledAttribute) as? Bool==true else {continue}
            let key=(axValue(child,kAXDescriptionAttribute) as? String ?? axValue(child,kAXTitleAttribute) as? String ?? "").lowercased()
            guard labels.contains(key) else {return nil}
            candidates.append(rect)
        }
        guard let dest=destination(point,window:window.frame,buttons:candidates),
              VisibleWindow.receiver(at:dest)==window.id,let button=hit(dest),
              axValue(button,kAXRoleAttribute) as? String=="AXButton",axRect(button)==candidates.first else {return nil}
        return dest
    }
}

// Coordinates are in the selected Mac window's logical points. Neither a
// browser nor an app display name can specify a different destination.
enum ChatApp:String,CaseIterable {
    case chatGPT="ChatGPT"
    case antigravity="Antigravity"
    init?(bundleID:String?) {
        switch bundleID {
        case "com.openai.chat","com.openai.codex":self = .chatGPT
        case "com.google.antigravity":self = .antigravity
        default:return nil
        }
    }
    func destination(sidebar:Bool,window:CGRect,display:CGRect,profile:WindowProfile?=nil)->CGPoint? {
        guard window.width>=320,window.height>=160,display.contains(window) else {return nil}
        let rule=profile ?? WindowProfiles.defaults[self]
        guard rule.valid(for:self) else {return nil}
        switch rule.trigger {
        case .hoverLeft:
            if !sidebar {return CGPoint(x:window.maxX-min(84,window.width*0.12),y:window.midY)}
            return CGPoint(x:window.minX+rule.x,y:window.minY+window.height*(rule.yFraction ?? 0.5))
        case .toggleLeft:
            guard let y=rule.y else {return nil}
            return CGPoint(x:window.minX+rule.x,y:window.minY+y)
        case .viewOnly:return CGPoint(x:window.midX,y:window.midY)
        }
    }
}

// Antigravity exposes a single "Toggle Sidebar" and a different right-hand
// "Toggle Side Panel". Locate the button in the title bar's AX branch.
// Do not walk conversation rows or query the embedded editor's contents.
struct SidebarControl {
    let button:AXUIElement
    let rect:CGRect
    let width:CGFloat?
    let shown:Bool?
    enum Action {case keep,press,manual}
    static func action(shown:Bool?,requested:Bool)->Action {
        guard let shown else {return .manual}
        return shown==requested ? .keep:.press
    }
    static func matchesButton(_ label:String)->Bool {
        ["toggle sidebar","toggle side bar","切换侧栏","切换侧边栏"].contains(label.lowercased())
    }
    static func buttonRect(_ rect:CGRect,at point:CGPoint,window:CGRect)->Bool {
        (10...54).contains(rect.width) && (10...44).contains(rect.height) &&
        rect.contains(point) && window.contains(rect) && rect.maxY<=window.minY+52 &&
        rect.minX>=window.minX+76
    }
    // Only infer "closed" from a real full-width content area. A missing
    // label or an incomplete Accessibility response alone proves nothing.
    static func panelWidth(side:CGRect?,body:CGRect?,window:CGRect)->CGFloat? {
        if let side,abs(side.minX-window.minX)<18,side.height>window.height*0.45,
           (128...480).contains(side.width) {return side.maxX-window.minX}
        guard let body,body.height>window.height*0.45,body.maxX>=window.maxX-22 else {return nil}
        let inset=body.minX-window.minX
        if abs(inset)<=18 {return 0}
        return (128...480).contains(inset) ? inset : nil
    }
    struct Probe {
        let control:SidebarControl?
        let issue:String
        let allowsHeader:Bool
        init(_ issue:String,header:Bool=false){self.issue=issue;control=nil;allowsHeader=header}
        init(_ result:SidebarControl){control=result;issue="";allowsHeader=result.shown == nil}
    }
    // A "Show Sidebar" action describes a currently hidden sidebar. A
    // generic "Toggle" carries no information about the current state.
    enum ChatLabel {case show,hide,toggle}
    static func chatLabel(_ text:String)->ChatLabel? {
        let key=text.lowercased().prefix(while:{!"(（⌘".contains($0)})
            .filter{!$0.isWhitespace}
        switch key {
        case "showsidebar","opensidebar","showleftsidebar","显示边栏","显示侧栏","显示侧边栏","打开侧边栏","展开侧边栏","展开侧栏":return .show
        case "hidesidebar","closesidebar","hideleftsidebar","隐藏边栏","隐藏侧栏","隐藏侧边栏","关闭侧边栏","收起侧边栏","收起侧栏":return .hide
        case "togglesidebar","toggleleftsidebar","sidebar","sidebar.left","侧边栏","侧栏","边栏","切换边栏","切换侧栏","切换侧边栏":return .toggle
        default:return nil
        }
    }
    static func chatState(_ labels:[ChatLabel],expanded:Bool?)->Bool? {
        let hidden=labels.contains(.show),shown=labels.contains(.hide)
        if hidden && shown {return nil}
        if hidden || shown {return shown}
        return expanded
    }
    // Hit-test only the requested left toolbar location. Its icon may be a
    // child of the actual button. Never enumerate messages or history entries.
    private static func chatProbe(_ window:VisibleWindow,root:AXUIElement,at point:CGPoint)->Probe {
        let system=AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.045)
        var hit:AXUIElement?
        guard AXUIElementCopyElementAtPosition(system,Float(point.x),Float(point.y),&hit) == .success,
              var element=hit else {return Probe("无法定位侧栏按钮",header:true)}
        for _ in 0..<4 {
            var pid:pid_t=0
            AXUIElementSetMessagingTimeout(element,0.025)
            guard AXUIElementGetPid(element,&pid) == .success,pid==window.pid else {return Probe("窗口已变化")}
            if CFEqual(element,root) {break}
            guard let owner=WindowFocus.axElement(element,kAXWindowAttribute),CFEqual(owner,root) else {
                return Probe("无法确认按钮所在窗口")
            }
            let role=axValue(element,kAXRoleAttribute) as? String
            if role=="AXButton" || role=="AXCheckBox" || role=="AXDisclosureTriangle" {
                guard let rect=axRect(element),buttonRect(rect,at:point,window:window.frame),
                      axValue(element,kAXEnabledAttribute) as? Bool != false else {return Probe("侧栏按钮不可用")}
                let texts=[kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute].compactMap{
                    axValue(element,$0) as? String
                }.filter{!$0.isEmpty}
                let labels=texts.compactMap(chatLabel)
                guard !labels.isEmpty else {
                    return Probe("未识别侧栏按钮",header:texts.isEmpty)
                }
                guard !labels.contains(.show) || !labels.contains(.hide) else {return Probe("侧栏状态不一致")}
                let expanded=(axValue(element,kAXExpandedAttribute) as? Bool) ??
                    (role=="AXCheckBox" ? axValue(element,kAXValueAttribute) as? Bool:nil)
                return Probe(Self(button:element,rect:rect,width:nil,shown:chatState(labels,expanded:expanded)))
            }
            guard let role,["AXImage","AXGroup","AXStaticText","AXToolbar","AXWebArea","AXLayoutArea"].contains(role),
                  let parent=WindowFocus.axElement(element,kAXParentAttribute) else {break}
            element=parent
        }
        return Probe("未取得标题栏控件",header:true)
    }
    static func inspect(_ window:VisibleWindow,at point:CGPoint,kind:ChatApp)->Probe {
        guard let root=WindowFocus.focused(window),
              axValue(root,kAXModalAttribute) as? Bool != true,
              (axValue(root,"AXSheets") as? [AXUIElement] ?? []).isEmpty else {return Probe("请先聚焦主窗口")}
        if kind == .chatGPT {
            guard axValue(root,"AXFullScreen") as? Bool != true else {return Probe("请退出 Mac 全屏模式")}
            return chatProbe(window,root:root,at:point)
        }
        let until=ProcessInfo.processInfo.systemUptime+0.22
        func owned(_ element:AXUIElement)->Bool {
            var pid:pid_t=0
            AXUIElementSetMessagingTimeout(element,0.03)
            return AXUIElementGetPid(element,&pid) == .success && pid==window.pid
        }
        func matches(_ element:AXUIElement,_ predicate:(String)->Bool)->Bool {
            for key in [kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute] {
                if let value=axValue(element,key) as? String,
                   predicate(value.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()) {return true}
            }
            return false
        }
        func children(_ element:AXUIElement)->[AXUIElement] {
            (axValue(element,kAXChildrenAttribute) as? [AXUIElement]) ?? []
        }
        // Hit testing in a window with several embedded web views can return
        // the background view. Follow only branches intersecting the title.
        let containers:Set<String>=["AXWindow","AXGroup","AXWebArea","AXSplitGroup","AXScrollArea","AXToolbar","AXLayoutArea"]
        var pending=[(root,0)],seen=0,foundWeb=false,foundButton=false
        while let (node,depth)=pending.popLast(),seen<54 {
            guard depth<12 else {continue}
            if ProcessInfo.processInfo.systemUptime>until {return Probe("侧栏识别超时",header:true)}
            seen+=1
            guard owned(node),let role=axValue(node,kAXRoleAttribute) as? String,
                  containers.contains(role) else {continue}
            if role=="AXWebArea" {foundWeb=true}
            if depth>5,let area=axRect(node),!area.insetBy(dx:-8,dy:-8).contains(point) {continue}
            let items=children(node)
            guard items.count<=24 else {continue}
            for item in items {
                if ProcessInfo.processInfo.systemUptime>until {return Probe("侧栏识别超时",header:true)}
                guard owned(item),let role=axValue(item,kAXRoleAttribute) as? String else {continue}
                if containers.contains(role) {pending.append((item,depth+1));continue}
                guard role==kAXButtonRole,let rect=axRect(item),
                      buttonRect(rect,at:point,window:window.frame) else {continue}
                foundButton=true
                guard matches(item,matchesButton),axValue(item,kAXEnabledAttribute) as? Bool != false else {continue}
                var side,body:CGRect?
                // Look at pane geometry, not at the position in AXChildren.
                // Extra toolbar items and hidden WebViews change that index.
                for child in items {
                    guard owned(child),let box=axRect(child),box.height>window.frame.height*0.45,
                          box.width>120 else {continue}
                    if box.maxX>=window.frame.maxX-22 {
                        body=box
                    } else if abs(box.minX-window.frame.minX)<18 &&
                              matches(child,{["sidebar","侧栏","侧边栏"].contains($0)}) {side=box}
                }
                guard let width=panelWidth(side:side,body:body,window:window.frame) else {
                    return Probe("未识别侧栏宽度",header:true)
                }
                return Probe(Self(button:item,rect:rect,width:width==0 ? nil:width,shown:width>0))
            }
        }
        if foundButton {return Probe("侧栏按钮名称不符")}
        return Probe(foundWeb ? "未找到左上角按钮":"窗口未提供侧栏控件",header:true)
    }
}
