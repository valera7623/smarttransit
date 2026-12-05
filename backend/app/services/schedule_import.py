"""Один проход по GTFS: календарь и отправления, без замены каталога маршрутов.

Полный stop_times не держим в памяти. Пачки сливаются в Postgres, повторный
запуск дополняет уже записанные минуты.
"""

from __future__ import annotations

import io
import logging
import zipfile
from datetime import date

from sqlalchemy import Integer, bindparam, text
from sqlalchemy.dialects.postgresql import ARRAY

from app.core.db import SessionLocal
from app.services.schedule import clear_calendar_cache, parse_gtfs_clock, parse_gtfs_date, weekday_mask

log = logging.getLogger(__name__)

# Сначала пишем маршруты с наибольшим числом рейсов, чтобы прогноз появился до конца файла.
PRIORITY_ROUTES = 40
PRIORITY_BATCH = 400

_UPSERT = text(
    """
    INSERT INTO scheduled_calls (route_id, stop_id, service_id, departures)
    VALUES (:route_id, :stop_id, :service_id, :departures)
    ON CONFLICT (route_id, stop_id, service_id) DO UPDATE
    SET departures = (
        SELECT ARRAY(
            SELECT DISTINCT value
            FROM unnest(scheduled_calls.departures || EXCLUDED.departures) AS value
            ORDER BY value
        )
    )
    """
).bindparams(bindparam("departures", type_=ARRAY(Integer)))


def departures_as_list(value: object) -> list[int]:
    """integer[] принимает только список. '{19800,20820}' разбираем, если пачка уже стала строкой."""
    if value is None:
        return []
    if isinstance(value, str):
        raw = value.strip()
        if raw.startswith("{") and raw.endswith("}"):
            raw = raw[1:-1]
        if not raw.strip():
            return []
        parts = raw.split(",")
    elif isinstance(value, (list, tuple, set)):
        parts = list(value)
    else:
        return []
    numbers: list[int] = []
    for part in parts:
        try:
            numbers.append(int(str(part).strip()))
        except (TypeError, ValueError):
            continue
    return numbers


async def ensure_schedule_tables() -> None:
    async with SessionLocal() as session:
        await session.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS service_days (
                    service_id TEXT PRIMARY KEY,
                    weekdays SMALLINT NOT NULL,
                    start_date DATE NOT NULL,
                    end_date DATE NOT NULL
                )
                """
            )
        )
        await session.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS service_exceptions (
                    service_id TEXT NOT NULL,
                    on_date DATE NOT NULL,
                    added BOOLEAN NOT NULL,
                    PRIMARY KEY (service_id, on_date)
                )
                """
            )
        )
        await session.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS scheduled_calls (
                    route_id SMALLINT NOT NULL,
                    stop_id INTEGER NOT NULL,
                    service_id TEXT NOT NULL,
                    departures INTEGER[] NOT NULL,
                    PRIMARY KEY (route_id, stop_id, service_id)
                )
                """
            )
        )
        await session.execute(text("CREATE INDEX IF NOT EXISTS scheduled_calls_stop_idx ON scheduled_calls (stop_id)"))
        await session.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS app_meta (
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL
                )
                """
            )
        )
        await session.commit()


def priority_route_ids(trip_counts: dict[str, int], limit: int = PRIORITY_ROUTES) -> set[str]:
    ranked = sorted(trip_counts.items(), key=lambda item: (-item[1], item[0]))
    return {route_id for route_id, _ in ranked[:limit]}


def interpret_schedule_state(meta: str | None, stored_calls: int) -> str:
    """ready — импорт закончен, partial — уже можно спрашивать часть остановок."""
    if meta == "ready":
        return "ready"
    if meta == "partial" or stored_calls > 0:
        return "partial"
    if meta == "loading":
        return "loading"
    return "absent"


def schedule_status_message(state: str, *, calls: int, stops: int, rows: int) -> str:
    """Текст для клиента и /schedule/status. Числа берутся из уже записанного прогресса."""
    if state == "ready":
        if stops:
            return f"Расписание загружено: {stops} остановок, {calls} записей"
        return "Расписание загружено"
    if state == "partial":
        progress = f" разобрано {rows} отправлений." if rows else ""
        places = f"{stops} остановок" if stops else "основные маршруты"
        return f"Расписание уже есть: {places}.{progress} Полная загрузка ещё идёт"
    if state == "loading":
        if rows:
            return f"Расписание загружается… разобрано {rows} отправлений"
        return "Расписание загружается…"
    return "Расписание ещё не загружено"


async def schedule_is_ready() -> bool:
    try:
        async with SessionLocal() as session:
            value = await session.scalar(text("SELECT value FROM app_meta WHERE key = 'schedule'"))
        return value == "ready"
    except Exception:
        return False


