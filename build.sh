#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=13.0
case "${1:-release}" in
  test)
    app="build/ExcalidrawTests.app"
    # Never contact update servers or use distribution identities from tests.
    unset SPARKLE_FEED_URL SPARKLE_PUBLIC_KEY SPARKLE_RELEASES_URL SIGN_IDENTITY NOTARY_PROFILE
    ;;
  release) app="build/Excalidraw.app" ;;
  *) echo 'Usage: bash build.sh [release|test]' >&2; exit 2 ;;
esac
bash Tools/prepare-sparkle.sh
frameworks="build/Sparkle/Sparkle.xcframework/macos-arm64_x86_64"
link=(-F "$frameworks" -framework Sparkle -Xlinker -rpath -Xlinker '@executable_path/../Frameworks')
compile=(-swift-version 5 -module-cache-path build/Modules)
# A fresh staging directory prevents obsolete files and signatures from old builds.
stage=$(mktemp -d build/.stage.XXXXXXXX)
trap 'rm -rf -- "$stage"' EXIT
product="$stage/$(basename "$app")"
contents="$product/Contents"
resources="$contents/Resources"
mkdir -p "$contents/MacOS" "$contents/Frameworks" "$resources" build/Excalidraw.iconset
if [[ -e build/Web || -L build/Web ]]; then mv build/Web "$stage/old-web"; fi
node Tools/bundle.mjs "${1:-release}"
swiftc -module-cache-path build/Modules Tools/Icon.swift -o build/Icon
build/Icon
node Tools/icns.mjs "$resources/Excalidraw.icns"
cp Info.plist "$contents/"
node Tools/configure-updates.mjs "$contents/Info.plist"
cp Guide.txt "$resources/"
cp RELEASE_NOTES.md "$resources/ReleaseNotes.txt"
{ cat build/Notices.txt; printf '\n\nSparkle\n'; cat build/Sparkle/LICENSE; } > "$resources/Notices.txt"
ditto build/Web "$resources/Web"
framework="$contents/Frameworks/Sparkle.framework"
ditto "$frameworks/Sparkle.framework" "$framework"

if [[ "${1:-release}" == test ]]; then
  plutil -replace CFBundleIdentifier -string com.sketchdesk.tests "$contents/Info.plist"
  swiftc "${compile[@]}" "${link[@]}" -target "$(uname -m)-apple-macosx13.0" \
    -D TESTING Sources/*.swift Tests/Smoke.swift Tests/FlowKeyStoreTests.swift Tests/FlowChatTests.swift -o "$contents/MacOS/Excalidraw"
else
  for arch in arm64 x86_64; do
    # New arm-only CLTs lack the x86_64 compatibility archive for parameter packs.
    # This client uses no packs, and all required symbols are checked at link time.
    extra=()
    if [[ "$arch" == x86_64 ]]; then extra=(-runtime-compatibility-version none); fi
    swiftc "${compile[@]}" "${link[@]}" ${extra[@]+"${extra[@]}"} \
      -target "${arch}-apple-macosx13.0" -O -whole-module-optimization Sources/*.swift -o "$stage/Excalidraw-$arch"
  done
  lipo -create "$stage/Excalidraw-arm64" "$stage/Excalidraw-x86_64" -output "$contents/MacOS/Excalidraw"
  archs=$(lipo -archs "$contents/MacOS/Excalidraw")
  [[ " $archs " == *" arm64 "* && " $archs " == *" x86_64 "* ]] || { echo "Missing universal slices" >&2; exit 1; }
fi

# Ad hoc binaries have no Team ID for library validation. Preserve Sparkle's
# upstream signatures in local builds. Developer ID builds sign inside out.
if [[ -n "${SIGN_IDENTITY:-}" && "${SIGN_IDENTITY:-}" != '-' ]]; then
  signing=(--force --sign "$SIGN_IDENTITY" --options runtime --timestamp)
  nested="$framework/Versions/B"
  codesign "${signing[@]}" "$nested/XPCServices/Installer.xpc"
  codesign "${signing[@]}" --preserve-metadata=entitlements "$nested/XPCServices/Downloader.xpc"
  codesign "${signing[@]}" "$nested/Autoupdate"
  codesign "${signing[@]}" "$nested/Updater.app"
  codesign "${signing[@]}" "$framework"
  codesign "${signing[@]}" "$product"
else
  codesign --force --sign - "$product"
fi
codesign --verify --deep --strict --verbose=1 "$product"
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  if [[ -z "${SIGN_IDENTITY:-}" || "${SIGN_IDENTITY:-}" == '-' ]]; then
    echo "NOTARY_PROFILE requires a Developer ID SIGN_IDENTITY." >&2; exit 1
  fi
  ditto -c -k --keepParent --norsrc "$product" "$stage/submission.zip"
  xcrun notarytool submit "$stage/submission.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$product"
  xcrun stapler validate "$product"
  codesign --verify --deep --strict "$product"
fi
if [[ -e "$app" || -L "$app" ]]; then mv "$app" "$stage/previous.app"; fi
mv "$product" "$app"
if [[ "${1:-release}" == release ]]; then
  mkdir "$stage/Release"
  ditto "$app" "$stage/Release/Excalidraw.app"
  cp Guide.txt "$stage/Release/使用说明.txt"
  ditto -c -k --norsrc "$stage/Release" "$stage/Excalidraw-Mac.zip"
  mv "$stage/Excalidraw-Mac.zip" build/Excalidraw-Mac.zip
fi
