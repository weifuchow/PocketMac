import AppKit

// Two normal apps with separate pids. Open Target, then Probe. No screen
// capture, network, special permissions, global input or event injection.
typealias Message = [String:Any]
@main final class WindowLab:NSObject,NSApplicationDelegate {
    static func main() {
        let app=NSApplication.shared,delegate=WindowLab()
        app.delegate=delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) {app.run()}
    }
    let panel=NSWindow(contentRect:NSRect(x:0,y:0,width:500,height:260),styleMask:[.titled,.closable],backing:.buffered,defer:false)
    let label=NSTextField(wrappingLabelWithString:"")
    let focus=WindowFocus()
    let display=CGDisplayBounds(CGMainDisplayID())
    var layers=[NSPanel]()
    var events=0
    var rev=0,waiting=false
    var targetID:CGWindowID?
    var result=[String]()
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
    func applicationDidFinishLaunching(_ notification:Notification) {
        let target=Bundle.main.bundleIdentifier=="local.pocketmac.windowtarget"
        panel.title=target ? "PocketMac Window Target" : "PocketMac Window Probe"
        // A normal Window menu lets the tester bring the lab to the front
        // explicitly, including when launched in the background.
        let bar=NSMenu(),appMenu=NSMenu(),windows=NSMenu(title:"Window")
        bar.addItem(withTitle:"PocketMac",action:nil,keyEquivalent:"").submenu=appMenu
        appMenu.addItem(withTitle:"Quit",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        bar.addItem(withTitle:"Window",action:nil,keyEquivalent:"").submenu=windows
        windows.addItem(withTitle:"Bring All to Front",action:#selector(NSApplication.arrangeInFront(_:)),keyEquivalent:"")
        NSApp.mainMenu=bar;NSApp.windowsMenu=windows
        panel.isReleasedWhenClosed=false
        label.frame=NSRect(x:18,y:12,width:464,height:target ? 66:184)
        label.font = .systemFont(ofSize:15)
        panel.contentView!.addSubview(label)
        panel.center()
        if target {
            label.stringValue="Only this lab window receives test taps."
            let editor=NSTextField(frame:NSRect(x:20,y:207,width:460,height:32))
            editor.placeholderString="Test editor"
            panel.contentView!.addSubview(editor)
            panel.initialFirstResponder=editor
            let hitTest=NSButton(title:"Check local hit",target:self,action:#selector(checkLocalHit(_:)))
            hitTest.frame=NSRect(x:340,y:7,width:142,height:30)
            label.frame=NSRect(x:18,y:38,width:464,height:42)
            panel.contentView!.addSubview(hitTest)
            for i in 0...1 {
                let button=NSButton(title:i==0 ? "Left · transparent" : "Right · blocked",target:self,action:#selector(clicked))
                button.bezelStyle = .regularSquare
                button.frame=NSRect(x:20+250*i,y:85,width:210,height:105)
                panel.contentView!.addSubview(button)
            }
        } else {
            let button=NSButton(title:"Test window switching",target:self,action:#selector(start))
            button.frame=NSRect(x:16,y:206,width:216,height:34)
            panel.contentView!.addSubview(button)
        }
        panel.makeKeyAndOrderFront(nil)
        if target {
            for i in 0...1 {
                let box=NSRect(x:panel.frame.minX+25+CGFloat(i)*250,y:panel.frame.midY-43,width:200,height:86)
                let layer=NSPanel(contentRect:box,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
                layer.isReleasedWhenClosed=false;layer.isOpaque=false;layer.hasShadow=false
                layer.level = .floating;layer.hidesOnDeactivate=false
                layer.backgroundColor=(i==0 ? NSColor.systemBlue:NSColor.systemRed).withAlphaComponent(0.25)
                layer.ignoresMouseEvents=i==0
                layer.orderFront(nil)
                layers.append(layer)
            }
            after { self.checkEditor() }
        }
    }
    // Query AppKit at the actual blue and red test points, without sending a
    // mouse event. A 66 pt non-key window exercises the extra Quartz surface.
    @objc func checkLocalHit(_ sender:NSButton) {
        guard sender.isEnabled else {return}
        sender.isEnabled=false
        label.stringValue="Checking…"
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        after {self.measureLocalHit(sender)}
    }
    private func measureLocalHit(_ sender:NSButton) {
        guard NSApp.isActive,NSApp.keyWindow === panel else {
            label.stringValue="Activate Target first";sender.isEnabled=true;return
        }
        let level=panel.level
        panel.level = .floating
        for layer in layers {layer.orderFront(nil)}
        let frame=NSRect(x:panel.frame.minX+8,y:panel.frame.minY+8,width:66,height:66)
        let helper=NSPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        helper.isReleasedWhenClosed=false;helper.level = .normal
        helper.backgroundColor=NSColor.systemBlue.withAlphaComponent(0.15)
        helper.isOpaque=false;helper.hasShadow=false;helper.ignoresMouseEvents=true
        helper.orderFront(nil)
        after {
            defer {helper.orderOut(nil);self.panel.level=level;sender.isEnabled=true}
            let pid=ProcessInfo.processInfo.processIdentifier
            guard NSApp.isActive,self.panel.isKeyWindow,let key=NSApp.keyWindow,key === self.panel else {
                self.label.stringValue="Target lost focus";return
            }
            let id=CGWindowID(key.windowNumber)
            let order=VisibleWindow.ordered()
            guard let w=order.first(where:{$0.pid==pid && $0.id==id}) else {
                self.label.stringValue="Missing Target";return
            }
            var outcomes=[String]()
            for fraction in [0.25,0.75,0.5] {
                let point=CGPoint(x:w.frame.minX+fraction*w.frame.width,y:w.frame.midY)
                let receiver=VisibleWindow.receiver(at:point)
                let raw=w.target(front:pid,windows:order,point:point,receiver:receiver)
                let local=w.localEditorHit(key:id,windows:order,point:point,receiver:receiver)
                let name:String
                if receiver==nil {name="nil"}
                else if receiver==id {name="key"}
                else if let i=self.layers.firstIndex(where:{CGWindowID($0.windowNumber)==receiver}) {name="overlay"+String(i)}
                else if let row=order.first(where:{$0.id==receiver}) {name=row.pid==pid ? "helper":"other@"+String(row.layer)}
                else {name="unknown"}
                outcomes.append(name+" "+raw.rawValue+" → "+local.rawValue)
            }
            self.label.stringValue="Blue: "+outcomes[0]+" · Red: "+outcomes[1]+"\nClear: "+outcomes[2]
        }
    }
    func checkEditor() {
        let pid=ProcessInfo.processInfo.processIdentifier
        guard panel.isKeyWindow, NSApp.isActive,let window=VisibleWindow.ordered().first(where:{
            $0.pid==pid && $0.id==CGWindowID(panel.windowNumber)
        }) else {label.stringValue="Test field not focused";return}
        let text=CGPoint(x:window.frame.midX,y:window.frame.maxY-222)
        let blank=CGPoint(x:window.frame.midX,y:window.frame.maxY-52)
        DispatchQueue.global(qos:.userInitiated).async {
            let field=WindowFocus.editable(at:text,pid:pid)
            let outside=WindowFocus.editable(at:blank,pid:pid)
            DispatchQueue.main.async {
                if self.events==0 {self.label.stringValue="Editable field: \(field) · Outside field: \(outside)"}
            }
        }
    }
    @objc func clicked(_ sender:NSButton) {
        events+=1
        label.stringValue="Received \(events) · \(sender.title)"
    }
    func report(_ line:String) {result.append(line);label.stringValue=result.joined(separator:"\n")}
    func after(_ run:@escaping ()->Void) {
        DispatchQueue.main.asyncAfter(deadline:.now()+0.75,execute:run)
    }
    @objc func start() {
        result=[];focus.clear()
        let targetURL=Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("PocketMac-WindowTarget.app").standardizedFileURL
        guard let app=NSRunningApplication.runningApplications(withBundleIdentifier:"local.pocketmac.windowtarget").first,
              app.bundleURL?.standardizedFileURL==targetURL,
              let row=focus.list(display).first(where:{$0["app"] as? String==app.localizedName}),
              let key=row["id"] as? String,
              let win=VisibleWindow.ordered().first(where:{$0.pid==app.processIdentifier && $0.available(on:display)}) else {
            report("Open WindowTarget from this test folder first.");return
        }
        targetID=win.id
        let list=VisibleWindow.ordered().filter{$0.pid==app.processIdentifier}.map{"\(Int($0.frame.width))pt @\($0.layer)"}
        report("AX: "+(AXIsProcessTrusted() ? "yes":"no")+" · Target: "+list.joined(separator:", "))
        if let error=focus.choose(key,on:display) {report(error);return}
        guard focus.targetPID==app.processIdentifier else {report("Wrong target");return}
        after {
            self.focus.refresh(self.display)
            self.probe("Initial")
            self.rev=self.focus.version
            self.report("Activate Probe via Finder to put Target in background.")
            self.waiting=true
        }
    }
    func applicationDidBecomeActive(_ notification:Notification) {
        guard waiting else {return}
        waiting=false
        after {
            self.focus.refresh(self.display)
            self.probe("Background")
            if let error=self.focus.choose("resume",on:self.display) {self.report(error);return}
            self.after {
                self.focus.refresh(self.display)
                self.probe("Resumed")
                self.report("Original packet after switch: "+self.check(0.25,self.rev).rawValue)
            }
        }
    }
    func check(_ fraction:Double,_ scope:Int)->VisibleWindow.Hit {
        guard let rect=focus.state(display)["rect"] as? [String:Double] else {return .missing}
        let x=rect["x"]!+fraction*rect["w"]!,y=rect["y"]!+rect["h"]!*0.5
        return focus.check(["scope":scope,"op":"down","x":x,"y":y],on:display)
    }
    func probe(_ title:String) {
        let order=VisibleWindow.ordered()
        guard let win=order.first(where:{$0.id==targetID}) else {report("No target");return}
        let results=[0.25,0.75].map { f -> String in
            let point=CGPoint(x:win.frame.minX+f*win.frame.width,y:win.frame.midY)
            let top=order.first(where:{$0.frame.contains(point)})?.id
            let hit=VisibleWindow.receiver(at:point)
            return check(f,focus.version).rawValue+" (rect \(top==win.id ? "self":"over"), hit \(hit==win.id ? "self":hit==nil ? "nil":"over"))"
        }
        report(title+" · "+results.joined(separator:" / "))
    }
}
