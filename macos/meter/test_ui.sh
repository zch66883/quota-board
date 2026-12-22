#!/bin/bash
set -eu
cd "$(dirname "$0")"
python3 build.py --test
folder="$(mktemp -d "$PWD/Build/test-XXXXXX")"
cp Build/test.html "$folder/"
echo "$folder"
Build/check "$folder"
