#!/usr/bin/env bash
# Installs a headless Chromium, its shared libraries, fonts, Playwright, Pillow and gifsicle into $1 without root.
set -uo pipefail  # no -e: a package the system already has may fail to download; the ldd check below decides
T=${1:?usage: setup.sh <tools dir>}
mkdir -p "$T"/debs "$T"/libs "$T"/py
cd "$T"/debs
python3 -m pip install -q --upgrade --target "$T"/py playwright Pillow
PYTHONPATH="$T"/py PLAYWRIGHT_BROWSERS_PATH="$T"/browsers python3 -m playwright install chromium-headless-shell >/dev/null
for p in libglib2.0-0t64 libnspr4 libnss3 libatk1.0-0t64 libatk-bridge2.0-0t64 libdbus-1-3 libx11-6 libxcb1 libxau6 libxdmcp6 libxcomposite1 libxdamage1 libxext6 libxfixes3 libxrandr2 libgbm1 libxkbcommon0 libasound2t64 libcups2t64 libpango-1.0-0 libcairo2 libatspi2.0-0t64 libexpat1 libdrm2 libwayland-server0 libffi8 libpcre2-8-0 libmount1 libselinux1 libblkid1 libavahi-client3 libavahi-common3 libgnutls30t64 libfontconfig1 libfreetype6 libharfbuzz0b libfribidi0 libthai0 libpixman-1-0 libpng16-16t64 libxrender1 libxcb-render0 libxcb-shm0 libbsd0 libmd0 libdatrie1 libgraphite2-3 libbrotli1 libxi6 libxtst6 libgssapi-krb5-2 libkrb5-3 libk5crypto3 libkrb5support0 libkeyutils1 libxres1 fonts-dejavu-core fonts-liberation gifsicle; do
  apt-get download "$p" >/dev/null 2>&1 && continue
  # A stale package index names versions the mirror no longer has; take the newest one in the same pool folder.
  f=$(apt-cache show "$p" 2>/dev/null | sed -n 's/^Filename: //p' | head -1)
  v=$(apt-cache show "$p" 2>/dev/null | sed -n 's/^Version: //p' | head -1); v=${v%%-*}; v=${v#*:}
  for base in http://deb.debian.org/debian http://deb.debian.org/debian-security; do
    d=${f%/*}; d=${d#pool/updates/}; d=${d#pool/}
    for pool in pool pool/updates; do
      n=$(curl -s "$base/$pool/$d/" | grep -o "${p}_${v}-[^\"]*_\(amd64\|all\)\.deb" | sort -uV | tail -1)
      [ -n "$n" ] && curl -s -O "$base/$pool/$d/$n" && break 2
    done
  done
  ls "${p}"_*.deb >/dev/null 2>&1 || echo "not downloaded: $p (fine if the system has it)"
done
for d in *.deb; do dpkg-deb -x "$d" "$T"/libs; done
# The app asks for Segoe UI; Liberation Sans has the same metrics family as the Windows fallbacks.
cat > "$T"/fonts.conf <<E
<?xml version="1.0"?><!DOCTYPE fontconfig SYSTEM "fonts.dtd"><fontconfig>
<dir>$T/libs/usr/share/fonts</dir><dir>/usr/share/fonts</dir><cachedir>$T/fccache</cachedir>
<alias><family>sans-serif</family><prefer><family>Liberation Sans</family><family>DejaVu Sans</family></prefer></alias>
<alias><family>Segoe UI</family><prefer><family>Liberation Sans</family></prefer></alias>
<alias><family>monospace</family><prefer><family>Liberation Mono</family><family>DejaVu Sans Mono</family></prefer></alias>
</fontconfig>
E
H=$(ls "$T"/browsers/chromium_headless_shell-*/*/chrome-headless-shell)
LD_LIBRARY_PATH="$T/libs/usr/lib/x86_64-linux-gnu:$T/libs/lib/x86_64-linux-gnu" ldd "$H" | grep 'not found' && exit 1
echo "tools ready in $T"
