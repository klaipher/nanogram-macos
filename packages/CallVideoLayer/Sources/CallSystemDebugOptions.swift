import Foundation
import NanogramDebug
import TgVoipWebrtc

public enum CallSystemDebugOptions {
    public static let thermalVideoLadder = NanogramDebugOption.toggle(id: "calls.thermalVideoLadder", section: CallVideoDebugOptions.section, title: "Thermal video limits", detail: "When the Mac runs hot, your outgoing camera video gets smaller and slower (540p at 20 fps serious, 360p at 15 fps critical). Dimming and slower animation always happen. Steps down at once, restores after 30 s. Default: on.", defaultValue: true)

    /// Section of the two user-facing sandboxed call rows in Nanogram Features (iOS names it "Calls").
    public static let userFacingSection = "Calls"

    public static let sandboxedVideoDefaultsKey = "CallsRemoteSoftwareVideo"

    public static let sandboxedVideo = NanogramDebugOption.toggle(id: "calls.sandboxedVideo", section: CallSystemDebugOptions.userFacingSection, title: "Sandboxed call video", detail: "VP8 and VP9 video from the other side of a call is decoded in CallsMediaHelper.xpc, a separate process whose only entitlement is the app sandbox, instead of in the app. H.264 and H.265 stay on VideoToolbox. Calls decode in the app when the helper cannot be found. Stored in the CallsRemoteSoftwareVideo user default, which the Debug developer row also sets. Default: on. Applies to the next call.", defaultValue: true).userFacing("Decodes video from the other side of a call in a separate, protected process. Applies to the next call.").storedUnder(CallSystemDebugOptions.sandboxedVideoDefaultsKey)

    public static let sandboxedAudioDefaultsKey = "CallsRemoteOpusAudio"

    public static let sandboxedAudio = NanogramDebugOption.toggle(id: "calls.sandboxedAudio", section: CallSystemDebugOptions.userFacingSection, title: "Sandboxed call audio", detail: "Opus audio from the other side of a call is decoded in CallsMediaHelper.xpc, a separate process whose only entitlement is the app sandbox, with the same concealment (WebRTC-Audio-OpusGeneratePlc and its complexity) and DRED as in the app. Calls decode in the app when the helper cannot be found. Stored in the CallsRemoteOpusAudio user default, which the Debug developer row also sets. Default: on. Applies to the next call.", defaultValue: true).userFacing("Decodes sound from the other side of a call in a separate, protected process. Applies to the next call.").storedUnder(CallSystemDebugOptions.sandboxedAudioDefaultsKey)

    public static let all: [NanogramDebugOption] = [
        CallSystemDebugOptions.thermalVideoLadder,
        CallSystemDebugOptions.sandboxedVideo,
        CallSystemDebugOptions.sandboxedAudio
    ]

    public static func applyNativeOptions(from settings: NanogramDebugSettings) {
        let mode: CallThermalLadderMode = settings.bool(CallSystemDebugOptions.thermalVideoLadder.id) ? .uiAndVideo : .ui
        TGCallsRuntimeOptionsBridge.setThermalVideoLadderEnabled(mode == .uiAndVideo)
        CallPowerGovernor.shared.start(mode: mode)
    }
}

public enum LivestreamVideoVisibility {
    public static func update(isStream: Bool, isWindowVisible: Bool) {
        let suspend = LivestreamDecodePolicy.shouldSuspendVideo(enabled: true, isStream: isStream, isWindowVisible: isWindowVisible)
        TGCallsRuntimeOptionsBridge.setLivestreamVideoSuspended(suspend)
    }

    public static func clear() {
        TGCallsRuntimeOptionsBridge.setLivestreamVideoSuspended(false)
    }
}
