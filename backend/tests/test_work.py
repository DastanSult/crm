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


def test_pool_excludes_offer_won_lost_and_others(api, make_employee):
    emp, _ = make_employee()
    other, ou = make_employee(name="Другой", login="emp2")
    c, offer = setup_order(api, stage="offer")
    _, won = setup_order(api, stage="won")
    _, lost = setup_order(api, stage="lost")
    _, free = setup_order(api, stage="lead")
    _, theirs = setup_order(api, assigneeId=ou["id"])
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


def test_only_one_can_take(api, make_employee):
    a, _ = make_employee(name="Первый", login="emp1")
    b, _ = make_employee(name="Второй", login="emp2")
    _, d = setup_order(api)
    assert a.post(f"/api/work/orders/{d['id']}/take").status_code == 200
    r = b.post(f"/api/work/orders/{d['id']}/take")
    assert r.status_code == 409 and "другой сотрудник" in r.json()["detail"]
    assert d["id"] not in ids(b.get("/api/work/orders").json())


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
    assert any("ответственный — Бек" in t for t in texts)
    api.put(f"/api/deals/{d['id']}", json={"clientId": c["id"], "title": "Заказ 1", "assigneeId": None})
    texts = [a["text"] for a in api.get("/api/acts", params={"clientId": c["id"]}).json()]
    assert any("ответственный снят" in t for t in texts)
