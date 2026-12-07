import AVFoundation
import XCTest
@testable import MediaRecorderUI

final class AudioRecorderPacketPipelineTests: XCTestCase {
    private func tone(rate: Double, seconds: Double, frequency: Double = 440) -> [Int16] {
        return (0 ..< Int(rate * seconds)).map { index in
            Int16(12000 * sin(2 * Double.pi * frequency * Double(index) / rate))
        }
    }

    private func run(_ pipeline: AudioRecorderPacketPipeline, _ samples: [Int16], slice: Int) -> [Int16] {
        var output: [Int16] = []
        var offset = 0
        while offset < samples.count {
            var piece = Array(samples[offset ..< min(offset + slice, samples.count)])
            let size = UInt32(piece.count * MemoryLayout<Int16>.size)
            piece.withUnsafeMutableBytes { raw in
                let buffer = AudioBuffer(mNumberChannels: 1, mDataByteSize: size, mData: raw.baseAddress)
                pipeline.process(buffer, packet: { pointer, count in
                    XCTAssertEqual(count, AudioRecorderPacketPipeline.packetSamples)
                    output.append(contentsOf: UnsafeBufferPointer(start: pointer, count: count))
                })
            }
            offset += slice
        }
        pipeline.flush(packet: { pointer, count in
            output.append(contentsOf: UnsafeBufferPointer(start: pointer, count: count))
        })
        return output
    }

    private func frequency(_ samples: [Int16]) -> Double {
        var crossings = 0
        for index in 1 ..< samples.count where samples[index - 1] < 0 && samples[index] >= 0 {
            crossings += 1
        }
        return Double(crossings) / (Double(samples.count) / AudioRecorderPacketPipeline.outputSampleRate)
    }

    func testEveryInputRateKeepsPitchAndDuration() throws {
        for rate in [16000.0, 24000.0, 44100.0, 48000.0, 96000.0] {
            let pipeline = try XCTUnwrap(AudioRecorderPacketPipeline(inputSampleRate: rate))
            let output = run(pipeline, tone(rate: rate, seconds: 1), slice: 1024)
            XCTAssertEqual(Double(output.count) / AudioRecorderPacketPipeline.outputSampleRate, 1, accuracy: 0.1, "rate \(rate)")
            XCTAssertEqual(frequency(output), 440, accuracy: 15, "rate \(rate)")
        }
    }

    func testPacketsDoNotDependOnHowTheInputIsSliced() throws {
        let samples = tone(rate: 48000, seconds: 0.5)
        let whole = run(try XCTUnwrap(AudioRecorderPacketPipeline(inputSampleRate: 48000)), samples, slice: samples.count)
        let sliced = run(try XCTUnwrap(AudioRecorderPacketPipeline(inputSampleRate: 48000)), samples, slice: 333)
        XCTAssertEqual(whole, sliced)
    }

    func testThePartialPacketStaysPendingUntilTheNextSamples() throws {
        let pipeline = try XCTUnwrap(AudioRecorderPacketPipeline(inputSampleRate: 48000))
        var packets = 0
        var samples = tone(rate: 48000, seconds: 0.03)
        let size = UInt32(samples.count * MemoryLayout<Int16>.size)
        samples.withUnsafeMutableBytes { raw in
            pipeline.process(AudioBuffer(mNumberChannels: 1, mDataByteSize: size, mData: raw.baseAddress), packet: { _, _ in packets += 1 })
        }
        XCTAssertEqual(packets, 1)
        XCTAssertEqual(pipeline.pendingData.count, (samples.count - AudioRecorderPacketPipeline.packetSamples) * MemoryLayout<Int16>.size)
    }

    func testReconfigureSwitchesTheRate() throws {
        let pipeline = try XCTUnwrap(AudioRecorderPacketPipeline(inputSampleRate: 44100))
        _ = run(pipeline, tone(rate: 44100, seconds: 0.1), slice: 1000)
        XCTAssertTrue(pipeline.reconfigure(inputSampleRate: 16000, packet: { _, _ in }))
        XCTAssertEqual(pipeline.inputSampleRate, 16000)
        XCTAssertFalse(pipeline.reconfigure(inputSampleRate: 0, packet: { _, _ in }))
        let output = run(pipeline, tone(rate: 16000, seconds: 0.5), slice: 512)
        XCTAssertEqual(frequency(output), 440, accuracy: 20)
    }
}
