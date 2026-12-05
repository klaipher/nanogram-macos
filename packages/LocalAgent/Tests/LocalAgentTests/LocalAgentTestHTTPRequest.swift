import Foundation

func readWholeHTTPRequest(_ fd: Int32) -> String {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 65536)
    while !isWholeHTTPRequest(data) {
        let count = read(fd, &buffer, buffer.count)
        if count < 0 && errno == EINTR {
            continue
        }
        if count <= 0 {
            break
        }
        data.append(buffer, count: count)
    }
    return String(decoding: data, as: UTF8.self)
}

func isWholeHTTPRequest(_ request: Data) -> Bool {
    guard let separator = request.range(of: Data("\r\n\r\n".utf8)) else {
        return false
    }
    let head = String(decoding: request[request.startIndex ..< separator.lowerBound], as: UTF8.self)
    let length = head.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }.flatMap { Int($0.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)) } ?? 0
    return request.distance(from: separator.upperBound, to: request.endIndex) >= length
}
