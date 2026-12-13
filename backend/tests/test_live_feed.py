import io
import zipfile
from datetime import datetime, timedelta, timezone

from google.transit import gtfs_realtime_pb2

from app.domain.transit import RoutePattern, StopPoint, TransitGraph
from app.services.gtfs_import import parse_gtfs_zip, transport_type_of
from app.services.spb_feed import decode_arrivals, decode_vehicles, merge_positions, to_public


def test_route_type_mapping() -> None:
    assert transport_type_of("0") == "tram"
    assert transport_type_of("3") == "bus"
    assert transport_type_of("11") == "trolley"
    assert transport_type_of("4") is None


def test_portal_column_keeps_trolley_apart_from_bus() -> None:
    catalog = parse_gtfs_zip(_portal_zip())
    kinds = {route.gtfs_id: route.transport_type for route in catalog.routes}
    assert kinds == {"T1": "trolley", "B1": "bus", "R1": "tram"}


def test_parse_gtfs_zip_keeps_one_direction() -> None:
    catalog = parse_gtfs_zip(_zip())
    assert [stop.gtfs_id for stop in catalog.stops] == ["S1", "S2"]
    assert catalog.routes[0].gtfs_id == "R1"
    assert catalog.routes[0].transport_type == "bus"
    assert catalog.routes[0].stop_ids == ["S1", "S2"]
    assert catalog.routes[0].color == "#2F6FED"


def test_vehicle_feed_becomes_a_public_position() -> None:
    now = datetime(2026, 11, 27, 12, tzinfo=timezone.utc)
    graph = _graph()
    raw = decode_vehicles(_vehicles(now))
    assert len(raw) == 1
    public = to_public(raw[0], graph, now)
    assert public.route_short_name == "12"
    assert public.next_stop_name == "Бета"
    assert public.freshness == "fresh"
    assert public.dwelling is True


def test_missing_vehicle_ages_into_a_ghost() -> None:
    now = datetime(2026, 11, 27, 12, tzinfo=timezone.utc)
    graph = _graph()
    public = to_public(decode_vehicles(_vehicles(now))[0], graph, now)
    later = now + timedelta(seconds=130)
    kept = merge_positions({"spb-A1": public}, [], later)
    assert kept["spb-A1"].freshness == "lost"
    assert kept["spb-A1"].ghost is True
    gone = merge_positions(kept, [], later + timedelta(seconds=60))
    assert gone == {}


def test_stop_forecast_returns_eta() -> None:
    now = datetime(2026, 11, 27, 12, tzinfo=timezone.utc)
    rows = decode_arrivals(_forecast(now, 180), "S2", _graph(), now)
    assert rows[0].route_short_name == "12"
    assert rows[0].eta_seconds == 180
    assert rows[0].reliable is True


def _graph() -> TransitGraph:
    stops = [
        StopPoint(1, "Альфа", "S1", 59.93, 30.31, "S1"),
        StopPoint(2, "Бета", "S2", 59.94, 30.32, "S2"),
    ]
    route = RoutePattern.build(
        id=1,
        short_name="12",
        long_name="Альфа — Бета",
        transport_type="bus",
        color="#2F6FED",
        gtfs_id="R1",
        stops=stops,
    )
    return TransitGraph(
        stops={stop.id: stop for stop in stops},
        routes={1: route},
        routes_by_stop={1: [1], 2: [1]},
        routes_by_gtfs={"R1": 1},
        stops_by_gtfs={"S1": 1, "S2": 2},
    )


def _vehicles(now: datetime) -> bytes:
    feed = gtfs_realtime_pb2.FeedMessage()
    feed.header.gtfs_realtime_version = "2.0"
    feed.header.timestamp = int(now.timestamp())
    entity = feed.entity.add()
    entity.id = "1"
    vehicle = entity.vehicle
    vehicle.trip.route_id = "R1"
    vehicle.trip.direction_id = 0
    vehicle.vehicle.id = "A1"
    vehicle.vehicle.label = "A1"
    vehicle.position.latitude = 59.935
    vehicle.position.longitude = 30.315
    vehicle.position.bearing = 20
    vehicle.position.speed = 6
    vehicle.current_status = gtfs_realtime_pb2.VehiclePosition.STOPPED_AT
    vehicle.stop_id = "S2"
    vehicle.timestamp = int(now.timestamp())
    return feed.SerializeToString()


def _forecast(now: datetime, eta: int) -> bytes:
    feed = gtfs_realtime_pb2.FeedMessage()
    feed.header.gtfs_realtime_version = "2.0"
    feed.header.timestamp = int(now.timestamp())
    entity = feed.entity.add()
    entity.id = "tu"
    update = entity.trip_update
    update.trip.route_id = "R1"
    update.trip.direction_id = 0
    stop = update.stop_time_update.add()
    stop.stop_id = "S2"
    stop.arrival.time = int(now.timestamp()) + eta
    return feed.SerializeToString()


def _portal_zip() -> bytes:
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as archive:
        archive.writestr(
            "routes.txt",
            "route_id,route_short_name,route_long_name,route_type,transport_type\n"
            "T1,5,Троллейбус,3,trolley\n"
            "B1,5,Автобус,3,bus\n"
            "R1,10,Трамвай,0,tram\n",
        )
        archive.writestr(
            "stops.txt",
            "stop_id,stop_name,stop_lat,stop_lon\nS1,Альфа,59.93,30.31\nS2,Бета,59.94,30.32\n",
        )
        archive.writestr(
            "trips.txt",
            "trip_id,route_id,direction_id\nA,T1,0\nB,B1,0\nC,R1,0\n",
        )
        archive.writestr(
            "stop_times.txt",
            "trip_id,stop_id,stop_sequence\n"
            "A,S1,1\nA,S2,2\nB,S1,1\nB,S2,2\nC,S1,1\nC,S2,2\n",
        )
    return buffer.getvalue()


def _zip() -> bytes:
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as archive:
        archive.writestr(
            "routes.txt",
            "route_id,route_short_name,route_long_name,route_type,route_color\n"
            "R1,12,Альфа — Бета,3,2F6FED\n",
        )
        archive.writestr(
            "stops.txt",
            "stop_id,stop_name,stop_lat,stop_lon,stop_code,location_type\n"
            "S1,Альфа,59.93,30.31,A,0\n"
            "S2,Бета,59.94,30.32,B,0\n"
            "ST,Станция,59.90,30.30,ST,1\n",
        )
        archive.writestr(
            "trips.txt",
            "trip_id,route_id,direction_id\nT0,R1,0\nT1,R1,1\n",
        )
        archive.writestr(
            "stop_times.txt",
            "trip_id,stop_id,stop_sequence\nT0,S1,1\nT0,S2,2\nT1,S2,1\nT1,S1,2\n",
        )
    return buffer.getvalue()
