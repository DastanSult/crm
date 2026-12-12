import pytest

from app import cli
from app.auth import verify_password
from app.db import SessionLocal
from app.models import User


def test_cli_creates_and_resets_admin(api):
    with SessionLocal() as db:
        assert cli.set_admin(db, " CliAdmin ", "firstpass1", "Тест") == "created"
        u = db.query(User).filter_by(login="cliadmin").one()
        assert u.role == "admin" and verify_password("firstpass1", u.password_hash)
        u.role, u.active = "employee", False
        db.commit()
        assert cli.set_admin(db, "cliadmin", "secondpass2") == "reset"
        db.refresh(u)
        assert u.role == "admin" and u.active and verify_password("secondpass2", u.password_hash)
        with pytest.raises(ValueError):
            cli.set_admin(db, "ab", "secondpass2")
        with pytest.raises(ValueError):
            cli.set_admin(db, "okname", "123")
    uid = next(x["id"] for x in api.get("/api/users").json() if x["login"] == "cliadmin")
    # после сброса можно войти
    assert api.post("/api/auth/login", json={"login": "cliadmin", "password": "secondpass2"}).status_code == 200
    api.delete(f"/api/users/{uid}")
