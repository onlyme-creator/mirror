#!/usr/bin/env bash
# Downloads the playlist + EPG listed in sources.txt, checks them, and saves
#   playlist.m3u       copy of the source playlist, exactly as published
#   playlist_vlc.m3u   same channels, with stream headers rewritten as #EXTVLCOPT lines
#   epg.xml.gz         the guide, compressed so it stays small
# If anything looks wrong it exits WITHOUT touching your last good copies.
set -euo pipefail
cd "$(dirname "$0")"

PL_URL=$(sed -n 1p sources.txt | tr -d '\r' | xargs)
EPG_URL=$(sed -n 2p sources.txt | tr -d '\r' | xargs)
UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64)"

# ---- Playlist ----
curl -fsSL --retry 3 --max-time 120 -A "$UA" "$PL_URL" -o playlist.tmp
head_pl=$(head -c 300 playlist.tmp || true)
case "$head_pl" in *"#EXTM3U"*) ;; *) echo "ERROR: line 1 of sources.txt did not return an M3U playlist."; exit 1;; esac
[ "$(grep -c '^#EXTINF' playlist.tmp)" -gt 10 ] || { echo "ERROR: playlist has too few channels."; exit 1; }

# ---- Header-converted copy: url|Referer=..&Origin=..&User-Agent=..  ->  #EXTVLCOPT lines ----
python3 - <<'PY'
from urllib.parse import unquote
MAP = {"referer": "http-referrer", "origin": "http-origin", "user-agent": "http-user-agent"}
out = []
for line in open("playlist.tmp", encoding="utf-8", errors="replace").read().splitlines():
    if line.startswith(("http://", "https://")) and "|" in line:
        url, _, hdr = line.partition("|")
        for pair in hdr.split("&"):
            k, _, v = pair.partition("=")
            key = MAP.get(k.strip().lower())
            if key and v:
                out.append(f"#EXTVLCOPT:{key}={unquote(v)}")
        out.append(url)
    else:
        out.append(line)
open("playlist_vlc.tmp", "w", encoding="utf-8", newline="\n").write("\n".join(out) + "\n")
PY

# ---- EPG ----
curl -fsSL --retry 3 --max-time 300 -A "$UA" "$EPG_URL" -o epg.tmp
[ "$(stat -c%s epg.tmp)" -gt 10000 ] || { echo "ERROR: EPG download is too small."; exit 1; }
if [ "$(head -c2 epg.tmp | od -An -tx1 | tr -d ' \n')" = "1f8b" ]; then
  cp epg.tmp epg.new.gz
else
  gzip -9 -c epg.tmp > epg.new.gz
fi
head_epg=$(gzip -dc epg.new.gz | head -c 5000 || true)
case "$head_epg" in *"<tv"*) ;; *) echo "ERROR: line 2 of sources.txt did not return an XMLTV guide."; exit 1;; esac

# ---- All good: replace the live files ----
mv playlist.tmp playlist.m3u
mv playlist_vlc.tmp playlist_vlc.m3u
mv epg.new.gz epg.xml.gz
rm -f epg.tmp
echo "OK: $(grep -c '^#EXTINF' playlist.m3u) channels, $(grep -c '^#EXTVLCOPT' playlist_vlc.m3u) header lines converted"
