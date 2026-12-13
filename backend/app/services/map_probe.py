"""Разбор ответов тайлов и OSRM без сети. Сам опрос — в map_status.

Формат для мониторинга стабилен: у tiles и osrm всегда три поля
state, latency_ms и detail. state — ok, down или off.
"""

from __future__ import annotations


def classify_osrm(status: int, payload: object) -> tuple[str, str]:
    if status != 200:
        return "down", f"http_{status}"
    if not isinstance(payload, dict):
        return "down", "bad_json"
    code = payload.get("code")
    if code == "Ok":
        return "ok", ""
    if isinstance(code, str) and code:
        return "down", f"osrm_{code}"
    return "down", "osrm_unknown"


def classify_tile(status: int, body: bytes | None) -> tuple[str, str]:
    if status != 200:
        return "down", f"http_{status}"
    if body and body.startswith(b"\x89PNG"):
        return "ok", ""
    return "down", "not_png"


def probe_view(state: str, detail: str, latency_ms: int | None) -> dict[str, object]:
    return {"state": state, "latency_ms": latency_ms, "detail": detail}


def off_view() -> dict[str, object]:
    return probe_view("off", "not_configured", None)
