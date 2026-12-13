"""Разбор статического GTFS Петербурга в таблицы остановок и маршрутов.

Берём по одному рейсу на направление: этого хватает, чтобы нарисовать линию
и понять, какие остановки обслуживает маршрут. Отправления по всем рейсам
грузит schedule_import, отдельно и без замены каталога.
"""

from __future__ import annotations

import csv
import io
import logging
import time
import zipfile
from dataclasses import dataclass, field
from pathlib import Path

import httpx
from sqlalchemy import text

from app.core.db import SessionLocal

log = logging.getLogger(__name__)

_PALETTE = ("#2F6FED", "#D64545", "#1F8A4C", "#7A4EBF", "#C47B09", "#0E7A62")


@dataclass
class ParsedStop:
    gtfs_id: str
    name: str
    code: str
    lat: float
    lon: float


@dataclass
class ParsedRoute:
    gtfs_id: str
    short_name: str
    long_name: str
    transport_type: str
    color: str
    stop_ids: list[str] = field(default_factory=list)
    shape: list[tuple[float, float]] = field(default_factory=list)


@dataclass
class GtfsCatalog:
    stops: list[ParsedStop]
    routes: list[ParsedRoute]


def transport_type_of(route_type: str) -> str | None:
    try:
        value = int(route_type)
    except ValueError:
        return "bus"
    if value == 0 or 900 <= value <= 999:
        return "tram"
    if value == 11 or 800 <= value <= 899:
        return "trolley"
    if value == 3 or 700 <= value <= 799:
        return "bus"
    return None


# Портал Петербурга пишет вид в свою колонку. У троллейбуса route_type остаётся 3, как у автобуса.
_PORTAL_TRANSPORT = {"bus": "bus", "trolley": "trolley", "tram": "tram"}


def transport_kind(row: dict[str, str]) -> str | None:
    portal = (row.get("transport_type") or "").strip().lower()
    if portal in _PORTAL_TRANSPORT:
        return _PORTAL_TRANSPORT[portal]
    return transport_type_of(row.get("route_type", "3"))


def parse_gtfs_zip(payload: bytes) -> GtfsCatalog:
    with zipfile.ZipFile(io.BytesIO(payload)) as archive:
        routes = _routes(archive)
        stops = _stops(archive)
        sequences, shape_ids = _stop_sequences(archive)
        shapes = _shapes(archive, set(shape_ids.values()))
    known = {stop.gtfs_id for stop in stops}
    for route in routes:
        route.stop_ids = [stop_id for stop_id in sequences.get(route.gtfs_id, []) if stop_id in known]
        shape_id = shape_ids.get(route.gtfs_id)
        if shape_id:
            route.shape = shapes.get(shape_id, [])
    routes = [route for route in routes if len(route.stop_ids) >= 2]
    return GtfsCatalog(stops=stops, routes=routes)


def downsample(points: list[tuple[float, float]], limit: int = 140) -> list[tuple[float, float]]:
    """Оставляет излом улицы, но не тащит в API тысячи точек каждого рейса."""
    if len(points) <= limit or limit < 2:
        return points
    step = (len(points) - 1) / (limit - 1)
    picked = [points[min(len(points) - 1, round(index * step))] for index in range(limit)]
    picked[0] = points[0]
    picked[-1] = points[-1]
    return picked


async def download_gtfs(urls: list[str], cache_path: str, max_age_hours: int) -> bytes:
    path = Path(cache_path)
    if path.exists() and path.stat().st_size > 1000:
        age_hours = (time.time() - path.stat().st_mtime) / 3600
        if age_hours < max_age_hours:
            log.info("using cached gtfs %s", path)
            return path.read_bytes()
    last: Exception | None = None
    async with httpx.AsyncClient(verify=False, timeout=180.0, follow_redirects=True) as client:
        for url in urls:
            try:
                response = await client.get(url, headers={"User-Agent": "SmartTransit/0.1"})
                response.raise_for_status()
                try:
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(response.content)
                except OSError as exc:
                    log.warning("gtfs cache not written %s: %s", path, exc)
                log.info("downloaded gtfs %s (%s bytes)", url, len(response.content))
                return response.content
            except Exception as exc:
                last = exc
                log.warning("gtfs download failed %s: %s", url, exc)
    raise RuntimeError("Не удалось скачать GTFS") from last


