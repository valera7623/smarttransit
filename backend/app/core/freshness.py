"""Правила свежести телеметрии.

Пороги общие для симулятора, REST и `/api/v1/meta`, чтобы клиент
классифицировал возраст так же, как сервер.

* младше 15 с — свежие координаты;
* 15–45 с — задержка, прогноз ещё можно показывать;
* 45–120 с — устарело, прогноз только с широким окном;
* от 120 с — нет сигнала, прогноз скрыт;
* до 180 с призрак остаётся на карте, затем исчезает.
"""

from typing import Literal

FRESH_BELOW_S = 15
DELAYED_BELOW_S = 45
STALE_BELOW_S = 120
GHOST_UNTIL_S = 180

Freshness = Literal["fresh", "delayed", "stale", "lost"]


def classify(age_seconds: float) -> Freshness:
    age = max(0.0, age_seconds)
    if age < FRESH_BELOW_S:
        return "fresh"
    if age < DELAYED_BELOW_S:
        return "delayed"
    if age < STALE_BELOW_S:
        return "stale"
    return "lost"


def should_publish(age_seconds: float) -> bool:
    """Держим последнюю точку ещё минуту после потери, затем убираем её с карты."""
    return max(0.0, age_seconds) <= GHOST_UNTIL_S


def is_reliable(freshness: Freshness) -> bool:
    return freshness in ("fresh", "delayed")


def uncertainty_seconds(age_seconds: float) -> int:
    """Окно прогноза растёт вместе с возрастом телеметрии."""
    return int(round(20 + max(0.0, age_seconds) * 1.5))


def policy_dict() -> dict[str, int]:
    return {
        "fresh_below_seconds": FRESH_BELOW_S,
        "delayed_below_seconds": DELAYED_BELOW_S,
        "stale_below_seconds": STALE_BELOW_S,
        "ghost_until_seconds": GHOST_UNTIL_S,
    }
