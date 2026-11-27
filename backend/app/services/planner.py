"""Поиск поездки по остановкам GTFS и пешим пересадкам.

Это не автомобильный граф улиц: пешком считаем прямое расстояние, а посадка
идёт по трассе маршрута. Если в GTFS есть shape, участок поездки рисуется
по улице, а не отрезком между остановками.
"""

from __future__ import annotations

import heapq
from dataclasses import dataclass, field
from datetime import datetime, timezone
from zoneinfo import ZoneInfo

from app.domain.geometry import haversine
from app.domain.transit import RoutePattern, TransitGraph
from app.schemas.dto import ItineraryOut, MapCenter, TripLegOut

_CITY = ZoneInfo("Europe/Moscow")

WALK_MPS = 1.25
RIDE_MPS = 6.5
MAX_TRANSFER_M = 420
MAX_ACCESS_M = 900
MAX_LEGS = 8


@dataclass(frozen=True)
class _Ride:
    route_id: int
    to_stop: int
    meters: float


@dataclass
class _Step:
    kind: str
    stop_id: int
    route_id: int = 0
    meters: float = 0


@dataclass
class _Network:
    rides: dict[int, list[_Ride]] = field(default_factory=dict)
    walks: dict[int, list[tuple[int, float]]] = field(default_factory=dict)


def build_network(graph: TransitGraph) -> _Network:
    network = _Network()
    for route in graph.routes.values():
        stops = route.stops
        for index in range(len(stops) - 1):
            start = stops[index]
            end = stops[index + 1]
            meters = haversine((start.lat, start.lon), (end.lat, end.lon))
            network.rides.setdefault(start.id, []).append(_Ride(route.id, end.id, meters))
    cells: dict[tuple[int, int], list[int]] = {}
    for stop in graph.stops.values():
        cells.setdefault((_cell(stop.lat), _cell(stop.lon)), []).append(stop.id)
    for stop in graph.stops.values():
        lat_cell, lon_cell = _cell(stop.lat), _cell(stop.lon)
        neighbors: list[tuple[int, float]] = []
        for dlat in (-1, 0, 1):
            for dlon in (-1, 0, 1):
                for other_id in cells.get((lat_cell + dlat, lon_cell + dlon), []):
                    if other_id == stop.id:
                        continue
                    other = graph.stops[other_id]
                    meters = haversine((stop.lat, stop.lon), (other.lat, other.lon))
                    if meters <= MAX_TRANSFER_M:
                        neighbors.append((other_id, meters))
        network.walks[stop.id] = neighbors
    return network


def traffic(moment: datetime) -> tuple[float, int, str]:
    """Скорость и запас на посадку зависят от часа. Ночью рейсы реже, в пик — медленнее."""
    local = moment.astimezone(_CITY)
    if local.weekday() < 5 and local.hour in (7, 8, 9, 16, 17, 18):
        return 4.6, 90, "Час пик: к времени добавлена типичная задержка"
    if local.hour < 6:
        return 7.2, 180, "Ночью рейсы реже, отправление может сдвинуться"
    return RIDE_MPS, 0, ""


def plan_trip(
    graph: TransitGraph,
    network: _Network,
    origin_lat: float,
    origin_lon: float,
    dest_lat: float,
    dest_lon: float,
    *,
    origin_stop_id: int | None = None,
    dest_stop_id: int | None = None,
    when: datetime | None = None,
) -> list[ItineraryOut]:
    moment = when or datetime.now(timezone.utc)
    ride_mps, board_extra, _note = traffic(moment)
    found: list[ItineraryOut] = []
    seen: set[tuple] = set()
    # Третий профиль дороже считает пешком, поэтому в выдаче появляется вариант короче пешком.
    for penalty, walk_factor in ((180, 1.0), (480, 1.0), (200, 1.65)):
        itinerary = _search(
            graph,
            network,
            origin_lat,
            origin_lon,
            dest_lat,
            dest_lon,
            penalty,
            origin_stop_id,
            dest_stop_id,
            ride_mps=ride_mps,
            walk_factor=walk_factor,
            board_extra=board_extra,
        )
        if itinerary is None:
            continue
        signature = tuple(
            (leg.mode, leg.route_id, leg.from_stop_id, leg.to_stop_id) for leg in itinerary.legs
        )
        if signature in seen:
            continue
        seen.add(signature)
        found.append(itinerary)
    return annotate_itineraries(found, moment)


