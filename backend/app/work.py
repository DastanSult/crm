"""Заказы для сотрудников: видят свободные, свои и те, к которым можно присоединиться.
Исполнителей у заказа может быть несколько: каждый отмечает свою часть, заказ закрывается, когда готовы все.
Описание заказа и фото сотрудник видит; суммы, заметки и история клиентов ему не отдаются."""
from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import delete, exists, or_, select, update
from sqlalchemy.dialects.sqlite import insert
from sqlalchemy.orm import Session

from . import schemas
from .auth import current_user
from .common import DAY_MS, OPEN_STAGES, POOL_STAGES, STAGE_NAMES, log_act, now_ms
from .db import get_session
from .models import Client, Deal, DealWorker, Photo, User

router = APIRouter(prefix="/api/work", tags=["work"])
DONE_VISIBLE_DAYS = 14


def photo_out(p: Photo) -> schemas.PhotoOut:
    return schemas.PhotoOut(id=p.id, authorId=p.author_id, author=p.author_name or "", createdAt=p.created_at or 0)


def is_worker(d: Deal, u: User) -> bool:
    return any(w.user_id == u.id for w in d.workers)


def _to_work_order(d: Deal, me: User, clients: dict, names: dict) -> schemas.WorkOrder:
    c = clients.get(d.client_id)
    team = [schemas.TeamMember(name=names[w.user_id], done=w.done_at is not None, me=w.user_id == me.id)
            for w in d.workers if w.user_id in names]
    return schemas.WorkOrder(
        id=d.id, title=d.title, description=d.description or "", address=d.address or "", deadline=d.deadline or "",
        stage=d.stage, stageName=STAGE_NAMES.get(d.stage, d.stage), mine=is_worker(d, me),
        myDone=any(t.me and t.done for t in team), team=team, assigneeName=", ".join(t.name for t in team),
        clientName=c.name if c else "", clientPhone=(c.phone or "") if c else "",
        clientCompany=(c.company or "") if c else "", closedAt=d.closed_at,
        photos=[photo_out(p) for p in d.photos],
    )


def visible_to(me: User):
    """Какие заказы видит сотрудник: свободные и взятые другими (можно присоединиться),
    свои открытые и свои недавно выполненные."""
    since = now_ms() - DONE_VISIBLE_DAYS * DAY_MS
    mine = exists().where(DealWorker.deal_id == Deal.id, DealWorker.user_id == me.id)
    return or_(
        Deal.stage.in_(POOL_STAGES),
        mine & Deal.stage.in_(OPEN_STAGES),
        mine & (Deal.stage == "won") & (Deal.closed_at >= since),
    )


def _maps(db: Session):
    clients = {c.id: c for c in db.scalars(select(Client))}
    names = {u.id: u.name for u in db.scalars(select(User))}
    return clients, names


@router.get("/orders", response_model=list[schemas.WorkOrder])
def my_orders(me: User = Depends(current_user), db: Session = Depends(get_session)):
    deals = list(db.scalars(select(Deal).where(visible_to(me))))
    deals.sort(key=lambda d: (d.deadline or "9999-99-99", -(d.updated_at or 0)))
    clients, names = _maps(db)
    return [_to_work_order(d, me, clients, names) for d in deals]


def _get_deal(db: Session, id_: str) -> Deal:
    d = db.get(Deal, id_)
    if not d:
        raise HTTPException(404, "Заказ не найден")
    return d


def _respond(db: Session, d: Deal, me: User) -> schemas.WorkOrder:
    db.refresh(d)
    clients, names = _maps(db)
    return _to_work_order(d, me, clients, names)


def _names(db: Session, deal_id: str, *where) -> list[str]:
    return list(db.scalars(select(User.name).join(DealWorker, DealWorker.user_id == User.id)
                           .where(DealWorker.deal_id == deal_id, *where)
                           .order_by(DealWorker.added_at, DealWorker.user_id)))


def _me_in(id_: str, me: User):
    return (DealWorker.deal_id == id_) & (DealWorker.user_id == me.id)


