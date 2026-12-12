def mk_client(api, **kw):
    r = api.post("/api/clients", json={"name": "Тест Клиент", **kw})
    assert r.status_code == 201, r.text
    return r.json()


def mk_deal(api, cid, **kw):
    r = api.post("/api/deals", json={"clientId": cid, "title": "Сделка", **kw})
    assert r.status_code == 201, r.text
    return r.json()


def test_client_crud(api):
    c = mk_client(api, phone="+996 555 11 22 33", company="ООО")
    assert c["id"] and c["createdAt"] > 0
    r = api.put(f"/api/clients/{c['id']}", json={"name": "Новое имя", "phone": "1"})
    assert r.json()["name"] == "Новое имя"
    assert api.get(f"/api/clients/{c['id']}").json()["phone"] == "1"
    assert api.delete(f"/api/clients/{c['id']}").status_code == 204
    assert api.get(f"/api/clients/{c['id']}").status_code == 404


def test_client_validation(api):
    assert api.post("/api/clients", json={"name": "   "}).status_code == 422
    assert api.post("/api/clients", json={}).status_code == 422


def test_search_by_phone_digits(api):
    mk_client(api, name="Алия", phone="+996 (555) 12-34-56")
    mk_client(api, name="Борис", phone="+7 700 000 00 00")
    found = api.get("/api/clients", params={"q": "555123456"}).json()
    assert [c["name"] for c in found] == ["Алия"]
    assert len(api.get("/api/clients", params={"q": "борис"}).json()) == 1


def test_deal_lifecycle_and_history(api):
    c = mk_client(api)
    d = mk_deal(api, c["id"], amount=1000, nextDate="2026-12-20")
    assert d["stage"] == "lead" and d["closedAt"] is None

    moved = api.post(f"/api/deals/{d['id']}/move", json={"stage": "won"}).json()
    assert moved["stage"] == "won" and moved["closedAt"]
    back = api.post(f"/api/deals/{d['id']}/move", json={"stage": "work"}).json()
    assert back["closedAt"] is None

    acts = api.get("/api/acts", params={"clientId": c["id"]}).json()
    texts = [a["text"] for a in acts]
    assert any("Создан заказ" in t for t in texts)
    assert any("Новые → Выполнено" in t for t in texts)
    assert any("Выполнено → В работе" in t for t in texts)


def test_deal_edit_logs_stage_change_only_when_changed(api):
    c = mk_client(api)
    d = mk_deal(api, c["id"])
    base = {"clientId": c["id"], "title": "Сделка", "amount": 5, "stage": "lead", "nextDate": ""}
    api.put(f"/api/deals/{d['id']}", json=base)
    n1 = len(api.get("/api/acts", params={"clientId": c["id"]}).json())
    api.put(f"/api/deals/{d['id']}", json={**base, "stage": "offer"})
    n2 = len(api.get("/api/acts", params={"clientId": c["id"]}).json())
    assert n2 == n1 + 1


def test_deal_validation(api):
    c = mk_client(api)
    assert api.post("/api/deals", json={"clientId": "nope", "title": "x"}).status_code == 422
    assert api.post("/api/deals", json={"clientId": c["id"], "title": "x", "amount": -1}).status_code == 422
    assert api.post("/api/deals", json={"clientId": c["id"], "title": "x", "stage": "zzz"}).status_code == 422
    assert api.post("/api/deals", json={"clientId": c["id"], "title": "x", "nextDate": "10.12.2026"}).status_code == 422


def test_cascade_delete_client(api):
    c = mk_client(api)
    d = mk_deal(api, c["id"])
    api.post("/api/acts", json={"clientId": c["id"], "type": "call", "text": "звонок"})
    api.delete(f"/api/clients/{c['id']}")
    assert api.get(f"/api/deals/{d['id']}").status_code == 404
    assert api.get("/api/acts", params={"clientId": c["id"]}).json() == []


def test_delete_deal_removes_its_acts(api):
    c = mk_client(api)
    d = mk_deal(api, c["id"])
    api.delete(f"/api/deals/{d['id']}")
    assert api.get("/api/acts", params={"clientId": c["id"]}).json() == []


def test_summary(api):
    c = mk_client(api)
    mk_deal(api, c["id"], amount=100, nextDate="2000-01-01")
    d2 = mk_deal(api, c["id"], amount=50)
    api.post(f"/api/deals/{d2['id']}/move", json={"stage": "won"})
    s = api.get("/api/summary").json()
    assert s["openAmount"] == 100 and s["openCount"] == 1
    assert s["wonMonthAmount"] == 50
    assert s["dueCount"] == 1 and s["overdueCount"] == 1


