#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

CONFIG_FILE="$HOME/.config/places/env"
REQUESTED_PORT="${PLACES_PORT:-}"
[ ! -f "$CONFIG_FILE" ] || source "$CONFIG_FILE"
APP_DIR="${PLACES_APP_DIR:-$(cd "$(dirname "$0")/.." && pwd)}"
STATE_DIR="$HOME/.local/state/places"
DATA_DIR="${PLACES_DATA_DIR:-$HOME/.local/share/places}"
PID_FILE="$STATE_DIR/places.pid"
LOG_FILE="$STATE_DIR/places.log"
SERVICE_DIR="${PREFIX:-}/var/service/places"
PAUSED="$STATE_DIR/down"
PORT="${PLACES_PORT:-8084}"
mkdir -p "$STATE_DIR" "$DATA_DIR"
exec 9>"$STATE_DIR/control.lock"
case "${1:-status}" in
  status|logs) ;;
  *) flock -w 15 9 || { echo "Another Places command is still running." >&2; exit 1; } ;;
esac

control_python="$APP_DIR/.venv/bin/python"
[ -x "$control_python" ] || control_python=python

owned_pids() {
  "$control_python" "$APP_DIR/termux/process.py" "$APP_DIR" "$PORT" "$DATA_DIR" "$@"
}

current_pid() {
  local saved found
  saved="$(cat "$PID_FILE" 2>/dev/null || true)"
  if [[ "$saved" =~ ^[0-9]+$ ]]; then
    found="$(owned_pids "$saved")" || return 1
    if [ -n "$found" ]; then echo "$found"; return; fi
  fi
  owned_pids
}

start() {
  local pid
  pid="$(current_pid)"
  if [ -n "$pid" ]; then
    echo "$pid" > "$PID_FILE"
    return 0
  fi
  rm -f "$PID_FILE"
  cd "$APP_DIR"
  PLACES_DATA_DIR="$DATA_DIR" PLACES_PORT="$PORT" nohup "$APP_DIR/.venv/bin/python" "$APP_DIR/app.py" >>"$LOG_FILE" 2>&1 9>&- &
  echo $! > "$PID_FILE"
}

preflight() {
  if [ -n "$REQUESTED_PORT" ] && [ "$REQUESTED_PORT" != "$PORT" ]; then
    printf 'Places is saved on port %s, but Hub requested %s. Repair with: PLACES_PORT=%q bash %q\n' \
      "$PORT" "$REQUESTED_PORT" "$REQUESTED_PORT" "$APP_DIR/termux/install.sh" >&2
    return 1
  fi
  if ! "$APP_DIR/.venv/bin/python" -c 'import flask, pycountry' >>"$LOG_FILE" 2>&1; then
    echo "Places dependencies are unavailable. Repair with: bash $APP_DIR/termux/install.sh" >&2
    tail -20 "$LOG_FILE" >&2
    return 1
  fi
}

wait_ready() {
  if ! "$control_python" "$APP_DIR/termux/health.py" "$PORT" "${PLACES_START_TIMEOUT:-15}"; then
    echo "Places failed to become ready. Recent log:" >&2
    tail -30 "$LOG_FILE" >&2 2>/dev/null || true
    return 1
  fi
  echo "Places ready at http://127.0.0.1:$PORT"
}

stop() {
  local pid pids
  pids="$(owned_pids)"
  for pid in $pids; do
    [ -z "$(owned_pids "$pid")" ] || kill "$pid" 2>/dev/null || true
  done
  for _ in {1..25}; do
    [ -n "$(owned_pids)" ] || break
    sleep .2
  done
  for pid in $(owned_pids); do
    [ -z "$(owned_pids "$pid")" ] || kill -KILL "$pid" 2>/dev/null || true
  done
  if [ -n "$(owned_pids)" ]; then echo "Places is still running." >&2; return 1; fi
  rm -f "$PID_FILE"
  echo "Places stopped."
}

status() {
  local pid
  pid="$(current_pid)"
  if [ -n "$pid" ]; then
    echo "running pid=$pid url=http://127.0.0.1:$PORT"

  else
    echo "stopped"
    return 1
  fi
}

supervised() {
  [ -n "${PREFIX:-}" ] && [ -f "$SERVICE_DIR/run" ] && command -v sv >/dev/null
}

