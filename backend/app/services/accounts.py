"""Аккаунт: пароль, токен с номером сессии и подтверждение почты.

Номер сессии входит в подпись токена. «Выйти везде» увеличивает номер,
и старые токены перестают подходить, хотя секрет подписи не меняется.
"""

from __future__ import annotations

import asyncio
import hashlib
import hmac
import os
import secrets
import time
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone

from sqlalchemy import text

from app.core.config import settings
from app.core.db import SessionLocal
from app.services.legal import consent_problem

_TOKEN_TTL = 60 * 60 * 24 * 30
_EMAIL_TTL = timedelta(hours=24)
# OWASP 2026 для PBKDF2-HMAC-SHA256. Старые записи без числа итераций — 120 000.
PBKDF2_ITERATIONS = 600_000
_PBKDF2_LEGACY_ITERATIONS = 120_000


@dataclass(frozen=True)
class Account:
    id: int
    email: str
    name: str
    email_verified: bool
    created_at: datetime | None
    token_version: int
    consent_version: str | None = None
    consent_at: datetime | None = None


def hash_password(password: str, *, iterations: int = PBKDF2_ITERATIONS) -> str:
    salt = os.urandom(16)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, iterations)
    return f"pbkdf2${iterations}${salt.hex()}${digest.hex()}"


def _parsed_password(stored: str) -> tuple[int, bytes, str] | None:
    """pbkdf2$итерации$соль$хеш. Старый вид pbkdf2$соль$хеш — это 120 000."""
    parts = stored.split("$")
    try:
        if len(parts) == 3 and parts[0] == "pbkdf2":
            return _PBKDF2_LEGACY_ITERATIONS, bytes.fromhex(parts[1]), parts[2]
        if len(parts) == 4 and parts[0] == "pbkdf2":
            iterations = int(parts[1])
            if iterations < 1 or iterations > 1_000_000:
                return None
            return iterations, bytes.fromhex(parts[2]), parts[3]
    except ValueError:
        return None
    return None


def verify_password(password: str, stored: str) -> bool:
    parsed = _parsed_password(stored)
    if parsed is None:
        return False
    iterations, salt, digest_hex = parsed
    digest = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, iterations)
    return hmac.compare_digest(digest.hex(), digest_hex)


def password_needs_rehash(stored: str) -> bool:
    parsed = _parsed_password(stored)
    return parsed is not None and parsed[0] != PBKDF2_ITERATIONS


async def _hash_password(password: str) -> str:
    # PBKDF2 на 600k занимает доли секунды и не должен стоять на event loop.
    return await asyncio.to_thread(hash_password, password)


async def _verify_password(password: str, stored: str) -> bool:
    return await asyncio.to_thread(verify_password, password, stored)


def make_token(user_id: int, version: int = 0) -> str:
    expires = int(time.time()) + _TOKEN_TTL
    payload = f"{user_id}.{expires}.{version}"
    signature = hmac.new(settings.auth_secret.encode(), payload.encode(), hashlib.sha256).hexdigest()
    return f"{payload}.{signature}"


def read_token(token: str) -> int | None:
    claims = parse_token(token)
    if claims is None:
        return None
    return claims[0]


def parse_token(token: str) -> tuple[int, int] | None:
    """Возвращает (user_id, token_version). Старый токен без версии считается версией 0."""
    parts = token.split(".")
    if len(parts) == 3:
        user_id_raw, expires_raw, signature = parts
        version_raw = "0"
        payload = f"{user_id_raw}.{expires_raw}"
    elif len(parts) == 4:
        user_id_raw, expires_raw, version_raw, signature = parts
        payload = f"{user_id_raw}.{expires_raw}.{version_raw}"
    else:
        return None
    expected = hmac.new(settings.auth_secret.encode(), payload.encode(), hashlib.sha256).hexdigest()
    if not hmac.compare_digest(expected, signature):
        return None
    try:
        if int(expires_raw) < time.time():
            return None
        return int(user_id_raw), int(version_raw)
    except ValueError:
        return None


