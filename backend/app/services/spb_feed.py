"""Живой GTFS-Realtime портала транспорта Санкт-Петербурга.

Машина, которая пропала из очередного ответа, не удаляется сразу: у неё
остаётся прежний observed_at, и общие правила свежести сами превращают её
в призрак. Так живой фид ведёт себя честнее, чем «мигнул и исчез».
"""

from __future__ import annotations

import asyncio
import logging
import os
import socket
from dataclasses import dataclass
from datetime import datetime, timezone
from urllib.parse import quote

import httpx
from google.transit import gtfs_realtime_pb2

from app.core.freshness import classify, is_reliable, should_publish, uncertainty_seconds
from app.domain.geometry import haversine
from app.domain.transit import TransitGraph
from app.schemas.dto import ArrivalOut, VehicleOut, VehicleSnapshot
from app.services.alerts import FeedAlerter
from app.services.feed_quality import disappearance_notice, log_feed_quality, measure_feed
from app.services.live import CHANNEL, SNAPSHOT_KEY, claim_feed_leader
from app.services.predictions import unavailable_arrivals

log = logging.getLogger(__name__)

STOPPED_AT = 1


@dataclass(frozen=True)
class RawVehicle:
    id: str
    label: str
    route_gtfs_id: str
    direction: int
    lat: float
    lon: float
    bearing: float
    speed_mps: float
    stop_gtfs_id: str | None
    dwelling: bool
    observed_at: datetime


def decode_vehicles(payload: bytes) -> list[RawVehicle]:
    feed = gtfs_realtime_pb2.FeedMessage()
    feed.ParseFromString(payload)
    header_time = _unix(feed.header.timestamp)
    vehicles: list[RawVehicle] = []
    for entity in feed.entity:
        if not entity.HasField("vehicle"):
            continue
        position = entity.vehicle.position
        if not position.latitude and not position.longitude:
            continue
        observed = _unix(entity.vehicle.timestamp) or header_time
        if observed is None:
            continue
        trip = entity.vehicle.trip
        descriptor = entity.vehicle.vehicle
        vehicles.append(
            RawVehicle(
                id=descriptor.id or entity.id,
                label=descriptor.label or descriptor.id or entity.id,
                route_gtfs_id=trip.route_id,
                direction=int(trip.direction_id or 0),
                lat=float(position.latitude),
                lon=float(position.longitude),
                bearing=float(position.bearing or 0),
                speed_mps=float(position.speed or 0),
                stop_gtfs_id=entity.vehicle.stop_id or None,
                dwelling=int(entity.vehicle.current_status or 0) == STOPPED_AT,
                observed_at=observed,
            )
        )
    return vehicles


def decode_arrivals(payload: bytes, stop_gtfs_id: str, graph: TransitGraph, now: datetime) -> list[ArrivalOut]:
    feed = gtfs_realtime_pb2.FeedMessage()
    feed.ParseFromString(payload)
    header_time = _unix(feed.header.timestamp) or now
    rows: list[ArrivalOut] = []
    for entity in feed.entity:
        if not entity.HasField("trip_update"):
            continue
        trip = entity.trip_update.trip
        route = _route(graph, trip.route_id)
        for update in entity.trip_update.stop_time_update:
            if update.stop_id != stop_gtfs_id:
                continue
            moment = _unix(update.arrival.time) or _unix(update.departure.time)
            if moment is None:
                continue
            eta = int((moment - now).total_seconds())
            if eta < -30:
                continue
            age = max(0.0, (now - header_time).total_seconds())
            freshness = classify(age)
            rows.append(
                ArrivalOut(
                    route_id=0 if route is None else route.id,
                    route_short_name=trip.route_id if route is None else route.short_name,
                    headsign=getattr(trip, "trip_headsign", "")
                    or ("" if route is None else route.headsign(int(trip.direction_id or 0))),
                    transport_type="bus" if route is None else route.transport_type,
                    color="#5E6A7D" if route is None else route.color,
                    vehicle_id=entity.trip_update.vehicle.id or None,
                    eta_seconds=max(0, eta),
                    uncertainty_seconds=uncertainty_seconds(age),
                    freshness=freshness,
                    observed_at=header_time,
                    reliable=is_reliable(freshness),
                    dwelling=eta <= 20,
                    message=None if is_reliable(freshness) else "Прогноз портала уже несвежий",
                )
            )
    rows.sort(key=lambda item: item.eta_seconds if item.eta_seconds is not None else 10**9)
    return rows[:8]


