import CryptoKit
import Foundation

enum SharingError: Error { case invalid, disabled, untrusted, outdated, unavailable }

struct Binding: Codable, Equatable {
    let repo: String
    let login: String
    let issue: Int
    var valid: Bool {
        repo == "zch66883/quota-board" && !login.isEmpty && (1...2_147_483_647).contains(issue)
    }
}

// The monitor may send only this envelope. The issue number authenticates the
// route, and a separate key on each sender distinguishes shared GitHub logins.
struct RenewalBox: Codable, Equatable {
    let v: Int
    let kid: String
    let sender: Data
    let enc: Data
    let ct: Data

    static func fingerprint(_ key: Data) -> String {
        SHA256.hash(data: key).map { String(format: "%02x", $0) }.joined()
    }

    static func context(_ issue: Int) -> Data {
        Data("zch66883/quota-board/renewals/v1/issues/\(issue)".utf8)
    }

    static func seal(_ reading: StoreReading, issue: Int, recipient: P256.KeyAgreement.PublicKey,
                     sender: P256.KeyAgreement.PrivateKey) throws -> Self {
        guard issue > 0, reading.canShare else { throw SharingError.invalid }
        // Fixed-size JSON before HPKE so the number of digits isn't observable.
        var payload = try JSONEncoder().encode(reading)
        guard payload.count <= 256 else { throw SharingError.invalid }
        payload.append(Data(repeating: 32, count: 256 - payload.count))
        var tx = try HPKE.Sender(recipientKey: recipient, ciphersuite: .P256_SHA256_AES_GCM_256,
                                 info: context(issue), authenticatedBy: sender)
        return try Self(v: 1, kid: fingerprint(recipient.x963Representation),
                        sender: sender.publicKey.x963Representation, enc: tx.encapsulatedKey,
                        ct: tx.seal(payload))
    }

    func open<K: HPKEDiffieHellmanPrivateKey>(issue: Int, using key: K) throws -> StoreReading
        where K.PublicKey == P256.KeyAgreement.PublicKey {
        guard issue > 0, v == 1, kid == Self.fingerprint(key.publicKey.x963Representation),
              sender.count == 65, enc.count == 65, ct.count == 272 else { throw SharingError.invalid }
        var rx = try HPKE.Recipient(privateKey: key, ciphersuite: .P256_SHA256_AES_GCM_256,
                                    info: Self.context(issue), encapsulatedKey: enc,
                                    authenticatedBy: P256.KeyAgreement.PublicKey(x963Representation: sender))
        let value = try JSONDecoder().decode(StoreReading.self, from: rx.open(ct))
        guard value.canShare else { throw SharingError.invalid }
        return value
    }
}

extension StoreReading {
    var canShare: Bool {
        eligible && price.sign.utf8.count <= 4 &&
            StoreMoney.one([price.shown]) == price && StoreMoney.one([balance.shown]) == balance
    }
    func fresh(at now: Date) -> Bool {
        guard canShare, let days = RenewalPolicy.daysTo(renewal, from: now), (0...400).contains(days),
              verified > 0, verified <= Int(now.timeIntervalSince1970) + 120 else { return false }
        let age = Int(now.timeIntervalSince1970) - verified
        if RenewalPolicy.window(renewal, now: now) {
            return age <= 4 * 3600 && RenewalPolicy.window(renewal, now: Date(timeIntervalSince1970: Double(verified)))
        }
        return age <= 15 * 3600
    }
}

struct MeterSnapshot: Decodable {
    let auth, active: Bool
    let partial, original: Bool?
    let error: String?
    let reading: StoreReading?
    func lastVerified(at now: Date) -> Int? {
        guard let value = reading, value.canShare, value.verified > 0,
              value.verified <= Int(now.timeIntervalSince1970) + 120 else { return nil }
        return value.verified
    }
    func confirmed(at now: Date) -> StoreReading? {
        guard active, auth, partial == false, original == false, error == nil,
              let value = reading, value.fresh(at: now) else { return nil }
        return value
    }
}