async def ensure_gtfs_columns() -> None:
    async with SessionLocal() as session:
        await session.execute(text("ALTER TABLE routes ADD COLUMN IF NOT EXISTS gtfs_id TEXT"))
        await session.execute(text("ALTER TABLE stops ADD COLUMN IF NOT EXISTS gtfs_id TEXT"))
        await session.execute(
            text(
                "CREATE UNIQUE INDEX IF NOT EXISTS routes_gtfs_id_uidx "
                "ON routes (gtfs_id) WHERE gtfs_id IS NOT NULL"
            )
        )
        await session.execute(
            text(
                "CREATE UNIQUE INDEX IF NOT EXISTS stops_gtfs_id_uidx "
                "ON stops (gtfs_id) WHERE gtfs_id IS NOT NULL"
            )
        )
        await session.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS route_shapes (
                    route_id SMALLINT PRIMARY KEY REFERENCES routes (id) ON DELETE CASCADE,
                    points JSONB NOT NULL
                )
                """
            )
        )
        await session.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS users (
                    id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
                    email TEXT NOT NULL UNIQUE,
                    name TEXT NOT NULL,
                    password_hash TEXT NOT NULL,
                    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
                )
                """
            )
        )
        await session.execute(text("ALTER TABLE favorites ADD COLUMN IF NOT EXISTS user_id INTEGER REFERENCES users (id) ON DELETE CASCADE"))
        await session.execute(
            text(
                "CREATE INDEX IF NOT EXISTS favorites_user_idx ON favorites (user_id) WHERE user_id IS NOT NULL"
            )
        )
        await session.commit()


async def stops_count() -> int:
    async with SessionLocal() as session:
        value = await session.scalar(text("SELECT COUNT(*) FROM stops"))
    return int(value or 0)


async def shapes_count() -> int:
    try:
        async with SessionLocal() as session:
            value = await session.scalar(text("SELECT COUNT(*) FROM route_shapes"))
        return int(value or 0)
    except Exception:
        return 0


async def store_shapes(catalog: GtfsCatalog) -> int:
    saved = 0
    async with SessionLocal() as session:
        for route in catalog.routes:
            if len(route.shape) < 2:
                continue
            result = await session.execute(
                text(
                    """
                    INSERT INTO route_shapes (route_id, points)
                    SELECT id, CAST(:points AS jsonb)
                    FROM routes
                    WHERE gtfs_id = :gtfs_id
                    ON CONFLICT (route_id) DO UPDATE SET points = EXCLUDED.points
                    """
                ),
                {"gtfs_id": route.gtfs_id, "points": _points_json(route.shape)},
            )
            saved += result.rowcount or 0
        await session.commit()
    log.info("route shapes saved: %s", saved)
    return saved


def _points_json(points: list[tuple[float, float]]) -> str:
    import json

    return json.dumps([[round(lat, 6), round(lon, 6)] for lat, lon in points])


async def replace_catalog(catalog: GtfsCatalog) -> None:
    if len(catalog.stops) > 32000 or len(catalog.routes) > 32000:
        raise RuntimeError("Слишком большой GTFS для текущей схемы id")
    async with SessionLocal() as session:
        await session.execute(text("TRUNCATE favorites, route_stops, stops, routes RESTART IDENTITY CASCADE"))
        for index, route in enumerate(catalog.routes, start=1):
            await session.execute(
                text(
                    """
                    INSERT INTO routes (id, gtfs_id, short_name, long_name, transport_type, color)
                    VALUES (:id, :gtfs_id, :short_name, :long_name, :transport_type, :color)
                    """
                ),
                {
                    "id": index,
                    "gtfs_id": route.gtfs_id,
                    "short_name": route.short_name[:32] or route.gtfs_id,
                    "long_name": route.long_name[:240] or route.short_name or route.gtfs_id,
                    "transport_type": route.transport_type,
                    "color": route.color,
                },
            )
        for index, stop in enumerate(catalog.stops, start=1):
            await session.execute(
                text(
                    """
                    INSERT INTO stops (id, gtfs_id, name, code, location)
                    VALUES (
                        :id, :gtfs_id, :name, :code,
                        ST_SetSRID(ST_MakePoint(:lon, :lat), 4326)::geography
                    )
                    """
                ),
                {
                    "id": index,
                    "gtfs_id": stop.gtfs_id,
                    "name": stop.name[:180],
                    "code": stop.code[:64],
                    "lon": stop.lon,
                    "lat": stop.lat,
                },
            )
        route_ids = {route.gtfs_id: index for index, route in enumerate(catalog.routes, start=1)}
        stop_ids = {stop.gtfs_id: index for index, stop in enumerate(catalog.stops, start=1)}
        for route in catalog.routes:
            route_id = route_ids[route.gtfs_id]
            seen: set[str] = set()
            sequence = 0
            for gtfs_stop in route.stop_ids:
                if gtfs_stop in seen or gtfs_stop not in stop_ids:
                    continue
                seen.add(gtfs_stop)
                sequence += 1
                await session.execute(
                    text(
                        """
                        INSERT INTO route_stops (route_id, stop_id, stop_sequence)
                        VALUES (:route_id, :stop_id, :stop_sequence)
                        """
                    ),
                    {"route_id": route_id, "stop_id": stop_ids[gtfs_stop], "stop_sequence": sequence},
                )
        await session.commit()
    log.info("gtfs imported: routes=%s stops=%s", len(catalog.routes), len(catalog.stops))


