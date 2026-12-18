#!/usr/bin/env bash
# Build FathiShadowFlip.ex5 for a git tag (or the working tree) into dist/<tag>/.
# Usage: tools/build_release.sh v1.06     (or: tools/build_release.sh  -> working tree)
# Needs MetaTrader 5 installed at $MT5_DIR (default C:\Program Files\MetaTrader 5).
set -euo pipefail
TAG="${1:-}"
MT5_DIR="${MT5_DIR:-/c/Program Files/MetaTrader 5}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/dist/${TAG:-working}"
mkdir -p "$OUT"
SRC="$MT5_DIR/MQL5/Experts/FathiShadowFlip_build.mq5"
if [ -n "$TAG" ]; then git -C "$ROOT" show "$TAG:FathiShadowFlip.mq5" > "$SRC"; else cp "$ROOT/FathiShadowFlip.mq5" "$SRC"; fi
WIN_SRC="$(cygpath -w "$SRC")"; WIN_LOG="$(cygpath -w "$OUT/compile.log")"
powershell.exe -NoProfile -Command "Start-Process -FilePath '$(cygpath -w "$MT5_DIR/MetaEditor64.exe")' -ArgumentList '/compile:\"$WIN_SRC\"','/log:\"$WIN_LOG\"' -Wait"
RESULT="$(iconv -f UTF-16 -t UTF-8 "$OUT/compile.log" | grep Result || true)"
echo "${TAG:-working}: $RESULT"
echo "$RESULT" | grep -q "^Result: 0 errors" || { echo "compile failed"; exit 1; }
mv "${SRC%.mq5}.ex5" "$OUT/FathiShadowFlip.ex5"
cp "$SRC" "$OUT/FathiShadowFlip.mq5"; rm -f "$SRC" "$OUT/compile.log"
