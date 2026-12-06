import asyncio
import logging
from datetime import datetime, timedelta, timezone
from email.message import EmailMessage

from app.services import mail
from app.services.accounts import password_change_problem
from app.services.schedule_import import (
    ScheduleProgress,
    departures_as_list,
    interpret_schedule_state,
    priority_route_ids,
    schedule_failure_text,
    schedule_stall_reason,
    schedule_status_message,
)


def test_without_smtp_the_link_stays_in_the_log(caplog, monkeypatch) -> None:
    monkeypatch.setattr(mail.settings, "smtp_host", "")
    sent = asyncio.run(mail.send_confirmation("person@example.com", "https://agentbi.online/api/v1/auth/confirm?token=abc"))
    assert sent is False
    assert any("SMTP не настроен" in record.message and "token=abc" in record.message for record in caplog.records)


def test_confirmation_is_sent_through_smtp(monkeypatch) -> None:
    delivered: dict[str, str] = {}

    class FakeSMTP:
        def __init__(self, host: str, port: int, timeout: int = 20) -> None:
            delivered["host"] = host
            delivered["port"] = str(port)

        def __enter__(self) -> "FakeSMTP":
            return self

        def __exit__(self, *args) -> bool:
            return False

        def starttls(self) -> None:
            delivered["tls"] = "yes"

        def login(self, user: str, password: str) -> None:
            delivered["user"] = user

        def send_message(self, message: EmailMessage) -> None:
            delivered["to"] = str(message["To"])
            delivered["body"] = message.get_content()

    monkeypatch.setattr(mail.settings, "smtp_host", "smtp.example.com")
    monkeypatch.setattr(mail.settings, "smtp_port", 587)
    monkeypatch.setattr(mail.settings, "smtp_user", "bot@example.com")
    monkeypatch.setattr(mail.settings, "smtp_password", "secret")
    monkeypatch.setattr(mail.settings, "smtp_from", "SmartTransit <bot@example.com>")
    monkeypatch.setattr(mail.settings, "smtp_tls", True)
    monkeypatch.setattr(mail.settings, "smtp_ssl", False)
    monkeypatch.setattr(mail.smtplib, "SMTP", FakeSMTP)
    link = "https://agentbi.online/api/v1/auth/confirm?token=abc"
    assert asyncio.run(mail.send_confirmation("person@example.com", link)) is True
    assert delivered["host"] == "smtp.example.com"
    assert delivered["port"] == "587"
    assert delivered.get("tls") == "yes"
    assert delivered["to"] == "person@example.com"
    assert link in delivered["body"]


def test_port_465_uses_implicit_ssl(monkeypatch) -> None:
    used: dict[str, str] = {}

    class FakeSSL:
        def __init__(self, host: str, port: int, timeout: int = 20) -> None:
            used["mode"] = "ssl"
            used["port"] = str(port)

        def __enter__(self) -> "FakeSSL":
            return self

        def __exit__(self, *args) -> bool:
            return False

        def login(self, user: str, password: str) -> None:
            used["user"] = user

        def send_message(self, message: EmailMessage) -> None:
            used["to"] = str(message["To"])

    class Plain:
        def __init__(self, *args, **kwargs) -> None:
            used["mode"] = "plain"

        def __enter__(self) -> "Plain":
            return self

        def __exit__(self, *args) -> bool:
            return False

    monkeypatch.setattr(mail.settings, "smtp_host", "smtp.timeweb.ru")
    monkeypatch.setattr(mail.settings, "smtp_port", 465)
    monkeypatch.setattr(mail.settings, "smtp_user", "box@example.com")
    monkeypatch.setattr(mail.settings, "smtp_password", "secret")
    monkeypatch.setattr(mail.settings, "smtp_from", "SmartTransit <box@example.com>")
    monkeypatch.setattr(mail.settings, "smtp_tls", True)
    monkeypatch.setattr(mail.settings, "smtp_ssl", False)
    monkeypatch.setattr(mail.smtplib, "SMTP_SSL", FakeSSL)
    monkeypatch.setattr(mail.smtplib, "SMTP", Plain)
    assert asyncio.run(mail.send_confirmation("person@example.com", "https://agentbi.online/x")) is True
    assert used["mode"] == "ssl"
    assert used["port"] == "465"
    assert used["to"] == "person@example.com"


