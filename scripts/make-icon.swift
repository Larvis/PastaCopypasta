// Делает Resources/AppIcon.png (1024×1024, прозрачный фон) из картинки значка на белом фоне.
// Использование: swift scripts/make-icon.swift <исходник.png> Resources/AppIcon.png
import AppKit

let args = CommandLine.arguments
guard args.count == 3,
      let source = NSImage(contentsOfFile: args[1]),
      let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    FileHandle.standardError.write("usage: make-icon.swift <source.png> <out.png>\n".data(using: .utf8)!)
    exit(2)
}

// Границы цветной плашки: всё, что заметно темнее белого.
let w = cg.width, h = cg.height
let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
let px = ctx.data!.assumingMemoryBound(to: UInt8.self)
var minX = w, minY = h, maxX = 0, maxY = 0
for y in 0..<h {
    for x in 0..<w {
        let i = (y * w + x) * 4
        if Int(px[i]) + Int(px[i + 1]) + Int(px[i + 2]) < 600 {
            minX = min(minX, x); maxX = max(maxX, x)
            minY = min(minY, y); maxY = max(maxY, y)
        }
    }
}
let inset = 4 // срезаем сглаженный край исходника
let crop = CGRect(x: minX + inset, y: minY + inset,
                  width: maxX - minX - 2 * inset, height: maxY - minY - 2 * inset)
let body = ctx.makeImage()!.cropping(to: crop)!

// Сетка значка macOS: плашка 824 из 1024, радиус ~185.
let size = 1024, side: CGFloat = 824, radius: CGFloat = 185
let out = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let rect = CGRect(x: (CGFloat(size) - side) / 2, y: (CGFloat(size) - side) / 2 - 10, width: side, height: side)
let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

out.saveGState()
out.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(gray: 0, alpha: 0.3))
out.addPath(path)
out.setFillColor(CGColor(red: 0.13, green: 0.05, blue: 0.45, alpha: 1))
out.fillPath()
out.restoreGState()

out.addPath(path)
out.clip()
out.interpolationQuality = .high
out.draw(body, in: rect)

let rep = NSBitmapImageRep(cgImage: out.makeImage()!)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
print(args[2])
