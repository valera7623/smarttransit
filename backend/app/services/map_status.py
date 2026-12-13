"""Состояние своих тайлов и OSRM. /health это не спрашивает и из-за них не падает."""

from __future__ import annotations

import logging

import httpx

from app.api.tiles import tile_upstream_url
from app.core.config import settings
from app.services.map_probe import classify_osrm, classify_tile

log = logging.getLogger(__name__)

# Центр Петербурга, тот же тайл, что проверяет infra/maps/verify.sh.
_LAT = 59.9343
_LON = 30.3351
_Z = 13
_X = 4786
_Y = 2381


async def map_status() -> dict[str, str]:
    return {"osrm": await _osrm(), "tiles": await _tiles()}


async def _osrm() -> str:
    base = settings.osrm_base_url.strip().rstrip("/")
    if not base:
        return "off"
    url = f"{base}/nearest/v1/foot/{_LON},{_LAT}"
    try:
        async with httpx.AsyncClient(timeout=2.0, follow_redirects=False) as client:
            response = await client.get(url, params={"number": 1})
        return classify_osrm(response.status_code, response.json())
    except Exception:
        log.warning("osrm probe failed")
        return "down"


async def _tiles() -> str:
    url = tile_upstream_url(_Z, _X, _Y)
    if url is None:
        return "off"
    try:
        async with httpx.AsyncClient(timeout=2.0, follow_redirects=False) as client:
            response = await client.get(url)
        body = response.content if response.status_code == 200 else None
        return classify_tile(body)
    except Exception:
        log.warning("tile probe failed")
        return "down"
