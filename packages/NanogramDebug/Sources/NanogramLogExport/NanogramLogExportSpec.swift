import Foundation

/// One kind of export is left: the report with everything in it. The per-log exports (app logs, call logs, crash reports,
/// MetricKit) are part of it now.
public enum NanogramLogExportKind: String, CaseIterable, Equatable, Sendable {
    case fullReport
}

public enum NanogramLogExportDestination: CaseIterable, Equatable, Sendable {
    case nanogram
    case email
    case otherApps
    case saveToFolder

    public var title: String {
        switch self {
        case .nanogram:
            return "Send via Nanogram…" //TODOLANG
        case .email:
            return "Send via Email…" //TODOLANG
        case .otherApps:
            return "Other Apps…" //TODOLANG
        case .saveToFolder:
            return "Save to…" //TODOLANG
        }
    }
}

public func nanogramLogExportDestinations(canSendInApp: Bool) -> [NanogramLogExportDestination] {
    return NanogramLogExportDestination.allCases.filter { $0 != .nanogram || canSendInApp }
}

public struct NanogramLogExportSpec: Equatable, Sendable {
    public let kind: NanogramLogExportKind
    public let what: String
    public let subject: String

    public var menuTitle: String {
        return "Send \(self.what)" //TODOLANG
    }

    public var unavailableText: String {
        return "\(self.what) isn't available in this edition." //TODOLANG
    }

    /// One line shown before sending: what the report bundles.
    public var includedNote: String? {
        return NanogramReport.includedNote
    }

    /// The per-day disk-write ledger (DiskWriteAccounting), sent with the MetricKit reports, as on iOS.
    public static let diskWriteLedgerFileName = "disk-writes.json"

    public init(kind: NanogramLogExportKind, appVersion: String, buildNumber: String) {
        self.kind = kind
        self.what = "Report" //TODOLANG
        self.subject = "Nanogram macOS report (\(appVersion) (\(buildNumber)))" //TODOLANG
    }

    public static func current(_ kind: NanogramLogExportKind, bundle: Bundle = .main) -> NanogramLogExportSpec {
        let info = bundle.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return NanogramLogExportSpec(kind: kind, appVersion: version, buildNumber: build)
    }
}

@MainActor
public final class NanogramLogExportGate {
    public static let shared = NanogramLogExportGate()
    nonisolated public static let didChangeNotification = Notification.Name("NanogramLogExportGateDidChange")

    public private(set) var isRunning = false

    public init() {
    }

    public func begin() -> Bool {
        if self.isRunning {
            return false
        }
        self.isRunning = true
        NotificationCenter.default.post(name: NanogramLogExportGate.didChangeNotification, object: self)
        return true
    }

    public func end() {
        guard self.isRunning else {
            return
        }
        self.isRunning = false
        NotificationCenter.default.post(name: NanogramLogExportGate.didChangeNotification, object: self)
    }
}
