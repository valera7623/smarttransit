from typing import Annotated

from fastapi import APIRouter, Header, HTTPException
from fastapi.responses import HTMLResponse
from pydantic import BaseModel, Field

from app.schemas.dto import AccountOut, AuthResponse
from app.services.accounts import (
    account_by_id,
    bump_token_version,
    change_password,
    clean_email,
    confirm_email,
    issue_email_token,
    login_account,
    make_token,
    password_change_problem,
    record_consent,
    register_account,
    user_id_from_token,
    withdraw_consent,
)
from app.services.legal import consent_problem
from app.services.mail import confirmation_link, send_confirmation

router = APIRouter(prefix="/auth", tags=["auth"])


class RegisterBody(BaseModel):
    email: str = Field(min_length=5, max_length=120)
    name: str = Field(min_length=1, max_length=80)
    password: str = Field(min_length=8, max_length=80)
    consent: bool = False
    consent_version: str = ""


class ConsentBody(BaseModel):
    consent: bool = False
    consent_version: str = ""


class LoginBody(BaseModel):
    email: str
    password: str


class ConfirmBody(BaseModel):
    token: str = Field(min_length=10, max_length=200)


class PasswordBody(BaseModel):
    current_password: str = Field(min_length=1, max_length=80)
    new_password: str = Field(min_length=8, max_length=80)


def _auth(account, *, email_sent: bool = False) -> AuthResponse:
    return AuthResponse(
        token=make_token(account.id, account.token_version),
        user_id=account.id,
        email=account.email,
        name=account.name,
        email_verified=account.email_verified,
        created_at=account.created_at,
        email_sent=email_sent,
        consent_version=account.consent_version,
        consent_at=account.consent_at,
    )


def _account_out(account) -> AccountOut:
    return AccountOut(
        user_id=account.id,
        email=account.email,
        name=account.name,
        email_verified=account.email_verified,
        created_at=account.created_at,
        consent_version=account.consent_version,
        consent_at=account.consent_at,
    )


async def _send_link(account) -> bool:
    raw, allowed = await issue_email_token(account.id)
    if not allowed:
        raise HTTPException(status_code=429, detail="Письмо уже отправлено. Подождите минуту")
    return await send_confirmation(account.email, confirmation_link(raw))


@router.post("/register", response_model=AuthResponse)
async def register(body: RegisterBody) -> AuthResponse:
    problem = consent_problem(body.consent, body.consent_version)
    if problem:
        raise HTTPException(status_code=400, detail=problem)
    try:
        clean_email(body.email)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    try:
        account = await register_account(
            body.email,
            body.name,
            body.password,
            consent_version=body.consent_version,
        )
    except ValueError as exc:
        raise HTTPException(status_code=409, detail=str(exc)) from exc
    sent = await _send_link(account)
    return _auth(account, email_sent=sent)


@router.post("/login", response_model=AuthResponse)
async def login(body: LoginBody) -> AuthResponse:
    account = await login_account(body.email, body.password)
    if account is None:
        raise HTTPException(status_code=401, detail="Неверная почта или пароль")
    return _auth(account)


@router.get("/me", response_model=AccountOut)
async def me(authorization: Annotated[str | None, Header()] = None) -> AccountOut:
    user_id = await _user_from_header(authorization)
    if user_id is None:
        raise HTTPException(status_code=401, detail="Сессия закончилась. Войдите снова")
    account = await account_by_id(user_id)
    if account is None:
        raise HTTPException(status_code=401, detail="Аккаунт не найден")
    return _account_out(account)


@router.post("/confirm", response_model=AccountOut)
async def confirm(body: ConfirmBody) -> AccountOut:
    account = await confirm_email(body.token)
    if account is None:
        raise HTTPException(status_code=400, detail="Ссылка недействительна или устарела")
    return _account_out(account)


@router.get("/confirm", response_class=HTMLResponse)
async def confirm_page(token: str = "") -> HTMLResponse:
    account = await confirm_email(token) if token else None
    if account is None:
        page = _page("Ссылка не сработала", "Она устарела или уже использована. Запросите письмо ещё раз в приложении.")
        return HTMLResponse(page, status_code=400)
    return HTMLResponse(_page("Почта подтверждена", "Можно вернуться в SmartTransit. Избранное теперь общее для ваших устройств."))


@router.post("/resend", response_model=AuthResponse)
async def resend(authorization: Annotated[str | None, Header()] = None) -> AuthResponse:
    user_id = await _user_from_header(authorization)
    if user_id is None:
        raise HTTPException(status_code=401, detail="Сессия закончилась. Войдите снова")
    account = await account_by_id(user_id)
    if account is None:
        raise HTTPException(status_code=401, detail="Аккаунт не найден")
    if account.email_verified:
        return _auth(account, email_sent=False)
    sent = await _send_link(account)
    if not sent:
        raise HTTPException(
            status_code=502,
            detail="Почтовый сервер не ответил. Ссылка подтверждения записана в лог API",
        )
    return _auth(account, email_sent=True)


@router.post("/consent", response_model=AccountOut)
async def accept_consent(body: ConsentBody, authorization: Annotated[str | None, Header()] = None) -> AccountOut:
    problem = consent_problem(body.consent, body.consent_version)
    if problem:
        raise HTTPException(status_code=400, detail=problem)
    user_id = await _user_from_header(authorization)
    if user_id is None:
        raise HTTPException(status_code=401, detail="Сессия закончилась. Войдите снова")
    try:
        account = await record_consent(user_id, body.consent_version)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    if account is None:
        raise HTTPException(status_code=409, detail="Согласие уже отозвано, аккаунт удалён")
    return _account_out(account)


@router.post("/consent/withdraw", status_code=204)
async def withdraw(authorization: Annotated[str | None, Header()] = None) -> None:
    user_id = await _user_from_header(authorization)
    if user_id is None:
        raise HTTPException(status_code=401, detail="Сессия закончилась. Войдите снова")
    removed = await withdraw_consent(user_id)
    if not removed:
        raise HTTPException(status_code=404, detail="Аккаунт не найден")


@router.post("/password", response_model=AuthResponse)
async def password(body: PasswordBody, authorization: Annotated[str | None, Header()] = None) -> AuthResponse:
    problem = password_change_problem(body.current_password, body.new_password)
    if problem:
        raise HTTPException(status_code=400, detail=problem)
    user_id = await _user_from_header(authorization)
    if user_id is None:
        raise HTTPException(status_code=401, detail="Сессия закончилась. Войдите снова")
    account = await change_password(user_id, body.current_password, body.new_password)
    if account is None:
        raise HTTPException(status_code=401, detail="Текущий пароль не подошёл")
    # Новый токен с увеличенной версией: это устройство остаётся в сети, остальные — нет.
    return _auth(account)


@router.post("/logout-all", status_code=204)
async def logout_all(authorization: Annotated[str | None, Header()] = None) -> None:
    user_id = await _user_from_header(authorization)
    if user_id is None:
        raise HTTPException(status_code=401, detail="Сессия закончилась. Войдите снова")
    await bump_token_version(user_id)


async def _user_from_header(authorization: str | None) -> int | None:
    if not authorization:
        return None
    scheme, _, token = authorization.partition(" ")
    if scheme.lower() != "bearer" or not token:
        return None
    return await user_id_from_token(token)


def _page(title: str, text: str) -> str:
    return (
        "<!doctype html><meta charset='utf-8'><title>SmartTransit</title>"
        "<body style='font-family:sans-serif;max-width:32rem;margin:3rem auto;line-height:1.5'>"
        f"<h1>{title}</h1><p>{text}</p></body>"
    )
