#!/bin/sh
# Обновление уже установленного SmartTransit в /opt/smarttransit.
# Сначала собираются образы, затем пересоздаётся API. Короткий обрыв —
# только на замене контейнера backend. Caddy, Postgres и Redis не гасятся.
# Вторая реплика backend-2 этим скриптом не поднимается.
# Если она уже была запущена, после этого скрипта её пересоздают отдельно:
# sh infra/deploy/replica.sh stop && sh infra/deploy/replica.sh start
set -eu
cd /opt/smarttransit
git pull --ff-only
docker compose -f docker-compose.prod.yml build
docker compose -f docker-compose.prod.yml up -d --no-deps --force-recreate backend
docker compose -f docker-compose.prod.yml up -d --no-deps --force-recreate worker

# Печатает ответ и не роняет деплой. Падает только отсутствие /health.
show() {
  name=$1
  url=$2
  if body=$(curl -fsS --max-time 8 "$url" 2>/dev/null); then
    printf '%s\n%s\n' "$name" "$body"
    return 0
  fi
  echo "$name: нет ответа. Деплой из-за этого не отменён." >&2
  return 0
}

i=0
while [ "$i" -lt 20 ]; do
  if curl -fsS --max-time 5 http://127.0.0.1:8096/health >/dev/null; then
    echo "API ответил на /health."
    curl -fsS http://127.0.0.1:8096/health
    echo
    show "фид" "http://127.0.0.1:8096/api/v1/feed/status"
    echo
    show "расписание" "http://127.0.0.1:8096/api/v1/schedule/status"
    echo
    if body=$(curl -fsS --max-time 8 http://127.0.0.1:8096/api/v1/map/status 2>/dev/null); then
      printf '%s\n' "$body"
      printf '%s\n' "$body" | python3 infra/deploy/summarize_map_status.py \
        || echo "карта: ответ есть, кратко его не разобрал. Деплой не отменён." >&2
    else
      echo "карта: /api/v1/map/status не ответил. Деплой не отменён." >&2
    fi
    echo
    exit 0
  fi
  i=$((i + 1))
  sleep 3
done
echo "API не ответил на /health" >&2
exit 1
