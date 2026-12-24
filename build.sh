#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="build/FrameTrail.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources"
cp Info.plist "$app/"
cp Icon.swifttool build/Icon.swift
swiftc -module-cache-path build/modules build/Icon.swift -o build/icon
build/icon
swiftc -O -whole-module-optimization -module-cache-path build/modules -target arm64-apple-macosx14.0 *.swift -o "$app/MacOS/FrameTrail"
codesign --force --sign - "build/FrameTrail.app"
codesign --verify --strict "build/FrameTrail.app"
