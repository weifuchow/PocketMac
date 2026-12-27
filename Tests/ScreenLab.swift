import AppKit
import ScreenCaptureKit
import ImageIO

// Opt-in integration check. No Web server, other app, desktop filter, input
// injection or saved frames. The overlay and the window are both ours.
@main @MainActor final class ScreenLab:NSObject,NSApplicationDelegate {
    static func main() {
        let app=NSApplication.shared
        guard !NSScreen.screens.isEmpty else {print("未连接图形桌面，未创建显示器");exit(1)}
        let lab=ScreenLab()
        #if LAB_UI
        app.setActivationPolicy(.regular)
        #else
        app.setActivationPolicy(.prohibited)
        #endif
        app.delegate=lab
        withExtendedLifetime(lab) {app.run()}
    }
    private var screen:PhoneScreen?
    private let capture=Frames()
    private var target:NSWindow?
    private var cover:NSWindow?
    private var stage=0
    private var finishing=false
    private var scale=1.0
    private var area=CGRect.zero
    private var restore:MobilePlacement?
    private var originHeight:CGFloat=0
    private var animation:Timer?
    private var benchmarkStart:TimeInterval=0
    private var elapsed:[Double]=[]
    private var lastPaint=0
    private var drawnBytes=0,scrollFrames=0
    private var fullSize=CGSize.zero
    private var frameToken:Int?
    private var clock:TimeInterval {ProcessInfo.processInfo.systemUptime}
    private func flip(_ r:CGRect)->CGRect {
        CGRect(x:r.minX,y:originHeight-r.maxY,width:r.width,height:r.height)
    }

