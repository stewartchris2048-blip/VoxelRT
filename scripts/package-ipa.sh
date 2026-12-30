#!/usr/bin/env bash
set -euo pipefail
app=build/Build/Products/Release-iphoneos/VoxelRT.app
test -f "$app/VoxelRT"
test -s "$app/default.metallib"
plutil -lint "$app/Info.plist"
file "$app/VoxelRT" | grep -q 'arm64'
rm -rf Payload VoxelRT-v0.1-unsigned.ipa
mkdir Payload
cp -R "$app" Payload/
zip -q -r VoxelRT-v0.1-unsigned.ipa Payload
unzip -t VoxelRT-v0.1-unsigned.ipa
unzip -l VoxelRT-v0.1-unsigned.ipa | grep -q 'Payload/VoxelRT.app/default.metallib'
