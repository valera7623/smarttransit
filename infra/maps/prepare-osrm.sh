#!/bin/sh
# Пеший граф OSRM по вырезке Петербурга. Результат в томе osrm-data, не в git.
# Порт наружу не публикует. Повторный запуск ничего не качает, если граф уже собран.
# --force пересобирает граф.
set -eu
. "$(dirname "$0")/lib.sh"
force=0
if [ "${1:-}" = "--force" ]; then
  force=1
fi

check_resources
docker volume create "$OSRM_VOL" >/dev/null

if [ "$force" -eq 0 ]; then
  ready="$(docker run --rm -v "$OSRM_VOL:/data" alpine:3.20 sh -c 'if [ -s /data/spb.osrm.mldgr ]; then echo yes; fi')"
  if [ "$ready" = "yes" ]; then
    echo "граф OSRM уже собран"
    exit 0
  fi
fi

ensure_city_pbf
echo "копирую вырезку в том $OSRM_VOL"
docker run --rm -v "$WORK_DIR:/in:ro" -v "$OSRM_VOL:/data" alpine:3.20 \
  cp /in/spb.osm.pbf /data/spb.osm.pbf

echo "osrm-extract / partition / customize, профиль foot"
docker run --rm --entrypoint osrm-extract -v "$OSRM_VOL:/data" "$OSRM_IMAGE" \
  -p /opt/foot.lua /data/spb.osm.pbf
docker run --rm --entrypoint osrm-partition -v "$OSRM_VOL:/data" "$OSRM_IMAGE" \
  /data/spb.osrm
docker run --rm --entrypoint osrm-customize -v "$OSRM_VOL:/data" "$OSRM_IMAGE" \
  /data/spb.osrm
docker run --rm -v "$OSRM_VOL:/data" alpine:3.20 rm -f /data/spb.osm.pbf
echo "граф OSRM готов"
