def setup_order(api, **kw):
    c = api.post("/api/clients", json={"name": "Клиент Тест", "phone": "+996 555 11 22 33",
                                       "company": "ООО Тест", "note": "секретная заметка", "email": "s@x.kg"}).json()
    d = api.post("/api/deals", json={"clientId": c["id"], "title": "Заказ 1", "amount": 99000,
                                     "address": "Бишкек, Ленина 1", "deadline": "2026-12-31", **kw})
    assert d.status_code == 201, d.text
    return c, d.json()


def ids(orders):
    return [o["id"] for o in orders]


def test_employee_sees_pool_without_secrets(api, make_employee):
    emp, _ = make_employee()
    c, d = setup_order(api)
    orders = emp.get("/api/work/orders").json()
    o = next(o for o in orders if o["id"] == d["id"])
    assert o["mine"] is False and o["address"] == "Бишкек, Ленина 1" and o["deadline"] == "2026-12-31"
    assert o["clientName"] == "Клиент Тест" and o["clientPhone"] == "+996 555 11 22 33"
    flat = str(o)
    assert "99000" not in flat and "секретная" not in flat and "s@x.kg" not in flat and "amount" not in o


def test_pool_excludes_offer_won_lost_and_foreign_offer(api, make_employee):
    emp, _ = make_employee()
    other, ou = make_employee(name="Другой", login="emp2")
    c, offer = setup_order(api, stage="offer")
    _, won = setup_order(api, stage="won")
    _, lost = setup_order(api, stage="lost")
    _, free = setup_order(api, stage="lead")
    _, theirs = setup_order(api, assigneeIds=[ou["id"]], stage="offer")
    got = ids(emp.get("/api/work/orders").json())
    assert free["id"] in got
    for hidden in (offer, won, lost, theirs):
        assert hidden["id"] not in got
    assert theirs["id"] in ids(other.get("/api/work/orders").json())


def test_take_done_flow_and_history(api, make_employee):
    emp, u = make_employee(name="Азамат")
    c, d = setup_order(api)
    r = emp.post(f"/api/work/orders/{d['id']}/take")
    assert r.status_code == 200 and r.json()["mine"] is True and r.json()["stage"] == "work"
    full = api.get(f"/api/deals/{d['id']}").json()
    assert full["assigneeId"] == u["id"] and full["stage"] == "work"

    r = emp.post(f"/api/work/orders/{d['id']}/done")
    assert r.status_code == 200 and r.json()["stage"] == "won" and r.json()["closedAt"]
    assert api.get(f"/api/deals/{d['id']}").json()["stage"] == "won"
    texts = [a["text"] for a in api.get("/api/acts", params={"clientId": c["id"]}).json()]
    assert any("взял в работу — Азамат" in t for t in texts)
    assert any("выполнено — Азамат" in t for t in texts)
    # выполненный остаётся в списке сотрудника как «готово»
    assert d["id"] in ids(emp.get("/api/work/orders").json())
    assert emp.post(f"/api/work/orders/{d['id']}/done").status_code == 409  # повторно нельзя


def order(emp, d):
    return next(o for o in emp.get("/api/work/orders").json() if o["id"] == d["id"])


def history(api, c):
    return [a["text"] for a in api.get("/api/acts", params={"clientId": c["id"]}).json()]


def test_several_employees_share_one_order(api, make_employee):
    a, ua = make_employee(name="Азамат", login="emp1")
    b, ub = make_employee(name="Бек", login="emp2")
    c, d = setup_order(api)
    url = f"/api/work/orders/{d['id']}"
    assert a.post(url + "/take").json()["team"] == [{"name": "Азамат", "done": False, "me": True}]
    seen = order(b, d)  # взятый другим виден: к нему можно присоединиться
    assert seen["mine"] is False and [t["name"] for t in seen["team"]] == ["Азамат"]
    r = b.post(url + "/take").json()
    assert r["mine"] is True and [t["name"] for t in r["team"]] == ["Азамат", "Бек"]
    b.post(url + "/take")  # повторное нажатие ничего не меняет
    assert api.get(f"/api/deals/{d['id']}").json()["assigneeIds"] == [ua["id"], ub["id"]]
    assert sum("присоединился — Бек" in t for t in history(api, c)) == 1
    assert sum("взял в работу" in t for t in history(api, c)) == 1

    r = a.post(url + "/done").json()  # готова только часть Азамата
    assert r["stage"] == "work" and r["myDone"] is True and r["closedAt"] is None
    assert a.post(url + "/done").status_code == 409
    assert order(b, d)["team"][0] == {"name": "Азамат", "done": True, "me": False} and order(b, d)["myDone"] is False
    r = b.post(url + "/done").json()  # последний закрывает заказ
    assert r["stage"] == "won" and r["closedAt"]
    assert any("выполнено — Азамат, Бек" in t for t in history(api, c))
    assert order(a, d)["stage"] == "won"


