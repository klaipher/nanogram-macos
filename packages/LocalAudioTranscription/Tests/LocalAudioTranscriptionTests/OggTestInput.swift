import AVFoundation

final class OggTestInputConverter {
    private let outputFormat: AVAudioFormat
    private let converter: AVAudioConverter

    init?(inputFormat: AVAudioFormat) {
        guard let outputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            return nil
        }
        converter.downmix = true
        self.outputFormat = outputFormat
        self.converter = converter
    }

    private func run(input: AVAudioPCMBuffer?, output: (UnsafePointer<Int16>, Int) -> Void) {
        var provided = false
        while true {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: self.outputFormat, frameCapacity: 65536) else {
                return
            }
            var error: NSError?
            let status = self.converter.convert(to: buffer, error: &error, withInputFrom: { _, inputStatus in
                if let input, !provided {
                    provided = true
                    inputStatus.pointee = .haveData
                    return input
                }
                inputStatus.pointee = input == nil ? .endOfStream : .noDataNow
                return nil
            })
            if buffer.frameLength > 0, let samples = buffer.int16ChannelData?[0] {
                output(samples, Int(buffer.frameLength))
            }
            if status != .haveData || buffer.frameLength == 0 {
                break
            }
        }
    }

    func convert(_ buffer: AVAudioPCMBuffer, output: (UnsafePointer<Int16>, Int) -> Void) {
        guard buffer.frameLength > 0 else {
            return
        }
        self.run(input: buffer, output: output)
    }

    func flush(output: (UnsafePointer<Int16>, Int) -> Void) {
        self.run(input: nil, output: output)
    }
}

final class OggTestPacketizer {
    private let packetSamples = 960
    private var pending: [Int16] = []

    func append(_ samples: UnsafePointer<Int16>, count: Int, packet: (UnsafePointer<Int16>, Int) -> Void) {
        pending.append(contentsOf: UnsafeBufferPointer(start: samples, count: count))
        while pending.count >= packetSamples {
            let head = Array(pending.prefix(packetSamples))
            head.withUnsafeBufferPointer { if let base = $0.baseAddress { packet(base, packetSamples) } }
            pending.removeFirst(packetSamples)
        }
    }
}
