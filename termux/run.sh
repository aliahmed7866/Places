#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

CONFIG_FILE="$HOME/.config/places/env"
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
    echo "Places already running (PID $pid)."
    return 0
  fi
  rm -f "$PID_FILE"
  cd "$APP_DIR"
  PLACES_DATA_DIR="$DATA_DIR" PLACES_PORT="$PORT" nohup "$APP_DIR/.venv/bin/python" "$APP_DIR/app.py" >>"$LOG_FILE" 2>&1 9>&- &
  echo $! > "$PID_FILE"
  sleep 1
  if [ -n "$(owned_pids "$(cat "$PID_FILE")")" ]; then
    echo "Places started at http://127.0.0.1:$PORT (PID $(cat "$PID_FILE"))."
  else
    echo "Places failed to start. Recent log:"
    tail -30 "$LOG_FILE" 2>/dev/null || true
    exit 1
  fi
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
  supervised && return 0
  [ -n "${PREFIX:-}" ] && command -v sv >/dev/null || return 0
  # Migrate only the process owned by the old Places launcher.
  stop
  mkdir -p "$SERVICE_DIR"
  touch "$SERVICE_DIR/down"
  {
    printf '#!%s/bin/bash\n' "$PREFIX"
    printf '. %q\ncd %q\nexec %q %q >>%q 2>&1\n' "$CONFIG_FILE" "$APP_DIR" \
      "$APP_DIR/.venv/bin/python" "$APP_DIR/app.py" "$LOG_FILE"
  } > "$SERVICE_DIR/run.new"
  chmod 700 "$SERVICE_DIR/run.new"
  mv "$SERVICE_DIR/run.new" "$SERVICE_DIR/run"
}

start_places() {
  prepare_service
  if supervised; then
    if ! sv status "$SERVICE_DIR" >/dev/null 2>&1; then
      # A new Termux session or reboot may need to discover the service.
      if command -v service-daemon >/dev/null; then service-daemon start 9>&- || true; fi
      touch -m "$PREFIX/var/service"
      for _ in {1..30}; do
        sv status "$SERVICE_DIR" >/dev/null 2>&1 && break
        sleep 0.2
      done
    fi
    sv -w 8 start "$SERVICE_DIR"
    rm -f "$SERVICE_DIR/down"
  else
    start
  fi
  rm -f "$PAUSED"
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
    if supervised; then sv -w 10 restart "$SERVICE_DIR"; else stop; start_places; fi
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
  restart)
    [ ! -e "$PAUSED" ] || { echo "Places is off. Use start."; exit 1; }
    if supervised; then
      sv -w 10 restart "$SERVICE_DIR"
    else
      stop; start_places
    fi ;;
  status) runtime_status ;;
  update) update ;;
  migrate) migrate "$@" ;;
  logs) tail -n "${2:-80}" "$LOG_FILE" ;;
  *) echo "Usage: places {start|stop|restart|status|update|migrate|logs}"; exit 2 ;;
esac
