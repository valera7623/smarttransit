"""Один проход по GTFS: календарь и отправления, без замены каталога маршрутов.

Полный stop_times не держим в памяти. Пачки сливаются в Postgres, повторный
запуск дополняет уже записанные минуты.
"""

from __future__ import annotations

import io
import logging
import zipfile
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone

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


def schedule_status_message(
    state: str,
    *,
    calls: int,
    stops: int,
    rows: int,
    batches_done: int = 0,
    batches_total: int | None = None,
) -> str:
    """Текст для клиента и /schedule/status. Числа берутся из уже записанного прогресса."""
    batch = _batch_note(batches_done, batches_total)
    if state == "ready":
        if stops:
            return f"Расписание загружено: {stops} остановок, {calls} записей"
        return "Расписание загружено"
    if state == "partial":
        progress = f" разобрано {rows} отправлений." if rows else ""
        places = f"{stops} остановок" if stops else "основные маршруты"
        return f"Расписание уже есть: {places}.{progress}{batch} Полная загрузка ещё идёт"
    if state == "loading":
        if rows:
            pause = "." if batch else ""
            return f"Расписание загружается… разобрано {rows} отправлений{pause}{batch}"
        if batch:
            return f"Расписание загружается…{batch}"
        return "Расписание загружается…"
    return "Расписание ещё не загружено"


def _batch_note(batches_done: int, batches_total: int | None) -> str:
    if batches_done <= 0:
        return ""
    total = f" из {batches_total}" if batches_total else ""
    return f" Пачка {batches_done}{total}."


def schedule_failure_text(exc: BaseException) -> str:
    """Короткий текст для last_error. Полный traceback остаётся в логе worker."""
    detail = " ".join(str(exc).split())
    if not detail or detail == exc.__class__.__name__:
        return exc.__class__.__name__[:500]
    return f"{exc.__class__.__name__}: {detail}"[:500]


