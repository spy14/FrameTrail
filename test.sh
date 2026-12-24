#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p build
swiftc -module-cache-path build/modules -target "$(uname -m)-apple-macosx14.0" Timeline.swift JPEG.swift Roll.swift Tests/Checks.swift -o build/checks
build/checks
