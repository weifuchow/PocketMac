import CoreVideo
import ScreenCaptureKit
import CoreImage
import Foundation
import ImageIO

#if !RENDER_CHECK
@main
#endif
struct FrameQualityTest {
    static func checkPressure() {
        var budget=DeliveryBudget()
        let policy=StreamPolicy()
        let moving=Frames.nativeEncoding(base:(1920,0.81),longest:2050,moving:true,policy:policy)
        let text=Frames.nativeEncoding(base:(3840,0.96),longest:2050,moving:false,policy:policy)
        precondition(moving == (2050,policy.motionQuality) && text == (3840,0.96))
        precondition(policy.cadence(phone:false,pixels:100,tier:0)==30)
        precondition(policy.cadence(phone:true,pixels:1080*2050,tier:0)==60)
        precondition(policy.cadence(phone:true,pixels:1080*2050,tier:1)==30)
        precondition(policy.cadence(phone:true,pixels:1080*2050,tier:2)==24)
        precondition(policy.cadence(phone:true,pixels:1960*3800,tier:0)==30)
        precondition(StreamPolicy(maxFPS:20).cadence(phone:true,pixels:100,tier:0)==20)
        precondition(StreamPolicy(phoneFPS:40).cadence(phone:true,pixels:100,tier:0)==40)
        func sample(_ sent:Double,_ delay:Double)->Int {
            let now=sent+delay
            budget.sample(sent:sent,now:now,policy:policy)
            return budget.tier(at:now)
        }
        precondition(sample(0,0.12)==0 && sample(0.10,0.12)==0 && sample(0.2,0.12)==1)
        precondition(sample(0.3,0.12)==1 && sample(0.4,0.12)==1 && sample(0.5,0.12)==2)
        for i in 1...11 {precondition(sample(1+Double(i)/30,0.022)==2)}
        precondition(sample(1.4,0.022)==1)
        precondition(budget.tier(at:3)==0)
        precondition(sample(4,0.10)==0)
        precondition(DeliveryBudget.limit((1920,0.81),tier:1,policy:policy)==(1920,0.77))
        precondition(DeliveryBudget.limit((2880,0.88),tier:2,policy:policy)==(1440,0.71))
        precondition(DeliveryBudget.limit((2880,0.88),tier:2,policy:StreamPolicy(adaptive:false))==(2880,0.88))
        precondition(DeliveryBudget.limit((1200,0.69),tier:2,policy:policy)==(1200,0.69))
        print("Paint ACK: transient spikes, two pressure tiers, recovery, expiry, opt-out and per-app caps passed")
    }
    static func checkPacing() {
        var clock=FramePacer()
        clock.pending = .motion
        precondition(clock.step(now:1,fps:30) == .encode(.motion))
        for n in 1...120 {
            clock.pending = .motion
            precondition(clock.step(now:1+Double(n)/120,fps:30) == .idle)
        }
        clock.busy=false;clock.full=true
        precondition(clock.step(now:3,fps:30) == .idle)
        clock.full=false
        precondition(clock.step(now:3,fps:30) == .encode(.motion))
        clock.busy=false
        precondition(clock.step(now:4,fps:30) == .idle)
        for fps in [15,24,30] {
            clock.reset()
            var starts=[Double]()
            for n in 0..<1200 {
                let time=Double(n)/120
                clock.pending = .motion
                if clock.step(now:time,fps:fps) == .encode(.motion) {
                    starts.append(time)
                    clock.busy=false
                }
            }
            precondition(abs(starts.count-fps*10)<=1)
            precondition(zip(starts,starts.dropFirst()).allSatisfy {$1-$0 >= 0.89/Double(fps)})
        }
        clock.pending = .still
        precondition(clock.step(now:11,fps:30) == .encode(.still))
        clock.pending = .motion
        clock.reset()
        precondition(clock.busy && clock.pending==nil)
        clock.busy=false
        precondition(clock.step(now:12,fps:30) == .idle)
        clock.pending = .motion
        precondition(clock.step(now:12,fps:30) == .encode(.motion))
        clock.pending = .still;clock.busy=false
        guard case .wait(let remaining)=clock.step(now:12.01,fps:30) else {fatalError()}
        precondition(remaining>0 && remaining<1.0/30)
        precondition(clock.step(now:12.05,fps:30) == .encode(.still))
        for mode in ["fast","auto","sharp"] {
            for still in [false,true] {
                for detail in [false,true] {
                    let normal=Frames.encoding(mode:mode,detail:detail,still:still)
                    let tuned=Frames.encoding(mode:mode,detail:detail,still:still,moving:true)
                    precondition(tuned==(mode=="auto" && !still && detail ? (1920,0.81) : normal))
                }
            }
        }
        precondition(Frames.encoding(mode:"auto",detail:true,still:false,moving:true,policy:StreamPolicy(motionMs:0))==(2880,0.88))
        let profile=StreamPolicy(motionSide:1600,motionQuality:0.76)
        precondition(Frames.previewEncoding(profile)==(1600,0.76))
        var resume=FramePacer()
        resume.full=true
        resume.pending=FramePacer.resume(mode:"auto",region:false,policy:profile)
        resume.newSample()
        precondition(resume.step(now:5,fps:30) == .idle)
        resume.full=false
        precondition(resume.step(now:5,fps:30) == .encode(.preview))
        resume.busy=false;resume.pending = .still
        precondition(resume.step(now:5.2,fps:30) == .encode(.still))
        resume.encodingFailed(.still);precondition(resume.pending==nil)
        resume.encodingFailed(.preview);precondition(resume.pending == .still)
        resume.newSample();resume.encodingFailed(.preview);precondition(resume.pending == .motion)
        for mode in ["sharp","fast","auto"] {
            precondition(FramePacer.resume(mode:mode,region:true,policy:profile) == .still)
            precondition(FramePacer.resume(mode:mode,region:false,policy:StreamPolicy(resumePreview:false)) == .still)
            if mode != "auto" {precondition(FramePacer.resume(mode:mode,region:false,policy:profile) == .still)}
        }
        print("Pacer: 120 Hz input at 15/24/30 fps, saturated link, resume, refinement, invalidation and quality overrides passed")
    }
    // Offline calibration image. Never opens a display or reads user content.
    private static func chart()->CVPixelBuffer? {
        var raw:CVPixelBuffer?
        guard CVPixelBufferCreate(nil,3840,2160,kCVPixelFormatType_32BGRA,nil,&raw)==kCVReturnSuccess,
              let source=raw else {return nil}
        let width=CVPixelBufferGetWidth(source),height=CVPixelBufferGetHeight(source)
        CVPixelBufferLockBaseAddress(source,[])
        let row=CVPixelBufferGetBytesPerRow(source),base=CVPixelBufferGetBaseAddress(source)!
        for y in 0..<height {
            let pixels=base.advanced(by:row*y).assumingMemoryBound(to:UInt32.self)
            for x in 0..<width {
                let ink=y%36<21 && x%17<13 && (x/17+y/36)%23<18 && (x%17<2 || y%36<2 || (x+2*y)%19<4)
                pixels[x]=ink ? 0xff344052 : (x<700 ? 0xffeaf3fc : 0xfffefefe)
            }
        }
        CVPixelBufferUnlockBaseAddress(source,[])
        return source
    }
    static func benchmark(resuming:Bool=false,pressure:Bool=false)->String {
        guard let source=chart(),let rgb=CGColorSpace(name:CGColorSpace.sRGB) else {return "校准图创建失败"}
        let software=CommandLine.arguments.contains("--cpu")
        let ci=CIContext(options:[.cacheIntermediates:false,.useSoftwareRenderer:software])
        let opts=pressure ? [(CGFloat(1920),0.81),DeliveryBudget.limit((1920,0.81),tier:2,policy:StreamPolicy())] : resuming ? [Frames.encoding(mode:"auto",detail:true,still:true), Frames.previewEncoding(StreamPolicy())] :
            [false,true].map{Frames.encoding(mode:"auto",detail:true,still:false,moving:$0)}
        var times=[[Double](),[Double]()],sizes=[0,0]
        var failed=false
        for j in 0..<44 {
            for i in [j%2,1-j%2] {
                autoreleasepool {
                    let start=ProcessInfo.processInfo.systemUptime
                    guard let bytes=Frames.desktop(source,ci:ci,rgb:rgb,encoding:opts[i],fastHalfScale:(pressure || i==1) && StreamPolicy().fastHalfScale,bitmapOnly:software) else {failed=true;return}
                    let ms=(ProcessInfo.processInfo.systemUptime-start)*1000
                    let image=CGImageSourceCreateWithData(bytes as CFData,nil)!
                    let props=CGImageSourceCopyPropertiesAtIndex(image,0,nil) as! [CFString:Any]
                    precondition(props[kCGImagePropertyPixelWidth] as? Int == Int(opts[i].0))
                    if j>=4 {times[i].append(ms);sizes[i]+=bytes.count}
                }
                if failed {return "无法编码校准图"}
            }
        }
        return (0...1).map { i in
            let t=times[i].sorted()
            return String(format:"%.0f · %.2f / %.2f ms · %d B",
                          Double(opts[i].0),(t[19]+t[20])/2,t[37],sizes[i]/t.count)
        }.joined(separator:"  |  ")
    }
    #if RENDER_CHECK
    // Compare only the motion JPEG setting on the same high-frequency grid.
    // Rotate the order across iterations. Keep a single sample per level for
    // the WebKit playback test, outside the timed loop.
    static func compareMotion()->[(quality:Double,bytes:Data,p50:Double,p95:Double,error:Double)] {
        guard let source=chart(),let rgb=CGColorSpace(name:CGColorSpace.sRGB) else {return []}
        let ci=CIContext(options:[.cacheIntermediates:false])
        let qualities=[0.81,0.77,0.74,0.70]
        let count=qualities.count
        let opts=qualities.map { Frames.encoding(mode:"auto",detail:true,still:false,moving:true,
                                                 policy:StreamPolicy(motionQuality:$0)) }
        var samples=Array(repeating:Data(),count:count)
        var times=Array(repeating:[Double](),count:count)
        for j in 0..<44 {
            for k in 0..<count {
                let i=(k+j)%count
                let ok=autoreleasepool { () -> Bool in
                    let start=ProcessInfo.processInfo.systemUptime
                    guard let data=Frames.desktop(source,ci:ci,rgb:rgb,encoding:opts[i],fastHalfScale:true) else {return false}
                    let elapsed=1000*(ProcessInfo.processInfo.systemUptime-start)
                    if j>=4 {times[i].append(elapsed)}
                    if j==4 {samples[i]=data}
                    return true
                }
                if !ok {return []}
            }
        }
        let size=1920*1080
        let rect=CGRect(x:0,y:0,width:1920,height:1080)
        var reference=[UInt8](repeating:0,count:size*4)
        let scaled=CIImage(cvPixelBuffer:source).transformed(by:CGAffineTransform(scaleX:0.5,y:0.5),highQualityDownsample:false)
        reference.withUnsafeMutableBytes { ptr in
            ci.render(scaled,toBitmap:ptr.baseAddress!,rowBytes:1920*4,bounds:rect,format:.RGBA8,colorSpace:rgb)
        }
        return qualities.indices.compactMap { i in
            guard let decoded=CIImage(data:samples[i]),decoded.extent==rect else {return nil}
            var colors=[UInt8](repeating:0,count:size*4)
            colors.withUnsafeMutableBytes { ptr in
                ci.render(decoded,toBitmap:ptr.baseAddress!,rowBytes:1920*4,bounds:rect,format:.RGBA8,colorSpace:rgb)
            }
            var total=0
            for n in stride(from:0,to:size*4,by:4) {
                for j in n..<n+3 {total+=abs(Int(colors[j])-Int(reference[j]))}
            }
            let t=times[i].sorted()
            return (qualities[i],samples[i],(t[19]+t[20])/2,t[37],Double(total)/Double(size*3))
        }
    }
    #endif
    static func checkRegions(){
        let display=CGRect(x:-1920,y:130,width:1920,height:1080)
        let frame=CGRect(x:-1880,y:174,width:500,height:900)
        let panel=CGRect(x:-1930,y:900,width:460,height:370)
        let wrapped=RenderRule.region(window:frame,popup:panel,display:display)!
        precondition(Frames.crop(wrapped,in:CGSize(width:3840,height:2160))==CGRect(x:0,y:88,width:1080,height:2072))
        precondition(RenderRule.region(window:frame,popup:nil,display:.zero)==nil)
        precondition(Frames.crop(CGRect(x:3,y:1,width:2,height:2),in:display.size)==nil)
        let rect=RenderRule.region(window:frame,popup:nil,display:display)!
        precondition(Frames.crop(rect,in:CGSize(width:3840,height:2160))==CGRect(x:80,y:88,width:1000,height:1800))
        let rgb=CGColorSpace(name:CGColorSpace.sRGB)!
        func buffer(_ w:Int,_ h:Int)->CVPixelBuffer {
            var raw:CVPixelBuffer?
            precondition(CVPixelBufferCreate(nil,w,h,kCVPixelFormatType_32BGRA,nil,&raw)==kCVReturnSuccess)
            let result=raw!
            CVPixelBufferLockBaseAddress(result,[])
            let address=CVPixelBufferGetBaseAddress(result)!
            let step=CVPixelBufferGetBytesPerRow(result)
            for y in 0..<h {
                let line=address.advanced(by:y*step).assumingMemoryBound(to:UInt32.self)
                line.initialize(repeating:y<h/4 ? 0xffff0000 : 0xff0000ff,count:w)
            }
            CVPixelBufferUnlockBaseAddress(result,[])
            return result
        }
        func pixel(_ b:CVPixelBuffer,_ x:Int,_ y:Int) {
            CVPixelBufferLockBaseAddress(b,[])
            let p=CVPixelBufferGetBaseAddress(b)!+CVPixelBufferGetBytesPerRow(b)*y+x*4
            p.storeBytes(of:UInt32(0xff00ff00),as:UInt32.self)
            CVPixelBufferUnlockBaseAddress(b,[])
        }
        let original=buffer(401,203),edited=buffer(401,203)
        precondition(PhonePatch.bounds(original,edited) == .zero)
        for (x,y) in [(0,0),(400,0),(0,202),(400,202),(110,45),(230,83)] {
            let b=buffer(401,203)
            pixel(b,x,y)
            let r=PhonePatch.bounds(original,b)!
            precondition(r.contains(CGPoint(x:x,y:y)) && r.width<=32 && r.height==1)
        }
        pixel(edited,62,101);pixel(edited,200,120)
        let changed=PhonePatch.bounds(original,edited)!
        precondition(changed.contains(CGPoint(x:62,y:101)) && changed.contains(CGPoint(x:200,y:120)))
        let base=PhonePatch(source:original,id:55,fullBytes:6000,refined:true,chain:0)
        precondition(base.update(for:original,rgb:rgb,confirmed:false) == .unchanged)
        precondition(base.update(for:edited,rgb:rgb,confirmed:false) == .full)
        guard case .patch(let patch)=base.update(for:edited,rgb:rgb,confirmed:true) else {fatalError("missing patch")}
        precondition(PhonePatch.baseID(patch)==55 && patch[32]==137)
        precondition(PhonePatch(source:original,id:56,fullBytes:100,refined:true,chain:0).update(for:edited,rgb:rgb,confirmed:true) == .full)
        precondition(PhonePatch(source:original,id:57,fullBytes:6000,refined:true,chain:48).update(for:edited,rgb:rgb,confirmed:true) == .full)
        pixel(edited,0,0);pixel(edited,400,202)
        precondition(PhonePatch.bounds(original,edited)==nil && PhonePatch.bounds(original,buffer(400,200))==nil)
        print("Patch: edge pixels, odd strides, disconnected edits, PNG identity, byte/area limits and full refresh passed")
        // The stationary gutters deliberately contain non-uniform colours.
        // They must survive a scroll in either direction unchanged.
        func page(_ dy:Int)->CVPixelBuffer {
            let b=buffer(401,403)
            CVPixelBufferLockBaseAddress(b,[])
            let a=CVPixelBufferGetBaseAddress(b)!,stride=CVPixelBufferGetBytesPerRow(b)
            for y in 17..<383 {
                let row=(a+y*stride).assumingMemoryBound(to:UInt32.self)
                for x in 75..<385 {row[x]=0xff000000 | UInt32((y-dy+500)*719+x)}
            }
            CVPixelBufferUnlockBaseAddress(b,[])
            return b
        }
        let page0=page(0),ref=PhonePatch(source:page0,id:73,fullBytes:200000,refined:true,chain:0)
        for dy in [-64,-13,-1,1,13,64] {
            let next=page(dy)
            let edit=PhonePatch.change(page0,next,scroll:true)!
            precondition(edit.area==CGRect(x:75,y:17,width:310,height:366) && edit.shift==dy)
            precondition(edit.strip.height==CGFloat(abs(dy)) && edit.strip.minY==CGFloat(dy>0 ? 17:383+dy))
            precondition(ref.update(for:next,rgb:rgb,confirmed:false,scroll:true) == .full)
            precondition(ref.update(for:next,rgb:rgb,confirmed:true) == .full)
            guard case .patch(let bytes)=ref.update(for:next,rgb:rgb,confirmed:true,scroll:true) else {fatalError("missing scroll")}
            precondition(PhonePatch.isScroll(bytes) && PhonePatch.baseID(bytes)==73 && bytes[36]==137)
            let stripe=CGImageSourceCreateWithData(bytes.dropFirst(36) as CFData,nil)!
            let pic=CGImageSourceCreateImageAtIndex(stripe,0,nil)!
            precondition(pic.width==310 && pic.height==abs(dy))
            pixel(next,300,238)
            precondition(ref.update(for:next,rgb:rgb,confirmed:true,scroll:true) == .full)
        }
        precondition(ref.update(for:page(110),rgb:rgb,confirmed:true,scroll:true) == .full)
        print("Scroll: six displacements, stationary gutters, unconfirmed/unsupported bases, PNG rows, corrupt middle and large jump passed")
        let bands=buffer(400,200)
        let surface=CGSize(width:400,height:200)
        var info:[SCStreamFrameInfo:Any]=[.scaleFactor:NSNumber(value:2.0),.contentScale:NSNumber(value:1.0),
            .screenRect:CGRect(x:-1400,y:20,width:100,height:15).dictionaryRepresentation,
            .contentRect:CGRect(x:21,y:5,width:100,height:15).dictionaryRepresentation]
        let slot=WindowSample(info:info,surface:surface)
        let wanted=CGRect(x:42,y:10,width:200,height:30)
        precondition(slot.pixels==wanted && slot.needsUpdate(surface)==wanted.size)
        info[.contentRect]=wanted.dictionaryRepresentation
        precondition(WindowSample(info:info,surface:surface).pixels==wanted)
        info[.contentRect]=CGRect(x:0,y:0,width:999,height:999).dictionaryRepresentation
        precondition(WindowSample(info:info,surface:surface).pixels==nil)
        precondition(WindowSample(info:[:],surface:surface).needsUpdate(surface)==nil)
        precondition(WindowSample.dimensions(CGSize(width:2001,height:1400),scale:2)?.width==3840)
        precondition(WindowSample.dimensions(CGSize(width:201,height:91),scale:1)==CGSize(width:202,height:92))
        precondition(WindowSample.dimensions(CGSize(width:100,height:0),scale:1)==nil)
        let ci=CIContext(options:[.useSoftwareRenderer:true])
        guard let jpg=Frames.desktop(bands,ci:ci,rgb:rgb,encoding:(3840,0.96),fastHalfScale:false,windowPixels:slot.pixels),
              let file=CGImageSourceCreateWithData(jpg as CFData,nil),let cropped=CGImageSourceCreateImageAtIndex(file,0,nil)
            else {fatalError("single-window JPEG failed")}
        precondition(cropped.width==200 && cropped.height==30)
        var sample=[UInt8](repeating:0,count:4)
        sample.withUnsafeMutableBytes { ptr in
            let ctx=CGContext(data:ptr.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                              space:rgb,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.draw(cropped,in:CGRect(x:0,y:0,width:1,height:1))
        }
        precondition(sample[0]>235 && sample[2]<15)
        print("Single-window: 1×/2× metadata, negative display, resize, invalid bounds, JPEG orientation and colour passed")
        func encoded(_ image:CVPixelBuffer,_ target:Frames.Target,mode:String="auto",still:Bool=true)->Data {
            Frames.regionFrame(image,rgb:rgb,mode:mode,still:still,target:target)!
        }
        func read(_ packet:Data)->CGImage {
            let source=CGImageSourceCreateWithData(packet.dropFirst(32) as CFData,nil)!
            return CGImageSourceCreateImageAtIndex(source,0,nil)!
        }
        let target=Frames.Target(region:CGRect(x:0.105,y:0.05,width:0.502,height:0.15),scope:1337,rule:RenderRule())
        let shot=encoded(bands,target)
        let fields=(0..<8).map { n in shot[n*4..<(n+1)*4].reduce(UInt32(0)){($0 << 8) | UInt32($1)} }
        precondition(fields==[0x504D5231,1337,400,200,42,10,201,30])
        let image=read(shot)
        precondition(shot[32]==137 && image.width==201 && image.height==30)
        var pixel=[UInt8](repeating:0,count:4)
        pixel.withUnsafeMutableBytes { ptr in
            let ctx=CGContext(data:ptr.baseAddress,width:1,height:1,bitsPerComponent:8,bytesPerRow:4,
                              space:rgb,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
            ctx.draw(image,in:CGRect(x:0,y:0,width:1,height:1))
        }
        precondition(pixel[0]>250 && pixel[2]<5)
        precondition(encoded(bands,target,still:false)[32]==255)
        let source=buffer(3840,2160)
        if CommandLine.arguments.contains("--bench") {
            print("Uncongested vs sustained pressure",benchmark(pressure:true))
            print("Focus vs scrolling",benchmark())
        }
        if CommandLine.arguments.contains("--resume-bench") {print("Resume: "+benchmark(resuming:true))}
        let large=Frames.Target(region:rect,scope:4,rule:RenderRule())
        if CommandLine.arguments.last=="--chart" {
            let dir=URL(fileURLWithPath:".build",isDirectory:true)
            try! encoded(source,large,still:false).write(to:dir.appendingPathComponent("motion.pmr"))
            try! encoded(source,large).write(to:dir.appendingPathComponent("still.pmr"))
        }
        let fast=read(encoded(source,large,mode:"fast"))
        let normal=read(encoded(source,large,still:false))
        let full=read(encoded(source,large))
        precondition(fast.height==1440 && full.width==1000 && full.height==1800 && normal.height==1800)
        var cap=RenderRule();cap.maxSide=1200;cap.lossless=false
        let tuned=Frames.Target(region:rect,scope:5,rule:cap)
        precondition(read(encoded(source,tuned,still:false)).height==1200 && encoded(source,tuned)[32]==255)
        let giant=Frames.Target(region:CGRect(x:0,y:0,width:1,height:1),scope:7,rule:RenderRule())
        let whole=encoded(source,giant)
        precondition(whole[32]==255)
        if CommandLine.arguments.last=="--chart" {
            // Headerless desktop JPEG used to test the compatibility path.
            try! whole.dropFirst(32).write(to:URL(fileURLWithPath:".build/desktop.jpg"))
            for longSide in [1920,2880] {
                var rule=RenderRule()
                rule.maxSide=longSide
                let smaller=Frames.Target(region:giant.region,scope:7,rule:rule)
                try! encoded(source,smaller,still:false).dropFirst(32).write(to:URL(fileURLWithPath:".build/desk\(longSide).jpg"))
            }
        }
        print("PMR1: multi-display, protruding panel, origin, edge rounding, native 1000 × 1800, fast 1440, live cap 1200, PNG/JPEG fallback passed")
    }
    static func main() {
        checkPacing()
        checkPressure()
        checkRegions()
        for detail in [false, true] {
            for still in [false, true] {
                let fast = Frames.encoding(mode: "fast", detail: detail, still: still)
                precondition(fast == (1440, 0.68))
                let sharp = Frames.encoding(mode: "sharp", detail: detail, still: still)
                precondition(sharp == (3840, still ? 0.96 : 0.91))
                let auto = Frames.encoding(mode: "auto", detail: detail, still: still)
                if still {
                    precondition(auto == (3840, 0.96))
                } else if detail {
                    precondition(auto == (2880, 0.88))
                } else {
                    precondition(auto == (1920, 0.81))
                }
            }
        }
        print("All 12 combinations of mode, detail and still-frame encoding passed.")
    }
}
