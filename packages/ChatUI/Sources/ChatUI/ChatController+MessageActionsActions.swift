import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import AlertsUI
import ChatHistoryModel
import LocalAudioTranscription
import Localization
import NanogramRuntime
import FeatureNavigation
import InputDataUI
import TelegramContext
import TelegramUtils

extension ChatController {
    func installMessageActionsActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.requestMessageActionCallback = { [weak self] messageId, isGame, data in
            if let strongSelf = self {
                switch strongSelf.mode {
                case .history, .thread, .customChatContents:
                    if let contents = strongSelf.mode.customChatContents, contents.keyboardCallback(messageId: messageId, data: data?.data) {
                        return
                    }
                    let applyResult:(MessageActionCallbackResult) -> Void = { [weak strongSelf] result in
                        if let strongSelf = strongSelf {
                            switch result {
                            case .none:
                                strongSelf.botCallbackAlertMessage.set(.single(("", false)))
                            case let .toast(text):
                                strongSelf.botCallbackAlertMessage.set(.single((text, false)))
                            case let .alert(text):
                                strongSelf.botCallbackAlertMessage.set(.single((text, true)))
                            case let .url(url):
                                if isGame {
                                    ChatNavigationHooks.shared.openBrowserTab(context, .game(url: url, peerId: strongSelf.chatInteraction.peerId, messageId: messageId))
                                } else {
                                    LinkHooks.shared.openExternalLink(url, !(strongSelf.chatInteraction.peer?.isVerified ?? false))
                                }
                            }
                        }
                    }
                    strongSelf.botCallbackAlertMessage.set(.single((L.chat.inlineRequestLoading, false)))
                    strongSelf.messageActionCallbackDisposable.set((context.engine.messages.requestMessageActionCallback(messageId: messageId, isGame:isGame, password: nil, data: data?.data) |> deliverOnMainQueue).start(next: applyResult, error: { [weak strongSelf] error in
                        
                        strongSelf?.botCallbackAlertMessage.set(.single(("", false)))
                        if let data = data, data.requiresPassword {
                            var errorText: String? = nil
                            var install2Fa = false
                            switch error {
                            case .invalidPassword:
                                let password = InputPasswordController(context: context, title: L.bot.transferOwnershipPasswordTitle, desc: L.bot.transferOwnershipPasswordDesc, checker: { pwd in
                                    return context.engine.messages.requestMessageActionCallback(messageId: messageId, isGame: isGame, password: pwd, data: data.data)
                                        |> deliverOnMainQueue
                                        |> beforeNext { result in
                                            applyResult(result)
                                        }
                                        |> ignoreValues
                                        |> `catch` { error -> Signal<Never, InputPasswordValueError> in
                                            switch error {
                                            case .generic:
                                                return .fail(.generic)
                                            case .invalidPassword:
                                                return .fail(.wrong)
                                            default:
                                                return .fail(.generic)
                                            }
                                    } 
                                })
                                if let password {
                                    showModal(with: password, for: context.window)
                                }
                            case .authSessionTooFresh:
                                errorText = L.bot.transferOwnerErrorText
                            case .twoStepAuthMissing:
                                errorText = L.bot.transferOwnerErrorText
                                install2Fa = true
                            case .twoStepAuthTooFresh:
                                errorText = L.bot.transferOwnerErrorText
                            default:
                                break
                            }
                            if let errorText = errorText {
                                verifyAlert_button(for: context.window, header: L.bot.transferOwnerErrorTitle, information: errorText, ok: L.modal.ok, cancel: L.modal.cancel, option: install2Fa ? L.bot.transferOwnerErrorEnable2FA : nil, successHandler: { result in
                                    switch result {
                                    case .basic:
                                        break
                                    case .thrid:
                                        let presentController: (ViewController, Bool, Bool) -> Void = { controller, isRoot, animated in
                                            let navigation = context.bindings.rootNavigation()
                                            if isRoot {
                                                navigation.removeUntil(ChatController.self)
                                            }
                                            if !animated {
                                                navigation.stackInsert(controller, at: navigation.stackCount)
                                            } else {
                                                navigation.push(controller)
                                            }
                                        }
                                        LoomScreens.open("settings.twostep", context: context, native: ["presentController": presentController], presentation: .push)
                                    }
                                })
                            }
                        }
                        
                    }))
                case .scheduled:
                    break
                case .pinned:
                    break
                case .customLink:
                    break
                case .preview:
                    break
                }
                
            }
        }

