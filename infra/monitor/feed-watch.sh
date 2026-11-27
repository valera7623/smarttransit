#!/bin/sh
# Пишет в syslog, если health или качество фида просели. Не перезапускает сервисы.
set -eu
log() { logger -t smarttransit-feed "$*"; }
health=$(curl -fsS --max-time 8 http://127.0.0.1:8096/health || true)
case "$health" in
  *'"status":"ok"'*|*'"status": "ok"'*) ;;
  *)
    log "health failed: ${health:-no response}"
    exit 0
    ;;
esac
status=$(curl -fsS --max-time 8 http://127.0.0.1:8096/api/v1/feed/status || true)
level=$(printf '%s' "$status" | sed -n 's/.*"level":"\([^"]*\)".*/\1/p')
case "$level" in
  fresh|delayed) log "ok level=$level" ;;
  *) log "degraded level=${level:-unknown} body=$status" ;;
esac