prepare_service() {
  [ -n "${PREFIX:-}" ] && command -v sv >/dev/null || return 0
  if ! supervised; then
    # Migrate only the process owned by the old Places launcher.
    stop
  fi
  mkdir -p "$SERVICE_DIR"
  [ -f "$SERVICE_DIR/run" ] || touch "$SERVICE_DIR/down"
  {
    printf '#!%s/bin/bash\n' "$PREFIX"
    printf '. %q\n' "$CONFIG_FILE"
    printf 'export PLACES_APP_DIR=%q PLACES_PORT=%q PLACES_DATA_DIR=%q PLACES_DB_PATH=%q\n' \
      "$APP_DIR" "$PORT" "$DATA_DIR" "${PLACES_DB_PATH:-$DATA_DIR/places.sqlite3}"
    printf 'cd %q\nexec %q %q >>%q 2>&1\n' "$APP_DIR" \
      "$APP_DIR/.venv/bin/python" "$APP_DIR/app.py" "$LOG_FILE"
  } > "$SERVICE_DIR/run.new"
  chmod 700 "$SERVICE_DIR/run.new"
  if cmp -s "$SERVICE_DIR/run.new" "$SERVICE_DIR/run"; then
    rm -f "$SERVICE_DIR/run.new"
    return 0
  fi
  if supervised && sv status "$SERVICE_DIR" >/dev/null 2>&1; then
    sv -w 8 stop "$SERVICE_DIR"
  fi
  mv "$SERVICE_DIR/run.new" "$SERVICE_DIR/run"
}

start_places() {
  preflight
  prepare_service
  if supervised; then
    if ! sv status "$SERVICE_DIR" >/dev/null 2>&1; then
      # A new Termux session or reboot may need to discover the service.
      if command -v service-daemon >/dev/null; then
        SVDIR="$PREFIX/var/service" service-daemon start </dev/null >>"$LOG_FILE" 2>&1 9>&- || true
      fi
      touch -m "$PREFIX/var/service"
      for _ in {1..30}; do
        sv status "$SERVICE_DIR" >/dev/null 2>&1 && break
        sleep 0.2
      done
    fi
    if ! sv -w 8 start "$SERVICE_DIR"; then
      echo "Places supervisor could not start the service. Recent log:" >&2
      tail -30 "$LOG_FILE" >&2 2>/dev/null || true
      return 1
    fi
    rm -f "$SERVICE_DIR/down"
  else
    start
  fi
  rm -f "$PAUSED"
  wait_ready
}

restart_places() {
  [ ! -e "$PAUSED" ] || { echo "Places is off. Use start."; return 1; }
  # Check dependencies before interrupting a working service.
  preflight
  if supervised; then sv -w 8 stop "$SERVICE_DIR"; else stop; fi
  start_places
}

stop_places() {
  touch "$PAUSED"
  if supervised; then
    touch "$SERVICE_DIR/down"
    sv -w 8 stop "$SERVICE_DIR"
  else
    stop
  fi
}

runtime_status() {
  if ! supervised; then status; return; fi
  local result
  result="$(sv status "$SERVICE_DIR")" || { echo "Supervisor unavailable: $result"; return 2; }
  case "$result" in
    run:*) echo "running $result url=http://127.0.0.1:$PORT" ;;
    down:*) echo stopped; return 1 ;;
    *) echo "$result"; return 2 ;;
  esac
}

update() {
  [ -z "$(git -C "$APP_DIR" status --porcelain --untracked-files=no)" ] || { echo "Local changes found; update stopped." >&2; return 1; }
  GIT_TERMINAL_PROMPT=0 git -C "$APP_DIR" fetch origin
  [ "$(git -C "$APP_DIR" branch --show-current)" = main ] || { echo "Switch to the Places main branch before updating." >&2; return 1; }
  git -C "$APP_DIR" merge --ff-only origin/main
  "$APP_DIR/.venv/bin/python" -m pip install -r "$APP_DIR/requirements.txt" >/dev/null
  bash "$APP_DIR/termux/install-boot.sh"
  if [ ! -e "$PAUSED" ] && runtime_status >/dev/null; then
    restart_places
  fi
}

migrate() {
  shift || true
  cd "$APP_DIR"
  PLACES_DATA_DIR="$DATA_DIR" "$APP_DIR/.venv/bin/python" migrate_aycf.py "$@"
}

case "${1:-status}" in
  start) start_places ;;
  boot) [ -e "$PAUSED" ] || start_places ;;
  stop) bash "$APP_DIR/termux/install-boot.sh"; stop_places ;;
  restart) restart_places ;;
  status) runtime_status ;;
  update) update ;;
  migrate) migrate "$@" ;;
  logs) tail -n "${2:-80}" "$LOG_FILE" ;;
  *) echo "Usage: places {start|stop|restart|status|update|migrate|logs}"; exit 2 ;;
esac
