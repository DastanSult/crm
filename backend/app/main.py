"""Мини CRM — бэкенд. Запуск: uvicorn app.main:app --host 0.0.0.0 --port 8000"""
import os
from datetime import datetime, timedelta, timezone
from pathlib import Path

from fastapi import APIRouter, Depends, FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles
from sqlalchemy import select
from sqlalchemy.orm import Session

from . import auth, photos, schemas, work
from .auth import admin_only
from .common import DAY_MS, OPEN_STAGES, STAGE_NAMES, log_act, new_id, now_ms
from .db import Base, engine, get_session, migrate
from .models import Act, Client, Deal, DealWorker, Photo, User

WEB_DIR = Path(__file__).resolve().parent.parent.parent / "web"
APK_FILE = Path(__file__).resolve().parent.parent.parent / "downloads" / "minicrm.apk"  # кладёт mobile/build_apk.sh

Base.metadata.create_all(engine)
migrate()

START_URL = os.environ.get("START_URL") or "/"  # ссылка-ключ, если сервер закрыт от посторонних (см. server/)

app = FastAPI(title="Мини CRM", version="1.4.0")
admin = APIRouter(dependencies=[Depends(admin_only)])  # всё, кроме входа, здоровья и страниц, — только админу
app.add_middleware(
    CORSMiddleware, allow_origins=["*"], allow_methods=["*"], allow_headers=["*"]
)


# ---------- сериализация ----------
def client_out(c: Client) -> schemas.ClientOut:
    return schemas.ClientOut(
        id=c.id, name=c.name, phone=c.phone or "", email=c.email or "",
        company=c.company or "", source=c.source or "", kind=c.kind or "once", note=c.note or "",
        demo=bool(c.demo), createdAt=c.created_at or 0, updatedAt=c.updated_at or 0,
    )


def deal_out(d: Deal) -> schemas.DealOut:
    return schemas.DealOut(
        id=d.id, clientId=d.client_id, title=d.title, amount=d.amount or 0,
        stage=d.stage, nextDate=d.next_date or "", address=d.address or "",
        deadline=d.deadline or "", closedAt=d.closed_at,
        assigneeIds=[w.user_id for w in d.workers], assigneeId=d.workers[0].user_id if d.workers else None,
        workers=[schemas.WorkerOut(id=w.user_id, doneAt=w.done_at) for w in d.workers],
        description=d.description or "", photos=[work.photo_out(p) for p in d.photos],
        createdAt=d.created_at or 0, updatedAt=d.updated_at or 0,
    )


def act_out(a: Act) -> schemas.ActOut:
    return schemas.ActOut(
        id=a.id, clientId=a.client_id, dealId=a.deal_id, type=a.type, text=a.text, at=a.at or 0
    )


# ---------- вспомогательное ----------
def get_or_404(db: Session, model, id_: str, what: str):
    obj = db.get(model, id_)
    if not obj:
        raise HTTPException(404, f"{what} не найден")
    return obj


def wanted_workers(db: Session, data: schemas.DealIn, d: Deal | None) -> list[str] | None:
    """Кого админ назначил исполнителями. None — состав не меняем."""
    now = [w.user_id for w in d.workers] if d else []
    if data.assigneeIds is not None:
        ids = list(dict.fromkeys(i for i in data.assigneeIds if i))
    elif "assigneeId" in data.model_fields_set:
        # старое приложение видит только первого исполнителя: если его не поменяли, остальных не теряем
        if data.assigneeId == (now[0] if now else None):
            return None
        ids = [data.assigneeId] if data.assigneeId else []
    else:
        return None
    for i in ids:
        u = db.get(User, i)
        if i not in now and (not u or not u.active):  # уже назначенного, но отключённого не трогаем
            raise HTTPException(422, "Исполнитель не найден или отключён")
    return ids


def set_workers(db: Session, d: Deal, ids: list[str] | None):
    """Меняет состав исполнителей; у тех, кто остался, отметка «сделал» сохраняется."""
    now = [w.user_id for w in d.workers]
    if ids is None or set(ids) == set(now):
        return
    d.workers = [w for w in d.workers if w.user_id in ids] + [
        DealWorker(user_id=i, added_at=now_ms() + n) for n, i in enumerate(x for x in ids if x not in now)]
    names = [u.name for u in (db.get(User, w.user_id) for w in d.workers) if u]
    log_act(db, d.client_id, d.id, "system", f"Заказ «{d.title}»: " + (
        "исполнители сняты" if not names else
        f"{'исполнитель' if len(names) == 1 else 'исполнители'} — {', '.join(names)}"))


