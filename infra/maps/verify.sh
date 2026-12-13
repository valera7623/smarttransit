#!/bin/sh
# Проверка osrm и tiles из сети compose. Порты наружу не открывает.
set -eu
net="${1:-smarttransit_default}"
xy="$(python3 - <<'PY'
import math
lat, lon, z = 59.9343, 30.3351, 13
n = 2 ** z
x = int((lon + 180.0) / 360.0 * n)
lat_rad = math.radians(lat)
y = int((1.0 - math.log(math.tan(lat_rad) + 1.0 / math.cos(lat_rad)) / math.pi) / 2.0 * n)
print(f"{x} {y}")
PY
)"
x="${xy% *}"
y="${xy#* }"
echo "тайл 13/$x/$y"
docker run --rm --network "$net" curlimages/curl:8.11.1 -fsS \
  "http://osrm:5000/route/v1/foot/30.3351,59.9343;30.3600,59.9400?overview=full&geometries=geojson" \
  | python3 -c 'import json,sys; body=json.load(sys.stdin); assert body.get("code")=="Ok"; assert len(body["routes"][0]["geometry"]["coordinates"])>=2; print("osrm ok")'
docker run --rm --network "$net" curlimages/curl:8.11.1 -fsS \
  "http://tiles:8080/styles/basic-preview/13/${x}/${y}.png" \
  | python3 -c 'import sys; data=sys.stdin.buffer.read(); assert data.startswith(b"\x89PNG"); print("tile ok", len(data))'
