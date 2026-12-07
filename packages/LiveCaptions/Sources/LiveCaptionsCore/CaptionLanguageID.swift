import Foundation
import TinyASR

public final class CaptionLanguageID: @unchecked Sendable {
    private let handle: OpaquePointer
    private let languages: [String?]

    public init?(model: Data) {
        let loaded: OpaquePointer? = model.withUnsafeBytes { buffer in
            tinylid_load(buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count)
        }
        guard let loaded else {
            return nil
        }
        self.handle = loaded
        self.languages = (0 ..< tinylid_num_languages(loaded)).map { index in
            tinylid_language(loaded, index).map { String(cString: $0) }
        }
    }

    deinit {
        tinylid_free(handle)
    }

    public func predict(_ samples: [Float]) -> [String: Float]? {
        guard !samples.isEmpty else {
            return nil
        }
        var output = [Float](repeating: 0, count: languages.count)
        let status = samples.withUnsafeBufferPointer { input in
            output.withUnsafeMutableBufferPointer { probabilities in
                tinylid_predict(handle, input.baseAddress, min(input.count, 30 * 16_000), 16_000, 0, probabilities.baseAddress)
            }
        }
        guard status == 0 else {
            return nil
        }
        var result: [String: Float] = [:]
        for (language, probability) in zip(languages, output) {
            if let language, probability.isFinite {
                result[language] = probability
            }
        }
        return result
    }
}
