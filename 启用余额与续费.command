#!/bin/zsh
# Local installation only. Sharing is a separate opt-in in the app.
set -eu
cd "$(dirname "$0")"
exec /usr/bin/env python3 -B scripts/setup_mac.py renewals
