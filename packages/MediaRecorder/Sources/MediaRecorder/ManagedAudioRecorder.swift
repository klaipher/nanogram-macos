import Cocoa
import OpusBinding
import Foundation
import SwiftSignalKit
import CoreMedia
import AVFoundation
import TelegramCore

import AudioRecording

private let kOutputBus: UInt32 = 0

private let opusDecodedSampleRate: Int = 48000
private let opusFrameSamples: Int = 960


public func trimOpusFile(_ path: String, to outputPath: String, start: Double, end: Double) -> Bool {
    guard start.isFinite, end.isFinite, start >= 0, end > start,
        let startSample = Int(exactly: (start * Double(opusDecodedSampleRate)).rounded()),
        let endSample = Int(exactly: (end * Double(opusDecodedSampleRate)).rounded()),
        endSample > startSample, let reader = OggOpusReader(path: path) else {
        return false
    }
    let outputURL = URL(fileURLWithPath: outputPath)
    do {
        try Data().write(to: outputURL, options: .withoutOverwriting)
    } catch {
        return false
    }
    var succeeded = false
    defer {
        if !succeeded {
            try? FileManager.default.removeItem(at: outputURL)
        }
    }

    let dataItem = DataItem(path: outputPath)
    let writer = TGOggOpusWriter()
    guard writer.begin(with: dataItem) else {
        return false
    }

    let readCapacity = opusFrameSamples * 8

    let readBuffer = UnsafeMutablePointer<Int16>.allocate(capacity: readCapacity)
    let frame = UnsafeMutablePointer<Int16>.allocate(capacity: opusFrameSamples)
    defer {
        readBuffer.deallocate()
        frame.deallocate()
    }
    frame.initialize(repeating: 0, count: opusFrameSamples)

    func writeFrame(samples: Int) -> Bool {
        return writer.writeFrame(UnsafeMutableRawPointer(frame).assumingMemoryBound(to: UInt8.self), frameByteCount: UInt(samples * 2))
    }

    var framePos = 0
    var cursor = 0
    var copiedSamples = 0

    decoding: while cursor < endSample {
        let decoded = reader.read(UnsafeMutableRawPointer(readBuffer), bufSize: Int32(readCapacity))
        if decoded < 0 || decoded > readCapacity {
            return false
        }
        if decoded == 0 {
            break
        }
        for i in 0 ..< Int(decoded) {
            let index = cursor + i
            if index < startSample {
                continue
            }
            if index >= endSample {
                break decoding
            }
            frame[framePos] = readBuffer[i]
            framePos += 1
            copiedSamples += 1
            if framePos == opusFrameSamples {
                guard writeFrame(samples: opusFrameSamples) else { return false }
                framePos = 0
            }
        }
        cursor += Int(decoded)
    }

    if framePos > 0 {
        guard writeFrame(samples: framePos) else { return false }
    }

    guard copiedSamples == endSample - startSample, writer.writeFrame(nil, frameByteCount: 0),
        let writtenData = try? Data(contentsOf: outputURL), writtenData == dataItem.data() else {
        return false
    }

    succeeded = true
    return true
}


final class ManagedAudioRecorderContext : RecoderContextRenderer {
    private let id: Int32
    private let micLevel: ValuePromise<Float>
    private let recordingState: ValuePromise<AudioRecordingState>
    private var liveUploading:PreUploadManager?
    private var paused = true
    
    private let queue: Queue
    private var oggWriter: TGOggOpusWriter
    private var dataItem: DataItem
    private let inputDeviceUID: String?
    private var pipeline: AudioRecorderPacketPipeline?
    private var configurationListeners: [(object: AudioObjectID, address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)] = []
    
    private let audioUnit = Atomic<AudioUnit?>(value: nil)
    
    private var waveformSamples = Data()
    private var waveformPeak: Int16 = 0
    private var waveformPeakCount: Int = 0
    
