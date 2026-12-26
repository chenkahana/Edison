# #177: why the hyphenated topic row read BAD. Same search typed at the old pace and slowly, a topic without a hyphen, and the Topics menu itself.
cd ~/t; . ./lib.sh
IT="t('zzz'); t('shop',intelligence={'topics':['e-commerce']}); t('present',intelligence={'topics':['gifts']})"
begin(){ fresh "$SET" "$IT"; te; ./clip text zzz; sleep 1.2; hub; }
end(){ f=$(./drive focus); screencapture -x topic-$V-$1.png; ./drive key 36; sleep 1.5; g=$(./px str); v=BAD; [ "$g" = "$2" ] && v=OK; echo "$V 177 $1|$v|pasted: $g (expected $2) | topics on disk: $(q "[(i.get('intelligence') or {}).get('topics') for i in its]") | search field: $f"; }
begin; end nosearch zzz
for k in 1 2 3; do begin; ./drive type topic:e-commerce; sleep 1.2; end hyphen-typed-$k shop; done
begin; ./drive type topic:e-commerce; sleep 6; end hyphen-typed-wait6 shop
begin; for c in t o p i c : e - c o m m e r c e; do ./drive type "$c"; sleep .15; done; sleep 2; end hyphen-typed-slowly shop
begin; ./drive type topic:gifts; sleep 1.2; end plain-topic present
begin; ./drive type shop; sleep 1.2; end word shop
for k in 1 2 3; do begin; ./drive click '*' Topics; sleep 1.2; [ $k = 1 ] && screencapture -x topic-$V-menu-open.png; ./drive key 125; sleep .3; ./drive key 36; sleep 1.5; end menu-$k shop; done
