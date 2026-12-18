import Foundation

public func retireUnprotectedAccountExport(rootPath: String) -> Bool {
    let path = (rootPath as NSString).appendingPathComponent("accounts-shared-data")
    return unlink(path) == 0 || errno == ENOENT
}
