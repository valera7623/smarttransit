from app.domain.transit import RoutePattern, StopPoint, TransitGraph
from app.services.accounts import hash_password, make_token, read_token, verify_password
from app.services.planner import build_network, plan_trip, slice_shape
from app.services.walking import parse_osrm_route


def test_password_roundtrip() -> None:
    stored = hash_password("secret-pass")
    assert verify_password("secret-pass", stored)
    assert not verify_password("other-pass", stored)


def test_token_roundtrip() -> None:
    token = make_token(7)
    assert read_token(token) == 7
    assert read_token(token + "x") is None


def test_token_without_version_still_reads() -> None:
    import hashlib
    import hmac
    import time

    from app.core.config import settings

    expires = int(time.time()) + 60
    payload = f"7.{expires}"
    signature = hmac.new(settings.auth_secret.encode(), payload.encode(), hashlib.sha256).hexdigest()
    assert read_token(f"{payload}.{signature}") == 7


def test_rush_hour_adds_a_typical_delay() -> None:
    from datetime import datetime
    from zoneinfo import ZoneInfo

    graph = _line()
    network = build_network(graph)
    origin = graph.stops[1]
    dest = graph.stops[3]
    noon = datetime(2026, 11, 23, 12, tzinfo=ZoneInfo("Europe/Moscow"))
    rush = datetime(2026, 11, 23, 8, tzinfo=ZoneInfo("Europe/Moscow"))
    calm = plan_trip(graph, network, origin.lat, origin.lon, dest.lat, dest.lon, when=noon)
    peak = plan_trip(graph, network, origin.lat, origin.lon, dest.lat, dest.lon, when=rush)
    assert calm[0].label == "Быстрее"
    assert peak[0].duration_seconds > calm[0].duration_seconds
    assert "пик" in peak[0].note or peak[0].reliability <= calm[0].reliability


def test_direct_ride_between_three_stops() -> None:
    graph = _line()
    network = build_network(graph)
    origin = graph.stops[1]
    dest = graph.stops[3]
    trips = plan_trip(graph, network, origin.lat, origin.lon, dest.lat, dest.lon)
    assert trips
    ride = next(leg for leg in trips[0].legs if leg.mode == "ride")
    assert ride.route_short_name == "12"
    assert ride.from_stop_name == "Альфа"
    assert ride.to_stop_name == "Гамма"
    assert ride.path[0].lat == origin.lat
    assert ride.path[-1].lat == dest.lat


def test_osrm_without_a_line_stays_empty() -> None:
    assert parse_osrm_route({}) is None
    assert parse_osrm_route({"code": "Ok", "routes": []}) is None
    assert parse_osrm_route({"routes": [{"geometry": {"coordinates": [[30.3, 59.9]]}}]}) is None


def test_osrm_geojson_becomes_a_walking_line() -> None:
    parsed = parse_osrm_route(
        {
            "routes": [
                {
                    "distance": 510,
                    "duration": 410,
                    "geometry": {"coordinates": [[30.30, 59.90], [30.305, 59.902], [30.31, 59.91]]},
                }
            ]
        }
    )
    assert parsed is not None
    points, distance, duration = parsed
    assert points[0] == (59.90, 30.30)
    assert distance == 510
    assert duration == 410


def test_shape_slice_follows_the_street_not_the_chord() -> None:
    shape = [(59.90, 30.30), (59.905, 30.35), (59.91, 30.30), (59.92, 30.30)]
    piece = slice_shape(shape, (59.90, 30.30), (59.91, 30.30))
    assert (59.905, 30.35) in piece


def _line() -> TransitGraph:
    stops = [
        StopPoint(1, "Альфа", "A", 59.90, 30.30),
        StopPoint(2, "Бета", "B", 59.91, 30.30),
        StopPoint(3, "Гамма", "C", 59.92, 30.30),
    ]
    shape = [(59.90, 30.30), (59.905, 30.35), (59.91, 30.30), (59.915, 30.35), (59.92, 30.30)]
    route = RoutePattern.build(
        id=1,
        short_name="12",
        long_name="Альфа — Гамма",
        transport_type="bus",
        color="#2F6FED",
        stops=stops,
        shape=shape,
    )
    return TransitGraph(
        stops={stop.id: stop for stop in stops},
        routes={1: route},
        routes_by_stop={stop.id: [1] for stop in stops},
    )
