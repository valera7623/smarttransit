"""Пеший маршрут по дорожной сети, а не по прямой.

Поиск поездки по-прежнему оценивает переход прямой: иначе на каждый вариант
пришлось бы звать маршрутизатор тысячи раз. Точную линию запрашиваем только
для нескольких участков уже выбранного маршрута.
"""

from __future__ import annotations

import logging

import httpx

from app.core.config import settings
from app.schemas.dto import ItineraryOut, MapCenter, TripLegOut

log = logging.getLogger(__name__)


def parse_osrm_route(payload: dict) -> tuple[list[tuple[float, float]], int, int] | None:
    routes = payload.get("routes") or []
    if not routes:
        return None
    route = routes[0]
    geometry = (route.get("geometry") or {}).get("coordinates") or []
    # GeoJSON хранит пары как долгота, широта.
    points = [(float(pair[1]), float(pair[0])) for pair in geometry if len(pair) >= 2]
    if len(points) < 2:
        return None
    return points, int(route.get("distance") or 0), int(route.get("duration") or 0)


async def refine_walks(itineraries: list[ItineraryOut]) -> list[ItineraryOut]:
    async with httpx.AsyncClient(timeout=8.0, follow_redirects=True) as client:
        refined: list[ItineraryOut] = []
        for itinerary in itineraries:
            legs: list[TripLegOut] = []
            for leg in itinerary.legs:
                if leg.mode == "walk" and len(leg.path) >= 2:
                    legs.append(await _refine_leg(client, leg))
                else:
                    legs.append(leg.model_copy(update={"approximate": False}) if leg.mode == "ride" else leg)
            refined.append(_totals(itinerary, legs))
        return refined


async def _refine_leg(client: httpx.AsyncClient, leg: TripLegOut) -> TripLegOut:
    start, end = leg.path[0], leg.path[-1]
    url = (
        f"{settings.osrm_base_url.rstrip('/')}/route/v1/foot/"
        f"{start.lon},{start.lat};{end.lon},{end.lat}"
    )
    try:
        response = await client.get(
            url,
            params={"overview": "full", "geometries": "geojson"},
            headers={"User-Agent": "SmartTransit/0.1"},
        )
        response.raise_for_status()
        parsed = parse_osrm_route(response.json())
    except Exception:
        log.warning("walking route unavailable, keeping straight line")
        return leg
    if parsed is None:
        return leg
    points, distance_m, duration = parsed
    minutes = max(1, round(duration / 60))
    return leg.model_copy(
        update={
            "path": [MapCenter(lat=lat, lon=lon) for lat, lon in points],
            "distance_m": max(1, distance_m),
            "duration_seconds": max(30, duration),
            "instruction": f"Пешком {minutes} мин до {leg.to_stop_name or 'точки'}",
            "approximate": False,
        }
    )


def _totals(itinerary: ItineraryOut, legs: list[TripLegOut]) -> ItineraryOut:
    walk = sum(leg.duration_seconds for leg in legs if leg.mode == "walk")
    ride = sum(leg.duration_seconds for leg in legs if leg.mode == "ride")
    return itinerary.model_copy(
        update={
            "legs": legs,
            "walk_seconds": walk,
            "ride_seconds": ride,
            "duration_seconds": walk + ride,
        }
    )
