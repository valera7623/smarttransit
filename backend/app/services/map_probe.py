"""Разбор ответов тайлов и OSRM без сети. Сам опрос — в map_status."""


def classify_osrm(status: int, payload: object) -> str:
    if status == 200 and isinstance(payload, dict) and payload.get("code") == "Ok":
        return "ok"
    return "down"


def classify_tile(body: bytes | None) -> str:
    if body and body.startswith(b"\x89PNG"):
        return "ok"
    return "down"
