import Compression
import Foundation

/// Packs or unpacks a stream piece by piece, so that its size never matters for memory.
/// `COMPRESSION_ZLIB` is raw deflate, as used in ZIP files. `COMPRESSION_LZ4` is Apple's framed LZ4.
final class StreamCodec {
    enum Direction { case pack, unpack }
    struct Failure: Error {}

    static let pieceSize = 128 << 10

    private let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: StreamCodec.pieceSize)
    private var isOpen = false
    /// The end of the stream was written or found.
    private(set) var isFinished = false

    init(_ direction: Direction, _ algorithm: compression_algorithm) throws {
        let operation = direction == .pack ? COMPRESSION_STREAM_ENCODE : COMPRESSION_STREAM_DECODE
        guard compression_stream_init(stream, operation, algorithm) == COMPRESSION_STATUS_OK else { throw Failure() }
        isOpen = true
    }

    deinit {
        if isOpen { compression_stream_destroy(stream) }
        stream.deallocate()
        buffer.deallocate()
    }

    /// Hands on whatever `input` leads to, in pieces of at most `pieceSize`.
    /// Throws when the data is damaged, or when it ends early although `isLast` is set.
    func process(_ input: Data, isLast: Bool, output: (Data) throws -> Void) throws {
        guard !isFinished else { return }
        try input.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            stream.pointee.src_ptr = bytes.baseAddress ?? UnsafePointer(buffer)
            stream.pointee.src_size = bytes.count
            let flags: Int32 = isLast ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0
            while !isFinished {
                let before = stream.pointee.src_size
                stream.pointee.dst_ptr = buffer
                stream.pointee.dst_size = Self.pieceSize
                let status = compression_stream_process(stream, flags)
                guard status == COMPRESSION_STATUS_OK || status == COMPRESSION_STATUS_END else { throw Failure() }
                let room = stream.pointee.dst_size
                let left = stream.pointee.src_size
                if room < Self.pieceSize { try output(Data(bytes: buffer, count: Self.pieceSize - room)) }
                if status == COMPRESSION_STATUS_END {
                    isFinished = true
                } else if !isLast, left == 0, room > 0 {
                    return
                } else if left == before, room == Self.pieceSize {
                    throw Failure()
                }
            }
        }
    }

    /// Unpacks data that fits in memory.
    static func unpack(_ data: Data, _ algorithm: compression_algorithm, limit: Int) throws -> Data {
        let codec = try StreamCodec(.unpack, algorithm)
        var result = Data()
        try codec.process(data, isLast: true) { piece in
            guard result.count + piece.count <= limit else { throw Failure() }
            result.append(piece)
        }
        return result
    }
}
