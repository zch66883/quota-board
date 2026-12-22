#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p Build
node Tests/logic.js
swiftc -module-cache-path Build/cache Sources/Store.swift Sources/Recognition.swift Tests/Native.swift -o Build/native
Build/native "$(mktemp -d "$PWD/Build/native-XXXXXX")"
