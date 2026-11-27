from dataclasses import dataclass, field

from app.domain.geometry import cumulative_distances


@dataclass(frozen=True)
class StopPoint:
    id: int
    name: str
    code: str
    lat: float
    lon: float
    gtfs_id: str = ""


@dataclass(frozen=True)
class DirectedGeometry:
    """Остановки маршрута в одном направлении и расстояние вдоль ломаной."""

    stop_ids: list[int]
    points: list[tuple[float, float]]
    cumulative_m: list[float]

    @property
    def length_m(self) -> float:
        return self.cumulative_m[-1] if self.cumulative_m else 0.0

    def distance_of(self, stop_id: int) -> float | None:
        try:
            index = self.stop_ids.index(stop_id)
        except ValueError:
            return None
        return self.cumulative_m[index]

    @classmethod
    def from_stops(cls, stops: list[StopPoint]) -> "DirectedGeometry":
        points = [(stop.lat, stop.lon) for stop in stops]
        return cls(
            stop_ids=[stop.id for stop in stops],
            points=points,
            cumulative_m=cumulative_distances(points),
        )


@dataclass(frozen=True)
class RoutePattern:
    id: int
    short_name: str
    long_name: str
    transport_type: str
    color: str
    gtfs_id: str
    stops: list[StopPoint]
    forward: DirectedGeometry
    backward: DirectedGeometry
    shape: list[tuple[float, float]] = field(default_factory=list)

    def geometry(self, direction: int) -> DirectedGeometry:
        return self.forward if direction == 0 else self.backward

    def headsign(self, direction: int) -> str:
        if not self.stops:
            return self.long_name
        return self.stops[-1].name if direction == 0 else self.stops[0].name

    @classmethod
    def build(
        cls,
        *,
        id: int,
        short_name: str,
        long_name: str,
        transport_type: str,
        color: str,
        gtfs_id: str = "",
        stops: list[StopPoint],
        shape: list[tuple[float, float]] | None = None,
    ) -> "RoutePattern":
        return cls(
            id=id,
            short_name=short_name,
            long_name=long_name,
            transport_type=transport_type,
            color=color,
            gtfs_id=gtfs_id,
            stops=list(stops),
            shape=list(shape or []),
            forward=DirectedGeometry.from_stops(stops),
            backward=DirectedGeometry.from_stops(list(reversed(stops))),
        )


@dataclass
class TransitGraph:
    stops: dict[int, StopPoint]
    routes: dict[int, RoutePattern]
    routes_by_stop: dict[int, list[int]]
    routes_by_gtfs: dict[str, int] = field(default_factory=dict)
    stops_by_gtfs: dict[str, int] = field(default_factory=dict)