        chatInteraction.revealMedia = { [weak self] message in
            
            if message.isSensitiveContent(platform: "ios", contentSettings: context.contentSettings) {
                
                if !context.contentConfig.sensitiveContentEnabled, context.contentConfig.canAdjustSensitiveContent {
                    let need_verification = context.appConfiguration.getBoolValue("need_age_video_verification", orElse: false)
                    
                    if need_verification {
                        LoomScreens.open(
                            "account.verifyage",
                            context: context,
                            state: ["country": .string(context.appConfiguration.getStringValue("verify_age_country", orElse: ""))],
                            presentation: .modal
                        )
                        return
                    }
                }
                if context.contentConfig.sensitiveContentEnabled {
                    self?.updateState { current in
                        var current = current
                        current.mediaRevealed.insert(message.id)
                        return current
                    }
                } else {
                    verifyAlert(for: context.window, header: L.chat.sensitiveContent, information: L.chat.sensitiveContentConfirm, ok: L.chat.sensitiveContentConfirmOk, option: context.contentConfig.canAdjustSensitiveContent ? L.chat.sensitiveContentConfirmThird : nil, optionIsSelected: false, successHandler: { result in
                        self?.updateState { current in
                            var current = current
                            current.mediaRevealed.insert(message.id)
                            return current
                        }
                        if result == .thrid {
                            let _ = updateRemoteContentSettingsConfiguration(postbox: context.account.postbox, network: context.account.network, sensitiveContentEnabled: true).start()
                            let messages = self?.historyView?.originalView?.entries.compactMap { $0.message } ?? []
                            self?.updateState { current in
                                var current = current
                                for message in messages {
                                    current.mediaRevealed.insert(message.id)
                                }
                                return current
                            }
                        }
                    })
                }
            } else {
                self?.updateState { current in
                    var current = current
                    current.mediaRevealed.insert(message.id)
                    return current
                }
            }
            
        }

        chatInteraction.transcribeServerAction = { [weak self] message, action in
            self?.performTranscribeServerAction(message, action)
        }

        chatInteraction.transcribeAudio = { [weak self] message in
            
            let messageId = message.id
            
            guard let strongSelf = self else {
                return
            }
            
         
            let serverChosen = TranscribeServerChoice.isServerChosen(in: message)
            if let file = LocalVoiceTranscript.voiceFile(in: message) {
                let route = TranscribeOnServerRule.route(
                    switchOn: strongSelf.uiState.with({ $0.localVoiceTranscriptionSwitchOn }),
                    deviceRuns: strongSelf.uiState.with({ $0.useLocalVoiceTranscription }),
                    serverChosen: serverChosen,
                    isSecretChat: messageId.peerId.namespace == Namespaces.Peer.SecretChat
                )
                switch route {
                case .device:
                    if #available(macOS 10.15, *) {
                        strongSelf.transcribeVoiceMessageLocally(message, file: file)
                        return
                    }
                case .deviceUnavailable:
                    if messageId.peerId.namespace == Namespaces.Peer.SecretChat || messageId.namespace != Namespaces.Message.Cloud || strongSelf.mode.customChatContents?.kind.isAIAssistant == true || !TranscribeOnServerButton.isEnabled {
                        showModalText(for: strongSelf.context.window, text: L.chat.inputDictationErrorUnavailable)
                    } else {
                        verifyAlert_button(for: strongSelf.context.window, information: L.chat.inputDictationErrorUnavailable, ok: L.chat.voiceTranscriptionTranscribeOnServer, successHandler: { [weak strongSelf] _ in
                            strongSelf?.transcribeOnServerAfterDevice(message)
                        })
                    }
                    return
                case .server:
                    break
                }
            }

