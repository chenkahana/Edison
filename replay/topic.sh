# Does the Hub lose the first letter typed, or does the typing tool? Real key codes, one key at a time, reading the field after each.
cd ~/t; . ./lib.sh
for k in 1 2 3; do fresh "$SET" "t('zzz'); t('shop')"; te; ./drive key 17; ./drive key 31; sleep .5; hub
./drive key 17; sleep 1; a=$(./drive sel); [ $k = 1 ] && screencapture -x first-$V.png; ./drive key 31; sleep .6; b=$(./drive sel); ./drive key 35; sleep .6; echo "$V hub try $k: after T: $a | after O: $b | after P: $(./drive sel)"
./drive key 53; sleep .5; ./drive key 53; sleep .5; hub; ./drive key 3 c; sleep 1; ./drive key 17; sleep .6; ./drive key 31; sleep .6; echo "$V hub try $k, ⌘F first, then T O: $(./drive sel)"; done
echo "$V control: the same two keys in TextEdit gave: $(osascript -e 'tell application "TextEdit" to get text of document 1' 2>&1 | tr '\n' ' ')"
