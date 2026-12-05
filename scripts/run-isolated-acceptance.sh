#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Never run the unfiltered suite here. Tests written for other environments may use the general pasteboard.
# Match Foundation's temporaryDirectory (normally TMPDIR), even when called from a different shell.
tmp="$(/usr/bin/getconf DARWIN_USER_TEMP_DIR)"
root="$(mktemp -d "${tmp%/}/Edison-IsolatedQA.XXXXXX")"
trap 'rm -rf -- "$root"' EXIT
export TMPDIR="$tmp"
export EDISON_QA_DATA_CONTAINER="$root"
case "${1:-}" in
  --foreground)
    # Opt-in only: momentarily activates disposable AppKit windows. No real capture or global input.
    build="$(mktemp -d "${tmp%/}/Edison-ForegroundQA.XXXXXX")"
    trap 'rm -rf -- "$root" "$build"' EXIT
    xcrun swiftc scripts/isolated-qa/ForegroundHelper.swift -o "$build/ForegroundHelper"
    swift build -Xswiftc -DEDISON_QA_ISOLATION
    product="$(swift build -Xswiftc -DEDISON_QA_ISOLATION --show-bin-path)/Edison"
    app="$build/IsolatedEdison.app"
    mkdir -p "$app/Contents/MacOS"
    cp "$product" "$app/Contents/MacOS/IsolatedEdison"
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.chenkahana.Edison.IsolatedQA.$(uuidgen)</string>
<key>CFBundleExecutable</key><string>IsolatedEdison</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleName</key><string>Edison temporary QA</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
    codesign --force --sign - "$app"
    open -g -W -n -a "$app" --env "EDISON_QA_DATA_CONTAINER=$root" \
      --env "EDISON_QA_FOREGROUND_HELPER=$build/ForegroundHelper" \
      --stdout "$build/stdout.log" --stderr "$build/stderr.log"
    cat "$build/stdout.log" "$build/stderr.log"
    grep -q 'EDI47 foreground COMPLETE' "$build/stdout.log"
    exit
    ;;
  '') filter='IsolatedAcceptanceTests/testEDI46|IsolatedAcceptanceTests/testEDI47OverlayFirstKeyRoutes' ;;
  *) echo "Usage: $0 [--foreground]" >&2; exit 2 ;;
esac
swift test -Xswiftc -DEDISON_QA_ISOLATION --filter "$filter"
