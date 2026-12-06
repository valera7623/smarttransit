import logging
from datetime import datetime, timezone

from fastapi import APIRouter, WebSocket, WebSocketDisconnect
from redis.exceptions import RedisError

from app.schemas.dto import VehicleSnapshot
from app.services.cities import city_spec, primary_city, snapshot_key, source_payload, updates_channel
from app.services.live import empty_snapshot, load_snapshot, refresh_snapshot

log = logging.getLogger(__name__)


def _with_source(snapshot: VehicleSnapshot, city: str) -> VehicleSnapshot:
    # Снимок в Redis может быть без подписи. На сокет она ставится здесь, по городу соединения.
    return snapshot.model_copy(update=source_payload(city_spec(city)))

router = APIRouter(tags=["realtime"])


@router.websocket("/ws/vehicles")
async def vehicles_socket(websocket: WebSocket) -> None:
    """Каждый инстанс API подписан на один канал Redis.

    Опрос портала пишет снимок и публикует его один раз. Клиент получает
    обновление независимо от того, к какой реплике его привёл балансировщик.
    """
    await websocket.accept()
    redis = websocket.app.state.redis
    city = websocket.query_params.get("city") or primary_city()
    graphs = getattr(websocket.app.state, "graphs", {})
    if city not in graphs:
        city = primary_city()
    channel = updates_channel(city)
    pubsub = redis.pubsub()
    try:
        await pubsub.subscribe(channel)
        initial = await load_snapshot(redis, key=snapshot_key(city))
        await websocket.send_json(_with_source(initial, city).model_dump(mode="json"))
        while True:
            message = await pubsub.get_message(ignore_subscribe_messages=True, timeout=5.0)
            now = datetime.now(timezone.utc)
            if not message:
                await websocket.send_json(
                    {"type": "heartbeat", "server_time": now.isoformat(), **source_payload(city_spec(city))}
                )
                continue
            if message.get("type") != "message":
                continue
            data = message.get("data")
            if isinstance(data, bytes):
                data = data.decode()
            if not isinstance(data, str):
                continue
            try:
                snapshot = refresh_snapshot(VehicleSnapshot.model_validate_json(data), now)
            except Exception:
                log.exception("bad vehicle event")
                continue
            await websocket.send_json(_with_source(snapshot, city).model_dump(mode="json"))
    except WebSocketDisconnect:
        return
    except RedisError:
        log.exception("redis pubsub failed")
        try:
            now = datetime.now(timezone.utc)
            await websocket.send_json(
                empty_snapshot(now, "Лента координат недоступна").model_dump(mode="json")
            )
        except Exception:
            pass
    finally:
        try:
            await pubsub.unsubscribe(channel)
            await pubsub.aclose()
        except Exception:
            log.debug("pubsub close failed", exc_info=True)
