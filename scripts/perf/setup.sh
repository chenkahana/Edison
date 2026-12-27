#!/bin/bash
# CI only: compiles the tools, gives them and Edison the permissions a person would grant, and adds a Retina-size display.
# It edits the privacy database, so it refuses to run anywhere but on a throwaway runner.
set -euo pipefail
[ -n "${CI:-}" ] || { echo "This is for CI: it changes the Mac's privacy settings."; exit 1; }
here=$(cd "$(dirname "$0")" && pwd); work=$1; mkdir -p "$work"; cd "$work"
clang -fobjc-arc -framework AppKit -framework CoreGraphics "$here/vdisp.m" -o vdisp
swiftc -O "$here/probe.swift" -o probe
database="/Library/Application Support/com.apple.TCC/TCC.db"
allow() { sudo sqlite3 "$database" "insert or replace into access(service,client,client_type,auth_value,auth_reason,auth_version,flags,indirect_object_identifier) values('kTCCService$1','$2',$3,2,4,1,0,'UNUSED')"; }
for service in ScreenCapture Accessibility PostEvent; do
    allow $service com.chenkahana.Edison 0
    allow $service "$work/probe" 1
done
sudo pkill -x tccd || true
nohup /bin/bash -c "sleep 20000 | exec ./vdisp ${DISPLAY_PIXELS:-2880 1800} 1 0 0 below" > vdisp.log 2>&1 &
sleep 12
cat vdisp.log
wide=${DISPLAY_PIXELS:-2880 1800}; wide=${wide% *}
grep -q "px $wide main 1" vdisp.log || { echo "The main display isn't $wide pixels wide"; exit 1; }
