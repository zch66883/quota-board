# [Codex 额度看板](https://zch66883.github.io/quota-board/)

**复制给新 Mac 上的 ChatGPT 或 Codex**

```text
请按 https://github.com/zch66883/quota-board#readme 中的「接入另一台 Mac」操作，将这台 Mac 接入现有额度看板。
先检查本机是否已接入，已有记录就沿用原 Issue。核对 GitHub 写权限，需要登录时请提示我在本机操作。
首次接入时，请先预览设备名和额度信息。等我确认可以公开后，再注册并设置每小时自动检查一次。
最后验证看板上这台 Mac 显示在线、额度与本机一致，并把对应的 Issue 链接发给我。
```

## 工作原理

[采集脚本](./scripts/)在用户登录 macOS 时检查一次，此后每小时通过 Codex 官方接口 `account/rateLimits/read` 读取本机额度。每台设备固定更新一条 GitHub Issue，即使额度不变也会按小时上报。

看板按套餐显示设备名、剩余额度、下次刷新时间（北京时间）和倒计时。页面可见时每 5 分钟刷新 GitHub 数据，不会触发额外的 Codex 查询。连续 2 小时未上报的设备标为离线，保留上次读数。

## 接入另一台 Mac

**1. 准备账号和工具。** 新 Mac 的 GitHub 账号需要仓库写权限。若无权限，请管理员通过 [Collaborators](https://github.com/zch66883/quota-board/settings/access) 发出邀请，再用该账号接受邀请。

在新 Mac 的终端用 [Homebrew](https://brew.sh/zh-cn/) 安装工具，用要监控的 ChatGPT 账号登录 Codex。已完成的步骤可跳过。

```bash
brew install git python gh
brew install --cask codex
gh auth login --hostname github.com --web
codex login
```

**2. 下载脚本并在本机预览。** 注册后，设备名、套餐、额度和时间信息将公开可见。

```bash
git clone https://github.com/zch66883/quota-board.git
cd quota-board
python3 scripts/monitor.py
```

**3. 确认预览无误后，安装并启动自动上报。** 每台 Mac 只需注册一次。

```bash
python3 scripts/setup_mac.py install --repo zch66883/quota-board --login "$(gh api --hostname github.com user --jq .login)"
python3 scripts/setup_mac.py register
python3 scripts/setup_mac.py start
```

打开[看板](https://zch66883.github.io/quota-board/)点「刷新」，看到新设备显示「在线」即接入成功。
