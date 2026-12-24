import CoreContracts
import CoreGraphics

/// Draws paper, template and items into memory. Slow, so never on the render queue.
enum BackdropPainter {
    /// BGRA, no row padding. The alpha byte is undefined. Nil when CoreGraphics refuses.
    static func paint(_ page: PageDocument, hiding hidden: Set<ItemID>, drawing: any BackdropDrawing,
                      projection: InkProjection, width: Int, height: Int) -> [UInt8]? {
        let paper = InkPalette.fillBytes(page.paper)
        let fill = 0xFF00_0000 | UInt32(paper.x) << 16 | UInt32(paper.y) << 8 | UInt32(paper.z)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let layout = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let count = width * height * 4
        var succeeded = false
        let pixels = [UInt8](unsafeUninitializedCapacity: count) { buffer, initialized in
            let bytes = UnsafeMutableRawBufferPointer(rebasing: UnsafeMutableRawBufferPointer(buffer)[..<count])
            bytes.initializeMemory(as: UInt32.self, repeating: fill.littleEndian)
            initialized = count
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space, bitmapInfo: layout) else { return }
            // Page space: origin at the top left, y down.
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
            context.translateBy(x: CGFloat(projection.offset.x), y: CGFloat(projection.offset.y))
            context.scaleBy(x: CGFloat(projection.scale), y: CGFloat(projection.scale))
            let rect = CGRect(x: -projection.offset.x / projection.scale,
                              y: -projection.offset.y / projection.scale,
                              width: Double(width) / projection.scale,
                              height: Double(height) / projection.scale)
            drawing.draw(page, hiding: hidden, in: rect, scale: CGFloat(projection.scale), context: context)
            succeeded = true
        }
        return succeeded ? pixels : nil
    }
}
