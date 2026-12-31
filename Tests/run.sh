#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bash build.sh test
if [[ "${1:-run}" == run ]]; then
  node --test Tests/flow.test.mjs
  swiftc -swift-version 5 -module-cache-path build/Modules -target "$(uname -m)-apple-macosx13.0" \
    Sources/FlowModels.swift Sources/FlowService.swift Tests/FlowServiceTests.swift -o build/FlowServiceTests
  build/FlowServiceTests
  build/ExcalidrawTests.app/Contents/MacOS/Excalidraw
  node Tests/check.mjs
  extracted=$(mktemp -d build/.self-share.XXXXXXXX)
  trap 'rm -rf -- "$extracted"' EXIT
  ditto -x -k build/self-share-test.zip "$extracted"
  codesign --verify --deep --strict "$extracted/Excalidraw.app"
  python3 Installer/compare-bundles.py build/ExcalidrawTests.app "$extracted/Excalidraw.app"
fi