def hash_email_token(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def clean_email(value: str) -> str:
    email = value.strip().lower()
    domain = email.split("@")[-1] if "@" in email else ""
    if email.count("@") != 1 or "." not in domain or email.startswith("@") or " " in email:
        raise ValueError("Нужна настоящая почта")
    return email


def incoming_wins(incoming: datetime, stored: datetime | None) -> bool:
    """Сравнение двух меток. Синхронизация избранного больше не вызывает эту функцию."""
    if stored is None:
        return True
    left = incoming if incoming.tzinfo else incoming.replace(tzinfo=timezone.utc)
    right = stored if stored.tzinfo else stored.replace(tzinfo=timezone.utc)
    return left >= right


async def ensure_account_tables() -> None:
    async with SessionLocal() as session:
        await session.execute(text("ALTER TABLE users ADD COLUMN IF NOT EXISTS email_verified_at TIMESTAMPTZ"))
        await session.execute(text("ALTER TABLE users ADD COLUMN IF NOT EXISTS consent_version TEXT"))
        await session.execute(text("ALTER TABLE users ADD COLUMN IF NOT EXISTS consent_at TIMESTAMPTZ"))
        await session.execute(text("ALTER TABLE users ADD COLUMN IF NOT EXISTS consent_withdrawn_at TIMESTAMPTZ"))
        await session.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS consent_events (
                    id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
                    user_id INTEGER NOT NULL REFERENCES users (id) ON DELETE CASCADE,
                    document TEXT NOT NULL,
                    version TEXT NOT NULL,
                    accepted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
                    withdrawn_at TIMESTAMPTZ
                )
                """
            )
        )
        await session.execute(text("ALTER TABLE users ADD COLUMN IF NOT EXISTS token_version INTEGER NOT NULL DEFAULT 0"))
        await session.execute(text("ALTER TABLE users ADD COLUMN IF NOT EXISTS created_at TIMESTAMPTZ NOT NULL DEFAULT now()"))
        await session.execute(text("ALTER TABLE favorites ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now()"))
        await session.execute(text("ALTER TABLE favorites ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ"))
        await session.execute(text("ALTER TABLE favorites ADD COLUMN IF NOT EXISTS version INTEGER NOT NULL DEFAULT 1"))
        await session.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS email_tokens (
                    id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
                    user_id INTEGER NOT NULL REFERENCES users (id) ON DELETE CASCADE,
                    token_hash TEXT NOT NULL UNIQUE,
                    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
                    expires_at TIMESTAMPTZ NOT NULL,
                    used_at TIMESTAMPTZ
                )
                """
            )
        )
        await session.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS favorite_routes (
                    id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
                    device_id TEXT NOT NULL,
                    user_id INTEGER REFERENCES users (id) ON DELETE CASCADE,
                    route_id SMALLINT NOT NULL REFERENCES routes (id) ON DELETE CASCADE,
                    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
                    deleted_at TIMESTAMPTZ,
                    version INTEGER NOT NULL DEFAULT 1,
                    UNIQUE (device_id, route_id)
                )
                """
            )
        )
        await session.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS favorite_trips (
                    id INTEGER GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
                    device_id TEXT NOT NULL,
                    user_id INTEGER REFERENCES users (id) ON DELETE CASCADE,
                    origin_stop_id SMALLINT NOT NULL REFERENCES stops (id) ON DELETE CASCADE,
                    dest_stop_id SMALLINT NOT NULL REFERENCES stops (id) ON DELETE CASCADE,
                    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
                    deleted_at TIMESTAMPTZ,
                    version INTEGER NOT NULL DEFAULT 1,
                    UNIQUE (device_id, origin_stop_id, dest_stop_id)
                )
                """
            )
        )
        await session.execute(text("ALTER TABLE favorite_routes ADD COLUMN IF NOT EXISTS version INTEGER NOT NULL DEFAULT 1"))
        await session.execute(text("ALTER TABLE favorite_trips ADD COLUMN IF NOT EXISTS version INTEGER NOT NULL DEFAULT 1"))
        await session.commit()


def _field(row, key: str):
    try:
        return row[key]
    except KeyError:
        return None


def _withdrawn(row) -> bool:
    return _field(row, "consent_withdrawn_at") is not None


def _account(row) -> Account:
    created = row["created_at"]
    return Account(
        int(row["id"]),
        row["email"],
        row["name"],
        row["email_verified_at"] is not None,
        created,
        int(row["token_version"] or 0),
        _field(row, "consent_version"),
        _field(row, "consent_at"),
    )


