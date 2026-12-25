cd ~/t; . ./lib.sh
fresh "$SET" "[t('keep %d'%i) for i in range(5)]; items.insert(2,dict(id=str(uuid.uuid4()).upper(),createdAt=now,isFavorite=False,payload={'futureKind':{'_0':'x'}}))"
sleep 1; echo "$V #163 one unknown entry among 5 good ones: items after launch $(q 'len(its)') of 5; files: $(ls "$D" | tr '\n' ' ')"; hub; screencapture -x p163.png
fresh "$SET" "[t('keep %d'%i) for i in range(5)]"; stop; chmod 000 "$H"; launch; ./clip text "new copy"; sleep 3; chmod 600 "$H" 2>/dev/null; echo "$V #163 unreadable file, then one new copy: items now $(q 'len(its)'); originals still in some file: $(cat "$D"/history* 2>/dev/null | grep -c 'keep 0'); files: $(ls "$D" | tr '\n' ' ')"
