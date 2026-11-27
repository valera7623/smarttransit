"""Избранное остановок, маршрутов и поездок.

Правка с более поздним updated_at побеждает. Удаление не стирает строку,
чтобы другой телефон не вернул её более старым «добавить».
"""

from datetime import datetime, timezone

from fastapi import APIRouter, HTTPException, Query
from pydantic import BaseModel, Field
from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

from app.api.deps import DeviceDep, GraphDep, RedisDep, SessionDep, UserDep
from app.domain.geometry import haversine
from app.domain.transit import TransitGraph
from app.schemas.dto import FavoriteBundle, FavoriteChange, FavoriteRouteOut, FavoriteTripOut, StopOut
from app.services.accounts import incoming_wins
from app.services.cities import snapshot_key
from app.services.demo_city import DEMO_GRAPH
from app.services.live import load_snapshot
from app.services.predictions import predict_arrivals

router = APIRouter(prefix="/favorites", tags=["favorites"])


class StopChange(BaseModel):
    stop_id: int
    updated_at: datetime
    deleted: bool = False


class RouteChange(BaseModel):
    route_id: int
    updated_at: datetime
    deleted: bool = False


class TripChange(BaseModel):
    origin_stop_id: int
    dest_stop_id: int
    updated_at: datetime
    deleted: bool = False


class SyncBody(BaseModel):
    stops: list[StopChange] = Field(default_factory=list)
    routes: list[RouteChange] = Field(default_factory=list)
    trips: list[TripChange] = Field(default_factory=list)


def _owner(user_id: int | None, device_id: str) -> str:
    return f"user:{user_id}" if user_id is not None else device_id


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
    if user_id is not None:
        await _adopt_device(session, user_id, device_id)
    owner = _owner(user_id, device_id)
    for change in body.stops:
        if change.stop_id not in graph.stops:
            continue
        await _merge_stop(session, owner, user_id, change)
    for change in body.routes:
        if change.route_id not in graph.routes:
            continue
        await _merge_route(session, owner, user_id, change)
    for change in body.trips:
        if change.origin_stop_id not in graph.stops or change.dest_stop_id not in graph.stops:
            continue
        if change.origin_stop_id == change.dest_stop_id:
            continue
        await _merge_trip(session, owner, user_id, change)
    await session.commit()
    return await _bundle(session, graph, redis, device_id, user_id, lat, lon)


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


async def _merge_stop(session: AsyncSession, owner: str, user_id: int | None, change: StopChange) -> None:
    current = (
        await session.execute(
            text("SELECT updated_at FROM favorites WHERE device_id = :device_id AND stop_id = :stop_id"),
            {"device_id": owner, "stop_id": change.stop_id},
        )
    ).scalar()
    if not incoming_wins(_aware(change.updated_at), current):
        return
    await session.execute(
        text(
            """
            INSERT INTO favorites (device_id, stop_id, user_id, updated_at, deleted_at)
            VALUES (:device_id, :stop_id, :user_id, :updated_at, :deleted_at)
            ON CONFLICT (device_id, stop_id) DO UPDATE
            SET user_id = EXCLUDED.user_id,
                updated_at = EXCLUDED.updated_at,
                deleted_at = EXCLUDED.deleted_at
            """
        ),
        {
            "device_id": owner,
            "stop_id": change.stop_id,
            "user_id": user_id,
            "updated_at": _aware(change.updated_at),
            "deleted_at": _aware(change.updated_at) if change.deleted else None,
        },
    )


async def _merge_route(session: AsyncSession, owner: str, user_id: int | None, change: RouteChange) -> None:
    current = (
        await session.execute(
            text("SELECT updated_at FROM favorite_routes WHERE device_id = :device_id AND route_id = :route_id"),
            {"device_id": owner, "route_id": change.route_id},
        )
    ).scalar()
    if not incoming_wins(_aware(change.updated_at), current):
        return
    await session.execute(
        text(
            """
            INSERT INTO favorite_routes (device_id, user_id, route_id, updated_at, deleted_at)
            VALUES (:device_id, :user_id, :route_id, :updated_at, :deleted_at)
            ON CONFLICT (device_id, route_id) DO UPDATE
            SET user_id = EXCLUDED.user_id,
                updated_at = EXCLUDED.updated_at,
                deleted_at = EXCLUDED.deleted_at
            """
        ),
        {
            "device_id": owner,
            "user_id": user_id,
            "route_id": change.route_id,
            "updated_at": _aware(change.updated_at),
            "deleted_at": _aware(change.updated_at) if change.deleted else None,
        },
    )


