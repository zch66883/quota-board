# [Codex 额度看板](https://zch66883.github.io/quota-board/)

## 提示词

在目标 Mac 上打开能操作终端的 ChatGPT 或 Codex，新建对话，复制对应的提示词。

### 部署新设备

```text
请按 https://github.com/zch66883/quota-board#部署和维护 接入这台 Mac。
预览正常后，直接启动公开上报，验证看板并发我 Issue 链接。
```

### 更新旧设备

```text
请按 https://github.com/zch66883/quota-board#部署和维护 把这台 Mac 的监控程序更新到最新正式版。
沿用原 Issue，验证版本、定时任务和上报结果。
```

### 启用余额与续费

已接入额度看板的 Mac 可选用。仅靠自动更新不会开启本机读取或共享。

```text
请按 https://github.com/zch66883/quota-board#余额与续费 在这台 Mac 安装最新正式版的「额度与续费」。
沿用原 Issue，检查权限、自动读取和续费前 3 天的余额不足提醒。让我本人决定是否加密共享，不要公开任何账单明细。
```

### 修复上报

正常重启后，登录原来的 macOS 用户即可。若看板仍未恢复，再用这段提示词。

```text
请按 https://github.com/zch66883/quota-board#部署和维护 排查并修复这台 Mac 的额度上报。
沿用原 Issue，确认看板恢复后告诉我原因和处理结果。
```

## 工作原理

