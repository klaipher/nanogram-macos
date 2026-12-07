import AppKit

public func activateApp() {
    if Thread.isMainThread {
        MainActor.assumeIsolated { performActivateApp() }
    } else {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { performActivateApp() }
        }
    }
}

@MainActor
private func performActivateApp() {
    if #available(macOS 14.0, *) {
        NSApp.activate()
    } else {
        NSApp.activate(ignoringOtherApps: true)
    }
}
