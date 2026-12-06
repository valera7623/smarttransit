from datetime import datetime, timedelta, timezone

from app.services.favorite_sync import FavoriteRecord, apply_favorite, clock_skew_seconds


def _at(hour: int, minute: int = 0) -> datetime:
    return datetime(2026, 12, 6, hour, minute, tzinfo=timezone.utc)


def test_fast_client_clock_does_not_beat_a_later_server_write() -> None:
    future = _at(13)
    first_server = _at(12)
    second_server = first_server + timedelta(seconds=5)
    assert clock_skew_seconds(future, first_server) == 3600
    skewed, _ = apply_favorite(
        None,
        deleted=False,
        client_version=None,
        server_now=first_server,
    )
    assert skewed.updated_at == first_server
    assert skewed.updated_at != future
    current, decision = apply_favorite(
        skewed,
        deleted=True,
        client_version=None,
        server_now=second_server,
    )
    assert decision.apply
    assert current.deleted
    assert current.updated_at == second_server
    assert current.version == 2


def test_same_base_version_second_writer_gets_the_current_row() -> None:
    base = FavoriteRecord(version=1, deleted=False, updated_at=_at(12))
    first, applied = apply_favorite(base, deleted=True, client_version=1, server_now=_at(12, 1))
    assert applied.apply
    assert first.version == 2
    assert first.deleted
    second, rejected = apply_favorite(first, deleted=False, client_version=1, server_now=_at(12, 2))
    assert rejected.conflict
    assert not rejected.apply
    assert second.deleted
    assert second.version == 2
    assert second.updated_at == first.updated_at


def test_stale_update_does_not_resurrect_a_delete() -> None:
    base = FavoriteRecord(version=1, deleted=False, updated_at=_at(12))
    deleted, _ = apply_favorite(base, deleted=True, client_version=1, server_now=_at(12, 1))
    revived, decision = apply_favorite(deleted, deleted=False, client_version=1, server_now=_at(13))
    assert decision.conflict
    assert revived.deleted
    assert revived.version == deleted.version
    explicit, restore = apply_favorite(deleted, deleted=False, client_version=deleted.version, server_now=_at(13, 5))
    assert restore.apply
    assert not explicit.deleted
    assert explicit.version == deleted.version + 1


def test_replaying_the_same_change_is_idempotent() -> None:
    created, first = apply_favorite(None, deleted=False, client_version=None, server_now=_at(12))
    assert first.apply and created.version == 1
    again, replay = apply_favorite(created, deleted=False, client_version=None, server_now=_at(15))
    assert replay.idempotent
    assert not replay.apply
    assert again == created
    removed, _ = apply_favorite(created, deleted=True, client_version=1, server_now=_at(12, 5))
    repeated, second = apply_favorite(removed, deleted=True, client_version=1, server_now=_at(16))
    assert second.idempotent
    assert repeated == removed


def test_old_client_without_version_still_syncs() -> None:
    created, decision = apply_favorite(None, deleted=False, client_version=None, server_now=_at(12))
    assert decision.apply
    assert not decision.conflict
    assert created.version == 1
    updated, follow = apply_favorite(created, deleted=True, client_version=None, server_now=_at(12, 10))
    assert follow.apply
    assert updated.deleted
    assert updated.version == 2
