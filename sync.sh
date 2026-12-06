#!/usr/bin/env bash
# Auto-update permanent GitHub Pages links after boot/server start.
# Ensures the dashboard tunnel is running, then publishes the current tunnel
# URLs to links.json. Safe to run repeatedly; exits quickly when already current.
set -u

export PATH="/home/peak/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export HOME="${HOME:-/home/peak}"

LOG="$HOME/.config/PocketMC/pages-sync.log"
PUBLISH="$HOME/pocketmc-pages/publish.sh"
DASH_FILE="$HOME/.config/PocketMC/remote-url.txt"
BLUE_FILE="$HOME/.config/PocketMC/bluemap-url.txt"
DASH_LOG="$HOME/.config/PocketMC/remote-tunnel.log"
BLUE_LOG="$HOME/.config/PocketMC/cloudflared.log"
STATE="$HOME/.config/PocketMC/pages-links.state"
DASH_API="http://127.0.0.1:8091"
LOCK="/tmp/pocketmc-pages-sync.lock"

mkdir -p "$(dirname "$LOG")"
exec 9>"$LOCK"
flock -n 9 || exit 0

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*" >> "$LOG"; }
read_url() { [ -r "$1" ] && head -n 1 "$1" | tr -d '[:space:]' || true; }
valid_url() { [[ "${1:-}" =~ ^https://[a-z0-9.-]+\.trycloudflare\.com/?$ ]]; }

dashboard_tunnel_running() {
  pgrep -f "cloudflared tunnel --url http://127.0.0.1:8091" >/dev/null
}

wait_for_dashboard() {
  local tries="${1:-30}"
  for _ in $(seq 1 "$tries"); do
    curl -fsS -m 5 "$DASH_API/" >/dev/null 2>&1 && return 0
    sleep 5
  done
  return 1
}

wait_for_network() {
  for _ in $(seq 1 60); do
    curl -fsS -m 8 https://api.github.com >/dev/null 2>&1 && return 0
    sleep 10
  done
  return 1
}

# Write the most recent tunnel URL from a cloudflared log, but only if the
# tunnel process is running. Avoids reusing a stale URL from an old run.
refresh_url() {
  local logfile="$1" outfile="$2" pattern="$3"
  [ -r "$logfile" ] || return 0
  pgrep -f "$pattern" >/dev/null 2>&1 || return 0
  local url
  url="$(grep -aoE 'https://[a-z0-9.-]+\.trycloudflare\.com' "$logfile" 2>/dev/null | tail -1)"
  [ -n "$url" ] || return 0
  if [ "$(read_url "$outfile")" != "$url" ]; then
    printf '%s\n' "$url" > "$outfile"
    log "updated $(basename "$outfile"): $url"
  fi
}

ensure_dashboard_tunnel() {
  # Wait for the dashboard process to accept requests before starting a tunnel.
  wait_for_dashboard 24 || { log "dashboard not reachable yet"; return 1; }
  dashboard_tunnel_running && return 0

  local offset
  offset="$(stat -c%s "$DASH_LOG" 2>/dev/null || echo 0)"
  log "dashboard tunnel not running; starting cloudflared"
  setsid /home/peak/.local/bin/cloudflared tunnel --url http://127.0.0.1:8091 \
    --logfile "$DASH_LOG" </dev/null >/dev/null 2>&1 &
  disown || true

  # Wait for a new URL to appear after the previous end of the log.
  for _ in $(seq 1 45); do
    sleep 2
    local url
    url="$(tail -c +$((offset + 1)) "$DASH_LOG" 2>/dev/null \
      | grep -aoE 'https://[a-z0-9.-]+\.trycloudflare\.com' | tail -1)"
    if [ -n "$url" ]; then
      printf '%s\n' "$url" > "$DASH_FILE"
      log "dashboard tunnel URL: $url"
      return 0
    fi
  done
  log "dashboard tunnel started but no URL appeared"
  return 1
}

log "pages sync started (pid $$)"

wait_for_network || { log "network/GitHub not reachable; exiting"; exit 1; }

for attempt in $(seq 1 60); do
  if ensure_dashboard_tunnel; then
    refresh_url "$DASH_LOG" "$DASH_FILE" "cloudflared tunnel --url http://127.0.0.1:8091"
    refresh_url "$BLUE_LOG" "$BLUE_FILE" "cloudflared tunnel --url http://127.0.0.1:8100"

    dash="$(read_url "$DASH_FILE")"
    blue="$(read_url "$BLUE_FILE")"

    if valid_url "$dash" && valid_url "$blue"; then
      want="$dash|$blue"
      have="$(cat "$STATE" 2>/dev/null || true)"

      if [ "$want" = "$have" ]; then
        log "links already current"
        exit 0
      fi

      log "publishing (attempt $attempt) dashboard=$dash bluemap=$blue"
      if timeout 120 "$PUBLISH" --force >> "$LOG" 2>&1; then
        printf '%s\n' "$want" > "$STATE"
        log "published successfully"
        exit 0
      fi
      log "publish failed; will retry"
    else
      log "waiting for tunnel URLs (attempt $attempt) dashboard=${dash:-none} bluemap=${blue:-none}"
    fi
  fi
  sleep 10
done

log "gave up after retries"
exit 1
