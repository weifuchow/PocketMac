import AppKit
import Carbon.HIToolbox

// On-demand visible text only, after pairing, full-display selection, control
// and an explicit request on one supported, focused window. No input events.
enum WindowReader {
    struct Result {
        var rows=[String]()
        var partial=false
        var reason=""
        var bytes=0
        mutating func append(_ source:String) {
            let text=source.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !text.isEmpty else {return}
            let remaining=24000-bytes
            guard remaining>0,rows.count<100 else {partial=true;return}
            let fragment=String(decoding:text.utf8.prefix(remaining),as:UTF8.self)
            partial = partial || fragment.utf8.count != text.utf8.count
            rows.append(fragment)
            bytes+=fragment.utf8.count
        }
    }
    static func visibleRange(_ element:AXUIElement)->String? {
        var span=CFRange()
        guard let value=axValue(element,kAXVisibleCharacterRangeAttribute),CFGetTypeID(value)==AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue,.cfRange,&span),span.location>=0,span.length>0 else {return nil}
        span.length=min(span.length,12000)
        guard let range=AXValueCreate(.cfRange,&span) else {return nil}
        var output:CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element,kAXStringForRangeParameterizedAttribute as CFString,range,&output) == .success else {return nil}
        return output as? String
    }
    static func snapshot(_ window:VisibleWindow,kind:String)->Result {
        guard !IsSecureEventInputEnabled(),let root=WindowFocus.focused(window),
              axValue(root,kAXModalAttribute) as? Bool != true,
              (axValue(root,"AXSheets") as? [AXUIElement] ?? []).isEmpty else {
            return Result(reason:"请关闭弹窗，并让目标窗口保持在前台")
        }
        let start=ProcessInfo.processInfo.systemUptime
        let rejected:Set<String>=["AXToolbar","AXButton","AXMenu","AXMenuBar","AXTextField","AXComboBox",
            "AXSheet","AXOutline","AXDrawer","AXTabGroup","AXPopover","AXSecureTextField","AXScrollBar","AXSlider",
            "AXListBox","AXCheckBox","AXRadioButton","AXImage","AXLink"]
        let side:Set<String>=["AXLandmarkNavigation","AXLandmarkSearch","AXLandmarkComplementary","AXDialog","AXSystemDialog","AXSearchField"]
        var pending=[(root,0,false)],seen=0,body=Result(),fallback=Result(),hasMain=false
        var partial=false
        while let (item,depth,insideMain)=pending.popLast() {
            if seen>=600 || ProcessInfo.processInfo.systemUptime-start>0.85 || body.bytes>=24000 {partial=true;break}
            seen+=1
            AXUIElementSetMessagingTimeout(item,0.045)
            guard depth<40,let role=axValue(item,kAXRoleAttribute) as? String,!rejected.contains(role),
                  axValue(item,"AXHidden") as? Bool != true,axValue(item,"AXProtectedContent") as? Bool != true else {continue}
            let sub=axValue(item,kAXSubroleAttribute) as? String ?? ""
            guard !side.contains(sub),!sub.localizedCaseInsensitiveContains("secure") else {continue}
            let main=insideMain || sub=="AXLandmarkMain" || role=="AXArticle" || sub=="AXDocumentArticle"
            if main {hasMain=true}
            if role=="AXTextArea" {
                // A ChatGPT composer is never transcript content.
                if kind=="TextEdit",let r=axRect(item),r.intersects(window.frame),let value=visibleRange(item) {
                    body.append(value);hasMain=true
                }
                continue
            }
            if role=="AXStaticText" || role=="AXHeading" {
                guard let r=axRect(item),!r.isEmpty,r.intersects(window.frame),
                      r.midY>window.frame.minY+30,window.frame.contains(CGPoint(x:r.midX,y:r.midY)),
                      axValue(item,"AXEditable") as? Bool != true else {continue}
                // Avoid partially hidden sidebars and underlying windows.
                let point=CGPoint(x:r.midX,y:r.midY)
                let hit=Thread.isMainThread ? VisibleWindow.receiver(at:point):DispatchQueue.main.sync { VisibleWindow.receiver(at:point) }
                guard hit==window.id else {continue}
                let line:String?
                if window.frame.contains(r) {line=axValue(item,kAXValueAttribute) as? String ?? axValue(item,kAXTitleAttribute) as? String}
                else {line=visibleRange(item);partial=true}
                guard let line else {continue}
                if main {body.append(line)}
                else if kind != "TextEdit" {fallback.append(line)}
                continue
            }
            if role=="AXGroup" {
                if axValue(item,"AXEditable") as? Bool==true {continue}
                let id=(axValue(item,"AXDOMIdentifier") as? String ?? axValue(item,"AXIdentifier") as? String ?? "").lowercased()
                if ["composer","prompt-textarea","prosemirror","password","search-field"].contains(where:id.contains) {continue}
            }
            if let rect=axRect(item),!rect.intersects(window.frame) {continue}
            let children=(axValue(item,kAXVisibleChildrenAttribute) as? [AXUIElement]).flatMap{$0.isEmpty ? nil:$0}
                ?? (axValue(item,kAXChildrenAttribute) as? [AXUIElement]) ?? []
            if children.count>160 {partial=true}
            for child in children.suffix(160).reversed() {pending.append((child,depth+1,main))}
        }
        guard !IsSecureEventInputEnabled(),let end=WindowFocus.focused(window),CFEqual(root,end) else {
            return Result(reason:"窗口发生变化，已丢弃这次读取")
        }
        var result=hasMain ? body:fallback
        result.partial = result.partial || partial || !hasMain
        if result.rows.isEmpty {result.reason="当前窗口没有提供可重排文字，请使用屏幕模式"}
        return result
    }
}
