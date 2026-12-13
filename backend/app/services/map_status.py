"""Состояние своих тайлов и OSRM. /health это не спрашивает и из-за них не падает."""

from __future__ import annotations

import asyncio
import logging
import time

import httpx

from app.api.tiles import tile_upstream_url
from app.core.config import settings
from app.services.map_probe import classify_osrm, classify_tile, off_view, probe_view

log = logging.getLogger(__name__)

# Центр Петербурга, тот же тайл, что проверяет infra/maps/verify.sh.
# В лог и в detail координаты не пишем.
_LAT = 59.9343
_LON = 30.3351
_Z = 13
_X = 4786
_Y = 2381
_TIMEOUT = 2.0


async def map_status() -> dict[str, dict[str, object]]:
    osrm, tiles = await asyncio.gather(_osrm(), _tiles())
    return {"osrm": osrm, "tiles": tiles}


async def _osrm() -> dict[str, object]:
    base = settings.osrm_base_url.strip().rstrip("/")
    if not base:
        return off_view()
    url = f"{base}/nearest/v1/foot/{_LON},{_LAT}"
    started = time.perf_counter()
    try:
        async with httpx.AsyncClient(timeout=_TIMEOUT, follow_redirects=False) as client:
            response = await client.get(url, params={"number": 1})
        latency = _latency(started)
        try:
            payload = response.json()
        except Exception:
            return probe_view("down", "bad_json", latency)
        state, detail = classify_osrm(response.status_code, payload)
        return probe_view(state, detail, latency)
    except httpx.TimeoutException:
        log.warning("osrm probe failed: timeout")
        return probe_view("down", "timeout", _latency(started))
    except httpx.HTTPError:
        log.warning("osrm probe failed: unreachable")
        return probe_view("down", "unreachable", _latency(started))
    except Exception:
        log.warning("osrm probe failed")
        return probe_view("down", "unreachable", _latency(started))


async def _tiles() -> dict[str, object]:
    url = tile_upstream_url(_Z, _X, _Y)
    if url is None:
        return off_view()
    started = time.perf_counter()
    try:
        async with httpx.AsyncClient(timeout=_TIMEOUT, follow_redirects=False) as client:
            response = await client.get(url)
        latency = _latency(started)
        body = response.content if response.status_code == 200 else None
        state, detail = classify_tile(response.status_code, body)
        return probe_view(state, detail, latency)
    except httpx.TimeoutException:
        log.warning("tile probe failed: timeout")
        return probe_view("down", "timeout", _latency(started))
    except httpx.HTTPError:
        log.warning("tile probe failed: unreachable")
        return probe_view("down", "unreachable", _latency(started))
    except Exception:
        log.warning("tile probe failed")
        return probe_view("down", "unreachable", _latency(started))


def _latency(started: float) -> int:
    return max(0, int((time.perf_counter() - started) * 1000))
