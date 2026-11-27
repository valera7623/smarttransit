from datetime import datetime, timezone

from app.services.accounts import clean_email, hash_email_token, incoming_wins, make_token, parse_token


def test_newer_favorite_wins_the_conflict() -> None:
    older = datetime(2026, 1, 1, tzinfo=timezone.utc)
    newer = datetime(2026, 1, 2, tzinfo=timezone.utc)
    assert incoming_wins(newer, older)
    assert not incoming_wins(older, newer)
    assert incoming_wins(older, None)
    assert incoming_wins(older, older)


def test_email_token_is_stored_as_a_hash() -> None:
    assert hash_email_token("abc") == hash_email_token("abc")
    assert hash_email_token("abc") != hash_email_token("abcd")


def test_token_carries_the_session_version() -> None:
    token = make_token(4, version=3)
    assert parse_token(token) == (4, 3)


def test_email_must_have_a_domain() -> None:
    assert clean_email(" Person@Example.com ") == "person@example.com"
    try:
        clean_email("not-an-email")
    except ValueError as exc:
        assert "почта" in str(exc)
    else:
        raise AssertionError("expected invalid email")
