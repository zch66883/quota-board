# 余额与续费的本机组件

普通安装和停止共享见[主说明](../README.md#余额与续费)。以下内容供维护和排障使用。

## 数据边界

| 位置 | 内容 | 可见范围 |
| --- | --- | --- |
| 公开 Issue 和网页 | 设备名、额度、重置卡、版本和上报时间 | 所有访客 |
| 已共享设备的 Issue 正文 | 额外的 `renewalBox`，含版本、公钥指纹、发送公钥、封装密钥和等长密文 | 密文与参与共享的事实公开 |
| 成员 Mac | 本机余额、价格、币种、续费日和读取时间 | 当前 macOS 用户 |
| 管理员 Mac | 本机读数和已共享设备的有效读数 | 指定 Mac 当前用户的本机窗口 |
| 可选的个人账本 | 充值和扣费记录 | 只保存在录入设备 |

本机看板从本地文件加载同一份 `index.html`。WebKit 窗口禁用远端脚本、导航、联网和持久网站数据。原生组件仅从 GitHub 读取公开 Issue，将过滤过的额度行和有权限查看的续费行传给页面。没有监听网络端口。远程公开网页不会获得原生接口或解密密钥。

每台 Mac 用独立的发送密钥。程序使用 Apple [CryptoKit HPKE](https://developer.apple.com/documentation/cryptokit/hpke) 的认证模式和 P-256 套件。数据绑定仓库、协议版本与 Issue 编号，明文补齐到 256 字节。接收公钥固定在 `shared/Recipient.swift`，其 SHA-256 指纹也固定在额度上报脚本和用户授权记录中。更新仓库或换 GitHub 账号不会自动同意新的接收方。

管理员密钥通过 Apple [Secure Enclave](https://developer.apple.com/documentation/cryptokit/secureenclave/p256/keyagreement/privatekey) 创建。接收端在首次收到新鲜、可验证的上报后保存该 Issue 的发送公钥和最近时间。首次绑定时可对照成员端的设备指纹与管理员表中悬停显示的指纹。首次收到的报告依赖正确的 Issue 归属，不能仅凭一条加密报告判断设备由谁使用。密钥不匹配或读数早于已接收时间时，不显示远端明细。

管理员窗口不把解密后的团队账单写入文件。已绑定设备缺少新报告时，只从本机索引读取上次验证时间，不会还原旧余额或旧续费日。请保护当前 macOS 用户会话。能控制本机用户、已安装程序或正式版发布权限的人仍可能影响数据安全。共享会公开设备参与情况和密文，历史可能保留。关闭共享只影响后续上报。

## 本机路径和排障

以下目录均在当前用户的 `~/Library/Application Support` 下。

- `QuotaBoardLocal/apple-monitor.json` 保存本机自动检查状态。`QuotaBoardLocal/ledger.json` 是可选账本。请勿将两者上传至 Issue。
- `ChatGPTQuotaMonitor/Renewals` 存放本机看板、查看入口和可撤销的 `share.json`。自动更新不会安装这些文件。运行 `python3 -B scripts/setup_mac.py board` 可重装查看组件，不会重建已授权的读取应用。
- `QuotaBoardLocal/private-store` 存放设备密钥、管理员安全隔区引用和已绑定公钥。目录权限应为 700，文件权限应为 600。不要将其提交、分发或复制给其他设备。
- 设备显示「未收到共享」或「暂无新读数」时，确认已启用共享、最近一次读取成功且额度脚本版本支持密文。没有有效读数时，脚本也会省略密文。平时读数超过 15 小时不显示，提醒窗口内只接收进入窗口后 4 小时以内的新读数。
- 设备显示「设备密钥已变」时，先和设备使用者核对是否重装及公钥指纹。确认后，管理员可关闭看板，备份 `private-store/pins.json`，只移除对应 Issue 的记录，再打开看板核对新指纹。其他设备的记录应保留。
- 管理员密钥引用丢失或硬件更换后，新密钥不能读取原密文。仅在正式迁移时，在新管理员 Mac 上执行 `swift macos/board/enroll.swift`，把输出的**公钥**更新至 `shared/Recipient.swift`，同步修改上报脚本的指纹和主说明，测试后发布。每台设备要更新本机组件并重新核对和同意共享。请勿在普通接入时重新生成接收密钥。

## 更新本机组件

从最新正式版源码目录执行。原有的额度脚本照常每小时自动更新，以下步骤不会更改设备绑定或管理员密钥。

- **只更新查看界面**　关闭本机看板，运行 `python3 -B scripts/setup_mac.py board`，再打开原来的「看板.command」。无需替换「额度与续费」或重新授予辅助功能权限。
- **更新读取应用**　如需新版的锁屏检测，可从「额度与续费」菜单栏退出，在访达将旧版应用移到备份目录，再运行 `python3 -B scripts/setup_mac.py renewals`。仅在使用者主动选择更新时操作。保留原先的用户数据目录。由于应用在本机编译签名，macOS 可能要求重新允许辅助功能或通知。确认登录启动和共享开关符合预期。
- **锁屏和解锁**　系统能报告锁屏时，到期检查会暂停，解锁后在下一次检查时补读。系统未提供锁屏状态或应用仍在使用旧版本时，无法读取将按常规策略重试。锁屏、离线、应用退出或界面不可识别时无法保证准点提醒。

### 验证当前状态

```bash
viewer="$HOME/Library/Application Support/ChatGPTQuotaMonitor/Renewals/board"
"$viewer" verify
"$viewer" verify-ui
```

验证只输出角色、设备数和状态，不打印账单。管理员的 `ownBoxMatches` 为真表示已解密的本机 Issue 密文与当前读数一致。刚读取但尚未上报、未开启共享或其他成员使用本机查看时，该值可能为假。

## 测试

在仓库根目录执行。需要 Swift、Python 3 和 Node.js。窗口测试需登录 macOS 图形会话。模拟测试只使用临时目录和虚构数据，不改真实 App Store、登录项或 GitHub。

```bash
python3 -B -m unittest discover -s tests -v
bash macos/meter/test.sh
bash macos/meter/test_billing.sh
bash macos/meter/test_ui.sh
bash macos/board/test.sh
bash macos/board/test_ui.sh
python3 -B macos/meter/build.py
python3 -B macos/board/build.py
```
