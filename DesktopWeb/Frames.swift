import AppKit
import ScreenCaptureKit
import CoreImage
import ImageIO
import Accelerate

// Window metadata has a top-left origin in the capture surface (not the
// desktop). Keep the rect and the buffer together all the way to ImageIO.
struct WindowSample {
    var pixels:CGRect?
    var native:CGSize?
    static func dimensions(_ size:CGSize,scale:CGFloat)->CGSize? {
        guard size.width.isFinite,size.height.isFinite,scale.isFinite,
              (2...32768).contains(size.width),(2...32768).contains(size.height),(1...4).contains(scale) else {return nil}
        let factor=min(scale,3840/max(size.width,size.height))
        return CGSize(width:max(2,min(3840,ceil(size.width*factor/2)*2)),height:max(2,min(3840,ceil(size.height*factor/2)*2)))
    }
    init(info:[SCStreamFrameInfo:Any],surface:CGSize) {
        func rect(_ key:SCStreamFrameInfo)->CGRect? {
            guard let d=info[key] as? NSDictionary,let r=CGRect(dictionaryRepresentation:d),
                  r.minX.isFinite,r.minY.isFinite,r.width.isFinite,r.height.isFinite,r.width>1,r.height>1 else {return nil}
            return r
        }
        guard let scale=info[.scaleFactor] as? CGFloat,(1...4).contains(scale),
              let bounds=rect(.contentRect),bounds.minX>=0,bounds.minY>=0 else {return}
        let screen=rect(.screenRect)
        if let screen {native=Self.dimensions(screen.size,scale:scale)}
        // Prefer points × backing scale. Some surfaces already report pixels.
        // Ambiguous data must never crop away a portion of the window.
        let limit=CGRect(origin:.zero,size:surface)
        for multiplier in [scale,CGFloat(1)] {
            let frame=bounds.applying(CGAffineTransform(scaleX:multiplier,y:multiplier))
            guard frame.maxX<=surface.width+1,frame.maxY<=surface.height+1 else {continue}
            if let screen,let factor=info[.contentScale] as? CGFloat,factor>0 {
                let expected=screen.size.applying(CGAffineTransform(scaleX:scale*factor,y:scale*factor))
                guard abs(expected.width-frame.width)<=3,abs(expected.height-frame.height)<=3 else {continue}
            }
            let clipped=frame.integral.intersection(limit)
            if clipped.width>=2,clipped.height>=2,clipped != limit {pixels=clipped}
            return
        }
    }
    // Small changes are handled in the encoder without reconfiguring SCK.
    // Wait for a settled resize before growing, or releasing a very large surface.
    func needsUpdate(_ actual:CGSize)->CGSize? {
        guard let native,actual.width>0,actual.height>0 else {return nil}
        let more=native.width>actual.width*1.04 || native.height>actual.height*1.04
        let muchLess=native.width*native.height<actual.width*actual.height*0.45
        return more || muchLess ? native:nil
    }
}

