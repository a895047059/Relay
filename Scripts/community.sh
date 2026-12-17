#!/bin/bash
# Build a standalone development copy without a publishing certificate or update feed.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 Scripts/prepare.py
root="$PWD"
stage="$root/.build/community"
mkdir -p "$stage/.build" "$root/dist"
for dep in SwiftTerm Sparkle; do
    ln -sfn "$root/.build/$dep" "$stage/.build/$dep"
done
cp Package.swift "$stage/"
for dir in Sources Tests; do
    rm -rf -- "$stage/$dir"
    ditto "$dir" "$stage/$dir"
done
# Keep the release helper byte-for-byte stable. Only edit disposable source copies.
python3 Scripts/community.py "$stage"
swift build --package-path "$stage" -c release
bin=$(swift build --package-path "$stage" -c release --show-bin-path)
app="$stage/Relay Community.app"
rm -rf -- "$app"
mkdir -p "$app/Contents/"{MacOS,Resources,Frameworks} "$stage/Relay.iconset"
ditto .build/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$app/Contents/Frameworks/Sparkle.framework"
cp "$bin/Relay" "$app/Contents/MacOS/"
swift Scripts/Icon.swift "$stage/Relay.iconset"
iconutil -c icns "$stage/Relay.iconset" -o "$app/Contents/Resources/Relay.icns"
cp .build/downloads/{macos,linux}-{aarch64,x86_64}.tar.gz "$app/Contents/Resources/"
cp Resources/Zmx-LICENSE.txt LICENSE "$app/Contents/Resources/"
cp .build/SwiftTerm/LICENSE "$app/Contents/Resources/SwiftTerm-LICENSE.txt"
cp .build/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE.txt"
cp "$stage/Info.plist" "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"
dest="$root/dist/Relay Community.app"
if [[ -e "$dest" ]]; then
    [[ "$(plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist")" == org.relayterminal.community ]]
    rm -rf -- "$dest"
fi
mv "$app" "$dest"
echo "$dest"
