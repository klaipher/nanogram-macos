import Foundation

public enum LiveTextLegacyStore {
    public static let preferencesKey: Int32 = 1003

    public static func removeFiles(mediaBoxBasePath: String) -> Bool {
        let directory = URL(fileURLWithPath: mediaBoxBasePath).deletingLastPathComponent().appendingPathComponent("text-recognition", isDirectory: true)
        guard FileManager.default.fileExists(atPath: directory.path) else {
            return false
        }
        return (try? FileManager.default.removeItem(at: directory)) != nil
    }
}