            guard strongSelf.mode.customChatContents?.kind.isAIAssistant != true else { return }

            let value: [MessageId : TranscribeAudioState] = strongSelf.uiState.with { $0.transribe }
           
            if let value = value[messageId] {
                strongSelf.updateState { state in
                    var state = state
                    switch value {
                    case let .revealed(success):
                        state.transribe[messageId] = .collapsed(success)
                    case let .collapsed(success):
                        state.transribe[messageId] = .revealed(success)
                    case .loading:
                        break
                    }
                    return state
                }
            } else {
                
                if serverChosen, let kept = message.audioTranscription, !kept.isPending, kept.error == nil, !kept.text.isEmpty {
                    strongSelf.updateState { state in
                        var state = state
                        state.transribe[messageId] = .revealed(true)
                        return state
                    }
                    return
                }

                func transcribeOnServer() {
                guard strongSelf.allowsServerTranscription(message) else { return }

                strongSelf.updateState { state in
                    var state = state
                    state.transribe[messageId] = .loading
                    return state
                }
                
                let signal = context.engine.messages.transcribeAudio(messageId: messageId)
                |> deliverOnMainQueue

                strongSelf.transcribeDisposable.set(signal.start(next: { [weak strongSelf] result in
                    guard let strongSelf = strongSelf else { return }
                    strongSelf.updateState { state in
                        var state = state
                        switch result {
                        case .success:
                            state.transribe[messageId] = .revealed(true)
                        case .error:
                            state.transribe[messageId] = .revealed(false)
                        }
                        return state
                    }
                    if case .success = result {
                        strongSelf.noteServerTranscriptionAnswer()
                    }
                    
                }), forKey: messageId)
                }

                if let file = message.media.first as? TelegramMediaFile, LocalAudioTranscription.shouldTranscribeLocally(isEnabled: LocalAudioTranscription.isEnabled, isVoice: file.isVoice, hasServerTranscription: message.audioTranscription != nil) {
                    strongSelf.updateState { state in
                        var state = state
                        state.transribe[messageId] = .loading
                        return state
                    }
                    let mediaBox = context.account.postbox.mediaBox
                    let fetch = fetchedMediaResource(mediaBox: mediaBox, userLocation: .peer(messageId.peerId), userContentType: .audio, reference: .media(media: .message(message: MessageReference(message), media: file), resource: file.resource))
                    let languages = LocalAudioTranscription.localeCandidates(appLanguage: appAppearance.languageCode)
                    let signal = mediaBox.resourceData(file.resource)
                    |> filter { $0.complete }
                    |> take(1)
                    |> deliverOn(Queue.concurrentDefaultQueue())
                    |> mapToSignal { data -> Signal<Bool, NoError> in
                        return transcribeLeasedVoice(data, transcribe: { path in
                            return LocalAudioTranscription.shared.transcribe(path: path, localeIdentifiers: languages)
                        })
                        |> mapToSignal { text -> Signal<Bool, NoError> in
                            guard let text = text else {
                                return .single(false)
                            }
                            return context.engine.messages.storeLocallyTranscribedAudio(messageId: messageId, text: text, isFinal: true, error: nil) |> map { never -> Bool in switch never {} } |> then(.single(true))
                        }
                    }
                    |> deliverOnMainQueue
                    let disposable = DisposableSet()
                    disposable.add(fetch.start())
                    disposable.add(signal.start(next: { [weak strongSelf] success in
                        guard let strongSelf = strongSelf else { return }
                        strongSelf.updateState { state in
                            var state = state
                            if success {
                                state.transribe[messageId] = .revealed(true)
                            } else {
                                state.transribe.removeValue(forKey: messageId)
                            }
                            return state
                        }
                        if !success {
                            showModalText(for: context.window, text: "Not available on this Mac yet. The speech model for your language may still be downloading, or speech recognition is not allowed in System Settings > Privacy & Security. Try again in a moment.")
                        }
                    }))
                    strongSelf.transcribeDisposable.set(disposable, forKey: messageId)
                } else {
                    transcribeOnServer()
                }
            }

        }
    }
}