def reopen_parts(d: Deal, old_stage: str | None):
    """Закрытый заказ вернули в работу: отметки «сделал» снимаются, иначе исполнители его не увидят в работе."""
    if old_stage is not None and old_stage not in OPEN_STAGES and d.stage in OPEN_STAGES:
        for w in d.workers:
            w.done_at = None


def require_client(db: Session, client_id: str) -> Client:
    c = db.get(Client, client_id)
    if not c:
        raise HTTPException(422, "Клиент не найден")
    return c


# ---------- служебное ----------
@app.get("/api/health")
def health():
    return {"ok": True, "app": "minicrm", "version": app.version, "apk": APK_FILE.is_file()}


@app.get("/app.apk", include_in_schema=False)
def download_apk():
    """Приложение для сотрудников. Появляется после `bash mobile/build_apk.sh`."""
    if not APK_FILE.is_file():
        raise HTTPException(404, "Приложение ещё не собрано: на компьютере выполните bash mobile/build_apk.sh")
    return FileResponse(APK_FILE, media_type="application/vnd.android.package-archive", filename="minicrm.apk",
                        headers={"Cache-Control": "no-cache"})


@admin.get("/api/invite")
def invite():
    """Ссылка-ключ для телефона нового сотрудника. Пусто, если сервер запущен без неё."""
    return {"link": START_URL if START_URL != "/" else ""}


@admin.get("/api/all", response_model=schemas.AllOut)
def get_all(db: Session = Depends(get_session)):
    return schemas.AllOut(
        clients=[client_out(c) for c in db.scalars(select(Client))],
        deals=[deal_out(d) for d in db.scalars(select(Deal))],
        acts=[act_out(a) for a in db.scalars(select(Act).order_by(Act.at.desc()))],
    )


@admin.get("/api/summary")
def summary(db: Session = Depends(get_session)):
    deals = list(db.scalars(select(Deal)))
    open_deals = [d for d in deals if d.stage in OPEN_STAGES]
    month_start = datetime.now().replace(day=1, hour=0, minute=0, second=0, microsecond=0)
    ms = int(month_start.timestamp() * 1000)
    won = [d for d in deals if d.stage == "won" and (d.closed_at or 0) >= ms]
    today = datetime.now().strftime("%Y-%m-%d")
    due = [d for d in open_deals if d.next_date and d.next_date <= today]
    return {
        "clients": db.query(Client).count(),
        "dealsTotal": len(deals),
        "openCount": len(open_deals),
        "openAmount": sum(d.amount or 0 for d in open_deals),
        "wonMonthCount": len(won),
        "wonMonthAmount": sum(d.amount or 0 for d in won),
        "dueCount": len(due),
        "overdueCount": len([d for d in due if d.next_date < today]),
    }


# ---------- клиенты ----------
@admin.get("/api/clients", response_model=list[schemas.ClientOut])
def list_clients(q: str = "", db: Session = Depends(get_session)):
    items = [client_out(c) for c in db.scalars(select(Client))]
    q = q.strip().lower()
    if q:
        digits = "".join(ch for ch in q if ch.isdigit())

        def hit(c):
            hay = " ".join([c.name, c.phone, c.email, c.company, c.source, c.note]).lower()
            if q in hay:
                return True
            return len(digits) >= 3 and digits in "".join(ch for ch in c.phone if ch.isdigit())

        items = [c for c in items if hit(c)]
    items.sort(key=lambda c: c.name.lower())
    return items


@admin.get("/api/clients/{id}", response_model=schemas.ClientOut)
def get_client(id: str, db: Session = Depends(get_session)):
    return client_out(get_or_404(db, Client, id, "Клиент"))


def _apply_client(c: Client, data: schemas.ClientIn):
    c.name, c.phone, c.email = data.name, data.phone.strip(), data.email.strip()
    c.company, c.source, c.note = data.company.strip(), data.source.strip(), data.note.strip()
    c.kind = data.kind
    c.demo = data.demo


