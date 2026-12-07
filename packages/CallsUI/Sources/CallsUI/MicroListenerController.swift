import Foundation
import AVFoundation
import AudioToolbox
import CoreAudio
import SwiftSignalKit
import TelegramMedia
import TelegramMediaUtils
import SystemPermissions
import VoiceRecorderInput



private let queue = Queue(name: "micro-listen", qos: .background)

private final class MicroListenerContextObject {
    private let devicesDisposable = MetaDisposable()
    private let devices: DevicesContext
    private let deviceUID: String
    
    
    private var activeDevice: AudioDeviceID?
    private var engine: VoiceRecorderAudioEngine?
    private var converter: VoiceRecorderInputConverter?
    private var inputGeneration: Int = 0

    
    private var onSpeaking:((Float)->Void)?
    private var always: Bool = false
    
    private var paused: Bool = true
    
    private var stack:[Float] = [] {
        didSet {
            if stack.count >= 70, let last = stack.last, onSpeaking != nil {
                onSpeaking?(last)
                onSpeaking = nil
                pause()
            }
        }
    }
    private var micLevelPeak: Int16 = 0
    private var micLevelPeakCount: Int = 0

    private let queue: Queue
    
    public init(queue: Queue, devices: DevicesContext, deviceUID: String) {
        self.devices = devices
        self.queue = queue
        self.deviceUID = deviceUID
    }
    
    deinit {
        tearDownEngine()
        devicesDisposable.dispose()
    }
    
    public func pause() {
        if !paused {
            self.stop()
        }
    }
    public func resume(onSpeaking: @escaping(Float)->Void, always: Bool) {
        if paused {
            paused = false
            self.always = always
            self.onSpeaking = onSpeaking
            let signal = combineLatest(queue: queue, devices.signal, requestMicrophonePermission())
            devicesDisposable.set(signal.start(next: { [weak self] _, permission in
                guard let self, !self.paused else { return }
                if permission, let device = Self.audioDeviceID(for: self.deviceUID) {
                    self.start(device)
                } else {
                    self.tearDownEngine()
                }
            }))
        }
    }

    private static func audioDeviceID(for deviceUID: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let uid = deviceUID as CFString
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafePointer(to: uid) { qualifier in
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address,
                UInt32(MemoryLayout<CFString>.size), qualifier, &size, &device
            )
        }
        guard status == noErr, size == MemoryLayout<AudioDeviceID>.size, device != kAudioObjectUnknown else { return nil }
        return device
    }

    private func start(_ device: AudioDeviceID) {
        guard activeDevice != device else { return }
        tearDownEngine()
        let engine = VoiceRecorderAudioEngine(inputDeviceUID: self.deviceUID, voiceProcessing: false)
        guard let converter = VoiceRecorderInputConverter(inputFormat: engine.inputFormat) else { return }
        self.engine = engine
        self.converter = converter
        self.inputGeneration += 1
        let generation = self.inputGeneration
        let queue = self.queue
        do {
            try engine.start { [weak self] buffer in
                guard let copy = buffer.copy() as? AVAudioPCMBuffer else {
                    return
                }
                queue.async {
                    self?.processInput(copy, generation: generation)
                }
            }
        } catch {
            self.tearDownEngine()
            return
        }
        activeDevice = device
    }

    public func stop() {
        assert(queue.isCurrent())
        self.paused = true
        devicesDisposable.set(nil)
        tearDownEngine()
    }

    private func tearDownEngine() {
        let wasListening = activeDevice != nil
        activeDevice = nil
        micLevelPeak = 0
        micLevelPeakCount = 0
        self.inputGeneration += 1
        self.engine?.stop()
        self.engine = nil
        self.converter = nil
        if wasListening && !paused && always { onSpeaking?(0) }
    }

    private func processInput(_ buffer: AVAudioPCMBuffer, generation: Int) {
        assert(queue.isCurrent())
        guard !paused, activeDevice != nil, generation == self.inputGeneration, let converter = self.converter else {
            return
        }
        converter.convert(buffer) { samples, count in
            self.processWaveformPreview(samples: samples, count: count)
        }
    }

    private func processWaveformPreview(samples: UnsafePointer<Int16>, count: Int) {
        for i in 0 ..< count {
            var sample = samples.advanced(by: i).pointee
            if sample < 0 {
                if sample == Int16.min {
                    sample = Int16.max
                } else {
                    sample = -sample
                }
            }
            
            if self.micLevelPeak < sample {
                self.micLevelPeak = sample
            }
            self.micLevelPeakCount += 1
            
            if self.micLevelPeakCount >= 1200 {
                let level = Float(self.micLevelPeak) / 4000.0
                if always {
                    self.onSpeaking?(level)
                } else {
                    if level >= 0.4 {
                        self.stack.append(level)
                    }
                }
               
                self.micLevelPeak = 0
                self.micLevelPeakCount = 0
            }
        }
    }
    
}


public final class MicroListenerContext {
    private let contextRef: QueueLocalObject<MicroListenerContextObject>
    public init(devices: DevicesContext, deviceUID: String) {
        contextRef = .init(queue: queue, generate: {
            return MicroListenerContextObject(queue: queue, devices: devices, deviceUID: deviceUID)
        })
    }
    
    deinit {
        contextRef.syncWith({
            $0.stop()
        })
    }
    
    public func pause() {
        contextRef.syncWith {
            $0.pause()
        }
    }
    public func resume(onSpeaking: @escaping(Float)->Void, always: Bool = false) {
        contextRef.syncWith {
            $0.resume(onSpeaking: { value in
                DispatchQueue.main.async {
                    onSpeaking(value)
                }
            }, always: always)
        }
    }

}

