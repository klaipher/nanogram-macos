import Cocoa
import SwiftSignalKit
import TelegramContext
import LoomCore
import LoomTelegram

enum NanogramOptionsLoomLibrary {
    private final class Store {
        let revision = ValuePromise<Int>(0, ignoreRepeated: true)
        private var value = 0

        func changed() {
            value += 1
            revision.set(value)
        }
    }

    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.nanogramOptions])
        install(into: libraries, context: context)
        return libraries
    }

    static func install(into libraries: LoomLibraries, context: any AccountContextProtocol) {
        let store = Store()

        libraries.implementSource("nanogramOptions.features") { _, _, update in
            let disposable = (store.revision.get() |> deliverOnMainQueue).start(next: { _ in
                update(featuresRecord())
            })
            return { disposable.dispose() }
        }

        libraries.implementSource("nanogramOptions.debug") { _, _, update in
            let disposable = (store.revision.get() |> deliverOnMainQueue).start(next: { _ in
                update(debugRecord())
            })
            return { disposable.dispose() }
        }

        libraries.implementAction("nanogramOptions.toggle") { args, _ in
            guard let id = args.first?.text, let option = option(id: id), case let .toggle(isOn, set) = option.kind else {
                return
            }
            set(!isOn)
            store.changed()
        }

        libraries.implementAction("nanogramOptions.choose") { args, _ in
            guard let encoded = args.first?.text, let separator = encoded.lastIndex(of: "|") else {
                return
            }
            let id = String(encoded[encoded.startIndex ..< separator])
            guard let index = Int(encoded[encoded.index(after: separator)...]), let option = option(id: id), case let .choice(titles, _, select) = option.kind, titles.indices.contains(index) else {
                return
            }
            select(index)
            store.changed()
        }

        libraries.implementAction("nanogramOptions.reset") { args, _ in
            guard DeveloperHooks.isInstalled else {
                return
            }
            if args.first?.text == "features" {
                DeveloperHooks.shared.resetNanogramFeatures?()
                DeveloperHooks.shared.messageWidgets?.setOn(false)
            } else {
                DeveloperHooks.shared.resetNanogramSections?()
            }
            store.changed()
        }

        libraries.implementAction("nanogramOptions.setMessageWidgets") { args, _ in
            guard DeveloperHooks.isInstalled, let messageWidgets = DeveloperHooks.shared.messageWidgets, let on = args.first?.isTruthy else {
                return
            }
            messageWidgets.setOn(on)
            store.changed()
        }

        libraries.implementAction("nanogramOptions.sendLogs") { args, _ in
            guard DeveloperHooks.isInstalled, let id = args.first?.text, let export = DeveloperHooks.shared.logExports.first(where: { $0.id == id }) else {
                return
            }
            export.send(context.window)
        }
    }

    private static func allSections() -> [DeveloperOptionSection] {
        guard DeveloperHooks.isInstalled else {
            return []
        }
        let hooks = DeveloperHooks.shared
        return (hooks.nanogramFeatureSections?() ?? []) + (hooks.nanogramSections?() ?? [])
    }

    private static func option(id: String) -> DeveloperOption? {
        for section in allSections() {
            if let option = section.options.first(where: { $0.id == id }) {
                return option
            }
        }
        return nil
    }

    private static func sectionRecords(_ sections: [DeveloperOptionSection]) -> Value {
        var records: [Value] = []
        for section in sections where !section.options.isEmpty {
            var options: [Value] = []
            var notes: [String] = []
            for option in section.options {
                switch option.kind {
                case let .toggle(isOn, _):
                    options.append(.record([
                        "id": .string(option.id),
                        "title": .string(option.title),
                        "choice": .bool(false),
                        "on": .bool(isOn),
                        "value": .string(""),
                        "menu": .list([]),
                    ]))
                case let .choice(titles, selected, _):
                    var menu: [Value] = []
                    for (index, title) in titles.enumerated() {
                        var item: [String: Value] = ["title": .string(title), "id": .string("\(option.id)|\(index)")]
                        if index == selected {
                            item["icon"] = .string("menu_check_selected")
                        }
                        menu.append(.record(item))
                    }
                    options.append(.record([
                        "id": .string(option.id),
                        "title": .string(option.title),
                        "choice": .bool(true),
                        "on": .bool(false),
                        "value": .string(titles.indices.contains(selected) ? titles[selected] : ""),
                        "menu": .list(menu),
                    ]))
                }
                if let footnote = NanogramFeatureFooters.text(for: option.id) ?? option.footnote {
                    notes.append(option.title + ": " + footnote)
                }
                if let stats = option.stats {
                    notes.append(option.title + ": " + stats)
                }
            }
            records.append(.record([
                "title": .string(section.title.uppercased()),
                "notes": .string(notes.joined(separator: "\n")),
                "options": .list(options),
            ]))
        }
        return .list(records)
    }

    private static func featuresRecord() -> Value {
        guard DeveloperHooks.isInstalled else {
            return .record(["ready": .bool(false), "sections": .list([]), "reset": .bool(false), "widgets": .bool(false), "widgetsOn": .bool(false)])
        }
        let hooks = DeveloperHooks.shared
        return .record([
            "ready": .bool(true),
            "sections": sectionRecords(hooks.nanogramFeatureSections?() ?? []),
            "reset": .bool(hooks.resetNanogramFeatures != nil),
            "widgets": .bool(hooks.messageWidgets != nil),
            "widgetsOn": .bool(hooks.messageWidgets?.isOn() ?? false),
        ])
    }

    private static func debugRecord() -> Value {
        guard DeveloperHooks.isInstalled else {
            return .record(["ready": .bool(false), "sections": .list([]), "reset": .bool(false), "logs": .list([])])
        }
        let hooks = DeveloperHooks.shared
        let sections = hooks.nanogramSections?() ?? []
        return .record([
            "ready": .bool(true),
            "sections": sectionRecords(sections),
            "reset": .bool(hooks.resetNanogramSections != nil && sections.contains(where: { !$0.options.isEmpty })),
            "logs": .list(hooks.logExports.map { .record(["id": .string($0.id), "title": .string($0.title)]) }),
        ])
    }
}
