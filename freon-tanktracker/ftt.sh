#!/usr/bin/env bash
# Freon TankTracker — one-command server management (needs Docker).
#
#   ./ftt.sh start          first run: creates .env, builds and starts the app on this machine
#   ./ftt.sh start --domain tanks.example.co.th --email you@example.co.th
#                           same, plus the public HTTPS website phones use
#                           (automatic Let's Encrypt certificate)
#   ./ftt.sh user           create an account (asks for username, role, name, password)
#   ./ftt.sh status | logs | stop | update
#   ./ftt.sh backup         copy the database, photos and SMS code key to backups/
#   ./ftt.sh restore backups/<folder>   put a backup back (replaces all current data)
set -euo pipefail
cd "$(dirname "$0")"

env_get() { [ -f .env ] && grep "^$1=" .env | tail -1 | cut -d= -f2- || true; }

PORT="${FTT_PORT:-$(env_get FTT_PORT)}"; PORT="${PORT:-3000}"
URL="http://127.0.0.1:${PORT}"   # local address (the app listens on 127.0.0.1 only)

die() { echo "error: $*" >&2; exit 1; }
need_docker() {
  command -v docker >/dev/null || die "Docker is not installed: https://docs.docker.com/engine/install/"
  docker compose version >/dev/null 2>&1 || die "Docker Compose v2 is required (docker compose ...)"
  docker info >/dev/null 2>&1 || die "Docker is not running"
}
set_env() {  # set_env KEY VALUE  (replace or append in .env)
  local k="$1" v="$2"
  if grep -q "^${k}=" .env; then
    local tmp; tmp="$(mktemp)"
    awk -v k="$k" -v v="$v" -F= '$1==k {print k"="v; next} {print}' .env > "$tmp" && mv "$tmp" .env
  else
    echo "${k}=${v}" >> .env
  fi
  chmod 600 .env
}

init_env() {
  [ -f .env ] && return
  echo "Creating .env from .env.example…"
  cp .env.example .env
  chmod 600 .env
  echo ".env created (keep it private; it is git-ignored). Set the SMS provider in it before real use."
}

configure_domain() {  # configure_domain DOMAIN EMAIL
  local domain="$1" email="$2"
  [[ "$domain" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$ || "$domain" == localhost ]] \
    || die "not a valid domain name: $domain"
  [ -n "$email" ] || email="$(env_get FTT_ACME_EMAIL)"
  if [ -z "$email" ] && [ -t 0 ]; then read -r -p "Email for Let's Encrypt certificate notices: " email; fi
  [ -n "$email" ] || die "--email is required for the HTTPS certificate"
  if ! getent ahosts "$domain" >/dev/null 2>&1; then
    echo "warning: $domain does not resolve yet. Create a DNS A record pointing to this server's public IP;"
    echo "         the certificate is issued automatically once it resolves."
  fi
  local old; old="$(env_get PUBLIC_BASE_URL)"
  if [ -n "$old" ] && [ "$old" != "https://${domain}" ]; then
    echo "warning: PUBLIC_BASE_URL changes from ${old} to https://${domain}."
    echo "         QR labels already printed with the old address will no longer open the app."
  fi
  set_env FTT_DOMAIN "$domain"
  set_env FTT_ACME_EMAIL "$email"
  set_env PUBLIC_BASE_URL "https://${domain}"
  set_env COMPOSE_FILE "docker-compose.yml:docker-compose.domain.yml"
}

wait_healthy() {
  echo -n "Waiting for the app at ${URL} "
  for _ in $(seq 1 60); do
    if curl -fsS "${URL}/api/config" >/dev/null 2>&1; then echo " ready."; return 0; fi
    echo -n "."; sleep 2
  done
  echo; docker compose ps; die "the app did not start; see ./ftt.sh logs app"
}

wait_public() {  # best effort: the certificate needs working DNS and open ports 80/443
  local domain="$1"
  echo -n "Checking https://${domain} "
  for _ in $(seq 1 30); do
    if curl -fsS --max-time 5 "https://${domain}/api/config" >/dev/null 2>&1; then echo " ready."; return 0; fi
    echo -n "."; sleep 3
  done
  echo
  echo "warning: https://${domain} is not reachable yet. Check that:"
  echo "  - the DNS A record for ${domain} points to this server"
  echo "  - ports 80 and 443 are open (e.g. ufw allow 80,443/tcp; and your cloud firewall)"
  echo "  - certificate progress: ./ftt.sh logs caddy"
  return 1
}

