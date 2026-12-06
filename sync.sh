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
DASH_RESTART="$HOME/.config/PocketMC/pages-restart-dash.state"
BLUE_RESTART="$HOME/.config/PocketMC/pages-restart-blue.state"
DASH_API="http://127.0.0.1:8091"
LOCK="/tmp/pocketmc-pages-sync.lock"

mkdir -p "$(dirname "$LOG")"
exec 9>"$LOCK"
flock -n 9 || exit 0

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*" >> "$LOG"; }
read_url() { [ -r "$1" ] && head -n 1 "$1" | tr -d '[:space:]' || true; }
valid_url() { [[ "${1:-}" =~ ^https://[a-z0-9.-]+\.trycloudflare\.com/?$ ]]; }

TUNNEL_LOCKDIR="/tmp/pocketmc-tunnel.lockdir"
tunnel_lock_acquire() {
  local old
  for _ in 1 2 3; do
    if mkdir "$TUNNEL_LOCKDIR" 2>/dev/null; then
      echo $$ > "$TUNNEL_LOCKDIR/pid"
      return 0
    fi
    old="$(cat "$TUNNEL_LOCKDIR/pid" 2>/dev/null || true)"
    if [ -n "$old" ] && kill -0 "$old" 2>/dev/null; then
      return 1
    fi
    rm -rf "$TUNNEL_LOCKDIR" 2>/dev/null
    sleep 1
  done
  return 1
}

tunnel_lock_release() { rm -rf "$TUNNEL_LOCKDIR" 2>/dev/null || true; }

dashboard_tunnel_running() {
  pgrep -f "cloudflared tunnel --url http://127.0.0.1:8091" >/dev/null
}

local_ok() {
  local code
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 8 "$1" 2>/dev/null || echo 000)"
  [[ "$code" =~ ^[234] ]]
}

public_ok() {
  local url="$1" code
  [ -n "$url" ] || return 1
  code="$(curl -s -o /dev/null -w '%{http_code}' -m 20 "$url/" 2>/dev/null || echo 000)"
  [[ "$code" =~ ^[234] ]]
}

restart_allowed() {
  local marker="$1" now last
  now="$(date +%s)"
  last="$(cat "$marker" 2>/dev/null || echo 0)"
  [ $(( now - last )) -ge 1800 ]
}

restart_tunnel() {
  local port="$1" logfile="$2" urlfile="$3" pattern offset url
  pattern="cloudflared tunnel --url http://127.0.0.1:$port"
  log "restarting unhealthy tunnel on port $port"
  if ! tunnel_lock_acquire; then
    log "another tunnel is starting; will retry"
    return 1
  fi
  pkill -f "$pattern" 2>/dev/null || true
  sleep 1

  offset="$(stat -c%s "$logfile" 2>/dev/null || echo 0)"
  setsid /home/peak/.local/bin/cloudflared tunnel --url "http://127.0.0.1:$port" \
    --logfile "$logfile" </dev/null >/dev/null 2>&1 9>&- &
  disown || true
  tunnel_lock_release

  for _ in $(seq 1 45); do
    sleep 2
    url="$(tail -c +$((offset + 1)) "$logfile" 2>/dev/null \
      | grep -aoE 'https://[a-z0-9.-]+\.trycloudflare\.com' | tail -1)"
    if [ -n "$url" ]; then
      log "new tunnel URL on port $port: $url"
      local reachable=0
      for _ in $(seq 1 60); do
        if public_ok "$url"; then
          reachable=1
          break
        fi
        sleep 2
      done
      printf '%s\n' "$url" > "$urlfile"
      if [ "$reachable" = 1 ]; then
        log "new tunnel on port $port is publicly reachable"
      else
        log "new tunnel URL not reachable yet; publishing anyway"
      fi
      return 0
    fi
  done
  log "tunnel on port $port started but no URL appeared"
  return 1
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

  if ! tunnel_lock_acquire; then
    log "another tunnel is starting; waiting"
    return 1
  fi
  # Re-check after taking the lock; the watchdog may have started it.
  if dashboard_tunnel_running; then
    tunnel_lock_release
    return 0
  fi

  local offset
  offset="$(stat -c%s "$DASH_LOG" 2>/dev/null || echo 0)"
  log "dashboard tunnel not running; starting cloudflared"
  setsid /home/peak/.local/bin/cloudflared tunnel --url http://127.0.0.1:8091 \
    --logfile "$DASH_LOG" </dev/null >/dev/null 2>&1 9>&- &
  disown || true
  tunnel_lock_release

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
      # A running cloudflared process can still be a dead tunnel (for example
      # "Tunnel not found" after a quick-tunnel expires). Verify the public URL
      # and restart that tunnel if needed.
      if ! public_ok "$dash"; then
        sleep 5
        if ! public_ok "$dash"; then
          if restart_allowed "$DASH_RESTART"; then
            if restart_tunnel 8091 "$DASH_LOG" "$DASH_FILE"; then
              date +%s > "$DASH_RESTART"
              dash="$(read_url "$DASH_FILE")"
            else
              log "dashboard tunnel restart failed; will retry"
              sleep 10
              continue
            fi
          else
            log "dashboard tunnel unhealthy but restart cooldown is active"
            exit 1
          fi
        fi
      fi

      if ! public_ok "$blue"; then
        sleep 5
        if ! public_ok "$blue"; then
          if ! local_ok "http://127.0.0.1:8100/"; then
            log "BlueMap local server is down; waiting before touching its tunnel"
            sleep 10
            continue
          fi
          if restart_allowed "$BLUE_RESTART"; then
            if restart_tunnel 8100 "$BLUE_LOG" "$BLUE_FILE"; then
              date +%s > "$BLUE_RESTART"
              blue="$(read_url "$BLUE_FILE")"
            else
              log "BlueMap tunnel restart failed; will retry"
              sleep 10
              continue
            fi
          else
            log "BlueMap tunnel unhealthy but restart cooldown is active"
            exit 1
          fi
        fi
      fi

      if ! valid_url "$dash" || ! valid_url "$blue"; then
        log "tunnel URLs invalid after restart; retrying"
        sleep 10
        continue
      fi

      want="$dash|$blue"
      have="$(cat "$STATE" 2>/dev/null || true)"

      if [ "$want" = "$have" ]; then
        log "links already current"
        exit 0
      fi

      log "publishing (attempt $attempt) dashboard=$dash bluemap=$blue"
      if timeout 120 "$PUBLISH" --force >> "$LOG" 2>&1 9>&-; then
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
