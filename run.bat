@echo off
chcp 65001 >nul
cd /d "%~dp0backend"
if not exist .venv (
  echo Создаю окружение Python ^(один раз^)...
  python -m venv .venv
  .venv\Scripts\python -m pip install -q --upgrade pip
)
fc /b requirements.txt .venv\requirements.txt >nul 2>&1
if errorlevel 1 (
  echo Устанавливаю библиотеки...
  .venv\Scripts\python -m pip install -q -r requirements.txt && copy /y requirements.txt .venv\requirements.txt >nul
)
echo.
echo Веб-версия: http://localhost:8000
echo Для телефона используйте IP компьютера из команды ipconfig, порт 8000
echo Остановить: Ctrl+C
echo.
.venv\Scripts\python -m uvicorn app.main:app --host 0.0.0.0 --port 8000
