"""Демо-Москва в памяти, чтобы её можно было открыть рядом с живым Петербургом.

Идентификаторы сдвинуты на 100000: они не пересекаются с остановками GTFS
в той же базе. Геометрия совпадает с учебной сетью из init.sql.
"""

from __future__ import annotations

from app.domain.transit import RoutePattern, StopPoint, TransitGraph

_BASE = 100_000


def _stop(number: int, name: str, code: str, lon: float, lat: float) -> StopPoint:
    return StopPoint(_BASE + number, name, code, lat, lon, gtfs_id=f"demo-s{number}")


def build_demo_graph() -> TransitGraph:
    stops = [
        _stop(1, "Белорусский вокзал", "BLRSK", 37.5900, 55.7660),
        _stop(2, "Маяковская", "MAYAK", 37.6020, 55.7635),
        _stop(3, "Тверская", "TVERS", 37.6120, 55.7610),
        _stop(4, "Охотный Ряд", "OHOTN", 37.6220, 55.7575),
        _stop(5, "Лубянка", "LUBYA", 37.6320, 55.7605),
        _stop(6, "Красные Ворота", "KRASN", 37.6440, 55.7650),
        _stop(7, "Цветной бульвар", "CVETN", 37.6220, 55.7720),
        _stop(8, "Трубная", "TRUBN", 37.6240, 55.7660),
        _stop(9, "Кузнецкий Мост", "KUZNE", 37.6260, 55.7600),
        _stop(10, "Китай-город", "KITAY", 37.6340, 55.7540),
        _stop(11, "Новокузнецкая", "NOVOK", 37.6300, 55.7465),
        _stop(12, "Смоленская", "SMOLN", 37.5880, 55.7500),
        _stop(13, "Арбатская", "ARBAT", 37.6000, 55.7525),
        _stop(14, "Библиотека Ленина", "BIBL", 37.6100, 55.7535),
        _stop(15, "Площадь Революции", "REVOL", 37.6280, 55.7560),
        _stop(16, "Курская", "KURSK", 37.6480, 55.7580),
    ]
    by_id = {stop.id: stop for stop in stops}

    def line(ids: list[int]) -> list[StopPoint]:
        return [by_id[_BASE + number] for number in ids]

    routes = [
        RoutePattern.build(
            id=_BASE + 1,
            short_name="12",
            long_name="Белорусский вокзал — Красные Ворота",
            transport_type="bus",
            color="#2F6FED",
            gtfs_id="demo-12",
            stops=line([1, 2, 3, 4, 5, 6]),
            shape=[(stop.lat, stop.lon) for stop in line([1, 2, 3, 4, 5, 6])],
        ),
        RoutePattern.build(
            id=_BASE + 2,
            short_name="Т1",
            long_name="Цветной бульвар — Новокузнецкая",
            transport_type="tram",
            color="#D64545",
            gtfs_id="demo-t1",
            stops=line([7, 8, 9, 5, 10, 11]),
            shape=[(stop.lat, stop.lon) for stop in line([7, 8, 9, 5, 10, 11])],
        ),
        RoutePattern.build(
            id=_BASE + 3,
            short_name="5",
            long_name="Смоленская — Курская",
            transport_type="trolley",
            color="#1F8A4C",
            gtfs_id="demo-5",
            stops=line([12, 13, 14, 4, 15, 10, 16]),
            shape=[(stop.lat, stop.lon) for stop in line([12, 13, 14, 4, 15, 10, 16])],
        ),
    ]
    routes_by_stop: dict[int, list[int]] = {}
    for route in routes:
        for stop in route.stops:
            routes_by_stop.setdefault(stop.id, []).append(route.id)
    return TransitGraph(
        stops=by_id,
        routes={route.id: route for route in routes},
        routes_by_stop=routes_by_stop,
        routes_by_gtfs={route.gtfs_id: route.id for route in routes},
        stops_by_gtfs={stop.gtfs_id: stop.id for stop in stops},
    )


DEMO_GRAPH = build_demo_graph()
