import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import ChatModeTypes
import ChatHistoryModel
import TelegramMediaUtils
import TelegramCallsCore
import ShareUI
import CrashReports
import ApiCredentials
import NanogramLogExport
import NanogramDebug
import NanogramDebugUI
import InputView

let nanogramCrashReportStore = CrashReportStore(handledKey: "crashReports.handledUntil." + ApiEnvironment.prefix)

func nanogramLogExportKindIsAvailable(_ kind: NanogramLogExportKind) -> Bool {
    switch kind {
    case .fullReport:
        return true
    }
}

private final class NanogramLogShareObject: ShareObject {
    private let files: [URL]
    private let queued: ([MessageId]) -> Void

    init(_ context: AccountContext, files: [URL], queued: @escaping ([MessageId]) -> Void) {
        self.files = files
        self.queued = queued
        super.init(context)
    }

    override var messagesCount: Int {
        return self.files.count
    }

    override var successText: String {
        return "Sending…" //TODOLANG
    }

    override func possibilityPerformTo(_ peer: Peer) -> Bool {
        return !self.excludePeerIds.contains(peer.id) && peer.id.namespace != Namespaces.Peer.SecretChat && peer.canSendMessage(false)
    }

    override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        let context = self.context
        let threadIds = self.threadIds
        let silent = self.withoutSound
        let atDate = self.scheduleDate
        let containers = self.files.map { MediaSenderContainer(path: $0.path, isFile: true) }
        let queued = self.queued
        let signals = peerIds.map { peerId -> Signal<[MessageId?], NoError> in
            let threadId = threadIds[peerId] ?? threadId
            let stars = sendPaidMessageStars[peerId]
            let send = Sender.enqueue(media: containers, context: context, peerId: peerId, replyId: nil, threadId: threadId, silent: silent, atDate: atDate, sendPaidMessageStars: stars)
            if let comment, !comment.inputText.isEmpty {
                return Sender.enqueue(input: comment, context: context, peerId: peerId, replyId: nil, threadId: threadId, silent: silent, atDate: atDate, sendPaidMessageStars: stars) |> take(1) |> mapToSignal { _ in send }
            }
            return send
        }
        return combineLatest(signals)
        |> take(1)
        |> deliverOnMainQueue
        |> beforeNext { results in
            queued(results.flatMap { ids in ids.compactMap { $0 } })
        }
        |> ignoreValues
        |> castError(String.self)
    }
}

private final class NanogramLogChatSend {
    private let completion: NanogramLogChatSendCompletion
    private let disposable = MetaDisposable()
    private var tracking = false
    private var reported = false

    init(completion: @escaping NanogramLogChatSendCompletion) {
        self.completion = completion
    }

    func pickerClosed(sent: Bool) {
        if !sent && !self.tracking {
            self.report(.cancelled)
        }
    }

    func track(_ ids: [MessageId], context: AccountContext) {
        guard !self.reported, !self.tracking else {
            return
        }
        self.tracking = true
        if ids.isEmpty {
            self.report(.failed)
            return
        }
        let items = ids.map { TelegramEngine.EngineData.Item.Messages.Message(id: $0) }
        self.disposable.set((context.engine.data.subscribe(EngineDataList(items))
        |> map { messages -> NanogramLogChatSendResult? in
            return nanogramLogChatUploadResult(messages.map { message -> NanogramLogChatUploadState in
                guard let message = message else {
                    return .sent
                }
                if message.flags.contains(.Failed) {
                    return .failed
                }
                return message.flags.contains(.Unsent) ? .pending : .sent
            })
        }
        |> filter { $0 != nil }
        |> take(1)
        |> deliverOnMainQueue).start(next: { result in
            if let result = result {
                self.report(result)
            }
        }))
    }

    private func report(_ result: NanogramLogChatSendResult) {
        guard !self.reported else {
            return
        }
        self.reported = true
        self.disposable.dispose()
        let completion = self.completion
        DispatchQueue.main.async {
            completion(result)
        }
    }
}

@MainActor
private func currentLogExportContext() -> AccountContext? {
    guard let context = appDelegate?.currentContext, !context.isSupport else {
        return nil
    }
    return context
}

