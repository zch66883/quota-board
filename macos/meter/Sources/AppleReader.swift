import AppKit
import ApplicationServices
import Foundation

// App Store changes controls across releases. Only inspect the signed-in sidebar
// and the read-only subscriptions list. Fail closed on unknown screens.
final class AppleReader {
    static let bundle="com.apple.AppStore"
    static let account="AppStore.accountButton"
    static let subscriptions="AppStore.account.Subscriptions"
    static let subscriptionView="AppStore.subscriptionsView"
    static let accountView="AppStore.accountView"
    private let app:NSRunningApplication
    private let root:AXUIElement
    private let deadline=ProcessInfo.processInfo.systemUptime+66
    private let manual:Bool
    private let alreadyOpened:Bool
    private var ownsView=false
    private(set) var leftView=false
    private var shownScope:AXUIElement?
    private var lastIssue:StoreFailure?
    private var forceForeground=false
    private var openedAccount=false
    private var openedList=false
    private var openedWeb=false
    private var targetLoaded=false
    private var webRoot:AXUIElement?
    private(set) var observedBalance:StoreMoney?
    private(set) var observedAt:Int?
    private(set) var observedPlan:StorePlan?
    private var prior:NSRunningApplication?
    private var broughtForward=false
    private var usedPhysicalButton=false
    private var interacted=false
    // Store only control roles and numeric return codes, never account labels.
    private(set) var progress=[String]()
    private func trace(_ stage:String) {
        if progress.count<48 {progress.append(stage)}
    }
    private func safeRole(_ node:AXUIElement)->String {
        let r=role(node)
        return r.range(of:#"^AX[A-Za-z]{1,32}$"#,options:.regularExpression) != nil ? r:"other"
    }
    init(app:NSRunningApplication,manual:Bool,alreadyOpened:Bool=false) {
        self.alreadyOpened=alreadyOpened
        self.app=app
        self.manual=manual
        root=AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,2.5)
    }
    private func attr(_ node:AXUIElement,_ key:String)->CFTypeRef? {
        var obj:CFTypeRef?
        guard AXUIElementCopyAttributeValue(node,key as CFString,&obj) == .success else {return nil}
        return obj
    }
    private func string(_ node:AXUIElement,_ name:String)->String {
        (attr(node,name) as? String) ?? ""
    }
    private func role(_ node:AXUIElement)->String {string(node,"AXRole")}
    private func identifier(_ node:AXUIElement)->String {string(node,"AXIdentifier")}
    private func children(_ node:AXUIElement,_ key:String="AXChildren")->[AXUIElement]{
        (attr(node,key) as? [AXUIElement]) ?? []
    }
    private func fields(_ node:AXUIElement)->[String] {
        ["AXTitle","AXDescription","AXValue","AXLabel"].compactMap { key -> String? in
            guard let v=attr(node,key) as? String,!v.isEmpty,v.count<=700 else {return nil}
            return v.trimmingCharacters(in:.whitespacesAndNewlines)
        }
    }
    private func scan(_ roots:[AXUIElement],cap:Int=280,depth:Int=12,
                      _ visit:(AXUIElement,String,String)->Bool)->AXUIElement? {
        var queue=roots.map{($0,0)},i=0
        while i<queue.count && i<cap && ProcessInfo.processInfo.systemUptime < deadline {
            let (el,level)=queue[i];i+=1
            let r=role(el),id=identifier(el)
            if visit(el,r,id){return el}
            if level>=depth || ["AXMenuBar","AXTextField","AXTextArea","AXSearchField","AXSecureTextField","AXPasswordField","AXImage","AXVideo","AXLink","AXButton"].contains(r) {continue}
            if id.hasPrefix("AppStore.discover") || id.hasPrefix("AppStore.search.") {continue}
            queue.append(contentsOf:children(el).prefix(max(0,cap-queue.count)).map{($0,level+1)})
        }
        return nil
    }
    private func find(_ key:String)->AXUIElement?{
        scan(surfaces()){_,_,id in id==key}
    }
    private func until<T>(_ seconds:TimeInterval,_ probe:()throws->T?)throws->T? {
        let end=min(deadline,ProcessInfo.processInfo.systemUptime+seconds)
        repeat {
            guard AXIsProcessTrusted() else {throw StoreFailure.access}
            guard !app.isTerminated else {throw StoreFailure.app}
            if let result=try probe(){return result}
            Thread.sleep(forTimeInterval:0.45)
        }while ProcessInfo.processInfo.systemUptime<end
        if ProcessInfo.processInfo.systemUptime>=deadline{throw StoreFailure.timeout}
        return nil
    }
    // Only the two allowlisted read-only controls can receive an action.
    private func names(_ node:AXUIElement)->[String] {
        var actions:CFArray?
        _=AXUIElementCopyActionNames(node,&actions)
        return actions as? [String] ?? []
    }
    private func press(_ node:AXUIElement,_ key:String)throws{
        trace("press:"+safeRole(node))
        guard [Self.account,Self.subscriptions].contains(key),identifier(node)==key else {throw StoreFailure.layout}
        guard manual || !app.isActive || interacted || broughtForward else {throw StoreFailure.busy}
        let supported=names(node)
        let allowed=["AXPress","AXShowMenu","AXOpen"]
        for action in allowed where supported.contains(action){
            let result=AXUIElementPerformAction(node,action as CFString)
            trace(action+":"+String(result.rawValue))
            if result == .success || result == .cannotComplete {interacted=true;return}
        }
        trace("noPress")
        if key==Self.account && menuAccount(){interacted=true;return}
        if preciseClick(key){interacted=true;return}
        throw StoreFailure.layout
    }
    // MARK: system-only UI fallbacks
    private func oneElement(_ node:AXUIElement,_ key:String)->AXUIElement? {
        guard let obj=attr(node,key),CFGetTypeID(obj)==AXUIElementGetTypeID() else{return nil}
        return (obj as! AXUIElement)
    }
    private func surfaces()->[AXUIElement] {
        var list=[AXUIElement]()
        func include(_ element:AXUIElement?) {
            if let value=element,!list.contains(where:{CFEqual($0,value)}){list.append(value)}
        }
        include(oneElement(root,"AXFocusedWindow"))
        include(oneElement(root,"AXMainWindow"))
        for window in children(root,"AXWindows") {include(window)}
        for item in children(root) where ["AXWindow","AXSheet","AXDialog","AXPopover"].contains(role(item)){include(item)}
        var sheets=[AXUIElement]()
        for window in list {
            for sheet in children(window,"AXSheets")+children(window).filter({["AXSheet","AXDialog","AXPopover"].contains(role($0))}) {
                if !sheets.contains(where:{CFEqual($0,sheet)}){sheets.append(sheet)}
            }
        }
        return sheets + list.filter{w in !sheets.contains(where:{CFEqual($0,w)})}
    }
    private func foregroundForRead(){
        guard !app.isActive, !app.isTerminated,AXIsProcessTrusted() else{return}
        if prior == nil {prior=NSWorkspace.shared.frontmostApplication}
        broughtForward=true
        DispatchQueue.main.sync { _=self.app.activate(options:[]) }
        Thread.sleep(forTimeInterval:0.6)
        trace(app.isActive ? "foreground":"background")
    }
    private func menuAccount()->Bool {
        guard let raw=attr(root,"AXMenuBar"),CFGetTypeID(raw)==AXUIElementGetTypeID() else{return false}
        let menu=raw as! AXUIElement
        guard let storeMenu=children(menu).first(where:{ item in
            role(item)=="AXMenuBarItem" && fields(item).contains{["Store","商店","商店服務","商店服务"].contains($0)}
        }) else{return false}
        let list=children(storeMenu).filter{role($0)=="AXMenu"}.flatMap{children($0)}
        guard let account=list.first(where:{item in
            role(item)=="AXMenuItem" && fields(item).contains{["Account","账户","帐户","帳戶","帳號"].contains($0)}
        }) else{return false}
        let result=AXUIElementPerformAction(account,"AXPress" as CFString)
        trace("storeMenu:"+String(result.rawValue))
        return result == .success || result == .cannotComplete
    }
    private func preciseClick(_ key:String)->Bool {
        // No fixed coordinates and no system-wide click. Only a foreground,
        // hit-tested button with a matching identifier can be clicked.
        guard [Self.account,Self.subscriptions].contains(key),AXIsProcessTrusted(),
              let n=find(key),role(n)=="AXButton",!app.isTerminated else{return false}
        if !app.isActive {
            if prior == nil {prior=NSWorkspace.shared.frontmostApplication}
            _=app.activate(options:[])
            broughtForward=true
            Thread.sleep(forTimeInterval:0.5)
        }
        guard app.isActive,let button=find(key),role(button)=="AXButton",identifier(button)==key,
              let position=attr(button,"AXPosition"),CFGetTypeID(position)==AXValueGetTypeID(),
              let frame=attr(button,"AXSize"),CFGetTypeID(frame)==AXValueGetTypeID() else {return false}
        var p=CGPoint.zero,sz=CGSize.zero
        guard AXValueGetValue(position as! AXValue,.cgPoint,&p),AXValueGetValue(frame as! AXValue,.cgSize,&sz),
              sz.width>3,sz.height>3 else {return false}
        p.x+=sz.width/2;p.y+=sz.height/2
        var hit:AXUIElement?
        guard AXUIElementCopyElementAtPosition(root,Float(p.x),Float(p.y),&hit) == .success, var current=hit else{return false}
        for _ in 0..<5 {
            if identifier(current)==key && role(current)=="AXButton" {
                guard app.isActive,AXIsProcessTrusted(),
                    let down=CGEvent(mouseEventSource:nil,mouseType:.leftMouseDown,mouseCursorPosition:p,mouseButton:.left),
                    let up=CGEvent(mouseEventSource:nil,mouseType:.leftMouseUp,mouseCursorPosition:p,mouseButton:.left) else{return false}
                down.setIntegerValueField(.mouseEventClickState,value:1);up.setIntegerValueField(.mouseEventClickState,value:1)
                down.postToPid(app.processIdentifier);up.postToPid(app.processIdentifier)
                usedPhysicalButton=true;trace("verifiedButton");return true
            }
            guard let parent=attr(current,"AXParent"),CFGetTypeID(parent)==AXUIElementGetTypeID() else {break}
            current=parent as! AXUIElement
        }
        return false
    }
    private func restoreFocus() {
        if broughtForward,app.isActive,let other=prior,!other.isTerminated,other.processIdentifier != app.processIdentifier {
            _=other.activate(options:[])
        }
    }
    private func webArea()->AXUIElement? {
        let windows=surfaces()
        return scan(windows,cap:500,depth:18){el,r,_ in
            guard r=="AXWebArea" else {return false}
            let url=(self.attr(el,"AXURL") as? URL)?.absoluteString ?? self.string(el,"AXURL")
            let labels=self.fields(el).joined(separator:" ")
            let recognized=url.localizedCaseInsensitiveContains("subscriptions") ||
                labels.range(of:#"(?i)subscriptions|订阅|訂閱"#,options:.regularExpression) != nil
            if recognized {return true}
            if self.openedWeb || self.alreadyOpened, url.isEmpty || url == "about:blank" {return true}
            return false
        }
    }
    // MARK: end system-only UI fallbacks
    private func done(_ key:String) {
        guard let pane=find(key) else {return}
        let labels=["Done","完成","完了","好"]
        if let button=scan([pane],cap:100,depth:6,{el,r,_ in
            r=="AXButton" && self.fields(el).contains(where:labels.contains)
        }){
            let dismissed=AXUIElementPerformAction(button,"AXPress" as CFString)
            trace("close:"+String(dismissed.rawValue))
        }
    }
    private func finishList() {
        guard ownsView,targetLoaded else {return}
        let doneLabels=["Done","完成","完了","关闭","關閉","Close"]
        // A sheet's Done button is often a sibling of the web area rather
        // than one of its children. Confirm this is still the subscription
        // sheet before looking for a dismiss control on its parent.
        var scopes=[AXUIElement]()
        if let native=find(Self.subscriptionView){scopes.append(native)}
        if let panel=shownScope {scopes.append(panel)}
        if let web=webArea(){scopes.append(web)}
        for sheet in surfaces() where ["AXSheet","AXWindow","AXDialog","AXPopover"].contains(role(sheet)) {
            let containsList=scan([sheet],cap:320,depth:22){e,r,id in
                if id==Self.subscriptionView {return true}
                if r=="AXWebArea" && self.openedWeb {return true}
                if ["AXLink","AXStaticText","AXHeading","AXGroup"].contains(r) {
                    return self.fields(e).contains{v in v.localizedCaseInsensitiveContains("ChatGPT") || ["Subscriptions","订阅","訂閱","Manage Subscriptions"].contains(v)}
                }
                return false
            } != nil
            if containsList {scopes.append(sheet)}
        }
        for scope in scopes {
            if let button=scan([scope],cap:360,depth:22,{ e,r,_ in
                (r=="AXButton" || r=="AXLink") && self.fields(e).contains(where:doneLabels.contains)
            }) {
                let rc=AXUIElementPerformAction(button,"AXPress" as CFString)
                trace("done:"+String(rc.rawValue))
                if rc == .success || rc == .cannotComplete {
                    Thread.sleep(forTimeInterval:0.6)
                    leftView = find(Self.subscriptionView) != nil || webArea() != nil
                    return
                }
            }
        }
        trace("doneUnavailable")
    }
    private func restore() {
        finishList()
        if openedAccount {done(Self.accountView)}
        restoreFocus()
    }
    private func readAccount(_ button:AXUIElement)throws->StoreMoney? {
        trace("account:"+safeRole(button))
        guard identifier(button)==Self.account else {throw StoreFailure.layout}
        let primary=fields(button)
        let labels=primary.isEmpty ? children(button).filter{role($0)=="AXStaticText"}.flatMap(fields) : primary
        guard !labels.isEmpty else {throw StoreFailure.account}
        if labels.contains(where:{$0.range(of:#"(?i)sign\s*in|登录|登入|登陆|sign\s*up"#,options:.regularExpression) != nil}) {throw StoreFailure.signIn}
        if let price=StoreMoney.one(labels){trace("amount");return price}
        // Do not turn an unknown currency or an incomplete balance string into zero.
        if labels.contains(where:{$0.range(of:#"\p{Sc}|[0-9][.,][0-9]|\b[A-Z]{3}\s*[0-9]"#,options:.regularExpression) != nil}){throw StoreFailure.ambiguous}
        let secondary=children(button).filter{role($0)=="AXStaticText"}.flatMap(fields)
        if let price=StoreMoney.one(secondary){trace("amountChild");return price}
        guard primary.contains(where:{$0.rangeOfCharacter(from:.letters) != nil}),
              !secondary.contains(where:{$0.range(of:#"\p{Sc}|[0-9][.,][0-9]"#,options:.regularExpression) != nil}) else {throw StoreFailure.account}
        return nil
    }
    private func groupedPlan(_ pane:AXUIElement)throws->StorePlan? {
        // WebKit sometimes exposes the product, price and date in separate
        // accessible elements. Find the smallest common subscription row.
        var candidates=[StorePlan](), budget=500
        var problem:StoreFailure?
        func gather(_ node:AXUIElement,level:Int)->[String] {
            guard level<=28,budget>0,ProcessInfo.processInfo.systemUptime<deadline else{return []}
            budget-=1
            let r=role(node)
            if ["AXTextField","AXTextArea","AXSecureTextField","AXImage","AXPasswordField","AXMenuBar"].contains(r){return []}
            var parts=fields(node)
            let before=candidates.count
            for child in children(node).prefix(90) {
                let labels=gather(child,level:level+1)
                for label in labels where !parts.contains(label) && parts.count<32 {parts.append(label)}
            }
            guard before==candidates.count,parts.count<=14,level>0 else {return parts}
            let line=parts.joined(separator:" ")
            guard line.count<=800,line.localizedCaseInsensitiveContains("ChatGPT") else {return parts}
            do {
                if let result=try StorePlan.read(row:line),!candidates.contains(result){
                    candidates.append(result);trace("grouped:"+safeRole(node))
                }
            }catch let error as StoreFailure {problem=error}
            catch {problem = .layout}
            return parts
        }
        _=gather(pane,level:0)
        if candidates.count>1{throw StoreFailure.ambiguous}
        if let only=candidates.first{return only}
        if let error=problem{throw error}
        return nil
    }
    private func plan(from pane:AXUIElement)throws->StorePlan? {
        var plans=[StorePlan](),failure:StoreFailure?
        _=scan([pane],cap:600,depth:26){node,role,_ in
            guard ["AXLink","AXButton","AXCell","AXGroup","AXRow","AXStaticText"].contains(role) else {return false}
            var parts=self.fields(node)
            if role=="AXLink" || role=="AXButton" || role=="AXRow" {
                for child in self.children(node).prefix(14) where ["AXStaticText","AXGroup"].contains(self.role(child)) {
                    parts.append(contentsOf:self.fields(child))
                }
            }
            let row=parts.joined(separator:" ")
            guard row.localizedCaseInsensitiveContains("ChatGPT") else {return false}
            if self.progress.last != "product:"+self.safeRole(node){self.trace("product:"+self.safeRole(node))}
            do {
                if let p=try StorePlan.read(row:row),!plans.contains(p){plans.append(p)}
            }catch let error as StoreFailure {failure=error}
            catch {failure = .layout}
            return false
        }
        if plans.count>1 {throw StoreFailure.ambiguous}
        if let p=plans.first {return p}
        if let grouped=try groupedPlan(pane){return grouped}
        if let failure=failure{throw failure}
        return nil
    }
    // Use Apple's documented management URL if the account sheet is unavailable.
    // Explicitly target the system App Store. Never follow a URL supplied by a row.
    private func openAppleList() throws {
        guard let appURL=app.bundleURL,appURL.path=="/System/Applications/App Store.app" else {throw StoreFailure.app}
        trace("officialURL")
        let config=NSWorkspace.OpenConfiguration()
        config.activates=false;config.addsToRecentItems=false
        let official=URL(string:"https://apps.apple.com/account/subscriptions")!
        DispatchQueue.main.async {
            NSWorkspace.shared.open([official],withApplicationAt:appURL,configuration:config){_,_ in }
        }
    }
    private func openList(_ account:AXUIElement)throws->AXUIElement {
        do {
            try press(account,Self.account)
            openedAccount=true
            var found=try until(5,{find(Self.subscriptions)})
            if found==nil,let panel=subscriptionSheet(){openedList=true;return panel}
            if found==nil && !usedPhysicalButton && find(Self.accountView)==nil && preciseClick(Self.account) {
                found=try until(4,{find(Self.subscriptions)})
            }
            guard let link=found else {throw StoreFailure.subscription}
            trace("subscriptions")
            Thread.sleep(forTimeInterval:0.5)
            usedPhysicalButton=false
            try press(find(Self.subscriptions) ?? link,Self.subscriptions)
            openedList=true
            if let view=try until(6,{find(Self.subscriptionView) ?? webArea() ?? subscriptionSheet()}) {return view}
            if !usedPhysicalButton && find(Self.subscriptions) != nil && preciseClick(Self.subscriptions),
               let view=try until(5,{find(Self.subscriptionView) ?? webArea()}) {return view}
        } catch let error as StoreFailure {
            if ![.layout,.subscription].contains(error){throw error}
        }
        if let view=find(Self.subscriptionView) ?? webArea() ?? subscriptionSheet(){openedList=true;return view}
        if openedAccount {done(Self.accountView);Thread.sleep(forTimeInterval:0.6)}
        if !app.isActive{foregroundForRead()}
        try openAppleList()
        openedList=true;openedWeb=true
        guard let view=try until(12,{find(Self.subscriptionView) ?? webArea() ?? subscriptionSheet()}) else {throw StoreFailure.subscription}
        if role(view)=="AXWebArea" {webRoot=view}
        return view
    }
    private func subscriptionSheet()->AXUIElement? {
        for pane in surfaces() where ["AXWindow","AXSheet","AXDialog","AXPopover"].contains(role(pane)){
            let found=scan([pane],cap:280,depth:16){e,r,id in
                if id == Self.subscriptionView {return true}
                guard ["AXHeading","AXStaticText","AXLink","AXGroup"].contains(r) else{return false}
                let parts=self.fields(e)
                if parts.contains(where:{["Subscriptions","Manage Subscriptions","订阅","管理订阅","訂閱","管理訂閱"].contains($0)}) {return true}
                let value=parts.joined(separator:" ")
                return value.localizedCaseInsensitiveContains("ChatGPT") && (try? StorePlan.read(row:value)) != nil
            }
            if found != nil {return pane}
        }
        return nil
    }
    private func listData(_ view:AXUIElement) throws ->StorePlan? {
        // Reacquire elements every pass, as WebKit replaces objects on load.
        var candidates=[AXUIElement]()
        if let n=find(Self.subscriptionView){candidates.append(n)}
        if let web=webArea(){candidates.append(web)}
        if let sheet=subscriptionSheet(){candidates.append(sheet)}
        candidates.append(view)
        for scope in candidates {
            do {
                if let value=try plan(from:scope) {
                    shownScope=scope;targetLoaded=true
                    observedPlan=value
                    return value
                }
            }catch let err as StoreFailure {lastIssue=err}
        }
        if !forceForeground {
            forceForeground=true
            if !app.isActive {foregroundForRead()}
        }
        return nil
    }
    func run()throws->StoreReading {
        guard AXIsProcessTrusted() else {throw StoreFailure.access}
        guard manual || !app.isActive else {throw StoreFailure.busy}
        defer {restore()}
        // Avoid opening a second web page while a subscription list is
        // already on this Mac. Stacking sheets can hide the accessible row.
        let visible=find(Self.subscriptionView) ?? webArea() ?? subscriptionSheet()
        if visible==nil && find(Self.accountView) != nil && !alreadyOpened {throw StoreFailure.busy}
        let account=try until(5,{find(Self.account)})
        var amount:StoreMoney?,emptyTwice=false
        if let account=account {
            trace("sidebar")
            let first=try readAccount(account)
            if first==nil {Thread.sleep(forTimeInterval:2.0)}
            guard let again=find(Self.account) else {throw StoreFailure.account}
            amount=try readAccount(again)
            emptyTwice=first==nil && amount==nil
            if let value=amount {observedBalance=value;observedAt=Int(Date().timeIntervalSince1970)}
        }
        let pane:AXUIElement
        if let existing=visible {
            trace("existing")
            ownsView=alreadyOpened
            leftView=alreadyOpened
            if role(existing)=="AXWebArea" {webRoot=existing;openedWeb=alreadyOpened}
            pane=existing
        } else {
            guard let account=account else {throw StoreFailure.account}
            if scan(surfaces(),cap:40,depth:3,{_,role,_ in role=="AXSheet" || role=="AXDialog"}) != nil {
                throw StoreFailure.busy
            }
            ownsView=true;leftView=true
            pane=try openList(account)
        }
        trace("list:"+safeRole(pane))
        let current:StorePlan?=try until(22){try listData(pane)}
        guard let plan=current else {
            trace("surfaces:"+String(surfaces().count))
            trace("web:"+(webArea()==nil ? "0":"1"))
            trace("native:"+(find(Self.subscriptionView)==nil ? "0":"1"))
            throw lastIssue ?? StoreFailure.unavailable
        }
        if account==nil && ownsView {
            finishList();ownsView=false
            if let a=try until(5,{find(Self.account)}) {
                amount=try readAccount(a)
                if amount==nil {
                    Thread.sleep(forTimeInterval:2.0)
                    if let b=find(Self.account) {amount=try readAccount(b);emptyTwice=amount==nil}
                }
            }
        }
        guard amount != nil || emptyTwice else {throw StoreFailure.account}
        let value=amount ?? StoreMoney(sign:plan.price.sign,cents:0)
        observedBalance=value;observedAt=Int(Date().timeIntervalSince1970)
        trace("verified")
        return try StoreReading(time:Date(),plan:plan,balance:value)
    }
}
