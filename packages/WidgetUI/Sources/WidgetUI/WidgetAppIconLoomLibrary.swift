import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings
import TelegramTheme
import TelegramContext
import InputDataUI
import ImageDecodeXPC
import NanogramAppIcons
import LoomCore
import LoomUI
import LoomTelegram

enum WidgetAppIconLoomLibrary {
    static let iconSize = CGSize(width: 60, height: 70)
    static let rowCount = 4

    static func sample(_ icons: [NanogramAppIcon], random: (Int, Int) -> [Int] = { count, limit in Array(Array(0..<count).shuffled().prefix(limit)) }) -> [NanogramAppIcon] {
        guard let first = icons.first else { return [] }
        let rest = Array(icons.dropFirst())
        return [first] + random(rest.count, min(7, rest.count)).map { rest[$0] }
    }

    static func id(_ icon: NanogramAppIcon, index: Int) -> String {
        icon.name
    }

    static func record(icons: [NanogramAppIcon], selected: String?, image: (String) -> String) -> Value {
        var list: [Value] = []
        let selectedIcon = NanogramAppIcon.selected(storedName: selected)
        for (i, icon) in icons.enumerated() {
            let id = self.id(icon, index: i)
            list.append(.record([
                "id": .string(id),
                "image": .string(image(id)),
                "selected": .bool(icon == selectedIcon),
                "locked": .bool(false),
                "loading": .bool(false),
                "name": .string(icon.title),
                "x": .int(20 + (i % rowCount) * Int(iconSize.width)),
                "y": .int(20 + (i / rowCount) * Int(iconSize.height)),
            ]))
        }
        let rows = Int(ceil(CGFloat(icons.count) / CGFloat(rowCount)))
        return .record([
            "icons": .list(list),
            "boxHeight": .int(rows * Int(iconSize.height) + 30),
        ])
    }

    private final class Holder {
        var shown: [NanogramAppIcon] = []
        var selected: String?
        var update: ((Value) -> Void)?
        let state = MetaDisposable()

        deinit {
            state.dispose()
        }
    }

    static func make(context: any AccountContextProtocol, images: WidgetLoomImages) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let holder = Holder()
        let accountManager = context.sharedContext.accountManager

        func send() {
            holder.update?(record(icons: holder.shown, selected: holder.selected, image: images.dockName))
        }

        func shuffle() {
            holder.shown = sample(NanogramAppIcon.all)
        }

        libraries.implementSource("widgetAppIcon.state") { _, _, update in
            holder.update = update
            holder.state.set(dockSettings(accountManager: accountManager).start(next: { settings in
                holder.selected = settings.iconSelected
                if holder.shown.isEmpty {
                    shuffle()
                }
                send()
            }))
            return {
                holder.update = nil
                holder.state.set(nil)
            }
        }

        libraries.implementAction("widgetAppIcon.shuffle") { _, _ in
            shuffle()
            send()
        }

        libraries.implementAction("widgetAppIcon.select") { args, _ in
            guard let id = args.first?.text, let icon = holder.shown.first(where: { $0.name == id }) else { return }
            _ = updateDockSettings(accountManager: accountManager, { $0.withUpdatedIcon(icon.storedName) }).startStandalone()
        }

        libraries.implementAction("widgetAppIcon.openAppearance") { _, _ in
            AppActions.perform(.widgetOpenAppearance, context)
        }

        return libraries
    }
}

final class WidgetLoomImages: LoomImageSource {
    private static let dockPrefix = "appearance.dock:"
    private let fallback: LoomImageSource?
    private var dockImages: [String: CGImage] = [:]

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func dockName(_ id: String) -> String {
        Self.dockPrefix + id
    }

    func handles(_ name: String) -> Bool {
        name == "widget.shuffle" || name.hasPrefix(Self.dockPrefix) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        name.hasPrefix(Self.dockPrefix) || fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name == "widget.shuffle" || name.hasPrefix(Self.dockPrefix) else {
            return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
        return loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name == "widget.shuffle" {
            update(theme.icons.widget_peers_favorite, false)
            return nil
        }
        guard name.hasPrefix(Self.dockPrefix) else {
            return fallback?.loadImage(name, size: size, scale: scale, update: update)
        }
        let id = String(name.dropFirst(Self.dockPrefix.count))
        if let image = dockImages[id] {
            update(image, false)
            return nil
        }
        guard let icon = NanogramAppIcon.all.first(where: { $0.name == id }) else {
            update(nil, false)
            return nil
        }
        var cancelled = false
        let disposable = (Signal<CGImage?, NoError> { subscriber in
            var rect = NSRect(x: 0, y: 0, width: 60, height: 60)
            subscriber.putNext(icon.image()?.cgImage(forProposedRect: &rect, context: nil, hints: nil))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(Queue(queue: ImageDecodeClient.synchronousQueue)) |> deliverOnMainQueue).start(next: { [weak self] image in
            guard !cancelled else { return }
            if let image { self?.dockImages[id] = image }
            update(image, true)
        })
        return LoomImageRequest {
            cancelled = true
            disposable.dispose()
        }
    }
}

func WidgetAppIconController(_ context: any AccountContextProtocol) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let images = WidgetLoomImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    let controller = LoomScreens.make(.bundled(id: "widget.appicon", bundle: .module), environment: environment, account: context, libraries: WidgetAppIconLoomLibrary.make(context: context, images: images), images: images)
    controller?.bar = .init(height: 0)
    return controller
}
