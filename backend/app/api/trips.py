from datetime import datetime, timezone

from fastapi import APIRouter, HTTPException
from pydantic import BaseModel, Field

from app.api.deps import GraphDep, NetworkDep
from app.schemas.dto import ItineraryOut
from app.services.planner import annotate_itineraries, plan_trip
from app.services.walking import refine_walks

router = APIRouter(prefix="/trips", tags=["trips"])


class TripSearchBody(BaseModel):
    origin_lat: float = Field(ge=-90, le=90)
    origin_lon: float = Field(ge=-180, le=180)
    dest_lat: float = Field(ge=-90, le=90)
    dest_lon: float = Field(ge=-180, le=180)
    origin_stop_id: int | None = None
    dest_stop_id: int | None = None
    depart_at: datetime | None = None


@router.post("/plan", response_model=list[ItineraryOut])
async def plan(body: TripSearchBody, graph: GraphDep, network: NetworkDep) -> list[ItineraryOut]:
    if body.origin_stop_id is not None and body.origin_stop_id not in graph.stops:
        raise HTTPException(status_code=404, detail="Остановка отправления не найдена")
    if body.dest_stop_id is not None and body.dest_stop_id not in graph.stops:
        raise HTTPException(status_code=404, detail="Остановка назначения не найдена")
    moment = body.depart_at or datetime.now(timezone.utc)
    planned = plan_trip(
        graph,
        network,
        body.origin_lat,
        body.origin_lon,
        body.dest_lat,
        body.dest_lon,
        origin_stop_id=body.origin_stop_id,
        dest_stop_id=body.dest_stop_id,
        when=moment,
    )
    # Сеть недоступна — отдаём прямые переходы и помечаем их как приблизительные.
    try:
        planned = await refine_walks(planned)
    except Exception:
        pass
    return annotate_itineraries(planned, moment)