async def register_account(email: str, name: str, password: str, *, consent_version: str) -> Account:
    problem = consent_problem(True, consent_version)
    if problem:
        raise ValueError(problem)
    cleaned = clean_email(email)
    title = name.strip()
    if not title:
        raise ValueError("Как к вам обращаться?")
    password_hash = await _hash_password(password)
    async with SessionLocal() as session:
        exists = await session.scalar(text("SELECT id FROM users WHERE email = :email"), {"email": cleaned})
        if exists:
            raise ValueError("Такая почта уже зарегистрирована")
        row = (
            await session.execute(
                text(
                    """
                    INSERT INTO users (email, name, password_hash, consent_version, consent_at)
                    VALUES (:email, :name, :password_hash, :consent_version, now())
                    RETURNING id, email, name, email_verified_at, created_at, token_version,
                              consent_version, consent_at
                    """
                ),
                {
                    "email": cleaned,
                    "name": title,
                    "password_hash": password_hash,
                    "consent_version": consent_version,
                },
            )
        ).mappings().one()
        await session.execute(
            text(
                """
                INSERT INTO consent_events (user_id, document, version)
                VALUES (:user_id, 'pd-consent', :version)
                """
            ),
            {"user_id": row["id"], "version": consent_version},
        )
        await session.commit()
    return _account(row)


async def login_account(email: str, password: str) -> Account | None:
    try:
        cleaned = clean_email(email)
    except ValueError:
        return None
    async with SessionLocal() as session:
        row = (
            await session.execute(
                text(
                    """
                    SELECT id, email, name, password_hash, email_verified_at, created_at, token_version,
                           consent_withdrawn_at
                    FROM users WHERE email = :email
                    """
                ),
                {"email": cleaned},
            )
        ).mappings().first()
    if row is None or _withdrawn(row) or not await _verify_password(password, row["password_hash"]):
        return None
    if password_needs_rehash(row["password_hash"]):
        upgraded = await _hash_password(password)
        async with SessionLocal() as session:
            await session.execute(
                text("UPDATE users SET password_hash = :password_hash WHERE id = :id"),
                {"id": row["id"], "password_hash": upgraded},
            )
            await session.commit()
    return _account(row)


async def account_by_id(user_id: int) -> Account | None:
    async with SessionLocal() as session:
        row = (
            await session.execute(
                text(
                    """
                    SELECT id, email, name, email_verified_at, created_at, token_version,
                           consent_version, consent_at, consent_withdrawn_at
                    FROM users WHERE id = :id
                    """
                ),
                {"id": user_id},
            )
        ).mappings().first()
    if row is None:
        return None
    return _account(row)


async def user_id_from_token(token: str) -> int | None:
    claims = parse_token(token)
    if claims is None:
        return None
    user_id, version = claims
    account = await account_by_id(user_id)
    if account is None or account.token_version != version:
        return None
    return user_id


async def issue_email_token(user_id: int) -> tuple[str, bool]:
    """Свежий токен. False, если письмо уже запрашивали меньше минуты назад."""
    async with SessionLocal() as session:
        latest = await session.scalar(
            text("SELECT created_at FROM email_tokens WHERE user_id = :user_id ORDER BY created_at DESC LIMIT 1"),
            {"user_id": user_id},
        )
        if latest is not None:
            moment = latest if latest.tzinfo else latest.replace(tzinfo=timezone.utc)
            if datetime.now(timezone.utc) - moment < timedelta(seconds=60):
                return "", False
        raw = secrets.token_urlsafe(32)
        await session.execute(
            text(
                """
                INSERT INTO email_tokens (user_id, token_hash, expires_at)
                VALUES (:user_id, :token_hash, :expires_at)
                """
            ),
            {
                "user_id": user_id,
                "token_hash": hash_email_token(raw),
                "expires_at": datetime.now(timezone.utc) + _EMAIL_TTL,
            },
        )
        await session.commit()
    return raw, True


