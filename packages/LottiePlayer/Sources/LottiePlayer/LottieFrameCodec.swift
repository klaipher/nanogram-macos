import Foundation
import Compression

struct LottieFrameCodec {
    let algorithm: compression_algorithm
    let fileTag: String

    static let lzfse = LottieFrameCodec(algorithm: COMPRESSION_LZFSE, fileTag: "lzfse")

    static let lz4 = LottieFrameCodec(algorithm: COMPRESSION_LZ4, fileTag: "lz4")

    static var current: LottieFrameCodec {
        return .lzfse
    }

    static var encodeScratchSize: Int {
        return current.encodeScratchSize
    }

    static var decodeScratchSize: Int {
        return current.decodeScratchSize
    }

    var encodeScratchSize: Int {
        return compression_encode_scratch_buffer_size(self.algorithm)
    }

    var decodeScratchSize: Int {
        return compression_decode_scratch_buffer_size(self.algorithm)
    }

    func encode(_ source: UnsafePointer<UInt8>, count: Int, into destination: UnsafeMutablePointer<UInt8>, capacity: Int, scratch: UnsafeMutableRawPointer?) -> Int {
        return compression_encode_buffer(destination, capacity, source, count, scratch, self.algorithm)
    }

    func decode(_ source: UnsafePointer<UInt8>, count: Int, into destination: UnsafeMutablePointer<UInt8>, capacity: Int, scratch: UnsafeMutableRawPointer?) -> Int {
        return compression_decode_buffer(destination, capacity, source, count, scratch, self.algorithm)
    }

    func encodeFrame(_ frame: UnsafePointer<UInt8>, frameSize: Int, into destination: UnsafeMutablePointer<UInt8>, scratch: UnsafeMutableRawPointer?) -> Data? {
        guard frameSize > 1 else {
            return nil
        }
        let length = self.encode(frame, count: frameSize, into: destination, capacity: frameSize - 1, scratch: scratch)
        if length > 0, length < frameSize {
            return Data(bytes: destination, count: length)
        }
        return Data(bytes: frame, count: frameSize)
    }

    func decodeFrame(_ stored: UnsafeRawBufferPointer, frameSize: Int, into destination: UnsafeMutablePointer<UInt8>, scratch: UnsafeMutableRawPointer?) -> Bool {
        guard frameSize > 1, let base = stored.baseAddress, stored.count > 0, stored.count <= frameSize else {
            return false
        }
        if stored.count == frameSize {
            memcpy(destination, base, frameSize)
            return true
        }
        let decoded = self.decode(base.assumingMemoryBound(to: UInt8.self), count: stored.count, into: destination, capacity: frameSize, scratch: scratch)
        return decoded == frameSize
    }

    static func encode(_ frame: UnsafePointer<UInt8>, frameSize: Int, into destination: UnsafeMutablePointer<UInt8>, scratch: UnsafeMutableRawPointer?) -> Data? {
        return LottieFrameCodec.current.encodeFrame(frame, frameSize: frameSize, into: destination, scratch: scratch)
    }

    static func decode(_ stored: UnsafeRawBufferPointer, frameSize: Int, into destination: UnsafeMutablePointer<UInt8>, scratch: UnsafeMutableRawPointer?) -> Bool {
        return LottieFrameCodec.current.decodeFrame(stored, frameSize: frameSize, into: destination, scratch: scratch)
    }
}
