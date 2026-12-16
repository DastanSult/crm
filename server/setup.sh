#!/usr/bin/env bash
# CRM и «Зарплаты» на сервере: ставит, запускает и обновляет всё одной командой.
#
#   bash setup.sh           поставить и запустить (или перезапустить)
#   bash setup.sh update    забрать новую версию с GitHub и перезапустить
#   bash setup.sh links     показать ссылки-ключи для владельца и сотрудников
#   bash setup.sh owner     новый логин и пароль владельца
#   bash setup.sh newkey    сменить ссылку-ключ (старая перестанет работать у всех)
#   bash setup.sh stop      остановить
#   bash setup.sh local     проверка на своём компьютере без домена
set -euo pipefail
cd "$(dirname "$0")"
SERVER_DIR="$PWD"
CRM_DIR="$(cd .. && pwd)"
SALARY_DIR="$(cd ../.. && pwd)/finance-employees"
ENV_FILE="$SERVER_DIR/.env"
export CADDYFILE_SUM; CADDYFILE_SUM="$(cksum < Caddyfile | cut -d' ' -f1)"   # изменился Caddyfile — «вход» перезапустится
APP_UID=10001   # под этим пользователем программы работают внутри контейнеров

say()  { printf '%s\n' "$*"; }
die()  { printf '\nОшибка: %s\n' "$*" >&2; exit 1; }
env_get() { [ -f "$ENV_FILE" ] && sed -n "s/^$1=//p" "$ENV_FILE" | tail -1 || true; }
new_key() { od -An -tx1 -N16 /dev/urandom | tr -d ' \n'; }

dc() {
  if [ "$(env_get MODE)" = local ]; then
    docker compose -f compose.yaml -f compose.local.yaml "$@"
  else
    docker compose -f compose.yaml "$@"
  fi
}

install_docker() {
  docker compose version >/dev/null 2>&1 && return
  command -v apt-get >/dev/null || die "не найден Docker. Установите Docker и запустите снова."
  [ "$(id -u)" = 0 ] || die "для установки Docker запустите от root: sudo bash setup.sh"
  say "Ставлю Docker (один раз, пару минут)…"
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq git docker.io docker-buildx docker-compose-v2 >/dev/null
}

get_salary() {
  [ -f "$SALARY_DIR/Dockerfile" ] && return
  [ -d "$SALARY_DIR" ] && die "в $SALARY_DIR старая версия. Обновите её: git -C $SALARY_DIR pull"
  say "Скачиваю «Зарплаты»…"
  git clone -q https://github.com/DastanSult/finance-employees.git "$SALARY_DIR"
}

write_env() {   # режим, адрес CRM, адрес «Зарплат», хвост cookie, домен, ключ
  umask 077
  cat > "$ENV_FILE" <<ENV
MODE=$1
CRM_SITE=$2
SALARY_SITE=$3
COOKIE_SCOPE=$4
DOMAIN=$5
GATE_KEY=$6
ENV
  umask 022
}

configure() {
  [ -f "$ENV_FILE" ] && return
  if [ "${1:-}" = local ]; then
    write_env local "http://:8101" "http://:8102" "" "" "$(new_key)"
    return
  fi
  local d="${DOMAIN:-}"
  [ -n "$d" ] || read -r -p "Домен (например tipografia.com.kg): " d
  d="$(printf '%s' "$d" | tr 'A-Z' 'a-z' | sed 's#^https\{0,1\}://##; s#/.*$##; s#^www\.##; s/[[:space:]]//g')"
  printf '%s' "$d" | grep -Eq '^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$' || die "«$d» не похоже на домен"
  write_env domain "crm.$d" "zp.$d" "; Secure; Domain=$d" "$d" "$(new_key)"
}

prepare_data() {   # базы лежат там же, где на ноутбуке: crm/backend/data и finance-employees/data
  CRM_DATA="${CRM_DATA:-$CRM_DIR/backend/data}"
  SALARY_DATA="${SALARY_DATA:-$SALARY_DIR/data}"
  export CRM_DATA SALARY_DATA
  mkdir -p "$CRM_DATA" "$SALARY_DATA"
  if [ "$(uname)" = Linux ] && [ "$(id -u)" = 0 ]; then
    chown -R "$APP_UID:$APP_UID" "$CRM_DATA" "$SALARY_DATA"
    chmod 700 "$CRM_DATA" "$SALARY_DATA"
  fi
}

run_crm()    { dc --progress quiet run --rm --no-deps -T crm python -m app.cli "$@" </dev/null; }
run_salary() { dc --progress quiet run --rm --no-deps -T -e ADMIN_PASSWORD salary python server.py "$@" </dev/null; }