async def confirm_email(raw_token: str) -> Account | None:
    digest = hash_email_token(raw_token)
    async with SessionLocal() as session:
        row = (
            await session.execute(
                text(
                    """
                    SELECT id, user_id, expires_at, used_at
                    FROM email_tokens WHERE token_hash = :token_hash
                    """
                ),
                {"token_hash": digest},
            )
        ).mappings().first()
        if row is None or row["used_at"] is not None:
            return None
        expires = row["expires_at"]
        expires = expires if expires.tzinfo else expires.replace(tzinfo=timezone.utc)
        if expires < datetime.now(timezone.utc):
            return None
        await session.execute(
            text("UPDATE email_tokens SET used_at = now() WHERE id = :id"),
            {"id": row["id"]},
        )
        await session.execute(
            text("UPDATE users SET email_verified_at = COALESCE(email_verified_at, now()) WHERE id = :id"),
            {"id": row["user_id"]},
        )
        await session.commit()
    return await account_by_id(int(row["user_id"]))


def password_change_problem(current: str, new: str) -> str | None:
    """Проверка до похода в базу. None — пароль можно менять."""
    if len(new) < 8 or len(new) > 80:
        return "Пароль должен быть от 8 символов"
    if not current:
        return "Введите текущий пароль"
    if current == new:
        return "Новый пароль совпадает с текущим"
    return None


async def change_password(user_id: int, current: str, new: str) -> Account | None:
    """Меняет пароль и увеличивает token_version: старые сессии перестают подходить."""
    async with SessionLocal() as session:
        row = (
            await session.execute(
                text("SELECT password_hash FROM users WHERE id = :id"),
                {"id": user_id},
            )
        ).mappings().first()
    if row is None or not await _verify_password(current, row["password_hash"]):
        return None
    password_hash = await _hash_password(new)
    async with SessionLocal() as session:
        await session.execute(
            text(
                """
                UPDATE users
                SET password_hash = :password_hash, token_version = token_version + 1
                WHERE id = :id
                """
            ),
            {"id": user_id, "password_hash": password_hash},
        )
        await session.commit()
    return await account_by_id(user_id)


async def record_consent(user_id: int, version: str) -> Account | None:
    """Согласие для аккаунта, который создан до появления отдельного документа."""
    problem = consent_problem(True, version)
    if problem:
        raise ValueError(problem)
    async with SessionLocal() as session:
        row = (
            await session.execute(
                text(
                    """
                    UPDATE users
                    SET consent_version = :version, consent_at = now(), consent_withdrawn_at = NULL
                    WHERE id = :id AND consent_withdrawn_at IS NULL
                    RETURNING id
                    """
                ),
                {"id": user_id, "version": version},
            )
        ).first()
        if row is None:
            return None
        await session.execute(
            text(
                """
                INSERT INTO consent_events (user_id, document, version)
                VALUES (:user_id, 'pd-consent', :version)
                """
            ),
            {"user_id": user_id, "version": version},
        )
        await session.commit()
    return await account_by_id(user_id)


async def withdraw_consent(user_id: int) -> bool:
    """Обезличивает аккаунт и удаляет избранное. Запись о согласии остаётся без почты."""
    owner = f"user:{user_id}"
    async with SessionLocal() as session:
        exists = await session.scalar(text("SELECT id FROM users WHERE id = :id"), {"id": user_id})
        if exists is None:
            return False
        await session.execute(
            text(
                """
                UPDATE users
                SET email = :email,
                    name = '',
                    password_hash = 'withdrawn',
                    email_verified_at = NULL,
                    consent_withdrawn_at = now(),
                    token_version = token_version + 1
                WHERE id = :id
                """
            ),
            {"id": user_id, "email": f"deleted-{user_id}@removed.invalid"},
        )
        await session.execute(
            text(
                """
                UPDATE consent_events
                SET withdrawn_at = now()
                WHERE user_id = :id AND withdrawn_at IS NULL
                """
            ),
            {"id": user_id},
        )
        await session.execute(text("DELETE FROM email_tokens WHERE user_id = :id"), {"id": user_id})
        await session.execute(text("DELETE FROM favorites WHERE device_id = :owner OR user_id = :id"), {"owner": owner, "id": user_id})
        await session.execute(text("DELETE FROM favorite_routes WHERE device_id = :owner OR user_id = :id"), {"owner": owner, "id": user_id})
        await session.execute(text("DELETE FROM favorite_trips WHERE device_id = :owner OR user_id = :id"), {"owner": owner, "id": user_id})
        await session.commit()
    return True


async def bump_token_version(user_id: int) -> None:
    async with SessionLocal() as session:
        await session.execute(
            text("UPDATE users SET token_version = token_version + 1 WHERE id = :id"),
            {"id": user_id},
        )
        await session.commit()
