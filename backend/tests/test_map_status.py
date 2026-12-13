from app.services.map_probe import classify_osrm, classify_tile


def test_osrm_probe_accepts_only_ok() -> None:
    assert classify_osrm(200, {"code": "Ok"}) == "ok"
    assert classify_osrm(200, {"code": "NoSegment"}) == "down"
    assert classify_osrm(500, {"code": "Ok"}) == "down"
    assert classify_osrm(200, None) == "down"


def test_tile_probe_wants_a_png() -> None:
    assert classify_tile(b"\x89PNG\r\n") == "ok"
    assert classify_tile(b"not a png") == "down"
    assert classify_tile(None) == "down"
