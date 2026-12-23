import AppKit
import WebKit
import CryptoKit

umask(0o077)
let appSupport = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
let store = Store(root: appSupport.appendingPathComponent("QuotaBoardLocal"),
                  monitor: appSupport.appendingPathComponent("ChatGPTQuotaMonitor"))
let sharing = Sharing(store: store)
let board = Board(sharing: sharing)

func loadBoard() throws -> BoardResult {
    let key = board.administrator()
    let url = URL(string: "https://api.github.com/repos/zch66883/quota-board/issues?state=open&labels=quota&sort=created&direction=asc&per_page=100")!
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
    request.setValue("QuotaBoard-macOS", forHTTPHeaderField: "User-Agent")
    let config = URLSessionConfiguration.ephemeral
    config.httpShouldSetCookies = false
    config.urlCache = nil
    config.urlCredentialStorage = nil
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let finished = DispatchSemaphore(value: 0)
    final class Buffer: @unchecked Sendable { var bytes: Data? }
    let buffer = Buffer()
    session.dataTask(with: request) { data, response, _ in
        if let http = response as? HTTPURLResponse, http.statusCode == 200, http.url?.host == "api.github.com",
           let data, data.count <= 12 * 1024 * 1024 { buffer.bytes = data }
        finished.signal()
    }.resume()
    if finished.wait(timeout: .now() + 22) == .success, let bytes = buffer.bytes,
       let issues = try? JSONSerialization.jsonObject(with: bytes) as? [[String: Any]] {
        return try board.build(issues: issues, using: key, now: Date())
    }
    return try board.build(issues: [], using: key, now: Date(), offline: true)
}

// This window renders a local copy of index.html, never a page fetched from
// GitHub Pages. No inbound port, remote scripts, arbitrary URLs or disk cache.
final class Viewer: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKScriptMessageHandlerWithReply {
    var window: NSWindow!
    var view: WKWebView!
    var busy = false
    var checking = false
    let worker = DispatchQueue(label: "local.quota.readboard", qos: .userInitiated)

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu(), actions = NSMenu()
        actions.addItem(withTitle: "刷新看板", action: #selector(reload), keyEquivalent: "r")
        actions.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        actions.addItem(withTitle: "退出看板", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = actions
        NSApp.mainMenu = menu
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.userContentController.addScriptMessageHandler(self, contentWorld: .page, name: "privateBoard")
        view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1170, height: 780),
                          styleMask: [.titled,.closable,.miniaturizable,.resizable],
                          backing: .buffered, defer: false)
        window.title = "ChatGPT 额度与续费"
        window.contentMinSize = NSSize(width: 450, height: 450)
        window.contentView = view
        window.isReleasedWhenClosed = false
        window.center()
        if !checking {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        reload()
    }

    @objc func reload() {
        let html = sharing.folder.appendingPathComponent("index.html")
        guard var content = try? String(contentsOf: html, encoding: .utf8) else { exit(2) }
        let nonce = UUID().uuidString
        let policy = "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; script-src 'nonce-\(nonce)'; style-src 'unsafe-inline'; img-src data:; connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'\">"
        content = content.replacingOccurrences(of: "<head>", with: "<head>" + policy)
                         .replacingOccurrences(of: "<script>", with: "<script nonce=\"\(nonce)\">")
        view.loadHTMLString(content, baseURL: nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let local = action.request.url?.absoluteString == "about:blank" && action.targetFrame?.isMainFrame == true
        decisionHandler(local ? .allow : .cancel)
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { reload() }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler reply: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, let op = message.body as? String else { reply(nil, "请求无效"); return }
        if op == "ready", checking {
            view.evaluateJavaScript("""
                (()=>({admin:document.body.dataset.scope==='admin',
                       quota:document.querySelectorAll('#board tbody').length,
                       devices:document.querySelectorAll('#renewalRows .renewalRow').length,
                       past:document.querySelectorAll('#renewalRows .pastStamp').length,
                       emptyWithMoney:document.querySelectorAll('#renewalRows .noReading .balanceValue').length,
                       mine:document.querySelectorAll('#renewalRows .mine .balanceValue').length,
                       visible:!document.getElementById('renewals').hidden,
                       overflow:document.documentElement.scrollWidth>innerWidth+1}))()
                """) { data, error in
                guard error == nil, let result = data as? [String: Any] else { exit(3) }
                print("Board UI:", result)
                exit(result["visible"] as? Bool == true && result["overflow"] as? Bool == false &&
                     (result["devices"] as? Int ?? 0) > 0 ? 0 : 4)
            }
            reply(true, nil)
            return
        }
        if op == "ready" { reply(true, nil); return }
        guard op == "refresh", !busy else { reply(nil, "请稍后刷新"); return }
        busy = true
        worker.async {
            let result = try? loadBoard().response()
            DispatchQueue.main.async {
                self.busy = false
                if let result { reply(result, nil) }
                else { reply(nil, "请检查本机的设备绑定。") }
            }
        }
    }
}

func run() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    switch args.first {
    case "report":
        guard args.count == 2, let issue = Int(args[1]) else { throw SharingError.invalid }
        let box = try sharing.report(issue: issue, at: Date())
        FileHandle.standardOutput.write(try JSONEncoder().encode(box))
    case "enable-admin":
        // Non-interactive opt-in is only for the designated hardware key holder.
        guard board.administrator() != nil, args.count == 2, args[1] == sharing.fingerprint else {
            throw SharingError.untrusted
        }
        try sharing.enable(for: sharing.binding())
        print("已允许这台管理员 Mac 共享自己的加密续费数据。")
    case "stop":
        try sharing.disable()
        print("共享已关闭。下次成功上报后，当前 Issue 正文会移除密文。")
    case "verify":
        let result = try loadBoard()
        let previous = result.rows.filter { $0.reading == nil && $0.lastVerified != nil }.count
        print("admin=\(result.administrator) offline=\(result.offline) quota=\(result.quotas.count) visible=\(result.rows.count) fresh=\(result.rows.filter { $0.reading != nil }.count) previous=\(previous) ownBoxMatches=\(result.ownVerified)")
        if result.offline || result.quotas.isEmpty { exit(2) }
    case "view", "verify-ui":
        let app = NSApplication.shared
        let viewer = Viewer()
        viewer.checking = args.first == "verify-ui"
        app.delegate = viewer
        app.setActivationPolicy(viewer.checking ? .accessory : .regular)
        if viewer.checking { DispatchQueue.main.asyncAfter(deadline: .now() + 40) { exit(5) } }
        app.run()
    default: throw SharingError.invalid
    }
}
do { try run() } catch {
    // No payloads, command arguments, Apple identity, private paths or OS errors.
    fputs("未取得已授权的有效数据。请检查绑定、共享设置和最近一次读取状态。\n", stderr)
    exit(1)
}
