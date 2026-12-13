"""PNG своего тайл-сервера. Пустой TILE_INTERNAL_URL — 404, наружу за тайлом не ходим."""

from __future__ import annotations

import logging

import httpx
from fastapi import APIRouter, HTTPException
from fastapi.responses import Response

from app.core.config import settings

log = logging.getLogger(__name__)
router = APIRouter(tags=["map"])

# Тайл не содержит почты и X-Device-Id. Кэш суточный, в лог координаты не пишем.
_CACHE = "public, max-age=86400"
_PNG = b"\x89PNG"


def tile_in_range(z: int, x: int, y: int) -> bool:
    if z < 0 or z > 22:
        return False
    span = 1 << z
    return 0 <= x < span and 0 <= y < span


def tile_upstream_url(z: int, x: int, y: int) -> str | None:
    base = settings.tile_internal_url.strip().rstrip("/")
    if not base:
        return None
    path = settings.tile_raster_path.format(z=z, x=x, y=y).lstrip("/")
    return f"{base}/{path}"


async def fetch_tile_png(url: str) -> bytes | None:
    try:
        async with httpx.AsyncClient(timeout=20.0, follow_redirects=False) as client:
            response = await client.get(url)
    except httpx.HTTPError:
        log.warning("tile upstream unreachable")
        return None
    if response.status_code != 200 or not response.content.startswith(_PNG):
        return None
    return response.content


@router.get("/tiles/{z}/{x}/{y}.png")
async def tile_png(z: int, x: int, y: int) -> Response:
    if not tile_in_range(z, x, y):
        raise HTTPException(status_code=404, detail="Нет такого тайла")
    url = tile_upstream_url(z, x, y)
    if url is None:
        raise HTTPException(status_code=404, detail="Тайловый сервер не настроен")
    payload = await fetch_tile_png(url)
    if payload is None:
        raise HTTPException(status_code=404, detail="Нет такого тайла")
    return Response(content=payload, media_type="image/png", headers={"Cache-Control": _CACHE})
