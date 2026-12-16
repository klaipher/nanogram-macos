#if DEBUG
import AppKit
import ScreenCaptureKit

enum AppLabDiagnostics {
    /// Lab captures are synchronous (the labs run from a timer, then exit) and ScreenCaptureKit is asynchronous:
    /// the capture runs on a detached task and the caller waits for it. `CGWindowListCreateImage` and its
    /// `...FromArray` form are obsoleted in macOS 15, so ScreenCaptureKit is the supported path; it needs the same
    /// Screen Recording permission as before. Returns nil before macOS 14 or when the permission is missing.
    static func capture(_ window: NSWindow, options: CGWindowImageOption = .boundsIgnoreFraming) -> CGImage? {
        guard #available(macOS 14.0, *) else { return nil }
        let windowID = CGWindowID(window.windowNumber)
        let best = options.contains(.bestResolution)
        let ignoreFraming = options.contains(.boundsIgnoreFraming)
        let scale = best ? (window.screen?.backingScaleFactor ?? 2) : 1
        return self.blockingCapture { content in
            guard let target = content.windows.first(where: { $0.windowID == windowID }) else { return nil }
            let configuration = SCStreamConfiguration()
            configuration.width = Int(target.frame.width * scale)
            configuration.height = Int(target.frame.height * scale)
            configuration.ignoreShadowsSingleWindow = ignoreFraming
            configuration.showsCursor = false
            if best { configuration.captureResolution = .best }
            return (SCContentFilter(desktopIndependentWindow: target), configuration)
        }
    }

    /// Composites `windows` inside `bounds`, given in global top-left coordinates like the old
    /// `CGWindowListCreateImageFromArray` call (the compositor orders the windows itself).
    static func capture(_ windows: ReversedCollection<[NSWindow]>, bounds: CGRect) -> CGImage? {
        guard #available(macOS 14.0, *) else { return nil }
        let ids = Set(windows.map { CGWindowID($0.windowNumber) })
        return self.blockingCapture { content in
            let included = content.windows.filter { ids.contains($0.windowID) }
            guard !included.isEmpty else { return nil }
            guard let display = content.displays.first(where: { $0.frame.intersects(bounds) }) ?? content.displays.first else { return nil }
            let filter = SCContentFilter(display: display, including: included)
            let configuration = SCStreamConfiguration()
            let scale = CGFloat(filter.pointPixelScale)
            configuration.sourceRect = CGRect(x: bounds.minX - display.frame.minX, y: bounds.minY - display.frame.minY, width: bounds.width, height: bounds.height)
            configuration.width = Int(bounds.width * scale)
            configuration.height = Int(bounds.height * scale)
            configuration.showsCursor = false
            return (filter, configuration)
        }
    }

    @available(macOS 14.0, *)
    private static func blockingCapture(_ prepare: @escaping @Sendable (SCShareableContent) -> (SCContentFilter, SCStreamConfiguration)?) -> CGImage? {
        final class Box: @unchecked Sendable { var image: CGImage? }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            defer { done.signal() }
            guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false),
                  let (filter, configuration) = prepare(content) else { return }
            box.image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        }
        done.wait()
        return box.image
    }

    static func ledgerFootprintPeak() -> Int64 {
        typealias TaskInfo = task_vm_info_data_t
        let wordSize = MemoryLayout<integer_t>.size
        guard let offset = MemoryLayout<TaskInfo>.offset(of: \.ledger_phys_footprint_peak) else { return 0 }
        let index = offset / wordSize
        var count = mach_msg_type_number_t(MemoryLayout<TaskInfo>.size / wordSize)
        var words = [integer_t](repeating: 0, count: Int(count))
        guard task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), &words, &count) == KERN_SUCCESS, Int(count) > index + 1 else { return 0 }
        let low = UInt64(UInt32(bitPattern: words[index]))
        let high = UInt64(UInt32(bitPattern: words[index + 1])) << 32
        return Int64(bitPattern: high | low)
    }

    static func isLocalIPv6(_ address: in6_addr) -> Bool {
        let bytes = address.__u6_addr.__u6_addr8
        let firstTenAreZero = bytes.0 == 0 && bytes.1 == 0 && bytes.2 == 0 && bytes.3 == 0 && bytes.4 == 0
            && bytes.5 == 0 && bytes.6 == 0 && bytes.7 == 0 && bytes.8 == 0 && bytes.9 == 0
        return firstTenAreZero && (
            (bytes.10 == 0 && bytes.11 == 0 && bytes.12 == 0 && bytes.13 == 0 && bytes.14 == 0 && bytes.15 <= 1)
                || (bytes.10 == 0xff && bytes.11 == 0xff && bytes.12 == 127)
        )
    }
}
#endif
