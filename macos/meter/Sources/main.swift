import Cocoa
import WebKit
import UniformTypeIdentifiers

func json<T:Encodable>(_ obj:T) throws -> Any {
    try JSONSerialization.jsonObject(with:JSONEncoder().encode(obj))
}

final class LocalApp: NSObject, NSApplicationDelegate, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
    var window: NSWindow!
    var web: WKWebView!
    #if !TESTING
    lazy var watch = Watch(root:store.root)
    #endif
    let store:Store = {
        #if TESTING
        let base = URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("sandbox")
        #else
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        #endif
        let root = base.appendingPathComponent("QuotaBoardLocal")
        return Store(root:root,monitor:base.appendingPathComponent("ChatGPTQuotaMonitor"))
    }()
    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle:"隐藏额度与续费",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:"退出额度与续费",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        menu.addItem(withTitle:"",action:nil,keyEquivalent:"").submenu = appMenu
        let file = NSMenu(title:"文件")
        file.addItem(withTitle:"新增时间记录",action:#selector(addRecord),keyEquivalent:"n")
        file.addItem(withTitle:"刷新本机额度快照",action:#selector(refresh),keyEquivalent:"r")
        file.addItem(withTitle:"在访达中显示账本",action:#selector(reveal),keyEquivalent:"")
        file.addItem(.separator())
        file.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        menu.addItem(withTitle:"",action:nil,keyEquivalent:"").submenu = file
        let edit = NSMenu(title:"编辑")
        for (title,cmd,key) in [("撤销","undo:","z"),("重做","redo:","Z"),("剪切","cut:","x"),("拷贝","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            edit.addItem(withTitle:title,action:NSSelectorFromString(cmd),keyEquivalent:key)
        }
        menu.addItem(withTitle:"",action:nil,keyEquivalent:"").submenu = edit
        NSApp.mainMenu = menu

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.userContentController.addScriptMessageHandler(self,contentWorld:.page,name:"local")
        web = WKWebView(frame:.zero,configuration:config)
        web.navigationDelegate = self
        web.allowsBackForwardNavigationGestures = false
        let rect = NSRect(x:0,y:0,width:1040,height:755)
        window = NSWindow(contentRect:rect,styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title = "额度与续费"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width:760,height:540)
        window.contentView = web
        window.center()
        #if !TESTING
        watch.onUpdate = { [weak self] in self?.web.evaluateJavaScript("window.loadWatch?.()") }
        watch.present = { [weak self] in self?.showDashboard() }
        watch.start()
        #endif
        showDashboard()
        #if TESTING
        let fileURL = URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent("test.html")
        DispatchQueue.main.asyncAfter(deadline:.now()+65){ print("WK tests timed out"); exit(2) }
        #else
        let fileURL = Bundle.main.url(forResource:"dashboard",withExtension:"html")!
        #endif
        do {web.loadHTMLString(try String(contentsOf:fileURL,encoding:.utf8),baseURL:nil)}
        catch {NSAlert(error:error).runModal(); NSApp.terminate(nil)}
    }

    @objc func addRecord(){ web.evaluateJavaScript("window.addRecord?.()") }
    @objc func refresh(){ web.evaluateJavaScript("window.refreshQuota?.(true)") }
    @objc func reveal(){
        if FileManager.default.fileExists(atPath:store.path.path) {
            NSWorkspace.shared.activateFileViewerSelecting([store.path])
        } else {
            let msg = NSAlert()
            msg.messageText = "还没有本机账本"
            msg.informativeText = "首次保存日期或记录后会自动创建。"
            msg.beginSheetModal(for:window)
        }
    }
    func showDashboard() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
    func applicationDidBecomeActive(_ notification:Notification) {
        web?.evaluateJavaScript("window.refreshQuota?.()")
        #if !TESTING
        if web != nil {watch.checkPermissions();watch.tick()}
        #endif
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows:Bool)->Bool{
        if !hasVisibleWindows {showDashboard()}
        return true
    }
    func applicationWillTerminate(_ notification:Notification) {
        #if !TESTING
        watch.end()
        #endif
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool {false}
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void) {
        decisionHandler(action.request.url?.absoluteString == "about:blank" && action.targetFrame?.isMainFrame == true ? .allow : .cancel)
    }
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView) {
        guard let url = Bundle.main.url(forResource:"dashboard",withExtension:"html"),
              let html = try? String(contentsOf:url,encoding:.utf8) else {return}
        webView.loadHTMLString(html,baseURL:nil)
    }
    func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage,replyHandler reply:@escaping(Any?,String?)->Void){
        guard message.frameInfo.isMainFrame, let args = message.body as? [String:Any], let op = args["op"] as? String else {
            reply(nil,LocalError.denied.rawValue);return
        }
        do {
            switch op {
            #if !TESTING
            case "toggleSharing":toggleSharing(reply)
            case "openBoard":try openBoard();reply(true,nil)
            case "watch":reply(try watch.serialized(),nil)
            case "checkApple":watch.requestCheck();reply(true,nil)
            case "permission":watch.authorizeAccess();reply(true,nil)
            case "notify":watch.authorizeNotifications();reply(true,nil)
            case "login":watch.toggleLogin();reply(true,nil)
            #else
            case "watch":reply(false,nil)
            #endif
            case "sharing":reply(sharingStatus(),nil)
            case "load":reply(try json(store.read()),nil)
            case "quota":reply(try json(store.overview()),nil)
            case "apple":
                if NSWorkspace.shared.open(URL(string:"https://apps.apple.com/account/subscriptions")!) {reply(true,nil)}
                else {reply(nil,LocalError.denied.rawValue)}
            case "uuid":reply(UUID().uuidString,nil)
            case "save":
                guard let obj = args["ledger"] as? [String:Any] else {throw LocalError.invalid}
                let checked = try JSONDecoder().decode(Ledger.self,from:JSONSerialization.data(withJSONObject:obj))
                reply(try json(store.save(checked)),nil)
            case "scan":
                let picker = NSOpenPanel()
                picker.allowedContentTypes = [.png,.jpeg,.heic,.tiff,.webP]
                picker.allowsMultipleSelection = false
                picker.message = "仅在本机识别年月日。请选择已遮住兑换码和个人信息的截图。"
                picker.prompt = "识别日期"
                picker.beginSheetModal(for:window) { result in
                    guard result == .OK, let url = picker.url else {reply(false,nil);return}
                    DispatchQueue.global(qos:.userInitiated).async {
                        let dates = try? Recognition.scan(url)
                        DispatchQueue.main.async {
                            if let dates = dates {reply(dates,nil)} else {reply(nil,LocalError.image.rawValue)}
                        }
                    }
                }
            #if TESTING
            case "capture":
                guard let name = args["name"] as? String, ["empty","full","narrow","form","plan","history"].contains(name) else {throw LocalError.denied}
                web.takeSnapshot(with:nil) { image,err in
                    do {
                        guard let tiff = image?.tiffRepresentation, let png = NSBitmapImageRep(data:tiff)?.representation(using:.png,properties:[:]) else {throw LocalError.image}
                        try png.write(to:URL(fileURLWithPath:CommandLine.arguments[1]).appendingPathComponent(name+".png"))
                        reply(true,nil)
                    } catch {reply(nil,"capture failed")}
                }
            case "narrow": window.setContentSize(NSSize(width:760,height:590));reply(true,nil)
            case "finish": print(args["summary"] ?? "-"); exit((args["pass"] as? Bool == true) ? 0 : 1)
            #endif
            default:throw LocalError.denied
            }
        } catch let err as LocalError {reply(nil,err.rawValue)}
        catch {reply(nil,LocalError.invalid.rawValue)}
    }
}

umask(0o077)
let application = NSApplication.shared
let delegate = LocalApp()
application.setActivationPolicy(.regular)
application.delegate = delegate
application.run()
