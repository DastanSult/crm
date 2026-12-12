#!/usr/bin/env bash
# Собирает приложение для Android и кладёт его туда, откуда сервер отдаёт его сотрудникам:
#   http://IP-компьютера:8000/app.apk  (ссылка есть и на странице /work)
# Адрес сервера сразу вшивается в приложение (свой: SERVER_URL=http://... bash build_apk.sh).
set -e
cd "$(dirname "$0")"
. ./env.sh
command -v flutter >/dev/null || { echo "Flutter не найден (ожидался в ~/.local/opt/flutter)."; exit 1; }
[ -f android/app/src/main/AndroidManifest.xml ] || bash setup.sh
[ -n "$SERVER_URL" ] || SERVER_URL="http://$(lan_ip):8000"
echo "Адрес сервера в приложении: $SERVER_URL"
flutter pub get >/dev/null
flutter build apk --release --dart-define=SERVER_URL="$SERVER_URL"
mkdir -p ../downloads
cp build/app/outputs/flutter-apk/app-release.apk ../downloads/minicrm.apk
echo
echo "Готово: downloads/minicrm.apk ($(du -h ../downloads/minicrm.apk | cut -f1))"
echo "Сотрудники скачивают его с телефона: $SERVER_URL/app.apk"
echo "При установке Android попросит разрешить установку из этого источника — это нормально."
