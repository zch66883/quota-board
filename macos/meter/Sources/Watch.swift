import AppKit
import ApplicationServices
import Foundation
import UserNotifications
import ServiceManagement

struct WatchState: Codable {
    var reading:StoreReading?
    var original:Bool?
    var observedBalance:StoreMoney?
    var balanceAt:Int?
    var partial:Bool?
    var latestDate:String?
    var latestPrice:StoreMoney?
    var planAt:Int?
    var checked:Int?
    var nextTry:Int?
    var error:String?
    var alerted:String?
    var delivered:Int?
    var auth=false
    var notifications="undetermined"
    var notifyError=false
    var login=false
    var asked=false
    var active=false
    var busy=false
    var ownedPanel:Bool?
    var loginAttempted:Bool?
    var loginStatus:Int?
    var loginError:Int?
    var progress:[String]?
    var runAt:Int?
    var attempt:Int?
}

final class Watch:NSObject,UNUserNotificationCenterDelegate {
    private var state=WatchState()
    private let root:URL
    private var file:URL{root.appendingPathComponent("apple-monitor.json")}
    private var timer:Timer?
    private var session=true
    private var lastQuery=Date.distantPast
    private var item:NSStatusItem?
    private var submitting=false
    private var runID=0
    var onUpdate:(()->Void)?
    var present:(()->Void)?
    let center=UNUserNotificationCenter.current()
    init(root:URL){self.root=root;super.init()}
    func serialized()throws->Any{try json(state)}
    private var permitted:Bool{state.notifications=="authorized"}
    private func clock()->Int {Int(Date().timeIntervalSince1970)}
    private func changed(){
        do {
            try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
            try encoder.encode(state).write(to:file,options:.atomic)
        } catch {state.error=StoreFailure.storage.rawValue}
        rebuildMenu()
        onUpdate?()
    }
    private func menuLine(_ menu:NSMenu,_ title:String,_ action:Selector?=nil) {
        let line=menu.addItem(withTitle:title,action:action,keyEquivalent:"")
        line.target=self
    }
    private func rebuildMenu(){
        guard let status=item else{return}
        let hasGap=state.error==nil && state.reading.map{$0.missing>0 && RenewalPolicy.window($0.renewal,now:Date())}==true
        status.button?.image=NSImage(systemSymbolName:hasGap ? "exclamationmark.circle.fill" : "calendar.badge.clock",accessibilityDescription:"额度与续费")
        status.button?.toolTip="额度与续费"
        let menu=NSMenu()
        menuLine(menu,"打开额度与续费",#selector(dashboard))
        if state.busy {menuLine(menu,"正在读取 App Store…")}
        else if !state.auth {menuLine(menu,"需要辅助功能权限",#selector(authorizeAccess))}
        else if state.error != nil {menuLine(menu,"未能更新，打开看板查看",#selector(dashboard))}
        else if let r=state.reading {menuLine(menu,"ChatGPT · "+r.renewal+" 续期")}
        if !permitted {menuLine(menu,"允许本机通知",#selector(authorizeNotifications))}
        if !state.busy {menuLine(menu,"立即读取 App Store",#selector(requestCheck))}
        menu.addItem(.separator())
        menuLine(menu,state.login ? "关闭登录时启动" : "登录时启动",#selector(toggleLogin))
        menuLine(menu,"退出并停止检查",#selector(stop))
        status.menu=menu
    }
    @objc private func dashboard(){present?()}
    @objc private func stop(){NSApp.terminate(nil)}
    @objc func toggleLogin(){
        do {
            if SMAppService.mainApp.status == .enabled {try SMAppService.mainApp.unregister()}
            else if SMAppService.mainApp.status == .requiresApproval {SMAppService.openSystemSettingsLoginItems()}
            else {try SMAppService.mainApp.register()}
        } catch {SMAppService.openSystemSettingsLoginItems()}
        state.login=SMAppService.mainApp.status == .enabled;changed()
    }
    @objc func authorizeAccess(){
        if AXIsProcessTrusted() {requestCheck();return}
        if let u=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"){NSWorkspace.shared.open(u)}
    }
    private func askSystemAX() {
        guard !AXIsProcessTrusted() else{return}
        let options=[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
        _=AXIsProcessTrustedWithOptions(options)
    }
    @objc func authorizeNotifications(){
        if state.notifications=="undetermined" {
            center.requestAuthorization(options:[.alert,.sound]) { [weak self] _,_ in
                DispatchQueue.main.async {self?.checkPermissions()}
            }
        }else if !permitted,let url=URL(string:"x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=local.quota.calendar") {
            NSWorkspace.shared.open(url)
        }
    }
    func start(){
        if let bytes=try? Data(contentsOf:file),let saved=try? JSONDecoder().decode(WatchState.self,from:bytes){
            state=saved
            if state.reading?.eligible != true {state.reading=nil}
            // A previous session's cached value is for display only.
            state.original=true
        }
        let first = !state.asked
        let previouslyTrusted=state.auth
        state.asked=true;state.active=true;state.busy=false;state.runAt=clock()
        item=NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        center.delegate=self
        let ws=NSWorkspace.shared.notificationCenter
        ws.addObserver(self,selector:#selector(suspend),name:NSWorkspace.sessionDidResignActiveNotification,object:nil)
        ws.addObserver(self,selector:#selector(suspend),name:NSWorkspace.willSleepNotification,object:nil)
        ws.addObserver(self,selector:#selector(wake),name:NSWorkspace.sessionDidBecomeActiveNotification,object:nil)
        ws.addObserver(self,selector:#selector(wake),name:NSWorkspace.didWakeNotification,object:nil)
        if state.loginAttempted != true {
            state.loginAttempted=true
            if [.notRegistered,.notFound].contains(SMAppService.mainApp.status) {
                do {try SMAppService.mainApp.register();state.loginError=nil}
                catch {state.loginError=(error as NSError).code}
            }
        }
        state.loginStatus=SMAppService.mainApp.status.rawValue
        state.login=SMAppService.mainApp.status == .enabled
        state.auth=AXIsProcessTrusted()
        if !state.auth {state.error=StoreFailure.access.rawValue;state.nextTry=nil}
        changed()
        checkPermissions(prompt:first)
        if (first || previouslyTrusted) && !state.auth {DispatchQueue.main.asyncAfter(deadline:.now()+1.0){self.askSystemAX()}}
        let t=Timer(timeInterval:12,repeats:true){[weak self] _ in self?.tick()}
        t.tolerance=2;RunLoop.main.add(t,forMode:.common);timer=t
        if state.auth {
            // Never rely on a pre-launch balance for a notification.
            DispatchQueue.main.asyncAfter(deadline:.now()+2){ self.refresh(manual:false) }
        }
    }
    func end(){
        state.active=false;state.busy=false;timer?.invalidate();changed()
    }
    @objc private func suspend(){session=false}
    @objc private func wake(){
        session=true
        DispatchQueue.main.asyncAfter(deadline:.now()+8){[weak self] in self?.tick()}
    }
    func checkPermissions(prompt:Bool=false){
        lastQuery=Date()
        center.getNotificationSettings { [weak self] config in
            let value:String
            switch config.authorizationStatus {
            case .authorized,.provisional,.ephemeral:value="authorized"
            case .denied:value="denied"
            default:value="undetermined"
            }
            DispatchQueue.main.async {
                guard let self=self else{return}
                let prior=self.state.notifications
                let login=SMAppService.mainApp.status == .enabled
                self.state.loginStatus=SMAppService.mainApp.status.rawValue
                if value != prior || self.state.login != login{
                    self.state.notifications=value;self.state.login=login;self.changed()
                    if value=="authorized", let read=self.state.reading,self.state.auth,self.state.error==nil,self.state.original != true,
                       read.verified >= (self.state.runAt ?? Int.max){
                        self.tryNotify(read)
                    } else if value=="authorized",self.state.auth,let read=self.state.reading,
                       RenewalPolicy.window(read.renewal,now:Date()),!self.state.busy {
                        self.refresh(manual:false)
                    }
                }
                if prompt && value=="undetermined" {self.authorizeNotifications()}
            }
        }
    }
    func tick(){
        if Date().timeIntervalSince(lastQuery)>(permitted ? 90 : 20) {checkPermissions()}
        let trusted=AXIsProcessTrusted()
        let granted=trusted && !state.auth
        if state.auth != trusted {
            state.auth=trusted
            if !trusted {state.error=StoreFailure.access.rawValue;state.nextTry=nil}
            changed()
        }
        guard session,trusted,!state.busy else {return}
        if granted || clock() >= (state.nextTry ?? 0) {refresh(manual:false)}
    }
    @objc func requestCheck(){
        guard AXIsProcessTrusted() else {authorizeAccess();return}
        refresh(manual:true)
    }
    // Leave a check due. The regular timer will pick it up on unlock, without
    // opening App Store on the lock screen or waiting out a network retry.
    private func pauseIfLocked() -> Bool {
        guard !session || StoreSession.locked else {return false}
        if state.busy || state.error != StoreFailure.session.rawValue || state.nextTry != nil {
            state.busy=false;state.error=StoreFailure.session.rawValue;state.nextTry=nil
            changed()
        }
        return true
    }
    private func refresh(manual:Bool){
        guard !state.busy,session else{return}
        state.auth=AXIsProcessTrusted()
        guard state.auth else {failed(.access);return}
        guard !pauseIfLocked() else {return}
        let owned=state.ownedPanel ?? (state.progress?.contains("officialURL") == true)
        state.busy=true;state.progress=[];state.attempt=clock();runID+=1;let token=runID;changed()
        DispatchQueue.main.asyncAfter(deadline:.now()+75){[weak self] in
            guard let self=self,self.state.busy,self.runID==token else{return}
            self.failed(.timeout)
        }
        let running=NSRunningApplication.runningApplications(withBundleIdentifier:AppleReader.bundle).first
        if let app=running,app.isActive,!manual {failed(.busy);return}
        guard let url=NSWorkspace.shared.urlForApplication(withBundleIdentifier:AppleReader.bundle),
              url.standardizedFileURL.path=="/System/Applications/App Store.app" else {failed(.app);return}
        let wasHidden=running?.isHidden ?? true
        let config=NSWorkspace.OpenConfiguration()
        config.activates=false;config.addsToRecentItems=false;config.createsNewApplicationInstance=false
        config.hides = false
        NSWorkspace.shared.openApplication(at:url,configuration:config){[weak self] app,error in
            DispatchQueue.main.async {
                guard let self=self,self.state.busy,self.runID==token else{return}
                guard !self.pauseIfLocked() else {return}
                guard let app=app,app.bundleIdentifier==AppleReader.bundle,app.bundleURL?.standardizedFileURL==url.standardizedFileURL,
                      error==nil else {self.failed(.app);return}
                DispatchQueue.global(qos:.utility).async {
                    Thread.sleep(forTimeInterval:running == nil ? 3.0:0.9)
                    let reader=AppleReader(app:app,manual:manual,alreadyOpened:owned)
                    let result=Result{try reader.run()}
                    DispatchQueue.main.async {
                        guard self.state.busy,self.runID==token else{return}
                        guard !self.pauseIfLocked() else {return}
                        if wasHidden && !app.isActive {_=app.hide()}
                        self.state.progress=reader.progress
                        self.state.ownedPanel=reader.leftView || (owned && reader.progress.contains("sidebar")==false)
                        if let value=reader.observedBalance,let time=reader.observedAt{
                            self.state.observedBalance=value;self.state.balanceAt=time
                            self.state.partial=true
                        }
                        if let plan=reader.observedPlan {
                            self.state.partial=true
                            self.state.latestDate=plan.next;self.state.latestPrice=plan.price;self.state.planAt=self.clock()
                        }
                        switch result {
                        case .success(let read): self.success(read)
                        case .failure(let e): self.failed((e as? StoreFailure) ?? .unavailable)
                        }
                    }
                }
            }
        }
    }
    private func failed(_ reason:StoreFailure){
        state.busy=false;state.error=reason.rawValue;state.checked=clock()
        state.nextTry=Int(RenewalPolicy.retry(for:state.reading,error:reason,now:Date()).timeIntervalSince1970)
        if reason == .inactive {state.reading=nil;state.latestDate=nil;state.latestPrice=nil;center.removeDeliveredNotifications(withIdentifiers:["local.quota.short"])}
        changed()
    }
    private func success(_ read:StoreReading){
        state.reading=read;state.original=false;state.partial=false;state.error=nil;state.checked=clock();state.busy=false
        state.nextTry=Int(RenewalPolicy.nextCheck(for:read,now:Date()).timeIntervalSince1970)
        if read.missing==0 || state.alerted != read.renewal {
            center.removeDeliveredNotifications(withIdentifiers:["local.quota.short"])
        }
        changed();tryNotify(read)
    }
    private func tryNotify(_ r:StoreReading){
        guard !submitting,permitted,state.error==nil,state.original != true,state.auth,
              RenewalPolicy.shouldAlert(r,now:Date(),last:state.alerted) else{return}
        guard !pauseIfLocked() else {return}
        submitting=true
        let message=UNMutableNotificationContent()
        message.title="Apple 余额不足以续费 ChatGPT"
        let gap=StoreMoney(sign:r.price.sign,cents:r.missing).shown
        message.body="订阅将于 "+r.renewal+" 续期。按 App Store 标价，还差 "+gap+"。"
        message.sound = .default
        center.add(UNNotificationRequest(identifier:"local.quota.short",content:message,trigger:nil)){[weak self] error in
            DispatchQueue.main.async {
                guard let self=self else{return}
                self.submitting=false;self.state.notifyError=error != nil
                if error==nil{self.state.alerted=r.renewal;self.state.delivered=self.clock()}
                else {self.state.nextTry=self.clock()+900}
                self.changed()
            }
        }
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,willPresent notification:UNNotification,withCompletionHandler completionHandler:@escaping(UNNotificationPresentationOptions)->Void){
        completionHandler([.banner,.list,.sound])
    }
    func userNotificationCenter(_ center:UNUserNotificationCenter,didReceive response:UNNotificationResponse,withCompletionHandler completionHandler:@escaping()->Void) {
        DispatchQueue.main.async {self.dashboard();completionHandler()}
    }
}
