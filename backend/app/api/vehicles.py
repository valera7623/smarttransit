from fastapi import APIRouter

from app.api.deps import CityDep, RedisDep
from app.schemas.dto import VehicleSnapshot
from app.services.cities import snapshot_key
from app.services.live import load_snapshot

router = APIRouter(prefix="/vehicles", tags=["vehicles"])


@router.get("", response_model=VehicleSnapshot)
async def vehicle_snapshot(redis: RedisDep, city: CityDep) -> VehicleSnapshot:
    """Текущий снимок выбранного города. Пустой Redis не превращается в ошибку 500."""
    return await load_snapshot(redis, key=snapshot_key(city))
