"""Тексты политики и согласия. Согласие не вложено в политику."""

from pathlib import Path

CONSENT_VERSION = "2026-12-06"
_DIR = Path(__file__).resolve().parent.parent / "legal"


def _read(name: str) -> str:
    text = (_DIR / name).read_text(encoding="utf-8").strip()
    first = text.splitlines()[0].strip()
    if first != f"Версия: {CONSENT_VERSION}":
        raise RuntimeError(f"{name} не совпадает с версией {CONSENT_VERSION}")
    return text


def consent_problem(accepted: bool, version: str) -> str | None:
    """Отдельное действие. Неверная или пустая версия — человек не видел этот текст."""
    if not accepted:
        return "Нужно отдельное согласие на обработку персональных данных"
    if version != CONSENT_VERSION:
        return "Откройте текст согласия ещё раз: версия документа изменилась"
    return None


def legal_document(kind: str) -> dict[str, str]:
    if kind == "privacy":
        body = _read("privacy.md")
        title = "Политика конфиденциальности"
    elif kind == "consent":
        body = _read("consent.md")
        title = "Согласие на обработку персональных данных"
    else:
        raise KeyError(kind)
    return {"kind": kind, "version": CONSENT_VERSION, "title": title, "body": body}