每台 Mac 读取当前 Codex 账号的额度，通过 GitHub 账号更新该设备绑定的[公开 Issue](https://github.com/zch66883/quota-board/issues?q=is%3Aissue+is%3Aopen+label%3Aquota)。[看板](https://zch66883.github.io/quota-board/)打开时读取这些 Issue，页面可见时每 5 分钟刷新一次。

- **运行**　登录后自动执行一次，此后每小时执行一次。采集或上报失败时，30 分钟后重新采集并补报一次。关机、睡眠或未登录时可能错过上报。
- **更新**　每小时上报前先检查 [GitHub 正式版](https://github.com/zch66883/quota-board/releases/latest)。发现更高版本就试运行，成功后切换并保留一份备份。更新程序有变化时，下一轮使用新版。
- **状态**　正常在线显示绿色。新版发布后，设备再次上报时，若版本不符或缺少版本号，在线状态变黄。连续 2 小时未上报显示灰色「离线」。

公开数据包括设备名、套餐、额度和刷新时间、重置卡数量和最近到期时间、脚本版本、更新状态及上报时间。看板按北京时间显示刷新和到期时间。脚本只读取重置卡信息，不使用卡片，也不上报卡号或登录凭据。

## 余额与续费

[公开网页](https://zch66883.github.io/quota-board/#renewals)提供入口和说明。**每台 Mac 查看自己的明细。指定的管理员 Mac 还能查看已同意共享的设备。** 所有人仍可查看公开额度。

### 在已接入的 Mac 上启用

需要 macOS 14 或更新版本、Xcode 命令行工具，以及在 Mac App Store 登录订阅 ChatGPT 的 Apple 账户。请先完成下方的[检查本机](#检查本机)和[获取最新正式版](#获取最新正式版)。首次注册按[新设备接入](#新设备接入)操作，已注册的设备沿用原 Issue。

1. 在正式版根目录打开「启用余额与续费.command」，或执行下方命令。脚本在本机构建应用，已有应用会保留。
2. 在系统设置中允许「额度与续费」使用辅助功能和通知，检查「登录时启动」状态。首次读取可能短暂打开 App Store 的账户和订阅窗口。
3. 打开「额度与续费」或点菜单栏日历图标，查看余额、订阅标价、下次续费日、最近读取时间和提醒状态。无需填写金额或日期。

```bash
python3 -B scripts/setup_mac.py renewals
```

平时每 12 小时检查，续费日前 3 天北京时间 09:00 起每 3 小时检查。只有新读取的同币种余额低于标价时，本机才发出系统通知，每个续费日最多一次。检测到锁屏或休眠时会暂停检查，解锁后自动补查。App Store 忙碌时会延后重试。退出应用后读取和提醒暂停。税费和其他消费可能影响实际扣款。

自动读取仅适用于可识别的 App Store 订阅界面。官网订阅、历史礼品卡到账时间和实际扣费记录可选记在本机账本中，不会参与自动上报。程序不会输入密码、兑换礼品卡或修改订阅。

### 共享与停止共享

- 默认只在本机查看。若要共享，点「加密共享给管理员」，通过可信渠道核对接收公钥指纹后，由本机使用者点「同意加密共享」。当前指纹前 16 位为 `d6d9e6563012226a`。
- 启用后，每小时上报额度时，在同一条公开 Issue 中附加 `renewalBox`。里面的余额、币种、ChatGPT 标价、续费日和读取时间都在设备上加密。访客能看见设备有共享记录，不能从页面读取明细。Apple 账号、收据、截图、账本和兑换码不会随之上传。
- 点「停止共享」，或在正式版根目录运行 `python3 -B scripts/setup_mac.py stop-sharing`。下一次成功上报后，当前正文会移除密文。历史版本和他人已保存的副本可能继续存在。
- 首次共享需要额度脚本 v1.5.0 或更高版本。旧设备通常在下一次成功自动更新后支持，也可用[旧设备更新](#旧设备更新)即时安装脚本。

### 管理员视图

在指定 Mac 的「额度与续费」中点「打开看板」。已有本机读取应用的管理员可以只安装看板组件，保留原来的系统权限。

```bash
python3 -B scripts/setup_mac.py board
open "$HOME/Library/Application Support/ChatGPTQuotaMonitor/Renewals/看板.command"
```

「余额与续费」页按设备列出余额、续费标价、日期、差额和读取时间。余额不足的设备优先显示。「未收到共享」表示本机没有该设备的有效共享记录。「暂无新读数」表示曾核实过该设备，当前没有新数据，可能因锁屏、读取失败或停止共享。此时只保留最近有效读取时间，金额和日期留空，不计入余额核对。系统提醒在各自的 Mac 上发送。看板可见时每 5 分钟刷新。普通 Mac 使用同一份代码也只能看到自己的账单。

从较早版本更新时，只需刷新管理员界面可运行上面的 `board` 命令，关闭并重新打开看板。原生读取应用需要单独更新才能获得锁屏检测。既有应用不会被自动覆盖，详见[本机组件更新](macos/README.md#更新本机组件)。

管理员资格由指定 Mac 安全隔区中的密钥决定。登录同一 GitHub 账号、复制代码或下载公开 Issue 均不授予解密权限。密钥丢失、设备更换或共享异常的处理方法见[本机组件说明](macos/README.md)。

## 部署和维护

在目标 Mac 的同一终端会话中[检查本机](#检查本机)，然后按任务选择[新设备接入](#新设备接入)、[旧设备更新](#旧设备更新)或[异常恢复](#异常恢复)，最后[验证](#验证)。

### 检查本机

```bash
repo=zch66883/quota-board
root="$HOME/Library/Application Support/ChatGPTQuotaMonitor"
label=local.chatgpt.quota-monitor
domain="gui/$(id -u)"
job="$domain/$label"
plist="$HOME/Library/LaunchAgents/$label.plist"
ls -ld "$root" "$plist" 2>/dev/null || true
if [ -f "$root/public.json" ]; then plutil -p "$root/public.json"; fi
gh_bin=gh
if [ -x "$root/gh" ]; then gh_bin="$root/gh"; fi
```

- `public.json` 中的 `repo` 与本仓库一致且有 `issue` 编号，沿用该编号，不再注册。
- 首次接入且安装目录和任务均不存在，走新设备接入。
- 安装中断、绑定缺失或仓库不符，先核对原 macOS 用户、配置备份和已有 Issue。仅在已安装且确认未创建 Issue 时从 `register` 继续。

需要 Git、Python 3.9+、GitHub CLI 和已登录目标账号的 Codex。缺少的工具可用 Homebrew 安装。脚本也能使用 ChatGPT 或 Codex 桌面应用内置的 Codex。

```bash
"$gh_bin" api --hostname github.com user --jq .login
"$gh_bin" api --hostname github.com "repos/$repo" --jq .permissions.push
```

写权限应为 `true`。登录失效时在本机运行 `"$gh_bin" auth login --hostname github.com --web` 或 `codex login`。缺少仓库权限时由管理员添加[协作者](https://github.com/zch66883/quota-board/settings/access)。

### 获取最新正式版

部署、更新或需要重装脚本时执行。后续命令在下载的仓库根目录运行。

```bash
src="$(mktemp -d)" &&
tag="$("$gh_bin" api --hostname github.com "repos/$repo/releases/latest" --jq .tag_name)" &&
git clone --depth 1 --branch "$tag" "https://github.com/$repo.git" "$src" &&
cd "$src" &&
test "$tag" = "v$(cat VERSION)"
```

### 新设备接入

[获取最新正式版](#获取最新正式版)后先在本机预览，确认能读到目标账号的额度。

```bash
python3 -B scripts/monitor.py
```

预览正常后依次安装、注册和启动。记录 `register` 返回的 Issue 链接。

```bash
python3 -B scripts/setup_mac.py install --repo "$repo" --login "$("$gh_bin" api --hostname github.com user --jq .login)" &&
python3 -B scripts/setup_mac.py register &&
python3 -B scripts/setup_mac.py start
```

### 旧设备更新

[获取最新正式版](#获取最新正式版)后执行。此命令保留原 Issue 和本机绑定，安装固定入口及最新脚本，重新加载每小时任务。

```bash
python3 -B scripts/setup_mac.py update &&
cmp scripts/launcher.py "$root/launcher.py" &&
cmp scripts/updater.py "$root/current/updater.py"
```

首次接入自动更新或任务仍指向旧入口的设备，需执行上述命令一次。以任务路径为准，看板版本号不能反映入口是否已更新。若任务正在运行，等本轮结束后再执行。

### 异常恢复

先用[验证](#验证)中的命令查看任务与最近一次上报结果，按实际故障处理。

| 现象 | 处理 |
| --- | --- |
| 任务已加载，登录后仍未上报 | 执行 `launchctl kickstart "$job"`，检查新的 `checked` 和 `ok`。 |
| 配置正确但任务未加载 | 执行 `launchctl bootstrap "$domain" "$plist"`。 |
| 脚本或任务文件缺失、启动路径或间隔错误 | 按[旧设备更新](#旧设备更新)重装并加载任务。 |
| Codex 或 GitHub 登录失效 | 恢复对应账号登录后重新触发任务。 |
| 上报被拒绝或看板找不到设备 | 核对仓库写权限、原 Issue 编号、开放状态及 `quota` 标签。 |
| 网络中断 | 网络恢复后触发任务，或等待自动补跑。 |

### 验证

```bash
plutil -p "$plist"
launchctl print "$job" | grep -E 'state =|last exit code|run interval'
cat "$root/current/VERSION"
cat "$root/status.json"
```

1. 确认任务启动 `$root/launcher.py`，`RunAtLoad` 为 `true`，间隔为 3600 秒。执行后显示 `not running` 属于正常待命。
2. 等本轮结束，确认 `checked` 已刷新、`ok` 为 `true`、`version` 与本机版本一致、`url` 指向绑定的 Issue。`action` 为 `local` 表示短时间内数据未变，跳过重复写入。
3. 刷新[看板](https://zch66883.github.io/quota-board/)，核对设备在线且额度一致。向用户报告版本、任务间隔、Issue 链接和验证结果。

### 发布与文档维护

- `launcher.py` 是固定入口，负责防止重复运行、加载更新程序和故障回退。入口和定时任务不随正式版自动替换。
- `updater.py` 检查和切换版本，启动 `monitor.py`。`monitor.py` 负责采集调度、上报和补跑，`collector.py` 只读取额度。三个脚本均可随正式版更新。自动更新只获取 VERSION 和这三个脚本，不会安装本机应用、更改辅助功能授权或开启共享。
- 日常修改只动业务脚本。确需修改 `updater.py` 时，保留 `run(root)` 和 `sync(root, payload, status)` 接口，并在发布说明中注明。文件内容相同时沿用原文件。
- 只改看板时推送到 `main`，等 GitHub Pages 部署后验证即可。

**日常小改动不更新 README，仅在发布正式版时同步。** 发版前对照代码核对提示词、工作原理、部署和维护步骤。改写有变化的内容，删除过时规则，合并重复说明。README 只保留当前有效的操作，版本变更记录写入 GitHub Release。

涉及本机应用、加密共享或看板时，还需执行[本机组件测试](macos/README.md#测试)。发布说明中列出需显式安装的组件。

1. 在仓库根目录递增 `VERSION`（`X.Y.Z`），运行 `python3 -B -m unittest discover -s tests -v`。测试通过后将代码和 README 提交并推送至 `main`。
2. 将发布说明写入仓库外的文件，用变量 `notes` 指向该文件。写清哪些功能能自动更新、哪些设备需要手动操作。
3. 发布对应提交，核对最新标签及下载包。修复已发布的版本时使用更高版本号。

```bash
repo=zch66883/quota-board
tag="v$(cat VERSION)"
git fetch origin main &&
test -z "$(git status --porcelain)" &&
test "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" &&
test -s "$notes" &&
gh release create "$tag" --repo "$repo" --target "$(git rev-parse HEAD)" --title "$tag" --notes-file "$notes" --latest &&
test "$(gh api "repos/$repo/releases/latest" --jq .tag_name)" = "$tag"
```

```bash
python3 -B - <<'PY'
from pathlib import Path
from tempfile import TemporaryDirectory
from scripts import updater
with TemporaryDirectory() as tmp:
    updater.download(Path('VERSION').read_text().strip(), Path(tmp))
    for name in updater.FILES:
        assert (Path(tmp)/Path(name).name).read_bytes() == Path(name).read_bytes()
print('发布包验证通过')
PY
```
