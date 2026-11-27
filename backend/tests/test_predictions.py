from datetime import timedelta

import pytest

from app.schemas.dto import VehicleSnapshot
from app.services.live import refresh_snapshot
from app.services.predictions import predict_arrivals
from tests.helpers import make_vehicle, sample_graph, utc


def test_eta_matches_distance_over_speed() -> None:
    graph, route = sample_graph()
    now = utc()
    vehicle = make_vehicle(now, speed_mps=7, distance_along_m=0)
    rows = predict_arrivals(graph, [vehicle], stop_id=2, now=now)
    expected = route.forward.distance_of(2) / 7
    assert rows[0].eta_seconds == pytest.approx(expected, abs=1)
    assert rows[0].reliable is True
    assert rows[0].freshness == "fresh"


def test_stale_fix_keeps_eta_but_marks_it_unreliable() -> None:
    graph, _ = sample_graph()
    now = utc(200)
    fresh = make_vehicle(now, id="fresh")
    stale = make_vehicle(now - timedelta(seconds=80), id="stale", distance_along_m=0)
    fresh_rows = predict_arrivals(graph, [fresh], stop_id=2, now=now)
    stale_rows = predict_arrivals(graph, [stale], stop_id=2, now=now)
    assert stale_rows[0].reliable is False
    assert stale_rows[0].freshness == "stale"
    assert stale_rows[0].eta_seconds is not None
    assert "устарели" in (stale_rows[0].message or "")
    assert stale_rows[0].uncertainty_seconds > fresh_rows[0].uncertainty_seconds


def test_lost_fix_hides_the_eta() -> None:
    graph, _ = sample_graph()
    now = utc(200)
    lost = make_vehicle(now - timedelta(seconds=130), distance_along_m=0)
    rows = predict_arrivals(graph, [lost], stop_id=2, now=now)
    assert rows[0].eta_seconds is None
    assert rows[0].reliable is False
    assert "свежих координат" in (rows[0].message or "")


def test_passed_stop_does_not_invent_an_arrival() -> None:
    graph, route = sample_graph()
    now = utc()
    vehicle = make_vehicle(now, distance_along_m=route.forward.length_m)
    rows = predict_arrivals(graph, [vehicle], stop_id=1, now=now)
    assert rows[0].eta_seconds is None
    assert "прошёл" in (rows[0].message or "")


def test_refresh_drops_expired_ghost_and_recomputes_age() -> None:
    now = utc(300)
    vehicle = make_vehicle(utc(0), freshness="fresh", ghost=False)
    snapshot = VehicleSnapshot(server_time=utc(0), generated_at=utc(0), vehicles=[vehicle])
    refreshed = refresh_snapshot(snapshot, now)
    assert refreshed.vehicles == []
    assert refreshed.degraded is True

    recent = make_vehicle(now - timedelta(seconds=20), freshness="fresh")
    alive = refresh_snapshot(
        VehicleSnapshot(server_time=now, generated_at=now, vehicles=[recent]),
        now,
    )
    assert alive.vehicles[0].freshness == "delayed"
    assert alive.vehicles[0].age_seconds == pytest.approx(20, abs=0.1)
    assert alive.degraded is False


def test_snapshot_json_roundtrip() -> None:
    now = utc()
    snapshot = VehicleSnapshot(
        server_time=now,
        generated_at=now,
        vehicles=[make_vehicle(now)],
    )
    restored = VehicleSnapshot.model_validate_json(snapshot.model_dump_json())
    assert restored.vehicles[0].id == "bus-12-a"
    assert restored.vehicles[0].observed_at == now