@admin.post("/api/clients", response_model=schemas.ClientOut, status_code=201)
def create_client(data: schemas.ClientIn, db: Session = Depends(get_session)):
    c = Client(id=new_id(), created_at=now_ms(), updated_at=now_ms())
    _apply_client(c, data)
    db.add(c)
    db.commit()
    return client_out(c)


@admin.put("/api/clients/{id}", response_model=schemas.ClientOut)
def upsert_client(id: str, data: schemas.ClientIn, db: Session = Depends(get_session)):
    c = db.get(Client, id)
    if not c:
        c = Client(id=id, created_at=now_ms())
        db.add(c)
    _apply_client(c, data)
    c.updated_at = now_ms()
    db.commit()
    return client_out(c)


@admin.delete("/api/clients/{id}", status_code=204)
def delete_client(id: str, db: Session = Depends(get_session)):
    c = get_or_404(db, Client, id, "Клиент")
    photo_ids = list(db.scalars(select(Photo.id).join(Deal).where(Deal.client_id == id)))
    # каскад вручную: надёжно и без зависимости от PRAGMA
    for model in (Act, Deal):
        for row in db.scalars(select(model).where(model.client_id == id)):
            db.delete(row)
    db.flush()
    db.delete(c)
    db.commit()
    photos.remove_files(photo_ids)


# ---------- заказы ----------
@admin.get("/api/deals", response_model=list[schemas.DealOut])
def list_deals(clientId: str | None = None, stage: str | None = None, db: Session = Depends(get_session)):
    stmt = select(Deal)
    if clientId:
        stmt = stmt.where(Deal.client_id == clientId)
    if stage:
        stmt = stmt.where(Deal.stage == stage)
    return [deal_out(d) for d in db.scalars(stmt)]


@admin.get("/api/deals/{id}", response_model=schemas.DealOut)
def get_deal(id: str, db: Session = Depends(get_session)):
    return deal_out(get_or_404(db, Deal, id, "Заказ"))


def _apply_deal(d: Deal, data: schemas.DealIn):
    prev_stage = d.stage if d.closed_at is not None or d.stage else None
    d.client_id, d.title, d.amount = data.clientId, data.title, data.amount
    d.next_date = data.nextDate
    d.address = data.address.strip()
    d.deadline = data.deadline
    if data.description is not None:
        d.description = data.description.strip()
    closing = data.stage not in OPEN_STAGES
    if closing:
        d.closed_at = d.closed_at if (prev_stage == data.stage and d.closed_at) else now_ms()
    else:
        d.closed_at = None
    d.stage = data.stage
    d.updated_at = now_ms()


@admin.post("/api/deals", response_model=schemas.DealOut, status_code=201)
def create_deal(data: schemas.DealIn, db: Session = Depends(get_session)):
    require_client(db, data.clientId)
    ids = wanted_workers(db, data, None)
    d = Deal(id=new_id(), created_at=now_ms(), stage=None)
    _apply_deal(d, data)
    db.add(d)
    db.flush()
    log_act(db, d.client_id, d.id, "system", f"Создан заказ «{d.title}»")
    set_workers(db, d, ids)
    db.commit()
    return deal_out(d)


@admin.put("/api/deals/{id}", response_model=schemas.DealOut)
def upsert_deal(id: str, data: schemas.DealIn, db: Session = Depends(get_session)):
    require_client(db, data.clientId)
    d = db.get(Deal, id)
    ids = wanted_workers(db, data, d)
    if d is None:
        d = Deal(id=id, created_at=now_ms(), stage=None)
        _apply_deal(d, data)
        db.add(d)
        db.flush()
        log_act(db, d.client_id, d.id, "system", f"Создан заказ «{d.title}»")
        set_workers(db, d, ids)
    else:
        old = d.stage
        _apply_deal(d, data)
        reopen_parts(d, old)
        set_workers(db, d, ids)
        if old != d.stage:
            log_act(db, d.client_id, d.id, "system",
                    f"Заказ «{d.title}»: {STAGE_NAMES[old]} → {STAGE_NAMES[d.stage]}")
    db.commit()
    return deal_out(d)


