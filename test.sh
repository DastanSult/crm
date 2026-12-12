#!/usr/bin/env bash
# Тесты бэкенда
set -e
cd "$(dirname "$0")/backend"
[ -x .venv/bin/pip ] || { rm -rf .venv; python3 -m venv .venv || { echo "Нужен: sudo apt install python3-venv"; exit 1; }; .venv/bin/pip install -q -r requirements.txt; }
.venv/bin/python -m pytest -q
