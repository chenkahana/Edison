# app.sh VERSION: installs that build. "head" is this branch's build.
cd ~/t; . ./lib.sh; stop; sudo rm -rf "$APP"
if [ "$1" = head ]; then ditto "$HOME/builds/head/Edison - Clipboard Manager.app" "$APP"; else mkdir -p /tmp/m; hdiutil attach -nobrowse -readonly -mountpoint /tmp/m "$HOME/builds/$1.dmg" >/dev/null; ditto "/tmp/m/Edison - Clipboard Manager.app" "$APP"; hdiutil detach /tmp/m >/dev/null; fi
tcc
echo "== $1: $(defaults read "$APP/Contents/Info.plist" CFBundleShortVersionString) build $(defaults read "$APP/Contents/Info.plist" CFBundleVersion) $(codesign -dvvv "$APP" 2>&1 | grep ^CDHash=) | load $(sysctl -n vm.loadavg)"