@admin.post("/api/deals/{id}/move", response_model=schemas.DealOut)
def move_deal(id: str, data: schemas.MoveIn, db: Session = Depends(get_session)):
    d = get_or_404(db, Deal, id, "Заказ")
    if d.stage != data.stage:
        old = d.stage
        d.stage = data.stage
        d.closed_at = None if data.stage in OPEN_STAGES else now_ms()
        d.updated_at = now_ms()
        reopen_parts(d, old)
        log_act(db, d.client_id, d.id, "system",
                f"Заказ «{d.title}»: {STAGE_NAMES[old]} → {STAGE_NAMES[d.stage]}")
        db.commit()
    return deal_out(d)


@admin.delete("/api/deals/{id}", status_code=204)
def delete_deal(id: str, db: Session = Depends(get_session)):
    d = get_or_404(db, Deal, id, "Заказ")
    photo_ids = [p.id for p in d.photos]
    for a in db.scalars(select(Act).where(Act.deal_id == id)):
        db.delete(a)
    db.flush()
    db.delete(d)
    db.commit()
    photos.remove_files(photo_ids)


# ---------- история ----------
@admin.get("/api/acts", response_model=list[schemas.ActOut])
def list_acts(clientId: str | None = None, db: Session = Depends(get_session)):
    stmt = select(Act).order_by(Act.at.desc())
    if clientId:
        stmt = stmt.where(Act.client_id == clientId)
    return [act_out(a) for a in db.scalars(stmt)]


@admin.post("/api/acts", response_model=schemas.ActOut, status_code=201)
def create_act(data: schemas.ActIn, db: Session = Depends(get_session)):
    require_client(db, data.clientId)
    if data.dealId and not db.get(Deal, data.dealId):
        raise HTTPException(422, "Заказ не найден")
    a = Act(id=new_id(), client_id=data.clientId, deal_id=data.dealId,
            type=data.type, text=data.text.strip(), at=data.at or now_ms())
    db.add(a)
    db.commit()
    return act_out(a)


@admin.delete("/api/acts/{id}", status_code=204)
def delete_act(id: str, db: Session = Depends(get_session)):
    a = get_or_404(db, Act, id, "Запись")
    db.delete(a)
    db.commit()


# ---------- резервная копия ----------
@admin.get("/api/export")
def export_backup(db: Session = Depends(get_session)):
    """Формат совместим с резервными копиями старой браузерной версии. Фото в файл не входят."""
    def strip(m):
        d = m.model_dump(exclude={"id", "photos"})
        return d

    data = {
        "app": "minicrm", "v": 1,
        "exportedAt": datetime.now(timezone.utc).isoformat(),
        "clients": {c.id: strip(client_out(c)) for c in db.scalars(select(Client))},
        "deals": {d.id: strip(deal_out(d)) for d in db.scalars(select(Deal))},
        "acts": {a.id: strip(act_out(a)) for a in db.scalars(select(Act))},
    }
    return JSONResponse(data, headers={
        "Content-Disposition": f'attachment; filename="minicrm-backup-{datetime.now():%Y-%m-%d}.json"'
    })


