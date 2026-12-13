#!/bin/sh
# Обновление уже установленного SmartTransit в /opt/smarttransit.
# Сначала собираются образы, затем пересоздаётся API. Короткий обрыв —
# только на замене контейнера backend, Caddy и Redis при этом не гасятся.
set -eu
cd /opt/smarttransit
git pull --ff-only
docker compose -f docker-compose.prod.yml build
docker compose -f docker-compose.prod.yml up -d --no-deps --force-recreate backend
docker compose -f docker-compose.prod.yml up -d --no-deps --force-recreate worker
i=0
while [ "$i" -lt 20 ]; do
  if curl -fsS --max-time 5 http://127.0.0.1:8096/health >/dev/null; then
    curl -fsS http://127.0.0.1:8096/health
    echo
    curl -fsS http://127.0.0.1:8096/api/v1/feed/status
    echo
    # Тайлы и OSRM не решают, прошёл ли деплой: API жив и без них.
    curl -fsS --max-time 8 http://127.0.0.1:8096/api/v1/map/status || echo "состояние карты не прочиталось"
    echo
    exit 0
  fi
  i=$((i + 1))
  sleep 3
done
echo "API не ответил на /health" >&2
exit 1
