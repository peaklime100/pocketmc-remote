#!/usr/bin/env bash
# Refresh links.json from the current local tunnel URLs and push it to GitHub Pages.
set -euo pipefail
cd "$(dirname "$0")"

exec 9>/tmp/pocketmc-pages.lock
flock -n 9 || exit 0

DASH_FILE="${DASH_FILE:-$HOME/.config/PocketMC/remote-url.txt}"
BLUE_FILE="${BLUE_FILE:-$HOME/.config/PocketMC/bluemap-url.txt}"
LOG="${PAGES_LOG:-$HOME/.config/PocketMC/pages-publish.log}"

read_url() {
  local f="$1"
  [[ -r "$f" ]] || { printf ''; return; }
  head -n 1 "$f" | tr -d '[:space:]'
}

DASH="$(read_url "$DASH_FILE")"
BLUE="$(read_url "$BLUE_FILE")"
UPDATED="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

python3 - "$DASH" "$BLUE" "$UPDATED" > links.json.tmp <<'PY'
import json
import re
import sys

def clean(value):
    value = (value or "").strip()
    return value if re.match(r"^https://[A-Za-z0-9._~:/?#\[\]@!$&'()*+,;=%-]+$", value) else ""

dashboard, bluemap, updated = sys.argv[1:4]
json.dump({
    "updated": updated,
    "dashboard": clean(dashboard),
    "bluemap": clean(bluemap),
}, sys.stdout, indent=2)
sys.stdout.write("\n")
PY
mv links.json.tmp links.json

if git diff --quiet -- links.json; then
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) no change"
  exit 0
fi

git add links.json
git commit -m "Update public links"
git push origin HEAD
echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) published dashboard=${DASH:-none} bluemap=${BLUE:-none}"
