import AVFoundation

final class AudioRecorderPacketPipeline {
    static let outputSampleRate: Double = 48000
    static let packetSamples = 960

    private(set) var inputSampleRate: Double
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private var outputBuffer: AVAudioPCMBuffer?
    private var packet: [Int16] = []

    private static let outputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: AudioRecorderPacketPipeline.outputSampleRate, channels: 1, interleaved: true)

    init?(inputSampleRate: Double) {
        guard inputSampleRate.isFinite, inputSampleRate > 0 else {
            return nil
        }
        self.inputSampleRate = inputSampleRate
        self.packet.reserveCapacity(AudioRecorderPacketPipeline.packetSamples)
        guard configure(inputSampleRate) else {
            return nil
        }
    }

    var pendingData: Data {
        return self.packet.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    private func configure(_ sampleRate: Double) -> Bool {
        self.inputSampleRate = sampleRate
        self.converter = nil
        self.inputFormat = nil
        self.outputBuffer = nil
        guard sampleRate != AudioRecorderPacketPipeline.outputSampleRate else {
            return true
        }
        guard let outputFormat = AudioRecorderPacketPipeline.outputFormat,
              let inputFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: inputFormat, to: outputFormat) else {
            return false
        }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        converter.sampleRateConverterAlgorithm = AVSampleRateConverterAlgorithm_Mastering
        self.inputFormat = inputFormat
        self.converter = converter
        return true
    }

    func reconfigure(inputSampleRate sampleRate: Double, packet: (UnsafePointer<Int16>, Int) -> Void) -> Bool {
        guard sampleRate.isFinite, sampleRate > 0 else {
            return false
        }
        if sampleRate == self.inputSampleRate {
            return true
        }
        self.flush(packet: packet)
        return self.configure(sampleRate)
    }

    func process(_ buffer: AudioBuffer, packet: (UnsafePointer<Int16>, Int) -> Void) {
        guard let data = buffer.mData else {
            return
        }
        let count = Int(buffer.mDataByteSize) / MemoryLayout<Int16>.size
        guard count > 0 else {
            return
        }
        guard let converter = self.converter, let inputFormat = self.inputFormat else {
            self.append(data.assumingMemoryBound(to: Int16.self), count: count, packet: packet)
            return
        }
        guard let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(count)),
              let destination = input.int16ChannelData?[0] else {
            return
        }
        destination.update(from: data.assumingMemoryBound(to: Int16.self), count: count)
        input.frameLength = AVAudioFrameCount(count)
        self.run(converter, input: input, frames: input.frameLength, packet: packet)
    }

    func flush(packet: (UnsafePointer<Int16>, Int) -> Void) {
        if let converter = self.converter {
            self.run(converter, input: nil, frames: 4096, packet: packet)
            converter.reset()
        }
    }

    private func run(_ converter: AVAudioConverter, input: AVAudioPCMBuffer?, frames: AVAudioFrameCount, packet: (UnsafePointer<Int16>, Int) -> Void) {
        var provided = false
        while true {
            guard let buffer = self.buffer(forInputFrames: frames, converter: converter) else {
                return
            }
            var error: NSError?
            let status = converter.convert(to: buffer, error: &error, withInputFrom: { _, inputStatus in
                if let input = input, !provided {
                    provided = true
                    inputStatus.pointee = .haveData
                    return input
                }
                inputStatus.pointee = input == nil ? .endOfStream : .noDataNow
                return nil
            })
            if buffer.frameLength > 0, let samples = buffer.int16ChannelData?[0] {
                self.append(samples, count: Int(buffer.frameLength), packet: packet)
            }
            if status != .haveData || buffer.frameLength == 0 {
                break
            }
        }
    }

    private func buffer(forInputFrames frames: AVAudioFrameCount, converter: AVAudioConverter) -> AVAudioPCMBuffer? {
        let capacity = AVAudioFrameCount((Double(frames) * AudioRecorderPacketPipeline.outputSampleRate / self.inputSampleRate).rounded(.up)) + 1024
        if let buffer = self.outputBuffer, buffer.frameCapacity >= capacity {
            buffer.frameLength = 0
            return buffer
        }
        let buffer = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity)
        self.outputBuffer = buffer
        return buffer
    }

    private func append(_ samples: UnsafePointer<Int16>, count: Int, packet: (UnsafePointer<Int16>, Int) -> Void) {
        var offset = 0
        while offset < count {
            let taken = min(count - offset, AudioRecorderPacketPipeline.packetSamples - self.packet.count)
            self.packet.append(contentsOf: UnsafeBufferPointer(start: samples.advanced(by: offset), count: taken))
            offset += taken
            if self.packet.count == AudioRecorderPacketPipeline.packetSamples {
                self.packet.withUnsafeBufferPointer { pointer in
                    if let base = pointer.baseAddress {
                        packet(base, AudioRecorderPacketPipeline.packetSamples)
                    }
                }
                self.packet.removeAll(keepingCapacity: true)
            }
        }
    }
}
