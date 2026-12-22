#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p Build
swiftc -module-cache-path Build/cache ../meter/Sources/{Store,Billing,Recognition}.swift ../shared/*.swift Receiver.swift Checks.swift -o Build/checks
Build/checks "$(mktemp -d "$PWD/Build/check-XXXXXX")"
