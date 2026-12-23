import Foundation
@main struct BillingTests {
    static func main() throws {
        var passed=0
        func ok(_ value:Bool,_ test:String){precondition(value,test);passed+=1}
        ok(StoreSession.locked(["CGSSessionScreenIsLocked":true]),"defer while screen is locked")
        ok(!StoreSession.locked(["CGSSessionScreenIsLocked":false]),"allow retry after unlock")
        ok(!StoreSession.locked(["kCGSessionLoginDoneKey":true]),"no lock hint")
        ok(!StoreSession.locked(nil),"older system fallback")
        func reject(_ label:String){
            do {let x=try StorePlan.read(row:label);ok(x==nil,label)}
            catch {passed+=1}
        }
        let row = "ChatGPT, ChatGPT Sample, Renews February 19, 2031, $24.00"
        let plan=try StorePlan.read(row:row)!
        ok(plan.next=="2031-02-19","date parsing")
        ok(plan.price == StoreMoney(sign:"$",cents:2400),"dollar parsing")
        let other = try StorePlan.read(row:"ChatGPT Plus, 2028年2月29日续订, ¥148.00")
        ok(other?.next=="2028-02-29","Chinese leap day")
        ok(other?.price.cents==14800,"Chinese pricing")
        let ns=try StorePlan.read(row:"ChatGPT Plus, Renews December 12,2028, $19.99")
        ok(ns?.price.cents==1999 && ns?.next=="2028-12-12","cent amount+spacing")
        reject("Some product, Renews February 19, 2031, $24.00")
        reject("ChatGPT, Renews February 19, 2031, $99.00, $109.00")
        reject("ChatGPT Pro, Expires February 19, 2031, $24.00")
        reject("ChatGPT, Renews February 19, 2031, $24.00, Cancelled")
        reject("ChatGPT, ChatGPT Plus, Renews February 19, 2031")
        reject("ChatGPT, Renews 03/05/2027, $22.00")
        reject("ChatGPT, Renews 2027/02/29, $22.00")
        reject("ChatGPT, 2031年2月19日续订, ¥0.00")
        reject("ChatGPT, Renews February 19, 2031, $19.99, Renews February 18, 2031")
        reject("ChatGPT, Renews February 19, 2031, $99.999")
        let m=StoreMoney.one(["Name, $72.35","Name $72.35 5"])
        ok(m?.cents==7235 && m?.shown=="$72.35","account sidebar")
        ok(StoreMoney.one(["Name $1,000.19"])?.cents==100019,"thousands")
        ok(StoreMoney.one(["Name $82.00 $24.00"])==nil,"conflicting amounts")
        ok(StoreMoney.one(["Name 5"])==nil,"no fake balance")
        ok(StoreMoney.one(["Name $0.00"])?.cents==0,"explicit zero")
        ok(StoreMoney.one(["Name -$5.00"])==nil,"no negative")
        ok(StoreMoney.one(["Name HK$2,500.23"])?.sign=="HK$","qualified dollar")
        let alarm=RenewalPolicy.date("2031-02-16",hour:9)!
        let r=try StoreReading(time:alarm,plan:plan,balance:m!)
        ok(r.missing==0 && !RenewalPolicy.shouldAlert(r,now:alarm,last:nil),"sufficient")
        let equal=try StoreReading(time:alarm,plan:plan,balance:StoreMoney(sign:"$",cents:2400))
        ok(!RenewalPolicy.shouldAlert(equal,now:alarm,last:nil),"exact boundary")
        let low=try StoreReading(time:alarm,plan:plan,balance:StoreMoney(sign:"$",cents:2399))
        ok(low.missing==1 && RenewalPolicy.shouldAlert(low,now:alarm,last:nil),"one cent short T-3 9am")
        ok(!RenewalPolicy.shouldAlert(low,now:alarm,last:plan.next),"once per renewal")
        ok(RenewalPolicy.shouldAlert(low,now:alarm,last:"2026-12-16"),"different cycle")
        ok(!RenewalPolicy.shouldAlert(low,now:alarm.addingTimeInterval(121),last:nil),"stale read")
        let early=try StoreReading(time:alarm.addingTimeInterval(-1),plan:plan,balance:StoreMoney(sign:"$",cents:0))
        ok(!RenewalPolicy.shouldAlert(early,now:alarm.addingTimeInterval(-1),last:nil),"not early")
        ok(!RenewalPolicy.shouldAlert(early,now:alarm,last:nil),"must recheck after 9")
        let wake=alarm.addingTimeInterval(3600*31)
        let wakeLow=try StoreReading(time:wake,plan:plan,balance:StoreMoney(sign:"$",cents:0))
        ok(RenewalPolicy.shouldAlert(wakeLow,now:wake,last:nil),"late wake")
        let past=alarm.addingTimeInterval(3600*96)
        let oldCycle=try StoreReading(time:past,plan:plan,balance:StoreMoney(sign:"$",cents:10))
        ok(!RenewalPolicy.shouldAlert(oldCycle,now:past,last:nil),"past due")
        ok(RenewalPolicy.checkDate("2027-01-01")==RenewalPolicy.date("2026-12-29",hour:9),"year rollover")
        ok(RenewalPolicy.checkDate("2028-03-02")==RenewalPolicy.date("2028-02-28",hour:9),"leap rollover")
        ok(RenewalPolicy.nextCheck(for:early,now:alarm.addingTimeInterval(-1))==alarm,"wake on time")
        ok(RenewalPolicy.retry(for:low,error:.signIn,now:alarm.addingTimeInterval(-1))==alarm,"retry on time")
        do{_=try StoreReading(time:alarm,plan:plan,balance:StoreMoney(sign:"¥",cents:10));fatalError("mismatched currency")}catch StoreFailure.currency{passed+=1}
        print("Apple billing checks passed:",passed)
    }
}