    private var micLevelPeak: Int16 = 0
    private var micLevelPeakCount: Int = 0
    
    private var encoderState: [AnyHashable : Any]?
    
    private var recordingStateUpdateTimestamp: Double?
    private var pcmTap: (id: UUID, consume: (Data) -> Void)?
    
    
    init(queue: Queue, micLevel: ValuePromise<Float>, recordingState: ValuePromise<AudioRecordingState>, liveUploading: PreUploadManager?, dataItem: DataItem, inputDeviceUID: String? = nil) {
        assert(queue.isCurrent())
        self.liveUploading = liveUploading
        self.inputDeviceUID = inputDeviceUID
        self.id = getNextRecorderContextId()
        self.micLevel = micLevel
        self.recordingState = recordingState
        
        self.queue = queue
        self.dataItem = dataItem
        self.oggWriter = TGOggOpusWriter()
        
        addAudioRecorderContext(self.id, self)
        addAudioUnitHolder(self.id, queue, self.audioUnit)
        
        self.oggWriter.begin(with: self.dataItem)
    }
    
    deinit {
        assert(self.queue.isCurrent())
        
        removeAudioRecorderContext(self.id)
        removeAudioUnitHolder(self.id)
        
        self.stop()
        
    }
    
    func start() {
        assert(self.queue.isCurrent())
        self.start(with: self.makeInputAudioUnit())
    }

    func start(with audioUnit: AudioUnit?) {
        assert(self.queue.isCurrent())
        guard let audioUnit else {
            self.failStart()
            return
        }
        _ = self.audioUnit.swap(audioUnit)
        guard AudioOutputUnitStart(audioUnit) == noErr else {
            self.tearDownAudioUnit()
            self.failStart()
            return
        }
        self.paused = false
        self.installConfigurationListeners()
        self.recordingState.set(.recording(duration: self.oggWriter.encodedDuration(), durationMediaTimestamp: CACurrentMediaTime()))
    }

    private func failStart() {
        self.paused = true
        self.recordingStateUpdateTimestamp = nil
        self.recordingState.set(.paused(duration: self.oggWriter.encodedDuration()))
    }

    private func makeInputAudioUnit() -> AudioUnit? {
        var desc = AudioComponentDescription()
        desc.componentType = kAudioUnitType_Output
        desc.componentSubType = kAudioUnitSubType_HALOutput
        desc.componentManufacturer = kAudioUnitManufacturer_Apple
        guard let inputComponent = AudioComponentFindNext(nil, &desc) else {
            return nil
        }
        var maybeAudioUnit: AudioUnit? = nil
        AudioComponentInstanceNew(inputComponent, &maybeAudioUnit)
        
        guard let audioUnit = maybeAudioUnit else {
            return nil
        }
        
        guard self.configureInputAudioUnit(audioUnit) else {
            AudioComponentInstanceDispose(audioUnit)
            return nil
        }
        return audioUnit
    }

    private func configureInputAudioUnit(_ audioUnit: AudioUnit) -> Bool {
        var o: UInt32 = 1
        guard AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &o, 4) == noErr else {
            return false
        }
        
