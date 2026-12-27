// The ICNS container accepts PNG representations without a GUI session.
import Foundation
import ImageIO

func chunk(_ type: String, _ data: Data) -> Data {
    var length = UInt32(data.count + 8).bigEndian
    return Data(type.utf8) + withUnsafeBytes(of: &length) { Data($0) } + data
}

let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let output = URL(fileURLWithPath: CommandLine.arguments[2])
let entries = [("icp4",16,1), ("ic11",16,2), ("icp5",32,1), ("ic12",32,2),
               ("ic07",128,1), ("ic13",128,2), ("ic08",256,1), ("ic14",256,2),
               ("ic09",512,1), ("ic10",512,2)]
var body = Data()
for (tag, size, scale) in entries {
    let suffix = scale == 2 ? "@2x" : ""
    let path = dir.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
    let data = try Data(contentsOf: path)
    guard let src = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil),
          image.width == size * scale, image.height == size * scale else {
        fatalError("Invalid icon representation \(path.lastPathComponent)")
    }
    body.append(chunk(tag, data))
}
let result = chunk("icns", body)
guard let src = CGImageSourceCreateWithData(result as CFData, nil) else {
    fatalError("Cannot decode ICNS")
}
let widths = (0..<CGImageSourceGetCount(src)).compactMap { CGImageSourceCreateImageAtIndex(src,$0,nil)?.width }
print("ICNS", widths.sorted())
precondition(widths.sorted() == entries.map { $0.1 * $0.2 }.sorted())
try result.write(to: output, options: .atomic)
