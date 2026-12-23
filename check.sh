#!/usr/bin/env bash
# Static check of host.ps1's UI <-> PowerShell bridge: JS syntax errors, and
# JS actions or PS Send-ToPage events with no handler on the other side.
set -euo pipefail
cd "$(dirname "$0")"

fail=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

ui_start=$(grep -n '^\$__UiHtml = @' host.ps1 | head -1 | cut -d: -f1)
ui_end=$(grep -n "^'@" host.ps1 | head -1 | cut -d: -f1)
sed -n "$((ui_start+1)),$((ui_end-1))p" host.ps1 > "$tmp/ui.html"

echo "== JS syntax check =="
awk '/<script>/{f=1;next}/<\/script>/{f=0}f' "$tmp/ui.html" > "$tmp/ui.js"
if node --check "$tmp/ui.js"; then
  echo "OK"
else
  echo "FAIL: JS syntax error would silently break the whole bridge"
  fail=1
fi

echo
echo "== JS send() actions vs PS switch (\$msg.action) cases =="
grep -oP "send\('[a-z0-9-]+'" "$tmp/ui.js" | sed -E "s/send\('//;s/'$//" | sort -u > "$tmp/js_sends.txt" || true
awk '/switch \(\$msg\.action\)/,/^  \}\)$/' host.ps1 | grep -oP "^ {12}'[a-z0-9-]+'\s*\{" | sed "s/[' {]//g" | sort > "$tmp/ps_cases.txt" || true
dead_sends=$(comm -23 "$tmp/js_sends.txt" "$tmp/ps_cases.txt")
if [ -n "$dead_sends" ]; then
  echo "FAIL: JS sends these actions but PS has no matching case (button/action does nothing):"
  echo "$dead_sends" | sed 's/^/  - /'
  fail=1
else
  echo "OK (every JS send() has a PS case)"
fi
unused_cases=$(comm -13 "$tmp/js_sends.txt" "$tmp/ps_cases.txt")
if [ -n "$unused_cases" ]; then
  echo "INFO: PS cases never sent by JS (dead code, or a feature not wired up yet):"
  echo "$unused_cases" | sed 's/^/  - /'
fi

echo
echo "== PS Send-ToPage events vs JS 'case' handlers =="
grep -oP "Send-ToPage\s+\\\$\w+\s+'[a-z0-9-]+'" host.ps1 | grep -oP "'[a-z0-9-]+'" | tr -d "'" | sort -u > "$tmp/ps_sends.txt" || true
# An event counts as handled by a switch case or by an awaited waitFor('event').
grep -oP "case '[a-z0-9-]+':|waitFor\('[a-z0-9-]+'" "$tmp/ui.js" | grep -oP "'[a-z0-9-]+'" | tr -d "'" | sort -u > "$tmp/js_handles.txt" || true
dead_events=$(comm -23 "$tmp/ps_sends.txt" "$tmp/js_handles.txt")
if [ -n "$dead_events" ]; then
  echo "INFO: PS sends these events but JS has no handler (UI never updates for them):"
  echo "$dead_events" | sed 's/^/  - /'
fi

echo
echo "== \$('#id') / getElementById() references vs actual element ids =="
grep -oP "getElementById\('[\w-]+'\)|\\\$\('#[\w-]+'\)" "$tmp/ui.js" | grep -oP "[\w-]+(?='\))" | sort -u > "$tmp/js_ids.txt" || true
grep -oP 'id="[\w-]+"' "$tmp/ui.html" | sed -E 's/id="//;s/"//' | sort -u > "$tmp/html_ids.txt" || true
missing_ids=$(comm -23 "$tmp/js_ids.txt" "$tmp/html_ids.txt")
if [ -n "$missing_ids" ]; then
  echo "FAIL: JS references an element id that doesn't exist in the HTML:"
  echo "$missing_ids" | sed 's/^/  - /'
  fail=1
else
  echo "OK (every referenced id exists)"
fi

echo
echo "== host.ps1 brace/paren balance (crude corruption check) =="
if ! python3 - "host.ps1" <<'EOF'
import sys
import re
s = open(sys.argv[1], encoding='utf-8', errors='replace').read()
# The embedded engine is text, not host code, and its strings hold unpaired brackets; the reliability tests parse it.
s = re.sub(r"(?ms)^\$__CoreText = @'\r?\n.*?\r?\n^'@", '', s, count=1)
pairs = {'{': '}', '(': ')', '[': ']'}
ok = True
for o, c in pairs.items():
    diff = s.count(o) - s.count(c)
    print(f"  {o}{c}: {'OK' if diff == 0 else 'MISMATCH diff=' + str(diff)}")
    if diff != 0:
        ok = False
sys.exit(0 if ok else 1)
EOF
then fail=1; fi

echo
echo "== Worker release-check routes =="
if node tests/worker-epm.mjs host.ps1; then :; else fail=1; fi

echo
if [ $fail -eq 0 ]; then
  echo "ALL CHECKS PASSED"
else
  echo "CHECKS FAILED - see FAIL lines above"
fi
exit $fail