final class Frames:NSObject, SCContentSharingPickerObserver, SCStreamOutput, SCStreamDelegate {
    private let picker = SCContentSharingPicker.shared
    private var stream:SCStream?
    private let work = DispatchQueue(label:"local.pocketmac.encoder",qos:.userInteractive)
    private let encoder = DispatchQueue(label:"local.pocketmac.jpeg",qos:.userInitiated)
    private let ci = CIContext(options:[.cacheIntermediates:false])
    private let rgb = CGColorSpace(name:CGColorSpace.sRGB)!
    // Encoder state is confined to work. Retain the newest source for
    // refinement and at most one mobile reference for dependent packets.
    private var mode="auto"
    private var detail=false
    private var parked=false
    private var lastBuffer:CVPixelBuffer?
    private weak var lastStream:SCStream?
    private var singleWindow=false
    private var phoneSurface=false
    private var windowPixels:CGRect?
    private var pendingSize:CGSize?
    private var resizing=false
    private var resizeTask:DispatchWorkItem?
    private var resizeFailed=false
    var resized:((Int,Int)->Void)?
    private func clearResize() {
        resizeTask?.cancel();resizeTask=nil
        pendingSize=nil;resizing=false;resizeFailed=false;windowPixels=nil
    }
    private static func configuration(_ size:CGSize,window:Bool,phone:Bool)->SCStreamConfiguration {
        let cfg=SCStreamConfiguration()
        cfg.width=Int(size.width);cfg.height=Int(size.height)
        cfg.minimumFrameInterval=CMTime(value:1,timescale:phone ? 60:30)
        cfg.capturesAudio=false;cfg.captureMicrophone=false
        cfg.showsCursor=true;cfg.queueDepth=4
        cfg.ignoreShadowsSingleWindow=true
        if window {cfg.scalesToFit=false;cfg.preservesAspectRatio=true}
        cfg.pixelFormat=kCVPixelFormatType_32BGRA
        return cfg
    }
    // Only the original picker stream is updated. Never swap in a display
    // filter if the chosen window goes away or refuses a resize.
    private func debounceSize(_ requested:CGSize?,stream:SCStream) {
        guard !resizeFailed,!resizing,pendingSize != requested else {return}
        resizeTask?.cancel();resizeTask=nil;pendingSize=requested
        guard let requested else {return}
        let task=DispatchWorkItem { [weak self,weak stream] in
            guard let self,let stream,self.lastStream===stream,self.pendingSize==requested else {return}
            self.pendingSize=nil;self.resizeTask=nil
            guard !self.parked else {return}
            self.resizing=true
            stream.updateConfiguration(Self.configuration(requested,window:true,phone:self.phoneSurface)) { [weak self,weak stream] error in
                guard let self,let stream else {return}
                self.work.async {
                    guard self.lastStream===stream else {return}
                    self.resizing=false
                    if error != nil {self.resizeFailed=true;return}
                    DispatchQueue.main.async {
                        if self.stream===stream {self.resized?(Int(requested.width),Int(requested.height))}
                    }
                }
            }
        }
        resizeTask=task;work.asyncAfter(deadline:.now()+0.32,execute:task)
    }
    private var refinement:DispatchWorkItem?
    private var serial:UInt64=0
    private var policy=StreamPolicy()
    private var budget=DeliveryBudget()
    private var reference:PhonePatch?
    private var confirmed:UInt32?
    private var skippedUnconfirmed=false
    private var scrollCapable=false
    private var scrolling=false
    private var waitForBase:DispatchWorkItem?
    private var sentAt:TimeInterval=0
    func acknowledgeImage(id:UInt32,drawn:Bool) {
        work.async {
            if drawn {
                self.confirmed=id
                if self.reference?.id==id {self.skippedUnconfirmed=false}
            }
            else if self.reference?.id==id {
                let needsFull=self.reference?.chain != 0 || self.skippedUnconfirmed
                self.reference=nil;self.confirmed=nil
                if needsFull {self.redraw()}
            }
            if self.waitForBase != nil {
                self.waitForBase?.cancel();self.waitForBase=nil
                self.drain()
            }
        }
    }
    func resetBudget() {
        work.async {
            self.budget=DeliveryBudget()
            if self.phoneSurface {self.redraw(resuming:true)}
        }
    }
    func acknowledge(sent:TimeInterval,at time:TimeInterval) {
        work.async {
            guard self.mode=="auto",!self.parked else {return}
            self.budget.sample(sent:sent,now:time,policy:self.policy)
        }
    }
    private var pacer=FramePacer()
    private var wake:DispatchWorkItem?
    private var motionUntil:TimeInterval=0
    private var now:TimeInterval {ProcessInfo.processInfo.systemUptime}
    func setPolicy(_ value:StreamPolicy) {
        work.async {
            guard self.policy != value else {return}
            self.policy=value;self.motionUntil=0;self.budget=DeliveryBudget()
            self.redraw()
        }
    }
    func noteMotion(vertical:Bool=false) {
        let time=now
        work.async {
            self.scrolling=vertical
            self.motionUntil=time+Double(self.policy.motionMs)/1000
        }
    }
    func setFull(_ full:Bool) {
        work.async {
            self.pacer.full=full
            if !full {self.drain()}
        }
    }
    private var waiting = false
    private var wantsDisplay = false
    private var cancelled = true
    // Return a sequence number only for packets sent to a patch-aware peer.
    var frame:((Data,Bool) -> UInt32?)?
    var started:((CGDirectDisplayID?,Int,Int)->Void)?
    var stopped:((String)->Void)?
    private var requiredDisplay:CGDirectDisplayID?
    func choose(screen:Bool,requiredDisplay:CGDirectDisplayID?=nil) {
        guard !waiting,stream == nil else { return }
        self.requiredDisplay=requiredDisplay
        waiting = true;cancelled = false;wantsDisplay = screen
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = screen ? [.singleDisplay] : [.singleWindow]
        config.excludedBundleIDs = [Bundle.main.bundleIdentifier ?? "local.pocketmac.desktopweb"]
        config.allowsChangingSelectedContent = false
        picker.defaultConfiguration = config
        picker.add(self);picker.isActive = true
        picker.present(using: screen ? .display : .window)
    }
    func end() {
        cancelled = true;waiting = false;requiredDisplay=nil
        let old = stream;stream = nil;requested=nil
        picker.remove(self);picker.isActive = false
        work.async {
            self.invalidate()
            self.pacer.full=false;self.motionUntil=0;self.budget=DeliveryBudget()
            self.clearResize();self.singleWindow=false;self.phoneSurface=false
            self.lastBuffer=nil;self.lastStream=nil;self.target=nil;self.lastMotion=nil;self.parked=false
        }
        old?.stopCapture { _ in }
    }
    // Keep the system picker session and only the most recent source buffer.
    // While parked, skip motion and refinement encodes, including on idle desktops.
    func park(_ value:Bool) {
        work.async {
            guard self.parked != value else {return}
            self.parked=value
            // Resume from the newest retained capture. A small whole-display
            // preview is refined by the normal idle timer, even on a static Mac.
            self.redraw(resuming:!value)
        }
    }
    func setQuality(_ mode:String,detail:Bool,scroll:Bool=false) {
        work.async {
            let next=["fast","sharp"].contains(mode) ? mode : "auto"
            // Detail only affects future motion frames. All idle images already
            // have the same quality. A returning browser announces detail twice,
            // which must not cancel its preview or enqueue a duplicate 4K image.
            let changed=self.mode != next
            self.mode=next;self.detail=detail;self.scrollCapable=scroll
            if changed {self.budget=DeliveryBudget();self.redraw()}
        }
    }
    static func encoding(mode:String,detail:Bool,still:Bool,moving:Bool=false,policy:StreamPolicy=StreamPolicy())->(CGFloat,Double) {
        if mode=="fast" {return (1440,0.68)}
        if still || mode=="sharp" {return (3840,still ? 0.96 : 0.91)}
        if detail && moving && policy.motionMs>0 {return (CGFloat(policy.motionSide),policy.motionQuality)}
        return detail ? (2880,0.88) : (1920,0.81)
    }
    static func nativeEncoding(base:(CGFloat,Double),longest:Int,moving:Bool,policy:StreamPolicy)->(CGFloat,Double) {
        (max(CGFloat(longest),base.0),moving ? policy.motionQuality:max(0.87,base.1))
    }
    static func previewEncoding(_ policy:StreamPolicy)->(CGFloat,Double) {
        (CGFloat(policy.motionSide),policy.motionQuality)
    }
    struct Target:Equatable {
        let region:CGRect
        let scope:UInt32
        let rule:RenderRule
    }
    // Only requested is accessed on main. Actual rendering runs on work.
    private(set) var requested:Target?
    private var target:Target?
    private var lastMotion:Data?
    func setTarget(_ value:Target?) {
        guard requested != value else {return}
        requested=value
        work.async {
            self.target=value
            self.redraw()
        }
    }
    private func invalidate() {
        serial &+= 1;lastMotion=nil;reference=nil;confirmed=nil;skippedUnconfirmed=false
        refinement?.cancel();refinement=nil
        waitForBase?.cancel();waitForBase=nil;scrolling=false
        wake?.cancel();wake=nil;pacer.reset()
    }
    private func redraw(resuming:Bool=false) {
        invalidate()
        guard !parked,lastBuffer != nil else {return}
        pacer.pending = resuming ? FramePacer.resume(mode:mode,region:target != nil,policy:policy) : .still
        drain()
    }
    // Quartz uses a top-left origin. Round outward, keeping one-pixel borders,
    // but do not turn exact integer coordinates into extra rows by FP error.
    static func crop(_ rect:CGRect,in size:CGSize)->CGRect? {
        let x=max(0,floor(rect.minX*size.width+1e-7)),y=max(0,floor(rect.minY*size.height+1e-7))
        let right=min(size.width,ceil(rect.maxX*size.width-1e-7))
        let bottom=min(size.height,ceil(rect.maxY*size.height-1e-7))
        guard right>x,bottom>y else {return nil}
        return CGRect(x:x,y:y,width:right-x,height:bottom-y)
    }
    // Work directly on the top-left BGRA buffer. The provider borrows it
    // only until ImageIO has finished writing, before the deferred unlock.
    static func bitmap(_ buffer:CVPixelBuffer,rect:CGRect,rgb:CGColorSpace,limit:Int,quality:Double,
                       lossless:Bool=false,fast:Bool=false)->Data? {
        let width=CVPixelBufferGetWidth(buffer),height=CVPixelBufferGetHeight(buffer)
        guard CVPixelBufferGetPixelFormatType(buffer)==kCVPixelFormatType_32BGRA,
              limit>0,rect.width>=1,rect.height>=1,CGRect(x:0,y:0,width:width,height:height).contains(rect),
              CVPixelBufferLockBaseAddress(buffer,.readOnly)==kCVReturnSuccess else {return nil}
        defer {CVPixelBufferUnlockBaseAddress(buffer,.readOnly)}
        let stride=CVPixelBufferGetBytesPerRow(buffer)
        let flags=CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipFirst.rawValue))
        let color=CVImageBufferGetColorSpace(buffer)?.takeUnretainedValue() ?? rgb
        guard let ptr=CVPixelBufferGetBaseAddress(buffer),
              let provider=CGDataProvider(dataInfo:nil,data:ptr,size:stride*height,releaseData:{_,_,_ in}),
              let screen=CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,
                                 bytesPerRow:stride,space:color,bitmapInfo:flags,provider:provider,decode:nil,
                                 shouldInterpolate:true,intent:.defaultIntent),
              var image=screen.cropping(to:rect) else {return nil}
        let longest=max(image.width,image.height)
        if longest>limit {
            let w=max(1,image.width*limit/longest),h=max(1,image.height*limit/longest)
            guard let bitmap=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                                       space:rgb,bitmapInfo:flags.rawValue) else {return nil}
            var scaledFast=false
            if fast,let out=bitmap.data,color==rgb {
                let start=ptr.advanced(by:Int(rect.minY)*stride+Int(rect.minX)*4)
                var src=vImage_Buffer(data:start,height:vImagePixelCount(image.height),width:vImagePixelCount(image.width),rowBytes:stride)
                var dst=vImage_Buffer(data:out,height:vImagePixelCount(h),width:vImagePixelCount(w),rowBytes:bitmap.bytesPerRow)
                scaledFast=vImageScale_ARGB8888(&src,&dst,nil,vImage_Flags(kvImageNoFlags))==kvImageNoError
            }
            if !scaledFast {
                bitmap.interpolationQuality = .high
                bitmap.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
            }
            guard let scaled=bitmap.makeImage() else {return nil}
            image=scaled
        }
        func write(_ type:String,options:CFDictionary?=nil)->Data? {
            let data=NSMutableData()
            guard let destination=CGImageDestinationCreateWithData(data,type as CFString,1,nil) else {return nil}
            CGImageDestinationAddImage(destination,image,options)
            guard CGImageDestinationFinalize(destination) else {return nil}
            return data as Data
        }
        if lossless,image.width*image.height<=3_200_000,let png=write("public.png"),png.count<=1_600_000 {
            return png
        }
        return write("public.jpeg",options:[kCGImageDestinationLossyCompressionQuality:quality] as CFDictionary)
    }
    static func regionFrame(_ buffer:CVPixelBuffer,rgb:CGColorSpace,mode:String,still:Bool,target:Target)->Data? {
        let width=CVPixelBufferGetWidth(buffer),height=CVPixelBufferGetHeight(buffer)
        let size=CGSize(width:width,height:height)
        let limit=mode=="fast" ? 1440 : (still || mode=="sharp" ? 3840 : target.rule.maxSide)
        let quality=mode=="fast" ? 0.68 : max(still ? 0.96:0,target.rule.quality)
        guard let rect=crop(target.region,in:size),
              let bytes=bitmap(buffer,rect:rect,rgb:rgb,limit:limit,quality:quality,
                               lossless:still && mode != "fast" && target.rule.lossless) else {return nil}
        // PMR1 follows the existing epoch + sequence. Source and destination
        // rectangles travel with the image, never in a separate control packet.
        var packet=Data(capacity:bytes.count+32)
        for field in [UInt32(0x504D5231),target.scope,UInt32(width),UInt32(height),
                      UInt32(rect.minX),UInt32(rect.minY),UInt32(rect.width),UInt32(rect.height)] {
            var word=field.bigEndian
            withUnsafeBytes(of:&word){packet.append(contentsOf:$0)}
        }
        packet.append(bytes)
        return packet
    }
    static func desktop(_ buffer:CVPixelBuffer,ci:CIContext,rgb:CGColorSpace,encoding:(CGFloat,Double),fastHalfScale:Bool,windowPixels:CGRect?=nil,bitmapOnly:Bool=false)->Data? {
        let full=CGRect(x:0,y:0,width:CVPixelBufferGetWidth(buffer),height:CVPixelBufferGetHeight(buffer))
        let area=windowPixels.flatMap {full.contains($0) && $0.width>=2 && $0.height>=2 ? $0:nil} ?? full
        func fallback()->Data? {
            bitmap(buffer,rect:area,rgb:rgb,limit:Int(encoding.0),quality:encoding.1,fast:fastHalfScale)
        }
        if bitmapOnly {return fallback()}
        var source=CIImage(cvPixelBuffer:buffer)
        if let r=windowPixels,source.extent.contains(r),r.width>=2,r.height>=2 {
            let y=source.extent.height-r.maxY
            let area=CGRect(x:r.minX,y:y,width:r.width,height:r.height)
            source=source.cropped(to:area).transformed(by:CGAffineTransform(translationX:-area.minX,y:-area.minY))
        }
        let (width,quality)=encoding
        let dimension=max(source.extent.width,source.extent.height)
        if dimension>width {
            let factor=width/dimension
            // Exact 2:1 reduction can use a single bilinear sample per output
            // pixel. Other ratios and the still image keep the high-quality filter.
            let half=fastHalfScale && dimension==width*2
            source=source.transformed(by:CGAffineTransform(scaleX:factor,y:factor),highQualityDownsample:!half)
            source=source.cropped(to:CGRect(x:0,y:0,width:floor(source.extent.width),height:floor(source.extent.height)))
        }
        let option=CIImageRepresentationOption(rawValue:kCGImageDestinationLossyCompressionQuality as String)
        // Some IOSurfaces have no usable CI renderer. Retry the same
        // authorized pixels. A failed window must never become a desktop.
        guard let jpeg=ci.jpegRepresentation(of:source,colorSpace:rgb,options:[option:quality]),
              !jpeg.isEmpty else {return fallback()}
        return jpeg
    }
    // Keep capture callbacks light. Encode only the newest source when both
    // the JPEG worker and one of the two network slots are available.
    private func drain() {
        guard !parked,wake==nil,waitForBase==nil,let buffer=lastBuffer,let stream=lastStream else {return}
        let time=now
        let width=CVPixelBufferGetWidth(buffer),height=CVPixelBufferGetHeight(buffer)
        let pressure=mode=="auto" ? budget.tier(at:time):0
        let fps=policy.cadence(phone:phoneSurface,pixels:width*height,tier:pressure)
        let scroll=policy.phoneScroll && scrollCapable && scrolling && time<motionUntil && pressure==0
        // Wait briefly for a usable base instead of sending another large JPEG
        // one refresh ahead of the browser. Keep replacing the pending sample.
        if scroll,!pacer.busy,!pacer.full,pacer.pending == .motion,time>=pacer.next,
           let reference,reference.id != confirmed,
           reference.chain>0 || reference.id%4==0 {
            // Probe only one in four independent JPEGs until copying starts.
            // Non-translating video should not pay this delay on every frame.
            let deadline=min(sentAt+0.026,pacer.next+0.008)
            if deadline>time {
                let task=DispatchWorkItem { [weak self] in
                    self?.waitForBase=nil
                    self?.drain()
                }
                waitForBase=task
                work.asyncAfter(deadline:.now()+(deadline-time),execute:task)
                return
            }
        }
        switch pacer.step(now:time,fps:fps) {
        case .idle:return
        case .wait(let delay):
            let task=DispatchWorkItem { [weak self] in
                self?.wake=nil
                self?.drain()
            }
            wake=task
            work.asyncAfter(deadline:.now()+delay,execute:task)
        case .encode(let job):
            let still=job == .still,selected=target,generation=serial,qualityMode=mode
            let moving=time<motionUntil && policy.motionMs>0
            let preview=job == .preview
            let tier=job == .motion ? pressure:0
            let quick=policy.fastHalfScale && (tier>0 || preview || (moving && detail)) && !still && mode=="auto"
            let base=preview ? Self.previewEncoding(policy) :
                Self.encoding(mode:mode,detail:detail,still:still,moving:moving,policy:policy)
            // Keep the compact phone canvas at one size during touch and
            // idle refinement. Link pressure may still reduce resolution.
            let native=phoneSurface && tier==0 && !preview && mode=="auto" &&
                width*height<=2_600_000 && max(width,height)<=2400
            let settings=DeliveryBudget.limit(native ?
                Self.nativeEncoding(base:base,longest:max(width,height),moving:moving && !still,policy:policy):base,
                tier:tier,policy:policy)
            var effective=selected
            if tier>0, let rule=selected?.rule {
                let cap=DeliveryBudget.limit((CGFloat(rule.maxSide),rule.quality),tier:tier,policy:policy)
                var tuned=rule
                tuned.maxSide=Int(cap.0);tuned.quality=cap.1
                if let selected {effective=Target(region:selected.region,scope:selected.scope,rule:tuned)}
            }
            let region=effective,pixels=windowPixels
            let eligible=policy.phonePatches && phoneSurface && selected==nil && pixels==nil &&
                width*height<=2_600_000 && settings.0>=CGFloat(max(width,height)) && !preview && mode != "fast"
            // Some streams continuously emit identical complete samples.
            // Skip them even while waiting for the preceding paint ACK, so
            // the client has time to establish a base for the next edit.
            let previous=eligible && !still && (!moving || scroll) && tier==0 ? reference:nil
            let acknowledged=previous?.id==confirmed
            encoder.async {
                let update=previous?.update(for:buffer,rgb:self.rgb,confirmed:acknowledged,scroll:scroll) ?? .full
                if case .unchanged=update {
                    self.work.async {
                        if self.serial==generation,let previous,self.reference?.id==previous.id,
                           previous.id != self.confirmed {self.skippedUnconfirmed=true}
                        self.finished()
                    }
                    return
                }
                let bytes:Data?=autoreleasepool {
                    if case .patch(let delta)=update {return delta}
                    if let selected=region {
                        return Self.regionFrame(buffer,rgb:self.rgb,mode:qualityMode,still:still,target:selected)
                    }
                    // On native compact surfaces the bytes are already in
                    // BGRA. Avoid a GPU round trip after the CPU comparison.
                    if (native || eligible),pixels==nil,let jpeg=Self.bitmap(buffer,rect:CGRect(x:0,y:0,width:width,height:height),
                            rgb:self.rgb,limit:max(width,height),quality:settings.1) {return jpeg}
                    return Self.desktop(buffer,ci:self.ci,rgb:self.rgb,encoding:settings,fastHalfScale:quick,windowPixels:pixels)
                }
                self.work.async {
                    guard self.serial==generation,self.lastStream===stream else {self.finished();return}
                    guard let packet=bytes else {
                        self.pacer.encodingFailed(job)
                        self.finished()
                        return
                    }
                    guard still || selected==nil || packet != self.lastMotion else {
                        self.finished()
                        return
                    }
                    let patch=PhonePatch.baseID(packet) != nil
                    let refined=still || (patch && !scroll && previous?.refined==true)
                    if !refined {
                        if selected != nil {self.lastMotion=packet}
                        self.scheduleRefinement()
                    }
                    DispatchQueue.main.async {
                        let delivered:UInt32? = self.stream===stream && self.requested==selected ?
                            self.frame?(packet,job == .motion && qualityMode=="auto"):nil
                        self.work.async {
                            if self.serial==generation {
                                self.reference=nil;self.skippedUnconfirmed=false
                                if eligible,let id=delivered {
                                    self.sentAt=self.now
                                    self.reference=PhonePatch(source:buffer,id:id,
                                        fullBytes:patch ? (previous?.fullBytes ?? 0):packet.count,
                                        refined:refined,chain:patch ? (previous?.chain ?? 0)+1:0)
                                }
                            }
                            self.finished()
                        }
                    }
                }
            }
        }
    }
    private func finished() {
        pacer.busy=false
        drain()
    }
    private func scheduleRefinement() {
        refinement?.cancel()
        guard mode != "fast" else {return}
        let generation=serial
        let task=DispatchWorkItem { [weak self] in
            guard let self,self.serial==generation,self.pacer.pending==nil else {return}
            self.pacer.pending = .still
            self.drain()
        }
        refinement=task
        work.asyncAfter(deadline:.now()+Double(target?.rule.refineMs ?? policy.refineMs)/1000,execute:task)
    }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        DispatchQueue.main.async { if self.waiting { self.stopped?("已取消选择") } }
    }
    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        DispatchQueue.main.async { if self.waiting { self.stopped?("未能打开系统共享选择器") } }
    }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        DispatchQueue.main.async {
            guard self.waiting,!self.cancelled, stream == nil else { return }
            self.waiting = false
            let display:CGDirectDisplayID?
            if self.wantsDisplay,filter.style == .display,filter.includedDisplays.count == 1 {
                display = filter.includedDisplays[0].displayID
            } else if !self.wantsDisplay,filter.style == .window, filter.includedWindows.count == 1 {
                display = nil
            } else { self.stopped?("未选中单个屏幕或窗口");return }
            if let expected=self.requiredDisplay, display != expected || CGDisplayIsInMirrorSet(expected) != 0 ||
                CGDisplayIsActive(expected)==0 || CGDisplayIsMain(expected) != 0 {
                self.stopped?("未选中独立手机屏，已取消共享")
                return
            }
            self.open(filter,display:display,phone:self.requiredDisplay != nil)
        }
    }
    #if POCKETMAC_SCREEN_LAB
    // The opt-in lab may capture only a window it owns. No screen filter.
    func checkOwnWindow(_ window:SCWindow,number:Int,phone:Bool) {
        guard (window.owningApplication == nil || window.owningApplication?.processID==getpid()),number>0,window.windowID==UInt32(number),
              NSApp.window(withWindowNumber:number) != nil else {stopped?("测试窗口身份不符");return}
        open(SCContentFilter(desktopIndependentWindow:window),display:nil,phone:phone)
    }
    #endif
    private func open(_ filter:SCContentFilter,display:CGDirectDisplayID?,phone:Bool) {
        let rect = filter.contentRect
        guard rect.width > 1,rect.height > 1 else { self.stopped?("所选画面不可用");return }
        let scale = min(max(CGFloat(filter.pointPixelScale),1),3840/max(rect.width,rect.height))
        let displaySize=CGSize(width:max(2,Int(rect.width*scale)/2*2),height:max(2,Int(rect.height*scale)/2*2))
        let size=display == nil ? WindowSample.dimensions(rect.size,scale:CGFloat(filter.pointPixelScale)) ?? displaySize : displaySize
        let compact=phone && size.width*size.height<=2_600_000
        let cfg=Self.configuration(size,window:display == nil,phone:compact)
        let new = SCStream(filter:filter,configuration:cfg,delegate:self)
        self.stream = new
        self.work.async {
            self.clearResize();self.singleWindow=display==nil;self.phoneSurface=compact;self.lastStream=new
        }
        do {
            try new.addStreamOutput(self,type:.screen,sampleHandlerQueue:self.work)
            new.startCapture { [weak self,weak new] error in
                DispatchQueue.main.async {
                    guard let self, let new, self.stream === new else { return }
                    if let error { self.stopped?("采集未启动（错误 \((error as NSError).code)）");return }
                    self.started?(display,cfg.width,cfg.height)
                }
            }
        } catch { self.stopped?("未能接收屏幕画面") }
    }
    func stream(_ stream:SCStream,didStopWithError error:Error) {
        DispatchQueue.main.async { if self.stream === stream { self.stopped?("系统已停止共享") } }
    }
    func stream(_ stream:SCStream,didOutputSampleBuffer sample:CMSampleBuffer,of type:SCStreamOutputType) {
        guard type == .screen, sample.isValid,
              let items = CMSampleBufferGetSampleAttachmentsArray(sample,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]],
              let raw = items.first?[.status] as? Int, let status = SCFrameStatus(rawValue:raw) else { return }
        if status == .blank || status == .suspended || status == .stopped {
            DispatchQueue.main.async { if self.stream === stream { self.stopped?("画面已中断") } };return
        }
        guard status == .complete || status == .started, let buffer = sample.imageBuffer else { return }
        guard lastStream===stream else {return}
        if singleWindow,let info=items.first {
            let surface=CGSize(width:CVPixelBufferGetWidth(buffer),height:CVPixelBufferGetHeight(buffer))
            let window=WindowSample(info:info,surface:surface)
            windowPixels=window.pixels
            if !parked {debounceSize(window.needsUpdate(surface),stream:stream)}
        }
        lastBuffer=buffer
        guard !parked else {return}
        pacer.newSample()
        drain()
    }
}
