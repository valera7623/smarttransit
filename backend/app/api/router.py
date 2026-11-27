from datetime import datetime, timezone

from fastapi import APIRouter, Request

from app.api.auth import router as auth_router
from app.api.favorites import router as favorites_router
from app.api.trips import router as trips_router
from app.api.lines import router as lines_router
from app.api.stops import router as stops_router
from app.api.vehicles import router as vehicles_router
from app.api.deps import CityDep
from app.core.freshness import policy_dict
from app.schemas.dto import CityOut, FeedStatusOut, FreshnessPolicyOut, MapCenter, MetaOut, ScheduleStatusOut
from app.services.cities import available_cities, city_spec, snapshot_key
from app.services.schedule_import import read_schedule_status
from app.services.live import load_snapshot

router = APIRouter(prefix="/api/v1")
router.include_router(stops_router)
router.include_router(lines_router)
router.include_router(vehicles_router)
router.include_router(favorites_router)
router.include_router(auth_router)
router.include_router(trips_router)


@router.get("/cities", response_model=list[CityOut], tags=["system"])
async def cities() -> list[CityOut]:
    return [_city_out(city.id) for city in available_cities()]


@router.get("/meta", response_model=MetaOut, tags=["system"])
async def meta(city: CityDep) -> MetaOut:
    spec = city_spec(city)
    return MetaOut(
        server_time=datetime.now(timezone.utc),
        freshness=FreshnessPolicyOut(**policy_dict()),
        feed=spec.kind,
        city=spec.name,
        city_id=spec.id,
        center=MapCenter(lat=spec.lat, lon=spec.lon),
        attribution=spec.attribution,
        cities=[_city_out(item.id) for item in available_cities()],
    )


_SCHEDULE_TEXT = {
    "loading": "Расписание загружается…",
    "partial": "Расписание уже есть по основным маршрутам, полная загрузка ещё идёт",
    "ready": "Расписание загружено",
    "absent": "Расписание ещё не загружено",
}


@router.get("/schedule/status", response_model=ScheduleStatusOut, tags=["system"])
async def schedule_status() -> ScheduleStatusOut:
    state, calls, stops = await read_schedule_status()
    return ScheduleStatusOut(state=state, calls=calls, stops=stops, message=_SCHEDULE_TEXT[state])


def _city_out(city_id: str) -> CityOut:
    spec = city_spec(city_id)
    return CityOut(
        id=spec.id,
        name=spec.name,
        kind=spec.kind,
        center=MapCenter(lat=spec.lat, lon=spec.lon),
        attribution=spec.attribution,
    )


@router.get("/feed/status", response_model=FeedStatusOut, tags=["system"])
async def feed_status(request: Request, city: CityDep) -> FeedStatusOut:
    """Последняя сводка качества фида выбранного города."""
    snapshot = await load_snapshot(request.app.state.redis, apply_lag=False, key=snapshot_key(city))
    if snapshot.feed is not None:
        return snapshot.feed
    return FeedStatusOut(
        server_time=snapshot.server_time,
        vehicles_total=0,
        vehicles_online=0,
        routes_total=0,
        routes_live=0,
        routes_live_percent=0,
        level="offline",
        degraded=True,
        message=snapshot.message or "Сводка фида ещё не посчитана",
    )
