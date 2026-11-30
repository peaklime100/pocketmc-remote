#!/usr/bin/env bash
# Refresh links.json from the current local tunnel URLs and push it to GitHub Pages.
set -euo pipefail
cd "$(dirname "$0")"

exec 9>/tmp/pocketmc-pages.lock
flock -n 9 || exit 0

DASH_FILE="${DASH_FILE:-$HOME/.config/PocketMC/remote-url.txt}"
BLUE_FILE="${BLUE_FILE:-$HOME/.config/PocketMC/bluemap-url.txt}"

read_url() {
  local f="$1"
  [[ -r "$f" ]] || { printf ''; return; }
  head -n 1 "$f" | tr -d '[:space:]'
}

DASH="$(read_url "$DASH_FILE")"
BLUE="$(read_url "$BLUE_FILE")"
UPDATED="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

RESULT="$(python3 - "$DASH" "$BLUE" "$UPDATED" <<'PY'
import json
import os
import re
import sys

def clean(value):
    value = (value or "").strip()
    return value if re.match(r"^https://[A-Za-z0-9._~:/?#\[\]@!$&'()*+,;=%-]+$", value) else ""

dashboard, bluemap, updated = sys.argv[1:4]
new = {
    "updated": updated,
    "dashboard": clean(dashboard),
    "bluemap": clean(bluemap),
}
try:
    with open("links.json") as f:
        old = json.load(f)
except Exception:
    old = {}
if old.get("dashboard") == new["dashboard"] and old.get("bluemap") == new["bluemap"]:
    print("unchanged")
    raise SystemExit(0)
tmp = "links.json.tmp"
with open(tmp, "w") as f:
    json.dump(new, f, indent=2)
    f.write("\n")
os.replace(tmp, "links.json")
print("changed")
PY
)"

if [[ "$RESULT" != "changed" ]]; then
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) no change"
  exit 0
fi

git config user.name >/dev/null 2>&1 || git config user.name "PocketMC Remote"
git config user.email >/dev/null 2>&1 || git config user.email "pocketmc-remote@users.noreply.github.com"
git add links.json
git commit -m "Update public links"
git push origin HEAD
echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) published dashboard=${DASH:-none} bluemap=${BLUE:-none}"
