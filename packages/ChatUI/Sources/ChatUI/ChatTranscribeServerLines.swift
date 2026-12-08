import Cocoa
import ChatHistoryModel
import Localization
import MessageUtils
import NanogramRuntime
import Postbox
import TelegramContext
import TelegramCore

enum ChatTranscribeServerLines {
    static func offer(for message: Message, interaction: ChatInteraction, hasOnDeviceResult: Bool) -> TranscribeOnServerOffer {
        let context = interaction.interactionContext
        let trial = context.audioTranscriptionTrial
        let now = Int64(Date().timeIntervalSince1970)
        let accountId = "\(context.account.peerId.toInt64())"
        let isBoosted = Self.isBoosted(peer: interaction.peer, context: context)
        let duration = (message.media.first as? TelegramMediaFile)?.duration ?? 0
        let input = TranscribeOnServerRule.Input(
            showsButton: TranscribeOnServerButton.isEnabled,
            isSecretChat: message.id.peerId.namespace == Namespaces.Peer.SecretChat,
            isCloudMessage: message.id.namespace == Namespaces.Message.Cloud,
            isIncoming: message.effectivelyIncoming(context.account.peerId),
            hasOnDeviceResult: hasOnDeviceResult,
            isPremium: context.isPremium,
            isBoosted: isBoosted,
            trialWeeklyCount: Int32(clamping: context.appConfiguration.getGeneralValue("transcribe_audio_trial_weekly_number", orElse: 0)),
            trialRemaining: trial.remainingCount,
            trialRemainingIsKnown: TranscribeTrialMemo().isKnown(accountId: accountId, remaining: trial.remainingCount, cooldownUntil: trial.cooldownUntilTime, now: now),
            trialCooldownUntil: trial.cooldownUntilTime,
            now: now,
            durationSeconds: Double(duration),
            trialMaxDuration: Int32(clamping: context.appConfiguration.getGeneralValue("transcribe_audio_trial_duration_max", orElse: 0))
        )
        return TranscribeOnServerRule.offer(input)
    }

    static func isBoosted(peer: Peer?, context: any AccountContextProtocol) -> Bool {
        guard let channel = peer as? TelegramChannel, case .group = channel.info else { return false }
        let level = Int(channel.approximateBoostLevel ?? 0)
        return level >= context.appConfiguration.getGeneralValue("group_transcribe_level_min", orElse: 9)
    }

    static func lines(for message: Message, interaction: ChatInteraction, deviceRuns: Bool, deviceFinished: Bool, deviceFailed: Bool) -> [TranscribeServerLine] {
        guard deviceRuns, interaction.mode.customChatContents?.kind.isAIAssistant != true else { return [] }
        let serverChosen = TranscribeServerChoice.isServerChosen(in: message)
        let resourceId = LocalVoiceTranscript.voiceFile(in: message)?.resource.id.stringRepresentation
        let deviceTextIsStored = resourceId.map { LocalVoiceTranscript.stored(in: message, resourceId: $0) != nil } == true
        let offer = serverChosen || !(deviceFinished || deviceFailed) ? TranscribeOnServerOffer.hidden : offer(for: message, interaction: interaction, hasOnDeviceResult: true)
        return TranscribeServerLine.lines(offer: offer, deviceFailed: deviceFailed, deviceTextIsStored: deviceTextIsStored, serverTextIsKept: TranscribeServerChoice.keptServerText(in: message) != nil, serverChosen: serverChosen)
    }

    static func title(_ line: TranscribeServerLine) -> String {
        switch line.kind {
        case let .askServer(offer):
            switch offer {
            case let .trial(remaining?):
                return L.chat.voiceTranscriptionTranscribeOnServerLeft(Int(remaining))
            case .trial:
                return L.chat.voiceTranscriptionTranscribeOnServerFree
            case .unlimited, .hidden:
                return L.chat.voiceTranscriptionTranscribeOnServer
            }
        case .showDeviceText:
            return L.chat.voiceTranscriptionShowOnDeviceText
        case .showServerText:
            return L.chat.voiceTranscriptionShowServerText
        }
    }

    static func titleParts(_ line: TranscribeServerLine) -> (main: String, sub: String?) {
        let full = title(line)
        guard case .askServer(.trial) = line.kind, let range = full.range(of: " · ") else { return (full, nil) }
        return (String(full[full.startIndex..<range.lowerBound]), String(full[range.upperBound...]))
    }

    static func performer(message: Message, interaction: ChatInteraction) -> (TranscribeServerAction) -> Void {
        return { [weak interaction] action in
            interaction?.transcribeServerAction(message, action)
        }
    }
}
