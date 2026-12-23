// Synthetic stores only. No Secure Enclave, App Store, real home folder or network.
import Foundation
import CryptoKit

@main struct Checks {
    static func main() throws {
        umask(0o077)
        let fm = FileManager.default
        let tmp = URL(fileURLWithPath: CommandLine.arguments[1])
        let admin = P256.KeyAgreement.PrivateKey()
        let recipient = admin.publicKey.x963Representation.base64EncodedString()
        let now = RenewalPolicy.date("2031-01-20", hour: 11)!
        var count = 0
        func check(_ condition: Bool, _ name: String) {
            precondition(condition, name)
            count += 1
        }
        func rejects(_ name: String, _ task: () throws -> Void) {
            do { try task(); fatalError("accepted \(name)") }
            catch { count += 1 }
        }
        func dump<T: Encodable>(_ value: T) throws -> Any {
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        }
        func machine(_ id: Int) throws -> Sharing {
            let base = tmp.appendingPathComponent(String(id))
            let store = Store(root: base.appendingPathComponent("meter"), monitor: base.appendingPathComponent("monitor"))
            let sharing = Sharing(store: store, destination: recipient)
            for folder in [sharing.folder, sharing.privateStore] {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            let helper = sharing.folder.appendingPathComponent("board")
            fm.createFile(atPath: helper.path, contents: Data(), attributes: [.posixPermissions: 0o700])
            let binding = Binding(repo: "zch66883/quota-board", login: "same-user", issue: id)
            try JSONEncoder().encode(binding).write(to: store.monitor.appendingPathComponent("public.json"))
            return sharing
        }
        func reading(_ balance: Int, at: Date? = nil, due: String = "2031-01-23") throws -> StoreReading {
            try StoreReading(time: at ?? now, plan: StorePlan(next: due, price: StoreMoney(sign: "$", cents: 2400)),
                             balance: StoreMoney(sign: "$", cents: balance))
        }
        func write(_ client: Sharing, _ r: StoreReading, options: [String: Any] = [:]) throws {
            var state: [String: Any] = [
                "active": true, "auth": true, "partial": false, "original": false,
                "reading": try dump(r), "secret": "NEVER_UPLOAD", "ledger": ["private entry"]
            ]
            for (k, v) in options { state[k] = v }
            try JSONSerialization.data(withJSONObject: state).write(to: client.store.root.appendingPathComponent("apple-monitor.json"))
        }
        func issue(_ id: Int, _ box: RenewalBox?, name: String = "Demo") throws -> [String: Any] {
            var body: [String: Any] = ["name": name, "windows": [], "plan": "free",
                                        "reading": "DO_NOT_TRUST", "private": ["balance": "DO_NOT_TRUST"]]
            if let box { body["renewalBox"] = try dump(box) }
            let text = String(decoding: try JSONSerialization.data(withJSONObject: body), as: UTF8.self)
            return ["number": id, "author_association": "COLLABORATOR", "body": text]
        }
        let a = try machine(51), b = try machine(52), c = try machine(53)
        let small = try reading(120), large = try reading(12345678)
        try write(a, small); try write(b, large); try write(c, small)
        rejects("no consent") { _ = try a.report(issue: 51, at: now) }
        check(!fm.fileExists(atPath: a.senderURL.path), "no sender key by default")
        try a.enable(for: a.binding()); try b.enable(for: b.binding())
        let aa = try a.report(issue: 51, at: now), bb = try b.report(issue: 52, at: now)
        check(aa.sender != bb.sender, "per-device identity for same login")
        check(aa.ct.count == 272 && bb.ct.count == 272, "fixed-length ciphertext")
        check(try aa.open(issue: 51, using: admin) == small, "recipient reads A")
        check(try bb.open(issue: 52, using: admin) == large, "recipient reads B")
        check(try a.report(issue: 51, at: now) != aa, "fresh encapsulation")
        let envelope = String(decoding: try JSONEncoder().encode(bb), as: UTF8.self)
        for s in ["NEVER_UPLOAD", "reading", "2031-01-23", "balance", "price", "ledger", "12345678"] {
            check(!envelope.contains(s), "no plaintext in envelope")
        }
        rejects("unrelated recipient") { _ = try aa.open(issue: 51, using: P256.KeyAgreement.PrivateKey()) }
        rejects("A reads B") { _ = try bb.open(issue: 52, using: a.privateKey()) }
        rejects("A publishes to B") { _ = try a.report(issue: 52, at: now) }
        rejects("copy to another issue") { _ = try aa.open(issue: 52, using: admin) }
        var bad = aa.ct; bad[bad.startIndex + 10] ^= 1
        let corrupt = RenewalBox(v: 1, kid: aa.kid, sender: aa.sender, enc: aa.enc, ct: bad)
        rejects("corrupt report") { _ = try corrupt.open(issue: 51, using: admin) }
        let otherSender = RenewalBox(v: 1, kid: aa.kid, sender: bb.sender, enc: aa.enc, ct: aa.ct)
        rejects("swapped sender") { _ = try otherSender.open(issue: 51, using: admin) }
        let list = try [issue(51, aa), issue(52, bb), issue(53, nil), issue(54, nil)]
        let holder = Board(sharing: c)
        let snapshot = try holder.build(issues: list, using: admin, now: now)
        check(snapshot.administrator && snapshot.rows.count == 4, "all enrolled and waiting devices")
        check(snapshot.rows.compactMap(\.reading) == [small, large, small], "correct admin reads")
        check(snapshot.rows.last?.state == "waiting" && snapshot.rows.last?.reading == nil, "no invented values")
        let absent = try holder.build(issues: [issue(51, nil), issue(54, nil)], using: admin, now: now)
        check(absent.rows[0].state == "missing" && absent.rows[0].lastVerified == small.verified,
              "past participation does not imply continued sharing")
        check(absent.rows[0].reading == nil && absent.rows[0].identity == nil, "time only for absent reports")
        check(absent.rows[1].state == "waiting" && absent.rows[1].lastVerified == nil, "no history if never seen")
        let noRemoteData = String(decoding: try JSONEncoder().encode(absent.rows.filter { !$0.mine }), as: UTF8.self)
        check(!noRemoteData.contains("2031-01-23") && !noRemoteData.contains("cents"), "no old amounts for withdrawn data")
        let memberWithoutKey: P256.KeyAgreement.PrivateKey? = nil
        let noKey = try holder.build(issues: list, using: memberWithoutKey, now: now)
        check(noKey.rows.count == 1 && noKey.rows[0].mine, "no team history even on a device with pins but no key")
        try write(c, small, options: ["error":"account"])
        let failedLocal = try holder.build(issues: [], using: admin, now: now, offline: true)
        check(failedLocal.rows[0].lastVerified == small.verified && failedLocal.rows[0].reading == nil,
              "local error retains only time in team view")
        try write(c, small)
        let none: P256.KeyAgreement.PrivateKey? = nil
        let member = try Board(sharing: a).build(issues: list, using: none, now: now)
        check(!member.administrator && member.rows.count == 1 && member.rows[0].reading == small, "only own reading")
        check(member.quotas.count == 4, "quotas still public")
        let serialized = String(decoding: try JSONSerialization.data(withJSONObject: member.response()), as: UTF8.self)
        for bad in ["DO_NOT_TRUST", "12345678", "renewalBox", "NEVER_UPLOAD"] {
            check(!serialized.contains(bad), "no private data from other machines in member renderer")
        }
        let forged = try RenewalBox.seal(large, issue: 51, recipient: admin.publicKey, sender: b.privateKey())
        let changed = try holder.build(issues: [issue(51, forged)], using: admin, now: now)
        check(changed.rows[0].state == "changed" && changed.rows[0].reading == nil, "sender pin")
        let earlier = try reading(0, at: now.addingTimeInterval(-60))
        let old = try RenewalBox.seal(earlier, issue: 51, recipient: admin.publicKey, sender: a.privateKey())
        let replay = try holder.build(issues: [issue(51, old)], using: admin, now: now)
        check(replay.rows[0].state == "outdated" && replay.rows[0].reading == nil, "older read refused")
        check(replay.rows[0].lastVerified == small.verified, "older read cannot rewind displayed time")
        let damaged = try holder.build(issues: [issue(51, corrupt)], using: admin, now: now)
        check(damaged.rows[0].state == "invalid" && damaged.rows[0].reading == nil, "invalid report hidden")
        for opt in [["partial":true], ["original":true], ["auth":false], ["active":false]] {
            try write(a, small, options: opt)
            rejects("unverified read") { _ = try a.report(issue: 51, at: now) }
        }
        try write(a, small, options: ["error":"busy"])
        rejects("read error") { _ = try a.report(issue: 51, at: now) }
        try write(a, small)
        rejects("stale read in reminder window") { _ = try a.report(issue: 51, at: now.addingTimeInterval(4*3600+1)) }
        rejects("future timestamp") { _ = try a.report(issue: 51, at: now.addingTimeInterval(-150)) }
        let another = Sharing(store: a.store, destination: P256.KeyAgreement.PrivateKey().publicKey.x963Representation.base64EncodedString())
        rejects("recipient rotation requires new consent") { _ = try another.report(issue: 51, at: now) }
        let remote = Binding(repo: "zch66883/quota-board", login: "other-user", issue: 51)
        try JSONEncoder().encode(remote).write(to: a.store.monitor.appendingPathComponent("public.json"))
        rejects("account changed") { _ = try a.report(issue: 51, at: now) }
        try b.disable()
        rejects("opt out") { _ = try b.report(issue: 52, at: now) }
        print("Sharing and isolation checks passed:", count)
    }
}
