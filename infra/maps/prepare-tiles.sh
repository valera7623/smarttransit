#!/bin/sh
# Векторные тайлы Петербурга (Planetiler) и стиль для PNG в tileserver-gl.
# Файл .mbtiles лежит в томе, не в git. Порт наружу не публикует.
# --force пересобирает mbtiles.
set -eu
. "$(dirname "$0")/lib.sh"
force=0
if [ "${1:-}" = "--force" ]; then
  force=1
fi

check_resources
docker volume create "$TILES_VOL" >/dev/null

skip_build=0
if [ "$force" -eq 0 ]; then
  ready="$(docker run --rm -v "$TILES_VOL:/data" alpine:3.20 sh -c 'if [ -s /data/spb.mbtiles ]; then echo yes; fi')"
  if [ "$ready" = "yes" ]; then
    echo "mbtiles уже есть"
    skip_build=1
  fi
fi

if [ "$skip_build" -eq 0 ]; then
  ensure_city_pbf
  echo "копирую вырезку в том $TILES_VOL"
  docker run --rm -v "$WORK_DIR:/in:ro" -v "$TILES_VOL:/data" alpine:3.20 \
    cp /in/spb.osm.pbf /data/spb.osm.pbf
  echo "planetiler, куча ${PLANETILER_XMX}"
  docker run --rm -e "JAVA_TOOL_OPTIONS=-Xmx${PLANETILER_XMX}" \
    -v "$TILES_VOL:/data" -w /data "$PLANETILER_IMAGE" \
    --osm-path=/data/spb.osm.pbf \
    --output=/data/spb.mbtiles \
    --bounds="$BBOX" \
    --download \
    --force
  docker run --rm -v "$TILES_VOL:/data" alpine:3.20 sh -c '
    find /data -mindepth 1 -maxdepth 1 ! -name spb.mbtiles -exec rm -rf {} +
  '
fi

echo "стиль PNG из образа tileserver-gl"
docker run --rm -v "$TILES_VOL:/data" --entrypoint sh "$TILESERVER_IMAGE" -c '
  found=""
  for f in $(find /usr/src/app -name style.json 2>/dev/null); do
    if grep -q openmaptiles "$f"; then
      found=$f
      break
    fi
  done
  mkdir -p /data/styles/basic-preview
  if [ -n "$found" ]; then
    cp -a "$(dirname "$found")"/. /data/styles/basic-preview/
  fi
  fonts=""
  for d in $(find /usr/src/app -type d -name fonts 2>/dev/null); do
    fonts=$d
    break
  done
  cat > /data/config.json <<EOF
{
  "options": {
    "paths": {
      "root": "/data",
      "mbtiles": "/data",
      "styles": "/data/styles",
      "fonts": "${fonts:-/usr/src/app/node_modules/tileserver-gl-styles/fonts}"
    }
  },
  "styles": {
    "basic-preview": {
      "style": "basic-preview/style.json",
      "tilejson": { "bounds": [29.4, 59.6, 30.8, 60.2] }
    }
  },
  "data": {
    "openmaptiles": { "mbtiles": "spb.mbtiles" }
  }
}
EOF
  if [ ! -s /data/styles/basic-preview/style.json ]; then
    echo "в образе нет стиля openmaptiles, tileserver соберёт конфиг сам" >&2
    rm -f /data/config.json
  fi
'
rm -rf "$WORK_DIR"
echo "тайлы готовы"
