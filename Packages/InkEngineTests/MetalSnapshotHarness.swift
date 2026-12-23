import Metal
import XCTest

struct Snapshot {
    let width: Int
    let height: Int
    /// BGRA, 8 bits per channel, no row padding.
    let pixels: [UInt8]

    /// Fraction of pixels where any channel differs by more than `tolerance`.
    func difference(from other: Snapshot, tolerance: Int = 2) -> Double {
        guard width == other.width, height == other.height else { return 1 }
        var changed = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            if (0..<4).contains(where: {
                abs(Int(pixels[i + $0]) - Int(other.pixels[i + $0])) > tolerance
            }) { changed += 1 }
        }
        return Double(changed) / Double(width * height)
    }
}

/// Renders into an offscreen texture and reads the pixels back.
struct MetalSnapshotHarness {
    static let maxDifference = 0.005

    let device: MTLDevice
    let queue: MTLCommandQueue

    init() throws {
        device = try XCTUnwrap(MTLCreateSystemDefaultDevice(), "No Metal device")
        queue = try XCTUnwrap(device.makeCommandQueue())
    }

    func render(width: Int, height: Int, clear: MTLClearColor,
                draw: (MTLRenderCommandEncoder) throws -> Void = { _ in }) throws -> Snapshot {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .private
        let target = try XCTUnwrap(device.makeTexture(descriptor: desc))

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = clear

        // Linear textures need aligned rows, so pad here and strip below.
        let rowBytes = (width * 4 + 255) / 256 * 256
        let buffer = try XCTUnwrap(device.makeBuffer(length: rowBytes * height,
                                                     options: .storageModeShared))
        let commands = try XCTUnwrap(queue.makeCommandBuffer())
        let encoder = try XCTUnwrap(commands.makeRenderCommandEncoder(descriptor: pass))
        do {
            defer { encoder.endEncoding() }
            try draw(encoder)
        }
        let blit = try XCTUnwrap(commands.makeBlitCommandEncoder())
        blit.copy(from: target, sourceSlice: 0, sourceLevel: 0,
                  sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: buffer, destinationOffset: 0,
                  destinationBytesPerRow: rowBytes,
                  destinationBytesPerImage: rowBytes * height)
        blit.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        if let error = commands.error { throw error }

        var pixels: [UInt8] = []
        pixels.reserveCapacity(width * height * 4)
        let raw = UnsafeRawBufferPointer(start: buffer.contents(), count: rowBytes * height)
        for y in 0..<height {
            pixels.append(contentsOf: raw[(y * rowBytes)..<(y * rowBytes + width * 4)])
        }
        return Snapshot(width: width, height: height, pixels: pixels)
    }
}

final class MetalSnapshotHarnessTests: XCTestCase {
    func testReadsBackClearColour() throws {
        let shot = try MetalSnapshotHarness().render(
            width: 70, height: 33, clear: MTLClearColor(red: 1, green: 0, blue: 0, alpha: 1))
        XCTAssertEqual(shot.pixels.count, 70 * 33 * 4)
        XCTAssertEqual(Array(shot.pixels.prefix(4)), [0, 0, 255, 255])
        XCTAssertEqual(Array(shot.pixels.suffix(4)), [0, 0, 255, 255])
    }

    func testDifferenceDetectsChanges() {
        let base = Snapshot(width: 10, height: 10, pixels: [UInt8](repeating: 100, count: 400))
        XCTAssertEqual(base.difference(from: base), 0)
        var edited = base.pixels
        edited[42] = 200
        let changed = Snapshot(width: 10, height: 10, pixels: edited)
        XCTAssertEqual(base.difference(from: changed), 0.01, accuracy: 1e-9)
        XCTAssertGreaterThan(base.difference(from: changed), MetalSnapshotHarness.maxDifference)
        let resized = Snapshot(width: 20, height: 5, pixels: base.pixels)
        XCTAssertEqual(base.difference(from: resized), 1)
    }
}
