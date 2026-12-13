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
# Снимок старше этого ещё «задерживается». Дольше — фид считаем недоступным.
STALE_LAG_S = 45.0
LOST_LAG_S = 120.0
LEADER_KEY = "feed:leader"


def runs_ingest(role: str) -> bool:
    """Опрос портала нельзя поднимать в каждой реплике API: они затрут снимок друг друга."""
    return role in ("all", "worker")


def startup_duties(role: str) -> dict[str, bool]:
    """Что этот процесс пишет сам. Реплика api только читает Redis и Postgres.

    Импорт расписания сидит в той же ветке, что и опрос фида: у api его нет.
    """
    ingest = runs_ingest(role)
    return {"ingest": ingest, "schedule": ingest}


def outage_overlay(lag_seconds: float, message: str | None) -> tuple[bool, str | None]:
    """Долгая тишина снимка важнее свежести отдельных машин."""
    if lag_seconds >= LOST_LAG_S:
        return True, message or "Фид недоступен. Показаны последние координаты, прибытия по расписанию"
    if lag_seconds >= STALE_LAG_S:
        return True, message or "Фид задерживается. Где нет свежего прогноза, показано расписание"
    return False, message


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
    lag_degraded, message = outage_overlay(lag if apply_lag else 0, snapshot.message)
    degraded = snapshot.degraded or lag_degraded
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


async def claim_feed_leader(redis: Redis, holder: str, ttl_seconds: int = 30) -> bool:
    """Один опросчик на все реплики. Владелец продлевает ключ, остальные пропускают цикл."""
    try:
        acquired = await redis.set(LEADER_KEY, holder, nx=True, ex=ttl_seconds)
        if acquired:
            return True
        current = await redis.get(LEADER_KEY)
        if current == holder:
            await redis.expire(LEADER_KEY, ttl_seconds)
            return True
    except RedisError:
        log.exception("feed leader lock failed")
    return False
