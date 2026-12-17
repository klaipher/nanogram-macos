import XCTest
import AppKit
import SwiftSignalKit
import LoomNative
@testable import LottiePlayer

private func sRGB() throws -> CGColorSpace {
    return try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
}

final class LottieFramePoolTests: XCTestCase {
    private var directory = ""

    override func setUp() {
        super.setUp()
        self.directory = NSTemporaryDirectory() + "trlottie-pool-\(UUID().uuidString)/"
        LottieData.directoryOverride = self.directory
    }

    override func tearDown() {
        LottieData.directoryOverride = nil
        try? FileManager.default.removeItem(atPath: self.directory)
        super.tearDown()
    }

    func testBufferPoolLimitGrowsWithLivePlayersAndStaysBounded() {
        let pool = LottieFrameBufferPool(byteLimit: 1024 * 1024, ceilingByteLimit: 8 * 1024 * 1024, idleTrim: 30)
        XCTAssertEqual(pool.currentByteLimit, 1024 * 1024)
        let frame = 640 * 1024
        let reservation = LottieFrameBufferPool.reservation(forFrameBytes: frame)
        for _ in 0 ..< 4 {
            pool.reserve(reservation)
        }
        XCTAssertEqual(pool.currentByteLimit, 4 * reservation)
        for _ in 0 ..< 20 {
            pool.reserve(reservation)
        }
        XCTAssertEqual(pool.currentByteLimit, 8 * 1024 * 1024)
        let buffers = (0 ..< 20).compactMap { _ in pool.take(frame) }
        for buffer in buffers {
            pool.give(buffer, size: frame)
        }
        XCTAssertLessThanOrEqual(pool.pooled, 8 * 1024 * 1024)
        XCTAssertGreaterThanOrEqual(pool.pooled, 4 * frame)
        for _ in 0 ..< 24 {
            pool.releaseReservation(reservation)
        }
        XCTAssertEqual(pool.currentByteLimit, 1024 * 1024)
        XCTAssertLessThanOrEqual(pool.pooled, 1024 * 1024)
        pool.trim()
    }

    func testBufferPoolWithoutCeilingKeepsItsFixedLimit() {
        let pool = LottieFrameBufferPool(byteLimit: 1024 * 1024, idleTrim: 30)
        pool.reserve(64 * 1024 * 1024)
        XCTAssertEqual(pool.currentByteLimit, 1024 * 1024)
        pool.releaseReservation(64 * 1024 * 1024)
        pool.trim()
    }

    func testSurfaceKeepsTheRequestedRowStrideAndPixels() throws {
        let width = 50
        let height = 8
        let bytesPerRow = 256
        var source = [UInt8](repeating: 0, count: bytesPerRow * height)
        for index in source.indices {
            source[index] = UInt8(truncatingIfNeeded: index &* 7 &+ 3)
        }
        let colorSpace = try sRGB()
        let lease = LottieFrameSurfacePool.shared.surface(copying: source, width: width, height: height, bytesPerRow: bytesPerRow, colorSpace: colorSpace)
        guard let lease else {
            return XCTFail("no surface")
        }
        let surface = lease.surface
        XCTAssertEqual(surface.bytesPerRow, bytesPerRow)
        surface.lock(options: .readOnly, seed: nil)
        defer {
            surface.unlock(options: .readOnly, seed: nil)
        }
        let copied = Data(bytes: surface.baseAddress, count: bytesPerRow * height)
        XCTAssertEqual(copied, Data(source))
    }

    func testLeasedSurfaceIsNeverHandedOutTwice() throws {
        let colorSpace = try sRGB()
        let pool = LottieFrameSurfacePool.shared
        var leases: [LottieFrameSurface] = []
        for _ in 0 ..< 6 {
            guard let lease = pool.lease(width: 36, height: 20, bytesPerRow: 192, colorSpace: colorSpace) else {
                return XCTFail("no surface")
            }
            leases.append(lease)
        }
        let identifiers = Set(leases.map { ObjectIdentifier($0.surface) })
        XCTAssertEqual(identifiers.count, leases.count)
    }

