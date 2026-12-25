cd ~/t; APP="/Applications/Edison - Clipboard Manager.app"; B=com.chenkahana.Edison
D=~/Library/Containers/$B/Data/Library/Application\ Support/Edison; H="$D/history.json"
T="/Library/Application Support/com.apple.TCC/TCC.db"
tcc(){ sudo -n sqlite3 "$T" "update access set csreq=NULL,auth_value=2 where client='$B'"; sudo -n pkill -x tccd; sleep .5; }
pid(){ pgrep -x "Edison - Clipboard Manager"; }
hexd(){ printf '%s' "$1" | xxd -p | tr -d '\n'; }
SET='{"intelligence":{"isEnabled":false}}'
KEYS='{"map":["openHub",{"keyCode":9,"modifiers":6400},"captureScreenshot",{"keyCode":1,"modifiers":6400},"pasteAsPlainText",{"keyCode":35,"modifiers":6400},"captureWindow",{"keyCode":13,"modifiers":6400},"captureFullScreen",{"keyCode":5,"modifiers":6400},"capturePreviousArea",{"keyCode":15,"modifiers":6400},"editLastScreenshot",{"keyCode":14,"modifiers":6400},"toggleHistoryPause",{"keyCode":46,"modifiers":6400}]}'
stop(){ for i in 1 2 3; do ./drive key 53; done >/dev/null 2>&1; pkill -9 -x "Edison - Clipboard Manager"; sleep 1; }
conf(){ defaults write $B edison.settings.v1 -data $(hexd "$1"); }
launch(){ open "$APP"; for i in $(seq 40); do [ -n "$(pid)" ] && break; sleep .25; done; sleep 4; }
# fresh [settings] [python building items/collections]
fresh(){ stop; rm -rf "$D"; mkdir -p "$D/images"; defaults delete $B 2>/dev/null; defaults write $B edison.firstRun.done -bool true; defaults write $B SUEnableAutomaticChecks -bool NO; defaults write $B edison.shortcuts.v2 -data $(hexd "$KEYS"); conf "${1:-$SET}"
 [ -n "$2" ] && python3 - "$H" "$2" <<'P'
import json,sys,uuid,time
now=time.time()-978307200; items=[]; collections=[]
def t(s,age=0,**k):
    i=dict(id=str(uuid.uuid4()).upper(),createdAt=now-age-len(items),isFavorite=False,payload={"text":{"_0":s}}); i.update(k); items.append(i); return i
def col(n,*i): collections.append(dict(id=str(uuid.uuid4()).upper(),name=n,itemIDs=[x['id'] for x in i],createdAt=now))
exec(sys.argv[2]); json.dump(dict(items=items,collections=collections),open(sys.argv[1],'w'))
P
 launch; }
# q <python expr over its, cs, txt, imgs>
q(){ python3 - "$H" "$1" <<'P'
import json,sys
try: d=json.load(open(sys.argv[1]))
except Exception: d=dict(items=[],collections=[])
its=d['items']; cs=d['collections']; txt=[i['payload']['text']['_0'] for i in its if 'text' in i['payload']]; imgs=[i['payload']['image'].get('_0',i['payload']['image']) for i in its if 'image' in i['payload']]; files=[i for i in its if 'fileURL' in i['payload']]
print(eval(sys.argv[2]))
P
}
img(){ echo "$D/images/$(q "imgs[$1]['imagePath']")"; }
hub(){ ./drive key 9 cto; sleep 1.5; }
te(){ open -a TextEdit ~/t/note.txt; sleep 1.2; }
wins(){ ./drive wins | grep -A6 '^win' | tr -d '\n' | sed 's/win /\nwin /g' | tr -s ' '; }
big(){ wins | grep -c "Height = $2; Width = $1;"; }
r(){ v=BAD; [ "$2" "$3" "$4" ] && v=OK; echo "$1|$v|$5"; }

vd(){ nohup /bin/bash -c "sleep 900 | exec ./vdisp $*" > vd.log 2>&1 & }
vx(){ { pkill -x vdisp; pkill -f "sleep 900"; sleep 3; } 2>/dev/null; }
