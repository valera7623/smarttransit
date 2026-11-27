"""Расписание GTFS как запасной прогноз, когда живых данных нет.

В поиске поездки и на карте по-прежнему важнее realtime. Сюда попадаем
только за ближайшими отправлениями конкретной остановки.
"""

from __future__ import annotations

import logging
from datetime import date, datetime, timedelta, timezone
from zoneinfo import ZoneInfo

from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

from app.domain.transit import TransitGraph
from app.schemas.dto import ArrivalOut

log = logging.getLogger(__name__)

CITY_TZ = ZoneInfo("Europe/Moscow")
_CALENDAR: tuple[float, dict[str, tuple[int, date, date]], set[tuple[str, date]], set[tuple[str, date]]] | None = None


def parse_gtfs_clock(value: str) -> int | None:
    """GTFS допускает часы больше 23: это ещё вчерашний служебный день."""
    parts = value.strip().split(":")
    if len(parts) < 2:
        return None
    try:
        hours, minutes = int(parts[0]), int(parts[1])
        seconds = int(parts[2]) if len(parts) > 2 else 0
    except ValueError:
        return None
    if minutes < 0 or seconds < 0 or minutes > 59 or seconds > 59 or hours < 0:
        return None
    return hours * 3600 + minutes * 60 + seconds


def parse_gtfs_date(value: str) -> date | None:
    raw = value.strip()
    if len(raw) != 8 or not raw.isdigit():
        return None
    try:
        return date(int(raw[0:4]), int(raw[4:6]), int(raw[6:8]))
    except ValueError:
        return None


def weekday_mask(monday: str, tuesday: str, wednesday: str, thursday: str, friday: str, saturday: str, sunday: str) -> int:
    flags = (monday, tuesday, wednesday, thursday, friday, saturday, sunday)
    mask = 0
    for index, flag in enumerate(flags):
        if flag.strip() == "1":
            mask |= 1 << index
    return mask


def service_runs(
    service_id: str,
    weekdays: int,
    start: date,
    end: date,
    day: date,
    added: set[tuple[str, date]],
    removed: set[tuple[str, date]],
) -> bool:
    key = (service_id, day)
    if key in removed:
        return False
    if key in added:
        return True
    if day < start or day > end:
        return False
    return bool(weekdays & (1 << day.weekday()))


def next_departures(departures: list[int], now_seconds: int, limit: int = 2) -> list[int]:
    """Секунды до ближайших отправлений. Время после полуночи переносится на завтра."""
    etas: list[int] = []
    for departure in departures:
        delta = departure - now_seconds
        if delta < -30:
            delta += 86400
        if delta < -30:
            continue
        etas.append(max(0, delta))
    etas.sort()
    unique: list[int] = []
    for eta in etas:
        if unique and unique[-1] == eta:
            continue
        unique.append(eta)
        if len(unique) >= limit:
            break
    return unique


def blend_arrivals(realtime: list[ArrivalOut], scheduled: list[ArrivalOut]) -> list[ArrivalOut]:
    """Живой и надёжный прогноз оставляем. Расписание закрывает дыры и устаревшие ряды."""
    if not scheduled:
        return realtime
    reliable_routes = {row.route_id for row in realtime if row.reliable and row.eta_seconds is not None}
    covered = {row.route_id for row in scheduled}
    kept = [
        row
        for row in realtime
        if not (row.eta_seconds is None and row.route_id in covered and not row.reliable)
    ]
    extra = [row for row in scheduled if row.route_id not in reliable_routes]
    rows = kept + extra
    rows.sort(key=lambda item: (item.eta_seconds is None, item.eta_seconds or 0, item.source != "realtime"))
    return rows


def clear_calendar_cache() -> None:
    global _CALENDAR
    _CALENDAR = None


async def schedule_arrivals(
    session: AsyncSession,
    graph: TransitGraph,
    stop_id: int,
    now: datetime,
) -> list[ArrivalOut]:
    local = now.astimezone(CITY_TZ)
    day = local.date()
    now_seconds = local.hour * 3600 + local.minute * 60 + local.second
    try:
        services, added, removed = await _calendar(session)
        calls = (
            await session.execute(
                text(
                    """
                    SELECT route_id, service_id, departures
                    FROM scheduled_calls
                    WHERE stop_id = :stop_id
                    """
                ),
                {"stop_id": stop_id},
            )
        ).mappings().all()
    except Exception:
        log.warning("schedule lookup failed for stop %s", stop_id, exc_info=True)
        return []
    rows: list[ArrivalOut] = []
    for call in calls:
        route = graph.routes.get(int(call["route_id"]))
        service_id = str(call["service_id"])
        service = services.get(service_id)
        if route is None or service is None:
            continue
        weekdays, start, end = service
        if not service_runs(service_id, weekdays, start, end, day, added, removed):
            continue
        for eta in next_departures(_unpack(call["departures"]), now_seconds):
            moment = local.replace(hour=0, minute=0, second=0, microsecond=0) + timedelta(seconds=now_seconds + eta)
            rows.append(
                ArrivalOut(
                    route_id=route.id,
                    route_short_name=route.short_name,
                    headsign=route.headsign(0),
                    transport_type=route.transport_type,
                    color=route.color,
                    eta_seconds=eta,
                    uncertainty_seconds=0,
                    freshness="lost",
                    observed_at=moment.astimezone(timezone.utc),
                    reliable=False,
                    source="schedule",
                    message="по расписанию",
                )
            )
    rows.sort(key=lambda item: item.eta_seconds or 0)
    return rows[:12]


def _unpack(raw: object) -> list[int]:
    if isinstance(raw, list):
        return [int(item) for item in raw]
    if not isinstance(raw, str) or not raw.strip():
        return []
    values: list[int] = []
    for part in raw.replace("{", "").replace("}", "").split(","):
        part = part.strip()
        if part:
            values.append(int(part))
    return values


async def _calendar(session: AsyncSession):
    global _CALENDAR
    import time

    if _CALENDAR is not None and time.monotonic() - _CALENDAR[0] < 600:
        return _CALENDAR[1], _CALENDAR[2], _CALENDAR[3]
    services: dict[str, tuple[int, date, date]] = {}
    for row in (await session.execute(text("SELECT service_id, weekdays, start_date, end_date FROM service_days"))).mappings():
        services[str(row["service_id"])] = (int(row["weekdays"]), row["start_date"], row["end_date"])
    added: set[tuple[str, date]] = set()
    removed: set[tuple[str, date]] = set()
    for row in (await session.execute(text("SELECT service_id, on_date, added FROM service_exceptions"))).mappings():
        key = (str(row["service_id"]), row["on_date"])
        if row["added"]:
            added.add(key)
        else:
            removed.add(key)
    _CALENDAR = (time.monotonic(), services, added, removed)
    return services, added, removed