def slice_shape(
    shape: list[tuple[float, float]],
    start: tuple[float, float],
    end: tuple[float, float],
) -> list[tuple[float, float]]:
    if len(shape) < 2:
        return [start, end]
    first = _nearest_index(shape, start)
    last = _nearest_index(shape, end)
    if first == last:
        return [start, end]
    piece = shape[first : last + 1] if first < last else list(reversed(shape[last : first + 1]))
    return [start, *piece, end]


def _search(
    graph: TransitGraph,
    network: _Network,
    origin_lat: float,
    origin_lon: float,
    dest_lat: float,
    dest_lon: float,
    board_penalty: int,
    origin_stop_id: int | None,
    dest_stop_id: int | None,
    ride_mps: float = RIDE_MPS,
    walk_factor: float = 1.0,
    board_extra: int = 0,
) -> ItineraryOut | None:
    access = _portals(graph, origin_lat, origin_lon, origin_stop_id)
    egress = {stop_id: meters for stop_id, meters in _portals(graph, dest_lat, dest_lon, dest_stop_id)}
    if not access or not egress:
        return None
    best: dict[tuple[int, int], float] = {}
    prev: dict[tuple[int, int], _Step | None] = {}
    heap: list[tuple[float, int, int]] = []
    for stop_id, meters in access:
        state = (stop_id, 0)
        cost = meters / WALK_MPS * walk_factor
        best[state] = cost
        prev[state] = _Step("access", stop_id, meters=meters)
        heapq.heappush(heap, (cost, stop_id, 0))
    goal: tuple[int, int] | None = None
    goal_cost = 10**12
    pops = 0
    while heap:
        pops += 1
        if pops > 80000:
            break
        cost, stop_id, route_id = heapq.heappop(heap)
        state = (stop_id, route_id)
        if cost > best.get(state, 10**12) + 0.1:
            continue
        if stop_id in egress:
            total = cost + egress[stop_id] / WALK_MPS * walk_factor
            if total < goal_cost:
                goal_cost = total
                goal = state
        if route_id == 0:
            for ride in network.rides.get(stop_id, []):
                _relax(
                    heap,
                    best,
                    prev,
                    cost + board_penalty + board_extra + ride.meters / ride_mps,
                    ride.to_stop,
                    ride.route_id,
                    _Step("board", stop_id, ride.route_id, ride.meters),
                )
            for other_id, meters in network.walks.get(stop_id, []):
                _relax(
                    heap,
                    best,
                    prev,
                    cost + meters / WALK_MPS * walk_factor,
                    other_id,
                    0,
                    _Step("walk", stop_id, meters=meters),
                )
        else:
            for ride in network.rides.get(stop_id, []):
                if ride.route_id != route_id:
                    continue
                _relax(
                    heap,
                    best,
                    prev,
                    cost + ride.meters / ride_mps,
                    ride.to_stop,
                    route_id,
                    _Step("ride", stop_id, route_id, ride.meters),
                )
            _relax(heap, best, prev, cost + 20, stop_id, 0, _Step("alight", stop_id, route_id))
    if goal is None:
        return None
    return _itinerary(
        graph,
        prev,
        goal,
        origin_lat,
        origin_lon,
        dest_lat,
        dest_lon,
        egress[goal[0]],
        ride_mps=ride_mps,
        board_extra=board_extra,
    )


def _relax(heap, best, prev, cost, stop_id, route_id, step: _Step) -> None:
    if cost > 3 * 3600:
        return
    state = (stop_id, route_id)
    if cost + 1 >= best.get(state, 10**12):
        return
    best[state] = cost
    prev[state] = step
    heapq.heappush(heap, (cost, stop_id, route_id))


