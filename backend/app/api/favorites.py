"""Избранное остановок, маршрутов и поездок.

updated_at ставит сервер. Клиентское время в конфликте не участвует.
version на строке: совпала — правим, повтор той же правки ничего не меняет,
устаревшая — в ответе conflicts. Удаление не воскрешает такая правка.

Гость без аккаунта — это X-Device-Id, не вход. Модель угроз: app.api.deps.require_device_id.
"""

import hashlib
import logging
from datetime import datetime, timezone

from redis.exceptions import RedisError

from fastapi import APIRouter, HTTPException, Query
from pydantic import BaseModel, Field
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import DeviceDep, GraphDep, RedisDep, SessionDep, UserDep, mask_device_id
from app.domain.geometry import haversine
from app.domain.transit import TransitGraph
from app.schemas.dto import (
    FavoriteBundle,
    FavoriteChange,
    FavoriteRevision,
    FavoriteRouteOut,
    FavoriteTripOut,
    StopOut,
)
from app.services.cities import snapshot_key
from app.services.demo_city import DEMO_GRAPH
from app.core.config import settings
from app.services.favorite_sync import (
    CLOCK_SKEW_LOG_SECONDS,
    FavoriteRecord,
    clock_skew_seconds,
    decide_favorite,
    exceeds_favorite_cap,
    sync_rate_limited,
)
from app.services.live import load_snapshot
from app.services.predictions import predict_arrivals

log = logging.getLogger(__name__)

router = APIRouter(prefix="/favorites", tags=["favorites"])


class StopChange(BaseModel):
    stop_id: int
    updated_at: datetime
    deleted: bool = False
    version: int | None = None


class RouteChange(BaseModel):
    route_id: int
    updated_at: datetime
    deleted: bool = False
    version: int | None = None


class TripChange(BaseModel):
    origin_stop_id: int
    dest_stop_id: int
    updated_at: datetime
    deleted: bool = False
    version: int | None = None


class SyncBody(BaseModel):
    stops: list[StopChange] = Field(default_factory=list)
    routes: list[RouteChange] = Field(default_factory=list)
    trips: list[TripChange] = Field(default_factory=list)


def _owner(user_id: int | None, device_id: str) -> str:
    return f"user:{user_id}" if user_id is not None else device_id


async def _limit_sync(redis, device_id: str) -> None:
    """Частота на один идентификатор. Ключ в Redis — хеш, не сам X-Device-Id."""
    limit = settings.favorite_sync_per_minute
    if limit <= 0:
        return
    digest = hashlib.sha256(device_id.encode()).hexdigest()[:16]
    try:
        key = f"fav:sync:{digest}"
        count = int(await redis.incr(key))
        if count == 1 or await redis.ttl(key) < 0:
            await redis.expire(key, 60)
    except RedisError:
        log.warning("favorite sync rate limit skipped id=%s", mask_device_id(device_id))
        return
    if sync_rate_limited(count, limit):
        raise HTTPException(status_code=429, detail="Слишком часто. Подождите минуту")


_CAP_SQL = (
    ("SELECT COUNT(*) FROM favorites WHERE device_id = :owner AND deleted_at IS NULL", "остановок"),
    ("SELECT COUNT(*) FROM favorite_routes WHERE device_id = :owner AND deleted_at IS NULL", "маршрутов"),
    ("SELECT COUNT(*) FROM favorite_trips WHERE device_id = :owner AND deleted_at IS NULL", "поездок"),
)


async def _reject_if_over_cap(session: AsyncSession, owner: str) -> None:
    cap = settings.favorite_cap
    if cap <= 0:
        return
    for sql, label in _CAP_SQL:
        active = int((await session.execute(text(sql), {"owner": owner})).scalar() or 0)
        if exceeds_favorite_cap(active, cap):
            raise HTTPException(status_code=400, detail=f"Не больше {cap} {label} в избранном")


def _aware(value: datetime) -> datetime:
    if value.tzinfo is None:
        return value.replace(tzinfo=timezone.utc)
    return value


