#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

./test.sh
./build.sh

version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
name="FrameTrail-$version-macOS-arm64"
stage=$(mktemp -d build/package.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT

mkdir "$stage/$name"
ditto --noextattr --norsrc build/FrameTrail.app "$stage/$name/FrameTrail.app"
cp Guide.txt LICENSE "$stage/$name/"
# Ship the matching source and build scripts alongside the binary.
src="$stage/$name/Source"
mkdir -p "$src/Tests"
cp *.swift Icon.swifttool Info.plist build.sh test.sh package.sh README.md Guide.txt LICENSE "$src/"
cp Tests/Checks.swift "$src/Tests/"
ln -s /Applications "$stage/$name/Applications"

app="$stage/$name/FrameTrail.app"
test -x "$app/Contents/MacOS/FrameTrail"
lipo "$app/Contents/MacOS/FrameTrail" -verify_arch arm64
codesign --verify --strict "$app"

# Build a compressed read-only image without mounting a writable volume.
hdiutil makehybrid -hfs -hfs-volume-name FrameTrail -o "$stage/raw.dmg" "$stage/$name"
hdiutil convert "$stage/raw.dmg" -format UDZO -o "$stage/$name.dmg"
hdiutil verify "$stage/$name.dmg"
mv "$stage/$name.dmg" "build/$name.dmg"
echo "Created build/$name.dmg"
