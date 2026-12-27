import AppKit
import ApplicationServices
import Carbon.HIToolbox

// Mac panel only. The remote protocol has no operation to enumerate the
// primary desktop or bring one of these applications into a shared session.
struct PhoneWindow {
    private let app:NSRunningApplication
    private let window:AXUIElement
    private let placement:MobilePlacement
    private let source:CGDirectDisplayID
    private let destination:CGDirectDisplayID

    static func choices(excluding id:CGDirectDisplayID)->[NSRunningApplication] {
        let screen=CGDisplayBounds(id)
        let pids=Set(VisibleWindow.ordered().filter {
            $0.layer==0 && $0.frame.width>=100 && $0.frame.height>=64 && !$0.frame.intersects(screen)
        }.map(\.pid))
        return NSWorkspace.shared.runningApplications.filter{
            pids.contains($0.processIdentifier) && $0.activationPolicy == .regular &&
            $0.processIdentifier != getpid() && !$0.isHidden && !$0.isTerminated && $0.localizedName != nil
        }.sorted{($0.localizedName ?? "").localizedStandardCompare($1.localizedName ?? "") == .orderedAscending}
    }
    private static func usable(_ window:AXUIElement,app:NSRunningApplication)->Bool {
        var pid:pid_t=0
        guard !app.isTerminated,AXUIElementGetPid(window,&pid) == .success,pid==app.processIdentifier,
              axValue(window,kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              axValue(window,kAXMinimizedAttribute) as? Bool != true,
              axValue(window,"AXFullScreen") as? Bool != true,
              axValue(window,kAXModalAttribute) as? Bool != true,
              (axValue(window,"AXSheets") as? [AXUIElement] ?? []).isEmpty else {return false}
        for attr in [kAXPositionAttribute,kAXSizeAttribute] {
            var flag:DarwinBoolean=false
            guard AXUIElementIsAttributeSettable(window,attr as CFString,&flag) == .success,flag.boolValue else {return false}
        }
        return true
    }
    private static func move(_ window:AXUIElement,_ point:CGPoint) {
        var p=point
        if let value=AXValueCreate(.cgPoint,&p) {AXUIElementSetAttributeValue(window,kAXPositionAttribute as CFString,value)}
    }
    private static func resize(_ window:AXUIElement,_ size:CGSize) {
        var s=size
        if let value=AXValueCreate(.cgSize,&s) {AXUIElementSetAttributeValue(window,kAXSizeAttribute as CFString,value)}
    }
    static func bring(_ app:NSRunningApplication,onto screen:PhoneScreen)->(PhoneWindow?,String) {
        guard screen.valid,let id=screen.display,let area=MobilePlacement.workArea(on:id),
              AXIsProcessTrusted(),!IsSecureEventInputEnabled(),!app.isHidden,!app.isTerminated,
              app.activationPolicy == .regular,app.processIdentifier != getpid() else {
            return (nil,"当前无法移动窗口，请确认扩展屏、辅助功能和输入状态。")
        }
        let root=AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.15)
        guard let window=WindowFocus.axElement(root,kAXMainWindowAttribute) ?? WindowFocus.axElement(root,kAXFocusedWindowAttribute),
              usable(window,app:app),let before=axRect(window),
              !before.intersects(CGDisplayBounds(id)),
              let source=NSScreen.screens.compactMap({($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value})
                .first(where:{$0 != id && CGDisplayBounds($0).contains(before)}),
              VisibleWindow.ordered().contains(where:{$0.pid==app.processIdentifier && $0.layer==0 && MobilePlacement.close($0.frame,before)}) else {
            return (nil,"请选择一个可调整大小、非全屏且完整位于原屏的主窗口。")
        }
        AXUIElementSetMessagingTimeout(window,0.18)
        let result=MobilePlacement.transfer(to:area,read:{axRect(window)},move:{move(window,$0)},size:{resize(window,$0)})
        switch result {
        case .placed(let placement):
            return (PhoneWindow(app:app,window:window,placement:placement,source:source,destination:id),"")
        case .refused:return (nil,"应用未能铺满，已尝试还原。双栏应用可重新建屏并勾选「宽窗口」。")
        case .restoreNeeded:return (nil,"未能确认窗口位置，请在 Mac 检查。")
        }
    }
    // Restore the exact AX object only. A window manually moved or resized
    // since placement is no longer owned by this operation.
    func restore()->Bool {
        guard !app.isTerminated else {return true}
        guard AXIsProcessTrusted(),CGDisplayIsActive(source) != 0,CGDisplayIsActive(destination) != 0,
              CGDisplayBounds(source).contains(placement.original),Self.usable(window,app:app),
              let current=axRect(window) else {return false}
        guard placement.shouldReturn(current,on:CGDisplayBounds(destination)) else {return true}
        guard let result=MobilePlacement.apply(placement.original,read:{axRect(window)},
              move:{Self.move(window,$0)},size:{Self.resize(window,$0)}) else {return false}
        return MobilePlacement.close(result,placement.original)
    }
}