@router.get("", response_model=FavoriteBundle)
async def list_favorites(
    session: SessionDep,
    graph: GraphDep,
    redis: RedisDep,
    device_id: DeviceDep,
    user_id: UserDep,
    lat: float | None = Query(default=None, ge=-90, le=90),
    lon: float | None = Query(default=None, ge=-180, le=180),
) -> FavoriteBundle:
    if user_id is not None:
        await _adopt_device(session, user_id, device_id)
        await session.commit()
    return await _bundle(session, graph, redis, device_id, user_id, lat, lon)


@router.post("/sync", response_model=FavoriteBundle)
async def sync_favorites(
    body: SyncBody,
    session: SessionDep,
    graph: GraphDep,
    redis: RedisDep,
    device_id: DeviceDep,
    user_id: UserDep,
    lat: float | None = Query(default=None, ge=-90, le=90),
    lon: float | None = Query(default=None, ge=-180, le=180),
) -> FavoriteBundle:
    await _limit_sync(redis, device_id)
    if user_id is not None:
        await _adopt_device(session, user_id, device_id)
    owner = _owner(user_id, device_id)
    revisions: list[FavoriteRevision] = []
    for change in body.stops:
        if change.stop_id not in graph.stops:
            continue
        revisions.append(await _merge_stop(session, owner, user_id, change))
    for change in body.routes:
        if change.route_id not in graph.routes:
            continue
        revisions.append(await _merge_route(session, owner, user_id, change))
    for change in body.trips:
        if change.origin_stop_id not in graph.stops or change.dest_stop_id not in graph.stops:
            continue
        if change.origin_stop_id == change.dest_stop_id:
            continue
        revisions.append(await _merge_trip(session, owner, user_id, change))
    await _reject_if_over_cap(session, owner)
    await session.commit()
    bundle = await _bundle(session, graph, redis, device_id, user_id, lat, lon)
    return bundle.model_copy(
        update={
            "revisions": revisions,
            "conflicts": [item for item in revisions if item.conflict],
        }
    )


@router.put("/{stop_id}", response_model=FavoriteChange)
async def add_favorite(
    stop_id: int,
    session: SessionDep,
    graph: GraphDep,
    device_id: DeviceDep,
    user_id: UserDep,
) -> FavoriteChange:
    if stop_id not in graph.stops:
        raise HTTPException(status_code=404, detail="Остановка не найдена")
    await _merge_stop(
        session,
        _owner(user_id, device_id),
        user_id,
        StopChange(stop_id=stop_id, updated_at=datetime.now(timezone.utc), deleted=False),
    )
    await _reject_if_over_cap(session, _owner(user_id, device_id))
    await session.commit()
    return FavoriteChange(stop_id=stop_id, favorite=True)


@router.delete("/{stop_id}", status_code=204)
async def remove_favorite(
    stop_id: int,
    session: SessionDep,
    device_id: DeviceDep,
    user_id: UserDep,
) -> None:
    await _merge_stop(
        session,
        _owner(user_id, device_id),
        user_id,
        StopChange(stop_id=stop_id, updated_at=datetime.now(timezone.utc), deleted=True),
    )
    await session.commit()


async def _merge_stop(session: AsyncSession, owner: str, user_id: int | None, change: StopChange) -> FavoriteRevision:
    row = (
        await session.execute(
            text(
                """
                SELECT version, updated_at, deleted_at FROM favorites
                WHERE device_id = :device_id AND stop_id = :stop_id
                FOR UPDATE
                """
            ),
            {"device_id": owner, "stop_id": change.stop_id},
        )
    ).mappings().first()
    decision, now, stored = _judge(row, change.updated_at, change.deleted, change.version, "stop", change.stop_id)
    if decision.apply:
        await session.execute(
            text(
                """
                INSERT INTO favorites (device_id, stop_id, user_id, updated_at, deleted_at, version)
                VALUES (:device_id, :stop_id, :user_id, :updated_at, :deleted_at, :version)
                ON CONFLICT (device_id, stop_id) DO UPDATE
                SET user_id = EXCLUDED.user_id,
                    updated_at = EXCLUDED.updated_at,
                    deleted_at = EXCLUDED.deleted_at,
                    version = EXCLUDED.version
                """
            ),
            {
                "device_id": owner,
                "stop_id": change.stop_id,
                "user_id": user_id,
                "updated_at": now,
                "deleted_at": now if decision.deleted else None,
                "version": decision.version,
            },
        )
    return _revision("stop", decision, stored, now, stop_id=change.stop_id)


