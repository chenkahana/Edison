# #193: two full-screen captures, twelve copied images of about 5K, then one idle minute. AN=on|off
cd ~/t; . ./lib.sh
mb(){ sudo footprint "$1" 2>/dev/null | sed -nE 's/.*Footprint: ([0-9.]+) ([KMG])B.*/\1 \2B/p' | head -1; }
m(){ h=$(pgrep -x VisionService); echo "$V r$R recognition=$AN $1: $(mb $(pid)) | images $(q 'len(imgs)') | recognised $(q "sum((i.get('intelligence') or {}).get('visionPass') is not None for i in its)") | helper $([ -n "$h" ] && mb $h || echo none)"; }
fresh '{"intelligence":{"isEnabled":'$([ $AN = on ] && echo true || echo false)'}}'; m "start"
for i in 1 2; do ./drive key 1 cto; sleep 2; ./drive key 3; sleep 7; done; sleep 5; m "2 captures"
for i in $(seq 12); do ./clip imgs 1 $((5120-i*2)) 2880; sleep 8; done; m "+ 12 images"; sleep 60; m "one idle minute"
sudo vmmap --summary $(pid) > vmmap-$V-$AN-$R.txt 2>&1
