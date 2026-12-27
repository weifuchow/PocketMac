import AppKit

// Sizing adapted from Snug's ScreenFit (MIT, see THIRD_PARTY_NOTICES.md).
// Use the actual browser viewport, not a device/model table. Register one
// bounded mode per session. Neither a toolbar animation nor a remote packet
// can change a running display.
struct PhoneScreenPlan: Equatable {
    let width, height: Int
    var label:String { "\(width) × \(height)" }

    init(view:CGSize, widthFloor:Int=540) {
        let valid = view.width.isFinite && view.height.isFinite &&
            (200...4096).contains(view.width) && (200...4096).contains(view.height)
        let desiredRatio = valid ? min(3,max(1.0/3,view.height/view.width)) : 2
        let floorWidth=max(540,min(1100,widthFloor))
        // Reserve enough width even for a two-pane app on a tall phone.
        let ratio=min(desiredRatio,1920/CGFloat(floorWidth))
        let portrait = ratio >= 1
        let minWidth = portrait ? 540 : 800
        let minHeight = portrait ? 800 : 525
        let threshold = max(minWidth, Int(ceil(Double(minHeight)/ratio)))
        let limit = min(1920,Int(1920/ratio+1e-6),Int(sqrt(2_200_000/ratio))) & ~1
        let wanted = max(threshold, floorWidth)
        width = min(limit,((wanted+9)/10)*10)
        height = min(1920,2_200_000/width,Int((CGFloat(width)*ratio).rounded()))
    }
}

// All lifecycle transitions run on main. The helper never changes existing
// displays. It exits on pipe EOF (also when the parent crashes).
final class PhoneScreen {
    private let process = Process()
    private let lifetime = Pipe()
    private var stopped = false
    private(set) var display:CGDirectDisplayID?
    private var deadline:TimeInterval=0
    private var triedMode=false
    private var existing=Set<CGDirectDisplayID>()
    private var confirmedAt:TimeInterval?
    private var callback:((CGDirectDisplayID?) -> Void)?
    private(set) var plan:PhoneScreenPlan
    init(_ plan:PhoneScreenPlan) {self.plan=plan}

    private var independent:Bool {
        guard let display,display != 0,!existing.contains(display),process.isRunning,!stopped else {return false}
        return CGDisplayIsActive(display) != 0 && CGDisplayIsMain(display)==0 &&
            CGDisplayIsInMirrorSet(display)==0 && CGDisplayIsBuiltin(display)==0 &&
            CGDisplayVendorNumber(display)==0x504d
    }
    var canSend:Bool {independent}
    private func matches(_ mode:CGDisplayMode)->Bool {
        mode.width==plan.width && mode.height==plan.height &&
        mode.pixelWidth==2*plan.width && mode.pixelHeight==2*plan.height
    }
    var valid:Bool {
        guard independent,let display,let mode=CGDisplayCopyDisplayMode(display) else {return false}
        return matches(mode)
    }
    // Some Macs default to the 1× mode. Only the newly created, independent
    // screen may be configured, for this session and with an exact 2× match.
    private func selectHiDPI() {
        let options=[kCGDisplayShowDuplicateLowResolutionModes:kCFBooleanTrue] as CFDictionary
        guard independent,let display,
              let modes=CGDisplayCopyAllDisplayModes(display,options) as? [CGDisplayMode],
              let native=modes.first(where:matches) else {return}
        triedMode=true
        var transaction:CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&transaction) == .success else {return}
        guard independent,CGConfigureDisplayWithDisplayMode(transaction,display,native,nil) == .success else {
            CGCancelDisplayConfiguration(transaction);return
        }
        CGCompleteDisplayConfiguration(transaction,.forSession)
    }
    func start(executable:URL,ready:@escaping(CGDirectDisplayID?)->Void) {
        guard !stopped, callback==nil, !process.isRunning else {ready(nil);return}
        var ids=[CGDirectDisplayID](repeating:0,count:64)
        var count:UInt32=0
        guard CGGetOnlineDisplayList(64,&ids,&count) == .success,count>0,count<64 else {ready(nil);return}
        existing=Set(ids.prefix(Int(count)))
        // A rapid restart can race WindowServer removing the previous helper.
        guard !existing.contains(where:{CGDisplayVendorNumber($0)==0x504d}) else {ready(nil);return}
        let output=Pipe()
        process.executableURL=executable
        process.arguments=[String(plan.width),String(plan.height)]
        process.standardInput=lifetime;process.standardOutput=output
        process.standardError=FileHandle.nullDevice
        callback=ready
        do {try process.run()} catch {finish(nil);return}
        deadline=ProcessInfo.processInfo.systemUptime+5
        let handle=output.fileHandleForReading
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let bytes=handle.availableData
            let id=UInt32(String(decoding:bytes,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines))
            DispatchQueue.main.async { [weak self] in
                guard let self,!self.stopped else {return}
                self.display=id
            }
        }
        check()
    }
    private func check() {
        guard !stopped else {return}
        let time=ProcessInfo.processInfo.systemUptime
        if !process.isRunning || time>=deadline {finish(nil);return}
        if valid {
            if let since=confirmedAt,time-since>=0.3 {finish(display);return}
            if confirmedAt==nil {confirmedAt=time}
        } else {
            confirmedAt=nil
            if !triedMode,time>deadline-4 {selectHiDPI()}
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.10){[weak self] in self?.check()}
    }
    private func finish(_ id:CGDirectDisplayID?) {
        let notify=callback
        callback=nil
        if id==nil {stop()}
        notify?(id)
    }
    func stop() {
        guard !stopped else {return}
        stopped=true;callback=nil
        try? lifetime.fileHandleForWriting.close()
        let child=process
        if child.isRunning {
            DispatchQueue.main.asyncAfter(deadline:.now()+1) {if child.isRunning {child.terminate()}}
        }
    }
    deinit {stop()}
}