/// Names the system uses at the start of a diagnostic report file for this app and its helper processes: the main
/// executable, every XPC service (decoders, document, Lottie, code highlight, share) and every other executable in the bundle.
private func nanogramDiagnosticProcessNames(bundle: Bundle = .main) -> [String] {
    var names: [String] = ["Nanogram"]
    if let executable = bundle.executableURL?.lastPathComponent {
        names.append(executable)
    }
    let fileManager = FileManager.default
    let services = bundle.bundleURL.appendingPathComponent("Contents/XPCServices", isDirectory: true)
    for url in (try? fileManager.contentsOfDirectory(at: services, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] where url.pathExtension == "xpc" {
        if let executable = Bundle(url: url)?.infoDictionary?["CFBundleExecutable"] as? String {
            names.append(executable)
        }
        names.append(url.deletingPathExtension().lastPathComponent)
    }
    let executables = bundle.bundleURL.appendingPathComponent("Contents/MacOS", isDirectory: true)
    for url in (try? fileManager.contentsOfDirectory(at: executables, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [] {
        names.append(url.lastPathComponent)
    }
    var seen = Set<String>()
    return names.filter { seen.insert($0).inserted }
}

private func nanogramEditionName() -> String {
    #if NANOGRAM_MAS
    return "App Store" //TODOLANG
    #elseif NANOGRAM
    return "Direct"
    #else
    return "Development"
    #endif
}

@MainActor
private func nanogramLogCollector(_ kind: NanogramLogExportKind) -> NanogramReportJob {
    switch kind {
    case .fullReport:
        let logs = ApiEnvironment.containerURL?.appendingPathComponent("logs", isDirectory: true)
        let callDirectories = currentLogExportContext().map { context in
            return [callLogsPath(account: context.account), groupCallLogsPath(account: context.account)].map { URL(fileURLWithPath: $0, isDirectory: true) }
        } ?? []
        let settings = NanogramDebugSettings.shared
        let optionLines = NanogramReport.settingsLines(settings.options.map { option in
            switch option.kind {
            case .toggle:
                return (option.id, settings.bool(option.id) ? "on" : "off")
            case .choice:
                return (option.id, settings.choice(option.id) ?? "default")
            }
        })
        let logToFile = Logger.shared.logToFile
        let settingsLines = optionLines + NanogramReport.settingsLines([
            ("developer.enableLogs", logToFile ? "on" : "off"),
            ("developer.removeSensitiveData", Logger.shared.redactSensitiveData ? "on" : "off"),
            ("app.edition", nanogramEditionName()),
            ("app.sandboxed", CrashReportStore.isSandboxed() ? "yes" : "no"),
        ])
        let processNames = nanogramDiagnosticProcessNames()
        let energy = NanogramExperimentEnergy.reportText()
        let headerLines = [
            "Edition: \(nanogramEditionName())\(CrashReportStore.isSandboxed() ? " (sandboxed)" : "")", //TODOLANG
            logToFile ? "Log to File: on (the full text log is recorded)" : "Log to File: off (the full text log is not recorded; the critical logs are always recorded)", //TODOLANG
        ]
        let metricKitReports = MetricReportStore.shared.reports().map { URL(fileURLWithPath: $0.path) }
        return { archive, control in
            // One flush so the newest critical-log lines are on disk before the files are read.
            Logger.shared.sync()
            let scan = DiagnosticReportScanner.scan(processNames: processNames)
            let crashNote: String
            if scan.files.isEmpty && !scan.unreadable.isEmpty {
                let paths = scan.unreadable.map { $0.path }.joined(separator: ", ")
                if scan.unreadable.count >= DiagnosticReportScanner.defaultDirectories().count {
                    crashNote = "unavailable in this build (the app is not allowed to read \(paths))" //TODOLANG
                } else {
                    crashNote = "none found (could not read: \(paths))" //TODOLANG
                }
            } else {
                crashNote = "none found" //TODOLANG
            }
            let ledger = logs.map { [$0.appendingPathComponent(NanogramLogExportSpec.diskWriteLedgerFileName)] } ?? []
            let sections = [
                NanogramReportSection(folder: "crash-reports", title: "Crash, hang and spin reports", sources: scan.files.map { $0.url }, emptyNote: crashNote), //TODOLANG
                NanogramReportSection(folder: "critical-logs", title: "Critical logs (always recorded)", sources: logs.map { [$0] } ?? [], namePrefixes: ["critlog-"], flat: true), //TODOLANG
                NanogramReportSection(folder: "metrickit", title: "MetricKit reports and disk-write ledger", sources: metricKitReports + ledger), //TODOLANG
                NanogramReportSection(folder: "call-logs", title: "Call logs", sources: callDirectories, treatment: .redactedText, emptyNote: "none (no call has been made on this Mac)"), //TODOLANG
                NanogramReportSection(folder: "logs", title: "App text logs (Log to File)", sources: logs.map { [$0] } ?? [], treatment: .redactedText, namePrefixes: ["log-"], flat: true, emptyNote: logToFile ? "none yet" : "none (Log to File is off)"), //TODOLANG
            ]
            let plan = NanogramReport.plan(sections: sections)
            _ = try NanogramReport.write(plan: plan, device: NanogramReportDevice.current(), settings: settingsLines, extraFiles: [(NanogramReport.energyFileName, energy)], headerLines: headerLines, archive: archive, control: control)
        }
    }
}

func installNanogramLogExportHooks() {
    NanogramLogExportHooks.install(NanogramLogExportHooks(collect: { kind in
        return nanogramLogCollector(kind)
    }, canSendInApp: {
        return currentLogExportContext() != nil
    }, sendToChat: { files, _, completion in
        guard let context = currentLogExportContext() else {
            completion(.failed)
            return
        }
        let send = NanogramLogChatSend(completion: completion)
        let share = NanogramLogShareObject(context, files: files, queued: { ids in
            send.track(ids, context: context)
        })
        context.window.makeKeyAndOrderFront(nil)
        guard let modal = ShareModalController(share, completion: { sent in
            send.pickerClosed(sent: sent)
        }) else {
            send.pickerClosed(sent: false)
            return
        }
        showModal(with: modal, for: context.window)
    }, showProgress: NanogramLogExportHooks.standalone.showProgress, showMessage: { window, text in
        if let window = window as? Window {
            showModalText(for: window, text: text)
        } else {
            NanogramLogExportHooks.standalone.showMessage(window, text)
        }
    }, availableKinds: {
        return NanogramLogExportKind.allCases.filter(nanogramLogExportKindIsAvailable)
    }))
}