def test_popular_routes_and_schedule_state() -> None:
    chosen = priority_route_ids({"slow": 2, "busy": 50, "mid": 10}, limit=2)
    assert chosen == {"busy", "mid"}
    assert interpret_schedule_state("loading", 0) == "loading"
    assert interpret_schedule_state("loading", 12) == "partial"
    assert interpret_schedule_state("ready", 12) == "ready"
    assert interpret_schedule_state(None, 0) == "absent"


def test_departures_are_stored_as_integers() -> None:
    assert departures_as_list("{19800,20820,21840}") == [19800, 20820, 21840]
    assert departures_as_list([19800, 20820]) == [19800, 20820]
    assert departures_as_list({19800}) == [19800]
    assert departures_as_list("") == []
    assert departures_as_list("{}") == []
    assert departures_as_list(None) == []
    assert departures_as_list("{19800,нет,20820}") == [19800, 20820]
    row = departures_as_list(sorted({21840, 19800}))
    assert row == [19800, 21840]
    assert all(isinstance(item, int) for item in row)


def test_schedule_status_names_progress() -> None:
    assert schedule_status_message("loading", calls=0, stops=0, rows=0) == "Расписание загружается…"
    loading = schedule_status_message("loading", calls=0, stops=0, rows=100_000)
    assert "100000" in loading
    partial = schedule_status_message("partial", calls=40, stops=12, rows=80_000)
    assert "12 остановок" in partial
    assert "80000" in partial
    ready = schedule_status_message("ready", calls=10, stops=4, rows=10)
    assert ready.startswith("Расписание загружено")
    assert schedule_status_message("absent", calls=0, stops=0, rows=0) == "Расписание ещё не загружено"


def test_schedule_stall_is_visible_and_not_repeated(caplog, monkeypatch) -> None:
    now = datetime(2026, 12, 6, 12, 0, tzinfo=timezone.utc)
    assert schedule_stall_reason("ready", now - timedelta(hours=2), now, after_seconds=1800) is None
    assert schedule_stall_reason("loading", now - timedelta(minutes=5), now, after_seconds=1800) is None
    assert schedule_stall_reason("partial", None, now, after_seconds=1800) is None
    stalled = schedule_stall_reason("partial", now - timedelta(minutes=31), now, after_seconds=1800)
    assert stalled is not None
    assert "partial" in stalled
    assert "31" in stalled
    broken = schedule_failure_text(ValueError("bad departures '{19800,нет}'"))
    assert broken.startswith("ValueError:")
    assert "нет" in broken
    assert "\n" not in broken
    loading = schedule_status_message("loading", calls=0, stops=0, rows=1000, batches_done=2)
    assert "Пачка 2." in loading
    assert "1000" in loading
    partial = schedule_status_message("partial", calls=1, stops=1, rows=1, batches_done=4, batches_total=9)
    assert "Пачка 4 из 9." in partial

    from app.services.alerts import ScheduleAlerter

    monkeypatch.setattr("app.services.alerts.settings.alert_webhook_url", "")
    monkeypatch.setattr("app.services.alerts.settings.alert_min_seconds", 300)
    monkeypatch.setattr("app.services.alerts.settings.schedule_stall_seconds", 1800)
    progress = ScheduleProgress(
        state="loading",
        calls=0,
        stops=0,
        rows=10,
        last_error=broken,
        last_progress_at=datetime.now(timezone.utc) - timedelta(minutes=40),
        batches_done=1,
    )
    alerter = ScheduleAlerter()
    with caplog.at_level(logging.WARNING, logger="app.services.alerts"):
        first = asyncio.run(alerter.observe(progress))
        warned = [record for record in caplog.records if record.levelno >= logging.WARNING]
        asyncio.run(alerter.observe(progress))
        warned_again = [record for record in caplog.records if record.levelno >= logging.WARNING]
    assert first is not None and "loading" in first
    assert len(warned_again) == len(warned)


def test_password_change_rejects_weak_or_same() -> None:
    assert password_change_problem("old-secret", "short") is not None
    assert password_change_problem("same-secret", "same-secret") is not None
    assert password_change_problem("", "long-enough") is not None
    assert password_change_problem("old-secret", "new-secret") is None
