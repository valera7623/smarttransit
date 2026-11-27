"""Движение демо-транспорта и публикация только того, что «видит» телеметрия.

Вторая машина автобуса 12 и трамвая Т1 периодически замолкает.
Опубликованная точка замирает, возраст растёт, маркер тускнеет и
становится призраком — вместо того чтобы мигнуть и исчезнуть.
"""

from __future__ import annotations

import asyncio
import logging
import math
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone

from redis.asyncio import Redis

from app.core.freshness import classify, should_publish
from app.domain.transit import RoutePattern, TransitGraph
from app.schemas.dto import VehicleOut, VehicleSnapshot
from app.services.feed_quality import measure_feed
from app.domain.geometry import point_at
from app.services.predictions import next_stop

log = logging.getLogger(__name__)

DWELL_S = 18.0
TERMINUS_DWELL_S = 22.0

# (visible_s, silent_s) для второй машины выбранных маршрутов.
DROPOUTS: dict[str, tuple[float, float]] = {
    "12": (75.0, 40.0),
    "Т1": (70.0, 130.0),
}


@dataclass
class VehicleState:
    id: str
    route_id: int
    direction: int
    distance_along_m: float
    cruise_speed_mps: float
    speed_current: float
    observed_at: datetime
    reporting: bool = True
    phase_s: float = 0.0
    visible_s: float | None = None
    silent_s: float | None = None
    dwelling_until: datetime | None = None
    reverse_after_dwell: bool = False
    pub_lat: float = 0.0
    pub_lon: float = 0.0
    pub_bearing: float = 0.0
    pub_speed: float = 0.0
    pub_direction: int = 0
    pub_distance: float = 0.0
    pub_dwelling: bool = False
    pub_dwell_left: int = 0


def step_vehicle(state: VehicleState, route: RoutePattern, dt: float, now: datetime) -> None:
    dt = max(0.0, dt)
    _advance_telemetry(state, dt)
    geometry = route.geometry(state.direction)

    if state.dwelling_until is not None:
        if now < state.dwelling_until:
            state.speed_current = 0.0
            _sync_public(state, route, now)
            return
        reverse = state.reverse_after_dwell
        state.dwelling_until = None
        state.reverse_after_dwell = False
        if reverse:
            state.direction = 1 - state.direction
            state.distance_along_m = 0.0
            geometry = route.geometry(state.direction)

    speed = state.cruise_speed_mps
    target = state.distance_along_m + speed * dt
    hit = _next_hit(geometry, state.distance_along_m, target)
    if hit is None:
        if geometry.length_m > 0 and target >= geometry.length_m:
            state.distance_along_m = geometry.length_m
            state.dwelling_until = now + timedelta(seconds=TERMINUS_DWELL_S)
            state.reverse_after_dwell = True
            state.speed_current = 0.0
        else:
            state.distance_along_m = target
            state.speed_current = speed
    else:
        stop_distance, is_last = hit
        state.distance_along_m = stop_distance
        state.speed_current = 0.0
        state.reverse_after_dwell = is_last
        dwell = TERMINUS_DWELL_S if is_last else DWELL_S
        state.dwelling_until = now + timedelta(seconds=dwell)

    _sync_public(state, route, now)


def project_vehicle(state: VehicleState, graph: TransitGraph, now: datetime) -> VehicleOut | None:
    age = max(0.0, (now - state.observed_at).total_seconds())
    if not should_publish(age):
        return None
    route = graph.routes[state.route_id]
    freshness = classify(age)
    upcoming = next_stop(
        graph,
        route,
        state.pub_direction,
        state.pub_distance,
        state.pub_dwelling,
    )
    return VehicleOut(
        id=state.id,
        route_id=route.id,
        route_short_name=route.short_name,
        headsign=route.headsign(state.pub_direction),
        transport_type=route.transport_type,
        color=route.color,
        lat=state.pub_lat,
        lon=state.pub_lon,
        bearing=state.pub_bearing,
        speed_mps=state.pub_speed,
        direction=state.pub_direction,
        distance_along_m=state.pub_distance,
        next_stop_id=None if upcoming is None else upcoming.id,
        next_stop_name=None if upcoming is None else upcoming.name,
        dwelling=state.pub_dwelling,
        dwell_seconds_left=state.pub_dwell_left,
        observed_at=state.observed_at,
        age_seconds=round(age, 1),
        freshness=freshness,
        ghost=freshness == "lost",
        telemetry_gap=state.visible_s is not None,
    )


def spawn_fleet(graph: TransitGraph, now: datetime) -> list[VehicleState]:
    vehicles: list[VehicleState] = []
    plan = (
        (0, 0.22, 0, 6.6),
        (1, 0.30, 1, 8.0),
    )
    for route in graph.routes.values():
        for index, fraction, direction, speed in plan:
            vehicles.append(_spawn(route, index, fraction, direction, speed, now))
    return vehicles


