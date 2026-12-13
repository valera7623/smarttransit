from app.services.map_probe import classify_osrm, classify_tile, off_view, probe_view


def test_osrm_probe_names_the_reason() -> None:
    assert classify_osrm(200, {"code": "Ok"}) == ("ok", "")
    assert classify_osrm(200, {"code": "NoSegment"}) == ("down", "osrm_NoSegment")
    assert classify_osrm(500, {"code": "Ok"}) == ("down", "http_500")
    assert classify_osrm(200, None) == ("down", "bad_json")
    assert classify_osrm(200, {}) == ("down", "osrm_unknown")


def test_tile_probe_wants_a_png() -> None:
    assert classify_tile(200, b"\x89PNG\r\n") == ("ok", "")
    assert classify_tile(200, b"not a png") == ("down", "not_png")
    assert classify_tile(404, None) == ("down", "http_404")
    assert classify_tile(200, None) == ("down", "not_png")


def test_probe_view_keeps_the_three_fields() -> None:
    assert probe_view("ok", "", 12) == {"state": "ok", "latency_ms": 12, "detail": ""}
    assert off_view() == {"state": "off", "latency_ms": None, "detail": "not_configured"}
