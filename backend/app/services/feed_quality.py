"""Сводка качества живого фида.

Считается по уже опубликованным координатам: сколько машин ещё можно
считать живыми, насколько они старые и какая доля маршрутов ими покрыта.
"""

from __future__ import annotations

import logging
from datetime import datetime

from app.core.freshness import classify, is_reliable
from app.schemas.dto import FeedStatusOut, VehicleOut

log = logging.getLogger(__name__)

# Падение больше чем на 40% при заметном парке — это уже не одна машина на обеде.
DROP_RATIO = 0.6
DROP_MIN_BEFORE = 40


def measure_feed(
    vehicles: list[VehicleOut],
    *,
    routes_total: int,
    now: datetime,
    degraded: bool = False,
    message: str | None = None,
    notice: str | None = None,
) -> FeedStatusOut:
    ages = [max(0.0, (now - vehicle.observed_at).total_seconds()) for vehicle in vehicles]
    online_ids = {
        vehicle.route_id
        for vehicle, age in zip(vehicles, ages)
        if is_reliable(classify(age))
    }
    online = sum(1 for age in ages if is_reliable(classify(age)))
    mean = None if not ages else round(sum(ages) / len(ages), 1)
    mid = _median(ages)
    routes_live = len(online_ids)
    percent = 0 if routes_total <= 0 else round(100 * routes_live / routes_total)
    if online == 0 and degraded:
        level = "offline"
    elif mid is None:
        level = "lost"
    else:
        level = classify(mid)
    return FeedStatusOut(
        server_time=now,
        vehicles_total=len(vehicles),
        vehicles_online=online,
        age_mean_seconds=mean,
        age_median_seconds=None if mid is None else round(mid, 1),
        routes_total=routes_total,
        routes_live=routes_live,
        routes_live_percent=percent,
        level=level,
        degraded=degraded,
        message=message,
        notice=notice,
    )


def feed_is_degraded(status: FeedStatusOut) -> bool:
    """Деградация — это не одна устаревшая машина, а фид, которому уже нельзя верить целиком."""
    return status.level in ("stale", "lost", "offline") or bool(status.notice)


def alert_events(previous: FeedStatusOut | None, current: FeedStatusOut) -> list[str]:
    """События только на переходе, иначе каждый цикл фида слал бы одно и то же."""
    events: list[str] = []
    was = False if previous is None else feed_is_degraded(previous)
    now = feed_is_degraded(current)
    if now and not was:
        events.append("feed_degraded")
    if was and not now:
        events.append("feed_recovered")
    if current.notice and (previous is None or current.notice != previous.notice):
        events.append("vehicles_dropped")
    previous_mean = 0.0 if previous is None or previous.age_mean_seconds is None else previous.age_mean_seconds
    current_mean = 0.0 if current.age_mean_seconds is None else current.age_mean_seconds
    if previous_mean < 45 and current_mean >= 60:
        events.append("age_grew")
    return events


def feed_alert_message(events: list[str], status: FeedStatusOut) -> str:
    """Одна строка для лога: переход, размер парка, возраст и уровень."""
    if status.age_mean_seconds is None:
        age = "нет данных"
    else:
        age = f"{status.age_mean_seconds:g} с"
    body = (
        f"{status.vehicles_online} из {status.vehicles_total} машин, "
        f"средний возраст {age}, уровень {status.level}, "
        f"маршрутов на линии {status.routes_live_percent}%"
    )
    notes = [note for note in (status.message, status.notice) if note]
    if notes:
        body = f"{body}. {'; '.join(notes)}"
    if "feed_recovered" in events and "feed_degraded" not in events:
        return f"feed recovered: {body}"
    if "feed_degraded" in events:
        return f"feed degraded: {body}"
    return f"feed alert {','.join(events)}: {body}"


def log_feed_quality(status: FeedStatusOut) -> None:
    payload = {
        "event": "feed_quality",
        "level": status.level,
        "vehicles_online": status.vehicles_online,
        "vehicles_total": status.vehicles_total,
        "age_mean_seconds": status.age_mean_seconds,
        "age_median_seconds": status.age_median_seconds,
        "routes_live_percent": status.routes_live_percent,
        "degraded": status.degraded,
        "notice": status.notice,
    }
    if feed_is_degraded(status):
        log.warning("feed degraded %s", payload)
    else:
        log.info("feed quality %s", payload)


def disappearance_notice(previous_online: int | None, online: int) -> str | None:
    """Массовое пропадание, а не обычный сход одной машины с линии."""
    if previous_online is None or previous_online < DROP_MIN_BEFORE:
        return None
    if online >= previous_online * DROP_RATIO:
        return None
    text = f"Много машин пропало из фида: было {previous_online}, осталось {online}"
    log.warning(text)
    return text


def _median(values: list[float]) -> float | None:
    if not values:
        return None
    ordered = sorted(values)
    mid = len(ordered) // 2
    if len(ordered) % 2:
        return ordered[mid]
    return (ordered[mid - 1] + ordered[mid]) / 2