def to_public(raw: RawVehicle, graph: TransitGraph, now: datetime) -> VehicleOut:
    route = _route(graph, raw.route_gtfs_id)
    stop_id = graph.stops_by_gtfs.get(raw.stop_gtfs_id or "")
    stop = None if stop_id is None else graph.stops.get(stop_id)
    age = max(0.0, (now - raw.observed_at).total_seconds())
    freshness = classify(age)
    return VehicleOut(
        id=f"spb-{raw.id}",
        route_id=0 if route is None else route.id,
        route_short_name=raw.route_gtfs_id if route is None else route.short_name,
        headsign="" if route is None else route.headsign(raw.direction),
        transport_type="bus" if route is None else route.transport_type,
        color="#5E6A7D" if route is None else route.color,
        lat=raw.lat,
        lon=raw.lon,
        bearing=raw.bearing,
        speed_mps=raw.speed_mps,
        direction=raw.direction,
        distance_along_m=0,
        next_stop_id=None if stop is None else stop.id,
        next_stop_name=None if stop is None else stop.name,
        dwelling=raw.dwelling,
        dwell_seconds_left=0,
        observed_at=raw.observed_at,
        age_seconds=round(age, 1),
        freshness=freshness,
        ghost=freshness == "lost",
        telemetry_gap=False,
    )


def merge_positions(
    previous: dict[str, VehicleOut],
    updates: list[VehicleOut],
    now: datetime,
) -> dict[str, VehicleOut]:
    merged = dict(previous)
    for vehicle in updates:
        merged[vehicle.id] = vehicle
    kept: dict[str, VehicleOut] = {}
    for vehicle_id, vehicle in merged.items():
        age = (now - vehicle.observed_at).total_seconds()
        if should_publish(age):
            freshness = classify(age)
            kept[vehicle_id] = vehicle.model_copy(
                update={
                    "age_seconds": round(max(0.0, age), 1),
                    "freshness": freshness,
                    "ghost": freshness == "lost",
                }
            )
    return kept


def snapshot_from(vehicles: dict[str, VehicleOut], now: datetime, *, degraded: bool, message: str | None) -> VehicleSnapshot:
    return VehicleSnapshot(
        server_time=now,
        generated_at=now,
        degraded=degraded,
        message=message,
        vehicles=list(vehicles.values()),
    )


def nearby_preview(graph: TransitGraph, vehicles: list[VehicleOut], stop_id: int, now: datetime) -> list[ArrivalOut]:
    stop = graph.stops.get(stop_id)
    route_ids = set(graph.routes_by_stop.get(stop_id, []))
    if stop is None or not route_ids:
        return []
    best: VehicleOut | None = None
    best_distance = 10**12
    for vehicle in vehicles:
        if vehicle.route_id not in route_ids or vehicle.ghost:
            continue
        distance = haversine((stop.lat, stop.lon), (vehicle.lat, vehicle.lon))
        if distance < best_distance:
            best_distance = distance
            best = vehicle
    if best is None or best_distance > 2500:
        return unavailable_arrivals(graph, stop_id, "Рядом нет свежей машины на маршруте")
    route = graph.routes[best.route_id]
    age = max(0.0, (now - best.observed_at).total_seconds())
    freshness = classify(age)
    return [
        ArrivalOut(
            route_id=route.id,
            route_short_name=route.short_name,
            headsign=best.headsign or route.headsign(best.direction),
            transport_type=route.transport_type,
            color=route.color,
            vehicle_id=best.id,
            eta_seconds=None,
            uncertainty_seconds=uncertainty_seconds(age),
            freshness=freshness,
            observed_at=best.observed_at,
            reliable=False,
            dwelling=best.dwelling and best_distance < 80,
            message=f"На линии, около {int(best_distance)} м от остановки",
        )
    ]


class SpbClient:
    def __init__(self, base_url: str, bboxes: list[str]) -> None:
        self.base_url = base_url.rstrip("/")
        self.bboxes = bboxes
        self._client = httpx.AsyncClient(
            timeout=20.0,
            verify=False,
            headers={"User-Agent": "SmartTransit/0.1"},
            follow_redirects=True,
        )

    async def aclose(self) -> None:
        await self._client.aclose()

    async def vehicle_payloads(self) -> list[bytes]:
        payloads: list[bytes] = []
        for bbox in self.bboxes:
            url = (
                f"{self.base_url}/vehicle?bbox={quote(bbox, safe=',')}"
                "&transports=bus,trolley,tram"
            )
            response = await self._client.get(url)
            response.raise_for_status()
            payloads.append(response.content)
        return payloads

    async def stop_forecast(self, stop_gtfs_id: str) -> bytes:
        url = f"{self.base_url}/stopforecast?stopID={quote(stop_gtfs_id)}"
        response = await self._client.get(url)
        response.raise_for_status()
        return response.content