async def import_schedule(payload: bytes) -> None:
    async with SessionLocal() as session:
        routes = {
            row["gtfs_id"]: int(row["id"])
            for row in (await session.execute(text("SELECT id, gtfs_id FROM routes WHERE gtfs_id IS NOT NULL"))).mappings()
        }
        stops = {
            row["gtfs_id"]: int(row["id"])
            for row in (await session.execute(text("SELECT id, gtfs_id FROM stops WHERE gtfs_id IS NOT NULL"))).mappings()
        }
    if len(routes) < 10 or len(stops) < 10:
        log.info("schedule import skipped: catalog is not ready")
        return
    await _set_meta("loading", rows=0)
    log.info("schedule import started, routes=%s stops=%s", len(routes), len(stops))
    with zipfile.ZipFile(io.BytesIO(payload)) as archive:
        await _store_calendar(archive, routes)
        await _store_calls(archive, routes, stops)
    await _set_meta("ready")
    clear_calendar_cache()
    log.info("schedule phase=ready")


async def _store_calendar(archive: zipfile.ZipFile, routes: dict[str, int]) -> None:
    names = set(archive.namelist())
    services: dict[str, tuple[int, date, date]] = {}
    if "calendar.txt" in names:
        for row in _csv(archive, "calendar.txt"):
            service_id = row.get("service_id", "").strip()
            start = parse_gtfs_date(row.get("start_date", ""))
            end = parse_gtfs_date(row.get("end_date", ""))
            if not service_id or start is None or end is None:
                continue
            services[service_id] = (
                weekday_mask(
                    row.get("monday", "0"),
                    row.get("tuesday", "0"),
                    row.get("wednesday", "0"),
                    row.get("thursday", "0"),
                    row.get("friday", "0"),
                    row.get("saturday", "0"),
                    row.get("sunday", "0"),
                ),
                start,
                end,
            )
    added: list[tuple[str, date]] = []
    removed: list[tuple[str, date]] = []
    if "calendar_dates.txt" in names:
        for row in _csv(archive, "calendar_dates.txt"):
            service_id = row.get("service_id", "").strip()
            day = parse_gtfs_date(row.get("date", ""))
            if not service_id or day is None:
                continue
            if row.get("exception_type", "").strip() == "1":
                added.append((service_id, day))
                services.setdefault(service_id, (0, day, day))
            elif row.get("exception_type", "").strip() == "2":
                removed.append((service_id, day))
    # Рейсы без календаря не выкидываем: иначе запасной прогноз молчит весь день.
    seen = _service_ids(archive, routes)
    for service_id in seen:
        services.setdefault(service_id, (127, date(2000, 1, 1), date(2100, 1, 1)))
    async with SessionLocal() as session:
        await session.execute(text("DELETE FROM service_exceptions"))
        await session.execute(text("DELETE FROM service_days"))
        if services:
            await session.execute(
                text(
                    """
                    INSERT INTO service_days (service_id, weekdays, start_date, end_date)
                    VALUES (:service_id, :weekdays, :start_date, :end_date)
                    """
                ),
                [
                    {"service_id": service_id, "weekdays": weekdays, "start_date": start, "end_date": end}
                    for service_id, (weekdays, start, end) in services.items()
                ],
            )
        if added or removed:
            await session.execute(
                text(
                    """
                    INSERT INTO service_exceptions (service_id, on_date, added)
                    VALUES (:service_id, :on_date, :added)
                    ON CONFLICT (service_id, on_date) DO UPDATE SET added = EXCLUDED.added
                    """
                ),
                [
                    {"service_id": service_id, "on_date": day, "added": True}
                    for service_id, day in added
                ]
                + [
                    {"service_id": service_id, "on_date": day, "added": False}
                    for service_id, day in removed
                ],
            )
        await session.commit()


def _service_ids(archive: zipfile.ZipFile, routes: dict[str, int]) -> set[str]:
    found: set[str] = set()
    if "trips.txt" not in archive.namelist():
        return found
    for row in _csv(archive, "trips.txt"):
        if row.get("route_id", "").strip() not in routes:
            continue
        service_id = row.get("service_id", "").strip()
        if service_id:
            found.add(service_id)
    return found


