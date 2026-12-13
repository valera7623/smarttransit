#!/bin/sh
# Память на VPS, где рядом SmartTransit, aegisai и gameforge.
# pause останавливает контейнеры соседей и не удаляет тома.
# Caddy gameforge не трогает: на нём 80 и 443.
# down и down -v здесь нет.
set -eu

state=/var/tmp/smarttransit-neighbors-stopped.txt
need_mb=2048

mem_available_mb() {
  awk '/MemAvailable/ {printf "%d", $2 / 1024}' /proc/meminfo
}

list_neighbors() {
  # Только запущенные. Имена с caddy пропускаем, даже если в них есть gameforge.
  docker ps --format '{{.Names}}' | while IFS= read -r name; do
    case "$name" in
      *caddy*) ;;
      *aegis*|*gameforge*) printf '%s\n' "$name" ;;
    esac
  done
}

cmd_status() {
  echo "Память хоста:"
  free -h
  echo
  avail=$(mem_available_mb)
  echo "MemAvailable: ${avail} МБ. Для сборки карты нужно от ${need_mb} МБ."
  echo
  if ! command -v docker >/dev/null 2>&1; then
    echo "docker не найден." >&2
    exit 1
  fi
  echo "Контейнеры сейчас:"
  docker stats --no-stream --format 'table {{.Name}}\t{{.MemUsage}}\t{{.MemPerc}}\t{{.CPUPerc}}'
}

cmd_check() {
  avail=$(mem_available_mb)
  echo "MemAvailable: ${avail} МБ."
  if [ "$avail" -lt "$need_mb" ]; then
    echo "Мало свободной RAM для сборки карты: нужно от ${need_mb} МБ." >&2
    echo "Соседей можно остановить без томов: sh infra/deploy/neighbors.sh pause" >&2
    echo "Caddy при этом остаётся. docker compose down -v не использовать." >&2
    exit 1
  fi
  echo "Свободной RAM достаточно для тяжёлой сборки."
}

cmd_pause() {
  if ! command -v docker >/dev/null 2>&1; then
    echo "docker не найден." >&2
    exit 1
  fi
  names=$(list_neighbors)
  if [ -z "$names" ]; then
    echo "Запущенных контейнеров aegisai и gameforge, кроме Caddy, нет."
    cmd_status
    exit 0
  fi
  echo "Останавливаю контейнеры. Тома не удаляются, Caddy не трогаю:"
  printf '%s\n' "$names"
  mkdir -p "$(dirname "$state")"
  touch "$state"
  printf '%s\n' "$names" | while IFS= read -r name; do
    [ -n "$name" ] || continue
    if grep -qx "$name" "$state" 2>/dev/null; then
      echo "уже в списке: $name"
    else
      printf '%s\n' "$name" >> "$state"
    fi
    docker stop "$name"
  done
  echo "Остановлено. Вернуть: sh infra/deploy/neighbors.sh resume"
  echo "Список: $state"
  free -h
}

cmd_resume() {
  if [ ! -s "$state" ]; then
    echo "Нечего запускать: $state пуст или его нет."
    echo "Скрипт поднимает только то, что сам остановил."
    exit 0
  fi
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    case "$name" in
      *caddy*)
        echo "пропуск Caddy: $name"
        continue
        ;;
    esac
    if docker container inspect "$name" >/dev/null 2>&1; then
      docker start "$name"
      echo "запущен: $name"
    else
      echo "контейнера уже нет, том скрипт не трогал: $name" >&2
    fi
  done < "$state"
  rm -f "$state"
  echo "Соседи из списка запущены."
  free -h
}

case "${1:-}" in
  status) cmd_status ;;
  check) cmd_check ;;
  pause) cmd_pause ;;
  resume) cmd_resume ;;
  *)
    echo "Использование: sh infra/deploy/neighbors.sh status|check|pause|resume" >&2
    echo "status — free и docker stats. check — хватает ли 2 ГБ перед сборкой карты." >&2
    echo "pause — остановить aegisai и gameforge, кроме Caddy, без удаления томов." >&2
    echo "resume — запустить только то, что остановил pause." >&2
    exit 1
    ;;
esac
