# Общие константы сборки карты Петербурга. Скрипты подключают этот файл.
# Всемирный дамп не качаем: только северо-запад, затем вырезка города.

BBOX="29.4,59.6,30.8,60.2"
GEOFABRIK_URL="https://download.geofabrik.de/russia/northwestern-fed-district-latest.osm.pbf"
OSRM_IMAGE="${OSRM_IMAGE:-osrm/osrm-backend:v5.25.0}"
OSMIUM_IMAGE="${OSMIUM_IMAGE:-stefda/osmium-tool:latest}"
PLANETILER_IMAGE="${PLANETILER_IMAGE:-ghcr.io/onthegomap/planetiler:latest}"
TILESERVER_IMAGE="${TILESERVER_IMAGE:-maptiler/tileserver-gl:v5.3.1}"
OSRM_VOL="${OSRM_VOL:-smarttransit_osrm-data}"
TILES_VOL="${TILES_VOL:-smarttransit_tiles-data}"
WORK_DIR="${WORK_DIR:-/var/tmp/smarttransit-maps}"
# 10 ГБ и 2 ГБ — порог из плана. Ниже сборку не начинаем.
MIN_DISK_KB=$((10 * 1024 * 1024))
MIN_RAM_KB=$((2 * 1024 * 1024))

maps_root() {
  cd "$(dirname "$0")/../.."
  pwd
}

check_resources() {
  disk_kb="$(df -Pk / | awk 'NR==2 {print $4}')"
  if [ -d /var/lib/docker ]; then
    docker_kb="$(df -Pk /var/lib/docker | awk 'NR==2 {print $4}')"
    if [ "$docker_kb" -lt "$disk_kb" ]; then
      disk_kb="$docker_kb"
    fi
  fi
  ram_kb="$(awk '/MemAvailable/ {print $2}' /proc/meminfo)"
  echo "свободно диск ${disk_kb} КБ, RAM ${ram_kb} КБ"
  if [ "$disk_kb" -lt "$MIN_DISK_KB" ] || [ "$ram_kb" -lt "$MIN_RAM_KB" ]; then
    echo "Мало места: нужно от 10 ГБ диска и 2 ГБ свободной RAM. Сборку не начинаю." >&2
    exit 1
  fi
  # Куча 2 ГБ только когда системе есть запас сверх неё, иначе сборка заденет фид.
  if [ "$ram_kb" -ge $((3 * 1024 * 1024)) ]; then
    PLANETILER_XMX="2g"
  else
    PLANETILER_XMX="1g"
  fi
}

# Готовый городской файл. Вырезка 630 МБ округа на этой машине убивает процесс по памяти.
CITY_PBF_URL="${CITY_PBF_URL:-https://download.bbbike.org/osm/bbbike/SanktPetersburg/SanktPetersburg.osm.pbf}"

ensure_city_pbf() {
  mkdir -p "$WORK_DIR"
  city="$WORK_DIR/spb.osm.pbf"
  # Обломок после OOM меньше полного города (~50 МБ) и для графа не годится.
  if [ -s "$city" ] && [ "$(stat -c%s "$city")" -gt 50000000 ]; then
    echo "вырезка уже есть: $city"
    return 0
  fi
  rm -f "$city"
  echo "качаю Санкт-Петербург"
  curl -fL --retry 3 -o "$city.part" "$CITY_PBF_URL"
  mv "$city.part" "$city"
}