    func testCachedFrameDecodesStraightIntoASurfaceWithIdenticalPixels() throws {
        let width = 40
        let height = 40
        let bytesPerRow = 192
        let bufferSize = bytesPerRow * height
        let animation = LottieAnimation(compressed: Data(), key: LottieAnimationEntryKey(key: .bundle("direct-decode"), size: CGSize(width: 20, height: 20), backingScale: 2), cachePurpose: .temporaryLZ4(.thumb))
        let supplyment = LottieFileSupplyment(animation, bufferSize: bufferSize, queue: Queue())
        supplyment.initialize(fps: 30, startFrame: 0, endFrame: 3)
        let frames = (0 ..< 3).map { index in Data((0 ..< bufferSize).map { UInt8(truncatingIfNeeded: ($0 / 5) &* (index + 3) &+ index) }) }
        for (index, frame) in frames.enumerated() {
            supplyment.addFrame(nil, (frame, Int32(clamping: index)))
        }
        supplyment.markFinished()
        _ = supplyment.fps
        XCTAssertTrue(supplyment.isFinished)
        let target = LottieSurfaceTarget(width: width, height: height, bytesPerRow: bytesPerRow, colorSpace: try sRGB())
        var leases: [LottieFrameSurface] = []
        for (index, frame) in frames.enumerated() {
            switch supplyment.readFrame(previous: nil, frame: index, previousFrame: nil, surface: target) {
            case let .decodedSurface(lease):
                let surface = lease.surface
                XCTAssertEqual(surface.bytesPerRow, bytesPerRow)
                surface.lock(options: .readOnly, seed: nil)
                let pixels = Data(bytes: surface.baseAddress, count: bufferSize)
                surface.unlock(options: .readOnly, seed: nil)
                XCTAssertEqual(pixels, frame, "frame \(index)")
                leases.append(lease)
            default:
                XCTFail("frame \(index) was not decoded into a surface")
            }
            XCTAssertEqual(supplyment.readFrame(previous: nil, frame: index), frame, "frame \(index) through the buffer path")
        }
        XCTAssertEqual(Set(leases.map { ObjectIdentifier($0.surface) }).count, leases.count)
    }

    func testSurfaceSizeCheckDoesNotOverflow() throws {
        let target = LottieSurfaceTarget(width: 40, height: 40, bytesPerRow: Int.max, colorSpace: try sRGB())
        XCTAssertFalse(target.fits(bufferSize: 192 * 40))
    }

    func testMismatchedTargetFallsBackToTheBufferPath() throws {
        let bufferSize = 192 * 40
        let animation = LottieAnimation(compressed: Data(), key: LottieAnimationEntryKey(key: .bundle("fallback-decode"), size: CGSize(width: 20, height: 20), backingScale: 2), cachePurpose: .temporaryLZ4(.thumb))
        let supplyment = LottieFileSupplyment(animation, bufferSize: bufferSize, queue: Queue())
        supplyment.initialize(fps: 30, startFrame: 0, endFrame: 1)
        let frame = Data((0 ..< bufferSize).map { UInt8(truncatingIfNeeded: $0 / 3) })
        supplyment.addFrame(nil, (frame, 0))
        supplyment.markFinished()
        _ = supplyment.fps
        let wrongTarget = LottieSurfaceTarget(width: 40, height: 40, bytesPerRow: 256, colorSpace: try sRGB())
        guard case let .decoded(data)? = supplyment.readFrame(previous: nil, frame: 0, previousFrame: nil, surface: wrongTarget) else {
            return XCTFail("expected the buffer path")
        }
        XCTAssertEqual(data, frame)
    }

