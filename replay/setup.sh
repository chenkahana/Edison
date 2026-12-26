# Compiles the tools, grants this disposable runner's test permissions, makes a virtual main display. setup.sh W H HIDPI
set -e; mkdir -p ~/t; cp replay/* ~/t; cd ~/t; sw_vers; sysctl -n machdep.cpu.brand_string hw.memsize; csrutil status || true
clang -fobjc-arc -framework AppKit -framework CoreGraphics vdisp.m -o vdisp; cp vdisp vdmain
for f in drive clip click2 front px late layout paste allow reduce; do swiftc -O $f.swift -o $f; done; : > note.txt
DB="/Library/Application Support/com.apple.TCC/TCC.db"
row(){ sudo sqlite3 "$DB" "insert or replace into access(service,client,client_type,auth_value,auth_reason,auth_version,flags,indirect_object_identifier) values('kTCCService$1','$2',$3,2,4,1,0,'UNUSED')"; }
for s in ScreenCapture Accessibility PostEvent; do row $s com.chenkahana.Edison 0; for b in drive click2 px paste allow; do row $s "$HOME/t/$b" 1; done; done; sudo pkill -x tccd || true
nohup /bin/bash -c "sleep 7200 | exec ./vdmain $1 $2 $3 0 0 below" > vdmain.log 2>&1 &
sleep 12; cat vdmain.log; screencapture -x setup.png
grep -q "px $1 main 1" vdmain.log || { echo "The main display isn't $1 pixels wide, so nothing here would count"; exit 1; }
