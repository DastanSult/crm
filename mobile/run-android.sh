#!/usr/bin/env bash
# Запуск приложения Мини CRM на подключённом Android-телефоне (USB, «Отладка по USB» включена).
# Аргументы передаются flutter run, например: bash run-android.sh --release
# Свой адрес сервера: SERVER_URL=http://192.168.1.5:8000 bash run-android.sh
set -e
cd "$(dirname "$0")"
. ./env.sh
command -v flutter >/dev/null || { echo "Flutter не найден (ожидался в ~/.local/opt/flutter)."; exit 1; }

# первый запуск: создаём Android-часть
[ -f android/app/src/main/AndroidManifest.xml ] || bash setup.sh

adb start-server >/dev/null 2>&1 || true
DEVICE=$(adb devices | awk 'NR>1 && $2=="device"{print $1; exit}')
if [ -z "$DEVICE" ]; then
  echo "Телефон не найден. Состояние adb:"; adb devices
  echo "Проверьте кабель, «Отладку по USB» и разрешение на экране телефона."
  echo "Если видно 'no permissions' — udev-правило, см. finance-employees/employee-mobile/README.md."
  exit 1
fi

[ -n "$SERVER_URL" ] || SERVER_URL="http://$(lan_ip):8000"
echo "Телефон: $DEVICE"
echo "Адрес сервера в приложении: $SERVER_URL"
if ! python3 -c "import urllib.request,sys;urllib.request.urlopen(sys.argv[1]+'/api/health',timeout=3)" "$SERVER_URL" 2>/dev/null; then
  echo
  echo "Внимание: сервер CRM не отвечает по $SERVER_URL."
  echo "Запустите его в другом окне терминала:  cd ~/\"Dastan CRM/crm\" && bash run.sh"
  echo
fi
flutter pub get >/dev/null
exec flutter run -d "$DEVICE" --dart-define=SERVER_URL="$SERVER_URL" "$@"
