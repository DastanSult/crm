"""Вход, сессии и управление сотрудниками."""
import hashlib
import hmac
import secrets
import time

from fastapi import APIRouter, Depends, Header, HTTPException, Request
from sqlalchemy import delete, func, select, update
from sqlalchemy.orm import Session

from . import schemas
from .common import DAY_MS, new_id, now_ms
from .db import get_session
from .models import AuthSession, Deal, User

SESSION_DAYS = 30
ITERATIONS = 200_000


# ---------- пароли и токены ----------
def hash_password(password: str) -> str:
    salt = secrets.token_bytes(16)
    h = hashlib.pbkdf2_hmac("sha256", password.encode(), salt, ITERATIONS)
    return f"pbkdf2${ITERATIONS}${salt.hex()}${h.hex()}"


def verify_password(password: str, stored: str) -> bool:
    try:
        _, iters, salt, h = stored.split("$")
        calc = hashlib.pbkdf2_hmac("sha256", password.encode(), bytes.fromhex(salt), int(iters))
        return hmac.compare_digest(calc.hex(), h)
    except Exception:
        return False


_DUMMY_HASH = hash_password("dummy-password-for-timing")


def hash_token(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


# ---------- защита от подбора пароля ----------
_fails: dict[str, list[float]] = {}
MAX_FAILS, WINDOW_S = 5, 300


def _check_throttle(key: str):
    now = time.time()
    recent = [t for t in _fails.get(key, []) if now - t < WINDOW_S]
    _fails[key] = recent
    if len(recent) >= MAX_FAILS:
        raise HTTPException(429, "Слишком много попыток входа. Подождите несколько минут.")


def _register_fail(key: str):
    _fails.setdefault(key, []).append(time.time())


# ---------- зависимости ----------
def current_user(
    authorization: str | None = Header(default=None), db: Session = Depends(get_session)
) -> User:
    token = ""
    if authorization and authorization.lower().startswith("bearer "):
        token = authorization[7:].strip()
    if not token:
        raise HTTPException(401, "Нужно войти")
    sess = db.get(AuthSession, hash_token(token))
    if not sess or sess.expires_at < now_ms():
        raise HTTPException(401, "Сессия истекла, войдите заново")
    user = db.get(User, sess.user_id)
    if not user or not user.active:
        raise HTTPException(401, "Доступ закрыт")
    return user


def admin_only(user: User = Depends(current_user)) -> User:
    if user.role != "admin":
        raise HTTPException(403, "Только для администратора")
    return user


def user_out(u: User) -> schemas.UserOut:
    return schemas.UserOut(id=u.id, name=u.name, login=u.login, role=u.role, active=bool(u.active), createdAt=u.created_at or 0)


def _issue(db: Session, user: User) -> schemas.LoginOut:
    token = secrets.token_urlsafe(32)
    now = now_ms()
    db.execute(delete(AuthSession).where(AuthSession.expires_at < now))
    db.add(AuthSession(token_hash=hash_token(token), user_id=user.id, created_at=now,
                       expires_at=now + SESSION_DAYS * DAY_MS))
    db.commit()
    return schemas.LoginOut(token=token, user=user_out(user))


# ---------- публичные маршруты ----------
public = APIRouter(prefix="/api/auth", tags=["auth"])


@public.get("/status")
def status(db: Session = Depends(get_session)):
    return {"needsSetup": (db.scalar(select(func.count()).select_from(User)) or 0) == 0}


@public.post("/setup", response_model=schemas.LoginOut, status_code=201)
def setup(data: schemas.UserCreate, db: Session = Depends(get_session)):
    """Создаёт первого администратора. Работает только пока в системе нет ни одного пользователя."""
    if (db.scalar(select(func.count()).select_from(User)) or 0) > 0:
        raise HTTPException(403, "Администратор уже создан")
    u = User(id=new_id(), name=data.name, login=data.login, role="admin", active=True,
             password_hash=hash_password(data.password), created_at=now_ms())
    db.add(u)
    db.commit()
    return _issue(db, u)


@public.post("/login", response_model=schemas.LoginOut)
def login(data: schemas.LoginIn, request: Request, db: Session = Depends(get_session)):
    login_ = data.login.strip().lower()
    key = f"{login_}|{request.client.host if request.client else ''}"
    _check_throttle(key)
    user = db.scalar(select(User).where(User.login == login_))
    good = verify_password(data.password, user.password_hash if user else _DUMMY_HASH)
    if not (user and good and user.active):
        _register_fail(key)
        raise HTTPException(401, "Неверный логин или пароль")
    _fails.pop(key, None)
    return _issue(db, user)


# ---------- для любого вошедшего ----------
me_router = APIRouter(prefix="/api/auth", tags=["auth"])


@me_router.get("/me", response_model=schemas.UserOut)
def me(user: User = Depends(current_user)):
    return user_out(user)


@me_router.post("/logout", status_code=204)
def logout(authorization: str | None = Header(default=None), db: Session = Depends(get_session),
           user: User = Depends(current_user)):
    db.execute(delete(AuthSession).where(AuthSession.token_hash == hash_token(authorization[7:].strip())))
    db.commit()


@me_router.post("/password", status_code=204)
def change_password(data: schemas.PasswordChange, user: User = Depends(current_user),
                    db: Session = Depends(get_session)):
    if not verify_password(data.old, user.password_hash):
        raise HTTPException(400, "Старый пароль указан неверно")
    user.password_hash = hash_password(data.new)
    db.commit()


# ---------- управление сотрудниками (админ) ----------
users_router = APIRouter(prefix="/api/users", tags=["users"], dependencies=[Depends(admin_only)])


def _active_admins(db: Session) -> int:
    return db.scalar(select(func.count()).select_from(User).where(User.role == "admin", User.active.is_(True))) or 0


def _drop_sessions(db: Session, user_id: str):
    db.execute(delete(AuthSession).where(AuthSession.user_id == user_id))


@users_router.get("", response_model=list[schemas.UserOut])
def list_users(db: Session = Depends(get_session)):
    users = db.scalars(select(User).order_by(User.created_at))
    return [user_out(u) for u in users]


@users_router.post("", response_model=schemas.UserOut, status_code=201)
def create_user(data: schemas.UserCreate, db: Session = Depends(get_session)):
    if db.scalar(select(User).where(User.login == data.login)):
        raise HTTPException(409, "Такой логин уже есть")
    u = User(id=new_id(), name=data.name, login=data.login, role=data.role, active=data.active,
             password_hash=hash_password(data.password), created_at=now_ms())
    db.add(u)
    db.commit()
    return user_out(u)


@users_router.put("/{id}", response_model=schemas.UserOut)
def update_user(id: str, data: schemas.UserUpdate, admin: User = Depends(admin_only),
                db: Session = Depends(get_session)):
    u = db.get(User, id)
    if not u:
        raise HTTPException(404, "Сотрудник не найден")
    other = db.scalar(select(User).where(User.login == data.login, User.id != id))
    if other:
        raise HTTPException(409, "Такой логин уже есть")
    losing_admin = u.role == "admin" and u.active and (data.role != "admin" or not data.active)
    if losing_admin and _active_admins(db) <= 1:
        raise HTTPException(400, "Нельзя убрать последнего администратора")
    u.name, u.login, u.role, u.active = data.name, data.login, data.role, data.active
    if data.password:
        u.password_hash = hash_password(data.password)
    if data.password or not data.active:
        _drop_sessions(db, u.id)  # старые входы закрываем: сменили пароль или отключили доступ
    db.commit()
    return user_out(u)


@users_router.delete("/{id}", status_code=204)
def delete_user(id: str, admin: User = Depends(admin_only), db: Session = Depends(get_session)):
    u = db.get(User, id)
    if not u:
        raise HTTPException(404, "Сотрудник не найден")
    if u.id == admin.id:
        raise HTTPException(400, "Нельзя удалить самого себя")
    if u.role == "admin" and u.active and _active_admins(db) <= 1:
        raise HTTPException(400, "Нельзя удалить последнего администратора")
    db.execute(update(Deal).where(Deal.assignee_id == id).values(assignee_id=None))
    _drop_sessions(db, id)
    db.delete(u)
    db.commit()