struct ShareConsent: Codable, Equatable {
    let version: Int
    let binding: Binding
    let recipient: String
    let sender: Data
}

struct Sharing {
    let store: Store
    let destination: String
    init(store: Store, destination: String = boardRecipient) {
        self.store = store
        self.destination = destination
    }
    var folder: URL { store.monitor.appendingPathComponent("Renewals") }
    var privateStore: URL { store.root.appendingPathComponent("private-store") }
    var consentURL: URL { folder.appendingPathComponent("share.json") }
    var senderURL: URL { privateStore.appendingPathComponent("sender.key") }
    var hasConsentFile: Bool { store.fm.fileExists(atPath: consentURL.path) }
    var ready: Bool { store.fm.isExecutableFile(atPath: folder.appendingPathComponent("board").path) }
    var fingerprint: String { RenewalBox.fingerprint(Data(base64Encoded: destination) ?? Data()) }
    var destinationKey: P256.KeyAgreement.PublicKey {
        get throws {
            guard let data = Data(base64Encoded: destination) else { throw SharingError.invalid }
            return try P256.KeyAgreement.PublicKey(x963Representation: data)
        }
    }
    func binding() throws -> Binding {
        let url = store.monitor.appendingPathComponent("public.json")
        let data = try JSONDecoder().decode(Binding.self, from: Data(contentsOf: url))
        guard data.valid else { throw SharingError.invalid }
        return data
    }
    func meterSnapshot() -> MeterSnapshot? {
        let url = store.root.appendingPathComponent("apple-monitor.json")
        guard let data = try? Data(contentsOf: url), data.count <= 65536 else { return nil }
        return try? JSONDecoder().decode(MeterSnapshot.self, from: data)
    }
    func reading(at now: Date) -> StoreReading? {
        meterSnapshot()?.confirmed(at: now)
    }
    func privateKey() throws -> P256.KeyAgreement.PrivateKey {
        let file = try store.fm.attributesOfItem(atPath: senderURL.path)
        guard file[.type] as? FileAttributeType == .typeRegular,
              file[.posixPermissions] as? Int == 0o600, file[.ownerAccountID] as? UInt32 == getuid()
        else { throw SharingError.untrusted }
        return try P256.KeyAgreement.PrivateKey(rawRepresentation: Data(contentsOf: senderURL))
    }
    func checkedConsent() throws -> ShareConsent {
        let consent = try JSONDecoder().decode(ShareConsent.self, from: Data(contentsOf: consentURL))
        guard consent.version == 1, consent.recipient == fingerprint,
              consent.binding == (try binding()), consent.sender == (try privateKey()).publicKey.x963Representation
        else { throw SharingError.disabled }
        return consent
    }
    func enable(for expected: Binding) throws {
        guard ready, expected == (try binding()) else { throw SharingError.invalid }
        _ = try destinationKey
        try store.fm.createDirectory(at: privateStore, withIntermediateDirectories: true,
                                     attributes: [.posixPermissions: 0o700])
        if !store.fm.fileExists(atPath: senderURL.path) {
            try P256.KeyAgreement.PrivateKey().rawRepresentation.write(to: senderURL, options: .withoutOverwriting)
        }
        let data = try ShareConsent(version: 1, binding: expected, recipient: fingerprint,
                                    sender: privateKey().publicKey.x963Representation)
        try JSONEncoder().encode(data).write(to: consentURL, options: .atomic)
        _ = try checkedConsent()
    }
    func disable() throws {
        if hasConsentFile { try store.fm.removeItem(at: consentURL) }
    }
    func report(issue: Int, at now: Date) throws -> RenewalBox {
        let consent = try checkedConsent()
        guard consent.binding.issue == issue, let value = reading(at: now) else { throw SharingError.unavailable }
        return try RenewalBox.seal(value, issue: issue, recipient: destinationKey, sender: privateKey())
    }
}
