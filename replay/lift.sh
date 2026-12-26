# #172a: where a captured window lifts off. V is built from source: animation visible to screen capture, and its start written to a log.
cd ~/t; . ./lib.sh
./reduce; defaults write com.apple.universalaccess reduceMotion -bool false; sudo defaults write /Users/$USER/Library/Preferences/com.apple.universalaccess reduceMotion -bool false; sudo chown $USER ~/Library/Preferences/com.apple.universalaccess.plist; killall cfprefsd; sleep 2; echo "after turning it off: $(./reduce)"
LOG=~/Library/Containers/$B/Data/tmp/lift.log
for k in 1 2 3 4 5; do fresh; te; ./px place com.apple.TextEdit 60 60 420 260 >/dev/null; mkdir -p "$(dirname $LOG)"; : > $LOG; te; ./drive key 13 cto; sleep 1.5; ./px lift 4 > lift-$V-$k.txt & sleep .5; ./click2 250 200 1 >/dev/null; sleep 5; cp $LOG log-$V-$k.txt
s=$(grep start $LOG | head -1); top=$(echo "$s" | tr -d '(),' | awk '{print $NF-$3-$5}'); v=BAD; [ -z "$s" ] && v="NOT MEASURED"; [ -n "$s" ] && awk "BEGIN{exit !($top>55 && $top<65)}" && v=OK
echo "$V 172a try $k|$v|window top at y 60; animation starts with its top at y ${top:-?} | $s | drawn first: $(grep size lift-$V-$k.txt | awk '$7<1000' | head -1) | images $(q 'len(imgs)')"; done
