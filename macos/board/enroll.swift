// Run on the designated administrator's Mac only. Never print secret material.
// The resulting public key is pinned in the release reviewed by participants.
import Foundation
import CryptoKit

umask(0o077)
let fm = FileManager.default
let base = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/QuotaBoardLocal/private-store")
let file = base.appendingPathComponent("administrator.enclave")
do {
    try fm.createDirectory(at: base, withIntermediateDirectories: true,
                           attributes: [.posixPermissions: 0o700])
    guard SecureEnclave.isAvailable else { throw CocoaError(.featureUnsupported) }
    if !fm.fileExists(atPath: file.path) {
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey()
        try key.dataRepresentation.write(to: file, options: .withoutOverwriting)
    }
    let restored = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: Data(contentsOf: file))
    print(restored.publicKey.x963Representation.base64EncodedString())
} catch {
    fputs("无法在本机安全隔区创建或恢复接收密钥。请检查系统和本机目录权限。\n", stderr)
    exit(1)
}
