#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=${1:?version}
arch=${2:?architecture}
case "$arch" in
  arm64) cpu=arm64 ;;
  x64) cpu=x86_64 ;;
  *) exit 2 ;;
esac
bundle="$PWD/build/macos/Build/Products/Release/BaoClient.app"
out="$PWD/build/installers"
stem="BaoClient-$version-macos-$arch"
mkdir -p "$out"
stage=$(mktemp -d "$PWD/build/dmg.XXXXXXXX")
app="$stage/BaoClient.app"
ditto "$bundle" "$app"
test -x "$app/Contents/MacOS/BaoClient"
lipo "$app/Contents/MacOS/BaoClient" -verify_arch "$cpu"
test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" = "$version"
# The runner signs for local use only. Preserve the release sandbox entitlements.
if ! codesign --verify --deep --strict "$app" 2>/dev/null; then
  codesign --force --deep --sign - --entitlements macos/Runner/Release.entitlements "$app"
fi
codesign --verify --strict --deep --verbose=2 "$app"
ditto -c -k --sequesterRsrc --keepParent "$app" "$out/$stem.zip"
ln -s /Applications "$stage/Applications"
cp LICENSE "$stage/LICENSE.txt"
hdiutil create -ov -volname BaoClient -srcfolder "$stage" -format UDZO "$out/$stem.dmg"
hdiutil verify "$out/$stem.dmg"
