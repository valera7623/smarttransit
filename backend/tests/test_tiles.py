from fastapi import FastAPI
from fastapi.testclient import TestClient

from app.api import tiles as tiles_api
from app.core.config import settings


def _client() -> TestClient:
    app = FastAPI()
    app.include_router(tiles_api.router, prefix="/api/v1")
    return TestClient(app)


def test_tiles_404_when_upstream_is_empty(monkeypatch) -> None:
    monkeypatch.setattr(settings, "tile_internal_url", "")
    response = _client().get("/api/v1/tiles/13/4794/2391.png")
    assert response.status_code == 404


def test_tiles_404_outside_the_grid(monkeypatch) -> None:
    monkeypatch.setattr(settings, "tile_internal_url", "http://tiles:8080")
    response = _client().get("/api/v1/tiles/13/99999/0.png")
    assert response.status_code == 404


def test_tiles_proxy_returns_png_without_logging_the_cell(monkeypatch) -> None:
    monkeypatch.setattr(settings, "tile_internal_url", "http://tiles:8080")
    seen: list[str] = []

    async def fake(url: str) -> bytes:
        seen.append(url)
        return b"\x89PNG\r\n\x1a\nfake"

    monkeypatch.setattr(tiles_api, "fetch_tile_png", fake)
    response = _client().get("/api/v1/tiles/13/4794/2391.png")
    assert response.status_code == 200
    assert response.headers["cache-control"] == "public, max-age=86400"
    assert response.content.startswith(b"\x89PNG")
    assert seen == ["http://tiles:8080/styles/basic-preview/13/4794/2391.png"]
