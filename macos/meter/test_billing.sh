#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p Build
swiftc -module-cache-path Build/cache Sources/Store.swift Sources/Recognition.swift Sources/Billing.swift Tests/BillingTests.swift -o Build/billingTests
Build/billingTests
python3 Tests/check_reader.py
