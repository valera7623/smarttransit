import json
import logging

from sqlalchemy import text

from app.core.db import SessionLocal
from app.domain.transit import RoutePattern, StopPoint, TransitGraph

log = logging.getLogger(__name__)

_ROUTES = text(
    """
    SELECT id, COALESCE(gtfs_id, '') AS gtfs_id, short_name, long_name, transport_type, color
    FROM routes
    ORDER BY id
    """
)
_STOPS = text(
    """
    SELECT id, COALESCE(gtfs_id, '') AS gtfs_id, name, code,
           ST_Y(location::geometry) AS lat,
           ST_X(location::geometry) AS lon
    FROM stops
    """
)
_ROUTE_STOPS = text(
    """
    SELECT route_id, stop_id, stop_sequence
    FROM route_stops
    ORDER BY route_id, stop_sequence
    """
)
_SHAPES = text("SELECT route_id, points::text AS points FROM route_shapes")


async def load_graph() -> TransitGraph:
    async with SessionLocal() as session:
        route_rows = (await session.execute(_ROUTES)).mappings().all()
        stop_rows = (await session.execute(_STOPS)).mappings().all()
        link_rows = (await session.execute(_ROUTE_STOPS)).mappings().all()
        shape_rows = []
        try:
            shape_rows = (await session.execute(_SHAPES)).mappings().all()
        except Exception:
            log.info("route shapes are not available yet")

    stops = {
        int(row["id"]): StopPoint(
            id=int(row["id"]),
            name=row["name"],
            code=row["code"],
            lat=float(row["lat"]),
            lon=float(row["lon"]),
            gtfs_id=row["gtfs_id"] or "",
        )
        for row in stop_rows
    }
    links: dict[int, list[int]] = {}
    for row in link_rows:
        links.setdefault(int(row["route_id"]), []).append(int(row["stop_id"]))

    shapes: dict[int, list[tuple[float, float]]] = {}
    for row in shape_rows:
        try:
            raw = json.loads(row["points"])
            shapes[int(row["route_id"])] = [(float(point[0]), float(point[1])) for point in raw]
        except (TypeError, ValueError, KeyError):
            continue

    routes: dict[int, RoutePattern] = {}
    routes_by_stop: dict[int, list[int]] = {}
    for row in route_rows:
        route_id = int(row["id"])
        ordered = [stops[stop_id] for stop_id in links.get(route_id, []) if stop_id in stops]
        if len(ordered) < 2:
            log.warning("route %s skipped: need at least 2 stops", route_id)
            continue
        pattern = RoutePattern.build(
            id=route_id,
            short_name=row["short_name"],
            long_name=row["long_name"],
            transport_type=row["transport_type"],
            color=row["color"],
            gtfs_id=row["gtfs_id"] or "",
            stops=ordered,
            shape=shapes.get(route_id, []),
        )
        routes[route_id] = pattern
        for stop in ordered:
            routes_by_stop.setdefault(stop.id, []).append(route_id)

    if not routes:
        raise RuntimeError("В базе нет маршрутов. Проверьте infra/postgres/init.sql")

    return TransitGraph(
        stops=stops,
        routes=routes,
        routes_by_stop=routes_by_stop,
        routes_by_gtfs={route.gtfs_id: route.id for route in routes.values() if route.gtfs_id},
        stops_by_gtfs={stop.gtfs_id: stop.id for stop in stops.values() if stop.gtfs_id},
    )