def _itinerary(
    graph: TransitGraph,
    prev: dict[tuple[int, int], _Step | None],
    goal: tuple[int, int],
    origin_lat: float,
    origin_lon: float,
    dest_lat: float,
    dest_lon: float,
    egress_m: float,
    ride_mps: float = RIDE_MPS,
    board_extra: int = 0,
) -> ItineraryOut:
    states: list[tuple[int, int]] = []
    cursor: tuple[int, int] | None = goal
    guard = 0
    while cursor is not None and guard < 400:
        states.append(cursor)
        step = prev.get(cursor)
        if step is None or step.kind == "access":
            break
        if step.kind in ("board", "walk"):
            cursor = (step.stop_id, 0)
        elif step.kind == "ride":
            cursor = (step.stop_id, step.route_id)
        else:
            cursor = (step.stop_id, step.route_id)
        guard += 1
    states.reverse()
    legs: list[TripLegOut] = []
    first_stop = graph.stops[states[0][0]]
    access_m = haversine((origin_lat, origin_lon), (first_stop.lat, first_stop.lon))
    if access_m > 30:
        legs.append(_walk_leg(origin_lat, origin_lon, first_stop.lat, first_stop.lon, "Старт", first_stop.name, access_m))
    ride_stops: list[int] = []
    ride_route = 0
    ride_meters = 0.0

    def flush_ride() -> None:
        nonlocal ride_stops, ride_route, ride_meters
        if ride_route and len(ride_stops) >= 2:
            legs.append(_ride_leg(graph, ride_route, ride_stops, ride_meters, ride_mps, board_extra))
        ride_stops = []
        ride_route = 0
        ride_meters = 0.0

    for state in states[1:]:
        step = prev[state]
        if step.kind == "walk":
            flush_ride()
            start = graph.stops[step.stop_id]
            end = graph.stops[state[0]]
            legs.append(_walk_leg(start.lat, start.lon, end.lat, end.lon, start.name, end.name, step.meters))
        elif step.kind == "board":
            flush_ride()
            ride_route = step.route_id
            ride_stops = [step.stop_id, state[0]]
            ride_meters = step.meters
        elif step.kind == "ride" and step.route_id == ride_route:
            ride_stops.append(state[0])
            ride_meters += step.meters
        elif step.kind == "alight":
            flush_ride()
    flush_ride()
    last_stop = graph.stops[goal[0]]
    if egress_m > 30:
        legs.append(_walk_leg(last_stop.lat, last_stop.lon, dest_lat, dest_lon, last_stop.name, "Финиш", egress_m))
    ride_seconds = sum(leg.duration_seconds for leg in legs if leg.mode == "ride")
    walk_seconds = sum(leg.duration_seconds for leg in legs if leg.mode == "walk")
    transfers = max(0, sum(1 for leg in legs if leg.mode == "ride") - 1)
    return ItineraryOut(
        duration_seconds=ride_seconds + walk_seconds,
        walk_seconds=walk_seconds,
        ride_seconds=ride_seconds,
        transfers=transfers,
        legs=legs[:MAX_LEGS],
    )


def _ride_leg(
    graph: TransitGraph,
    route_id: int,
    stop_ids: list[int],
    meters: float,
    ride_mps: float = RIDE_MPS,
    board_extra: int = 0,
) -> TripLegOut:
    route = graph.routes[route_id]
    start = graph.stops[stop_ids[0]]
    end = graph.stops[stop_ids[-1]]
    path = slice_shape(route.shape, (start.lat, start.lon), (end.lat, end.lon))
    if len(route.shape) < 2:
        path = [(graph.stops[stop_id].lat, graph.stops[stop_id].lon) for stop_id in stop_ids]
    stops_count = max(1, len(stop_ids) - 1)
    return TripLegOut(
        mode="ride",
        duration_seconds=max(60, int(meters / ride_mps) + 20 + board_extra),
        distance_m=int(meters),
        instruction=f"{_kind(route)} {route.short_name} до {end.name}, {stops_count} ост.",
        route_id=route.id,
        route_short_name=route.short_name,
        color=route.color,
        transport_type=route.transport_type,
        from_stop_id=start.id,
        from_stop_name=start.name,
        to_stop_id=end.id,
        to_stop_name=end.name,
        path=[MapCenter(lat=lat, lon=lon) for lat, lon in path],
        approximate=False,
    )


