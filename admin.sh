#!/usr/bin/env bash
# Служебные команды: список пользователей, создание админа / сброс пароля.
#   bash admin.sh users
#   bash admin.sh admin ЛОГИН ПАРОЛЬ [ИМЯ]
cd "$(dirname "$0")/backend" || exit 1
[ -x .venv/bin/python ] || { echo "Сначала один раз запустите: bash run.sh"; exit 1; }
exec .venv/bin/python -m app.cli "$@"