class SpbFeed:
    def __init__(self, graph: TransitGraph, redis, client: SpbClient, poll_seconds: float) -> None:
        self.graph = graph
        self.redis = redis
        self.client = client
        self.poll_seconds = poll_seconds
        self.vehicles: dict[str, VehicleOut] = {}
        self._stop = asyncio.Event()
        self._online: int | None = None
        self._peak: int | None = None
        self._notice: str | None = None
        self._holder = f"{socket.gethostname()}:{os.getpid()}"
        self._alerts = FeedAlerter()

    def stop(self) -> None:
        self._stop.set()

    def _watch_count(self, online: int) -> str | None:
        # Пик держим, пока просадка не закончилась, иначе предупреждение погаснет на следующем цикле.
        if self._notice is None:
            baseline = self._online if self._online is not None else online
            if baseline >= 40 and online < baseline * 0.6:
                self._peak = baseline
                self._notice = disappearance_notice(baseline, online)
        elif self._peak is not None and online >= self._peak * 0.9:
            self._notice = None
            self._peak = None
        self._online = online
        return self._notice

    async def run(self) -> None:
        log.info("spb feed started, bboxes=%s", len(self.client.bboxes))
        while not self._stop.is_set():
            await self._tick()
            try:
                await asyncio.wait_for(self._stop.wait(), timeout=self.poll_seconds)
            except asyncio.TimeoutError:
                continue

    async def _tick(self) -> None:
        # Второй процесс с тем же Redis не должен опрашивать портал параллельно.
        if not await claim_feed_leader(self.redis, self._holder):
            log.info("feed poll skipped, leader is another instance")
            return
        now = datetime.now(timezone.utc)
        degraded = False
        message = None
        try:
            payloads = await self.client.vehicle_payloads()
            updates: list[VehicleOut] = []
            for payload in payloads:
                for raw in decode_vehicles(payload):
                    updates.append(to_public(raw, self.graph, now))
            self.vehicles = merge_positions(self.vehicles, updates, now)
            if not updates:
                degraded = True
                message = "Портал не прислал машины в этом цикле"
        except Exception:
            log.exception("spb vehicle poll failed")
            degraded = True
            message = "Живой фид не ответил. Показаны последние координаты"
            self.vehicles = merge_positions(self.vehicles, [], now)
        vehicles = list(self.vehicles.values())
        online = sum(1 for vehicle in vehicles if is_reliable(vehicle.freshness))
        self._notice = self._watch_count(online)
        snapshot = snapshot_from(self.vehicles, now, degraded=degraded, message=message)
        feed_status = measure_feed(
            vehicles,
            routes_total=len(self.graph.routes),
            now=now,
            degraded=degraded,
            message=message,
            notice=self._notice,
        )
        log_feed_quality(feed_status)
        await self._alerts.observe(feed_status)
        snapshot = snapshot.model_copy(update={"feed": feed_status})
        raw = snapshot.model_dump_json()
        await self.redis.set(SNAPSHOT_KEY, raw)
        await self.redis.publish(CHANNEL, raw)

    async def arrivals_for(self, stop_id: int) -> list[ArrivalOut]:
        now = datetime.now(timezone.utc)
        stop = self.graph.stops.get(stop_id)
        if stop is None or not stop.gtfs_id:
            return unavailable_arrivals(self.graph, stop_id, "Для остановки нет идентификатора фида")
        try:
            payload = await self.client.stop_forecast(stop.gtfs_id)
        except Exception:
            log.exception("stop forecast failed for %s", stop.gtfs_id)
            preview = nearby_preview(self.graph, list(self.vehicles.values()), stop_id, now)
            if preview:
                return preview
            return unavailable_arrivals(self.graph, stop_id, "Прогноз портала сейчас недоступен")
        rows = decode_arrivals(payload, stop.gtfs_id, self.graph, now)
        if rows:
            return rows
        return unavailable_arrivals(self.graph, stop_id, "Портал не дал прогноз по этой остановке")


def _route(graph: TransitGraph, gtfs_id: str):
    route_id = graph.routes_by_gtfs.get(gtfs_id)
    if route_id is None:
        return None
    return graph.routes.get(route_id)


def _unix(value: int) -> datetime | None:
    if not value:
        return None
    return datetime.fromtimestamp(int(value), tz=timezone.utc)
