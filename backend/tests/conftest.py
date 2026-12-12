import os
import tempfile

# отдельная БД для тестов — до импорта приложения
os.environ["CRM_DB"] = os.path.join(tempfile.mkdtemp(), "test.db")

import pytest
from fastapi.testclient import TestClient

from app import auth
from app.main import app

ADMIN = {"name": "Админ", "login": "admin", "password": "secret123"}


def _bearer(token):
    return {"Authorization": f"Bearer {token}"}


@pytest.fixture(scope="session")
def _admin_token():
    with TestClient(app) as c:
        if c.get("/api/auth/status").json()["needsSetup"]:
            r = c.post("/api/auth/setup", json=ADMIN)
            assert r.status_code == 201, r.text
            return r.json()["token"]
        return c.post("/api/auth/login", json={"login": ADMIN["login"], "password": ADMIN["password"]}).json()["token"]


@pytest.fixture()
def anon():
    """Клиент без входа."""
    auth._fails.clear()
    with TestClient(app) as c:
        yield c


@pytest.fixture()
def api(_admin_token):
    """Клиент, вошедший как администратор."""
    auth._fails.clear()
    with TestClient(app) as c:
        c.headers.update(_bearer(_admin_token))
        yield c
        c.delete("/api/demo")
        for cl in c.get("/api/clients").json():
            c.delete(f"/api/clients/{cl['id']}")
        for u in c.get("/api/users").json():
            if u["login"] != ADMIN["login"]:
                c.delete(f"/api/users/{u['id']}")


@pytest.fixture()
def make_employee(api):
    """Фабрика: создаёт сотрудника и возвращает (клиент с его токеном, данные пользователя)."""
    made = []

    def make(name="Сотрудник", login="emp1", password="pass1234", **kw):
        r = api.post("/api/users", json={"name": name, "login": login, "password": password, "role": "employee", **kw})
        assert r.status_code == 201, r.text
        tok = api.post("/api/auth/login", json={"login": login, "password": password}).json()["token"]
        c = TestClient(app)
        c.headers.update(_bearer(tok))
        made.append(c)
        return c, r.json()

    yield make
    for c in made:
        c.close()
