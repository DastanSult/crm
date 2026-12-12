"""Заказы для сотрудников: видят свободные и свои, могут взять в работу, отметить «сделал» или отказаться.
Описание заказа и фото сотрудник видит; суммы, заметки и история клиентов ему не отдаются."""
from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy import or_, select, update
from sqlalchemy.orm import Session

from . import schemas
from .auth import current_user
from .common import DAY_MS, OPEN_STAGES, POOL_STAGES, STAGE_NAMES, log_act, now_ms
from .db import get_session
from .models import Client, Deal, Photo, User

router = APIRouter(prefix="/api/work", tags=["work"])
DONE_VISIBLE_DAYS = 14


def photo_out(p: Photo) -> schemas.PhotoOut:
    return schemas.PhotoOut(id=p.id, authorId=p.author_id, author=p.author_name or "", createdAt=p.created_at or 0)


def _to_work_order(d: Deal, me: User, clients: dict, names: dict) -> schemas.WorkOrder:
    c = clients.get(d.client_id)
    return schemas.WorkOrder(
        id=d.id, title=d.title, description=d.description or "", address=d.address or "", deadline=d.deadline or "",
        stage=d.stage, stageName=STAGE_NAMES.get(d.stage, d.stage), mine=d.assignee_id == me.id,
        assigneeName=names.get(d.assignee_id, "") if d.assignee_id else "",
        clientName=c.name if c else "", clientPhone=(c.phone or "") if c else "",
        clientCompany=(c.company or "") if c else "", closedAt=d.closed_at,
        photos=[photo_out(p) for p in d.photos],
    )


def visible_to(me: User):
    """Какие заказы видит сотрудник: свободные, свои открытые и свои недавно выполненные."""
    since = now_ms() - DONE_VISIBLE_DAYS * DAY_MS
    return or_(
        (Deal.assignee_id.is_(None)) & (Deal.stage.in_(POOL_STAGES)),
        (Deal.assignee_id == me.id) & (Deal.stage.in_(OPEN_STAGES)),
        (Deal.assignee_id == me.id) & (Deal.stage == "won") & (Deal.closed_at >= since),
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


@router.post("/orders/{id}/take", response_model=schemas.WorkOrder)
def take(id: str, me: User = Depends(current_user), db: Session = Depends(get_session)):
    d = _get_deal(db, id)
    if d.assignee_id == me.id and d.stage in OPEN_STAGES:
        # уже мой: «взял» делает его рабочим, если он ещё не в работе
        if d.stage != "work":
            d.stage, d.updated_at = "work", now_ms()
            log_act(db, d.client_id, d.id, "system", f"Заказ «{d.title}»: взял в работу — {me.name}")
            db.commit()
        return _respond(db, d, me)
    if d.stage not in POOL_STAGES:
        raise HTTPException(409, "Этот заказ сейчас недоступен")
    # атомарно: если двое нажали одновременно, достанется только одному
    res = db.execute(
        update(Deal)
        .where(Deal.id == id, Deal.assignee_id.is_(None), Deal.stage.in_(POOL_STAGES))
        .values(assignee_id=me.id, stage="work", updated_at=now_ms())
    )
    if res.rowcount == 0:
        db.rollback()
        raise HTTPException(409, "Заказ уже взял другой сотрудник")
    log_act(db, d.client_id, d.id, "system", f"Заказ «{d.title}»: взял в работу — {me.name}")
    db.commit()
    return _respond(db, d, me)


def _own_open(db: Session, id_: str, me: User) -> Deal:
    d = _get_deal(db, id_)
    if d.assignee_id != me.id:
        raise HTTPException(403, "Это не ваш заказ")
    if d.stage not in OPEN_STAGES:
        raise HTTPException(409, "Заказ уже закрыт")
    return d


@router.post("/orders/{id}/done", response_model=schemas.WorkOrder)
def done(id: str, me: User = Depends(current_user), db: Session = Depends(get_session)):
    d = _own_open(db, id, me)
    d.stage, d.closed_at, d.updated_at = "won", now_ms(), now_ms()
    log_act(db, d.client_id, d.id, "system", f"Заказ «{d.title}»: выполнено — {me.name}")
    db.commit()
    return _respond(db, d, me)


@router.post("/orders/{id}/release", response_model=schemas.WorkOrder)
def release(id: str, me: User = Depends(current_user), db: Session = Depends(get_session)):
    d = _own_open(db, id, me)
    d.assignee_id, d.stage, d.updated_at = None, "lead", now_ms()
    log_act(db, d.client_id, d.id, "system", f"Заказ «{d.title}»: {me.name} отказался, заказ снова свободен")
    db.commit()
    return _respond(db, d, me)
