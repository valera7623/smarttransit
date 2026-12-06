"""Какие города вообще можно открыть в этом процессе.

Петербург читается из базы и живого фида. Демо-Москва живёт рядом в памяти
и не подменяет петербургский снимок в Redis.
"""

from __future__ import annotations

from dataclasses import dataclass

from app.core.config import settings
from app.services.live import CHANNEL, SNAPSHOT_KEY


@dataclass(frozen=True)
class CitySpec:
    id: str
    name: str
    kind: str
    lat: float
    lon: float
    attribution: str
    source_name: str
    source_url: str
    source_license: str


def source_payload(spec: CitySpec) -> dict[str, str]:
    """Поля /meta и сокета. Клиент показывает attribution как есть."""
    return {
        "data_source_name": spec.source_name,
        "data_source_url": spec.source_url,
        "data_license": spec.source_license,
        "data_attribution_text": spec.attribution,
    }


SPB = CitySpec(
    id="spb",
    name="Санкт-Петербург",
    kind="live",
    lat=59.9343,
    lon=30.3351,
    attribution="Данные: Комитет по транспорту СПб",
    source_name="Комитет по транспорту Санкт-Петербурга (СПб ГКУ «Организатор перевозок»)",
    source_url="https://transport.orgp.spb.ru",
    source_license="Open Government Data License",
)
MOSCOW = CitySpec(
    id="moscow",
    name="Москва",
    kind="demo",
    lat=55.758,
    lon=37.620,
    attribution="Данные: учебный симулятор, не портал СПб",
    source_name="Учебный симулятор SmartTransit",
    source_url="",
    source_license="Демонстрационные данные, не GTFS Санкт-Петербурга",
)


def primary_city() -> str:
    return "spb" if settings.feed_source == "spb" else "moscow"


def available_cities() -> list[CitySpec]:
    if settings.feed_source == "spb":
        return [SPB, MOSCOW]
    return [MOSCOW]


def city_spec(city_id: str) -> CitySpec:
    for city in available_cities():
        if city.id == city_id:
            return city
    return available_cities()[0]


def snapshot_key(city_id: str) -> str:
    if city_id == primary_city():
        return SNAPSHOT_KEY
    return f"{SNAPSHOT_KEY}:{city_id}"


def updates_channel(city_id: str) -> str:
    if city_id == primary_city():
        return CHANNEL
    return f"{CHANNEL}:{city_id}"
