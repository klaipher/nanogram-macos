import Foundation

enum CallDredSettings {
    static let customParametersKey = "audio_dred"

    static func serverValue(customParameters: String?) -> Bool? {
        guard let object = self.object(customParameters), let value = object[self.customParametersKey] as? NSNumber else {
            return nil
        }
        guard CFGetTypeID(value) == CFBooleanGetTypeID() else {
            return nil
        }
        return value.boolValue
    }

    static func engineCustomParameters(serverCustomParameters: String?) -> String? {
        guard self.serverValue(customParameters: serverCustomParameters) == false else {
            return nil
        }
        return "{\"\(self.customParametersKey)\":false}"
    }

    static func logLine(customParameters: String?, bridgeSupportsDred: Bool) -> String {
        let server = self.serverValue(customParameters: customParameters).map { $0 ? "true" : "false" } ?? "absent"
        return "Opus DRED (1:1): server audio_dred \(server), weights built in\(bridgeSupportsDred ? "" : ", not in this build")"
    }

    private static func object(_ customParameters: String?) -> [String: Any]? {
        guard let customParameters, let data = customParameters.data(using: .utf8) else {
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
