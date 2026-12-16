#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=${1:?version}
arch=${2:?architecture}
case "$arch" in
  x64) deb_arch=amd64 ;;
  arm64) deb_arch=arm64 ;;
  *) exit 2 ;;
esac
[[ "$deb_arch" == "$(dpkg --print-architecture)" ]]
bundle="$PWD/build/linux/$arch/release/bundle"
out="$PWD/build/installers"
stem="BaoClient-$version-linux-$deb_arch"
test -x "$bundle/BaoClient"
test -f "$bundle/lib/libbao_iroh.so"
test -f "$bundle/lib/libapp.so"
mkdir -p "$out"
work=$(mktemp -d "$PWD/build/deb.XXXXXXXX")
stage="$work/package"
mkdir -p "$stage"/{DEBIAN,opt/baoclient,usr/bin,usr/share/applications,usr/share/doc/baoclient}
cp -a "$bundle"/. "$stage/opt/baoclient/"
install -m 644 LICENSE "$stage/usr/share/doc/baoclient/copyright"
ln -s /opt/baoclient/BaoClient "$stage/usr/bin/baoclient"
install -Dm644 assets/app_icon.png "$stage/usr/share/icons/hicolor/128x128/apps/baoclient.png"
cat > "$stage/usr/share/applications/dev.baoclient.baoclient.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=BaoClient
Comment=Control a paired BaoCode computer
Exec=/opt/baoclient/BaoClient
Icon=baoclient
Terminal=false
Categories=Development;Utility;
StartupWMClass=dev.baoclient.baoclient
EOF
desktop-file-validate "$stage/usr/share/applications/dev.baoclient.baoclient.desktop"
# Derive runtime requirements from both the executable and the native plugins.
mkdir -p "$work/debian"
cat > "$work/debian/control" <<'EOF'
Source: baoclient
Maintainer: BaoClient contributors <jozhn@users.noreply.github.com>

Package: baoclient
Architecture: any
Description: Desktop controller for BaoCode
EOF
deps=$(cd "$work" && dpkg-shlibdeps --ignore-missing-info -O -lpackage/opt/baoclient/lib package/opt/baoclient/BaoClient package/opt/baoclient/lib/*.so* | sed -n 's/^shlibs:Depends=//p')
test -n "$deps"
cat > "$stage/DEBIAN/control" <<EOF
Package: baoclient
Version: $version
Architecture: $deb_arch
Section: devel
Priority: optional
Maintainer: BaoClient contributors <jozhn@users.noreply.github.com>
Homepage: https://github.com/jozhn/baoclient
Depends: $deps, libegl1, libgles2, libnotify-bin
Recommends: pipewire-bin | pulseaudio-utils | alsa-utils
Description: Desktop controller for BaoCode
 Pair a computer and work with its remote coding sessions.
EOF
chmod 755 "$stage" "$stage/DEBIAN"
dpkg-deb --build --root-owner-group "$stage" "$out/$stem.deb"
dpkg-deb --info "$out/$stem.deb"
dpkg-deb --extract "$out/$stem.deb" "$work/check"
test -x "$work/check/opt/baoclient/BaoClient"
test -f "$work/check/opt/baoclient/lib/libbao_iroh.so"
test "$(dpkg-deb -f "$out/$stem.deb" Version)" = "$version"
test "$(dpkg-deb -f "$out/$stem.deb" Architecture)" = "$deb_arch"
tar -czf "$out/$stem.tar.gz" -C "$bundle" . -C "$PWD" LICENSE
