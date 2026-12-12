#!/usr/bin/env bash
# Запуск Мини CRM: сервер + веб-интерфейс. Первый запуск сам создаст окружение.
set -e
cd "$(dirname "$0")/backend"

# сломанное окружение от прошлой неудачной попытки удаляем
[ -d .venv ] && [ ! -x .venv/bin/pip ] && rm -rf .venv

if [ ! -d .venv ]; then
  echo "Создаю окружение Python (один раз)…"
  if ! python3 -m venv .venv >/dev/null 2>&1 || [ ! -x .venv/bin/pip ]; then
    rm -rf .venv
    echo
    echo "Не удалось создать окружение: не установлен пакет venv."
    echo "Выполните один раз:"
    echo "    sudo apt install python3-venv"
    echo "и снова запустите: bash run.sh"
    exit 1
  fi
  .venv/bin/pip install -q --upgrade pip
fi
# библиотеки ставим при первом запуске и после обновления проекта, если список изменился
if ! cmp -s requirements.txt .venv/requirements.txt; then
  echo "Устанавливаю библиотеки…"
  .venv/bin/pip install -q -r requirements.txt
  cp requirements.txt .venv/requirements.txt
fi

HOST="${HOST:-0.0.0.0}"   # 127.0.0.1 — только этот компьютер, без доступа с телефона
PORT="${PORT:-8000}"

LAN_IP="$( (hostname -I 2>/dev/null | awk '{print $1}') || true )"
echo
echo "Админка (веб):    http://localhost:$PORT"
[ -n "$LAN_IP" ] && [ "$HOST" = "0.0.0.0" ] && {
  echo "Приложение:        http://$LAN_IP:$PORT   (адрес сервера при входе)"
  echo "Сотрудникам в браузере телефона: http://$LAN_IP:$PORT/work"
}
echo "База данных:       $(pwd)/data/crm.db"
echo "Остановить:        Ctrl+C"
echo

exec .venv/bin/python -m uvicorn app.main:app --host "$HOST" --port "$PORT"
