# 5120x2880 at 1x. A: automatic capture (#175). B: edited Copy (#199). C: edited Copy, then paste at once. D: edited Save (#199)
cd ~/t; . ./lib.sh; . ./proof.sh
img(){ [ "$(q "len(imgs)>$1")" = True ] && echo "$D/images/$(q "imgs[$1]['imagePath']")"; }
note(){ ./drive key 1 cto; sleep 2.5; ./drive key 3; sleep 6; ./drive key 17; sleep .3; ./click2 2540 1010 1 >/dev/null; sleep .6; ./drive type NOTE; sleep .4; ./drive key 36; sleep .8; }
sha(){ shasum "$(img 0)" 2>/dev/null | cut -c1-6; }
./px move 1500 900; fresh; echo "$V r$R idle ms: $(./px lag 5)"
for k in 1 2; do ./drive key 1 cto; sleep 2.5; [ $R$k = 11 ] && screencapture -x $V-select.png; ./px lag 7 > lag.txt & L=$!; sleep .4; ./drive key 3; wait $L; echo "$V r$R A auto-capture freeze ms: $(cat lag.txt) | images $(q 'len(imgs)') $(./px size "$(img 0)")"; sleep 1; done
for k in 1 2; do fresh "$ED"; note; [ $R$k = 11 ] && screencapture -x $V-edited.png; b=$(sha); ./px lag 8 > lag.txt & L=$!; sleep 1; ./drive key 8 c; wait $L; rm -f pb.png; ./px dump pb.png >/dev/null; echo "$V r$R B edited copy freeze ms: $(cat lag.txt) | history $b->$(sha) | clipboard $(./px size pb.png)"; done
fresh "$ED"; note; ./px dump before.png >/dev/null; b=$(sha); rm -f pb.png; p=$(./paste pb.png); sleep 5; echo "$V r$R C edited copy + immediate paste: $p | $(./px size pb.png) | changed from unedited: $(./px diff before.png pb.png .3 .2 .4 .4) | history $b->$(sha)"; [ $R = 1 ] && cp pb.png $V-pasted.png
for k in 1 2; do rm -f ~/Documents/*.png ~/Desktop/*.png ~/Downloads/*.png; fresh "$ED"; note; b=$(sha); ./px lag 14 > lag.txt & L=$!; sleep 1; ./drive key 1 c; sleep 5; [ $R$k = 11 ] && screencapture -x $V-save.png; ./drive key 36; wait $L; f=$(find ~/Documents ~/Desktop ~/Downloads -maxdepth 1 -name '*.png' | head -1); echo "$V r$R D edited save freeze ms: $(cat lag.txt) | history $b->$(sha) | file $([ -n "$f" ] && ./px size "$f" || echo none)"; done