def test_take_back_own_part(api, make_employee):
    a, _ = make_employee(name="Азамат", login="emp1")
    b, _ = make_employee(name="Бек", login="emp2")
    _, d = setup_order(api)
    url = f"/api/work/orders/{d['id']}"
    a.post(url + "/take"), b.post(url + "/take"), a.post(url + "/done")
    assert a.post(url + "/take").json()["myDone"] is False  # нажал «сделал» по ошибке
    assert b.post(url + "/done").json()["stage"] == "work"
    assert a.post(url + "/done").json()["stage"] == "won"


def test_release_keeps_other_workers(api, make_employee):
    a, _ = make_employee(name="Азамат", login="emp1")
    b, ub = make_employee(name="Бек", login="emp2")
    c, d = setup_order(api)
    url = f"/api/work/orders/{d['id']}"
    a.post(url + "/take"), b.post(url + "/take")
    r = a.post(url + "/release").json()
    assert r["mine"] is False and r["stage"] == "work" and [t["name"] for t in r["team"]] == ["Бек"]
    assert api.get(f"/api/deals/{d['id']}").json()["assigneeIds"] == [ub["id"]]
    assert any("Азамат отказался, остались: Бек" in t for t in history(api, c))
    assert b.post(url + "/release").json()["stage"] == "lead"


def test_everyone_pressing_at_once(api, make_employee):
    """Все одновременно берут заказ и одновременно отмечают «сделал»: никто не теряется, заказ закрывается."""
    from concurrent.futures import ThreadPoolExecutor
    team = [make_employee(name=f"Сотрудник {n}", login=f"emp{n}")[0] for n in range(5)]
    _, d = setup_order(api)
    for what in ("take", "done"):
        with ThreadPoolExecutor(5) as pool:
            codes = list(pool.map(lambda e: e.post(f"/api/work/orders/{d['id']}/{what}").status_code, team))
        assert codes == [200] * 5
    full = api.get(f"/api/deals/{d['id']}").json()
    assert len(full["workers"]) == 5 and all(w["doneAt"] for w in full["workers"]) and full["stage"] == "won"


def test_disabled_worker_does_not_block_closing(api, make_employee):
    a, _ = make_employee(name="Азамат", login="emp1")
    _, ub = make_employee(name="Бек", login="emp2")
    _, d = setup_order(api, assigneeIds=[ub["id"]])
    a.post(f"/api/work/orders/{d['id']}/take")
    api.put(f"/api/users/{ub['id']}", json={"name": "Бек", "login": "emp2", "role": "employee", "active": False})
    assert a.post(f"/api/work/orders/{d['id']}/done").json()["stage"] == "won"


def test_admin_assigns_several_and_reopens(api, make_employee):
    a, ua = make_employee(name="Азамат", login="emp1")
    b, ub = make_employee(name="Бек", login="emp2")
    c, d = setup_order(api, assigneeIds=[ua["id"], ub["id"], ua["id"]], stage="work")
    assert d["assigneeIds"] == [ua["id"], ub["id"]]
    assert any("исполнители — Азамат, Бек" in t for t in history(api, c))
    a.post(f"/api/work/orders/{d['id']}/done")
    put = lambda **kw: api.put(f"/api/deals/{d['id']}", json={"clientId": c["id"], "title": "Заказ 1", "stage": "work", **kw}).json()
    assert put()["workers"][0]["doneAt"]  # правка заказа не сбрасывает исполнителей и отметки
    assert put(assigneeId=ua["id"])["assigneeIds"] == [ua["id"], ub["id"]]  # старое приложение знает только первого
    b.post(f"/api/work/orders/{d['id']}/done")
    full = api.post(f"/api/deals/{d['id']}/move", json={"stage": "work"}).json()  # админ вернул в работу
    assert [w["doneAt"] for w in full["workers"]] == [None, None] and order(a, d)["myDone"] is False
    assert put(assigneeIds=[ub["id"]])["assigneeIds"] == [ub["id"]]
    assert put(assigneeIds=[])["workers"] == []


