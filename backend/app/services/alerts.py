"""Внешний сигнал о фиде. Пустой ALERT_WEBHOOK_URL оставляет только лог."""

from __future__ import annotations

import logging
import time
from datetime import datetime, timezone

import httpx

from app.core.config import settings
from app.schemas.dto import FeedStatusOut
from app.services.feed_quality import alert_events, feed_alert_message
from app.services.schedule_import import ScheduleProgress, schedule_stall_reason

log = logging.getLogger(__name__)


class FeedAlerter:
    def __init__(self) -> None:
        self._previous: FeedStatusOut | None = None
        self._last_sent = 0.0

    async def observe(self, status: FeedStatusOut) -> list[str]:
        events = alert_events(self._previous, status)
        self._previous = status
        if not events:
            return []
        # Восстановление шлём сразу. Повтор деградации не чаще alert_min_seconds.
        if events != ["feed_recovered"] and time.monotonic() - self._last_sent < settings.alert_min_seconds:
            log.info("feed alert suppressed %s", events)
            return events
        self._last_sent = time.monotonic()
        await _deliver(events, status)
        return events


class ScheduleAlerter:
    """Сигнал, что импорт расписания перестал двигаться. Готовый импорт молчит."""

    def __init__(self) -> None:
        self._last_sent = 0.0
        self._mark = ""

    async def observe(self, progress: ScheduleProgress) -> str | None:
        now = datetime.now(timezone.utc)
        reason = schedule_stall_reason(
            progress.state,
            progress.last_progress_at,
            now,
            after_seconds=settings.schedule_stall_seconds,
        )
        if reason is None:
            self._mark = ""
            return None
        mark = f"{progress.state}|{progress.last_progress_at}|{progress.batches_done}|{progress.last_error}"
        if mark == self._mark and time.monotonic() - self._last_sent < settings.alert_min_seconds:
            log.info("schedule stall alert suppressed")
            return reason
        self._mark = mark
        self._last_sent = time.monotonic()
        await _deliver_schedule(reason, progress)
        return reason


async def _deliver(events: list[str], status: FeedStatusOut) -> None:
    payload = {
        "events": events,
        "level": status.level,
        "vehicles_online": status.vehicles_online,
        "vehicles_total": status.vehicles_total,
        "age_mean_seconds": status.age_mean_seconds,
        "age_median_seconds": status.age_median_seconds,
        "routes_live_percent": status.routes_live_percent,
        "message": status.message,
        "notice": status.notice,
    }
    # Восстановление — отдельная строка. Повтор деградации режет observe.
    text = feed_alert_message(events, status)
    if "feed_recovered" in events and "feed_degraded" not in events:
        log.info(text)
    else:
        log.warning(text)
    if not settings.alert_webhook_url:
        return
    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            response = await client.post(settings.alert_webhook_url, json=payload)
            response.raise_for_status()
    except Exception:
        log.exception("feed alert webhook failed")


async def _deliver_schedule(reason: str, progress: ScheduleProgress) -> None:
    payload = {
        "events": ["schedule_stalled"],
        "state": progress.state,
        "calls": progress.calls,
        "stops": progress.stops,
        "rows": progress.rows,
        "batches_done": progress.batches_done,
        "batches_total": progress.batches_total,
        "last_error": progress.last_error,
        "last_progress_at": None if progress.last_progress_at is None else progress.last_progress_at.isoformat(),
        "message": reason,
    }
    log.warning("schedule alert %s", payload)
    if not settings.alert_webhook_url:
        return
    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            response = await client.post(settings.alert_webhook_url, json=payload)
            response.raise_for_status()
    except Exception:
        log.exception("schedule alert webhook failed")