    #if LAB_UI
    private let panel=LabPanel()
    #endif
    private let watchdog=DispatchWorkItem {exit(2)}
    private var lastRead=""
    func log(_ line:String) {
        print(line)
        #if LAB_UI
        panel.log(line)
        #endif
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        #if LAB_UI
        panel.close={ [weak self] in self?.screen?.stop() }
        panel.begin={ [weak self] in self?.begin() }
        panel.acknowledge={ [weak self] id,drawn in self?.capture.acknowledgeImage(id:id,drawn:drawn) }
        panel.pressure={ [weak self] full in self?.capture.setFull(full) }
        panel.painted={ [weak self] sent,now in self?.capture.acknowledge(sent:sent,at:now) }
        panel.result={ [weak self] values in
            guard let self else {return}
            self.frameToken=values[0]
            self.check(width:values[1],height:values[2],rgba:Array(values.suffix(3)))
        }
        panel.show()
        #else
        begin()
        #endif
    }
    private func online()->[CGDirectDisplayID]? {
        var ids=[CGDirectDisplayID](repeating:0,count:64),count:UInt32=0
        guard CGGetOnlineDisplayList(64,&ids,&count) == .success,count>0,count<64 else {return nil}
        return Array(ids.prefix(Int(count)))
    }
    private func begin() {
        DispatchQueue.global().asyncAfter(deadline:.now()+26,execute:watchdog)
        log("正在检查显示环境…")
        guard let main=NSScreen.screens.first else {finish("未连接图形桌面，未创建显示器");return}
        DispatchQueue.main.asyncAfter(deadline:.now()+22){self.finish("等待测试帧超时，阶段 \(self.stage) · \(self.lastRead)")}
        if CommandLine.arguments.contains("--window-only") {test(main);return}
        guard let before=online(),!before.contains(where:{CGDisplayVendorNumber($0)==0x504d}) else {
            finish("已有 PocketMac 扩展屏或无法确认列表，已停止");return
        }
        log("初始屏数 \(before.count) · 无遗留手机屏")
        let screen=PhoneScreen(PhoneScreenPlan(view:CGSize(width:390,height:740)))
        self.screen=screen
        let executable=Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("PhoneDisplay")
        screen.start(executable:executable) { [weak self] id in
            guard let self else {return}
            guard let id,let panel=NSScreen.screens.first(where:{
                ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==id
            }) else {self.finish("独立 2× 屏不可用，未捕获其他屏幕");return}
            self.log("已验证独立扩展屏 \(screen.plan.label) @ 2×")
            self.test(panel)
        }
    }
    private func box(_ w:CGFloat,_ h:CGFloat)->CGRect {
        CGRect(x:floor(area.midX-w/2),y:floor(area.midY-h/2),width:w,height:h)
    }
    private func window(_ frame:CGRect,_ color:NSColor)->NSWindow {
        let window=NSWindow(contentRect:frame,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        window.backgroundColor=color;window.hasShadow=false
        window.ignoresMouseEvents=true;window.orderFrontRegardless()
        return window
    }
    private func test(_ panel:NSScreen) {
        scale=panel.backingScaleFactor;area=panel.visibleFrame
        let initial=box(300,410)
        let w=window(initial,.blue)
        target=w
        if let id=screen?.display,let primary=NSScreen.screens.first,let safe=MobilePlacement.workArea(on:id) {
            originHeight=primary.frame.maxY
            let before=CGRect(x:floor(primary.visibleFrame.midX)-150,y:floor(primary.visibleFrame.midY)-205,width:300,height:410)
            w.orderOut(nil)
            w.setFrame(before,display:false)
            guard MobilePlacement.close(w.frame,before),primary.frame.contains(w.frame) else {finish("初始位置校验未通过");return}
            let result=MobilePlacement.transfer(to:safe,read:{self.flip(w.frame)},
                move:{w.setFrameTopLeftPoint(NSPoint(x:$0.x,y:self.originHeight-$0.y))},
                size:{w.setContentSize($0)})
            guard case .placed(let p)=result,MobilePlacement.close(p.placed,safe) else {finish("移入未通过");return}
            restore=p
            fullSize=CGSize(width:safe.width*scale,height:safe.height*scale)
            log("移入并铺满可用区域 \(Int(safe.width)) × \(Int(safe.height))")
            w.setFrame(initial,display:true);w.orderFrontRegardless()
        } else if screen != nil {finish("无法计算安全区域");return}
        let n=w.windowNumber
        guard n>0,w.screen==panel else {finish("校验窗口未出现在指定屏幕");return}
        capture.stopped={ [weak self] error in self?.finish(error) }
        capture.frame={ [weak self] data,_ in
            #if LAB_UI
            return self?.panel.showFrame(data)
            #else
            self?.verify(data);return nil
            #endif
        }
        capture.started={ [weak self] _,w,h in self?.log("已启动独立窗口捕获 \(w) × \(h)") }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45){self.lookup(n,attempt:0)}
    }
    private func lookup(_ n:Int,attempt:Int) {
        guard !finishing else {return}
        SCShareableContent.getCurrentProcessShareableContent { [weak self] content,error in
            let selected=content?.windows.first(where:{$0.windowID==UInt32(n)})
            DispatchQueue.main.async {
                guard let self,!self.finishing else {return}
                guard let selected else {
                    if attempt<10 {
                        DispatchQueue.main.asyncAfter(deadline:.now()+0.15){self.lookup(n,attempt:attempt+1)}
                    } else {
                        self.finish("未返回自有窗口 · \((error as NSError?)?.code ?? 0) · \(content?.windows.count ?? 0) 个候选")
                    }
                    return
                }
                guard let window=self.target,window.windowNumber==n,NSApp.window(withWindowNumber:n)===window else {self.finish("目标已改变");return}
                let filter=SCContentFilter(desktopIndependentWindow:selected)
                guard filter.contentRect.width>1,filter.contentRect.height>1 else {
                    if attempt<12 {
                        DispatchQueue.main.asyncAfter(deadline:.now()+0.2){self.lookup(n,attempt:attempt+1)}
                    } else {self.finish("系统窗口尺寸持续为空")}
                    return
                }
                self.capture.checkOwnWindow(selected,number:n,phone:self.screen != nil)
            }
        }
    }
    private func verify(_ data:Data) {
        guard !finishing,target != nil,let file=CGImageSourceCreateWithData(data as CFData,nil),
              let image=CGImageSourceCreateImageAtIndex(file,0,nil),
              let center=image.cropping(to:CGRect(x:image.width/2-4,y:image.height/2-4,width:8,height:8)) else {return}
        var rgba=[UInt8](repeating:0,count:4)
        rgba.withUnsafeMutableBytes { bytes in
            let ctx=CGContext(data:bytes.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                              space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)
            ctx?.draw(center,in:CGRect(x:0,y:0,width:1,height:1))
        }
        check(width:image.width,height:image.height,rgba:rgba.map(Int.init))
    }
    private func check(width:Int,height:Int,rgba:[Int]){
        guard !finishing,let target else {return}
        lastRead="\(width) × \(height) · RGB \(rgba)"
        if rgba[0]>180 && rgba[1]<60 && rgba[2]<60 {finish("捕获了遮挡层");return}
        switch stage {
        case 0 where rgba[2]>160 && rgba[1]<80:
            log("首帧通过 · \(width) × \(height)")
            stage=1
            cover=window(box(320,430),.red)
            DispatchQueue.main.asyncAfter(deadline:.now()+0.3) {
                guard !self.finishing else {return}
                target.backgroundColor = .green;target.display()
            }
        case 1 where rgba[1]>160 && rgba[2]<80:
            log("遮挡后仍收到测试窗口颜色变化")
            stage=2;cover?.orderOut(nil)
            target.setFrame(box(480,320),display:true);target.backgroundColor = .cyan
        case 2 where rgba[1]>160 && rgba[2]>160 && abs(Double(width)-480*scale)<3 && abs(Double(height)-320*scale)<3:
            log("横向改尺寸后捕获 \(width) × \(height)")
            stage=3;target.setFrame(box(240,360),display:true);target.backgroundColor = .yellow
        case 3 where rgba[0]>160 && rgba[1]>160 && rgba[2]<80 && abs(Double(width)-240*scale)<3 && abs(Double(height)-360*scale)<3:
            log("纵向改尺寸后捕获 \(width) × \(height)")
            guard let restore else {finish(nil);return}
            stage=4;target.setFrame(flip(restore.placed),display:true)
            target.backgroundColor = .systemIndigo
            let scene=ScrollScene(frame:target.contentView!.bounds)
            target.contentView=scene
            animation=Timer.scheduledTimer(withTimeInterval:1.0/60,repeats:true){ [weak scene,weak self] _ in
                MainActor.assumeIsolated {
                    // Exercise the encoder's gesture policy, with no mouse
                    // or keyboard events injected into the desktop.
                    if self?.stage==11 || self?.stage==12 {self?.capture.noteMotion(vertical:true)}
                    scene?.needsDisplay=true
                }
            }
        case 4 where abs(Double(width)-fullSize.width)<3 && abs(Double(height)-fullSize.height)<3:
            measure(30)
        case 5,6,11,12:
            let stamp=frameToken ?? (lastPaint+1)
            if clock-benchmarkStart>0.45,stamp>lastPaint,
               abs(Double(width)-fullSize.width)<3,abs(Double(height)-fullSize.height)<3 {
                elapsed.append(clock)
                #if LAB_UI
                if panel.copiedRows {scrollFrames+=1}
                drawnBytes += panel.patchBytes>0 ? panel.patchBytes:panel.fullBytes
                #endif
            }
            lastPaint=stamp
        #if LAB_UI
        case 8 where rgba[1]>195 && rgba[0]<80 && rgba[2]<80:
            guard panel.patchBytes>0 && panel.fullBytes>panel.patchBytes else {finish("未收到绿色局部更新");return}
            log("整帧 \(panel.fullBytes) B · 局部 \(panel.patchBytes) B")
            stage=9
            DispatchQueue.main.asyncAfter(deadline:.now()+0.18) { [weak self] in
                guard let self,!self.finishing,let view=self.target?.contentView as? ScrollScene else {return}
                view.marker = .blue;view.needsDisplay=true
            }
        case 9 where rgba[2]>190 && rgba[0]<80 && rgba[1]<70:
            guard panel.patchBytes>0 else {finish("连续更新回退整帧");return}
            log("两次局部变色和 WebKit 画面确认通过")
            stage=10
            DispatchQueue.main.asyncAfter(deadline:.now()+0.18) { [weak self] in
                guard let self,!self.finishing,let view=self.target?.contentView as? ScrollScene else {return}
                self.panel.breakNextBase=true
                view.marker = .magenta;view.needsDisplay=true
            }
        case 10 where rgba[0]>185 && rgba[1]<85 && rgba[2]>185:
            guard panel.rejectedBrokenBase,panel.patchBytes==0 else {finish("未验证底图失配恢复");return}
            log("失配更新已拒绝，整帧恢复后回读品红色")
            finish(nil)
        #endif
        default:break
        }
    }
    private func measure(_ rate:Int,gesture:Bool=false,reuse:Bool=false) {
        stage=reuse ? 12:(gesture ? 11:(rate==30 ? 5:6))
        elapsed=[];drawnBytes=0;scrollFrames=0
        (target?.contentView as? ScrollScene)?.pixelAligned=gesture
        capture.setQuality("auto",detail:false,scroll:true)
        capture.setPolicy(StreamPolicy(phoneFPS:rate,phoneScroll:reuse))
        benchmarkStart=clock
        DispatchQueue.main.asyncAfter(deadline:.now()+3.45) {
            guard !self.finishing else {return}
            let times=self.elapsed
            guard times.count>3 else {self.finish("连续绘制不足 · \(times.count) 帧");return}
            let gaps=zip(times,times.dropFirst()).map{Int((($1-$0)*1000).rounded())}.sorted()
            let fps=Double(times.count)/(self.clock-self.benchmarkStart-0.45)
            var line=String(format:"%d%@ · %.1f fps · P95 %d ms",rate,reuse ? " 复用":(gesture ? " 滑动":" 档"),fps,gaps[Int(ceil(Double(gaps.count)*0.95))-1])
            if self.drawnBytes>0 {line+=" · \(self.drawnBytes/times.count) B/帧"}
            self.log(line)
            if rate==30 {self.measure(60);return}
            #if LAB_UI
            if !gesture {self.measure(60,gesture:true);return}
            if !reuse {self.measure(60,gesture:true,reuse:true);return}
            self.log("滚动复用 \(self.scrollFrames)/\(times.count) 帧")
            guard self.scrollFrames>0,self.panel.verifiedCopy else {self.finish("未验证滚动画面复用");return}
            guard let view=self.target?.contentView as? ScrollScene else {self.finish("没有测试场景");return}
            self.animation?.invalidate();self.stage=7
            view.frozen=true;view.needsDisplay=true
            DispatchQueue.main.asyncAfter(deadline:.now()+0.75) {
                guard !self.finishing else {return}
                self.stage=8;view.marker = .green;view.needsDisplay=true
            }
            #else
            self.finish(nil)
            #endif
        }
    }
    private func finish(_ error:String?) {
        guard !finishing else {return}
        finishing=true
        if target != nil {capture.end()}
        animation?.invalidate()
        cover?.orderOut(nil);target?.orderOut(nil)
        var error=error
        if let target,let restore {
            if let back=MobilePlacement.apply(restore.original,read:{self.flip(target.frame)},
                move:{target.setFrameTopLeftPoint(NSPoint(x:$0.x,y:self.originHeight-$0.y))},
                size:{target.setContentSize($0)}),MobilePlacement.close(back,restore.original) {
                log("测试窗口已还原位置和尺寸")
            } else {error="未还原测试窗口"}
        }
        let id=screen?.display
        if let error {log("未通过 · "+error)}
        screen?.stop()
        confirmStop(id,error,attempt:0)
    }
    private func confirmStop(_ id:CGDirectDisplayID?,_ error:String?,attempt:Int) {
        let removed=id.map{ id in online()?.contains(id)==false && !NSScreen.screens.contains(where:{
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value==id
        }) } ?? true
        if !removed && attempt<28 {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.2){self.confirmStop(id,error,attempt:attempt+1)}
            return
        }
        watchdog.cancel()
        if let id {
            if removed {log("已移除扩展屏 · 当前屏数 \(online()?.count ?? 0)")}
            else {log("未确认移除 · 屏数 \(online()?.count ?? 0) · 活跃 \(CGDisplayIsActive(id))")}
        }
        #if LAB_UI
        panel.complete(removed && error==nil ? "通过 · 实屏、遮挡、缩放与 WebKit 回读":"自检未全部通过")
        #else
        if !removed {exit(2)}
        if error != nil {exit(1)}
        print("已通过 · 测试窗口及临时显示器已退出");exit(0)
        #endif
    }
}

