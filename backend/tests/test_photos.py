import io
import sqlite3

from PIL import Image
from sqlalchemy import create_engine

from app import photos
from app.db import migrate
from tests.test_work import setup_order


def picture(fmt="JPEG", size=(1200, 800), mode="RGB", color="red", **kw):
    buf = io.BytesIO()
    Image.new(mode, size, color).save(buf, fmt, **kw)
    return buf.getvalue()


def upload(client, order_id, raw=None):
    return client.post(f"/api/orders/{order_id}/photos", content=raw if raw is not None else picture())


def files():
    return sorted(f.name for f in photos.PHOTO_DIR.glob("*")) if photos.PHOTO_DIR.is_dir() else []


def test_description_is_saved_and_visible_to_employee(api, make_employee):
    emp, _ = make_employee()
    c, d = setup_order(api, description="  Баннер 3×2 м, люверсы  ")
    assert d["description"] == "Баннер 3×2 м, люверсы"
    o = next(o for o in emp.get("/api/work/orders").json() if o["id"] == d["id"])
    assert o["description"] == "Баннер 3×2 м, люверсы" and o["photos"] == []
    # старая версия приложения не присылает описание: оно не должно стираться
    r = api.put(f"/api/deals/{d['id']}", json={"clientId": c["id"], "title": "Новое имя"})
    assert r.json()["description"] == "Баннер 3×2 м, люверсы"
    r = api.put(f"/api/deals/{d['id']}", json={"clientId": c["id"], "title": "Новое имя", "description": ""})
    assert r.json()["description"] == ""


def test_admin_photo_is_seen_by_employee(api, make_employee, anon):
    emp, _ = make_employee()
    _, d = setup_order(api)
    r = upload(api, d["id"], picture(size=(4000, 3000)))
    assert r.status_code == 201, r.text
    pid = r.json()["id"]
    assert r.json()["author"] == "Админ"
    assert [p["id"] for p in api.get(f"/api/deals/{d['id']}").json()["photos"]] == [pid]
    o = next(o for o in emp.get("/api/work/orders").json() if o["id"] == d["id"])
    assert [p["id"] for p in o["photos"]] == [pid]

    full = emp.get(f"/api/photos/{pid}")
    assert full.status_code == 200 and full.headers["content-type"] == "image/jpeg"
    assert max(Image.open(io.BytesIO(full.content)).size) == photos.FULL_SIDE
    small = emp.get(f"/api/photos/{pid}", params={"thumb": True})
    assert max(Image.open(io.BytesIO(small.content)).size) == photos.THUMB_SIDE
    assert anon.get(f"/api/photos/{pid}").status_code == 401
    assert anon.post(f"/api/orders/{d['id']}/photos", content=picture()).status_code == 401
    assert emp.delete(f"/api/photos/{pid}").status_code == 403  # чужое фото


def test_employee_adds_photo_only_to_own_order(api, make_employee):
    emp, _ = make_employee(name="Азамат")
    other, _ = make_employee(name="Другой", login="emp2")
    _, d = setup_order(api)
    assert upload(emp, d["id"]).status_code == 403  # ещё не взял
    emp.post(f"/api/work/orders/{d['id']}/take")
    r = upload(emp, d["id"])
    assert r.status_code == 201 and r.json()["author"] == "Азамат"
    pid = r.json()["id"]
    # к заказу можно присоединиться, поэтому фото видно; добавлять — только после «Присоединиться»
    assert other.get(f"/api/photos/{pid}").status_code == 200
    assert upload(other, d["id"]).status_code == 403
    assert other.delete(f"/api/photos/{pid}").status_code == 403
    # после «Сделал» фото результата ещё можно добавить
    emp.post(f"/api/work/orders/{d['id']}/done")
    assert other.get(f"/api/photos/{pid}").status_code == 404  # закрытый чужой заказ не виден
    assert upload(emp, d["id"]).status_code == 201
    assert emp.delete(f"/api/photos/{pid}").status_code == 204
    assert len(api.get(f"/api/deals/{d['id']}").json()["photos"]) == 1


