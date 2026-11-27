from datetime import datetime, timezone
from typing import Literal

from fastapi import APIRouter, HTTPException, Query
from sqlalchemy import text

from app.api.deps import CityDep, GraphDep, RedisDep, SessionDep, SpbDep
from app.services.cities import primary_city, snapshot_key
from app.domain.geometry import haversine
from app.schemas.dto import ArrivalOut, StopOut
from app.services.live import load_snapshot
from app.services.predictions import predict_arrivals
from app.services.schedule import blend_arrivals, schedule_arrivals
from app.services.spb_feed import nearby_preview

router = APIRouter(prefix="/stops", tags=["stops"])

_NEARBY = text(
    """
    SELECT id, name, code,
           ST_Y(location::geometry) AS lat,
           ST_X(location::geometry) AS lon,
           ST_Distance(
               location,
               ST_SetSRID(ST_MakePoint(:lon, :lat), 4326)::geography
           ) AS distance_m
    FROM stops
    WHERE ST_DWithin(
        location,
        ST_SetSRID(ST_MakePoint(:lon, :lat), 4326)::geography,
        :radius
    )
    ORDER BY distance_m
    LIMIT 40
    """
)

_ONE = text(
    """
    SELECT id, name, code,
           ST_Y(location::geometry) AS lat,
           ST_X(location::geometry) AS lon
    FROM stops
    WHERE id = :id
    """
)


_SEARCH = text(
    """
    SELECT id, name, code,
           ST_Y(location::geometry) AS lat,
           ST_X(location::geometry) AS lon
    FROM stops
    WHERE name ILIKE :query
    ORDER BY name
    LIMIT 20
    """
)


@router.get("/search", response_model=list[StopOut])
async def search_stops(
    session: SessionDep,
    graph: GraphDep,
    redis: RedisDep,
    feed: SpbDep,
    city: CityDep,
    q: str = Query(min_length=2, max_length=80),
) -> list[StopOut]:
    if city != primary_city():
        needle = q.strip().casefold()
        rows = [
            _memory_row(stop)
            for stop in graph.stops.values()
            if needle in stop.name.casefold()
        ][:20]
        return await _with_arrivals(graph, redis, rows, feed, city)
    rows = (await session.execute(_SEARCH, {"query": f"%{q.strip()}%"})).mappings().all()
    return await _with_arrivals(graph, redis, rows, feed, city)


@router.get("/nearby", response_model=list[StopOut])
async def nearby_stops(
    session: SessionDep,
    graph: GraphDep,
    redis: RedisDep,
    feed: SpbDep,
    city: CityDep,
    lat: float = Query(..., ge=-90, le=90),
    lon: float = Query(..., ge=-180, le=180),
    radius_m: int = Query(2500, ge=100, le=5000),
) -> list[StopOut]:
    if city != primary_city():
        ranked = []
        for stop in graph.stops.values():
            distance = haversine((lat, lon), (stop.lat, stop.lon))
            if distance <= radius_m:
                ranked.append((distance, stop))
        ranked.sort(key=lambda item: item[0])
        rows = [_memory_row(stop, distance) for distance, stop in ranked[:40]]
        return await _with_arrivals(graph, redis, rows, feed, city)
    rows = (
        await session.execute(_NEARBY, {"lat": lat, "lon": lon, "radius": radius_m})
    ).mappings().all()
    return await _with_arrivals(graph, redis, rows, feed, city)


@router.get("/{stop_id}", response_model=StopOut)
async def stop_detail(
    stop_id: int,
    session: SessionDep,
    graph: GraphDep,
    redis: RedisDep,
    feed: SpbDep,
    city: CityDep,
    lat: float | None = Query(default=None, ge=-90, le=90),
    lon: float | None = Query(default=None, ge=-180, le=180),
) -> StopOut:
    if city != primary_city():
        stop = graph.stops.get(stop_id)
        if stop is None:
            raise HTTPException(status_code=404, detail="Остановка не найдена")
        distance = None if lat is None or lon is None else haversine((lat, lon), (stop.lat, stop.lon))
        return (await _with_arrivals(graph, redis, [_memory_row(stop, distance)], feed, city))[0]
    row = (await session.execute(_ONE, {"id": stop_id})).mappings().first()
    if row is None:
        raise HTTPException(status_code=404, detail="Остановка не найдена")
    payload = dict(row)
    if lat is not None and lon is not None:
        payload["distance_m"] = haversine((lat, lon), (float(row["lat"]), float(row["lon"])))
    return (await _with_arrivals(graph, redis, [payload], feed, city))[0]


@router.get("/{stop_id}/arrivals", response_model=list[ArrivalOut])
async def stop_arrivals(
    stop_id: int,
    session: SessionDep,
    graph: GraphDep,
    redis: RedisDep,
    feed: SpbDep,
    city: CityDep,
    mode: Literal["realtime", "mixed"] = Query(
        "mixed",
        description="realtime — только живой фид, mixed — добавить расписание, если фид молчит или устарел",
    ),
) -> list[ArrivalOut]:
    if stop_id not in graph.stops:
        raise HTTPException(status_code=404, detail="Остановка не найдена")
    now = datetime.now(timezone.utc)
    if feed is not None and city == primary_city():
        realtime = await feed.arrivals_for(stop_id)
    else:
        snapshot = await load_snapshot(redis, now, key=snapshot_key(city))
        realtime = predict_arrivals(graph, snapshot.vehicles, stop_id, now)
    if mode == "realtime":
        return realtime
    scheduled = await schedule_arrivals(session, graph, stop_id, now)
    return blend_arrivals(realtime, scheduled)


def _memory_row(stop, distance: float | None = None) -> dict:
    return {
        "id": stop.id,
        "name": stop.name,
        "code": stop.code,
        "lat": stop.lat,
        "lon": stop.lon,
        "distance_m": distance,
    }


async def _with_arrivals(graph, redis, rows, feed, city: str) -> list[StopOut]:
    now = datetime.now(timezone.utc)
    live = feed is not None and city == primary_city()
    snapshot = await load_snapshot(redis, now, key=snapshot_key(city))
    stops: list[StopOut] = []
    for row in rows:
        payload = dict(row)
        stop_id = int(payload["id"])
        distance = payload.get("distance_m")
        stops.append(
            StopOut(
                id=stop_id,
                name=payload["name"],
                code=payload["code"],
                lat=float(payload["lat"]),
                lon=float(payload["lon"]),
                distance_m=None if distance is None else float(distance),
                arrivals=(
                    nearby_preview(graph, snapshot.vehicles, stop_id, now)
                    if live
                    else predict_arrivals(graph, snapshot.vehicles, stop_id, now)
                ),
            )
        )
    return stops
