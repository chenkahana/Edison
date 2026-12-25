cd ~/t; . ./lib.sh; . ./proof.sh
echo "$V r$R $(p169)"
# a 5K image is still being processed when history is paused, then resumed
for res in no yes; do fresh; n0=$(q 'len(its)'); ./clip tiff 5120 2880 5; for i in $(seq 1); do sleep .7; done; ./drive key 46 cto; [ $res = yes ] && { sleep .3; ./drive key 46 cto; }; sleep 12; n=$(q 'len(imgs)'); f=$(ls "$D/images" | wc -l | tr -d ' '); [ $res = no ] && ./drive key 46 cto; sleep .5; ./clip text after; sleep 2; echo "$V r$R in-flight copy, pause .7s after it, resumed=$res: images recorded $n files left $f; copy after resuming recorded: $(q "'after' in txt")"; done
fresh; ./drive key 46 cto; sleep 1; osascript -e "quit app id \"$B\""; sleep 3; launch; ./clip text "after restart while paused"; sleep 2; echo "$V r$R paused, quit, relaunched: copy recorded = $(q "'after restart while paused' in txt")"
