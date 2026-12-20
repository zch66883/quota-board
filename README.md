# Codex 额度看板

[打开看板](https://zch66883.github.io/quota-board/) · [查看设备记录](https://github.com/zch66883/quota-board/issues?q=is%3Aissue+is%3Aopen+label%3Aquota) · [查看采集脚本](./scripts/) · [下载源码 ZIP](https://github.com/zch66883/quota-board/archive/refs/heads/main.zip)

一页查看多台电脑的 **Codex 剩余额度**、下次刷新时间和在线状态。看板已部署，**接入新 Mac 只需在那台电脑上安装一次**。所有设备共用这个仓库和看板，无需另建网站或服务器。

> **公开范围**　任何人都能查看设备名、套餐分组、额度周期、剩余百分比、刷新时间和上报时间。GitHub 还会显示 Issue 作者和编辑历史。注册前请确认电脑名称适合公开。脚本不会把 ChatGPT 登录凭据、GitHub 令牌或聊天内容写进 Issue。

## 接入一台新 Mac

### 1. 给上报账号授权

- 只查看看板无需登录。每台 Mac 可以使用自己的 GitHub 账号。GitHub 负责写入设备记录，Codex 里登录的 ChatGPT 账号决定读到谁的额度。
- 仓库所有者和已有写权限的账号可以直接继续。使用新账号时，请仓库管理员在 [Settings → Collaborators](https://github.com/zch66883/quota-board/settings/access) 选择 **Add people**，邀请该 GitHub 用户，并让对方接受邀请。[GitHub 邀请说明](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/repository-access-and-collaboration/inviting-collaborators-to-a-personal-repository)
- 协作者可以修改仓库代码和其他设备的记录。请只邀请可信账号，勿分发仓库所有者的令牌。

### 2. 在新 Mac 上准备环境

用日常登录的 macOS 用户打开「终端」。需要 Git、Python 3.9 或更高版本、[GitHub CLI](https://cli.github.com/) 和 [Codex CLI](https://developers.openai.com/codex/cli/)。Python 脚本只用标准库。

已安装的工具可以跳过。使用 Homebrew 时，按需执行以下命令。

```bash
brew install git python gh
brew install --cask codex
```

如果本机已安装 ChatGPT 或 Codex 桌面端并登录，可以先试下一步的本机预览。脚本会尝试查找应用内置的 Codex，预览成功即可沿用。

首次使用时，用这台电脑自己的账号登录。已有登录可跳过对应命令。Codex 登录时选择 ChatGPT 账号。

```bash
gh auth login --hostname github.com --web
codex login
```

核对当前 GitHub 用户名和写权限。第二条应输出 `true`，否则先检查邀请是否已接受、登录的账号是否正确。

```bash
gh api --hostname github.com user --jq .login
gh api --hostname github.com repos/zch66883/quota-board --jq .permissions.push
```

### 3. 下载并预览，暂不上报

```bash
git clone https://github.com/zch66883/quota-board.git
cd quota-board
python3 scripts/monitor.py
```

预览会显示 macOS 电脑名称、剩余百分比和北京时间。确认设备名、账号和额度都符合预期再继续。若需要改名，可在 macOS「系统设置 → 通用 → 关于本机」修改名称后再次预览。

### 4. 安装、注册并启用自动上报

在刚才的 `quota-board` 目录中依次执行。命令会自动读取当前 GitHub 用户名。**每一步成功后再执行下一步。**

```bash
python3 scripts/setup_mac.py install --repo zch66883/quota-board --login "$(gh api --hostname github.com user --jq .login)"
python3 scripts/setup_mac.py register
python3 scripts/setup_mac.py start
```

| 命令 | 会发生什么 |
| --- | --- |
| `install` | 检查 GitHub 账号和仓库权限，把采集程序及 `gh` 复制到本机运行目录。 |
| `register` | **首次公开上报**。创建一条带 `quota` 标签的 Issue，打印链接，把编号保存在本机。 |
| `start` | 安装 macOS LaunchAgent，立即检查一次，以后在该用户登录期间每 5 分钟检查。 |

**验收**　打开 `register` 打印的 Issue，再打开[看板](https://zch66883.github.io/quota-board/)点「刷新」。应能看到这台电脑的名称、在线状态、额度与刷新时间。下一台 Mac 从第 1 步重复即可。

同一台 Mac 只注册一次。**不要复制另一台设备的运行目录或 `public.json`**，否则两台机器会更新同一条 Issue。此前已经接入的设备无需重新安装。

<details>
<summary>也可以把这段话交给新 Mac 上的 Codex</summary>

> 请按 https://github.com/zch66883/quota-board 的 README 将这台 Mac 接入现有看板。先检查是否已安装，核对 GitHub 写权限，并在本机预览设备名和 Codex 额度。确认可以公开后，依次完成安装、一次性注册和启动。不要复制其他设备的配置，不要重复创建 Issue。最后检查定时任务和看板，返回这台设备的 Issue 链接。需要我登录时请提示我在本机操作。

</details>

## 工作原理

```text
每台 Mac 上已登录的 Codex
        ↓  本机读取额度
采集脚本按设备更新各自的 GitHub Issue
        ↓  浏览器读取公开 Issues
GitHub Pages 看板按套餐显示设备和额度
```

| 文件 | 作用 |
| --- | --- |
| [scripts/collector.py](./scripts/collector.py) | 通过本机 `codex app-server` 调用 [OpenAI 官方接口 `account/rateLimits/read`](https://developers.openai.com/codex/app-server/)，读取 `codex` 的额度周期。 |
| [scripts/monitor.py](./scripts/monitor.py) | 读取设备名，计算剩余百分比，将数据写入本机绑定的 Issue。直接运行只预览，定时任务带 `--sync` 才上报。 |
| [scripts/setup_mac.py](./scripts/setup_mac.py) | 安装、注册设备并配置 macOS 定时任务。目前自动安装支持 macOS。 |
| [index.html](./index.html) | 由 GitHub Pages 托管。浏览器直接读取公开 Issues 并渲染表格，网页中无需令牌。 |

- **额度**　剩余百分比为 `100 − usedPercent`。按接口实际返回的周期显示，例如 5 小时和本周。看板只覆盖 Codex 额度，无法代表 ChatGPT 所有模型的消息限额或 API 余额。
- **写入**　每台设备固定一条 Issue。设备名、套餐或额度数据变化时更新原 Issue 的标题和正文。没有变化时约每 15 分钟更新一次上报时间。日常上报不新增 Issue、评论或 Git 提交，也不触发网页重新部署。
- **读取**　页面打开时、点击刷新时以及页面可见期间每 5 分钟拉取一次。只展示带 `quota` 标签、处于打开状态、由仓库所有者、协作者或组织成员创建且格式有效的记录。当前一次读取前 100 条。
- **分组和时间**　Pro 在上、Plus 在下，空组隐藏，未识别的套餐单独列出。刷新时间统一按北京时间显示，倒计时精确到分钟。到点后等待设备回传新额度。
- **在线状态**　上报距今不足 30 分钟显示在线，达到 30 分钟显示离线并保留最后读数。休眠、断网、登录失效都可能导致离线。若网页无法从 GitHub 读取数据，已有记录会显示「待确认」。

## 检查运行状态与停用

安装后的文件保存在 `~/Library/Application Support/ChatGPTQuotaMonitor/`，不依赖下载的源码目录。`public.json` 保存仓库、Issue 编号和上次成功上报的数据，`status.json` 保存最近一次定时检查结果。

```bash
cat "$HOME/Library/Application Support/ChatGPTQuotaMonitor/status.json"
launchctl print "gui/$(id -u)/local.chatgpt.quota-monitor"
```

| 现象 | 处理方法 |
| --- | --- |
| `ok: true` 且 `action` 为 `local` | 本次检查成功，读数未变，尚未到下一次上报时间。`updated` 表示已写入 GitHub。 |
| 预览读不到额度 | 确认本机 Codex 使用 ChatGPT 账号登录。若找不到命令，可先执行 `export CODEX_BIN="/实际路径/codex"`，再预览和启动。 |
| 注册失败或提示权限不足 | 核对第 2 步的账号和权限。若安装已完成，只重试失败的步骤。注册时若网络中断，先在 Issues 检查是否已创建记录。 |
| Issue 已存在但看板没有设备 | 检查它是否打开、是否带 `quota` 标签、作者是否有权限，正文是否仍为脚本生成的 JSON。 |
| 设备一直离线 | 检查该用户是否已登录、电脑是否唤醒联网，再看 `status.json` 的 `error`。修复后可执行下面的立即检查命令。 |

立即检查一次，仍沿用原 Issue 和正常的上报间隔。

```bash
launchctl kickstart "gui/$(id -u)/local.chatgpt.quota-monitor"
```

永久停用某台 Mac 时，在该机执行以下命令，然后关闭它的 Issue。关闭后看板下次刷新会移除这一行，历史记录仍然公开。

```bash
launchctl disable "gui/$(id -u)/local.chatgpt.quota-monitor"
launchctl bootout "gui/$(id -u)/local.chatgpt.quota-monitor"
```

## 单独部署另一个看板（可选）

**接入现有看板无需做这一步。** 若希望在自己的 GitHub 账号下独立运行，按以下步骤操作。

1. 创建公开仓库，复制本项目文件，启用 Issues 并创建名为 `quota` 的标签。
2. 将 `index.html` 中 `const endpoint` 里的 `zch66883/quota-board` 换为自己的 `用户名/仓库名`，提交到 `main` 分支根目录。
3. 在 [Settings → Pages](https://docs.github.com/en/pages/getting-started-with-github-pages/configuring-a-publishing-source-for-your-github-pages-site) 选择 **Deploy from a branch → main → / (root)** 并保存，构建完成后打开 Pages 给出的网址。
4. 按上面的接入步骤操作，把克隆地址、目录名、权限检查路径和 `--repo` 参数换成新仓库的值。注册后确认打印的 Issue 链接指向新仓库。
