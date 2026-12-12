#!/usr/bin/env bash
# Один раз (run-android.sh вызывает его сам): создаёт Android-часть Flutter, задаёт название «Мини CRM»,
# разрешает интернет, http в локальной сети, звонки и открытие карт.
set -e
cd "$(dirname "$0")"
. ./env.sh
command -v flutter >/dev/null || { echo "Flutter не найден (ожидался в ~/.local/opt/flutter)."; exit 1; }

flutter create . --project-name minicrm --org kg.dastan --platforms android
flutter pub get

python3 - <<'PY'
import re
p = "android/app/src/main/AndroidManifest.xml"
s = open(p, encoding="utf-8").read()
if "android.permission.INTERNET" not in s:
    s = s.replace("<application", '<uses-permission android:name="android.permission.INTERNET"/>\n    <application', 1)
if "usesCleartextTraffic" not in s:
    s = s.replace("<application", '<application android:usesCleartextTraffic="true"', 1)
s = re.sub(r'android:label="[^"]*"', 'android:label="Мини CRM"', s, count=1)
intents = """        <intent><action android:name="android.intent.action.DIAL"/><data android:scheme="tel"/></intent>
        <intent><action android:name="android.intent.action.VIEW"/><data android:scheme="tel"/></intent>
        <intent><action android:name="android.intent.action.VIEW"/><data android:scheme="https"/></intent>
"""
if 'android:scheme="tel"' not in s:
    if "</queries>" in s:
        s = s.replace("</queries>", intents + "    </queries>", 1)
    else:
        s = s.replace("</manifest>", "    <queries>\n" + intents + "    </queries>\n</manifest>", 1)
open(p, "w", encoding="utf-8").write(s)
print("AndroidManifest.xml настроен")
PY
echo "Готово. Запуск на телефоне: bash run-android.sh"