// Window placement uses global Quartz points. The public screen frame is in
// AppKit space and can have a negative origin on an extended desktop.
struct MobilePlacement {
    let original:CGRect
    let placed:CGRect

    static func workArea(display:CGRect,screen:CGRect,visible:CGRect)->CGRect? {
        guard !display.isEmpty,abs(display.width-screen.width)<1,
              abs(display.height-screen.height)<1,screen.contains(visible) else {return nil}
        let rect=CGRect(x:display.minX+visible.minX-screen.minX,y:display.minY+screen.maxY-visible.maxY,
                        width:visible.width,height:visible.height)
        guard display.contains(rect),rect.width>=300,rect.height>=240 else {return nil}
        return rect
    }
    static func workArea(on id:CGDirectDisplayID)->CGRect? {
        guard let screen=NSScreen.screens.first(where:{
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==id
        }) else {return nil}
        return workArea(display:CGDisplayBounds(id),screen:screen.frame,visible:screen.visibleFrame)
    }
    static func close(_ a:CGRect,_ b:CGRect)->Bool {
        abs(a.minX-b.minX)<3 && abs(a.minY-b.minY)<3 &&
            abs(a.width-b.width)<3 && abs(a.height-b.height)<3
    }
    // Shrink before crossing a display boundary, then expand to the available
    // work area. Some apps constrain sizes to character-cell multiples.
    @discardableResult static func apply(_ rect:CGRect,read:()->CGRect?,move:(CGPoint)->Void,size:(CGSize)->Void)->CGRect? {
        guard let current=read() else {return nil}
        let small=CGSize(width:min(current.width,rect.width),height:min(current.height,rect.height))
        if small != current.size {size(small)}
        move(rect.origin)
        size(rect.size)
        if let after=read(),after.origin != rect.origin {move(rect.origin)}
        return read()
    }
    enum Outcome {case placed(MobilePlacement),refused,restoreNeeded}
    static func transfer(to area:CGRect,read:()->CGRect?,move:(CGPoint)->Void,size:(CGSize)->Void)->Outcome {
        guard let before=read(),!before.isEmpty,!area.isEmpty else {return .refused}
        if let after=apply(area,read:read,move:move,size:size),
           area.contains(after),after.width>=area.width*0.90,after.height>=area.height*0.85 {
            return .placed(Self(original:before,placed:after))
        }
        if let restored=apply(before,read:read,move:move,size:size),close(before,restored) {return .refused}
        return .restoreNeeded
    }
    func shouldReturn(_ current:CGRect,on display:CGRect)->Bool {
        display.contains(current) && Self.close(current,placed)
    }
}
