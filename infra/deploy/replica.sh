#!/bin/sh
# Вторая копия API на порту 8097. Postgres, Redis, worker и первую копию не трогает.
# Оба файла compose обязательны: сеть и имя проекта берутся из prod-файла.
set -eu
cd /opt/smarttransit
compose="docker compose -f docker-compose.prod.yml -f docker-compose.replica.yml --profile replica"

case "${1:-}" in
  start)
    # --no-deps: не пересоздавать postgres и redis, они уже работают.
    $compose up -d --no-deps backend-2
    echo "Реплика запущена. Проверка: sh infra/deploy/replica.sh check"
    ;;
  stop)
    $compose stop backend-2
    echo "Реплика остановлена. Трафик на 8096 не менялся."
    ;;
  logs)
    $compose logs --tail=120 backend-2
    ;;
  check)
    body=$(curl -fsS --max-time 8 http://127.0.0.1:8097/health)
    printf '%s\n' "$body"
    printf '%s\n' "$body" | python3 -c '
import json, sys
body = json.load(sys.stdin)
role = body.get("role")
ingest = body.get("ingest")
if role != "api" or ingest is True:
    raise SystemExit("реплика опрашивает фид или роль не api")
print("роль api, опрос фида выключен")
'
    echo "фид"
    curl -fsS --max-time 8 http://127.0.0.1:8097/api/v1/feed/status
    echo
    echo "машины"
    curl -fsS --max-time 8 "http://127.0.0.1:8097/api/v1/vehicles" | python3 -c '
import json, sys
body = json.load(sys.stdin)
rows = body.get("vehicles") or []
print(len(rows), "машин в снимке Redis")
'
    echo "В логе ищем только чтение. Запуск опроса или импорта значит, что роль не та."
    $compose logs --tail=200 backend-2 | python3 -c '
import sys
text = sys.stdin.read()
# Фраза «stay on the worker» сама содержит слова feed poll и schedule import.
needles = (
    "feed poll skipped",
    "spb feed started",
    "ready: live feed",
    "schedule import started",
    "schedule import skipped",
    "schedule import failed",
)
bad = [
    line for line in text.splitlines()
    if "stay on the worker" not in line and any(needle in line for needle in needles)
]
if bad:
    print("\n".join(bad))
    raise SystemExit("реплика пишет фид или расписание")
if "reads Redis only" in text or "ingest=False" in text:
    print("лог: реплика читает Redis, опрос не стартовал")
else:
    print("лог ещё без строки о роли. Подождите старт и повторите check.")
'
    echo "WebSocket: ws://127.0.0.1:8097/ws/vehicles — первое сообщение это снимок из Redis."
    echo "Сравнить с первой копией: curl -fsS http://127.0.0.1:8096/api/v1/feed/status"
    ;;
  *)
    echo "Использование: sh infra/deploy/replica.sh start|stop|logs|check" >&2
    exit 1
    ;;
esac