        var z: UInt32 = 0
        guard AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &z, 4) == noErr else {
            return false
        }
        
        guard var deviceId = self.inputDeviceID() else {
            return false
        }

        guard AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, kOutputBus, &deviceId, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr else {
            return false
        }

        guard let inputSampleRate = Self.nominalSampleRate(of: deviceId) else {
            return false
        }

        let converted: Bool
        if let pipeline = self.pipeline {
            converted = pipeline.reconfigure(inputSampleRate: inputSampleRate, packet: { self.writePacket($0, count: $1) })
        } else {
            self.pipeline = AudioRecorderPacketPipeline(inputSampleRate: inputSampleRate)
            converted = self.pipeline != nil
        }
        guard converted else {
            return false
        }

        var audioStreamDescription = audioRecorderNativeStreamDescription(inputSampleRate)
        guard AudioUnitSetProperty(audioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &audioStreamDescription, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)) == noErr else {
            return false
        }
        
        guard AudioUnitSetProperty(audioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &audioStreamDescription, UInt32(MemoryLayout<AudioStreamBasicDescription>.size)) == noErr else {
            return false
        }
        
        var callbackStruct = AURenderCallbackStruct()
        callbackStruct.inputProc = rendererInputProc
        callbackStruct.inputProcRefCon = UnsafeMutableRawPointer(bitPattern: intptr_t(self.id))
        guard AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, &callbackStruct, UInt32(MemoryLayout<AURenderCallbackStruct>.size)) == noErr else {
            return false
        }
        
        var zero: UInt32 = 0
        guard AudioUnitSetProperty(audioUnit, kAudioUnitProperty_ShouldAllocateBuffer, kAudioUnitScope_Output, 0, &zero, 4) == noErr else {
            return false
        }
        
        guard AudioUnitInitialize(audioUnit) == noErr else {
            return false
        }
        return true
    }
    
    private func inputDeviceID() -> AudioDeviceID? {
        if let uid = self.inputDeviceUID, !uid.isEmpty, let device = Self.audioDeviceID(for: uid) {
            return device
        }
        return Self.defaultInputDeviceID()
    }

    private static func defaultInputDeviceID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMaster)
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr, device != kAudioObjectUnknown else {
            return nil
        }
        return device
    }

    private static func audioDeviceID(for uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMaster)
        let qualifier = uid as CFString
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafePointer(to: qualifier) { pointer in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<CFString>.size), pointer, &size, &device)
        }
        guard status == noErr, device != kAudioObjectUnknown else {
            return nil
        }
        return device
    }

    private static func nominalSampleRate(of device: AudioDeviceID) -> Double? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMaster)
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) == noErr, rate.isFinite, rate > 0 else {
            return nil
        }
        return rate
    }

    private func installConfigurationListeners() {
        self.removeConfigurationListeners()
        var targets: [(AudioObjectID, AudioObjectPropertyAddress)] = []
        if let device = self.inputDeviceID() {
            targets.append((device, AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMaster)))
            targets.append((device, AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsAlive, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMaster)))
        }
        let followsSystemDefault = (self.inputDeviceUID?.isEmpty ?? true) || Self.audioDeviceID(for: self.inputDeviceUID ?? "") == nil
        if followsSystemDefault {
            targets.append((AudioObjectID(kAudioObjectSystemObject), AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMaster)))
        }
        let queue = self.queue
        for (object, address) in targets {
            var address = address
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                queue.async {
                    self?.restartAfterConfigurationChange()
                }
            }
            if AudioObjectAddPropertyListenerBlock(object, &address, DispatchQueue.global(qos: .utility), block) == noErr {
                self.configurationListeners.append((object, address, block))
            }
        }
    }

    private func removeConfigurationListeners() {
        for listener in self.configurationListeners {
            var address = listener.address
            AudioObjectRemovePropertyListenerBlock(listener.object, &address, DispatchQueue.global(qos: .utility), listener.block)
        }
        self.configurationListeners.removeAll()
    }

    private func restartAfterConfigurationChange() {
        assert(self.queue.isCurrent())
        guard !self.paused else {
            return
        }
        trace1("ManagedAudioRecorder", what: "input configuration changed, restarting")
        self.tearDownAudioUnit()
        self.queue.async { [weak self] in
            guard let self, !self.paused else {
                return
            }
            self.start()
        }
    }

    private func writePacket(_ packet: UnsafePointer<Int16>, count: Int) {
        self.processWaveformPreview(samples: packet, count: count)
        self.oggWriter.writeFrame(UnsafeMutableRawPointer(mutating: packet).assumingMemoryBound(to: UInt8.self), frameByteCount: UInt(count * 2))
        self.pcmTap?.consume(Data(bytes: packet, count: count * 2))
        self.liveUploading?.fileDidChangedSize(false)
        let timestamp = CACurrentMediaTime()
        if !self.paused, self.recordingStateUpdateTimestamp.map({ $0 + 0.1 < timestamp }) ?? true {
            self.recordingStateUpdateTimestamp = timestamp
            self.recordingState.set(.recording(duration: self.oggWriter.encodedDuration(), durationMediaTimestamp: timestamp))
        }
    }
    

    func stop() {
        assert(self.queue.isCurrent())

        self.paused = true
        self.tearDownAudioUnit()
    }

    func discard() {
        assert(self.queue.isCurrent())

        self.stop()
        self.liveUploading = nil
        try? FileManager.default.removeItem(atPath: self.dataItem.path)
    }
    
    private func tearDownAudioUnit() {
        self.removeConfigurationListeners()
        if let audioUnit = self.audioUnit.swap(nil) {
            var status = noErr
            
            status = AudioOutputUnitStop(audioUnit)
            if status != noErr {
                trace1("ManagedAudioRecorder", what: "AudioOutputUnitStop returned \(status)")
            }
            
            status = AudioUnitUninitialize(audioUnit)
            if status != noErr {
                trace1("ManagedAudioRecorder", what: "AudioUnitUninitialize returned \(status)")
            }
            
            status = AudioComponentInstanceDispose(audioUnit)
            if status != noErr {
                trace1("ManagedAudioRecorder", what: "AudioComponentInstanceDispose returned \(status)")
            }
        }
        self.pipeline?.flush(packet: { self.writePacket($0, count: $1) })
    }
    
    func pause() {
        assert(self.queue.isCurrent())
        
        guard !self.paused else {
            return
        }
        
        self.paused = true
        self.tearDownAudioUnit()
        self.encoderState = self.oggWriter.pause()
        self.liveUploading?.fileDidChangedSize(false)
        self.recordingStateUpdateTimestamp = nil
        self.recordingState.set(.paused(duration: self.oggWriter.encodedDuration()))
    }
    
    func resume() {
        assert(self.queue.isCurrent())
        
        guard self.paused else {
            return
        }
        
        if let encoderState = self.encoderState {
            guard self.oggWriter.resume(with: self.dataItem, encoderState: encoderState) else {
                return
            }
            self.encoderState = nil
        }
        self.recordingStateUpdateTimestamp = nil
        self.start()
    }
    
    func applyTrim(_ range: Range<Double>) -> Bool {
        assert(self.queue.isCurrent())

        let duration = self.oggWriter.encodedDuration()
        guard self.paused, duration.isFinite, duration > 0, range.lowerBound.isFinite, range.upperBound.isFinite,
            range.lowerBound >= 0, range.lowerBound < range.upperBound, range.upperBound <= duration else {
            return false
        }
        guard range.lowerBound > 0 || range.upperBound < duration else {
            return true
        }
        let encoderState = self.oggWriter.pause()
        guard !encoderState.isEmpty else { return false }
        self.encoderState = encoderState
        let trimmedPath = temporaryMediaPath("voice_trim", "ogg")
        let sourcePath = temporaryMediaPath("voice_trim_source", "ogg")
        defer {
            try? FileManager.default.removeItem(atPath: trimmedPath)
            try? FileManager.default.removeItem(atPath: sourcePath)
        }
        var trimSource = self.dataItem.path
        if encoderState["finished"] as? Bool != true {
            let sourceItem = DataItem(path: sourcePath, initialData: self.dataItem.data())
            let sourceWriter = TGOggOpusWriter()
            guard sourceWriter.resume(with: sourceItem, encoderState: encoderState) else { return false }
            do {
                try sourceItem.data().write(to: URL(fileURLWithPath: sourcePath), options: .withoutOverwriting)
            } catch {
                return false
            }
            guard sourceWriter.writeFrame(nil, frameByteCount: 0) else { return false }
            trimSource = sourcePath
        }
        guard trimOpusFile(trimSource, to: trimmedPath, start: range.lowerBound, end: range.upperBound),
            let trimmed = try? Data(contentsOf: URL(fileURLWithPath: trimmedPath)),
            self.replaceStore(with: trimmed) else {
            return false
        }
        self.trimWaveformSamples(from: range.lowerBound / duration, to: range.upperBound / duration)
        self.recordingStateUpdateTimestamp = nil
        self.recordingState.set(.paused(duration: self.oggWriter.encodedDuration()))

        return true
    }

    private func replaceStore(with trimmed: Data) -> Bool {
        guard !trimmed.isEmpty else { return false }
        let dataItem = DataItem(path: self.dataItem.path, initialData: trimmed)
        let oggWriter = TGOggOpusWriter()
        guard oggWriter.beginAppend(with: dataItem) else {
            return false
        }
        do {
            try trimmed.write(to: URL(fileURLWithPath: dataItem.path), options: .atomic)
        } catch {
            return false
        }
        self.dataItem = dataItem
        self.oggWriter = oggWriter
        self.encoderState = nil
        self.liveUploading = nil
        return true
    }
    
    private func trimWaveformSamples(from start: Double, to end: Double) {
        guard !self.waveformSamples.isEmpty else {
            return
        }
        self.waveformSamples = AudioWaveform(samples: self.waveformSamples, peak: 0).subwaveform(from: start, to: end).samples
        self.waveformPeak = 0
        self.waveformPeakCount = 0
    }
    
    func processAndDisposeAudioBuffer(_ buffer: AudioBuffer) {
        assert(self.queue.isCurrent())
        defer {
            free(buffer.mData)
        }
        guard !self.paused, let pipeline = self.pipeline else {
            return
        }
        pipeline.process(buffer, packet: { self.writePacket($0, count: $1) })
    }

    
    func processWaveformPreview(samples: UnsafePointer<Int16>, count: Int) {
        for i in 0 ..< count {
            var sample = samples.advanced(by: i).pointee
            if sample < 0 {
                if sample == Int16.min {
                    sample = Int16.max
                } else {
                    sample = -sample
                }
            }
            if self.waveformPeak < sample {
                self.waveformPeak = sample
            }
            self.waveformPeakCount += 1
            
            if self.waveformPeakCount >= 100 {
                var waveformPeak = self.waveformPeak
                withUnsafeBytes(of: &waveformPeak, { bytes -> Void in
                    self.waveformSamples.append(bytes.baseAddress!.assumingMemoryBound(to: UInt8.self), count: 2)
                })
                self.waveformPeak = 0
                self.waveformPeakCount = 0
            }
            
            if self.micLevelPeak < sample {
                self.micLevelPeak = sample
            }
            self.micLevelPeakCount += 1
            
            if self.micLevelPeakCount >= 1200 {
                let level = Float(self.micLevelPeak) / 4000.0
                self.micLevel.set(level)
                self.micLevelPeak = 0
                self.micLevelPeakCount = 0
            }
        }
    }
    
    private func makeWaveformBitstream() -> Data? {
        return self.makeDisplayWaveform(buckets: 100)?.makeBitstream()
    }

    private func makeDisplayWaveform(buckets: Int = 400) -> AudioWaveform? {
        let sourceCount = self.waveformSamples.count / 2
        guard sourceCount > 0 else {
            return nil
        }
        let count = min(buckets, sourceCount)
        var result = Data(count: count * 2)
        var sumSamples: Int64 = 0

        self.waveformSamples.withUnsafeBytes { (samples: UnsafePointer<Int16>) -> Void in
            result.withUnsafeMutableBytes { (destination: UnsafeMutablePointer<Int16>) -> Void in
                for i in 0 ..< count {
                    let start = i * sourceCount / count
                    let end = min(sourceCount, max(start + 1, (i + 1) * sourceCount / count))
                    var bucketPeak: Int16 = 0
                    for j in start ..< end {
                        bucketPeak = max(bucketPeak, samples[j])
                    }
                    destination[i] = bucketPeak
                    sumSamples += Int64(bucketPeak)
                }
            }
        }

        guard sumSamples > 0 else {
            return nil
        }

        var calculatedPeak = UInt16(Double(sumSamples) * 1.8 / Double(count))
        if calculatedPeak < 2500 {
            calculatedPeak = 2500
        }
        let ceiling = Int16(clamping: Int64(calculatedPeak))

        result.withUnsafeMutableBytes { (destination: UnsafeMutablePointer<Int16>) -> Void in
            for i in 0 ..< count {
                destination[i] = min(destination[i], ceiling)
            }
        }

        return AudioWaveform(samples: result, peak: Int32(ceiling))
    }

    func compressedSnapshot() -> Data {
        assert(self.queue.isCurrent())

        if !self.paused {
            _ = self.oggWriter.pause()
            self.liveUploading?.fileDidChangedSize(false)
        }
        return Data(self.dataItem.data())
    }

    func beginPCMTap(id: UUID, _ tap: @escaping (Data) -> Void) -> Data {
        self.liveUploading?.stopUpdates()
        self.liveUploading = nil
        let snapshot = self.compressedSnapshot()
        self.pcmTap = (id, tap)
        return snapshot
    }

    func endPCMTap(id: UUID) -> Data {
        assert(self.queue.isCurrent())
        guard self.pcmTap?.id == id else { return Data() }
        self.pcmTap = nil
        return self.pipeline?.pendingData ?? Data()
    }

    func takeData() -> RecordedAudioData? {
        guard self.oggWriter.writeFrame(nil, frameByteCount: 0) else {
            return nil
        }
        let waveform = self.makeWaveformBitstream()
        liveUploading?.fileDidChangedSize(true)
        return self.snapshot(waveform: waveform, displayWaveform: nil)
    }

    func takePreviewData() -> RecordedAudioData? {
        let duration = self.oggWriter.encodedDuration()
        guard duration > 0 else {
            return nil
        }
        return self.snapshot(waveform: self.makeWaveformBitstream(), displayWaveform: self.makeDisplayWaveform())
    }

    private func snapshot(waveform: Data?, displayWaveform: AudioWaveform?) -> RecordedAudioData {
        return RecordedAudioData(compressedData: self.dataItem.data(), duration: self.oggWriter.encodedDuration(), waveform: waveform, displayWaveform: displayWaveform, id: self.liveUploading?.id, path: self.dataItem.path)
    }
}