class Simulator:
    def __init__(
        self,
        graph: TransitGraph,
        redis: Redis,
        tick_seconds: float = 1.0,
        snapshot_key: str = "vehicles:snapshot",
        channel: str = "vehicles:updates",
    ) -> None:
        self.graph = graph
        self.redis = redis
        self.tick_seconds = tick_seconds
        self.snapshot_key = snapshot_key
        self.channel = channel
        self.vehicles = spawn_fleet(graph, datetime.now(timezone.utc))
        self._stop = asyncio.Event()
        self._last = datetime.now(timezone.utc)

    def stop(self) -> None:
        self._stop.set()

    async def run(self) -> None:
        log.info("simulator started, vehicles=%s", len(self.vehicles))
        while not self._stop.is_set():
            try:
                await self._tick()
            except asyncio.CancelledError:
                raise
            except Exception:
                log.exception("simulator tick failed")
                await asyncio.sleep(1)

    async def _tick(self) -> None:
        now = datetime.now(timezone.utc)
        dt = min(2.0, max(0.0, (now - self._last).total_seconds()))
        self._last = now
        for state in self.vehicles:
            step_vehicle(state, self.graph.routes[state.route_id], dt, now)
        await self._publish(now)
        try:
            await asyncio.wait_for(self._stop.wait(), timeout=self.tick_seconds)
        except asyncio.TimeoutError:
            return

    async def _publish(self, now: datetime) -> None:
        vehicles = [
            public
            for state in self.vehicles
            if (public := project_vehicle(state, self.graph, now)) is not None
        ]
        snapshot = VehicleSnapshot(
            server_time=now,
            generated_at=now,
            vehicles=vehicles,
            feed=measure_feed(vehicles, routes_total=len(self.graph.routes), now=now),
        )
        raw = snapshot.model_dump_json()
        await self.redis.set(self.snapshot_key, raw)
        await self.redis.publish(self.channel, raw)


def _spawn(
    route: RoutePattern,
    index: int,
    fraction: float,
    direction: int,
    speed: float,
    now: datetime,
) -> VehicleState:
    geometry = route.geometry(direction)
    distance = geometry.length_m * fraction
    suffix = "a" if index == 0 else "b"
    state = VehicleState(
        id=f"{route.transport_type}-{route.short_name}-{suffix}",
        route_id=route.id,
        direction=direction,
        distance_along_m=distance,
        cruise_speed_mps=speed,
        speed_current=speed,
        observed_at=now,
    )
    dropout = DROPOUTS.get(route.short_name) if index == 1 else None
    if dropout is not None:
        state.visible_s, state.silent_s = dropout
        # Старт уже в обрыве, чтобы деградация была видна без ожидания цикла.
        state.reporting = False
        if route.short_name == "12":
            state.phase_s = 5
            state.observed_at = now - timedelta(seconds=20)
        else:
            state.phase_s = 10
            state.observed_at = now - timedelta(seconds=100)
    _sync_public(state, route, now, force=True)
    # Повторно фиксируем «старый» timestamp: force-sync только что его обновил.
    if dropout is not None and route.short_name == "12":
        state.observed_at = now - timedelta(seconds=20)
        state.reporting = False
    elif dropout is not None:
        state.observed_at = now - timedelta(seconds=100)
        state.reporting = False
    return state


def _advance_telemetry(state: VehicleState, dt: float) -> None:
    if state.visible_s is None or state.silent_s is None:
        state.reporting = True
        return
    was = state.reporting
    state.phase_s += dt
    limit = state.visible_s if state.reporting else state.silent_s
    if state.phase_s >= limit:
        state.phase_s = 0.0
        state.reporting = not state.reporting
        if was != state.reporting:
            log.info("telemetry %s reporting=%s", state.id, state.reporting)


def _sync_public(state: VehicleState, route: RoutePattern, now: datetime, force: bool = False) -> None:
    if not state.reporting and not force:
        return
    geometry = route.geometry(state.direction)
    lat, lon, bearing = point_at(geometry.points, geometry.cumulative_m, state.distance_along_m)
    dwell_left = 0
    if state.dwelling_until is not None and now < state.dwelling_until:
        dwell_left = int(math.ceil((state.dwelling_until - now).total_seconds()))
    state.pub_lat = lat
    state.pub_lon = lon
    state.pub_bearing = bearing
    state.pub_speed = 0.0 if dwell_left else state.speed_current
    state.pub_direction = state.direction
    state.pub_distance = state.distance_along_m
    state.pub_dwelling = dwell_left > 0
    state.pub_dwell_left = dwell_left
    state.observed_at = now


def _next_hit(
    geometry,
    start: float,
    end: float,
) -> tuple[float, bool] | None:
    """Ближайшая остановка строго впереди, если целевая дистанция её покрывает."""
    last_index = len(geometry.stop_ids) - 1
    for index, stop_distance in enumerate(geometry.cumulative_m):
        if stop_distance <= start + 0.5:
            continue
        if stop_distance <= end + 0.01:
            return stop_distance, index == last_index
    return None
