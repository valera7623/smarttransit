import asyncio
import hashlib
import os
import time
from datetime import datetime, timezone

from app.services import accounts
from app.services.accounts import (
    PBKDF2_ITERATIONS,
    clean_email,
    hash_email_token,
    hash_password,
    incoming_wins,
    login_account,
    make_token,
    parse_token,
    password_needs_rehash,
    register_account,
    verify_password,
    withdraw_consent,
)
from app.services.legal import CONSENT_VERSION, consent_problem, legal_document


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


def _legacy_hash(password: str) -> str:
    salt = os.urandom(16)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, 120_000)
    return f"pbkdf2${salt.hex()}${digest.hex()}"


class _Rows:
    def __init__(self, row):
        self._row = row

    def mappings(self) -> "_Rows":
        return self

    def first(self):
        return self._row

    def one(self):
        return self._row


class _Session:
    def __init__(self, store: dict) -> None:
        self.store = store

    async def __aenter__(self) -> "_Session":
        return self

    async def __aexit__(self, *args) -> bool:
        return False

    async def scalar(self, statement, params=None):
        return self.store.get("exists")

    async def execute(self, statement, params=None):
        sql = str(statement)
        self.store.setdefault("sql", []).append(sql)
        if params and "password_hash" in params:
            self.store["saved_hash"] = params["password_hash"]
        if params and "consent_version" in params:
            self.store["consent_version"] = params["consent_version"]
        if params and "version" in params:
            self.store["event_version"] = params["version"]
        if params and str(params.get("email", "")).startswith("deleted-"):
            self.store["anonymized_email"] = params["email"]
        if "INSERT" in sql and "users" in sql:
            return _Rows(
                    {
                        "id": 1,
                        "email": params["email"],
                        "name": params["name"],
                        "email_verified_at": None,
                        "created_at": None,
                        "token_version": 0,
                    }
                )
        return _Rows(self.store.get("row"))

    async def commit(self) -> None:
        self.store["committed"] = True


def test_new_password_uses_600k() -> None:
    stored = hash_password("secret-pass")
    assert stored.split("$")[1] == str(PBKDF2_ITERATIONS)
    assert verify_password("secret-pass", stored)
    assert not password_needs_rehash(stored)


def test_legacy_hash_still_matches_and_asks_for_rehash() -> None:
    stored = _legacy_hash("secret-pass")
    assert verify_password("secret-pass", stored)
    assert not verify_password("other-pass", stored)
    assert password_needs_rehash(stored)


def test_login_rehashes_a_legacy_password(monkeypatch) -> None:
    legacy = _legacy_hash("secret-pass")
    store = {
        "row": {
            "id": 7,
            "email": "person@example.com",
            "name": "Person",
            "password_hash": legacy,
            "email_verified_at": None,
            "created_at": None,
            "token_version": 0,
        }
    }
    monkeypatch.setattr(accounts, "SessionLocal", lambda: _Session(store))
    account = asyncio.run(login_account("person@example.com", "secret-pass"))
    assert account is not None and account.id == 7
    assert store["committed"] is True
    saved = store["saved_hash"]
    assert saved.split("$")[1] == "600000"
    assert verify_password("secret-pass", saved)
    assert not password_needs_rehash(saved)


def test_register_stores_600k(monkeypatch) -> None:
    store: dict = {}
    monkeypatch.setattr(accounts, "SessionLocal", lambda: _Session(store))
    account = asyncio.run(register_account("person@example.com", "Person", "secret-pass", consent_version="2026-12-06"))
    assert account is not None
    assert store["saved_hash"].split("$")[1] == "600000"
    assert store["consent_version"] == "2026-12-06"
    assert store["event_version"] == "2026-12-06"


def test_hashing_runs_off_the_event_loop(monkeypatch) -> None:
    def slow_pbkdf2(*args, **kwargs):
        time.sleep(0.2)
        return b"ab" * 16

    monkeypatch.setattr(accounts.hashlib, "pbkdf2_hmac", slow_pbkdf2)

    async def run() -> float:
        started = time.monotonic()

        async def tick() -> None:
            await asyncio.sleep(0.05)
            store.append(time.monotonic() - started)

        store: list[float] = []
        await asyncio.gather(accounts._hash_password("secret-pass"), tick())
        return store[0]

    elapsed = asyncio.run(run())
    assert elapsed < 0.15


def test_consent_is_a_separate_document() -> None:
    assert consent_problem(False, CONSENT_VERSION) is not None
    assert consent_problem(True, "1999-01-01") is not None
    assert consent_problem(True, CONSENT_VERSION) is None
    privacy = legal_document("privacy")
    consent = legal_document("consent")
    assert privacy["version"] == CONSENT_VERSION
    assert consent["body"] != privacy["body"]
    assert "не является политикой" in consent["body"]


def test_withdraw_removes_account_data(monkeypatch) -> None:
    store: dict = {"exists": 7}
    monkeypatch.setattr(accounts, "SessionLocal", lambda: _Session(store))
    assert asyncio.run(withdraw_consent(7)) is True
    assert store["anonymized_email"] == "deleted-7@removed.invalid"
    assert any("DELETE FROM favorites" in item for item in store["sql"])
    assert any("DELETE FROM email_tokens" in item for item in store["sql"])
    assert any("consent_withdrawn_at" in item for item in store["sql"])


def test_email_must_have_a_domain() -> None:
    assert clean_email(" Person@Example.com ") == "person@example.com"
    try:
        clean_email("not-an-email")
    except ValueError as exc:
        assert "почта" in str(exc)
    else:
        raise AssertionError("expected invalid email")