public final class ManagedAudioRecorder {
    private let queue = Queue()
    private var contextRef: Unmanaged<ManagedAudioRecorderContext>?
    private let micLevelValue = ValuePromise<Float>(0.0)
    private let recordingStateValue = ValuePromise<AudioRecordingState>(.paused(duration: 0.0))
    public var micLevel: Signal<Float, NoError> {
        return self.micLevelValue.get()
    }
    
    public var recordingState: Signal<AudioRecordingState, NoError> {
        return self.recordingStateValue.get()
    }
    
    public init(liveUploading: PreUploadManager?, dataItem: DataItem, inputDeviceUID: String? = nil) {
        
        self.queue.async {
            let context = ManagedAudioRecorderContext(queue: self.queue, micLevel: self.micLevelValue, recordingState: self.recordingStateValue, liveUploading: liveUploading, dataItem: dataItem, inputDeviceUID: inputDeviceUID)
            self.contextRef = Unmanaged.passRetained(context)
        }
    }
    
    public func start() {
        self.queue.async {
            if let context = self.contextRef?.takeUnretainedValue() {
                context.start()
            }
        }
    }
    
    public func stop() {
        self.queue.async {
            if let context = self.contextRef?.takeUnretainedValue() {
                context.stop()
            }
        }
    }
    
