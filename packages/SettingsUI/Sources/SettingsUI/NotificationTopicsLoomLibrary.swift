import Cocoa
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramUtils
import LoomCore
import LoomTelegram

enum NotificationTopicsLoomLibrary {
    private final class Holder {
        var exceptions: [EngineMessageHistoryThread.NotificationException] = []
        var loaded = false
    }

    static func status(_ settings: EnginePeer.NotificationSettings, now: Int32) -> String {
        var components: [String] = []
        switch settings.muteState {
        case .unmuted:
            components.append(L.notificationSettings.exceptionsAlwaysOn)
        case let .muted(until):
            if until >= Int32.max - 1 {
                return L.notificationSettings.exceptionsAlwaysOff
            } else if until > now {
                components.append(L.notificationSettings.exceptionsMutedUntil(stringForMediumDate(timestamp: until)))
            } else {
                components.append(L.notificationSettings.exceptionsAlwaysOn)
            }
        case .default:
            break
        }
        switch settings.messageSound {
        case .default:
            break
        default:
            components.append(L.notificationSettings.exceptionsCustomSound)
        }
        switch settings.displayPreviews {
        case .show:
            components.append(L.notificationSettings.exceptionsShowPreview)
        case .hide:
            components.append(L.notificationSettings.exceptionsHidePreview)
        case .default:
            break
        }
        return components.joined(separator: ", ")
    }

    static func make(context: any AccountContextProtocol, peer: EnginePeer) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.notificationTopics])
        let holder = Holder()
        let changes = ValuePromise<Int>(0, ignoreRepeated: true)
        var revision = 0
        let peerId = peer.id

        libraries.implementSource("notificationTopics.state") { _, _, update in
            let disposable = combineLatest(queue: .mainQueue(), context.engine.peers.forumChannelTopicNotificationExceptions(id: peerId), changes.get()).start(next: { exceptions, _ in
                if !holder.loaded {
                    holder.exceptions = exceptions
                    holder.loaded = true
                }
                let now = Int32(clamping: Int64(Date().timeIntervalSince1970))
                update(.record([
                    "ready": .bool(true),
                    "title": .string(peer._asPeer().displayTitle),
                    "exceptions": .list(holder.exceptions.map { exception in
                        .record([
                            "id": .string(String(exception.threadId)),
                            "title": .string(exception.info.title),
                            "status": .string(status(exception.notificationSettings, now: now)),
                        ])
                    }),
                ]))
            })
            return { disposable.dispose() }
        }

        libraries.implementAction("notificationTopics.remove") { args, _ in
            let ids = (args.first?.asList ?? []).compactMap { value -> Int64? in
                return Int64(value.text)
            }
            guard !ids.isEmpty else {
                return
            }
            _ = context.engine.peers.removeCustomThreadNotificationSettings(peerId: peerId, threadIds: ids).start()
            holder.exceptions.removeAll(where: { ids.contains($0.threadId) })
            revision += 1
            changes.set(revision)
        }
        return libraries
    }
}