// A constant-speed scrolling pattern, rendered in a real AppKit window.
// Count acknowledged full-size paints, not capture callbacks.
@MainActor private final class ScrollScene:NSView {
    var frozen=false,pixelAligned=false
    var marker:NSColor?
    override var isOpaque:Bool {true}
    override func draw(_ dirtyRect:NSRect){
        let time=ProcessInfo.processInfo.systemUptime
        NSColor(calibratedRed:0.075,green:0.105,blue:0.18,alpha:1).setFill()
        bounds.fill()
        let position=CGFloat((time*180).truncatingRemainder(dividingBy:96))
        let offset:CGFloat=frozen ? 0:(pixelAligned ? (position*2).rounded()/2:position)
        for i in -1...Int(bounds.height/96)+1 {
            let y=CGFloat(i)*96+offset
            NSColor(calibratedRed:0.14,green:0.19,blue:0.3,alpha:1).setFill()
            NSBezierPath(roundedRect:CGRect(x:22,y:y,width:bounds.width-44,height:82),xRadius:14,yRadius:14).fill()
            NSColor.systemTeal.setFill()
            NSBezierPath(ovalIn:CGRect(x:42,y:y+22,width:38,height:38)).fill()
            ("PocketMac  /  WebKit" as NSString).draw(at:NSPoint(x:100,y:y+44),
                withAttributes:[.font:NSFont.boldSystemFont(ofSize:18),.foregroundColor:NSColor.white])
            ("独立扩展屏    文字与滚动测试" as NSString).draw(at:NSPoint(x:100,y:y+19),
                withAttributes:[.font:NSFont.systemFont(ofSize:16),.foregroundColor:NSColor.lightGray])
        }
        if let marker {
            marker.setFill()
            NSBezierPath(roundedRect:CGRect(x:bounds.midX-35,y:bounds.midY-13,width:70,height:26),xRadius:7,yRadius:7).fill()
        }
    }
}
