import XCTest
import CoreVideo
import MediaDecodeFFmpeg
@testable import MediaDecodeXPC

/// Scrub previews open VideoToolbox only for large H.264/HEVC, and software AV1 playback of 720p or more gets dav1d threads.
final class MediaDecodeVideoDecodePolicyTests: XCTestCase {
    private let budgetContext = NSMutableData(length: 1)

    private struct Snapshot {
        let pts: Int64
        let hardware: Bool
        let format: OSType
        let planes: [[UInt8]]
    }

    // MARK: Policy

    func testScrubPreviewUsesHardwareOnlyForLargeH264AndHEVC() {
        XCTAssertTrue(MDScrubPreviewUsesHardware("h264", 1920, 1080))
        XCTAssertTrue(MDScrubPreviewUsesHardware("hevc", 1080, 1920))
        XCTAssertTrue(MDScrubPreviewUsesHardware("hevc", 3840, 2160))
        XCTAssertFalse(MDScrubPreviewUsesHardware("h264", 1280, 720))
        XCTAssertFalse(MDScrubPreviewUsesHardware("hevc", 1919, 1080))
        XCTAssertFalse(MDScrubPreviewUsesHardware("av1", 3840, 2160))
        XCTAssertFalse(MDScrubPreviewUsesHardware("vp9", 1920, 1080))
        XCTAssertFalse(MDScrubPreviewUsesHardware("prores", 1920, 1080))
        XCTAssertFalse(MDScrubPreviewUsesHardware(nil, 1920, 1080))
    }

    func testSoftwareVideoThreadsOnlyForLargeDav1d() {
        let minimum: Int32 = 1280 * 720
        XCTAssertEqual(MDSoftwareVideoThreads(true, 1280, 720, 10, minimum), 8)
        XCTAssertEqual(MDSoftwareVideoThreads(true, 3840, 2160, 4, minimum), 4)
        XCTAssertEqual(MDSoftwareVideoThreads(true, 1920, 1080, 8, minimum), 8)
        XCTAssertEqual(MDSoftwareVideoThreads(true, 1279, 720, 8, minimum), 1)
        XCTAssertEqual(MDSoftwareVideoThreads(true, 640, 360, 8, minimum), 1)
        XCTAssertEqual(MDSoftwareVideoThreads(false, 3840, 2160, 8, minimum), 1)
        XCTAssertEqual(MDSoftwareVideoThreads(true, 1920, 1080, 1, minimum), 1)
        XCTAssertEqual(MDSoftwareVideoThreads(true, 1920, 1080, 0, minimum), 1)
        XCTAssertEqual(MDSoftwareVideoThreads(true, 0, 0, 8, 0), 1)
    }

    // MARK: Hardware scrub previews on real clips

    func testHardwareOpenedPreviewMatchesSoftwareAtSeekPoints() throws {
        for name in ["h264", "hevc"] {
            let path = try fixture("tools/tests/video-playback/fixtures/\(name).mp4")
            for seconds in [0.0, 1.0, 2.0] {
                let software = try snapshots(path, hardware: false, seek: seconds, limit: 8)
                let hardware = try snapshots(path, hardware: true, seek: seconds, limit: 8)
                XCTAssertFalse(software.isEmpty, "\(name) software @\(seconds)")
                XCTAssertTrue(software.allSatisfy { !$0.hardware }, "\(name) software @\(seconds)")
                XCTAssertTrue(hardware.allSatisfy { $0.hardware }, "\(name) hardware @\(seconds) must come from VideoToolbox")
                XCTAssertEqual(hardware.map(\.pts), software.map(\.pts), "\(name) @\(seconds) frame timestamps")
                for (hard, soft) in zip(hardware, software) {
                    XCTAssertEqual(hard.format, soft.format, "\(name) @\(seconds) pixel format")
                    let difference = meanLumaDifference(hard, soft)
                    XCTAssertLessThanOrEqual(difference, 2.0, "\(name) @\(seconds) pts \(hard.pts): luma differs by \(difference)")
                }
            }
        }
    }

    func testScrubPreviewKeepsSmallClipsInSoftware() throws {
        for name in ["h264", "hevc"] {
            let path = try fixture("tools/tests/video-playback/fixtures/\(name).mp4")
            let frames = try snapshots(path, hardware: true, seek: 1, limit: 2, playback: scrub)
            XCTAssertFalse(frames.isEmpty)
            XCTAssertTrue(frames.allSatisfy { !$0.hardware }, "\(name) is 128x96: a scrub preview decodes it in software")
            let playback = try snapshots(path, hardware: true, seek: 1, limit: 2)
            XCTAssertTrue(playback.allSatisfy { $0.hardware }, "\(name) playback keeps VideoToolbox")
        }
    }

    func testScrubPreviewDecodesAV1InSoftware() throws {
        let path = try fixture("submodules/telegram-ios/submodules/TgVoipWebrtc/BroadcastMedia/Tests/fixtures/av1.mp4")
        let frames = try snapshots(path, hardware: true, seek: 0, limit: 2, playback: scrub)
        XCTAssertFalse(frames.isEmpty)
        XCTAssertTrue(frames.allSatisfy { !$0.hardware })
    }