ask_owner() {
  OWNER_LOGIN="${OWNER_LOGIN:-}"; OWNER_PASSWORD="${OWNER_PASSWORD:-}"
  if [ -z "$OWNER_LOGIN" ]; then
    say ""
    say "Придумайте вход для владельца. Он один и тот же для CRM и «Зарплат»."
    while :; do
      read -r -p "Логин (латинские буквы и цифры, от 3 символов): " OWNER_LOGIN
      printf '%s' "$OWNER_LOGIN" | grep -Eq '^[A-Za-z0-9_.-]{3,32}$' && break
      say "Так нельзя: только латинские буквы, цифры, точка и дефис."
    done
  fi
  if [ -z "$OWNER_PASSWORD" ]; then
    while :; do
      read -r -s -p "Пароль (от 8 символов, при вводе не виден): " OWNER_PASSWORD; say ""
      [ "${#OWNER_PASSWORD}" -ge 8 ] || { say "Слишком короткий."; continue; }
      local again; read -r -s -p "Ещё раз: " again; say ""
      [ "$OWNER_PASSWORD" = "$again" ] && break
      say "Пароли не совпали."
    done
  fi
}

set_owner() {   # что менять: crm, salary
  local what
  for what in "$@"; do
    case "$what" in
      crm)    run_crm admin "$OWNER_LOGIN" "$OWNER_PASSWORD" "${OWNER_NAME:-Администратор}" ;;
      salary) ADMIN_PASSWORD="$OWNER_PASSWORD" run_salary --set-admin "$OWNER_LOGIN" ${OWNER_NAME:+--name "$OWNER_NAME"} ;;
    esac
  done
}

check_dns() {
  [ "$(env_get MODE)" = domain ] || return 0
  local h
  for h in "$(env_get CRM_SITE)" "$(env_get SALARY_SITE)"; do
    getent hosts "$h" >/dev/null 2>&1 ||
      say "Внимание: адрес $h ещё не работает. Добавьте у домена A-запись на IP этого сервера, https включится сам."
  done
}

lan_ip() { (ipconfig getifaddr en0 || hostname -I | awk '{print $1}') 2>/dev/null || echo localhost; }

links() {
  local key; key="$(env_get GATE_KEY)"
  [ -n "$key" ] || die "сначала выполните: bash setup.sh"
  local crm="https://$(env_get CRM_SITE)" zp="https://$(env_get SALARY_SITE)"
  if [ "$(env_get MODE)" = local ]; then crm="http://$(lan_ip):8101"; zp="http://$(lan_ip):8102"; fi
  say ""
  say "Ссылки-ключи (только для владельца и сотрудников):"
  say "  CRM:       $crm/k/$key"
  say "  Зарплаты:  $zp/k/$key"
  say ""
}

start() {
  prepare_data
  say "Собираю программы…"
  dc build -q
  # пока у владельца нет своего входа, «вход» из интернета не открываем
  local need=""
  run_crm has-admin    || need="crm"
  run_salary --has-admin || need="$need salary"
  if [ -n "$need" ]; then
    ask_owner
    # shellcheck disable=SC2086
    set_owner $need
  fi
  dc up -d --remove-orphans
  check_dns
  links
}

case "${1:-}" in
  "")     install_docker; get_salary; configure; start ;;
  local)  install_docker; get_salary; configure local; start ;;
  update)
    git -C "$CRM_DIR" pull --ff-only
    git -C "$SALARY_DIR" pull --ff-only
    exec bash "$SERVER_DIR/setup.sh" ;;
  links)  links ;;
  owner)
    [ -f "$ENV_FILE" ] || die "сначала выполните: bash setup.sh"
    prepare_data; ask_owner; dc stop salary; set_owner crm salary; dc up -d
    say "Готово: новый вход владельца работает."
    say "Если логин новый, старого администратора отключите в CRM во вкладке «Сотрудники»." ;;
  newkey)
    [ -f "$ENV_FILE" ] || die "сначала выполните: bash setup.sh"
    write_env "$(env_get MODE)" "$(env_get CRM_SITE)" "$(env_get SALARY_SITE)" "$(env_get COOKIE_SCOPE)" "$(env_get DOMAIN)" "$(new_key)"
    prepare_data; dc up -d; say "Ссылка-ключ сменилась. Разошлите новую всем, старая больше не работает."; links ;;
  stop)   [ -f "$ENV_FILE" ] || die "ещё не запускали"; prepare_data; dc stop ;;
  *)      sed -n '2,10p' "$SERVER_DIR/setup.sh" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