sms_note() {
  case "$(env_get SMS_PROVIDER)" in
    twilio|thaibulksms) echo "SMS provider: $(env_get SMS_PROVIDER)" ;;
    *) echo "SMS provider: none. Inspections are refused until you set SMS_PROVIDER and its keys in .env, then run ./ftt.sh start" ;;
  esac
}

case "${1:-help}" in
  start)
    shift
    domain="" email=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --domain) domain="${2:-}"; shift 2 ;;
        --email) email="${2:-}"; shift 2 ;;
        *) die "unknown option: $1" ;;
      esac
    done
    need_docker; init_env
    if [ -n "$domain" ]; then configure_domain "$domain" "$email"; fi
    docker compose up -d --build --remove-orphans
    wait_healthy
    domain="$(env_get FTT_DOMAIN)"
    echo
    if [ -n "$domain" ]; then
      wait_public "$domain" || true
      echo "Freon TankTracker: https://${domain}  (open this on the phones)"
    else
      echo "Freon TankTracker is running on this machine only: ${URL}"
      echo "For phones, publish it with HTTPS: ./ftt.sh start --domain your.domain --email you@example.co.th"
    fi
    sms_note
    echo "First run? Create the admin account: ./ftt.sh user"
    ;;
  user)
    need_docker
    read -r -p "Username: " uname
    read -r -p "Role (admin, supervisor, operator): " role
    read -r -p "Display name: " name
    read -r -s -p "Password (min 10 chars): " pw; echo
    # pass the password through the environment, not the command line (visible in ps)
    FTT_NEW_PASSWORD="$pw" docker compose exec -T -e FTT_NEW_PASSWORD app node --disable-warning=ExperimentalWarning scripts/create-user.js "$uname" "$role" "$name"
    ;;
  status)
    need_docker; docker compose ps
    if curl -fs "${URL}/api/config" >/dev/null; then echo "local ${URL}: running"; else echo "local ${URL}: NOT responding"; fi
    d="$(env_get FTT_DOMAIN)"
    if [ -n "$d" ]; then
      if curl -fs --max-time 5 "https://${d}/api/config" >/dev/null; then echo "https://${d}: reachable"
      else echo "https://${d}: NOT reachable (DNS, ports 80/443 or certificate; see ./ftt.sh logs caddy)"; fi
    fi
    sms_note
    ;;
  logs)   need_docker; docker compose logs -f --tail=200 "${@:2}" ;;
  stop)   need_docker; docker compose down; echo "Stopped. Data is kept in the ftt_data Docker volume." ;;
  update) need_docker; git pull --ff-only; docker compose up -d --build; wait_healthy ;;
  backup)
    need_docker
    stamp="$(date +%Y%m%d-%H%M%S)"; mkdir -p backups; chmod 700 backups   # holds the SMS code key
    docker compose exec -T app node --disable-warning=ExperimentalWarning scripts/backup.js "/data/backups/${stamp}"
    docker compose cp "app:/data/backups/${stamp}" "backups/${stamp}"
    docker compose exec -T app rm -rf "/data/backups/${stamp}"
    echo "Backup written to backups/${stamp}. Copy it off this server. Restore with: ./ftt.sh restore backups/${stamp}"
    ;;
  restore)
    need_docker
    src="${2:-}"
    [ -n "$src" ] && [ -f "$src/tanktracker.db" ] || die "usage: ./ftt.sh restore backups/<folder>  (the folder must contain tanktracker.db)"
    src="$(cd "$src" && pwd)"
    if [ -t 0 ]; then
      read -r -p "This REPLACES all current data with ${src}. Type RESTORE to continue: " ok
      [ "$ok" = RESTORE ] || die "cancelled"
    fi
    docker compose stop app
    # never leave the app stopped; on failure the data may be half restored
    trap 'echo "error: restore FAILED: data may be incomplete. Run ./ftt.sh restore again." >&2; docker compose start app >/dev/null' EXIT
    docker compose run --rm --no-deps --user root -v "${src}:/restore:ro" --entrypoint sh app -c \
      'rm -rf /data/tanktracker.db /data/tanktracker.db-wal /data/tanktracker.db-shm /data/photos /data/snapshots /data/code-secret.key \
       && cp -R /restore/. /data/ && chown -R node:node /data \
       && { [ ! -f /data/code-secret.key ] || chmod 600 /data/code-secret.key; }'
    trap - EXIT
    docker compose start app
    wait_healthy
    echo "Restored from ${src}."
    ;;
  *)
    sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
    ;;
esac
