"""Прогноз прибытия по последней опубликованной позиции, а не по «истинной».

Пока телеметрия молчит, мы не подглядываем в симулятор: прогноз стареет
вместе с координатой, которую ещё можно честно показать.
"""

from datetime import datetime

from app.core.freshness import classify, is_reliable, uncertainty_seconds
from app.domain.transit import DirectedGeometry, RoutePattern, StopPoint, TransitGraph
from app.schemas.dto import ArrivalOut, VehicleOut

CRUISE_MPS = 6.8
PASSED_SLACK_M = 40.0


def predict_arrivals(
    graph: TransitGraph,
    vehicles: list[VehicleOut],
    stop_id: int,
    now: datetime,
) -> list[ArrivalOut]:
    rows: list[ArrivalOut] = []
    for route_id in graph.routes_by_stop.get(stop_id, []):
        route = graph.routes[route_id]
        on_route = [vehicle for vehicle in vehicles if vehicle.route_id == route_id]
        candidates: list[ArrivalOut] = []
        for vehicle in on_route:
            arrival = _arrival_for(route, vehicle, stop_id, now)
            if arrival is not None:
                candidates.append(arrival)
        candidates.sort(key=lambda item: item.eta_seconds if item.eta_seconds is not None else 10**9)
        if candidates:
            rows.extend(candidates[:2])
            continue
        rows.append(_empty(route, _empty_message(on_route, now)))

    rows.sort(key=lambda item: (item.eta_seconds is None, item.eta_seconds or 0))
    return rows


def _arrival_for(
    route: RoutePattern,
    vehicle: VehicleOut,
    stop_id: int,
    now: datetime,
) -> ArrivalOut | None:
    age = max(0.0, (now - vehicle.observed_at).total_seconds())
    freshness = classify(age)
    if freshness == "lost":
        return None
    geometry = route.geometry(vehicle.direction)
    target = geometry.distance_of(stop_id)
    if target is None:
        return None
    remaining = target - vehicle.distance_along_m
    if remaining < -PASSED_SLACK_M:
        return None
    remaining = max(0.0, remaining)
    at_stop = remaining <= PASSED_SLACK_M and vehicle.dwelling
    if at_stop:
        eta = 0
        message = "Сейчас на остановке"
    else:
        speed = vehicle.speed_mps if vehicle.speed_mps >= 1.5 else CRUISE_MPS
        eta = int(round(vehicle.dwell_seconds_left + remaining / speed))
        message = (
            "Прогноз приблизительный: данные устарели" if freshness == "stale" else None
        )
    return ArrivalOut(
        route_id=route.id,
        route_short_name=route.short_name,
        headsign=vehicle.headsign,
        transport_type=route.transport_type,
        color=route.color,
        vehicle_id=vehicle.id,
        eta_seconds=eta,
        uncertainty_seconds=uncertainty_seconds(age),
        freshness=freshness,
        observed_at=vehicle.observed_at,
        reliable=is_reliable(freshness),
        dwelling=at_stop,
        message=message,
    )


def _empty_message(on_route: list[VehicleOut], now: datetime) -> str:
    if not on_route:
        return "Нет данных о транспорте на маршруте"
    if all(classify((now - vehicle.observed_at).total_seconds()) == "lost" for vehicle in on_route):
        return "Нет свежих координат — прогноз скрыт"
    return "Рейс уже прошёл эту остановку, ждём обратный"


def _empty(route: RoutePattern, message: str) -> ArrivalOut:
    return ArrivalOut(
        route_id=route.id,
        route_short_name=route.short_name,
        headsign=route.headsign(0),
        transport_type=route.transport_type,
        color=route.color,
        vehicle_id=None,
        eta_seconds=None,
        uncertainty_seconds=0,
        freshness="lost",
        observed_at=None,
        reliable=False,
        message=message,
    )


def unavailable_arrivals(graph: TransitGraph, stop_id: int, message: str) -> list[ArrivalOut]:
    return [
        _empty(graph.routes[route_id], message)
        for route_id in graph.routes_by_stop.get(stop_id, [])
        if route_id in graph.routes
    ]


def next_stop(
    graph: TransitGraph,
    route: RoutePattern,
    direction: int,
    distance_m: float,
    dwelling: bool,
) -> StopPoint | None:
    geometry = route.geometry(direction)
    if dwelling:
        nearest = _nearest_stop(graph, geometry, distance_m)
        if nearest is not None:
            return nearest
    for stop_id, stop_distance in zip(geometry.stop_ids, geometry.cumulative_m):
        if stop_distance > distance_m + 10:
            return graph.stops[stop_id]
    if geometry.stop_ids:
        return graph.stops[geometry.stop_ids[-1]]
    return None


def _nearest_stop(
    graph: TransitGraph,
    geometry: DirectedGeometry,
    distance_m: float,
) -> StopPoint | None:
    best_id: int | None = None
    best_delta = 10**9
    for stop_id, stop_distance in zip(geometry.stop_ids, geometry.cumulative_m):
        delta = abs(stop_distance - distance_m)
        if delta < best_delta:
            best_delta = delta
            best_id = stop_id
    if best_id is None or best_delta > PASSED_SLACK_M:
        return None
    return graph.stops[best_id]
