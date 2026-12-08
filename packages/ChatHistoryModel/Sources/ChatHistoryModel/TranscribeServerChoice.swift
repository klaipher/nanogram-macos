import Foundation
import MessageUtils
import Postbox
import TelegramCore

public struct TranscribeServerChoice: Codable, Equatable {
    public static let derivedDataKey = "nanogram.serverChoice"

    public let showsServerText: Bool

    public init(showsServerText: Bool) {
        self.showsServerText = showsServerText
    }

    public static func stored(in message: Message) -> TranscribeServerChoice? {
        return message.derivedDataAttribute?.data[derivedDataKey]?.get(TranscribeServerChoice.self)
    }

    public static func isServerChosen(in message: Message) -> Bool {
        return stored(in: message)?.showsServerText == true && message.audioTranscription != nil
    }

    public static func keptServerText(in message: Message) -> String? {
        guard stored(in: message)?.showsServerText == false,
              let transcription = message.audioTranscription, !transcription.isPending, transcription.error == nil,
              !transcription.text.isEmpty, transcription.id != 0 else {
            return nil
        }
        return transcription.text
    }

    public static func update(_ choice: TranscribeServerChoice?) -> ([String: CodableEntry]) -> [String: CodableEntry] {
        return { data in
            var data = data
            if let choice, let entry = CodableEntry(choice) {
                data[derivedDataKey] = entry
            } else {
                data.removeValue(forKey: derivedDataKey)
            }
            return data
        }
    }
}
