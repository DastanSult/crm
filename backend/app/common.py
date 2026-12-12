"""Общие константы и мелкие помощники (чтобы модули не импортировали друг друга по кругу)."""
import secrets
import time

from sqlalchemy.orm import Session

from .models import Act

STAGE_NAMES = {
    "lead": "Новые",
    "work": "В работе",
    "offer": "Предложение",
    "won": "Выполнено",
    "lost": "Отменено",
}
OPEN_STAGES = {"lead", "work", "offer"}
# какие неназначенные заказы видят сотрудники и могут взять
POOL_STAGES = {"lead", "work"}
DAY_MS = 86_400_000


def now_ms() -> int:
    return int(time.time() * 1000)


def new_id() -> str:
    return format(now_ms(), "x") + secrets.token_hex(3)


def log_act(db: Session, client_id: str, deal_id, type_: str, text: str, at: int | None = None):
    db.add(Act(id=new_id(), client_id=client_id, deal_id=deal_id, type=type_, text=text, at=at or now_ms()))
