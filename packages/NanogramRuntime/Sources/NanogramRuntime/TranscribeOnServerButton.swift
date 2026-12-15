import Foundation
import NanogramDebug

public enum TranscribeOnServerButton {
    public static let optionId = "voice.transcribeOnServerButton"

    public static let footnote = "Under an on-device transcription, or where this Mac couldn't make one, “Transcribe on Telegram Server” asks Telegram to transcribe that message instead, with Premium or the free transcriptions of the week (the count is shown once Telegram has said it). It is never offered in secret chats, and nothing is asked of Telegram unless you click it."

    public static let debugOption = NanogramDebugOption.toggle(id: optionId, section: "Voice messages", title: "Show “Transcribe on Server” button", detail: "Shows a “Transcribe on Telegram Server” line under an on-device voice transcription. Nothing is sent to Telegram unless you click it. Off hides the line.", defaultValue: true).userFacing(footnote)

    public static func isEnabled(in settings: NanogramDebugSettings) -> Bool {
        if settings.isOverridden(optionId) {
            return settings.bool(optionId)
        }
        if case let .toggle(defaultValue) = debugOption.kind {
            return defaultValue
        }
        return true
    }

    public static var isEnabled: Bool {
        return TranscribeOnServerButton.isEnabled(in: NanogramDebugSettings.shared)
    }

    public static func observe(in settings: NanogramDebugSettings = NanogramDebugSettings.shared, _ handler: @escaping () -> Void) -> AnyObject {
        return settings.observe(optionId) { _ in
            handler()
        }
    }
}
