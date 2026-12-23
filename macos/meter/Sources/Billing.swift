import Foundation
import CoreGraphics

// A locked login session can remain active and App Store may still have a
// process. Use the lock hint only to defer UI work. On systems without the
// hint, the normal session, Accessibility and fresh-reading checks still apply.
enum StoreSession {
    static func locked(_ flags: [String: Any]?) -> Bool {
        flags?["CGSSessionScreenIsLocked"] as? Bool == true
    }
    static var locked: Bool { locked(CGSessionCopyCurrentDictionary() as? [String: Any]) }
}

// Amounts with identical on-screen currency markers are compared as integer cents.
// A bare "$" stays "$": the store label alone need not establish an ISO currency.
struct StoreMoney: Equatable, Codable, Hashable {
    var sign: String
    var cents: Int
    var shown: String {
        let fraction = String(format:"%02d", cents % 100)
        return sign + (sign.count == 3 && sign.last != "$" ? " " : "") + String(cents/100) + "." + fraction
    }
    static func matches(_ value: String) -> [StoreMoney] {
        let label = value.precomposedStringWithCompatibilityMapping
        let prefix = #"(?<![A-Za-z0-9+\-])((?:US|HK|NT|CA|AU|SG|NZ|A|C|S)?\$|USD|HKD|CAD|AUD|EUR|GBP|CNY|RMB|JPY|TWD|SGD|CN¥|¥|€|£)\s*([0-9]{1,3}(?:,[0-9]{3})+|[0-9]{1,7})(?:\.([0-9]{1,2}))?(?![0-9]|[.,][0-9])"#
        guard let pattern = try? NSRegularExpression(pattern:prefix,options:[.caseInsensitive]) else {return []}
        let source=label as NSString
        return pattern.matches(in:label,range:NSRange(location:0,length:source.length)).compactMap { item in
            let sign=source.substring(with:item.range(at:1)).uppercased()
            guard let units=Int(source.substring(with:item.range(at:2)).replacingOccurrences(of:",",with:"")), units<10_000_000 else {return nil}
            let digits=item.range(at:3).location==NSNotFound ? "" : source.substring(with:item.range(at:3))
            guard let fraction=Int((digits+"00").prefix(2)) else {return nil}
            return StoreMoney(sign:sign,cents:units*100+fraction)
        }
    }
    static func one(_ values:[String]) -> StoreMoney? {
        let set=Set(values.flatMap(matches))
        return set.count==1 ? set.first : nil
    }
}
enum StoreFailure:String,Error {
    case access, app, busy, signIn, account, subscription, layout, ambiguous, currency, unavailable, offline, storage, session, inactive, timeout
}
struct StorePlan:Equatable {
    var next:String
    var price:StoreMoney
    // This function is called on one product row only, never on a whole list.
    static func read(row:String) throws -> StorePlan? {
        let s = row.precomposedStringWithCompatibilityMapping
        guard s.range(of:#"(?i)(?<![A-Za-z0-9])ChatGPT(?![A-Za-z0-9])"#,options:.regularExpression) != nil else {return nil}
        guard s.range(of:#"(?i)\b(expires?|expired|cancelled|canceled|will not renew|does not renew|resubscribe|payment failed|billing issue|inactive)\b|到期不再|已过期|已取消|已過期|不再續訂|不再续订|扣款失败|付款失败"#, options:.regularExpression)==nil else {throw StoreFailure.inactive}
        guard s.range(of:#"(?i)\b(renews|renewal date|next billing date|next payment|will renew)\b|[續续][訂订费費期]|自動更新|自动更新"#,options:.regularExpression) != nil else {throw StoreFailure.layout}
        let days=Recognition.candidates(s)
        guard days.count == 1, let price=StoreMoney.one([s]),price.cents>0 else {throw StoreFailure.ambiguous}
        return StorePlan(next:days[0],price:price)
    }
}
struct StoreReading:Codable,Equatable {
    let verified: Int
    let renewal:String
    let price:StoreMoney
    let balance:StoreMoney
    var missing:Int { max(0,price.cents-balance.cents) }
    var eligible:Bool {
        Ledger.dayOK(renewal) && price.sign==balance.sign && price.cents>0 && price.cents<=999999999 &&
        balance.cents>=0 && balance.cents<=999999999 && !price.sign.isEmpty
    }
    init(time:Date,plan:StorePlan,balance:StoreMoney) throws {
        guard plan.price.sign==balance.sign else {throw StoreFailure.currency}
        self.verified=Int(time.timeIntervalSince1970)
        self.renewal=plan.next;self.price=plan.price;self.balance=balance
        guard eligible else {throw StoreFailure.ambiguous}
    }
}
enum RenewalPolicy {
    static var calendar:Calendar {
        var c=Calendar(identifier:.gregorian)
        c.timeZone=TimeZone(identifier:"Asia/Shanghai")!
        return c
    }
    static func date(_ s:String,hour:Int=0)->Date?{
        guard Ledger.dayOK(s) else {return nil}
        let p=s.split(separator:"-").compactMap{Int($0)}
        return calendar.date(from:DateComponents(year:p[0],month:p[1],day:p[2],hour:hour))
    }
    static func checkDate(_ s:String) ->Date? {
        guard let due=date(s,hour:9) else {return nil}
        return calendar.date(byAdding:.day,value:-3,to:due)
    }
    static func daysTo(_ s:String,from now:Date)->Int?{
        guard let due=date(s) else { return nil }
        return calendar.dateComponents([.day],from:calendar.startOfDay(for:now),to:due).day
    }
    static func window(_ s:String,now:Date)->Bool{
        guard let start=checkDate(s),let d=daysTo(s,from:now) else {return false}
        return now>=start && d>=0
    }
    static func shouldAlert(_ read:StoreReading, now:Date, last:String?)->Bool{
        let age = Int(now.timeIntervalSince1970)-read.verified
        return read.eligible && read.missing>0 && (0...120).contains(age) && last != read.renewal &&
            window(read.renewal,now:now) && window(read.renewal,now:Date(timeIntervalSince1970:Double(read.verified)))
    }
    static func nextCheck(for reading:StoreReading?,now:Date)->Date {
        guard let r=reading,let start=checkDate(r.renewal),let days=daysTo(r.renewal,from:now) else {return now.addingTimeInterval(1800)}
        if days<0 {return now.addingTimeInterval(3*3600)}
        if now < start {return min(start,now.addingTimeInterval(12*3600))}
        return now.addingTimeInterval(3*3600)
    }
    static func retry(for reading:StoreReading?,error:StoreFailure,now:Date)->Date {
        let seconds:TimeInterval
        switch error{
        case .busy,.session: seconds=900
        case .access: seconds=120
        case .signIn,.inactive: seconds=12*3600
        default: seconds=3600
        }
        var scheduled=now.addingTimeInterval(seconds)
        if let r=reading,let t=checkDate(r.renewal),now<t {scheduled=min(scheduled,t)}
        return scheduled
    }
}