@admin.post("/api/import")
def import_backup(payload: dict, db: Session = Depends(get_session)):
    if payload.get("app") != "minicrm":
        raise HTTPException(400, "Это не файл резервной копии Мини CRM")
    n = 0
    clients = payload.get("clients") or {}
    deals = payload.get("deals") or {}
    acts = payload.get("acts") or {}
    ok_id = lambda s: isinstance(s, str) and 0 < len(s) <= 60 and all(ch.isalnum() or ch in "_-" for ch in s)

    for id_, r in clients.items():
        if not ok_id(id_) or not isinstance(r, dict) or not str(r.get("name", "")).strip():
            continue
        c = db.get(Client, id_) or Client(id=id_)
        c.name = str(r["name"]).strip()[:120]
        c.phone, c.email = str(r.get("phone", ""))[:60], str(r.get("email", ""))[:120]
        c.company, c.source = str(r.get("company", ""))[:120], str(r.get("source", ""))[:60]
        c.note, c.demo = str(r.get("note", ""))[:2000], bool(r.get("demo", False))
        c.kind = r.get("kind") if r.get("kind") in ("once", "regular") else "once"
        c.created_at, c.updated_at = int(r.get("createdAt") or now_ms()), int(r.get("updatedAt") or now_ms())
        db.add(c)
        n += 1
    db.flush()
    for id_, r in deals.items():
        if not ok_id(id_) or not isinstance(r, dict) or not db.get(Client, r.get("clientId", "")):
            continue
        stage = r.get("stage") if r.get("stage") in STAGE_NAMES else "lead"
        d = db.get(Deal, id_) or Deal(id=id_)
        d.client_id, d.title = r["clientId"], str(r.get("title", "Без названия"))[:160]
        d.amount, d.stage = max(0, int(r.get("amount") or 0)), stage
        d.next_date = str(r.get("nextDate") or "")[:10]
        d.address = str(r.get("address") or "")[:300]
        d.deadline = str(r.get("deadline") or "")[:10]
        d.description = str(r.get("description") or d.description or "")[:4000]
        d.closed_at = r.get("closedAt")
        rows = r.get("workers")  # в старых копиях исполнитель один: assigneeId
        rows = rows if isinstance(rows, list) else [{"id": r.get("assigneeId")}]
        rows = {w["id"]: w.get("doneAt") for w in rows
                if isinstance(w, dict) and isinstance(w.get("id"), str) and db.get(User, w["id"])}
        have = {w.user_id: w for w in d.workers}
        d.workers = [have.get(i) or DealWorker(user_id=i, added_at=now_ms() + n) for n, i in enumerate(rows)]
        for w in d.workers:
            w.done_at = rows[w.user_id] if isinstance(rows[w.user_id], int) else None
        d.created_at, d.updated_at = int(r.get("createdAt") or now_ms()), int(r.get("updatedAt") or now_ms())
        db.add(d)
        n += 1
    db.flush()
    for id_, r in acts.items():
        if not ok_id(id_) or not isinstance(r, dict) or not db.get(Client, r.get("clientId", "")):
            continue
        deal_id = r.get("dealId")
        if deal_id and not db.get(Deal, deal_id):
            deal_id = None
        a = db.get(Act, id_) or Act(id=id_)
        a.client_id, a.deal_id = r["clientId"], deal_id
        a.type = r.get("type") if r.get("type") in ("note", "call", "meet", "msg", "system") else "note"
        a.text, a.at = str(r.get("text", ""))[:4000], int(r.get("at") or now_ms())
        db.add(a)
        n += 1
    db.commit()
    return {"restored": n}


# ---------- примеры ----------
# deals: (название, сумма, стадия, след.контакт (дни), закрыта (дни назад), адрес, дедлайн (дни), описание)
DEMO = [
    {"name": "Айгуль Сыдыкова", "company": "Кофейня «Нан и кофе»", "phone": "+996 555 00 00 01",
     "email": "aigul@example.com", "source": "Instagram", "kind": "regular",
     "note": "Открывает вторую точку, нужна вся наружная реклама.",
     "deals": [("Световая вывеска на вторую точку", 85000, "offer", -2, None, "г. Бишкек, ул. Токтогула 120", 5,
                "Объёмные буквы «Нан и кофе», высота 40 см, тёплая подсветка. Крепление на композит.")],
     "acts": [("call", "Созвонились, обсудили размер вывески и подсветку.", -3),
              ("msg", "Отправила прайс в WhatsApp.", -2)]},
    {"name": "Бакыт Осмонов", "company": "ОсОО «Ала-Тоо Трейд»", "phone": "+996 555 00 00 02",
     "email": "bakyt@example.com", "source": "Рекомендация", "kind": "regular", "note": "",
     "deals": [("Баннеры для складов", 48000, "work", 0, None, "г. Бишкек, пр. Чуй 45, офис 3", 4,
                "4 баннера 3×2 м, плотность 440 г. Люверсы по краю через 50 см.\nМонтаж на забор, стремянка есть на месте."),
               ("Визитки, 500 шт.", 6000, "won", None, -5, "", None, "90×50 мм, бумага 300 г, матовая ламинация.")],
     "acts": [("meet", "Встреча в офисе клиента, согласовали макеты баннеров.", -6)]},
    {"name": "Нурлан Жумабеков", "company": "ИП Жумабеков", "phone": "+996 555 00 00 03",
     "email": "", "source": "Звонок", "kind": "once", "note": "",
     "deals": [("Наклейки на витрину", 12000, "lead", 3, None, "г. Бишкек, ул. Киевская 96", 7,
                "Плёнка с резкой по контуру, 2 витрины 1,5×2 м. Старую плёнку снять.")], "acts": []},
    {"name": "Элина Токтогулова", "company": "Студия йоги «Айла»", "phone": "+996 555 00 00 04",
     "email": "elina@example.com", "source": "Сайт", "kind": "once", "note": "Удобнее писать в мессенджер, чем звонить.",
     "deals": [("Буклеты и абонементы", 18000, "lead", -1, None, "г. Бишкек, ул. Раззакова 8", -1,
                "Буклет А4 в два сгиба, 300 шт. Абонементы 100 шт., 85×55 мм. Доставить в студию."),
               ("Ролл-ап 85×200", 9500, "lost", None, -12, "", None, "")],
     "acts": [("note", "Просила уточнить срок печати буклетов.", -1)]},
    {"name": "Данияр Эшматов", "company": "", "phone": "+996 555 00 00 05",
     "email": "", "source": "Рекомендация", "kind": "once", "note": "",
     "deals": [("Табличка с режимом работы", 3500, "won", None, -2, "г. Бишкек, мкр. Джал 15", None,
                "Пластик 30×40 см, УФ-печать, двусторонний скотч.")], "acts": []},
]


