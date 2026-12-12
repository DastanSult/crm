@echo off
chcp 65001 >nul
cd /d "%~dp0backend"
if not exist .venv (
  echo Создаю окружение Python ^(один раз^)...
  python -m venv .venv
  .venv\Scripts\pip install -q --upgrade pip
  .venv\Scripts\pip install -q -r requirements.txt
)
echo.
echo Веб-версия: http://localhost:8000
echo Для телефона используйте IP компьютера из команды ipconfig, порт 8000
echo Остановить: Ctrl+C
echo.
.venv\Scripts\python -m uvicorn app.main:app --host 0.0.0.0 --port 8000