def test_second_worker_adds_and_deletes_only_own_photo(api, make_employee):
    a, _ = make_employee(name="Азамат")
    b, _ = make_employee(name="Бек", login="emp2")
    _, d = setup_order(api)
    for e in (a, b):
        e.post(f"/api/work/orders/{d['id']}/take")
    pa, pb = (upload(e, d["id"]).json()["id"] for e in (a, b))
    assert b.delete(f"/api/photos/{pa}").status_code == 403
    assert b.delete(f"/api/photos/{pb}").status_code == 204


def test_files_are_removed_with_photo_order_and_client(api):
    before = files()
    c, d = setup_order(api)
    pid = upload(api, d["id"]).json()["id"]
    assert len(files()) == len(before) + 2
    assert api.delete(f"/api/photos/{pid}").status_code == 204
    assert files() == before
    upload(api, d["id"])
    api.delete(f"/api/deals/{d['id']}")
    assert files() == before
    d2 = api.post("/api/deals", json={"clientId": c["id"], "title": "Второй"}).json()
    upload(api, d2["id"])
    api.delete(f"/api/clients/{c['id']}")
    assert files() == before


def test_bad_uploads(api, monkeypatch):
    _, d = setup_order(api)
    before = files()
    assert upload(api, d["id"], b"").status_code == 422
    assert upload(api, d["id"], b"<script>alert(1)</script>").status_code == 422
    assert upload(api, d["id"], picture()[:200]).status_code == 422  # обрезанный файл
    assert upload(api, "nope").status_code == 404
    monkeypatch.setattr(photos, "MAX_PIXELS", 1000)
    assert upload(api, d["id"], picture("PNG")).status_code == 413
    monkeypatch.setattr(photos, "MAX_BYTES", 100)
    assert upload(api, d["id"]).status_code == 413
    assert files() == before


def test_photo_limit(api, monkeypatch):
    monkeypatch.setattr(photos, "MAX_PER_ORDER", 1)
    _, d = setup_order(api)
    assert upload(api, d["id"]).status_code == 201
    assert upload(api, d["id"]).status_code == 409


def test_photo_is_cleaned(api):
    """Геометка убрана, поворот учтён, прозрачный фон стал белым, CMYK-макет открывается."""
    _, d = setup_order(api)
    exif = Image.Exif()
    exif[0x0112] = 6  # снято боком
    exif.get_ifd(0x8825)[1] = "N"
    pid = upload(api, d["id"], picture(exif=exif)).json()["id"]
    im = Image.open(io.BytesIO(api.get(f"/api/photos/{pid}").content))
    assert im.size == (800, 1200) and not im.getexif()
    pid = upload(api, d["id"], picture("PNG", mode="RGBA", color=(0, 0, 0, 0))).json()["id"]
    im = Image.open(io.BytesIO(api.get(f"/api/photos/{pid}").content))
    assert min(im.getpixel((5, 5))) > 250
    assert upload(api, d["id"], picture(mode="CMYK", color=(0, 0, 0, 0))).status_code == 201


def test_backup_keeps_description_without_photos(api):
    c, d = setup_order(api, description="Вывеска 2 м")
    upload(api, d["id"])
    backup = api.get("/api/export").json()
    assert "photos" not in backup["deals"][d["id"]]
    api.delete(f"/api/clients/{c['id']}")
    api.post("/api/import", json=backup)
    got = api.get(f"/api/deals/{d['id']}").json()
    assert got["description"] == "Вывеска 2 м" and got["photos"] == []


def test_old_database_gets_description(tmp_path):
    path = tmp_path / "old.db"
    with sqlite3.connect(path) as con:
        con.execute("CREATE TABLE deals (id VARCHAR(64) PRIMARY KEY, title VARCHAR(160))")
        con.execute("INSERT INTO deals VALUES ('a', 'Старый заказ')")
    migrate(create_engine(f"sqlite:///{path}"))
    with sqlite3.connect(path) as con:
        assert con.execute("SELECT title, description FROM deals").fetchall() == [("Старый заказ", "")]