def _walk_leg(
    lat1: float,
    lon1: float,
    lat2: float,
    lon2: float,
    start_name: str,
    end_name: str,
    meters: float,
) -> TripLegOut:
    minutes = max(1, round(meters / WALK_MPS / 60))
    return TripLegOut(
        mode="walk",
        duration_seconds=max(30, int(meters / WALK_MPS)),
        distance_m=int(meters),
        instruction=f"Пешком {minutes} мин до {end_name}",
        from_stop_name=start_name,
        to_stop_name=end_name,
        path=[MapCenter(lat=lat1, lon=lon1), MapCenter(lat=lat2, lon=lon2)],
    )


def annotate_itineraries(trips: list[ItineraryOut], when: datetime) -> list[ItineraryOut]:
    """Подписывает варианты: быстрее, надёжнее, меньше пересадок или пешком."""
    _ride, _extra, conditions = traffic(when)
    scored: list[ItineraryOut] = []
    for trip in trips:
        note = conditions
        if trip.walk_seconds >= 12 * 60:
            note = f"{note} Пешком дольше обычной пересадки".strip()
        scored.append(
            trip.model_copy(update={"reliability": _reliability(trip, when), "note": note, "label": ""})
        )
    if not scored:
        return []
    labels: dict[int, str] = {}
    fastest = min(range(len(scored)), key=lambda index: scored[index].duration_seconds)
    labels[fastest] = "Быстрее"
    fewest = min(range(len(scored)), key=lambda index: (scored[index].transfers, scored[index].duration_seconds))
    if fewest not in labels:
        labels[fewest] = "Меньше пересадок"
    safest = max(range(len(scored)), key=lambda index: (scored[index].reliability, -scored[index].duration_seconds))
    if safest not in labels:
        labels[safest] = "Надёжнее"
    lightest = min(range(len(scored)), key=lambda index: (scored[index].walk_seconds, scored[index].duration_seconds))
    longest_walk = max(trip.walk_seconds for trip in scored)
    if lightest not in labels and scored[lightest].walk_seconds + 90 < longest_walk:
        labels[lightest] = "Меньше пешком"
    return [
        trip.model_copy(update={"label": labels.get(index, "Ещё вариант")})
        for index, trip in enumerate(scored)
    ]


def _reliability(trip: ItineraryOut, when: datetime) -> int:
    local = when.astimezone(_CITY)
    score = 92 - trip.transfers * 17
    if trip.walk_seconds > 600:
        score -= 12
    if local.weekday() < 5 and local.hour in (7, 8, 9, 16, 17, 18):
        score -= 11
    if local.hour < 6:
        score -= 15
    return max(20, min(96, score))


def _kind(route: RoutePattern) -> str:
    if route.transport_type == "tram":
        return "Трамвай"
    if route.transport_type == "trolley":
        return "Троллейбус"
    return "Автобус"


def _portals(graph: TransitGraph, lat: float, lon: float, stop_id: int | None) -> list[tuple[int, float]]:
    if stop_id is not None and stop_id in graph.stops:
        return [(stop_id, 0.0)]
    found: list[tuple[float, int]] = []
    for stop in graph.stops.values():
        meters = haversine((lat, lon), (stop.lat, stop.lon))
        if meters <= MAX_ACCESS_M:
            found.append((meters, stop.id))
    found.sort()
    return [(stop_id, meters) for meters, stop_id in found[:8]]


def _cell(value: float) -> int:
    return int(value / 0.004)


def _nearest_index(shape: list[tuple[float, float]], point: tuple[float, float]) -> int:
    best = 0
    best_distance = 10**12
    for index, candidate in enumerate(shape):
        distance = haversine(point, candidate)
        if distance < best_distance:
            best_distance = distance
            best = index
    return best