async def _merge_route(session: AsyncSession, owner: str, user_id: int | None, change: RouteChange) -> FavoriteRevision:
    row = (
        await session.execute(
            text(
                """
                SELECT version, updated_at, deleted_at FROM favorite_routes
                WHERE device_id = :device_id AND route_id = :route_id
                FOR UPDATE
                """
            ),
            {"device_id": owner, "route_id": change.route_id},
        )
    ).mappings().first()
    decision, now, stored = _judge(row, change.updated_at, change.deleted, change.version, "route", change.route_id)
    if decision.apply:
        await session.execute(
            text(
                """
                INSERT INTO favorite_routes (device_id, user_id, route_id, updated_at, deleted_at, version)
                VALUES (:device_id, :user_id, :route_id, :updated_at, :deleted_at, :version)
                ON CONFLICT (device_id, route_id) DO UPDATE
                SET user_id = EXCLUDED.user_id,
                    updated_at = EXCLUDED.updated_at,
                    deleted_at = EXCLUDED.deleted_at,
                    version = EXCLUDED.version
                """
            ),
            {
                "device_id": owner,
                "user_id": user_id,
                "route_id": change.route_id,
                "updated_at": now,
                "deleted_at": now if decision.deleted else None,
                "version": decision.version,
            },
        )
    return _revision("route", decision, stored, now, route_id=change.route_id)


async def _merge_trip(session: AsyncSession, owner: str, user_id: int | None, change: TripChange) -> FavoriteRevision:
    row = (
        await session.execute(
            text(
                """
                SELECT version, updated_at, deleted_at FROM favorite_trips
                WHERE device_id = :device_id
                  AND origin_stop_id = :origin_stop_id
                  AND dest_stop_id = :dest_stop_id
                FOR UPDATE
                """
            ),
            {
                "device_id": owner,
                "origin_stop_id": change.origin_stop_id,
                "dest_stop_id": change.dest_stop_id,
            },
        )
    ).mappings().first()
    decision, now, stored = _judge(
        row,
        change.updated_at,
        change.deleted,
        change.version,
        "trip",
        f"{change.origin_stop_id}:{change.dest_stop_id}",
    )
    if decision.apply:
        await session.execute(
            text(
                """
                INSERT INTO favorite_trips (
                    device_id, user_id, origin_stop_id, dest_stop_id, updated_at, deleted_at, version
                )
                VALUES (
                    :device_id, :user_id, :origin_stop_id, :dest_stop_id, :updated_at, :deleted_at, :version
                )
                ON CONFLICT (device_id, origin_stop_id, dest_stop_id) DO UPDATE
                SET user_id = EXCLUDED.user_id,
                    updated_at = EXCLUDED.updated_at,
                    deleted_at = EXCLUDED.deleted_at,
                    version = EXCLUDED.version
                """
            ),
            {
                "device_id": owner,
                "user_id": user_id,
                "origin_stop_id": change.origin_stop_id,
                "dest_stop_id": change.dest_stop_id,
                "updated_at": now,
                "deleted_at": now if decision.deleted else None,
                "version": decision.version,
            },
        )
    return _revision(
        "trip",
        decision,
        stored,
        now,
        origin_stop_id=change.origin_stop_id,
        dest_stop_id=change.dest_stop_id,
    )


