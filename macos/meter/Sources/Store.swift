import Foundation
import Darwin

enum LocalError: String, Error {
    case invalid = "日期或记录格式不正确，请检查后再试。"
    case damaged = "无法读取本机账本，为防止覆盖已停止写入。请检查 ledger.json。"
    case conflict = "账本已在其他窗口更改，请重新打开应用后再编辑。"
    case write = "无法保存到本机，请检查磁盘空间和目录权限。"
    case image = "无法识别这张图片，请换一张清晰的截图或手动录入。"
    case denied = "无法执行此操作。"
}

struct Item: Codable, Equatable {
    var id: String
    var type: String
    var day: String
    var time: String
    var cents: Int?
    var currency: String
}
struct Ledger: Codable, Equatable {
    var version = 1
    var revision = 0
    var channel = "unknown"
    var next = ""
    var lead = 3
    var estimate = false
    var entries = [Item]()

    static func dayOK(_ s: String) -> Bool {
        guard s.range(of: #"^(20[0-9]{2})-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$"#, options: .regularExpression) != nil,
              s.utf8.count == 10 else { return false }
        let p = s.split(separator: "-").compactMap { Int($0) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let c = DateComponents(year: p[0],month:p[1],day:p[2])
        return c.isValidDate(in: cal)
    }
    func validate() throws {
        guard version == 1, (0...1_000_000_000).contains(revision),
              ["unknown","apple","web"].contains(channel),
              next.isEmpty || Self.dayOK(next), (1...30).contains(lead),
              entries.count <= 10000, Set(entries.map(\.id)).count == entries.count else { throw LocalError.invalid }
        for e in entries {
            guard UUID(uuidString:e.id) != nil, ["gpt","gift"].contains(e.type), Self.dayOK(e.day),
                  e.time.isEmpty || (e.time.utf8.count == 5 && e.time.range(of:#"^([01][0-9]|2[0-3]):[0-5][0-9]$"#,options:.regularExpression) != nil),
                  e.cents == nil || (1...999999999).contains(e.cents!),
                  ["USD","CNY","HKD","JPY","TWD","EUR","GBP","CAD","AUD","SGD"].contains(e.currency)
            else { throw LocalError.invalid }
        }
    }
}

// Decode only the quota fields needed by this view. No CLI, tokens, network or sync.
struct Snapshot: Codable {
    struct Published: Codable {
        struct Window: Codable {
            let minutes: Int
            let remaining: Double
            let resetsAt: Int?
        }
        let name: String
        let plan: String?
        let windows: [Window]
        let version: String?
    }
    let published: Published
    let lastReport: Int
}
struct Health: Decodable { let ok: Bool }
struct Overview: Encodable { let snapshot: Snapshot?; let ok: Bool? }
struct Store {
    let root: URL
    let monitor: URL
    let fm = FileManager.default
    var path: URL { root.appendingPathComponent("ledger.json") }
    func overview() -> Overview {
        let health = try? JSONDecoder().decode(Health.self,from:Data(contentsOf:monitor.appendingPathComponent("status.json")))
        let snapshot = try? JSONDecoder().decode(Snapshot.self,from:Data(contentsOf:monitor.appendingPathComponent("public.json")))
        return Overview(snapshot:snapshot,ok:health?.ok)
    }
    func read() throws -> Ledger {
        do {
            let bytes = try Data(contentsOf:path)
            guard bytes.count < 4_000_000 else { throw LocalError.damaged }
            let ledger = try JSONDecoder().decode(Ledger.self,from:bytes)
            try ledger.validate()
            return ledger
        } catch let err as CocoaError where err.code == .fileReadNoSuchFile { return Ledger() }
        catch { throw LocalError.damaged }
    }
    func save(_ update: Ledger) throws -> Ledger {
        try update.validate()
        do {
            try fm.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let fd = open(root.appendingPathComponent(".lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
            guard fd >= 0 else {throw LocalError.write}
            defer { close(fd) }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw LocalError.conflict }
            let old = try read()
            guard old.revision == update.revision else { throw LocalError.conflict }
            var new = update
            new.revision += 1
            try new.validate()
            let enc = JSONEncoder()
            enc.outputFormatting = [.prettyPrinted,.sortedKeys]
            let bytes = try enc.encode(new)
            try bytes.write(to:path,options:[.atomic])
            return new
        } catch let e as LocalError {throw e}
        catch {throw LocalError.write}
    }
}
