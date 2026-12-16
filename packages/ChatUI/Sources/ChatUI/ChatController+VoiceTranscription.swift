import Foundation
import TelegramCore
import Postbox
import SwiftSignalKit
import ChatHistoryModel
import AppAnalytics
import FeatureNavigation
import Localization
import TGUIKit
import TelegramContext
import TelegramUtils

extension ChatController {
    @available(macOS 10.15, *)
    func transcribeVoiceMessageLocally(_ message: Message, file: TelegramMediaFile) {
        let id = message.id
        let resourceId = file.resource.id.stringRepresentation
        let current = uiState.with { $0.localVoiceTranscriptions[id] }
        func setState(_ transcription: LocalVoiceTranscriptionState) {
            updateState { state in
                var state = state
                state.localVoiceTranscriptions[id] = transcription
                return state
            }
        }

        if let current, current.resourceId == resourceId {
            switch current {
            case .loading, .running:
                return
            case let .revealed(transcript):
                setState(.collapsed(transcript))
                return
            case let .collapsed(transcript):
                setState(.revealed(transcript))
                return
            case .failed:
                break
            }
        }
        localVoiceTranscriptionRequests.removeValue(forKey: id)?.dispose()
        if let transcript = LocalVoiceTranscript.stored(in: message, resourceId: resourceId) {
            setState(.revealed(transcript))
            return
        }

        setState(.loading(resourceId))
        let request = MetaDisposable()
        localVoiceTranscriptionRequests[id] = request
        request.set((locallyTranscribeVoiceMessage(account: context.account, message: message, file: file, localOnly: mode.customChatContents?.kind.isAIAssistant == true)
        |> deliverOnMainQueue).start(next: { [weak self, weak request] update in
            guard let self, let request, self.localVoiceTranscriptionRequests[id] === request else { return }
            self.updateState { state in
                var state = state
                switch update {
                case let .preview(transcript):
                    state.localVoiceTranscriptions[id] = .running(transcript)
                case let .complete(transcript):
                    state.localVoiceTranscriptions[id] = .revealed(transcript)
                case .failed:
                    state.localVoiceTranscriptions[id] = .failed(resourceId)
                }
                return state
            }
        }, completed: { [weak self, weak request] in
            guard let self, let request, self.localVoiceTranscriptionRequests[id] === request else { return }
            self.localVoiceTranscriptionRequests.removeValue(forKey: id)?.dispose()
            self.updateState { state in
                switch state.localVoiceTranscriptions[id] {
                case .loading, .running:
                    var state = state
                    state.localVoiceTranscriptions[id] = .failed(resourceId)
                    return state
                default:
                    return state
                }
            }
        }))
    }

    func updateTranscribeServerOfferKey(_ change: @escaping (inout TranscribeServerOfferKey) -> Void) {
        updateState { state in
            var state = state
            change(&state.transcribeServerOfferKey)
            return state
        }
    }

    func allowsServerTranscription(_ message: Message) -> Bool {
        if ChatTranscribeServerLines.isBoosted(peer: chatInteraction.peer, context: context) {
            return true
        }
        guard !context.isPremium, message.audioTranscription == nil else { return true }
        let currentTime = Int64(Date().timeIntervalSince1970)
        if let cooldownUntilTime = context.audioTranscriptionTrial.cooldownUntilTime, Int64(cooldownUntilTime) > currentTime {
            let context = self.context
            let time = stringForMediumDate(timestamp: cooldownUntilTime)
            let trialCount = context.appConfiguration.getGeneralValue("transcribe_audio_trial_weekly_number", orElse: 0)
            let usedString = L.conversation.freeTranscriptionCooldownTooltip(Int(trialCount))
            let waitString = L.conversation.freeTranscriptionWaitOrSubscribe(time)
            let fullString = "\(usedString) \(waitString)"
            showModalText(for: context.window, text: fullString, callback: { _ in
                AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .translations, false, nil, nil))
            })
            return false
        }
        let remainingCount = context.audioTranscriptionTrial.remainingCount
        showModalText(for: context.window, text: L.conversation.freeTranscriptionLimitTooltip(Int(remainingCount)))
        return true
    }

    func noteServerTranscriptionAnswer() {
        let trial = context.audioTranscriptionTrial
        TranscribeTrialMemo().noteServerAnswer(accountId: "\(context.account.peerId.toInt64())", remaining: trial.remainingCount, cooldownUntil: trial.cooldownUntilTime, now: Int64(Date().timeIntervalSince1970))
    }

    func writeServerChoice(_ id: MessageId, _ choice: TranscribeServerChoice?) -> Signal<Never, NoError> {
        return context.engine.messages.updateLocallyDerivedData(messageId: id, update: TranscribeServerChoice.update(choice))
    }

    func performTranscribeServerAction(_ message: Message, _ action: TranscribeServerAction) {
        switch action {
        case .askServer:
            transcribeOnServerAfterDevice(message)
        case .showDeviceText:
            showDeviceTranscription(message)
        case .showServerText:
            showKeptServerTranscription(message)
        }
    }

    func transcribeOnServerAfterDevice(_ message: Message) {
        let id = message.id
        guard !serverAskedMessages.contains(id), mode.customChatContents?.kind.isAIAssistant != true,
              id.peerId.namespace != Namespaces.Peer.SecretChat, id.namespace == Namespaces.Message.Cloud,
              !TranscribeServerChoice.isServerChosen(in: message), allowsServerTranscription(message) else { return }
        serverAskedMessages.insert(id)
        updateState { state in
            var state = state
            state.transribe[id] = .loading
            return state
        }
        let request = context.engine.messages.transcribeAudio(messageId: id) |> deliverOnMainQueue
        let write = writeServerChoice(id, TranscribeServerChoice(showsServerText: true)) |> deliverOnMainQueue
        transcribeDisposable.set(write.start(completed: { [weak self] in
            guard let self else { return }
            self.transcribeDisposable.set(request.start(next: { [weak self] result in
                guard let self else { return }
                self.serverAskedMessages.remove(id)
                switch result {
                case .success:
                    self.noteServerTranscriptionAnswer()
                    self.updateState { state in
                        var state = state
                        state.transribe[id] = .revealed(true)
                        return state
                    }
                case .error:
                    self.updateState { state in
                        var state = state
                        state.transribe.removeValue(forKey: id)
                        return state
                    }
                    _ = self.writeServerChoice(id, nil).start()
                }
            }), forKey: id)
        }), forKey: id)
    }

    func showDeviceTranscription(_ message: Message) {
        let id = message.id
        guard !serverAskedMessages.contains(id), TranscribeServerChoice.isServerChosen(in: message),
              let file = LocalVoiceTranscript.voiceFile(in: message),
              LocalVoiceTranscript.stored(in: message, resourceId: file.resource.id.stringRepresentation) != nil else { return }
        transcribeDisposable.set(writeServerChoice(id, TranscribeServerChoice(showsServerText: false)).start(), forKey: id)
        if #available(macOS 10.15, *) {
            switch uiState.with({ $0.localVoiceTranscriptions[id] }) {
            case nil, .failed?, .collapsed?:
                transcribeVoiceMessageLocally(message, file: file)
            default:
                break
            }
        }
    }

    func showKeptServerTranscription(_ message: Message) {
        let id = message.id
        guard !serverAskedMessages.contains(id), TranscribeServerChoice.keptServerText(in: message) != nil else { return }
        transcribeDisposable.set(writeServerChoice(id, TranscribeServerChoice(showsServerText: true)).start(), forKey: id)
        updateState { state in
            var state = state
            state.transribe[id] = .revealed(true)
            return state
        }
    }
}
