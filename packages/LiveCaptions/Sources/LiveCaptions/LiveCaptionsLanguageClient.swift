import Foundation

public final class LiveCaptionsLanguageClient: @unchecked Sendable {
    private let makeConnection: () -> NSXPCConnection
    private let queue = DispatchQueue(label: "LiveCaptionsLanguageClient", qos: .userInitiated)
    private var connection: NSXPCConnection?
    private var loadedModel: URL?
    private var invalidated = false

    public init(makeConnection: @escaping () -> NSXPCConnection) {
        self.makeConnection = makeConnection
    }

    public static func embedded(bundle: Bundle = .main) -> LiveCaptionsLanguageClient? {
        guard let name = LiveCaptionsXPCInterface.embeddedServiceName(bundle: bundle) else {
            return nil
        }
        return LiveCaptionsLanguageClient(makeConnection: { NSXPCConnection(serviceName: name) })
    }

    public func identify(model: URL, samples: [Float], completion: @escaping ([String: Float]?) -> Void) {
        let once = LiveCaptionsOnce()
        let finish: ([String: Float]?) -> Void = { result in
            if once.claim() {
                completion(result)
            }
        }
        let payload = LiveCaptionsXPCInterface.encode(Array(samples.suffix(LiveCaptionsXPCInterface.maximumLanguageSamples)))
        queue.async { [self] in
            guard !invalidated else {
                finish(nil)
                return
            }
            let connection = currentConnection()
            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ _ in finish(nil) }) as? LiveCaptionsServiceXPC else {
                finish(nil)
                return
            }
            let identify = { [weak self] in
                guard let proxy = self?.connection?.remoteObjectProxyWithErrorHandler({ _ in finish(nil) }) as? LiveCaptionsServiceXPC else {
                    finish(nil)
                    return
                }
                proxy.identifyLanguage(payload) { reply in
                    guard let reply, let decoded = try? JSONDecoder().decode([String: Float].self, from: reply) else {
                        finish(nil)
                        return
                    }
                    finish(decoded)
                }
            }
            if loadedModel == model {
                identify()
                return
            }
            guard let handle = try? FileHandle(forReadingFrom: model) else {
                finish(nil)
                return
            }
            proxy.loadLanguageID(handle) { [weak self] loaded in
                guard loaded else {
                    finish(nil)
                    return
                }
                self?.queue.async {
                    self?.loadedModel = model
                    identify()
                }
            }
        }
    }

    public func invalidate() {
        queue.async { [self] in
            invalidated = true
            connection?.invalidate()
            connection = nil
            loadedModel = nil
        }
    }

    private func currentConnection() -> NSXPCConnection {
        if let connection {
            return connection
        }
        let created = makeConnection()
        created.remoteObjectInterface = LiveCaptionsXPCInterface.service()
        let lost: () -> Void = { [weak self, weak created] in
            self?.queue.async {
                guard let self, let created, self.connection === created else {
                    return
                }
                self.connection = nil
                self.loadedModel = nil
            }
        }
        created.interruptionHandler = lost
        created.invalidationHandler = lost
        connection = created
        created.resume()
        return created
    }
}
