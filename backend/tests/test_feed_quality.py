from datetime import date, timedelta

from app.schemas.dto import ArrivalOut
from app.services.feed_quality import disappearance_notice, feed_is_degraded, measure_feed
from app.services.schedule import (
    blend_arrivals,
    next_departures,
    parse_gtfs_clock,
    service_runs,
    weekday_mask,
)
from tests.helpers import make_vehicle, utc


def test_feed_summary_uses_reliable_vehicles_and_median_age() -> None:
    now = utc(100)
    fresh = make_vehicle(now - timedelta(seconds=8), id="a")
    delayed = make_vehicle(now - timedelta(seconds=30), id="b", route_id=2)
    lost = make_vehicle(now - timedelta(seconds=200), id="c", route_id=3)
    status = measure_feed([fresh, delayed, lost], routes_total=10, now=now)
    assert status.vehicles_total == 3
    assert status.vehicles_online == 2
    assert status.routes_live == 2
    assert status.routes_live_percent == 20
    assert status.age_median_seconds == 30
    assert status.level == "delayed"


def test_stale_or_empty_feed_raises_an_alert() -> None:
    now = utc(100)
    fresh = measure_feed([make_vehicle(now - timedelta(seconds=8))], routes_total=4, now=now)
    stale = measure_feed([make_vehicle(now - timedelta(seconds=80))], routes_total=4, now=now)
    empty = measure_feed([], routes_total=4, now=now, degraded=True, message="фид молчит")
    assert feed_is_degraded(fresh) is False
    assert feed_is_degraded(stale) is True
    assert feed_is_degraded(empty) is True


def test_mass_disappearance_is_logged_only_for_a_sharp_drop() -> None:
    assert disappearance_notice(10, 1) is None
    assert disappearance_notice(100, 80) is None
    text = disappearance_notice(100, 40)
    assert text is not None
    assert "100" in text and "40" in text


def test_schedule_clock_and_next_departure_wrap_after_midnight() -> None:
    assert parse_gtfs_clock("08:10:00") == 8 * 3600 + 600
    assert parse_gtfs_clock("25:00:00") == 25 * 3600
    assert next_departures([8 * 3600, 18 * 3600], 9 * 3600, limit=2) == [9 * 3600, 23 * 3600]


def test_service_respects_weekdays_and_exceptions() -> None:
    monday = date(2026, 11, 23)
    sunday = date(2026, 11, 22)
    mask = weekday_mask("1", "1", "1", "1", "1", "0", "0")
    assert service_runs("wd", mask, date(2026, 1, 1), date(2026, 12, 31), monday, set(), set())
    assert not service_runs("wd", mask, date(2026, 1, 1), date(2026, 12, 31), sunday, set(), set())
    assert service_runs("wd", mask, date(2026, 1, 1), date(2026, 12, 31), sunday, {("wd", sunday)}, set())
    assert not service_runs("wd", mask, date(2026, 1, 1), date(2026, 12, 31), monday, set(), {("wd", monday)})


def test_blend_keeps_live_eta_and_fills_gaps_with_timetable() -> None:
    now = utc()
    live = ArrivalOut(
        route_id=1,
        route_short_name="12",
        headsign="Гамма",
        transport_type="bus",
        color="#2F6FED",
        eta_seconds=120,
        freshness="fresh",
        observed_at=now,
        reliable=True,
    )
    stale = ArrivalOut(
        route_id=2,
        route_short_name="5",
        headsign="Порт",
        transport_type="bus",
        color="#111111",
        eta_seconds=400,
        freshness="stale",
        observed_at=now,
        reliable=False,
        message="Прогноз приблизительный: данные устарели",
    )
    empty = ArrivalOut(
        route_id=3,
        route_short_name="7",
        headsign="Юг",
        transport_type="tram",
        color="#222222",
        eta_seconds=None,
        freshness="lost",
        reliable=False,
        message="Нет данных о транспорте на маршруте",
    )
    timetable = ArrivalOut(
        route_id=3,
        route_short_name="7",
        headsign="Юг",
        transport_type="tram",
        color="#222222",
        eta_seconds=600,
        freshness="lost",
        reliable=False,
        source="schedule",
        message="по расписанию",
    )
    rows = blend_arrivals([live, stale, empty], [timetable])
    assert [row.route_id for row in rows] == [1, 2, 3]
    assert rows[0].source == "realtime"
    assert rows[2].source == "schedule"
    assert rows[2].message == "по расписанию"
