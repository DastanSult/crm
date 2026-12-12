from app import auth


def test_requires_login(anon):
    assert anon.get("/api/health").status_code == 200
    for path in ("/api/all", "/api/clients", "/api/deals", "/api/export", "/api/users", "/api/work/orders"):
        assert anon.get(path).status_code == 401, path
    assert anon.post("/api/clients", json={"name": "x"}).status_code == 401
    r = anon.get("/api/all", headers={"Authorization": "Bearer wrong"})
    assert r.status_code == 401


def test_setup_only_once(api, anon):
    assert anon.get("/api/auth/status").json()["needsSetup"] is False
    r = anon.post("/api/auth/setup", json={"name": "Хакер", "login": "hacker", "password": "hackhack1"})
    assert r.status_code == 403


def test_login_and_me(anon):
    r = anon.post("/api/auth/login", json={"login": "ADMIN ", "password": "secret123"})  # регистр и пробелы не важны
    assert r.status_code == 200
    tok = r.json()["token"]
    me = anon.get("/api/auth/me", headers={"Authorization": f"Bearer {tok}"}).json()
    assert me["role"] == "admin" and "password" not in str(me)
    assert anon.post("/api/auth/login", json={"login": "admin", "password": "bad"}).status_code == 401
    assert anon.post("/api/auth/login", json={"login": "nobody", "password": "bad"}).status_code == 401


def test_login_throttle(anon):
    for _ in range(auth.MAX_FAILS):
        assert anon.post("/api/auth/login", json={"login": "admin", "password": "bad"}).status_code == 401
    # после серии неудач даже верный пароль временно не пускает
    assert anon.post("/api/auth/login", json={"login": "admin", "password": "secret123"}).status_code == 429


def test_logout_kills_token(api, anon):
    tok = anon.post("/api/auth/login", json={"login": "admin", "password": "secret123"}).json()["token"]
    h = {"Authorization": f"Bearer {tok}"}
    assert anon.get("/api/auth/me", headers=h).status_code == 200
    assert anon.post("/api/auth/logout", headers=h).status_code == 204
    assert anon.get("/api/auth/me", headers=h).status_code == 401


def test_passwords_are_hashed(api):
    from app.db import SessionLocal
    from app.models import User

    api.post("/api/users", json={"name": "Х", "login": "hashy", "password": "plain-pass-1"})
    with SessionLocal() as db:
        u = db.query(User).filter_by(login="hashy").one()
        assert "plain-pass-1" not in u.password_hash and u.password_hash.startswith("pbkdf2$")
    assert "password" not in str(api.get("/api/users").json())


def test_user_management_rules(api):
    r = api.post("/api/users", json={"name": "Иван", "login": "ivan", "password": "pass1234"})
    assert r.status_code == 201 and r.json()["role"] == "employee"
    assert api.post("/api/users", json={"name": "Иван2", "login": "IVAN", "password": "pass1234"}).status_code == 409
    assert api.post("/api/users", json={"name": "К", "login": "ab", "password": "pass1234"}).status_code == 422
    assert api.post("/api/users", json={"name": "К", "login": "short", "password": "123"}).status_code == 422
    uid = r.json()["id"]
    upd = api.put(f"/api/users/{uid}", json={"name": "Иван П.", "login": "ivan", "role": "employee", "active": True})
    assert upd.json()["name"] == "Иван П."

    admin_id = next(u["id"] for u in api.get("/api/users").json() if u["login"] == "admin")
    # последнего админа нельзя ни удалить, ни понизить, ни отключить
    assert api.delete(f"/api/users/{admin_id}").status_code == 400
    base = {"name": "Админ", "login": "admin"}
    assert api.put(f"/api/users/{admin_id}", json={**base, "role": "employee", "active": True}).status_code == 400
    assert api.put(f"/api/users/{admin_id}", json={**base, "role": "admin", "active": False}).status_code == 400


def test_employee_cannot_use_admin_api(api, make_employee):
    emp, _ = make_employee()
    for path in ("/api/all", "/api/clients", "/api/deals", "/api/acts", "/api/export", "/api/summary", "/api/users"):
        assert emp.get(path).status_code == 403, path
    assert emp.post("/api/clients", json={"name": "x"}).status_code == 403
    assert emp.post("/api/deals", json={"clientId": "x", "title": "x"}).status_code == 403
    assert emp.put("/api/deals/x", json={"clientId": "x", "title": "x"}).status_code == 403
    assert emp.post("/api/deals/x/move", json={"stage": "won"}).status_code == 403
    assert emp.delete("/api/clients/x").status_code == 403
    assert emp.post("/api/demo").status_code == 403
    assert emp.post("/api/import", json={"app": "minicrm"}).status_code == 403
    assert emp.post("/api/users", json={"name": "x", "login": "xxx", "password": "123456", "role": "admin"}).status_code == 403


def test_deactivated_user_is_logged_out(api, make_employee):
    emp, u = make_employee()
    assert emp.get("/api/work/orders").status_code == 200
    api.put(f"/api/users/{u['id']}", json={"name": u["name"], "login": u["login"], "role": "employee", "active": False})
    assert emp.get("/api/work/orders").status_code == 401
    assert api.post("/api/auth/login", json={"login": u["login"], "password": "pass1234"}).status_code == 401


def test_password_reset_closes_old_sessions(api, make_employee):
    emp, u = make_employee()
    api.put(f"/api/users/{u['id']}", json={"name": u["name"], "login": u["login"], "role": "employee",
                                           "active": True, "password": "newpass99"})
    assert emp.get("/api/work/orders").status_code == 401
    assert api.post("/api/auth/login", json={"login": u["login"], "password": "newpass99"}).status_code == 200


def test_change_own_password(api, make_employee):
    emp, u = make_employee()
    assert emp.post("/api/auth/password", json={"old": "wrong", "new": "brandnew1"}).status_code == 400
    assert emp.post("/api/auth/password", json={"old": "pass1234", "new": "brandnew1"}).status_code == 204
    assert api.post("/api/auth/login", json={"login": u["login"], "password": "brandnew1"}).status_code == 200


def test_delete_user_unassigns_orders(api, make_employee):
    emp, u = make_employee()
    c = api.post("/api/clients", json={"name": "К"}).json()
    d = api.post("/api/deals", json={"clientId": c["id"], "title": "З", "assigneeId": u["id"]}).json()
    assert d["assigneeId"] == u["id"]
    assert api.delete(f"/api/users/{u['id']}").status_code == 204
    assert api.get(f"/api/deals/{d['id']}").json()["assigneeId"] is None