def test_backup_roundtrip(api):
    c = mk_client(api, name="Резерв")
    d = mk_deal(api, c["id"], amount=7)
    api.post("/api/acts", json={"clientId": c["id"], "dealId": d["id"], "text": "заметка"})
    backup = api.get("/api/export").json()
    assert backup["app"] == "minicrm" and c["id"] in backup["clients"]
    api.delete(f"/api/clients/{c['id']}")
    assert api.get(f"/api/clients/{c['id']}").status_code == 404
    r = api.post("/api/import", json=backup)
    assert r.json()["restored"] >= 3
    assert api.get(f"/api/clients/{c['id']}").json()["name"] == "Резерв"
    assert api.get(f"/api/deals/{d['id']}").json()["amount"] == 7


def test_import_rejects_foreign_file(api):
    assert api.post("/api/import", json={"app": "other"}).status_code == 400


def test_demo_seed_and_clear(api):
    api.post("/api/demo")
    all_ = api.get("/api/all").json()
    assert len(all_["clients"]) == 5 and len(all_["deals"]) == 7
    api.delete("/api/demo")
    assert api.get("/api/all").json()["clients"] == []


def test_serves_web(api):
    assert api.get("/api/health").json()["ok"] is True


def test_client_kind(api):
    assert mk_client(api)["kind"] == "once"
    c = mk_client(api, kind="regular")
    assert api.get(f"/api/clients/{c['id']}").json()["kind"] == "regular"
    assert api.post("/api/clients", json={"name": "X", "kind": "vip"}).status_code == 422
    r = api.put(f"/api/clients/{c['id']}", json={"name": "Тест", "kind": "once"})
    assert r.json()["kind"] == "once"


def test_deal_address_and_deadline(api):
    c = mk_client(api)
    d = mk_deal(api, c["id"], address="  г. Бишкек, ул. Ленина 1 ", deadline="2026-12-31")
    assert d["address"] == "г. Бишкек, ул. Ленина 1" and d["deadline"] == "2026-12-31"
    r = api.put(f"/api/deals/{d['id']}", json={"clientId": c["id"], "title": "Сделка",
                                                 "address": "", "deadline": ""})
    assert r.json()["address"] == "" and r.json()["deadline"] == ""
    bad = api.post("/api/deals", json={"clientId": c["id"], "title": "x", "deadline": "31.12.2026"})
    assert bad.status_code == 422


def test_backup_keeps_new_fields(api):
    c = mk_client(api, name="Пост", kind="regular")
    d = mk_deal(api, c["id"], address="Адрес 5", deadline="2027-01-02")
    backup = api.get("/api/export").json()
    api.delete(f"/api/clients/{c['id']}")
    api.post("/api/import", json=backup)
    assert api.get(f"/api/clients/{c['id']}").json()["kind"] == "regular"
    got = api.get(f"/api/deals/{d['id']}").json()
    assert got["address"] == "Адрес 5" and got["deadline"] == "2027-01-02"


def test_old_backup_without_new_fields(api):
    old = {"app": "minicrm", "v": 1,
           "clients": {"oldc1": {"name": "Старый"}},
           "deals": {"oldd1": {"clientId": "oldc1", "title": "Старая", "stage": "lead"}}, "acts": {}}
    assert api.post("/api/import", json=old).json()["restored"] == 2
    assert api.get("/api/clients/oldc1").json()["kind"] == "once"
    assert api.get("/api/deals/oldd1").json()["deadline"] == ""


def test_migration_adds_columns_to_old_database(tmp_path):
    import sqlalchemy as sa
    from app.db import migrate

    eng = sa.create_engine(f"sqlite:///{tmp_path / 'old.db'}")
    with eng.begin() as conn:
        conn.execute(sa.text("CREATE TABLE clients (id VARCHAR(64) PRIMARY KEY, name VARCHAR(120))"))
        conn.execute(sa.text("CREATE TABLE deals (id VARCHAR(64) PRIMARY KEY, title VARCHAR(160))"))
        conn.execute(sa.text("INSERT INTO clients VALUES ('a','Иван')"))
        conn.execute(sa.text("INSERT INTO deals VALUES ('b','Заказ')"))
    migrate(eng)
    migrate(eng)  # повторный запуск безопасен
    with eng.connect() as conn:
        assert conn.execute(sa.text("SELECT kind FROM clients")).scalar() == "once"
        row = conn.execute(sa.text("SELECT address, deadline FROM deals")).one()
        assert tuple(row) == ("", "")


def test_apk_download(anon, tmp_path, monkeypatch):
    from app import main
    missing = tmp_path / "none.apk"
    monkeypatch.setattr(main, "APK_FILE", missing)
    assert anon.get("/api/health").json()["apk"] is False
    assert anon.get("/app.apk").status_code == 404
    f = tmp_path / "minicrm.apk"
    f.write_bytes(b"PK\x03\x04fake")
    monkeypatch.setattr(main, "APK_FILE", f)
    assert anon.get("/api/health").json()["apk"] is True
    r = anon.get("/app.apk")
    assert r.status_code == 200 and r.content == b"PK\x03\x04fake"
    assert r.headers["content-type"] == "application/vnd.android.package-archive"
