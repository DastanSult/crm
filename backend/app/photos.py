"""Фото к заказам: макеты и детали от админа, фото готовой работы от сотрудника.
Файлы лежат рядом с базой в папке photos, в таблице photos — только кто и когда добавил."""
import io

from fastapi import APIRouter, Depends, HTTPException, Request
from fastapi.responses import FileResponse
from PIL import Image, ImageOps
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from . import schemas
from .auth import current_user
from .common import new_id, now_ms
from .db import DB_PATH, get_session
from .models import Deal, Photo, User
from .work import is_worker, photo_out, visible_to

PHOTO_DIR = DB_PATH.parent / "photos"
MAX_BYTES = 20 * 1024 * 1024
MAX_PIXELS = 50_000_000
MAX_PER_ORDER = 20
FULL_SIDE, THUMB_SIDE = 2400, 480

router = APIRouter(prefix="/api", tags=["photos"])


def _files(photo_id: str):
    return PHOTO_DIR / f"{photo_id}.jpg", PHOTO_DIR / f"{photo_id}_t.jpg"


def remove_files(photo_ids):
    """Вызывать после commit: если база откатится, файлы должны остаться."""
    for id_ in photo_ids:
        for f in _files(id_):
            f.unlink(missing_ok=True)


async def read_upload(request: Request) -> bytes:
    buf = bytearray()
    async for chunk in request.stream():
        buf += chunk
        if len(buf) > MAX_BYTES:
            raise HTTPException(413, "Фото слишком большое: до 20 МБ")
    if not buf:
        raise HTTPException(422, "Файл пустой")
    return bytes(buf)


def _open(raw: bytes) -> Image.Image:
    """Любая картинка превращается в обычный JPEG: поворот исправлен, геометка и прочие EXIF-данные убраны."""
    try:
        im = Image.open(io.BytesIO(raw), formats=("JPEG", "PNG", "WEBP"))
        im.draft("RGB", (FULL_SIDE, FULL_SIDE))  # большой JPEG сразу читается уменьшенным, чтобы не съесть память
        if im.width * im.height > MAX_PIXELS:
            raise HTTPException(413, "У картинки слишком большое разрешение. Уменьшите её и попробуйте снова")
        icc = im.info.get("icc_profile") if im.mode == "RGB" else None
        im = ImageOps.exif_transpose(im)
        if im.mode in ("RGBA", "LA", "PA") or "transparency" in im.info:
            im = im.convert("RGBA")
            white = Image.new("RGBA", im.size, "white")
            im = Image.alpha_composite(white, im)
        im = im.convert("RGB")
        im.info = {"icc_profile": icc} if icc else {}
        return im
    except HTTPException:
        raise
    except Image.DecompressionBombError:
        raise HTTPException(413, "У картинки слишком большое разрешение. Уменьшите её и попробуйте снова")
    except Exception:
        raise HTTPException(422, "Не получилось открыть фото. Подойдут JPG, PNG или WebP")


def _save(im: Image.Image, path, side: int, quality: int):
    copy = im.copy()
    copy.thumbnail((side, side))
    copy.save(path, "JPEG", quality=quality, optimize=True, icc_profile=im.info.get("icc_profile"))


def _order(db: Session, id_: str, me: User) -> Deal:
    """Админу доступен любой заказ, сотруднику — только те, что он видит в своём списке."""
    stmt = select(Deal).where(Deal.id == id_)
    if me.role != "admin":
        stmt = stmt.where(visible_to(me))
    d = db.scalar(stmt)
    if not d:
        raise HTTPException(404, "Заказ не найден")
    return d


@router.post("/orders/{id}/photos", response_model=schemas.PhotoOut, status_code=201)
def add_photo(id: str, me: User = Depends(current_user), db: Session = Depends(get_session),
              raw: bytes = Depends(read_upload)):
    """Тело запроса — сам файл картинки."""
    d = _order(db, id, me)
    if me.role != "admin" and not is_worker(d, me):
        raise HTTPException(403, "Сначала возьмите заказ в работу")
    if (db.scalar(select(func.count()).select_from(Photo).where(Photo.deal_id == id)) or 0) >= MAX_PER_ORDER:
        raise HTTPException(409, f"В заказе уже {MAX_PER_ORDER} фото, больше нельзя")
    im = _open(raw)
    p = Photo(id=new_id(), deal_id=d.id, author_id=me.id, author_name=me.name, created_at=now_ms())
    PHOTO_DIR.mkdir(parents=True, exist_ok=True)
    full, thumb = _files(p.id)
    try:
        _save(im, full, FULL_SIDE, 88)
        _save(im, thumb, THUMB_SIDE, 80)
        db.add(p)
        db.commit()
    except Exception:
        remove_files([p.id])
        raise
    return photo_out(p)


def _photo(db: Session, id_: str, me: User) -> tuple[Photo, Deal]:
    p = db.get(Photo, id_)
    if not p:
        raise HTTPException(404, "Фото не найдено")
    return p, _order(db, p.deal_id, me)


@router.get("/photos/{id}")
def get_photo(id: str, thumb: bool = False, me: User = Depends(current_user), db: Session = Depends(get_session)):
    p, _ = _photo(db, id, me)
    path = _files(p.id)[1 if thumb else 0]
    if not path.is_file():
        raise HTTPException(404, "Файл фото не найден")
    return FileResponse(path, media_type="image/jpeg", headers={
        "Cache-Control": "private, max-age=31536000, immutable", "X-Content-Type-Options": "nosniff"})


@router.delete("/photos/{id}", status_code=204)
def delete_photo(id: str, me: User = Depends(current_user), db: Session = Depends(get_session)):
    p, d = _photo(db, id, me)
    if me.role != "admin" and (p.author_id != me.id or not is_worker(d, me)):
        raise HTTPException(403, "Удалить можно только своё фото")
    db.delete(p)
    db.commit()
    remove_files([p.id])