def schedule_stall_reason(
    state: str,
    last_progress_at: datetime | None,
    now: datetime,
    *,
    after_seconds: int,
) -> str | None:
    """loading и partial без нового успешного шага дольше порога — импорт застрял."""
    if state not in {"loading", "partial"} or last_progress_at is None or after_seconds <= 0:
        return None
    progress = last_progress_at if last_progress_at.tzinfo else last_progress_at.replace(tzinfo=timezone.utc)
    current = now if now.tzinfo else now.replace(tzinfo=timezone.utc)
    lag = current - progress
    if lag < timedelta(seconds=after_seconds):
        return None
    minutes = max(1, int(lag.total_seconds() // 60))
    return f"Импорт расписания не двигается: {state}, пауза {minutes} мин"


@dataclass(frozen=True)
class ScheduleProgress:
    state: str
    calls: int
    stops: int
    rows: int
    last_error: str | None = None
    last_progress_at: datetime | None = None
    batches_done: int = 0
    batches_total: int | None = None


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
        await remember_schedule_error(RuntimeError("Каталог маршрутов ещё не готов, импорт расписания пропущен"))
        return
    try:
        await _set_meta("loading", rows=0)
        await _note_progress(batches_done=0, clear_error=True)
        await _write_meta({"schedule_batches_total": ""})
        log.info("schedule import started, routes=%s stops=%s", len(routes), len(stops))
        with zipfile.ZipFile(io.BytesIO(payload)) as archive:
            await _store_calendar(archive, routes)
            seen, batches_done = await _store_calls(archive, routes, stops)
        await _set_meta("ready", rows=seen)
        await _note_progress(rows=seen, batches_done=batches_done, batches_total=batches_done, clear_error=True)
        clear_calendar_cache()
        log.info("schedule phase=ready kept=%s batches=%s", seen, batches_done)
    except Exception as exc:
        await remember_schedule_error(exc)
        raise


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


async def _store_calls(archive: zipfile.ZipFile, routes: dict[str, int], stops: dict[str, int]) -> tuple[int, int]:
    if "trips.txt" not in archive.namelist() or "stop_times.txt" not in archive.namelist():
        log.warning("gtfs has no trips or stop_times")
        return 0, 0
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
    batches_done = 0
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
            batches_done += 1
            for done in priority_batch:
                batch.pop(done, None)
            priority_batch = {}
            if not partial:
                partial = True
                await _set_meta("partial", rows=seen)
                log.info("schedule phase=priority kept=%s routes=%s batch=%s", seen, len(priority), batches_done)
            await _note_progress(rows=seen, batches_done=batches_done)
        if len(batch) >= 4000:
            await _flush(batch)
            batches_done += 1
            batch = {}
            await _note_progress(rows=seen, batches_done=batches_done)
        if seen % 100_000 == 0:
            # Счётчик в app_meta, чтобы /schedule/status не ждал конца zip.
            await _note_progress(rows=seen, batches_done=batches_done)
            log.info("schedule phase=%s kept=%s batch=%s", "priority" if not partial else "calls", seen, batches_done)
    if priority_batch:
        await _flush(priority_batch)
        batches_done += 1
    if batch:
        await _flush(batch)
        batches_done += 1
    if not partial and seen:
        await _set_meta("partial", rows=seen)
    await _note_progress(rows=seen, batches_done=batches_done)
    log.info("schedule phase=calls finished kept=%s batches=%s", seen, batches_done)
    return seen, batches_done


async def read_schedule_status() -> ScheduleProgress:
    try:
        async with SessionLocal() as session:
            meta = await session.scalar(text("SELECT value FROM app_meta WHERE key = 'schedule'"))
            rows_raw = await session.scalar(text("SELECT value FROM app_meta WHERE key = 'schedule_rows'"))
            error_raw = await session.scalar(text("SELECT value FROM app_meta WHERE key = 'schedule_error'"))
            progress_raw = await session.scalar(text("SELECT value FROM app_meta WHERE key = 'schedule_progress_at'"))
            done_raw = await session.scalar(text("SELECT value FROM app_meta WHERE key = 'schedule_batches_done'"))
            total_raw = await session.scalar(text("SELECT value FROM app_meta WHERE key = 'schedule_batches_total'"))
            calls = int(await session.scalar(text("SELECT COUNT(*) FROM scheduled_calls")) or 0)
            stops = int(await session.scalar(text("SELECT COUNT(DISTINCT stop_id) FROM scheduled_calls")) or 0)
    except Exception:
        log.warning("schedule status unavailable", exc_info=True)
        return ScheduleProgress(state="absent", calls=0, stops=0, rows=0)
    error = str(error_raw).strip() if error_raw else ""
    return ScheduleProgress(
        state=interpret_schedule_state(None if meta is None else str(meta), calls),
        calls=calls,
        stops=stops,
        rows=_parse_count(rows_raw),
        last_error=error or None,
        last_progress_at=_parse_progress_at(None if progress_raw is None else str(progress_raw)),
        batches_done=_parse_count(done_raw),
        batches_total=_parse_optional_count(total_raw),
    )


def _parse_count(raw: object) -> int:
    parsed = _parse_optional_count(raw)
    return 0 if parsed is None else parsed


def _parse_optional_count(raw: object) -> int | None:
    if raw is None or str(raw).strip() == "":
        return None
    try:
        return int(str(raw))
    except (TypeError, ValueError):
        return None


def _parse_progress_at(raw: str | None) -> datetime | None:
    if not raw:
        return None
    try:
        parsed = datetime.fromisoformat(raw)
    except ValueError:
        return None
    if parsed.tzinfo is None:
        return parsed.replace(tzinfo=timezone.utc)
    return parsed


async def remember_schedule_error(exc: BaseException) -> None:
    try:
        await _write_meta({"schedule_error": schedule_failure_text(exc)})
    except Exception:
        log.warning("schedule error was not stored", exc_info=True)


def _clock() -> str:
    return datetime.now(timezone.utc).isoformat()


async def _note_progress(
    *,
    rows: int | None = None,
    batches_done: int | None = None,
    batches_total: int | None = None,
    clear_error: bool = False,
) -> None:
    values = {"schedule_progress_at": _clock()}
    if rows is not None:
        values["schedule_rows"] = str(rows)
    if batches_done is not None:
        values["schedule_batches_done"] = str(batches_done)
    if batches_total is not None:
        values["schedule_batches_total"] = str(batches_total)
    if clear_error:
        values["schedule_error"] = ""
    await _write_meta(values)


async def _write_meta(values: dict[str, str]) -> None:
    if not values:
        return
    async with SessionLocal() as session:
        await session.execute(
            text(
                """
                INSERT INTO app_meta (key, value)
                VALUES (:key, :value)
                ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value
                """
            ),
            [{"key": key, "value": value} for key, value in values.items()],
        )
        await session.commit()


async def _set_meta(value: str, *, rows: int | None = None) -> None:
    values = {"schedule": value, "schedule_progress_at": _clock()}
    if rows is not None:
        values["schedule_rows"] = str(rows)
    if value in ("loading", "partial", "ready"):
        values["schedule_error"] = ""
    await _write_meta(values)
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
