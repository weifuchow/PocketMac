import CoreGraphics
import CoreVideo
import ImageIO
import Foundation

// Repeatable CPU-only comparison, no WindowServer, network or saved frames.
// A fixed header, sidebar and footer surround a pixel-aligned text grid.
@main struct ScrollBench {
    static let width=1080,height=1990
    static let rgb=CGColorSpace(name:CGColorSpace.sRGB)!
    static let rect=CGRect(x:0,y:0,width:width,height:height)
    static func page(_ offset:Int,overlay:Bool=false)->CVPixelBuffer {
        var raw:CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil,width,height,kCVPixelFormatType_32BGRA,nil,&raw)==kCVReturnSuccess)
        let page=raw!
        precondition(CVPixelBufferLockBaseAddress(page,[])==kCVReturnSuccess)
        defer {CVPixelBufferUnlockBaseAddress(page,[])}
        let address=CVPixelBufferGetBaseAddress(page)!,stride=CVPixelBufferGetBytesPerRow(page)
        for y in 0..<height {
            let row=(address+y*stride).assumingMemoryBound(to:UInt32.self)
            row.initialize(repeating:y%40<8 ? 0xffaaccee:0xffeef3f8,count:width)
            if y<125 || y>=1810 {continue}
            let v=y+offset
            for x in 121..<1059 {
                let ink=v%41<26 && x%19<15 && (x/19+v/41)%23<18 && (x%19<2 || v%41<2 || (x+v)%21<5)
                row[x]=ink ? 0xff223344 : 0xfffdfdfd
            }
            if overlay && y==891 {row[417]=0xff336600}
        }
        return page
    }
    static func full(_ page:CVPixelBuffer)->Data {
        Frames.bitmap(page,rect:rect,rgb:rgb,limit:height,quality:0.81)!
    }
    // Reconstruct every source pixel from the old raw buffer and the
    // transmitted PNG. This isolates copy correctness from JPEG losses.
    static func verify(_ packet:Data,old:CVPixelBuffer,new:CVPixelBuffer){
        let box=packet.withUnsafeBytes { p in
            (0..<9).map {p.loadUnaligned(fromByteOffset:$0*4,as:UInt32.self).bigEndian}
        }
        let (x,y,w,h)=(Int(box[4]),Int(box[5]),Int(box[6]),Int(box[7]))
        let dy=Int(Int32(bitPattern:box[8])),rows=abs(dy)
        precondition(x+w<=width && y+h<=height && rows>0 && rows<h)
        let file=CGImageSourceCreateWithData(packet.dropFirst(36) as CFData,nil)!
        let image=CGImageSourceCreateImageAtIndex(file,0,nil)!
        precondition(image.width==w && image.height==rows)
        let flags=CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        let ctx=CGContext(data:nil,width:w,height:rows,bitsPerComponent:8,bytesPerRow:w*4,space:rgb,bitmapInfo:flags)!
        ctx.draw(image,in:CGRect(x:0,y:0,width:w,height:rows))
        for b in [old,new] {precondition(CVPixelBufferLockBaseAddress(b,.readOnly)==kCVReturnSuccess)}
        defer {for b in [old,new] {CVPixelBufferUnlockBaseAddress(b,.readOnly)}}
        let sa=CVPixelBufferGetBytesPerRow(old),sb=CVPixelBufferGetBytesPerRow(new)
        let a=CVPixelBufferGetBaseAddress(old)!,b=CVPixelBufferGetBaseAddress(new)!
        let start=dy>0 ? y:y+h-rows
        for j in 0..<height {
            let p=a+sa*j,q=b+sb*j
            if j<y || j>=y+h {precondition(memcmp(p,q,width*4)==0);continue}
            precondition(memcmp(p,q,x*4)==0 && memcmp(p+4*(x+w),q+4*(x+w),4*(width-x-w))==0)
            let ref=(start..<start+rows).contains(j) ? ctx.data!+(j-start)*w*4:a+(j-dy)*sa+x*4
            precondition(memcmp(ref,q+x*4,w*4)==0)
        }
    }
    static func main(){
        for mixed in [false,true] {
            var last=page(900),offset=900,chain=0,baseSize=full(last).count
            var times=[[Double](),[Double]()],bytes=[0,0],scroll=0
            for i in 0..<104 {
                autoreleasepool {
                    let d=[6,9,32,48,-20,-14,-56,-5][i%8]
                    offset+=d
                    let next=page(offset,overlay:mixed && i%10==2)
                    let ref=PhonePatch(source:last,id:UInt32(i),fullBytes:baseSize,refined:false,chain:chain)
                    var packets=[Data(),Data()]
                    for k in [i%2,1-i%2] {
                        let t=ProcessInfo.processInfo.systemUptime
                        if k==1,case .patch(let p)=ref.update(for:next,rgb:rgb,confirmed:true,scroll:true) {
                            packets[k]=p
                        } else {packets[k]=full(next)}
                        if i>=4 {
                            times[k].append((ProcessInfo.processInfo.systemUptime-t)*1000)
                            bytes[k]+=packets[k].count
                        }
                    }
                    if PhonePatch.isScroll(packets[1]){
                        precondition(PhonePatch.baseID(packets[1])==ref.id)
                        verify(packets[1],old:last,new:next)
                        chain+=1
                        if i>=4 {scroll+=1}
                    }else{
                        precondition(packets[0]==packets[1])
                        baseSize=packets[1].count;chain=0
                    }
                    last=next
                }
            }
            precondition(scroll>50)
            print(mixed ? "Intermittent edit":"Aligned scroll",scroll,"copies / 100")
            for k in 0...1 {
                let t=times[k].sorted()
                print(String(format:"%d B/frame, median %.3f ms, p95 %.3f ms",bytes[k]/t.count,(t[49]+t[50])/2,t[94]))
            }
        }
    }
}