    func testReservationIsReleasedOnceAndOnlyForPooledFrames() {
        let pool = LottieFrameBufferPool(byteLimit: 1024 * 1024, ceilingByteLimit: 8 * 1024 * 1024, idleTrim: 30)
        let frame = 640 * 1024
        let reservation = LottieFrameReservation(pool: pool, frameBytes: frame)
        XCTAssertEqual(pool.currentByteLimit, LottieFrameBufferPool.reservation(forFrameBytes: frame))
        reservation.release()
        XCTAssertEqual(pool.currentByteLimit, 1024 * 1024, "finished players give their share back")
        let other = LottieFrameReservation(pool: pool, frameBytes: frame)
        reservation.release()
        XCTAssertEqual(pool.currentByteLimit, LottieFrameBufferPool.reservation(forFrameBytes: frame), "a second release must not take the other player's share")
        other.release()
        XCTAssertEqual(pool.currentByteLimit, 1024 * 1024)
        pool.trim()
    }

    func testReservationIsReleasedWhenTheHolderGoesAway() {
        let pool = LottieFrameBufferPool(byteLimit: 1024 * 1024, ceilingByteLimit: 8 * 1024 * 1024, idleTrim: 30)
        var reservation: LottieFrameReservation? = LottieFrameReservation(pool: pool, frameBytes: 900 * 1024)
        XCTAssertGreaterThan(pool.currentByteLimit, 1024 * 1024)
        reservation = nil
        XCTAssertNil(reservation)
        XCTAssertEqual(pool.currentByteLimit, 1024 * 1024)
    }

    func testClaimTakesItsShareOnFirstUseAndGivesItBackOnRelease() {
        let pool = LottieFrameBufferPool(byteLimit: 1024 * 1024, ceilingByteLimit: 8 * 1024 * 1024, idleTrim: 30)
        let claim = LottieFrameClaim(pool: pool, frameBytes: 640 * 1024)
        XCTAssertFalse(claim.isHeld)
        XCTAssertEqual(pool.currentByteLimit, 1024 * 1024, "a player that never touches the pool holds no share")
        claim.acquire()
        claim.acquire()
        XCTAssertTrue(claim.isHeld)
        XCTAssertEqual(pool.currentByteLimit, LottieFrameBufferPool.reservation(forFrameBytes: 640 * 1024), "taken once however often it is asked")
        claim.release()
        claim.release()
        XCTAssertEqual(pool.currentByteLimit, 1024 * 1024)
        claim.acquire()
        XCTAssertTrue(claim.isHeld, "a pooled use after the release takes it again")
        claim.release()
        pool.trim()
    }

    /// A real animation, a real leased IOSurface and the real shared pool: a player that renders straight into
    /// surfaces holds no share until a frame's lazy CGImage copies out of the surface through a pooled buffer.
    func testLazyImageOfASurfaceFrameTakesTheShareOnFirstPooledUse() throws {
        let side = 1000
        let animation = LottieAnimation(compressed: Data(), key: LottieAnimationEntryKey(key: .bundle("claim-lazy-image"), size: CGSize(width: side, height: side), backingScale: 1), cachePurpose: .temporaryLZ4(.thumb))
        let settings = DeviceGraphicsContextSettings.shared
        let lease = try XCTUnwrap(LottieFrameSurfacePool.shared.lease(width: side, height: side, bytesPerRow: settings.bytesPerRow(forWidth: side), colorSpace: settings.colorSpace))
        let limitBefore = LottieFrameBufferPool.shared.currentByteLimit
        let frame = RenderedWebmFrame(key: animation.key, frame: 0, fps: 30, size: animation.size, backingScale: 1, surface: lease, claim: animation.poolClaim)
        XCTAssertNotNil(frame.surface)
        XCTAssertFalse(animation.poolClaim.isHeld, "a surface frame alone uses no pooled buffer")
        XCTAssertEqual(LottieFrameBufferPool.shared.currentByteLimit, limitBefore)
        XCTAssertNotNil(frame.image)
        XCTAssertTrue(animation.poolClaim.isHeld, "the lazy CGImage copy came from the pool")
        XCTAssertGreaterThan(LottieFrameBufferPool.shared.currentByteLimit, limitBefore)
        animation.poolClaim.release()
        XCTAssertEqual(LottieFrameBufferPool.shared.currentByteLimit, limitBefore)
    }
}
