from datetime import datetime, timedelta, timezone

from app.domain.transit import RoutePattern, StopPoint, TransitGraph
from app.schemas.dto import VehicleOut
from app.services.simulator import VehicleState


def sample_graph(short_name: str = "12") -> tuple[TransitGraph, RoutePattern]:
    stops = [
        StopPoint(1, "Альфа", "A", 55.0, 37.0),
        StopPoint(2, "Бета", "B", 55.002, 37.0),
        StopPoint(3, "Гамма", "C", 55.004, 37.0),
    ]
    route = RoutePattern.build(
        id=1,
        short_name=short_name,
        long_name="Альфа — Гамма",
        transport_type="bus",
        color="#2F6FED",
        stops=stops,
    )
    graph = TransitGraph(
        stops={stop.id: stop for stop in stops},
        routes={route.id: route},
        routes_by_stop={stop.id: [route.id] for stop in stops},
    )
    return graph, route


def blank_state(route: RoutePattern, **overrides) -> VehicleState:
    now = datetime(2026, 1, 1, tzinfo=timezone.utc)
    state = VehicleState(
        id="bus-12-a",
        route_id=route.id,
        direction=0,
        distance_along_m=0.0,
        cruise_speed_mps=7.0,
        speed_current=7.0,
        observed_at=now,
        reporting=True,
    )
    for key, value in overrides.items():
        setattr(state, key, value)
    return state


def make_vehicle(now: datetime, **overrides) -> VehicleOut:
    payload = dict(
        id="bus-12-a",
        route_id=1,
        route_short_name="12",
        headsign="Гамма",
        transport_type="bus",
        color="#2F6FED",
        lat=55.0,
        lon=37.0,
        bearing=0.0,
        speed_mps=7.0,
        direction=0,
        distance_along_m=0.0,
        next_stop_id=2,
        next_stop_name="Бета",
        dwelling=False,
        dwell_seconds_left=0,
        observed_at=now,
        age_seconds=0.0,
        freshness="fresh",
        ghost=False,
        telemetry_gap=False,
    )
    payload.update(overrides)
    return VehicleOut(**payload)


def utc(seconds: int = 0) -> datetime:
    return datetime(2026, 1, 1, tzinfo=timezone.utc) + timedelta(seconds=seconds)
