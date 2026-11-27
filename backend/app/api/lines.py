from fastapi import APIRouter

from app.api.deps import GraphDep
from app.schemas.dto import RouteOut, ShapePoint, StopBrief

router = APIRouter(prefix="/routes", tags=["routes"])


@router.get("", response_model=list[RouteOut])
async def list_routes(graph: GraphDep) -> list[RouteOut]:
    return [
        RouteOut(
            id=route.id,
            short_name=route.short_name,
            long_name=route.long_name,
            transport_type=route.transport_type,
            color=route.color,
            stops=[
                StopBrief(id=stop.id, name=stop.name, lat=stop.lat, lon=stop.lon)
                for stop in route.stops
            ],
            shape=[ShapePoint(lat=lat, lon=lon) for lat, lon in route.shape],
        )
        for route in graph.routes.values()
    ]