async def _merge_trip(session: AsyncSession, owner: str, user_id: int | None, change: TripChange) -> None:
    current = (
        await session.execute(
            text(
                """
                SELECT updated_at FROM favorite_trips
                WHERE device_id = :device_id
                  AND origin_stop_id = :origin_stop_id
                  AND dest_stop_id = :dest_stop_id
                """
            ),
            {
                "device_id": owner,
                "origin_stop_id": change.origin_stop_id,
                "dest_stop_id": change.dest_stop_id,
            },
        )
    ).scalar()
    if not incoming_wins(_aware(change.updated_at), current):
        return
    await session.execute(
        text(
            """
            INSERT INTO favorite_trips (device_id, user_id, origin_stop_id, dest_stop_id, updated_at, deleted_at)
            VALUES (:device_id, :user_id, :origin_stop_id, :dest_stop_id, :updated_at, :deleted_at)
            ON CONFLICT (device_id, origin_stop_id, dest_stop_id) DO UPDATE
            SET user_id = EXCLUDED.user_id,
                updated_at = EXCLUDED.updated_at,
                deleted_at = EXCLUDED.deleted_at
            """
        ),
        {
            "device_id": owner,
            "user_id": user_id,
            "origin_stop_id": change.origin_stop_id,
            "dest_stop_id": change.dest_stop_id,
            "updated_at": _aware(change.updated_at),
            "deleted_at": _aware(change.updated_at) if change.deleted else None,
        },
    )


async def _adopt_device(session: AsyncSession, user_id: int, device_id: str) -> None:
    """Гостевое избранное этого телефона переносится в аккаунт, если оно новее."""
    owner = _owner(user_id, device_id)
    await session.execute(
        text(
            """
            INSERT INTO favorites (device_id, stop_id, user_id, updated_at, deleted_at)
            SELECT :owner, stop_id, :user_id, updated_at, deleted_at
            FROM favorites
            WHERE device_id = :device_id AND user_id IS NULL
            ON CONFLICT (device_id, stop_id) DO UPDATE
            SET updated_at = EXCLUDED.updated_at,
                deleted_at = EXCLUDED.deleted_at,
                user_id = EXCLUDED.user_id
            WHERE favorites.updated_at < EXCLUDED.updated_at
            """
        ),
        {"owner": owner, "user_id": user_id, "device_id": device_id},
    )
    await session.execute(
        text(
            """
            INSERT INTO favorite_routes (device_id, user_id, route_id, updated_at, deleted_at)
            SELECT :owner, :user_id, route_id, updated_at, deleted_at
            FROM favorite_routes
            WHERE device_id = :device_id AND user_id IS NULL
            ON CONFLICT (device_id, route_id) DO UPDATE
            SET updated_at = EXCLUDED.updated_at,
                deleted_at = EXCLUDED.deleted_at,
                user_id = EXCLUDED.user_id
            WHERE favorite_routes.updated_at < EXCLUDED.updated_at
            """
        ),
        {"owner": owner, "user_id": user_id, "device_id": device_id},
    )
    await session.execute(
        text(
            """
            INSERT INTO favorite_trips (
                device_id, user_id, origin_stop_id, dest_stop_id, updated_at, deleted_at
            )
            SELECT :owner, :user_id, origin_stop_id, dest_stop_id, updated_at, deleted_at
            FROM favorite_trips
            WHERE device_id = :device_id AND user_id IS NULL
            ON CONFLICT (device_id, origin_stop_id, dest_stop_id) DO UPDATE
            SET updated_at = EXCLUDED.updated_at,
                deleted_at = EXCLUDED.deleted_at,
                user_id = EXCLUDED.user_id
            WHERE favorite_trips.updated_at < EXCLUDED.updated_at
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
                SELECT s.id, s.name, s.code,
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
            )
        )
    seen = {stop.id for stop in stops}
    demo_ids = (
        await session.execute(
            text(
                """
                SELECT stop_id FROM favorites
                WHERE device_id = :owner AND deleted_at IS NULL
                """
            ),
            {"owner": owner},
        )
    ).scalars().all()
    demo_snapshot = None
    for stop_id in demo_ids:
        if int(stop_id) in seen:
            continue
        stop = DEMO_GRAPH.stops.get(int(stop_id))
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
            )
        )
    route_rows = (
        await session.execute(
            text(
                """
                SELECT r.id, r.short_name, r.long_name, r.transport_type, r.color, f.updated_at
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
                SELECT f.origin_stop_id, f.dest_stop_id, f.updated_at,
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
            )
            for row in trip_rows
        ],
    )