def _judge(row, client_updated_at: datetime, deleted: bool, client_version: int | None, kind: str, ident: object):
    now = datetime.now(timezone.utc)
    skew = clock_skew_seconds(client_updated_at, now)
    if abs(skew) >= CLOCK_SKEW_LOG_SECONDS:
        log.info("favorite clock skew kind=%s id=%s seconds=%.0f", kind, ident, skew)
    stored = None if row is None else FavoriteRecord(
        version=int(row["version"] or 1),
        deleted=row["deleted_at"] is not None,
        updated_at=_aware(row["updated_at"]),
    )
    return decide_favorite(stored, deleted=deleted, client_version=client_version), now, stored


def _revision(kind: str, decision, stored: FavoriteRecord | None, now: datetime, **ids: int) -> FavoriteRevision:
    updated = now if decision.apply or stored is None else stored.updated_at
    return FavoriteRevision(
        kind=kind,
        version=decision.version,
        deleted=decision.deleted,
        updated_at=updated,
        conflict=decision.conflict,
        **ids,
    )


async def _adopt_device(session: AsyncSession, user_id: int, device_id: str) -> None:
    """Гостевое избранное этого телефона переносится в аккаунт, если оно новее."""
    owner = _owner(user_id, device_id)
    await session.execute(
        text(
            """
            INSERT INTO favorites (device_id, stop_id, user_id, updated_at, deleted_at, version)
            SELECT :owner, stop_id, :user_id, updated_at, deleted_at, version
            FROM favorites
            WHERE device_id = :device_id AND user_id IS NULL
            ON CONFLICT (device_id, stop_id) DO UPDATE
            SET updated_at = EXCLUDED.updated_at,
                deleted_at = EXCLUDED.deleted_at,
                user_id = EXCLUDED.user_id,
                version = GREATEST(favorites.version, EXCLUDED.version) + 1
            WHERE favorites.deleted_at IS NULL
              AND favorites.updated_at < EXCLUDED.updated_at
            """
        ),
        {"owner": owner, "user_id": user_id, "device_id": device_id},
    )
    await session.execute(
        text(
            """
            INSERT INTO favorite_routes (device_id, user_id, route_id, updated_at, deleted_at, version)
            SELECT :owner, :user_id, route_id, updated_at, deleted_at, version
            FROM favorite_routes
            WHERE device_id = :device_id AND user_id IS NULL
            ON CONFLICT (device_id, route_id) DO UPDATE
            SET updated_at = EXCLUDED.updated_at,
                deleted_at = EXCLUDED.deleted_at,
                user_id = EXCLUDED.user_id,
                version = GREATEST(favorite_routes.version, EXCLUDED.version) + 1
            WHERE favorite_routes.deleted_at IS NULL
              AND favorite_routes.updated_at < EXCLUDED.updated_at
            """
        ),
        {"owner": owner, "user_id": user_id, "device_id": device_id},
    )
    await session.execute(
        text(
            """
            INSERT INTO favorite_trips (
                device_id, user_id, origin_stop_id, dest_stop_id, updated_at, deleted_at, version
            )
            SELECT :owner, :user_id, origin_stop_id, dest_stop_id, updated_at, deleted_at, version
            FROM favorite_trips
            WHERE device_id = :device_id AND user_id IS NULL
            ON CONFLICT (device_id, origin_stop_id, dest_stop_id) DO UPDATE
            SET updated_at = EXCLUDED.updated_at,
                deleted_at = EXCLUDED.deleted_at,
                user_id = EXCLUDED.user_id,
                version = GREATEST(favorite_trips.version, EXCLUDED.version) + 1
            WHERE favorite_trips.deleted_at IS NULL
              AND favorite_trips.updated_at < EXCLUDED.updated_at
            """
        ),
        {"owner": owner, "user_id": user_id, "device_id": device_id},
    )


