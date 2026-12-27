import AppKit
import ScreenCaptureKit
import CoreImage
import ImageIO

final class Frames:NSObject, SCContentSharingPickerObserver, SCStreamOutput, SCStreamDelegate {
    private let picker = SCContentSharingPicker.shared
    private var stream:SCStream?
    private let work = DispatchQueue(label:"local.pocketmac.encoder",qos:.userInteractive)
    private let encoder = DispatchQueue(label:"local.pocketmac.jpeg",qos:.userInitiated)
    private let ci = CIContext(options:[.cacheIntermediates:false])
    private let rgb = CGColorSpace(name:CGColorSpace.sRGB)!
    // Encoder state is confined to work. Retain one buffer to refine still text, even
    // when ScreenCaptureKit has no new frame after a pinch or a quality change.
    private var mode="auto"
    private var detail=false
    private var parked=false
    private var lastBuffer:CVPixelBuffer?
    private weak var lastStream:SCStream?
    private var refinement:DispatchWorkItem?
    private var serial:UInt64=0
    private var policy=StreamPolicy()
    private var pacer=FramePacer()
    private var wake:DispatchWorkItem?
    private var motionUntil:TimeInterval=0
    private var now:TimeInterval {ProcessInfo.processInfo.systemUptime}
    func setPolicy(_ value:StreamPolicy) {
        work.async {
            guard self.policy != value else {return}
            self.policy=value;self.motionUntil=0
            self.redraw()
        }
    }
    func noteMotion() {
        let time=now
        work.async { self.motionUntil=time+Double(self.policy.motionMs)/1000 }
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
    var frame:((Data) -> Void)?
    var started:((CGDirectDisplayID?,Int,Int)->Void)?
    var stopped:((String)->Void)?
    func choose(screen:Bool) {
        guard !waiting,stream == nil else { return }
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
        cancelled = true;waiting = false
        let old = stream;stream = nil;requested=nil
        picker.remove(self);picker.isActive = false
        work.async {
            self.invalidate()
            self.pacer.full=false;self.motionUntil=0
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
    func setQuality(_ mode:String,detail:Bool) {
        work.async {
            let next=["fast","sharp"].contains(mode) ? mode : "auto"
            // Detail only affects future motion frames. All idle images already
            // have the same quality. A returning browser announces detail twice,
            // which must not cancel its preview or enqueue a duplicate 4K image.
            let changed=self.mode != next
            self.mode=next;self.detail=detail
            if changed {self.redraw()}
        }
    }
    static func encoding(mode:String,detail:Bool,still:Bool,moving:Bool=false,policy:StreamPolicy=StreamPolicy())->(CGFloat,Double) {
        if mode=="fast" {return (1440,0.68)}
        if still || mode=="sharp" {return (3840,still ? 0.96 : 0.91)}
        if detail && moving && policy.motionMs>0 {return (CGFloat(policy.motionSide),policy.motionQuality)}
        return detail ? (2880,0.88) : (1920,0.81)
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
        serial &+= 1;lastMotion=nil
        refinement?.cancel();refinement=nil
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
    static func regionFrame(_ buffer:CVPixelBuffer,rgb:CGColorSpace,mode:String,still:Bool,target:Target)->Data? {
        let width=CVPixelBufferGetWidth(buffer),height=CVPixelBufferGetHeight(buffer)
        let size=CGSize(width:width,height:height)
        guard CVPixelBufferGetPixelFormatType(buffer)==kCVPixelFormatType_32BGRA,
              let rect=crop(target.region,in:size),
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
        let limit=mode=="fast" ? 1440 : (still || mode=="sharp" ? 3840 : target.rule.maxSide)
        let longest=max(image.width,image.height)
        if longest>limit {
            let w=max(1,image.width*limit/longest),h=max(1,image.height*limit/longest)
            guard let bitmap=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
                                       space:rgb,bitmapInfo:flags.rawValue) else {return nil}
            bitmap.interpolationQuality = CGInterpolationQuality.high
            bitmap.draw(image,in:CGRect(x:0,y:0,width:w,height:h))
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
        let bytes:Data
        if still,mode != "fast",target.rule.lossless,
           image.width*image.height<=3_200_000,let png=write("public.png"),png.count<=1_600_000 {
            bytes=png
        } else {
            let quality=mode=="fast" ? 0.68 : max(still ? 0.96:0,target.rule.quality)
            guard let jpeg=write("public.jpeg",options:[kCGImageDestinationLossyCompressionQuality:quality] as CFDictionary) else {return nil}
            bytes=jpeg
        }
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
    static func desktop(_ buffer:CVPixelBuffer,ci:CIContext,rgb:CGColorSpace,encoding:(CGFloat,Double),fastHalfScale:Bool)->Data? {
        var source=CIImage(cvPixelBuffer:buffer)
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
        return ci.jpegRepresentation(of:source,colorSpace:rgb,options:[option:quality])
    }
    // Keep capture callbacks light. Encode only the newest source when both
    // the JPEG worker and one of the two network slots are available.
    private func drain() {
        guard !parked,wake==nil,let buffer=lastBuffer,let stream=lastStream else {return}
        let time=now
        switch pacer.step(now:time,fps:policy.maxFPS) {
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
            let quick=policy.fastHalfScale && (preview || (moving && detail)) && !still && mode=="auto"
            let settings=preview ? Self.previewEncoding(policy) :
                Self.encoding(mode:mode,detail:detail,still:still,moving:moving,policy:policy)
            encoder.async {
                let bytes:Data?=autoreleasepool {
                    if let selected {
                        return Self.regionFrame(buffer,rgb:self.rgb,mode:qualityMode,still:still,target:selected)
                    }
                    return Self.desktop(buffer,ci:self.ci,rgb:self.rgb,encoding:settings,fastHalfScale:quick)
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
                    if !still {
                        if selected != nil {self.lastMotion=packet}
                        self.scheduleRefinement()
                    }
                    DispatchQueue.main.async {
                        if self.stream===stream,self.requested==selected {self.frame?(packet)}
                        self.work.async {self.finished()}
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
            let rect = filter.contentRect
            guard rect.width > 1,rect.height > 1 else { self.stopped?("所选画面不可用");return }
            let cfg = SCStreamConfiguration()
            let scale = min(max(CGFloat(filter.pointPixelScale),1),3840/max(rect.width,rect.height))
            cfg.width = max(2,Int(rect.width*scale)/2*2)
            cfg.height = max(2,Int(rect.height*scale)/2*2)
            cfg.minimumFrameInterval = CMTime(value:1,timescale:30)
            cfg.capturesAudio = false;cfg.captureMicrophone = false
            cfg.showsCursor = true;cfg.queueDepth = 4
            cfg.ignoreShadowsSingleWindow = true
            cfg.pixelFormat = kCVPixelFormatType_32BGRA
            let new = SCStream(filter:filter,configuration:cfg,delegate:self)
            self.stream = new
            self.work.async {self.lastStream=new}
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
        lastBuffer=buffer
        guard !parked else {return}
        pacer.newSample()
        drain()
    }
}
