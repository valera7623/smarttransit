#!/bin/sh
# Том кэша создаётся Docker от root. Перед стартом отдаём его пользователю приложения.
set -e
mkdir -p /var/cache/gtfs
chown appuser:appuser /var/cache/gtfs
exec runuser -u appuser -- "$@"
