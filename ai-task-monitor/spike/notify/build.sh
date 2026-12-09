#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
rm -rf NotifySpike.app
mkdir -p NotifySpike.app/Contents/MacOS
swiftc -O main.swift -o NotifySpike.app/Contents/MacOS/NotifySpike
cp Info.plist NotifySpike.app/Contents/Info.plist
codesign --force --sign - NotifySpike.app
codesign -dv NotifySpike.app 2>&1 | grep -E 'Signature|Identifier'
