# [Codex 额度看板](https://zch66883.github.io/quota-board/)

把对应的一句话发给**目标 Mac 上能操作终端的 ChatGPT 或 Codex**。可以开新对话，无需找回上次部署的聊天。

**旧设备更新** · 每台旧 Mac 升级一次，以后每次上报时自动检查正式版

```text
请按 https://github.com/zch66883/quota-board#readme 更新本机到最新版，沿用原 Issue 并验证。
```

**新设备接入**

```text
请按 https://github.com/zch66883/quota-board#readme 接入这台 Mac，直接公开上报并验证。
```

**异常恢复** · 仅在登录后仍未恢复上报时使用

```text
请按 https://github.com/zch66883/quota-board#readme 恢复本机上报，沿用原 Issue 并验证。
```

**正常重启不用发提示词。** 登录原来的 macOS 用户后，系统会自动启动检查，此后每小时检查一次。无需打开 ChatGPT 或恢复旧对话。关机、睡眠或尚未登录时无法保证按时上报。

**失败后补跑一次。** 正常任务每小时运行一次。采集或上报失败时，`monitor.py` 等待 30 分钟，重新读取额度并上报一次，不重复检查版本。补跑仍失败就等下次正常调度。仅检查新版失败但上报成功时不补跑。连续 2 小时未上报才判离线。

**旧设备升级一次。** v1.3.0 起，固定的 `updater.py` 负责版本检查、切换、回退和启动，`monitor.py` 负责采集调度、上报和补跑，`collector.py` 只读取额度。旧设备（含 v1.1.0、v1.2.0 启动器）请执行一次「旧设备更新」，此后调整采集、上报或补跑规则只需发布新版。自动升级的版本号只代表业务脚本，不能证明旧启动器已替换。

## 工作原理

