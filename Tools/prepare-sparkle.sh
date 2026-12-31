#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# The binary target and checksum in https://github.com/sparkle-project/Sparkle/blob/2.11.2/Package.swift
version=2.11.2
digest=0510ce38ba0f7404ea1898c90eb6126990f995fca74e6d0e6145651e5896fa68
archive="build/Sparkle-$version.zip"
mkdir -p build
stage=$(mktemp -d build/.sparkle.XXXXXXXX)
trap 'rm -rf -- "$stage"' EXIT
if [[ ! -f "$archive" ]]; then
  curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location \
    --retry 3 --max-time 180 \
    "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-for-Swift-Package-Manager.zip" \
    -o "$stage/release.zip"
  mv "$stage/release.zip" "$archive"
fi
printf '%s  %s\n' "$digest" "$archive" | shasum -a 256 -c -
ditto -x -k "$archive" "$stage/Sparkle"
framework="$stage/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
codesign --verify --deep --strict "$framework"
archs=$(lipo -archs "$framework/Sparkle")
[[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] || { echo "Missing universal slices" >&2; exit 1; }
test -x "$stage/Sparkle/bin/sign_update"
test -x "$stage/Sparkle/bin/generate_appcast"
if [[ -e build/Sparkle || -L build/Sparkle ]]; then
  mv build/Sparkle "$stage/previous"
fi
mv "$stage/Sparkle" build/Sparkle