def _routes(archive: zipfile.ZipFile) -> list[ParsedRoute]:
    routes: list[ParsedRoute] = []
    for row in _csv(archive, "routes.txt"):
        kind = transport_kind(row)
        if kind is None:
            continue
        gtfs_id = row.get("route_id", "").strip()
        if not gtfs_id:
            continue
        short_name = row.get("route_short_name", "").strip() or gtfs_id
        color = _color(row.get("route_color", ""), short_name)
        routes.append(
            ParsedRoute(
                gtfs_id=gtfs_id,
                short_name=short_name,
                long_name=row.get("route_long_name", "").strip() or short_name,
                transport_type=kind,
                color=color,
            )
        )
    return routes


def _stops(archive: zipfile.ZipFile) -> list[ParsedStop]:
    stops: list[ParsedStop] = []
    codes: set[str] = set()
    for row in _csv(archive, "stops.txt"):
        location_type = row.get("location_type", "").strip()
        if location_type not in ("", "0"):
            continue
        gtfs_id = row.get("stop_id", "").strip()
        if not gtfs_id:
            continue
        try:
            lat = float(row["stop_lat"])
            lon = float(row["stop_lon"])
        except (KeyError, ValueError):
            continue
        code = row.get("stop_code", "").strip() or gtfs_id
        if code in codes:
            code = f"{code}-{gtfs_id}"[:64]
        codes.add(code)
        stops.append(
            ParsedStop(
                gtfs_id=gtfs_id,
                name=row.get("stop_name", "").strip() or gtfs_id,
                code=code,
                lat=lat,
                lon=lon,
            )
        )
    return stops


def _stop_sequences(archive: zipfile.ZipFile) -> tuple[dict[str, list[str]], dict[str, str]]:
    """route_id → остановки одного рейса и shape_id этой трассы."""
    chosen: dict[tuple[str, int], tuple[str, str]] = {}
    for row in _csv(archive, "trips.txt"):
        route_id = row.get("route_id", "").strip()
        trip_id = row.get("trip_id", "").strip()
        if not route_id or not trip_id:
            continue
        try:
            direction = int(row.get("direction_id") or 0)
        except ValueError:
            direction = 0
        shape_id = (row.get("shape_id") or "").strip()
        chosen.setdefault((route_id, direction), (trip_id, shape_id))
    wanted = {trip_id for trip_id, _ in chosen.values()}
    by_trip: dict[str, list[tuple[int, str]]] = {}
    for row in _csv(archive, "stop_times.txt"):
        trip_id = row.get("trip_id", "").strip()
        if trip_id not in wanted:
            continue
        stop_id = row.get("stop_id", "").strip()
        if not stop_id:
            continue
        try:
            sequence = int(row.get("stop_sequence") or 0)
        except ValueError:
            sequence = 0
        by_trip.setdefault(trip_id, []).append((sequence, stop_id))
    result: dict[str, list[str]] = {}
    shapes: dict[str, str] = {}
    routes = {route_id for route_id, _ in chosen}
    for route_id in routes:
        picked = chosen.get((route_id, 0)) or chosen.get((route_id, 1))
        if picked is None:
            continue
        trip_id, shape_id = picked
        points = [stop_id for _, stop_id in sorted(by_trip.get(trip_id, []))]
        if (route_id, 0) not in chosen:
            points.reverse()
        result[route_id] = points
        if shape_id:
            shapes[route_id] = shape_id
    return result, shapes


def _shapes(archive: zipfile.ZipFile, wanted: set[str]) -> dict[str, list[tuple[float, float]]]:
    wanted.discard("")
    if not wanted or "shapes.txt" not in archive.namelist():
        return {}
    grouped: dict[str, list[tuple[int, float, float]]] = {}
    for row in _csv(archive, "shapes.txt"):
        shape_id = (row.get("shape_id") or "").strip()
        if shape_id not in wanted:
            continue
        try:
            sequence = int(row.get("shape_pt_sequence") or 0)
            lat = float(row["shape_pt_lat"])
            lon = float(row["shape_pt_lon"])
        except (KeyError, ValueError):
            continue
        grouped.setdefault(shape_id, []).append((sequence, lat, lon))
    return {
        shape_id: downsample([(lat, lon) for _, lat, lon in sorted(points)])
        for shape_id, points in grouped.items()
        if len(points) >= 2
    }


def _csv(archive: zipfile.ZipFile, name: str):
    with archive.open(name) as raw:
        text_stream = io.TextIOWrapper(raw, encoding="utf-8-sig", newline="")
        yield from csv.DictReader(text_stream)


def _color(raw: str, seed: str) -> str:
    value = raw.strip().lstrip("#")
    if len(value) == 6:
        return f"#{value.upper()}"
    return _PALETTE[sum(ord(char) for char in seed) % len(_PALETTE)]
