#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/build/Excalidraw.app"
codesign --verify --deep --strict "$app"
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Unexpected app version" >&2; exit 1; }
export DMG_STAGE
DMG_STAGE=$(mktemp -d "$PWD/build/.dmg.XXXXXXXX")
image="$DMG_STAGE/Excalidraw-$version.dmg"
mount="$DMG_STAGE/check"
mkdir "$mount"
cleanup() {
  if [[ -d "$mount/Excalidraw.app" ]] || mount | grep -Fq " on $mount ("; then
    hdiutil detach "$mount" || return
  fi
  rm -rf -- "$DMG_STAGE"
}
trap cleanup EXIT
mkdir -p build/dmg-wheels
if [[ ! -f build/dmg-wheels/dmgbuild-1.6.5-py3-none-any.whl || ! -f build/dmg-wheels/ds_store-1.3.1-py3-none-any.whl || ! -f build/dmg-wheels/mac_alias-2.2.2-py3-none-any.whl ]]; then
  python3 -m pip download --no-cache-dir --disable-pip-version-check --only-binary=:all: --require-hashes \
    --dest build/dmg-wheels -r Installer/requirements.txt
fi
python3 -m pip install --no-index --disable-pip-version-check --only-binary=:all: --require-hashes \
  --find-links build/dmg-wheels --target "$DMG_STAGE/python" -r Installer/requirements.txt
export PYTHONPATH="$DMG_STAGE/python"
swiftc -module-cache-path build/Modules Installer/Background.swift -o "$DMG_STAGE/Background"
"$DMG_STAGE/Background" "$version" "$DMG_STAGE"
python3 -m dmgbuild -s Installer/layout.py "Excalidraw $version" "$image"
if [[ -n "${SIGN_IDENTITY:-}" && "${SIGN_IDENTITY:-}" != '-' ]]; then
  codesign --sign "$SIGN_IDENTITY" --timestamp "$image"
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    xcrun notarytool submit "$image" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$image"
    xcrun stapler validate "$image"
  fi
  codesign --verify --strict "$image"
fi
hdiutil verify -quiet "$image"
hdiutil attach -readonly -nobrowse -mountpoint "$mount" -quiet "$image"
test "$(readlink "$mount/Applications")" = /Applications
codesign --verify --deep --strict "$mount/Excalidraw.app"
python3 Installer/compare-bundles.py "$app" "$mount/Excalidraw.app"
cmp "$app/Contents/Resources/Excalidraw.icns" "$mount/.VolumeIcon.icns"
python3 Installer/verify.py "$mount"
hdiutil detach "$mount"
mv "$image" "build/Excalidraw-$version.dmg"
shasum -a 256 "build/Excalidraw-$version.dmg"
