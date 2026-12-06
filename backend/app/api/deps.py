import re
from collections.abc import AsyncIterator
from typing import Annotated

from fastapi import Depends, Header, HTTPException, Request
from redis.asyncio import Redis
from sqlalchemy.ext.asyncio import AsyncSession

from app.core.db import SessionLocal
from app.domain.transit import TransitGraph
from app.services.accounts import user_id_from_token
from app.services.cities import primary_city
from app.services.planner import _Network
from app.services.spb_feed import SpbFeed


async def get_session() -> AsyncIterator[AsyncSession]:
    async with SessionLocal() as session:
        yield session


def get_city(request: Request, x_city: Annotated[str | None, Header()] = None) -> str:
    graphs = getattr(request.app.state, "graphs", None) or {}
    if x_city and x_city in graphs:
        return x_city
    if graphs:
        preferred = primary_city()
        return preferred if preferred in graphs else next(iter(graphs))
    return primary_city()


def get_graph(request: Request, city: Annotated[str, Depends(get_city)]) -> TransitGraph:
    graphs = getattr(request.app.state, "graphs", None)
    if graphs and city in graphs:
        return graphs[city]
    return request.app.state.graph


def get_redis(request: Request) -> Redis:
    return request.app.state.redis


def get_spb_feed(request: Request) -> SpbFeed | None:
    return getattr(request.app.state, "spb_feed", None)


def get_network(request: Request, city: Annotated[str, Depends(get_city)]) -> _Network:
    networks = getattr(request.app.state, "networks", None)
    if networks and city in networks:
        return networks[city]
    return request.app.state.network


async def optional_user(
    authorization: Annotated[str | None, Header()] = None,
) -> int | None:
    if not authorization:
        return None
    scheme, _, token = authorization.partition(" ")
    if scheme.lower() != "bearer" or not token:
        return None
    # Версия токена сверяется с аккаунтом, поэтому выход со всех устройств гасит старые сессии.
    return await user_id_from_token(token)


# Формат UUIDv4, который пишет клиент. Короткий или предсказуемый ключ не принимаем.
_DEVICE_ID = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")


def mask_device_id(value: str) -> str:
    """В лог — только хвост. Полный X-Device-Id туда не пишем."""
    tail = value[-4:] if len(value) >= 4 else "????"
    return f"…{tail}"


def require_device_id(x_device_id: Annotated[str, Header()]) -> str:
    """X-Device-Id — идентификатор гостя, не аутентификация.

    Кто знает значение, читает и меняет гостевое избранное. Это не пароль
    и не сессия. Гостевые данные не считаются приватными. После входа
    избранное переносится на user:{id}, и для этого человека заголовок
    больше не является ключом записей. Переустановка приложения создаёт
    новый UUID, старое гостевое избранное к нему не подтягивается.

    Полное значение в access-лог, Caddy и AppLog не писать. Если нужна
    отладка — mask_device_id.
    """
    value = x_device_id.strip().lower()
    if _DEVICE_ID.fullmatch(value) is None:
        raise HTTPException(status_code=400, detail="Некорректный X-Device-Id")
    return value


SessionDep = Annotated[AsyncSession, Depends(get_session)]
CityDep = Annotated[str, Depends(get_city)]
GraphDep = Annotated[TransitGraph, Depends(get_graph)]
RedisDep = Annotated[Redis, Depends(get_redis)]
SpbDep = Annotated[SpbFeed | None, Depends(get_spb_feed)]
NetworkDep = Annotated[_Network, Depends(get_network)]
UserDep = Annotated[int | None, Depends(optional_user)]
DeviceDep = Annotated[str, Depends(require_device_id)]
