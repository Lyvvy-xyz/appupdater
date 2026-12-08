#!/usr/bin/env bash
# Records the README GIFs from the real page in host.ps1 driven by stub.js sample data.
# usage: record.sh <tools dir from setup.sh> <out dir> [scene ...]; copy the results into assets/.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
export GIF_TOOLS=${1:?usage: record.sh <tools dir> <out dir> [scene ...]} GIF_OUT=${2:?out dir}; shift 2
mkdir -p "$GIF_OUT"; export GIF_PREVIEW="$GIF_OUT/preview.html"
python3 - "$here" "$GIF_PREVIEW" <<'PY'
import sys
here, out = sys.argv[1:]
s = open(here + '/../../host.ps1', encoding='utf-8-sig').read()
start = "$__UiHtml = @'\n"; i = s.index(start) + len(start); ui = s[i:s.index("\n'@", i)]
head = ui[ui.index('<head>') + 6:ui.index('</head>')].replace('<meta charset="UTF-8">', '')
body = ui[ui.index('<body'):]; body = body[body.index('>') + 1:body.rindex('</body>')]
stub = open(here + '/stub.js', encoding='utf-8').read()
open(out, 'w', encoding='utf-8').write('<meta charset="UTF-8">' + head + '<style>:root{color-scheme:dark}html,body{background:#07070F}</style>\n<script>' + stub + '</script>\n' + body)
PY
export FONTCONFIG_FILE=$GIF_TOOLS/fonts.conf PYTHONPATH=$GIF_TOOLS/py PLAYWRIGHT_BROWSERS_PATH=$GIF_TOOLS/browsers
export LD_LIBRARY_PATH=$GIF_TOOLS/libs/usr/lib/x86_64-linux-gnu:$GIF_TOOLS/libs/lib/x86_64-linux-gnu
python3 "$here/scenes.py" "$@"
