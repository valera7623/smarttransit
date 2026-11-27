import pytest

from app.core.freshness import (
    DELAYED_BELOW_S,
    FRESH_BELOW_S,
    GHOST_UNTIL_S,
    STALE_BELOW_S,
    classify,
    should_publish,
    uncertainty_seconds,
)


@pytest.mark.parametrize(
    ("age", "expected"),
    [
        (0, "fresh"),
        (FRESH_BELOW_S - 0.1, "fresh"),
        (FRESH_BELOW_S, "delayed"),
        (DELAYED_BELOW_S - 0.1, "delayed"),
        (DELAYED_BELOW_S, "stale"),
        (STALE_BELOW_S - 0.1, "stale"),
        (STALE_BELOW_S, "lost"),
        (10_000, "lost"),
    ],
)
def test_classify_boundaries(age: float, expected: str) -> None:
    assert classify(age) == expected


def test_ghost_window_keeps_last_position_then_drops_it() -> None:
    assert should_publish(STALE_BELOW_S)
    assert should_publish(GHOST_UNTIL_S)
    assert not should_publish(GHOST_UNTIL_S + 0.1)


def test_uncertainty_grows_with_age() -> None:
    assert uncertainty_seconds(80) > uncertainty_seconds(5)