    // MARK: dav1d threads

    func testSoftwareAV1ThreadsFollowThePlaybackPolicy() throws {
        let path = try fixture("submodules/telegram-ios/submodules/TgVoipWebrtc/BroadcastMedia/Tests/fixtures/av1.mp4")
        // The fixture is 320x180, below 720p: the production minimum keeps one thread, a zero minimum lets it thread.
        XCTAssertEqual(try threadCount(path, hardware: false, playback: threaded(4, minimumPixels: 1280 * 720)), 1)
        XCTAssertEqual(try threadCount(path, hardware: false, playback: threaded(4, minimumPixels: 0)), 4)
        XCTAssertEqual(try threadCount(path, hardware: false, playback: threaded(32, minimumPixels: 0)), 8)
        XCTAssertEqual(try threadCount(path, hardware: false, playback: threaded(1, minimumPixels: 0)), 1)
        XCTAssertEqual(try threadCount(path, hardware: false, playback: MDPlaybackOptions()), 1)
        var scrubbing = threaded(4, minimumPixels: 0)
        scrubbing.scrubPreview = true
        XCTAssertEqual(try threadCount(path, hardware: false, playback: scrubbing), 1)
    }

    func testThreadedSoftwareAV1MatchesSingleThread() throws {
        let path = try fixture("submodules/telegram-ios/submodules/TgVoipWebrtc/BroadcastMedia/Tests/fixtures/av1.mp4")
        let single = try snapshots(path, hardware: false, seek: nil, limit: 1000, playback: threaded(1, minimumPixels: 0))
        let threads = try snapshots(path, hardware: false, seek: nil, limit: 1000, playback: threaded(4, minimumPixels: 0))
        XCTAssertGreaterThanOrEqual(single.count, 20)
        assertIdentical(threads, single)
        let seekedSingle = try snapshots(path, hardware: false, seek: 0.5, limit: 1000, playback: threaded(1, minimumPixels: 0))
        let seekedThreads = try snapshots(path, hardware: false, seek: 0.5, limit: 1000, playback: threaded(4, minimumPixels: 0))
        XCTAssertFalse(seekedSingle.isEmpty)
        assertIdentical(seekedThreads, seekedSingle)
    }

