#!/bin/bash
# CI only: runs Edison, copies 14 images of about 5K, and prints its memory a minute later (issue #193).
# It takes over the clipboard and Edison's data, so don't run it on your own Mac.
#
#   scripts/ci-memory.sh APP LABEL [LIMIT_MB]    LIMIT_MB fails the run when Edison ends above it
set -euo pipefail
[ -n "${CI:-}" ] || { echo "This is for CI: it replaces Edison's history."; exit 1; }

app=$1 label=$2 limit=${3:-}
name="Edison - Clipboard Manager"
copy=$(mktemp -d)/copy
cat > "$copy.swift" <<'EOF'
import AppKit
let width = 5120 - Int(CommandLine.arguments[1])! * 2, height = 2880
let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
    NSColor.white.setFill(); rect.fill()
    for row in 0..<60 {
        ("Line \(row) of image \(width): the quick brown fox jumps over the lazy dog" as NSString)
            .draw(at: NSPoint(x: 80, y: row * 46), withAttributes: [.font: NSFont.systemFont(ofSize: 34)])
    }
    return true
}
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
NSGraphicsContext.restoreGraphicsState()
NSPasteboard.general.clearContents()
NSPasteboard.general.setData(rep.tiffRepresentation!, forType: .tiff)
EOF
swiftc -O "$copy.swift" -o "$copy"

megabytes() { sudo footprint "$1" 2>/dev/null | sed -nE 's/.*Footprint: ([0-9.]+) ([KMG])B.*/\1 \2/p' | head -1 \
    | awk '{print int($2 == "G" ? $1 * 1024 : $2 == "K" ? $1 / 1024 : $1)}'; }

failed=0
for intelligence in true false; do
    settings=$(printf '{"intelligence":{"isEnabled":%s}}' "$intelligence" | xxd -p | tr -d '\n')
    open -n "$app" --args -edison.firstRun.done YES -edison.settings.v1 "<$settings>"
    sleep 10
    pid=$(pgrep -x "$name") || { echo "::error::$label didn't start"; exit 1; }
    start=$(megabytes "$pid"); helper=no
    for i in $(seq 14); do
        "$copy" "$i"
        for _ in $(seq 6); do sleep 1; pgrep -x VisionService > /dev/null && helper=yes; done
    done
    busy=$(megabytes "$pid")
    sleep 60
    end=$(megabytes "$pid")
    images=$(sudo find "$HOME/Library/Containers/com.chenkahana.Edison/Data/Library/Application Support/Edison/images" \
        -name '*.png' ! -name '*-thumb.png' 2>/dev/null | wc -l | tr -d ' ')
    left=$(pgrep -x VisionService > /dev/null && echo yes || echo no)
    echo "$label, intelligence $intelligence: start $start MB, after 14 images $busy MB, a minute later $end MB" \
        "| images on disk $images | helper ran: $helper, still running: $left" | tee -a "${GITHUB_STEP_SUMMARY:-/dev/null}"
    sudo vmmap --summary "$pid" 2>/dev/null | awk '/^REGION TYPE/,/^TOTAL/' | sort -k4 -rh | head -12 || true
    if [ -n "$limit" ]; then
        [ "$end" -le "$limit" ] || { echo "::error::$end MB is over the limit of $limit MB"; failed=1; }
        [ "$left" = no ] || { echo "::error::The helper didn't quit"; failed=1; }
        [ "$intelligence" = false ] || [ "$helper" = yes ] || { echo "::error::The helper never ran"; failed=1; }
    fi
    kill "$pid"; sleep 3
    sudo rm -rf "$HOME/Library/Containers/com.chenkahana.Edison/Data/Library/Application Support/Edison" || true
done
exit "$failed"
