import Foundation
import MediaDecodeXPC
import XCTest

func skipUnlessMediaDecodeServiceIsEmbedded() throws {
    let host = Bundle.main.bundleURL
    let service = host.appendingPathComponent("Contents/XPCServices/\(MediaDecodeLimits.bundleName)")
    try XCTSkipIf(Bundle(url: service)?.bundleIdentifier == nil, "\(MediaDecodeLimits.bundleName) is not embedded in the test host \(host.path): ChunkMediaPlayerV2 decodes only through MediaDecodeClient.shared, which connects to that XPC service, so no frame can be decoded or played in this process")
}