# Ниже каждый запрос начинается с записи в базу: SQLite пускает пишущих по одному,
# поэтому двое, нажавшие кнопку одновременно, видят изменения друг друга.

@router.post("/orders/{id}/take", response_model=schemas.WorkOrder)
def take(id: str, me: User = Depends(current_user), db: Session = Depends(get_session)):
    """Взять свободный заказ, присоединиться к взятому или вернуть себе свою часть в работу."""
    d = _get_deal(db, id)
    # своё можно взять из любой открытой стадии, чужое и свободное — только из видимых всем
    allowed = OPEN_STAGES if is_worker(d, me) else POOL_STAGES
    was = d.stage
    if db.execute(update(Deal).where(Deal.id == id, Deal.stage.in_(allowed))
                  .values(stage="work", updated_at=now_ms())).rowcount == 0:
        db.rollback()
        raise HTTPException(409, "Этот заказ сейчас недоступен")
    others = _names(db, id, DealWorker.user_id != me.id)
    joined = db.execute(insert(DealWorker).values(deal_id=id, user_id=me.id, added_at=now_ms())
                        .on_conflict_do_nothing()).rowcount
    again = 0 if joined else db.execute(update(DealWorker).where(_me_in(id, me), DealWorker.done_at.is_not(None))
                                        .values(done_at=None)).rowcount
    if joined and others:
        what = f"присоединился — {me.name}. Исполнители: {', '.join(others + [me.name])}"
    elif again:
        what = f"{me.name} снова работает над своей частью"
    elif joined or was != "work":
        what = f"взял в работу — {me.name}"
    else:
        what = ""  # повторное нажатие
    if what:
        log_act(db, d.client_id, d.id, "system", f"Заказ «{d.title}»: {what}")
    db.commit()
    return _respond(db, d, me)


def _own_open(db: Session, id_: str, me: User) -> Deal:
    d = _get_deal(db, id_)
    if not is_worker(d, me):
        raise HTTPException(403, "Это не ваш заказ")
    if d.stage not in OPEN_STAGES:
        raise HTTPException(409, "Заказ уже закрыт")
    return d


@router.post("/orders/{id}/done", response_model=schemas.WorkOrder)
def done(id: str, me: User = Depends(current_user), db: Session = Depends(get_session)):
    """Отметить свою часть. Последний из исполнителей закрывает заказ."""
    d = _own_open(db, id, me)
    if db.execute(update(DealWorker).where(_me_in(id, me), DealWorker.done_at.is_(None))
                  .values(done_at=now_ms())).rowcount == 0:
        db.rollback()
        raise HTTPException(409, "Вы уже отметили свою часть")
    # отключённого сотрудника не ждём: он уже не войдёт и ничего не отметит
    waiting = _names(db, id, DealWorker.done_at.is_(None), User.active.is_(True))
    if waiting:
        d.updated_at = now_ms()
        what = f"{me.name} — своя часть готова, ещё работают: {', '.join(waiting)}"
    else:
        d.stage, d.closed_at, d.updated_at = "won", now_ms(), now_ms()
        what = f"выполнено — {', '.join(_names(db, id, DealWorker.done_at.is_not(None)))}"
    log_act(db, d.client_id, d.id, "system", f"Заказ «{d.title}»: {what}")
    db.commit()
    return _respond(db, d, me)


@router.post("/orders/{id}/release", response_model=schemas.WorkOrder)
def release(id: str, me: User = Depends(current_user), db: Session = Depends(get_session)):
    """Отказаться. Если других исполнителей нет, заказ снова свободен."""
    d = _own_open(db, id, me)
    db.execute(delete(DealWorker).where(_me_in(id, me)))
    left = _names(db, id)
    d.updated_at = now_ms()
    if left:
        what = f"{me.name} отказался, остались: {', '.join(left)}"
    else:
        d.stage = "lead"
        what = f"{me.name} отказался, заказ снова свободен"
    log_act(db, d.client_id, d.id, "system", f"Заказ «{d.title}»: {what}")
    db.commit()
    return _respond(db, d, me)