def test_backup_keeps_workers(api, make_employee):
    a, ua = make_employee(name="Азамат", login="emp1")
    _, ub = make_employee(name="Бек", login="emp2")
    c, d = setup_order(api, assigneeIds=[ua["id"], ub["id"]], stage="work")
    a.post(f"/api/work/orders/{d['id']}/done")
    before = api.get(f"/api/deals/{d['id']}").json()["workers"]
    backup = api.get("/api/export").json()
    api.post("/api/import", json=backup)  # поверх существующих
    assert api.get(f"/api/deals/{d['id']}").json()["workers"] == before
    api.delete(f"/api/clients/{c['id']}")
    api.post("/api/import", json=backup)
    assert api.get(f"/api/deals/{d['id']}").json()["workers"] == before
    del backup["deals"][d["id"]]["workers"], backup["deals"][d["id"]]["assigneeIds"]  # копия старой версии
    api.post("/api/import", json=backup)
    assert api.get(f"/api/deals/{d['id']}").json()["assigneeIds"] == [ua["id"]]


def test_old_database_keeps_assignee(tmp_path):
    import sqlite3
    from sqlalchemy import create_engine
    from app.db import migrate
    path = tmp_path / "old.db"
    with sqlite3.connect(path) as con:
        con.execute("CREATE TABLE deals (id VARCHAR(64) PRIMARY KEY, title VARCHAR(160), stage VARCHAR(16), "
                    "assignee_id VARCHAR(64), created_at BIGINT, closed_at BIGINT)")
        con.executemany("INSERT INTO deals VALUES (?,?,?,?,?,?)", [
            ("a", "В работе", "work", "u1", 5, None), ("b", "Готов", "won", "u2", 6, 9), ("c", "Свободен", "lead", None, 7, None)])
    migrate(create_engine(f"sqlite:///{path}"))
    with sqlite3.connect(path) as con:
        rows = "SELECT deal_id, user_id, added_at, done_at FROM deal_workers ORDER BY deal_id"
        assert con.execute(rows).fetchall() == [("a", "u1", 5, None), ("b", "u2", 6, 9)]
        con.execute("DELETE FROM deal_workers WHERE deal_id = 'a'")
    migrate(create_engine(f"sqlite:///{path}"))  # снятый с заказа не возвращается
    with sqlite3.connect(path) as con:
        assert con.execute("SELECT count(*) FROM deal_workers").fetchone() == (1,)


def test_cannot_touch_foreign_or_closed(api, make_employee):
    a, _ = make_employee(name="Первый", login="emp1")
    b, _ = make_employee(name="Второй", login="emp2")
    _, d = setup_order(api)
    a.post(f"/api/work/orders/{d['id']}/take")
    assert b.post(f"/api/work/orders/{d['id']}/done").status_code == 403
    assert b.post(f"/api/work/orders/{d['id']}/release").status_code == 403
    _, won = setup_order(api, stage="won")
    assert a.post(f"/api/work/orders/{won['id']}/take").status_code == 409
    assert a.post("/api/work/orders/nope/take").status_code == 404


def test_release_returns_order_to_pool(api, make_employee):
    a, _ = make_employee(name="Первый", login="emp1")
    b, _ = make_employee(name="Второй", login="emp2")
    _, d = setup_order(api)
    a.post(f"/api/work/orders/{d['id']}/take")
    r = a.post(f"/api/work/orders/{d['id']}/release")
    assert r.status_code == 200 and r.json()["stage"] == "lead" and r.json()["mine"] is False
    assert d["id"] in ids(b.get("/api/work/orders").json())
    assert b.post(f"/api/work/orders/{d['id']}/take").status_code == 200


def test_admin_assigned_order_flow(api, make_employee):
    emp, u = make_employee()
    _, d = setup_order(api, assigneeId=u["id"], stage="lead")
    mine = next(o for o in emp.get("/api/work/orders").json() if o["id"] == d["id"])
    assert mine["mine"] is True
    assert emp.post(f"/api/work/orders/{d['id']}/take").json()["stage"] == "work"  # «взял» → в работу


def test_assignee_validation_and_log(api, make_employee):
    emp, u = make_employee(name="Бек")
    c, d = setup_order(api)
    bad = api.put(f"/api/deals/{d['id']}", json={"clientId": c["id"], "title": "Заказ 1", "assigneeId": "ghost"})
    assert bad.status_code == 422
    ok = api.put(f"/api/deals/{d['id']}", json={"clientId": c["id"], "title": "Заказ 1", "assigneeId": u["id"]})
    assert ok.json()["assigneeId"] == u["id"]
    texts = [a["text"] for a in api.get("/api/acts", params={"clientId": c["id"]}).json()]
    assert any("исполнитель — Бек" in t for t in texts)
    api.put(f"/api/deals/{d['id']}", json={"clientId": c["id"], "title": "Заказ 1", "assigneeId": None})
    texts = [a["text"] for a in api.get("/api/acts", params={"clientId": c["id"]}).json()]
    assert any("исполнители сняты" in t for t in texts)