    private func perform(_ f: @escaping (ManagedAudioRecorderContext) -> Void) {
        self.queue.async {
            if let context = self.contextRef?.takeUnretainedValue() {
                f(context)
            }
        }
    }

    private func query<T>(_ fallback: T, _ f: @escaping (ManagedAudioRecorderContext) -> T) -> Signal<T, NoError> {
        return Signal { subscriber in
            self.queue.async {
                if let context = self.contextRef?.takeUnretainedValue() {
                    subscriber.putNext(f(context))
                } else {
                    subscriber.putNext(fallback)
                }
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    public func pause() {
        self.perform { $0.pause() }
    }
    
    public func resume() {
        self.perform { $0.resume() }
    }
    
    public func discard() {
        self.perform { $0.discard() }
    }

    public func applyTrim(_ range: Range<Double>) -> Signal<Bool, NoError> {
        return self.query(false) { $0.applyTrim(range) }
    }
    
    public func compressedSnapshot() -> Signal<Data?, NoError> {
        return self.query(nil) { $0.compressedSnapshot() }
    }

    public func beginPCMTap(id: UUID, _ tap: @escaping (Data) -> Void) -> Signal<Data?, NoError> {
        return self.query(nil) { $0.beginPCMTap(id: id, tap) }
    }

    public func finishPCMTap(id: UUID) -> Signal<Data, NoError> {
        return self.query(Data()) { $0.endPCMTap(id: id) }
    }

    public func endPCMTap(id: UUID) {
        self.perform { _ = $0.endPCMTap(id: id) }
    }

    public func previewData() -> Signal<RecordedAudioData?, NoError> {
        return self.query(nil) { $0.takePreviewData() }
    }
    
    public func takenRecordedData() -> Signal<RecordedAudioData?, NoError> {
        return Signal { subscriber in
            self.queue.async {
                if let context = self.contextRef?.takeUnretainedValue() {
                    subscriber.putNext(context.takeData())
                    subscriber.putCompletion()
                } else {
                    subscriber.putNext(nil)
                    subscriber.putCompletion()
                }
            }
            return EmptyDisposable
        }
    }
    
    deinit {
        let contextRef = self.contextRef
        self.queue.async {
            contextRef?.release()
        }
    }
}

struct LinearPCM16Resampler {
    let step: Double
    private var position: Double = 0
    private var previous: Int16?

    init(inputRate: Int, outputRate: Int) {
        self.step = Double(inputRate) / Double(outputRate)
    }

    mutating func resample(_ input: [Int16]) -> [Int16] {
        guard !input.isEmpty, step > 0 else {
            return []
        }
        let samples = previous.map { [$0] + input } ?? input
        var output: [Int16] = []
        output.reserveCapacity(Int(Double(input.count) / step) + 2)
        while position + 1 < Double(samples.count) {
            let index = Int(position)
            let fraction = position - Double(index)
            let from = Double(samples[index])
            let to = Double(samples[index + 1])
            output.append(Int16(clamping: Int((from + (to - from) * fraction).rounded())))
            position += step
        }
        position -= Double(samples.count - 1)
        previous = samples[samples.count - 1]
        return output
    }

    mutating func resample(pcm16 data: Data) -> Data {
        let bytes = [UInt8](data)
        var input = [Int16](repeating: 0, count: bytes.count / 2)
        for i in 0 ..< input.count {
            input[i] = Int16(bitPattern: UInt16(bytes[2 * i]) | UInt16(bytes[2 * i + 1]) << 8)
        }
        let output = resample(input)
        var result = [UInt8]()
        result.reserveCapacity(output.count * 2)
        for sample in output {
            let value = UInt16(bitPattern: sample)
            result.append(UInt8(value & 0xff))
            result.append(UInt8(value >> 8))
        }
        return Data(result)
    }
}
