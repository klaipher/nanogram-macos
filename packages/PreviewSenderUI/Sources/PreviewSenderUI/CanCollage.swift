import Foundation
import TelegramTheme

public func canCollagesFromUrl(_ urls: [URL]) -> Bool {
    guard !urls.isEmpty else { return false }
    var musicCount = 0
    for url in urls {
        let mime = MIMEType(url.path)
        if mime == "image/webp" { return false }
        if mime.hasPrefix("audio/") { musicCount += 1 }
    }
    return musicCount == 0 || musicCount == urls.count
}
