"""Pydantic-схемы. Имена полей в JSON — camelCase (как в вебе и мобильном клиенте)."""
import re
from typing import Literal, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator

Stage = Literal["lead", "work", "offer", "won", "lost"]
ActType = Literal["note", "call", "meet", "msg", "system"]
ClientKind = Literal["once", "regular"]  # одноразовый / постоянный
DATE_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")


class ClientIn(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    phone: str = Field(default="", max_length=60)
    email: str = Field(default="", max_length=120)
    company: str = Field(default="", max_length=120)
    source: str = Field(default="", max_length=60)
    kind: ClientKind = "once"
    note: str = Field(default="", max_length=2000)
    demo: bool = False

    @field_validator("name")
    @classmethod
    def _name(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("Укажите имя клиента")
        return v


class ClientOut(ClientIn):
    model_config = ConfigDict(populate_by_name=True)
    id: str
    createdAt: int = 0
    updatedAt: int = 0


class DealIn(BaseModel):
    clientId: str
    title: str = Field(min_length=1, max_length=160)
    amount: int = Field(default=0, ge=0)
    stage: Stage = "lead"
    nextDate: str = ""
    address: str = Field(default="", max_length=300)
    deadline: str = ""
    assigneeIds: Optional[list[str]] = Field(default=None, max_length=50)  # исполнители; None = не менять
    assigneeId: Optional[str] = None  # старые версии приложения знают только одного исполнителя
    # None = поле не прислали (старая версия приложения): описание в базе не трогаем
    description: Optional[str] = Field(default=None, max_length=4000)

    @field_validator("title")
    @classmethod
    def _title(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("Укажите название заказа")
        return v

    @field_validator("nextDate", "deadline")
    @classmethod
    def _date(cls, v: str) -> str:
        if v and not DATE_RE.match(v):
            raise ValueError("Дата должна быть в формате ГГГГ-ММ-ДД")
        return v


class PhotoOut(BaseModel):
    id: str
    authorId: str = ""
    author: str = ""
    createdAt: int = 0


class WorkerOut(BaseModel):
    id: str
    doneAt: Optional[int] = None  # когда отметил свою часть готовой


class DealOut(DealIn):
    id: str
    assigneeIds: list[str] = []
    workers: list[WorkerOut] = []
    description: str = ""
    photos: list[PhotoOut] = []
    closedAt: Optional[int] = None
    createdAt: int = 0
    updatedAt: int = 0


class MoveIn(BaseModel):
    stage: Stage


class ActIn(BaseModel):
    clientId: str
    dealId: Optional[str] = None
    type: ActType = "note"
    text: str = Field(min_length=1, max_length=4000)
    at: Optional[int] = None


class ActOut(BaseModel):
    id: str
    clientId: str
    dealId: Optional[str] = None
    type: str
    text: str
    at: int


class AllOut(BaseModel):
    clients: list[ClientOut]
    deals: list[DealOut]
    acts: list[ActOut]


# ---------- пользователи и вход ----------
Role = Literal["admin", "employee"]


def _clean_login(v: str) -> str:
    v = v.strip().lower()
    if not (3 <= len(v) <= 40) or any(ch.isspace() for ch in v):
        raise ValueError("Логин: 3–40 символов без пробелов")
    return v


class UserCreate(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    login: str
    password: str = Field(min_length=6, max_length=100)
    role: Role = "employee"
    active: bool = True

    @field_validator("login")
    @classmethod
    def _login(cls, v: str) -> str:
        return _clean_login(v)

    @field_validator("name")
    @classmethod
    def _name(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("Укажите имя")
        return v


class UserUpdate(BaseModel):
    name: str = Field(min_length=1, max_length=120)
    login: str
    password: Optional[str] = Field(default=None, max_length=100)
    role: Role = "employee"
    active: bool = True

    @field_validator("login")
    @classmethod
    def _login(cls, v: str) -> str:
        return _clean_login(v)

    @field_validator("password")
    @classmethod
    def _pw(cls, v):
        if v in (None, ""):
            return None
        if len(v) < 6:
            raise ValueError("Пароль: минимум 6 символов")
        return v

    @field_validator("name")
    @classmethod
    def _name(cls, v: str) -> str:
        v = v.strip()
        if not v:
            raise ValueError("Укажите имя")
        return v


class UserOut(BaseModel):
    id: str
    name: str
    login: str
    role: str
    active: bool
    createdAt: int = 0


class LoginIn(BaseModel):
    login: str = Field(max_length=60)
    password: str = Field(max_length=100)


class LoginOut(BaseModel):
    token: str
    user: UserOut


class PasswordChange(BaseModel):
    old: str = Field(max_length=100)
    new: str = Field(min_length=6, max_length=100)


# ---------- сотрудник ----------
class TeamMember(BaseModel):
    name: str
    done: bool = False
    me: bool = False


class WorkOrder(BaseModel):
    id: str
    title: str
    description: str = ""
    address: str = ""
    deadline: str = ""
    stage: str
    stageName: str
    mine: bool
    myDone: bool = False  # свою часть я уже отметил
    team: list[TeamMember] = []
    assigneeName: str = ""  # все исполнители одной строкой (для старых версий приложения)
    clientName: str = ""
    clientPhone: str = ""
    clientCompany: str = ""
    photos: list[PhotoOut] = []
    closedAt: Optional[int] = None