@admin.post("/api/demo")
def seed_demo(db: Session = Depends(get_session)):
    now = now_ms()
    day = lambda off: (datetime.now() + timedelta(days=off)).strftime("%Y-%m-%d") if off is not None else ""
    for i, p in enumerate(DEMO):
        c = Client(id=new_id(), name=p["name"], company=p["company"], phone=p["phone"],
                   email=p["email"], source=p["source"], kind=p["kind"], note=p["note"], demo=True,
                   created_at=now - (10 - i) * DAY_MS, updated_at=now)
        db.add(c)
        db.flush()
        for title, amount, stage, due, closed, address, deadline, text in p["deals"]:
            db.add(Deal(id=new_id(), client_id=c.id, title=title, amount=amount, stage=stage,
                        next_date=day(due), address=address, deadline=day(deadline), description=text,
                        closed_at=(now + closed * DAY_MS) if closed is not None else None,
                        created_at=now - 9 * DAY_MS, updated_at=now - i * 3_600_000))
        for t, text, off in p["acts"]:
            db.add(Act(id=new_id(), client_id=c.id, type=t, text=text, at=now + off * DAY_MS))
    db.commit()
    return {"ok": True}


@admin.delete("/api/demo")
def clear_demo(db: Session = Depends(get_session)):
    ids = [c.id for c in db.scalars(select(Client).where(Client.demo.is_(True)))]
    for cid in ids:
        delete_client(cid, db)
    return {"removed": len(ids)}


# ---------- подключение роутеров ----------
app.include_router(admin)
app.include_router(auth.public)
app.include_router(auth.me_router)
app.include_router(auth.users_router)
app.include_router(work.router)
app.include_router(photos.router)

# ---------- веб-интерфейс ----------
if WEB_DIR.is_dir():
    app.mount("/static", StaticFiles(directory=WEB_DIR), name="static")

    @app.get("/app.webmanifest", include_in_schema=False)
    def manifest():
        """Иконка «Заказы» на экране телефона."""
        return JSONResponse({
            "id": "/", "name": "Заказы", "short_name": "Заказы", "lang": "ru", "start_url": START_URL, "scope": "/",
            "display": "standalone", "background_color": "#f3f5f9", "theme_color": "#2557d6",
            "icons": [{"src": f"/icon-{n}.png", "sizes": f"{n}x{n}", "type": "image/png"} for n in (192, 512)],
        }, media_type="application/manifest+json", headers={"Cache-Control": "no-store"})

    @app.get("/icon-{size}.png", include_in_schema=False)
    def icon(size: int):
        if size not in (180, 192, 512):
            raise HTTPException(404, "Не найдено")
        return FileResponse(WEB_DIR / "icons" / f"icon-{size}.png")

    @app.get("/", include_in_schema=False)
    def index():
        return FileResponse(WEB_DIR / "index.html", headers={"Cache-Control": "no-cache"})

    @app.get("/work", include_in_schema=False)
    def work_page():
        return FileResponse(WEB_DIR / "work.html", headers={"Cache-Control": "no-cache"})
