import AppKit

extension LocalApp {
    var sharing: Sharing { Sharing(store: store) }

    func sharingStatus() -> [String: Any] {
        let binding = try? sharing.binding()
        let consent = try? sharing.checkedConsent()
        let available = binding != nil && sharing.ready
        return [
            "available": available,
            "enabled": available && consent != nil,
            "consent": sharing.hasConsentFile,
            "recipient": String(sharing.fingerprint.prefix(16)),
            "sender": consent.map { String(RenewalBox.fingerprint($0.sender).prefix(16)) } ?? "",
            "issue": binding?.issue ?? 0
        ]
    }

    func toggleSharing(_ reply: @escaping (Any?,String?) -> Void) {
        if sharing.hasConsentFile {
            do { try sharing.disable(); reply(sharingStatus(), nil) }
            catch { reply(nil, "未能关闭共享，请检查本机目录权限。") }
            return
        }
        guard sharing.ready, let binding = try? sharing.binding() else {
            reply(nil, "请先完成本机额度看板安装。")
            return
        }
        let alert = NSAlert()
        alert.messageText = "将本机续费信息加密共享给管理员 Mac？"
        alert.informativeText = """
        允许后，每小时上报额度时，系统会将 Apple 余额、币种、ChatGPT 续费标价、下次续费日和读取时间加密，随本机的公开 Issue #\(binding.issue) 一起发送。

        只有指定的管理员 Mac 能解密。所有访客均能看到此设备有共享记录。密文可能长期保留，停止共享无法撤回历史记录。不会共享 Apple 账号、兑换码、账本或截图。

        请和管理员核对接收公钥指纹前 16 位
        \(sharing.fingerprint.prefix(16))
        """
        alert.addButton(withTitle: "仅本机可见")
        alert.addButton(withTitle: "同意加密共享")
        alert.beginSheetModal(for: window) { response in
            do {
                if response == .alertSecondButtonReturn { try self.sharing.enable(for: binding) }
                reply(self.sharingStatus(), nil)
            } catch { reply(nil, "无法开启共享，请检查本机绑定和目录权限。") }
        }
    }

    func openBoard() throws {
        guard sharing.ready else { throw LocalError.denied }
        let p = Process()
        p.executableURL = sharing.folder.appendingPathComponent("board")
        p.arguments = ["view"]
        try p.run()
    }
}
