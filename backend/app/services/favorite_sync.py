"""Синхронизация избранного без доверия к часам телефона.

updated_at ставит сервер. Клиентское время только пишется в лог, если расходится
больше чем на две минуты. Конфликт решает version:

- нет строки — вставка, version = 1;
- client_version совпала с серверной и состояние другое — применить, version + 1;
- client_version на единицу меньше и состояние то же — повтор журнала, ничего не менять;
- version старше или состояние другое — конфликт, клиенту уходит текущая запись;
- без version (старый клиент) побеждает порядок прихода, время всё равно серверное.

Удаление не воскрешает устаревшая правка. Снять удаление можно явной правкой
с текущей version или запросом старого клиента без version.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timezone

CLOCK_SKEW_LOG_SECONDS = 120


def exceeds_favorite_cap(active: int, cap: int) -> bool:
    """cap <= 0 отключает предел. Считаются только неудалённые строки одного владельца."""
    return cap > 0 and active > cap


def sync_rate_limited(count: int, limit: int) -> bool:
    """limit <= 0 отключает частоту. count — сколько sync уже было в текущем окне."""
    return limit > 0 and count > limit


@dataclass(frozen=True)
class FavoriteRecord:
    version: int
    deleted: bool
    updated_at: datetime


@dataclass(frozen=True)
class FavoriteDecision:
    apply: bool
    version: int
    deleted: bool
    conflict: bool
    idempotent: bool


def clock_skew_seconds(client_updated_at: datetime, server_now: datetime) -> float:
    return (_aware(client_updated_at) - _aware(server_now)).total_seconds()


def decide_favorite(
    stored: FavoriteRecord | None,
    *,
    deleted: bool,
    client_version: int | None,
) -> FavoriteDecision:
    if stored is None:
        return FavoriteDecision(apply=True, version=1, deleted=deleted, conflict=False, idempotent=False)
    if client_version is not None and client_version == stored.version and stored.deleted == deleted:
        return _keep(stored, idempotent=True)
    if client_version is not None and client_version == stored.version - 1 and stored.deleted == deleted:
        return _keep(stored, idempotent=True)
    if stored.deleted and not deleted:
        if client_version is None or client_version == stored.version:
            return _apply(stored, deleted=False)
        return _keep(stored, conflict=True)
    if client_version is None:
        if stored.deleted == deleted:
            return _keep(stored, idempotent=True)
        return _apply(stored, deleted=deleted)
    if client_version == stored.version:
        return _apply(stored, deleted=deleted)
    return _keep(stored, conflict=True)


def apply_favorite(
    stored: FavoriteRecord | None,
    *,
    deleted: bool,
    client_version: int | None,
    server_now: datetime,
) -> tuple[FavoriteRecord, FavoriteDecision]:
    """Чистая модель записи. updated_at берётся из server_now, не из запроса."""
    decision = decide_favorite(stored, deleted=deleted, client_version=client_version)
    if not decision.apply:
        if stored is None:
            raise RuntimeError("отказ без сохранённой строки")
        return stored, decision
    return (
        FavoriteRecord(version=decision.version, deleted=decision.deleted, updated_at=_aware(server_now)),
        decision,
    )


def _apply(stored: FavoriteRecord, *, deleted: bool) -> FavoriteDecision:
    return FavoriteDecision(
        apply=True,
        version=stored.version + 1,
        deleted=deleted,
        conflict=False,
        idempotent=False,
    )


def _keep(stored: FavoriteRecord, *, conflict: bool = False, idempotent: bool = False) -> FavoriteDecision:
    return FavoriteDecision(
        apply=False,
        version=stored.version,
        deleted=stored.deleted,
        conflict=conflict,
        idempotent=idempotent,
    )


def _aware(value: datetime) -> datetime:
    if value.tzinfo is None:
        return value.replace(tzinfo=timezone.utc)
    return value
