#!/usr/bin/env python3
"""Печатает состояние карты из JSON /api/v1/map/status. Код выхода всегда 0.

Понимает и новый объект {state, latency_ms, detail}, и старую строку ok/down/off.
Деплой из-за down или off не считается проваленным: это только текст для человека.
"""

from __future__ import annotations

import json
import sys

_LABELS = {"tiles": "тайлы", "osrm": "osrm"}


def line(name: str, item: object) -> str:
    label = _LABELS.get(name, name)
    if isinstance(item, str):
        state, detail, latency = item, "", None
    elif isinstance(item, dict):
        state = str(item.get("state") or "?")
        detail = str(item.get("detail") or "")
        latency = item.get("latency_ms")
    else:
        state, detail, latency = "?", "", None
    parts = [f"{label}: {state}"]
    if isinstance(latency, int):
        parts.append(f"{latency} мс")
    if detail:
        parts.append(detail)
    text = ", ".join(parts)
    if state != "ok":
        text += ". Это не ошибка деплоя"
    return text


def main() -> None:
    raw = sys.stdin.read()
    try:
        data = json.loads(raw)
    except json.JSONDecodeError:
        print("карта: ответ не JSON. Это не ошибка деплоя")
        return
    if not isinstance(data, dict):
        print("карта: ответ не объект. Это не ошибка деплоя")
        return
    for name in ("tiles", "osrm"):
        print(line(name, data.get(name)))


if __name__ == "__main__":
    main()
