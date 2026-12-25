# #187: compares each corrected sentence with the code it describes. check.sh LABEL ROOT
cd "$2"; bad=0; L=$1; t(){ if eval "$2"; then echo "$L | OK | $1"; else echo "$L | WRONG | $1"; bad=1; fi; }
sec(){ awk -v s="## $1" '$0==s{f=1;next} /^## /{f=0} f' docs/privacy.md; }
t "privacy: no sale or sharing is under 'What Edison does not do'" 'sec "What Edison does not do" | grep -q "No sale or sharing" && ! sec Updates | grep -q "No sale or sharing"'
t "bug form: no longer names the removed Settings pages" '! grep -qE "Settings › (About|Permissions & Support)" .github/ISSUE_TEMPLATE/bug_report.yml'
t "bug form: points to Export Diagnostics on the General page" 'grep -q "Settings › General › Export Diagnostics" .github/ISSUE_TEMPLATE/bug_report.yml && grep -rq "Export Diagnostics" Edison'
t "release guide: user-selected files are read-write, as the build settings have it" 'grep -q "read-write user-selected files" docs/release.md && grep -q "ENABLE_USER_SELECTED_FILES = readwrite" Edison.xcodeproj/project.pbxproj'
exit $bad
