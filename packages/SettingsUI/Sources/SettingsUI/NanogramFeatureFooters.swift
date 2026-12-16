import Foundation

enum NanogramFeatureFooters {
    private static let texts: [String: () -> String] = [
        "calls.sandboxedVideo": { L.nanogram.featuresCallsVideoFooter },
        "calls.sandboxedAudio": { L.nanogram.featuresCallsAudioFooter },
        "news.enabled": { L.nanogram.featuresNewsFooter },
        "links.stripTracking": { L.nanogram.featuresLinksStripTrackingFooter },
        "links.confirmTelegramLinks": { L.nanogram.featuresLinksConfirmTelegramFooter },
        "chat.centeredHeader": { L.nanogram.featuresChatCenteredHeaderFooter },
        "search.operators": { L.nanogram.featuresSearchOperatorsFooter },
        "voice.transcribeOnServerButton": { L.nanogram.featuresVoiceTranscribeOnServerFooter },
        "loom.remoteContent": { L.nanogram.featuresAddonsAssistantFooter },
        "translation.onDevice": { L.nanogram.featuresTranslationOnDeviceFooter },
        "voice.enhancement": { L.nanogram.featuresVoiceEnhanceFooter },
        "media.systemPictureInPicture": { L.nanogram.featuresMediaPictureInPictureFooter },
    ]

    static func ids() -> Set<String> {
        return Set(texts.keys)
    }

    static func text(for optionId: String) -> String? {
        return texts[optionId]?()
    }
}
