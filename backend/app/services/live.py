import logging
from datetime import datetime, timezone

from redis.asyncio import Redis
from redis.exceptions import RedisError

from app.schemas.dto import FeedStatusOut, VehicleOut, VehicleSnapshot
from app.core.freshness import classify, should_publish
from app.services.feed_quality import measure_feed

log = logging.getLogger(__name__)

SNAPSHOT_KEY = "vehicles:snapshot"
CHANNEL = "vehicles:updates"
STUCK_AFTER_S = 5.0


def refresh_snapshot(snapshot: VehicleSnapshot, now: datetime, *, apply_lag: bool = True) -> VehicleSnapshot:
    """Пересчитывает возраст на момент чтения.

    Снимок в Redis мог быть записан секунду назад, а призрак — несколько
    минут. Клиент получает уже отфильтрованное состояние.
    """
    vehicles: list[VehicleOut] = []
    for vehicle in snapshot.vehicles:
        age = max(0.0, (now - vehicle.observed_at).total_seconds())
        if not should_publish(age):
            continue
        freshness = classify(age)
        vehicles.append(
            vehicle.model_copy(
                update={
                    "age_seconds": round(age, 1),
                    "freshness": freshness,
                    "ghost": freshness == "lost",
                }
            )
        )
    lag = (now - snapshot.generated_at).total_seconds()
    lag_degraded = apply_lag and lag > STUCK_AFTER_S
    degraded = snapshot.degraded or lag_degraded
    message = snapshot.message
    if lag_degraded and not message:
        message = "Поток обновлений задерживается"
    previous = snapshot.feed
    feed = measure_feed(
        vehicles,
        routes_total=0 if previous is None else previous.routes_total,
        now=now,
        degraded=degraded,
        message=message,
        notice=None if previous is None else previous.notice,
    )
    return snapshot.model_copy(
        update={
            "server_time": now,
            "degraded": degraded,
            "message": message,
            "vehicles": vehicles,
            "feed": feed,
        }
    )


def empty_snapshot(now: datetime, message: str) -> VehicleSnapshot:
    return VehicleSnapshot(
        server_time=now,
        generated_at=now,
        degraded=True,
        message=message,
        vehicles=[],
        feed=FeedStatusOut(
            server_time=now,
            vehicles_total=0,
            vehicles_online=0,
            routes_total=0,
            routes_live=0,
            routes_live_percent=0,
            level="offline",
            degraded=True,
            message=message,
        ),
    )


async def load_snapshot(
    redis: Redis,
    now: datetime | None = None,
    *,
    apply_lag: bool = True,
    key: str = SNAPSHOT_KEY,
) -> VehicleSnapshot:
    moment = now or datetime.now(timezone.utc)
    try:
        raw = await redis.get(key)
    except RedisError:
        log.exception("redis snapshot read failed")
        return empty_snapshot(moment, "Лента координат недоступна")
    if not raw:
        return empty_snapshot(moment, "Координаты ещё не поступили")
    try:
        snapshot = VehicleSnapshot.model_validate_json(raw)
    except Exception:
        log.exception("snapshot payload is invalid")
        return empty_snapshot(moment, "Лента координат повреждена")
    return refresh_snapshot(snapshot, moment, apply_lag=apply_lag)
