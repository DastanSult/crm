"""Запуск на сервере, закрытом от посторонних: ссылка-ключ, иконка на телефоне, проверка администратора."""
from app import cli, main


def test_invite_and_manifest(api, anon, make_employee, monkeypatch):
    assert api.get("/api/invite").json() == {"link": ""}
    assert anon.get("/app.webmanifest").json()["start_url"] == "/"
    monkeypatch.setattr(main, "START_URL", "/k/abc")
    assert api.get("/api/invite").json() == {"link": "/k/abc"}
    assert anon.get("/app.webmanifest").json()["start_url"] == "/k/abc"
    emp, _ = make_employee()
    assert emp.get("/api/invite").status_code == 403
    assert anon.get("/api/invite").status_code == 401


def test_icons(anon):
    for size in (180, 192, 512):
        r = anon.get(f"/icon-{size}.png")
        assert r.status_code == 200 and r.headers["content-type"] == "image/png"
    assert anon.get("/icon-99.png").status_code == 404


def test_has_admin(api):
    assert cli.main(["has-admin"]) == 0
