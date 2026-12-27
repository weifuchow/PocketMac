import CoreVideo
import CoreImage
import Foundation
import ImageIO

#if !RENDER_CHECK
@main
#endif
struct FrameQualityTest {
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
    static func benchmark(resuming:Bool=false)->String {
        guard let source=chart(),let rgb=CGColorSpace(name:CGColorSpace.sRGB) else {return "校准图创建失败"}
        let software=CommandLine.arguments.contains("--cpu")
        let ci=CIContext(options:[.cacheIntermediates:false,.useSoftwareRenderer:software])
        let opts=resuming ? [Frames.encoding(mode:"auto",detail:true,still:true), Frames.previewEncoding(StreamPolicy())] :
            [false,true].map{Frames.encoding(mode:"auto",detail:true,still:false,moving:$0)}
        var times=[[Double](),[Double]()],sizes=[0,0]
        var failed=false
        for j in 0..<44 {
            for i in [j%2,1-j%2] {
                autoreleasepool {
                    let start=ProcessInfo.processInfo.systemUptime
                    guard let bytes=Frames.desktop(source,ci:ci,rgb:rgb,encoding:opts[i],fastHalfScale:i==1 && StreamPolicy().fastHalfScale) else {failed=true;return}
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
        let bands=buffer(400,200)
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
        if CommandLine.arguments.contains("--bench") {print(benchmark())}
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
