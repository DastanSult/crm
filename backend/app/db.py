import os
from pathlib import Path

from sqlalchemy import create_engine, event
from sqlalchemy.orm import DeclarativeBase, sessionmaker

BASE_DIR = Path(__file__).resolve().parent.parent
DB_PATH = Path(os.environ.get("CRM_DB", BASE_DIR / "data" / "crm.db"))
DB_PATH.parent.mkdir(parents=True, exist_ok=True)

engine = create_engine(
    f"sqlite:///{DB_PATH}",
    connect_args={"check_same_thread": False},
)


@event.listens_for(engine, "connect")
def _sqlite_pragmas(dbapi_conn, _record):
    cur = dbapi_conn.cursor()
    cur.execute("PRAGMA foreign_keys=ON")
    cur.execute("PRAGMA journal_mode=WAL")
    cur.close()


SessionLocal = sessionmaker(bind=engine, autoflush=False, expire_on_commit=False)


class Base(DeclarativeBase):
    pass


def get_session():
    s = SessionLocal()
    try:
        yield s
    finally:
        s.close()


# Новые колонки для уже существующих баз: create_all их не добавляет, поэтому ALTER TABLE.
# Чтобы добавить поле: допишите его в модель и сюда.
COLUMN_MIGRATIONS = {
    "clients": [("kind", "VARCHAR(8) NOT NULL DEFAULT 'once'")],
    "deals": [
        ("address", "VARCHAR(300) NOT NULL DEFAULT ''"),
        ("deadline", "VARCHAR(10) NOT NULL DEFAULT ''"),
        ("description", "TEXT NOT NULL DEFAULT ''"),
    ],
}


def migrate(eng=None):
    from sqlalchemy import inspect, text

    eng = eng or engine
    insp = inspect(eng)
    with eng.begin() as conn:
        # До версии 1.4 исполнитель был один, в колонке deals.assignee_id. Переносим его в deal_workers
        # и очищаем колонку, чтобы повторный запуск не вернул тех, кого потом сняли с заказа.
        if insp.has_table("deals") and "assignee_id" in {c["name"] for c in insp.get_columns("deals")}:
            Base.metadata.tables["deal_workers"].create(conn, checkfirst=True)
            conn.execute(text(
                "INSERT OR IGNORE INTO deal_workers (deal_id, user_id, added_at, done_at) "
                "SELECT id, assignee_id, created_at, CASE WHEN stage = 'won' THEN closed_at END "
                "FROM deals WHERE assignee_id IS NOT NULL AND assignee_id != ''"))
            conn.execute(text("UPDATE deals SET assignee_id = NULL WHERE assignee_id IS NOT NULL"))
        for table, cols in COLUMN_MIGRATIONS.items():
            if not insp.has_table(table):
                continue
            have = {c["name"] for c in insp.get_columns(table)}
            for name, ddl in cols:
                if name not in have:
                    conn.execute(text(f"ALTER TABLE {table} ADD COLUMN {name} {ddl}"))
