import CoreVideo
import CoreGraphics
import Foundation

// A patch depends on one positively acknowledged, native-size image. Comparing
// real BGRA rows is intentional: a capture callback can be skipped under
// backpressure, so a single sample's dirty rects are insufficient.
struct PhonePatch {
    let source:CVPixelBuffer
    let id:UInt32
    let fullBytes:Int
    let refined:Bool
    let chain:Int
    static let magic:UInt32=0x504D4431 // PMD1
    static let scrollMagic:UInt32=0x504D5331 // PMS1
    static func isScroll(_ data:Data)->Bool {
        data.count>36 && data.withUnsafeBytes { $0.loadUnaligned(as:UInt32.self).bigEndian==scrollMagic }
    }
    static func baseID(_ data:Data)->UInt32? {
        guard data.count>32 else {return nil}
        return data.withUnsafeBytes { bytes in
            let tag=bytes.loadUnaligned(as:UInt32.self).bigEndian
            guard tag==magic || tag==scrollMagic else {return nil}
            return bytes.loadUnaligned(fromByteOffset:4,as:UInt32.self).bigEndian
        }
    }

    struct Change:Equatable {
        let area:CGRect
        let shift:Int
        var strip:CGRect {
            if shift==0 {return area}
            let h=CGFloat(abs(shift))
            return CGRect(x:area.minX,y:shift>0 ? area.minY:area.maxY-h,width:area.width,height:h)
        }
    }
    static func bounds(_ old:CVPixelBuffer,_ new:CVPixelBuffer)->CGRect? {
        change(old,new,scroll:false)?.area
    }
    // nil means refresh the entire image. An empty area means no change.
    static func change(_ old:CVPixelBuffer,_ new:CVPixelBuffer,scroll:Bool)->Change? {
        let w=CVPixelBufferGetWidth(new),h=CVPixelBufferGetHeight(new)
        if old === new {return Change(area:.zero,shift:0)}
        guard w==CVPixelBufferGetWidth(old),h==CVPixelBufferGetHeight(old),
              w>0,h>0,w*h<=2_600_000,
              CVPixelBufferGetPixelFormatType(new)==kCVPixelFormatType_32BGRA,
              CVPixelBufferGetPixelFormatType(old)==kCVPixelFormatType_32BGRA,
              CVImageBufferGetColorSpace(old)?.takeUnretainedValue()==CVImageBufferGetColorSpace(new)?.takeUnretainedValue(),
              CVPixelBufferLockBaseAddress(old,.readOnly)==kCVReturnSuccess else {return nil}
        defer {CVPixelBufferUnlockBaseAddress(old,.readOnly)}
        guard CVPixelBufferLockBaseAddress(new,.readOnly)==kCVReturnSuccess else {return nil}
        defer {CVPixelBufferUnlockBaseAddress(new,.readOnly)}
        guard let a=CVPixelBufferGetBaseAddress(old),let b=CVPixelBufferGetBaseAddress(new) else {return nil}
        let sa=CVPixelBufferGetBytesPerRow(old),sb=CVPixelBufferGetBytesPerRow(new)
        func different(_ y:Int)->Bool {memcmp(a+y*sa,b+y*sb,w*4) != 0}
        if !scroll && h>=8 && different(h/8) && different(h-1-h/8) {return nil}
        var top=0,bottom=h
        while top<h && !different(top) {top+=1}
        guard top<h else {return Change(area:.zero,shift:0)}
        while bottom>top+1 && !different(bottom-1) {bottom-=1}
        guard scroll || (bottom-top)*2<=h else {return nil}
        // Bound the entire edit, excluding stationary columns and toolbars.
        // Tighten the edges to a pixel so a fixed adjacent pane is never moved.
        var left=w,right=0
        let limit=min(w*h/6,180_000)
        for y in top..<bottom where different(y) {
            let p=a+y*sa,q=b+y*sb
            if left>0 && memcmp(p,q,left*4) != 0 {
                var x=0
                while x+16<=left && memcmp(p+x*4,q+x*4,64)==0 {x+=16}
                while x<left && memcmp(p+x*4,q+x*4,4)==0 {x+=1}
                left=x
            }
            if right<w && memcmp(p+right*4,q+right*4,(w-right)*4) != 0 {
                var x=w
                while x>=right+16 && memcmp(p+(x-16)*4,q+(x-16)*4,64)==0 {x-=16}
                while x>right && memcmp(p+(x-1)*4,q+(x-1)*4,4)==0 {x-=1}
                right=x
            }
            if !scroll && (right-left)*(bottom-top)>limit {return nil}
        }
        let width=right-left,height=bottom-top
        guard width>0 else {return nil}
        let rect=CGRect(x:left,y:top,width:width,height:height)
        if width*height<=limit && height*2<=h {return Change(area:rect,shift:0)}
        guard scroll,width>=32,height>=64 else {return nil}

        // Find a vertical displacement using a few informative rows. A match
        // is only a hint: check every byte to be reused before sending it.
        let distance=min(160,height/4,limit/width)
        guard distance>0 else {return nil}
        func matches(_ y:Int,_ dy:Int)->Bool {
            memcmp(a+(y-dy)*sa+left*4,b+y*sb+left*4,width*4)==0
        }
        let step=max(1,(height-2*distance)/20)
        var probes=[Int]()
        for y in stride(from:top+distance,to:bottom-distance,by:step) where different(y) {
            probes.append(y)
            if probes.count==5 {break}
        }
        guard !probes.isEmpty else {return nil}
        var attempts=0
        for magnitude in 1...distance {
            for dy in [magnitude,-magnitude] where probes.allSatisfy({matches($0,dy)}) {
                // Limit comparisons on repetitive backgrounds. A false
                // negative costs one full frame, never an incorrect copy.
                attempts+=1
                guard attempts<=3 else {return nil}
                let from=top+max(0,dy),to=bottom+min(0,dy)
                if (from..<to).allSatisfy({matches($0,dy)}) {
                    return Change(area:rect,shift:dy)
                }
            }
        }
        return nil
    }
    enum Update:Equatable {case unchanged,full,patch(Data)}
    func update(for current:CVPixelBuffer,rgb:CGColorSpace,confirmed:Bool,scroll:Bool=false)->Update {
        guard let edit=Self.change(source,current,scroll:scroll && confirmed) else {return .full}
        let r=edit.area
        if r == .zero {return .unchanged}
        guard confirmed,chain<48,
              let payload=Frames.bitmap(current,rect:edit.strip,rgb:rgb,limit:3840,quality:0.95,lossless:true),
              payload.first==137,(payload.count+36)*4 < fullBytes*3 else {return .full}
        var header=[edit.shift==0 ? Self.magic:Self.scrollMagic,id,
                    UInt32(CVPixelBufferGetWidth(current)),UInt32(CVPixelBufferGetHeight(current)),
                    UInt32(r.minX),UInt32(r.minY),UInt32(r.width),UInt32(r.height)]
        if edit.shift != 0 {header.append(UInt32(bitPattern:Int32(edit.shift)))}
        var data=Data(capacity:payload.count+header.count*4)
        for n in header {
            var value=n.bigEndian
            withUnsafeBytes(of:&value){data.append(contentsOf:$0)}
        }
        data.append(payload)
        return .patch(data)
    }
}
