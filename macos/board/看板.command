#!/bin/zsh
set -eu
viewer="$HOME/Library/Application Support/ChatGPTQuotaMonitor/Renewals/board"
if [[ -x "$viewer" ]]; then
  "$viewer" view </dev/null >/dev/null 2>&1 &!
else
  echo '请先在 quota-board 正式版目录执行 python3 -B scripts/setup_mac.py board'
  exit 1
fi
