#!/usr/bin/env bash
# Regenerates app/assets/fonts from upstream releases.
#
# Requires: curl, unzip, uv (https://docs.astral.sh/uv/).
# The subset step only keeps GB2312 + ASCII + common punctuation; anything else
# falls back to the system CJK font at runtime.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
dest="$root/app/assets/fonts"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$dest"

echo "→ Inter (static weights)"
curl -fsSL -o "$tmp/inter.zip" \
  "https://github.com/rsms/inter/releases/download/v4.1/Inter-4.1.zip"
unzip -o -q "$tmp/inter.zip" \
  'extras/ttf/Inter-Regular.ttf' \
  'extras/ttf/Inter-Medium.ttf' \
  'extras/ttf/Inter-SemiBold.ttf' \
  'extras/ttf/Inter-Bold.ttf' \
  'LICENSE.txt' -d "$tmp"
cp "$tmp/extras/ttf/Inter-Regular.ttf" \
   "$tmp/extras/ttf/Inter-Medium.ttf" \
   "$tmp/extras/ttf/Inter-SemiBold.ttf" \
   "$tmp/extras/ttf/Inter-Bold.ttf" \
   "$dest/"
cp "$tmp/LICENSE.txt" "$dest/Inter-OFL.txt"

echo "→ Noto Sans SC (variable, subset)"
curl -fsSL -o "$tmp/NotoSansSC.ttf" \
  "https://raw.githubusercontent.com/google/fonts/main/ofl/notosanssc/NotoSansSC%5Bwght%5D.ttf"
curl -fsSL -o "$dest/NotoSansSC-OFL.txt" \
  "https://raw.githubusercontent.com/google/fonts/main/ofl/notosanssc/OFL.txt"
uv run --quiet --with fonttools python "$root/tool/subset_cjk.py" \
  "$tmp/NotoSansSC.ttf" "$dest"

echo "→ Twemoji Mozilla (color emoji, COLRv0)"
curl -fsSL -o "$dest/Twemoji.Mozilla.ttf" \
  "https://github.com/mozilla/twemoji-colr/releases/download/v0.7.0/Twemoji.Mozilla.ttf"
curl -fsSL -o "$dest/Twemoji-LICENSE.txt" \
  "https://raw.githubusercontent.com/mozilla/twemoji-colr/master/LICENSE.md"

echo "→ done"
ls -lh "$dest"
