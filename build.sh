#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Some Command Line Tools versions ship duplicate SwiftBridging module maps.
opts=()
inc=/Library/Developer/CommandLineTools/usr/include/swift
if [[ -f "$inc/bridging.modulemap" && -f "$inc/module.modulemap" ]] && grep -q "module SwiftBridging" "$inc/bridging.modulemap" && grep -q "module SwiftBridging" "$inc/module.modulemap"; then
  touch "$tmp/empty"
  echo '{"version":0,"roots":[{"type":"file","name":"'$inc'/module.modulemap","external-contents":"'$tmp'/empty"}]}' > "$tmp/config.json"
  opts=(-vfsoverlay "$tmp/config.json" -Xcc -ivfsoverlay -Xcc "$tmp/config.json")
fi
app="build/AMFT.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
bins=()
for arch in ${ARCHS:-arm64 x86_64}; do
  swiftc ${opts[@]+"${opts[@]}"} -swift-version 5 -target "$arch-apple-macosx13.0" -O Bridge.swift Preview.swift Sidebar.swift Inspector.swift main.swift -o "$tmp/$arch"
  bins+=("$tmp/$arch")
done
lipo -create "${bins[@]}" -output "$app/Contents/MacOS/AMFT"
cp Info.plist "$app/Contents/"
cp LICENSE AMFT.icns "$app/Contents/Resources/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
