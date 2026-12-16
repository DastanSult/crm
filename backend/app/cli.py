"""Служебные команды (запускаются на компьютере с сервером).

  bash admin.sh users                      — список пользователей
  bash admin.sh admin ЛОГИН ПАРОЛЬ [ИМЯ]   — создать админа или сбросить пароль существующему
  bash admin.sh has-admin                  — код 0, если работающий администратор уже есть
"""
import sys

from sqlalchemy import delete, select

from .auth import hash_password
from .common import new_id, now_ms
from .db import Base, SessionLocal, engine, migrate
from .models import AuthSession, User


def list_users(db) -> list[User]:
    return list(db.scalars(select(User).order_by(User.created_at)))


def set_admin(db, login: str, password: str, name: str | None = None) -> str:
    """Создаёт администратора или сбрасывает пароль (и права) существующему. Возвращает 'created' | 'reset'."""
    login = login.strip().lower()
    if not (3 <= len(login) <= 40) or any(ch.isspace() for ch in login):
        raise ValueError("Логин: 3–40 символов без пробелов")
    if len(password) < 6:
        raise ValueError("Пароль: минимум 6 символов")
    u = db.scalar(select(User).where(User.login == login))
    status = "reset"
    if u is None:
        u = User(id=new_id(), login=login, name=name or login, created_at=now_ms())
        db.add(u)
        status = "created"
    elif name:
        u.name = name
    u.role, u.active = "admin", True
    u.password_hash = hash_password(password)
    db.flush()
    db.execute(delete(AuthSession).where(AuthSession.user_id == u.id))  # старые входы закрываем
    db.commit()
    return status


def main(argv: list[str]) -> int:
    Base.metadata.create_all(engine)
    migrate()
    cmd = argv[0] if argv else ""
    with SessionLocal() as db:
        if cmd == "users":
            users = list_users(db)
            if not users:
                print("Пользователей пока нет: при первом входе на сайте создастся администратор.")
            for u in users:
                role = "админ" if u.role == "admin" else "сотрудник"
                print(f"{u.login:20} {role:10} {'работает' if u.active else 'отключён':9} {u.name}")
            return 0
        if cmd == "has-admin":
            return 0 if any(u.role == "admin" and u.active for u in list_users(db)) else 1
        if cmd == "admin" and len(argv) >= 3:
            try:
                st = set_admin(db, argv[1], argv[2], argv[3] if len(argv) > 3 else None)
            except ValueError as e:
                print("Ошибка:", e)
                return 1
            print(("Администратор создан" if st == "created" else "Пароль администратора сброшен") + f": логин «{argv[1].strip().lower()}»")
            return 0
    print(__doc__)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
