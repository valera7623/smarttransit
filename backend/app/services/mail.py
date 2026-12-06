"""Письмо со ссылкой подтверждения. Без SMTP ссылка остаётся в логе сервера."""

from __future__ import annotations

import asyncio
import logging
import smtplib
from email.message import EmailMessage

from app.core.config import settings

log = logging.getLogger(__name__)
# Короче, чем ожидание кнопки в приложении (8 с), иначе пользователь видит «сервер не ответил».
_SMTP_TIMEOUT = 5


def confirmation_link(token: str) -> str:
    base = settings.public_base_url.rstrip("/")
    return f"{base}/api/v1/auth/confirm?token={token}"


async def send_confirmation(to_email: str, link: str) -> bool:
    if not settings.smtp_host:
        # Без хоста регистрация не падает: ссылку можно взять из лога и подтвердить вручную.
        log.warning("SMTP не настроен: письмо %s не отправлено, ссылка подтверждения: %s", to_email, link)
        return False
    try:
        await asyncio.wait_for(asyncio.to_thread(_deliver, to_email, link), timeout=_SMTP_TIMEOUT + 1)
    except TimeoutError:
        log.warning("SMTP не ответил за %s с, письмо %s не отправлено", _SMTP_TIMEOUT, to_email)
        return False
    except Exception:
        log.exception("confirmation email failed for %s", to_email)
        return False
    return True


def _implicit_ssl() -> bool:
    """465 говорит на TLS сразу. STARTTLS туда не подходит, даже если SMTP_TLS=true."""
    return bool(settings.smtp_ssl or settings.smtp_port == 465)


def _deliver(to_email: str, link: str) -> None:
    message = EmailMessage()
    message["Subject"] = "Подтвердите почту SmartTransit"
    message["From"] = settings.smtp_from
    message["To"] = to_email
    message.set_content(
        "Здравствуйте.\n\n"
        "Подтвердите почту, чтобы избранное синхронизировалось между телефонами:\n"
        f"{link}\n\n"
        "Ссылка действует 24 часа. Если вы не регистрировались, письмо можно удалить.\n"
    )
    if _implicit_ssl():
        with smtplib.SMTP_SSL(settings.smtp_host, settings.smtp_port, timeout=_SMTP_TIMEOUT) as smtp:
            _login(smtp)
            smtp.send_message(message)
        return
    with smtplib.SMTP(settings.smtp_host, settings.smtp_port, timeout=_SMTP_TIMEOUT) as smtp:
        if settings.smtp_tls:
            smtp.starttls()
        _login(smtp)
        smtp.send_message(message)


def _login(smtp: smtplib.SMTP) -> None:
    if settings.smtp_user:
        smtp.login(settings.smtp_user, settings.smtp_password)