    func testHardwareAV1AndThumbnailsKeepOneThread() throws {
        let path = try fixture("submodules/telegram-ios/submodules/TgVoipWebrtc/BroadcastMedia/Tests/fixtures/av1.mp4")
        var hardwareThreads = 0
        let frames = try snapshots(path, hardware: true, seek: nil, limit: 1, playback: threaded(4, minimumPixels: 0)) { hardwareThreads = Int(MDDecoderThreadCount($0)) }
        XCTAssertEqual(frames.first?.hardware, true, "this Mac decodes AV1 in hardware")
        XCTAssertEqual(hardwareThreads, 1)

        let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? file.close() }
        let size = try file.seekToEnd()
        var descriptor = file.fileDescriptor
        let storage = NSMutableData(bytes: &descriptor, length: MemoryLayout<Int32>.size)
        defer { withExtendedLifetime(storage) {} }
        let thumbnail = try XCTUnwrap(MDDecoderOpenThumbnailInputWithBudget(storage.mutableBytes, Int64(clamping: size), { context, offset, destination, count in
            guard let context, let destination, offset >= 0, count > 0 else { return -1 }
            var fd: Int32 = -1
            let length = MemoryLayout<Int32>.size
            NSData(bytes: context, length: length).getBytes(&fd, length: length)
            return Int32(clamping: pread(fd, destination, Int(count), off_t(offset)))
        }, { _, _ in true }))
        defer { MDDecoderClose(thumbnail) }
        XCTAssertEqual(MDDecoderThreadCount(thumbnail), 1)
    }

    func testLargeAV1ThreadsAreIdenticalAndFaster() throws {
        guard let path = ProcessInfo.processInfo.environment["NANOGRAM_TEST_AV1_LARGE"] else { throw XCTSkip("set NANOGRAM_TEST_AV1_LARGE to an AV1 clip of 720p or more") }
        var threadsUsed = 0
        let started = CFAbsoluteTimeGetCurrent()
        let single = try snapshots(path, hardware: false, seek: nil, limit: 40, playback: threaded(1, minimumPixels: 1280 * 720))
        let singleTime = CFAbsoluteTimeGetCurrent() - started
        let middle = CFAbsoluteTimeGetCurrent()
        let threads = try snapshots(path, hardware: false, seek: nil, limit: 40, playback: threaded(Int32(clamping: min(ProcessInfo.processInfo.activeProcessorCount, 8)), minimumPixels: 1280 * 720)) { threadsUsed = Int(MDDecoderThreadCount($0)) }
        let threadedTime = CFAbsoluteTimeGetCurrent() - middle
        XCTAssertGreaterThan(threadsUsed, 1)
        assertIdentical(threads, single)
        print("AV1 software decode of \(single.count) frames: 1 thread \(singleTime) s, \(threadsUsed) threads \(threadedTime) s")
    }

    // MARK: Helpers

    private var scrub: MDPlaybackOptions {
        var options = threaded(4, minimumPixels: 0)
        options.scrubPreview = true
        return options
    }

    private func threaded(_ threads: Int32, minimumPixels: Int32) -> MDPlaybackOptions {
        var options = MDPlaybackOptions()
        options.softwareThreads = threads
        options.softwareThreadsMinimumPixels = minimumPixels
        return options
    }

    private func fixture(_ relative: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent(relative).path
        XCTAssertTrue(FileManager.default.fileExists(atPath: path), "fixture \(relative) is missing")
        guard FileManager.default.fileExists(atPath: path) else { throw XCTSkip("fixture \(relative) is unavailable") }
        return path
    }

    private func open(_ path: String, hardware: Bool, playback: MDPlaybackOptions) throws -> OpaquePointer {
        let descriptor = Darwin.open(path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw XCTSkip("cannot open \(path)") }
        defer { Darwin.close(descriptor) }
        let decoder = try XCTUnwrap(MDDecoderOpenPlaybackWithBudget(descriptor, true, hardware, false, playback, budgetContext?.mutableBytes, { _, _ in true }))
        return decoder
    }

    private func threadCount(_ path: String, hardware: Bool, playback: MDPlaybackOptions) throws -> Int {
        let decoder = try open(path, hardware: hardware, playback: playback)
        defer { MDDecoderClose(decoder) }
        return Int(MDDecoderThreadCount(decoder))
    }

    private func snapshots(_ path: String, hardware: Bool, seek: Double?, limit: Int, playback: MDPlaybackOptions = MDPlaybackOptions(), inspect: ((OpaquePointer) -> Void)? = nil) throws -> [Snapshot] {
        let decoder = try open(path, hardware: hardware, playback: playback)
        defer { MDDecoderClose(decoder) }
        if let seek { XCTAssertTrue(MDDecoderSeek(decoder, Int64(seek * 600), 600)) }
        var result: [Snapshot] = []
        while result.count < limit {
            var frame = MDDecodedFrame()
            let status = MDDecoderRead(decoder, &frame)
            defer { MDDecodedFrameRelease(&frame) }
            guard status == MDDecodeFrame, let buffer = frame.pixelBuffer?.takeUnretainedValue() else { break }
            if result.isEmpty { inspect?(decoder) }
            result.append(Snapshot(pts: microseconds(frame.pts, frame.timescale), hardware: frame.hardwareAccelerated, format: CVPixelBufferGetPixelFormatType(buffer), planes: planes(buffer)))
        }
        return result
    }

    private func microseconds(_ value: Int64, _ timescale: Int32) -> Int64 {
        timescale > 0 ? value * 1_000_000 / Int64(timescale) : value
    }

    private func planes(_ buffer: CVPixelBuffer) -> [[UInt8]] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let count = max(1, CVPixelBufferGetPlaneCount(buffer))
        return (0 ..< count).map { plane in
            let planar = CVPixelBufferGetPlaneCount(buffer) > 0
            let base = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, plane) : CVPixelBufferGetBaseAddress(buffer)
            let rows = planar ? CVPixelBufferGetHeightOfPlane(buffer, plane) : CVPixelBufferGetHeight(buffer)
            let columns = planar ? CVPixelBufferGetWidthOfPlane(buffer, plane) : CVPixelBufferGetWidth(buffer)
            let stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) : CVPixelBufferGetBytesPerRow(buffer)
            let bytesPerPixel = planar ? (plane == 0 ? 1 : 2) : 4
            var bytes: [UInt8] = []
            guard let base, stride > 0, columns <= stride / bytesPerPixel, rows <= Int.max / stride else {
                XCTFail("Invalid pixel plane")
                return bytes
            }
            let planeData = Data(bytes: base, count: rows * stride)
            for row in 0 ..< rows {
                let start = row * stride
                bytes.append(contentsOf: planeData[start ..< start + columns * bytesPerPixel])
            }
            return bytes
        }
    }

    private func meanLumaDifference(_ a: Snapshot, _ b: Snapshot) -> Double {
        guard let first = a.planes.first, let second = b.planes.first, first.count == second.count, !first.isEmpty else { return .infinity }
        var total = 0
        for index in 0 ..< first.count { total += abs(Int(first[index]) - Int(second[index])) }
        return Double(total) / Double(first.count)
    }

    private func assertIdentical(_ actual: [Snapshot], _ expected: [Snapshot], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, "frame count", file: file, line: line)
        for (index, pair) in zip(actual, expected).enumerated() {
            XCTAssertEqual(pair.0.pts, pair.1.pts, "frame \(index) timestamp", file: file, line: line)
            XCTAssertEqual(pair.0.format, pair.1.format, "frame \(index) format", file: file, line: line)
            XCTAssertTrue(pair.0.planes == pair.1.planes, "frame \(index) pixels differ", file: file, line: line)
        }
    }
}
