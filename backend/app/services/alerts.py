"""Внешний сигнал о фиде. Пустой ALERT_WEBHOOK_URL оставляет только лог."""

from __future__ import annotations

import logging
import time

import httpx

from app.core.config import settings
from app.schemas.dto import FeedStatusOut
from app.services.feed_quality import alert_events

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
    log.warning("feed alert %s", payload)
    if not settings.alert_webhook_url:
        return
    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            response = await client.post(settings.alert_webhook_url, json=payload)
            response.raise_for_status()
    except Exception:
        log.exception("feed alert webhook failed")