async def _store_calls(archive: zipfile.ZipFile, routes: dict[str, int], stops: dict[str, int]) -> None:
    if "trips.txt" not in archive.namelist() or "stop_times.txt" not in archive.namelist():
        log.warning("gtfs has no trips or stop_times")
        return
    trips: dict[str, tuple[int, str]] = {}
    trip_counts: dict[str, int] = {}
    for row in _csv(archive, "trips.txt"):
        gtfs_route = row.get("route_id", "").strip()
        route_id = routes.get(gtfs_route)
        trip_id = row.get("trip_id", "").strip()
        service_id = row.get("service_id", "").strip()
        if route_id is None or not trip_id or not service_id:
            continue
        trips[trip_id] = (route_id, service_id)
        trip_counts[gtfs_route] = trip_counts.get(gtfs_route, 0) + 1
    priority = {routes[gtfs_id] for gtfs_id in priority_route_ids(trip_counts) if gtfs_id in routes}
    log.info("schedule priority routes=%s", len(priority))
    batch: dict[tuple[int, int, str], set[int]] = {}
    priority_batch: dict[tuple[int, int, str], set[int]] = {}
    seen = 0
    partial = False
    for row in _csv(archive, "stop_times.txt"):
        trip = trips.get(row.get("trip_id", "").strip())
        stop_id = stops.get(row.get("stop_id", "").strip())
        if trip is None or stop_id is None:
            continue
        clock = parse_gtfs_clock(row.get("departure_time") or row.get("arrival_time") or "")
        if clock is None:
            continue
        route_id, service_id = trip
        key = (route_id, stop_id, service_id)
        batch.setdefault(key, set()).add(clock)
        if route_id in priority:
            priority_batch.setdefault(key, set()).add(clock)
        seen += 1
        # Популярные маршруты сбрасываем чаще, чтобы прогноз открылся до конца zip.
        if len(priority_batch) >= PRIORITY_BATCH:
            await _flush(priority_batch)
            for done in priority_batch:
                batch.pop(done, None)
            priority_batch = {}
            if not partial:
                partial = True
                await _set_meta("partial", rows=seen)
                log.info("schedule phase=priority kept=%s routes=%s", seen, len(priority))
        if len(batch) >= 4000:
            await _flush(batch)
            batch = {}
        if seen % 100_000 == 0:
            # Счётчик в app_meta, чтобы /schedule/status не ждал конца zip.
            await _remember_rows(seen)
            log.info("schedule phase=%s kept=%s", "priority" if not partial else "calls", seen)
    await _flush(priority_batch)
    await _flush(batch)
    if not partial and seen:
        await _set_meta("partial", rows=seen)
    elif seen:
        await _remember_rows(seen)
    log.info("schedule phase=calls finished kept=%s", seen)


async def read_schedule_status() -> tuple[str, int, int, int]:
    try:
        async with SessionLocal() as session:
            meta = await session.scalar(text("SELECT value FROM app_meta WHERE key = 'schedule'"))
            rows_raw = await session.scalar(text("SELECT value FROM app_meta WHERE key = 'schedule_rows'"))
            calls = int(await session.scalar(text("SELECT COUNT(*) FROM scheduled_calls")) or 0)
            stops = int(await session.scalar(text("SELECT COUNT(DISTINCT stop_id) FROM scheduled_calls")) or 0)
    except Exception:
        log.warning("schedule status unavailable", exc_info=True)
        return "absent", 0, 0, 0
    rows = 0
    if rows_raw is not None:
        try:
            rows = int(rows_raw)
        except (TypeError, ValueError):
            rows = 0
    return interpret_schedule_state(None if meta is None else str(meta), calls), calls, stops, rows


async def _remember_rows(rows: int) -> None:
    async with SessionLocal() as session:
        await session.execute(
            text(
                """
                INSERT INTO app_meta (key, value) VALUES ('schedule_rows', :value)
                ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value
                """
            ),
            {"value": str(rows)},
        )
        await session.commit()


async def _set_meta(value: str, *, rows: int | None = None) -> None:
    async with SessionLocal() as session:
        await session.execute(
            text(
                """
                INSERT INTO app_meta (key, value) VALUES ('schedule', :value)
                ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value
                """
            ),
            {"value": value},
        )
        if rows is not None:
            await session.execute(
                text(
                    """
                    INSERT INTO app_meta (key, value) VALUES ('schedule_rows', :value)
                    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value
                    """
                ),
                {"value": str(rows)},
            )
        await session.commit()
    if value in ("partial", "ready"):
        clear_calendar_cache()


async def _flush(batch: dict[tuple[int, int, str], set[int]]) -> None:
    if not batch:
        return
    async with SessionLocal() as session:
        await session.execute(
            _UPSERT,
            [
                {
                    "route_id": route_id,
                    "stop_id": stop_id,
                    "service_id": service_id,
                    "departures": departures_as_list(sorted(times)),
                }
                for (route_id, stop_id, service_id), times in batch.items()
            ],
        )
        await session.commit()


def _csv(archive: zipfile.ZipFile, name: str):
    import csv

    with archive.open(name) as raw:
        yield from csv.DictReader(io.TextIOWrapper(raw, encoding="utf-8-sig", newline=""))
