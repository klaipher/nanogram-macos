import Foundation
import TelegramCore

public enum ParsedWallpaperLink {
    case slug(String, WallpaperSettings)
    case gradient(Int64?, [UInt32], WallpaperSettings)
}

func wallpaperLinkColors(_ value: String) -> [UInt32] {
    let components = value.components(separatedBy: "~")
    if components.count > 1 {
        return components.compactMap(parseWallpaperLinkColor)
    }
    let hyphenated = value.components(separatedBy: "-")
    guard hyphenated.count <= 2 else {
        return []
    }
    return hyphenated.compactMap(parseWallpaperLinkColor)
}

private let wallpaperHexCharacters = CharacterSet(charactersIn: "#0123456789abcdef")

private func parseWallpaperLinkColor(_ value: String) -> UInt32? {
    let hex = "#" + value
    let length = hex.utf16.count
    guard (7 ... 9).contains(length),
          hex.lowercased().unicodeScalars.allSatisfy(wallpaperHexCharacters.contains) else {
        return nil
    }

    guard let rgb = UInt32(value.prefix(6).prefix(while: { $0 != "#" }), radix: 16) else { return nil }
    let alpha: UInt32
    if length == 9 {
        alpha = UInt32(value.dropFirst(6).prefix(while: { $0 != "#" }), radix: 16) ?? 0
    } else {
        alpha = 255
    }
    return (alpha << 24) | rgb
}