async def _bundle(
    session: AsyncSession,
    graph: TransitGraph,
    redis,
    device_id: str,
    user_id: int | None,
    lat: float | None,
    lon: float | None,
) -> FavoriteBundle:
    owner = _owner(user_id, device_id)
    now = datetime.now(timezone.utc)
    snapshot = await load_snapshot(redis, now)
    origin = (lat, lon) if lat is not None and lon is not None else None
    stop_rows = (
        await session.execute(
            text(
                """
                SELECT s.id, s.name, s.code, f.version,
                       ST_Y(s.location::geometry) AS lat,
                       ST_X(s.location::geometry) AS lon
                FROM favorites f
                JOIN stops s ON s.id = f.stop_id
                WHERE f.device_id = :owner AND f.deleted_at IS NULL
                ORDER BY s.name
                """
            ),
            {"owner": owner},
        )
    ).mappings().all()
    stops: list[StopOut] = []
    for row in stop_rows:
        stop_lat, stop_lon = float(row["lat"]), float(row["lon"])
        distance = None if origin is None else haversine(origin, (stop_lat, stop_lon))
        stop_id = int(row["id"])
        stops.append(
            StopOut(
                id=stop_id,
                name=row["name"],
                code=row["code"],
                lat=stop_lat,
                lon=stop_lon,
                distance_m=distance,
                arrivals=predict_arrivals(graph, snapshot.vehicles, stop_id, now),
                version=int(row["version"]),
            )
        )
    seen = {stop.id for stop in stops}
    demo_ids = (
        await session.execute(
            text(
                """
                SELECT stop_id, version FROM favorites
                WHERE device_id = :owner AND deleted_at IS NULL
                """
            ),
            {"owner": owner},
        )
    ).mappings().all()
    demo_snapshot = None
    for row in demo_ids:
        stop_id = int(row["stop_id"])
        if stop_id in seen:
            continue
        stop = DEMO_GRAPH.stops.get(stop_id)
        if stop is None:
            continue
        if demo_snapshot is None:
            demo_snapshot = await load_snapshot(redis, now, key=snapshot_key("moscow"))
        distance = None if origin is None else haversine(origin, (stop.lat, stop.lon))
        stops.append(
            StopOut(
                id=stop.id,
                name=stop.name,
                code=stop.code,
                lat=stop.lat,
                lon=stop.lon,
                distance_m=distance,
                arrivals=predict_arrivals(DEMO_GRAPH, demo_snapshot.vehicles, stop.id, now),
                version=int(row["version"]),
            )
        )
    route_rows = (
        await session.execute(
            text(
                """
                SELECT r.id, r.short_name, r.long_name, r.transport_type, r.color, f.updated_at, f.version
                FROM favorite_routes f
                JOIN routes r ON r.id = f.route_id
                WHERE f.device_id = :owner AND f.deleted_at IS NULL
                ORDER BY r.short_name
                """
            ),
            {"owner": owner},
        )
    ).mappings().all()
    trip_rows = (
        await session.execute(
            text(
                """
                SELECT f.origin_stop_id, f.dest_stop_id, f.updated_at, f.version,
                       o.name AS origin_name, d.name AS dest_name
                FROM favorite_trips f
                JOIN stops o ON o.id = f.origin_stop_id
                JOIN stops d ON d.id = f.dest_stop_id
                WHERE f.device_id = :owner AND f.deleted_at IS NULL
                ORDER BY o.name, d.name
                """
            ),
            {"owner": owner},
        )
    ).mappings().all()
    return FavoriteBundle(
        stops=stops,
        routes=[
            FavoriteRouteOut(
                route_id=int(row["id"]),
                short_name=row["short_name"],
                long_name=row["long_name"],
                transport_type=row["transport_type"],
                color=row["color"],
                updated_at=row["updated_at"],
                version=int(row["version"]),
            )
            for row in route_rows
        ],
        trips=[
            FavoriteTripOut(
                origin_stop_id=int(row["origin_stop_id"]),
                dest_stop_id=int(row["dest_stop_id"]),
                origin_name=row["origin_name"],
                dest_name=row["dest_name"],
                updated_at=row["updated_at"],
                version=int(row["version"]),
            )
            for row in trip_rows
        ],
    )
