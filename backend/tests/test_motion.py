from datetime import timedelta

import pytest

from app.domain.geometry import bearing_deg, point_at
from app.services.simulator import project_vehicle, spawn_fleet, step_vehicle
from tests.helpers import blank_state, sample_graph, utc


def test_bearing_points_north() -> None:
    assert bearing_deg((55.0, 37.0), (56.0, 37.0)) == pytest.approx(0, abs=0.01)


def test_point_at_midpoint_is_between_stops() -> None:
    _, route = sample_graph()
    half = route.forward.length_m / 2
    lat, lon, bearing = point_at(route.forward.points, route.forward.cumulative_m, half)
    assert route.forward.points[0][0] < lat < route.forward.points[-1][0]
    assert bearing == pytest.approx(0, abs=1)


def test_vehicle_dwells_when_it_reaches_a_stop() -> None:
    _, route = sample_graph()
    stop_b = route.forward.cumulative_m[1]
    now = utc()
    state = blank_state(
        route,
        distance_along_m=stop_b - 10,
        cruise_speed_mps=20,
        speed_current=20,
        observed_at=now,
    )
    step_vehicle(state, route, dt=1, now=now)
    assert state.distance_along_m == pytest.approx(stop_b)
    assert state.dwelling_until is not None
    assert state.speed_current == 0


def test_vehicle_reverses_after_the_terminus() -> None:
    _, route = sample_graph()
    now = utc()
    state = blank_state(
        route,
        distance_along_m=route.forward.length_m - 5,
        cruise_speed_mps=20,
        speed_current=20,
        observed_at=now,
    )
    step_vehicle(state, route, dt=1, now=now)
    assert state.reverse_after_dwell is True

    later = now + timedelta(seconds=30)
    step_vehicle(state, route, dt=1, now=later)
    assert state.direction == 1
    assert state.distance_along_m == pytest.approx(20, abs=0.2)


def test_telemetry_gap_freezes_published_position() -> None:
    _, route = sample_graph()
    now = utc()
    state = blank_state(
        route,
        reporting=True,
        visible_s=10,
        silent_s=30,
        phase_s=9,
        observed_at=now,
        pub_lat=55.5,
        pub_lon=37.2,
        distance_along_m=30,
    )
    step_vehicle(state, route, dt=2, now=now + timedelta(seconds=2))
    assert state.reporting is False
    assert state.observed_at == now
    assert state.pub_lat == 55.5
    assert state.distance_along_m > 30


def test_telemetry_resume_publishes_a_fresh_fix() -> None:
    _, route = sample_graph()
    now = utc(100)
    state = blank_state(
        route,
        reporting=False,
        visible_s=10,
        silent_s=30,
        phase_s=29,
        observed_at=utc(0),
        distance_along_m=40,
    )
    step_vehicle(state, route, dt=2, now=now)
    assert state.reporting is True
    assert state.observed_at == now
    assert state.pub_distance == pytest.approx(state.distance_along_m)


def test_expired_ghost_is_not_published() -> None:
    graph, route = sample_graph()
    now = utc(500)
    state = blank_state(route, reporting=False, observed_at=utc(0), pub_lat=55.0, pub_lon=37.0)
    assert project_vehicle(state, graph, now) is None


def test_dropout_bus_starts_already_delayed() -> None:
    graph, _ = sample_graph("12")
    now = utc()
    fleet = spawn_fleet(graph, now)
    gap = next(vehicle for vehicle in fleet if vehicle.id.endswith("-b"))
    assert gap.reporting is False
    assert (now - gap.observed_at).total_seconds() == pytest.approx(20, abs=0.1)
    public = project_vehicle(gap, graph, now)
    assert public is not None
    assert public.freshness == "delayed"
    assert public.telemetry_gap is True
