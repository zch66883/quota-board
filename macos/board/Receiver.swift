import Foundation
import CryptoKit

struct Pin: Codable, Equatable {
    let sender: Data
    let verified: Int
}

// Trust the first authenticated, fresh report for each existing issue. Pin it
// on this Mac. Don't silently change a device key or go back to an older read.
struct Receiver {
    let url: URL
    // Only the designated viewer reads this local index. A missing report
    // doesn't tell us whether a member opted out or couldn't refresh.
    func lastVerified(at now: Date) -> [String: Int] {
        guard let bytes = try? Data(contentsOf: url),
              let pins = try? JSONDecoder().decode([String: Pin].self, from: bytes) else { return [:] }
        let limit = Int(now.timeIntervalSince1970) + 120
        return pins.compactMapValues { $0.verified > 0 && $0.verified <= limit ? $0.verified : nil }
    }

    func accept<K: HPKEDiffieHellmanPrivateKey>(_ box: RenewalBox, issue: Int,
            key: K, now: Date) throws -> StoreReading where K.PublicKey == P256.KeyAgreement.PublicKey {
        let reading = try box.open(issue: issue, using: key)
        guard reading.fresh(at: now) else { throw SharingError.outdated }
        let lock = open(url.appendingPathExtension("lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw SharingError.unavailable }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw SharingError.unavailable }
        var pins: [String: Pin] = [:]
        if FileManager.default.fileExists(atPath: url.path) {
            pins = try JSONDecoder().decode([String: Pin].self, from: Data(contentsOf: url))
        }
        let slot = String(issue)
        if let old = pins[slot] {
            guard old.sender == box.sender else { throw SharingError.untrusted }
            guard reading.verified >= old.verified else { throw SharingError.outdated }
        }
        let pin = Pin(sender: box.sender, verified: reading.verified)
        if pins[slot] != pin {
            pins[slot] = pin
            try JSONEncoder().encode(pins).write(to: url, options: .atomic)
        }
        return reading
    }
}

struct BoardRow: Encodable {
    let issue: Int
    let name: String
    let mine: Bool
    let state: String
    let reading: StoreReading?
    let identity: String?
    let lastVerified: Int?
}

struct BoardResult {
    var quotas = [[String: Any]]()
    var rows = [BoardRow]()
    var ownVerified = false
    var administrator = false
    var offline = false
    func response() throws -> [String: Any] {
        ["issues": quotas, "rows": try JSONSerialization.jsonObject(with: JSONEncoder().encode(rows)),
         "administrator": administrator, "offline": offline, "verified": ownVerified]
    }
}

struct Board {
    let sharing: Sharing

    func administrator() -> SecureEnclave.P256.KeyAgreement.PrivateKey? {
        let url = sharing.privateStore.appendingPathComponent("administrator.enclave")
        guard let data = try? Data(contentsOf: url),
              let key = try? SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: data),
              key.publicKey.x963Representation.base64EncodedString() == sharing.destination else { return nil }
        return key
    }

    func build<K: HPKEDiffieHellmanPrivateKey>(issues: [[String: Any]], using key: K?,
                                             now: Date, offline: Bool = false) throws -> BoardResult
        where K.PublicKey == P256.KeyAgreement.PublicKey {
        let me = try sharing.binding()
        let meter = sharing.meterSnapshot()
        let local = meter?.confirmed(at: now)
        let ownTime = meter?.lastVerified(at: now)
        let receiver = Receiver(url: sharing.privateStore.appendingPathComponent("pins.json"))
        let history = key == nil ? [:] : receiver.lastVerified(at: now)
        var result = BoardResult(administrator: key != nil, offline: offline)
        var included = Set<Int>()
        for issue in issues {
            guard issue["pull_request"] == nil,
                  let level = issue["author_association"] as? String,
                  ["OWNER", "COLLABORATOR", "MEMBER"].contains(level),
                  let number = issue["number"] as? Int, number > 0, number <= 2_147_483_647,
                  let body = issue["body"] as? String, body.utf8.count < 65536,
                  let raw = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
                  let name = raw["name"] as? String, !name.isEmpty, name.count <= 100,
                  raw["windows"] is [Any], included.insert(number).inserted else { continue }
            // Never accept a "private" plaintext row from GitHub. Only allow
            // the usual quota fields through to the existing quota renderer.
            let allowed = ["name","plan","windows","resetCards","reportedAt","version","updateStatus"]
            let quota = raw.filter { allowed.contains($0.key) }
            let publicBody = try JSONSerialization.data(withJSONObject: quota)
            result.quotas.append(["number": number, "author_association": level,
                                   "body": String(decoding: publicBody, as: UTF8.self)])
            let mine = number == me.issue
            if !mine && key == nil { continue }
            var state = "waiting"
            let prior = mine ? ownTime : history[String(number)]
            var value: StoreReading?
            var identity: String?
            if let key, let encoded = raw["renewalBox"] as? [String: Any] {
                do {
                    let bytes = try JSONSerialization.data(withJSONObject: encoded)
                    let box = try JSONDecoder().decode(RenewalBox.self, from: bytes)
                    value = try receiver.accept(box, issue: number, key: key, now: now)
                    identity = String(RenewalBox.fingerprint(box.sender).prefix(16))
                    state = "shared"
                    if mine { result.ownVerified = value == local && box.sender == (try? sharing.checkedConsent())?.sender }
                } catch SharingError.outdated { state = "outdated" }
                  catch SharingError.untrusted { state = "changed" }
                  catch { state = "invalid" }
            }
            if mine {
                value = local
                state = local == nil ? "unavailable" : "local"
            } else if state == "waiting", prior != nil {
                state = "missing"
            }
            result.rows.append(BoardRow(issue: number, name: name, mine: mine, state: state,
                                        reading: value, identity: identity, lastVerified: value?.verified ?? prior))
        }
        if !included.contains(me.issue) {
            let name = sharing.store.overview().snapshot?.published.name ?? "本机"
            result.rows.append(BoardRow(issue: me.issue, name: name, mine: true,
                                 state: local == nil ? "unavailable" : "local", reading: local, identity: nil,
                                 lastVerified: ownTime))
        }
        return result
    }
}
