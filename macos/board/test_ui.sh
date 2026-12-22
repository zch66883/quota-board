#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p Build
swiftc -module-cache-path Build/cache WebChecks.swift -o Build/webchecks
Build/webchecks