[采集脚本](./scripts/collector.py)通过本机 Codex 的 `account/rateLimits/read` 读取当前 ChatGPT 账号的 **Codex 额度**。[上报脚本](./scripts/monitor.py)用 GitHub CLI 更新这台 Mac 固定的一条 [Issue](https://github.com/zch66883/quota-board/issues?q=is%3Aissue+is%3Aopen+label%3Aquota)。GitHub 账号负责写入，设备绑定保存在本机的 `public.json`。换 GitHub 账号后，新账号也需要仓库写权限，继续使用原 Issue。

[看板](https://zch66883.github.io/quota-board/)打开时读取 Issue，可见时每 5 分钟刷新数据，连续 2 小时未上报标为离线。刷新时间和重置卡最近到期时间按北京时间显示，倒计时按分钟更新。只读取重置卡信息，不使用卡片。

**只改看板时刷新网页即可。** 从 v1.1.0 起，[更新程序](./scripts/updater.py)随原有的每小时任务运行，先查询 [最新正式版](https://github.com/zch66883/quota-board/releases/latest)，再采集并上报。普通推送、草稿、预发布和旧版本都不触发自动升级。每轮结束后进程退出。

- 发布新版不会让设备立即变黄。设备在发布后再次上报时，如果没有提供版本号，或版本号与最新正式版不一致，「在线」就会显示为黄色。旧设备需手动升级一次，成功上报最新版本后恢复绿色。连续 2 小时未上报仍显示灰色「离线」。
- 更新失败时继续使用旧版。下载中断会重试，程序错误或版本不符会跳过该故障版本，等待更高版本。网络或登录问题不会触发版本回退。
- 自动更新只替换 `collector.py`、`monitor.py` 和 `VERSION`。下载目录用完清理，最多保留 `current` 和一份 `backup`。更新程序自身、定时任务或系统依赖有变化时，按发布说明在本机执行「旧设备更新」。
- **信任范围**：设备从固定仓库获取正式版，检查压缩包、版本和脚本语法，暂未启用独立发布签名。有发布权限的人可以向已接入的 Mac 下发代码，请仅向可信账号授予写权限。

## 开始前先识别本机

请在目标 Mac 的同一终端会话中操作。先检查本机，再选择对应流程。旧设备请使用原来的 macOS 用户。

```bash
root="$HOME/Library/Application Support/ChatGPTQuotaMonitor"
label="local.chatgpt.quota-monitor"
domain="gui/$(id -u)"
job="$domain/$label"
plist="$HOME/Library/LaunchAgents/$label.plist"
ls -ld "$root" "$plist" 2>/dev/null || true
if [ -f "$root/public.json" ]; then
  plutil -p "$root/public.json"
fi
```

| 检查结果 | 下一步 |
| --- | --- |
| `repo` 是 `zch66883/quota-board` 且有 `issue` 编号 | 记下编号，走「旧设备更新」或「异常恢复」。不要再执行 `install`、`register`。 |
| 目录和任务都不存在，且确认从未接入 | 走「新设备接入」。 |
| 安装中断、配置丢失、仓库不符，或换了 macOS 用户 | 先核对原用户、配置备份和已有 Issue。确认只完成了 `install` 且未创建 Issue，才可从 `register` 继续。绑定不明确时先询问，避免重复注册。 |

### 账号和工具

- 用要监控的 ChatGPT 账号登录本机 Codex。GitHub 账号需有本仓库写权限。需要时由管理员在 [Collaborators](https://github.com/zch66883/quota-board/settings/access) 发出邀请，设备使用者接受。
- 需要 Git、Python 3.9+、GitHub CLI 和 Codex。已有工具直接复用。缺少时可用 [Homebrew](https://brew.sh/zh-cn/) 安装对应项。脚本也会尝试查找 ChatGPT 或 Codex 桌面应用内置的 Codex。
- 登录授权由使用者在本机完成。不要把密码、令牌或验证码发到对话或 Issue。

```bash
brew install git python gh
brew install --cask codex
```

先核对 GitHub 用户名和写权限，旧设备优先使用随脚本安装的 `gh`。

```bash
gh_bin=gh
if [ -x "$root/gh" ]; then gh_bin="$root/gh"; fi
"$gh_bin" api --hostname github.com user --jq .login
"$gh_bin" api --hostname github.com repos/zch66883/quota-board --jq .permissions.push
```

写权限应返回 `true`。仅在未登录或登录失效时运行 `"$gh_bin" auth login --hostname github.com --web` 或 `codex login`，再复查。后台任务无法使用仅在当前终端设置的临时令牌。

### 取最新版

新接入、升级或需要修复任务时执行。只获取最新正式版对应的标签，无需保留上次的源码目录。若获取失败，先解决网络或 Git 问题。

```bash
src="$(mktemp -d)" &&
tag="$("$gh_bin" api --hostname github.com repos/zch66883/quota-board/releases/latest --jq .tag_name)" &&
printf '%s\n' "$tag" | grep -Eq '^v[0-9]+[.][0-9]+[.][0-9]+$' &&
git clone --depth 1 --branch "$tag" https://github.com/zch66883/quota-board.git "$src" &&
cd "$src" &&
test "$tag" = "v$(cat VERSION)" &&
git rev-parse --short HEAD
```

## 旧设备更新

完成上面的检查并[取最新版](#取最新版)，再在仓库目录运行更新命令。

```bash
python3 -B scripts/setup_mac.py update
```

[安装脚本](./scripts/setup_mac.py)保留原 Issue 编号、`public.json` 和 `gh`，将原 LaunchAgent 切换为启动 `updater.py`，统一为每小时一次。任务加载时先运行一次。继续执行下方「验证」。若提示正在同步，等本轮完成后再试。

## 新设备接入

本仓库的公开 Issue 会包含设备名、套餐、额度窗口、剩余百分比、刷新时间、可用重置卡张数、最近到期时间、脚本版本、更新状态和上报时间，以接口实际返回为准。上报内容不含登录凭据和卡片编号。

1. 完成上面的检查并[取最新版](#取最新版)。先在本机预览，不会上传。

   ```bash
   python3 -B scripts/monitor.py
   ```

2. **预览成功后直接安装、注册并启动公开上报，无需再次询问。** 保存 `register` 返回的 Issue 链接。若中途失败，先检查本机和 GitHub 是否已注册。

   ```bash
   python3 -B scripts/setup_mac.py install --repo zch66883/quota-board --login "$(gh api --hostname github.com user --jq .login)" &&
   python3 -B scripts/setup_mac.py register &&
   python3 -B scripts/setup_mac.py start
   ```

3. 执行下方「验证」。安装目录在 `$root`，日常运行无需保留下载的仓库。

## 验证

```bash
plutil -p "$plist"
launchctl print "$job" | grep -E 'state =|last exit code|run interval|properties ='
cat "$root/current/VERSION"
cat "$root/status.json"
```

- 确认 `ProgramArguments` 指向 `$root/updater.py`，`RunAtLoad` 为 `true`、`StartInterval` 为 `3600`，已加载任务显示 `run interval = 3600 seconds`。检查结束后显示 `not running` 属于正常待命。
- 等本次检查完成，核对 `version` 与 `current/VERSION` 一致、`updateStatus` 为 `ok`、`checked` 是本次检查时间、`ok` 为 `true`、`url` 对应原 Issue 或首次注册的 Issue。`updated` 表示已写入。短时间内数据未变时，`local` 表示跳过重复写入。
- 打开 [看板](https://zch66883.github.io/quota-board/) 点「刷新」，确认本机在线、额度与本机读数相符。重置卡「未上报」表示缺少该字段，不等于 0 张。先确认脚本已更新，再检查 Codex 是否返回卡片数据。
- 向使用者简短回复验证结果、Issue 链接和任务间隔。若未通过，说明具体失败步骤。

## 异常恢复

先按「开始前先识别本机」检查绑定，再看「验证」中的任务和最新状态。**不要重新注册。**

- 任务已加载且配置正确时，运行 `launchctl kickstart "$job"` 立即检查一次，再核对新的 `checked` 和 `ok`。
- 若提示 GitHub 或 Codex 登录失败，按「账号和工具」恢复对应登录。若 GitHub 拒绝写入，检查当前账号权限和原 Issue 是否仍开放且带有 `quota` 标签。
- 仅网络故障时，恢复网络后可等待下一次自动检查，或用上面的命令立即检查。若任务缺失、间隔不对或程序路径失效，按下节修复。

### 修复定时任务

仅适用于已确认有原 Issue 的设备。先[取最新版](#取最新版)，确保 `$root` 中的运行脚本存在，缺失时先执行 `update`。

| 实际情况 | 操作 |
| --- | --- |
| 缺少 `plist` 文件且任务未加载 | 执行 `python3 -B scripts/setup_mac.py start`。 |
| 文件正确但任务未加载 | 执行 `launchctl bootstrap "$domain" "$plist"`。 |
| 仍指向 monitor.py、间隔不对、没有登录自启或程序路径失效 | 按「旧设备更新」重新安装并加载任务。 |

修复后重新执行「验证」。无需额外创建 ChatGPT 定时任务。

## 发布正式版

日常只改看板或说明文档时直接推送，无需发版。设备端脚本测试通过后，维护者可发出这句指令：

```text
请按 quota-board 的 README 测试并发布新的设备端正式版，验证 GitHub Release 和下载包。
```

1. 更新根目录的 `VERSION`，例如 `1.3.1`。修复递增末位，兼容的新功能递增中间位。新版本必须能从旧版直接升级。不要复用已发布的标签，修复故障请发更高版本。
2. 在 macOS 仓库根目录运行测试，确认通过后提交并推送到 `main`。测试使用隔离目录和模拟接口，不会向真实 Issue 写入数据。
3. 在已登录且有发布权限的终端执行下方命令，核对输出的最新标签。也可以在 GitHub Releases 页面选择相同的提交，创建对应标签并发布正式版。

```bash
python3 -B -m unittest discover -s tests -v &&
test -z "$(git status --porcelain)" &&
git fetch origin main &&
test "$(git rev-parse HEAD)" = "$(git rev-parse origin/main)" &&
tag="v$(cat VERSION)" &&
gh release create "$tag" --repo zch66883/quota-board --target "$(git rev-parse HEAD)" --title "$tag" --generate-notes --latest &&
gh api repos/zch66883/quota-board/releases/latest --jq .tag_name
```

发布后在仓库根目录验证真实下载包，确认与发布提交一致。只下载和校验，不安装、不上报。

```bash
python3 -B - <<'CHECK'
from pathlib import Path
from tempfile import TemporaryDirectory
from scripts import updater
with TemporaryDirectory() as tmp:
    updater.download(Path('VERSION').read_text().strip(), Path(tmp))
    for name in updater.FILES:
        assert (Path(tmp)/Path(name).name).read_bytes() == Path(name).read_bytes()
print('发布包验证通过')
CHECK
```
