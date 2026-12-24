#!/usr/bin/env bash
# ==============================================================================
# Feather Finch Launcher — Manages persistent detached `screen` sessions
#   - feather_finch_backend  (http://0.0.0.0:8001/api/v1)
#   - feather_finch_frontend (http://0.0.0.0:5173)
# Usage:
#   ./start_feather_finch.sh [start|stop|restart|status]
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOG_DIR="${SCRIPT_DIR}/.logs"

BACKEND_SCREEN="feather_finch_backend"
FRONTEND_SCREEN="feather_finch_frontend"
BACKEND_PORT="${OAS_PORT:-8001}"
FRONTEND_PORT="${FINCH_PORT:-5173}"

mkdir -p "${LOG_DIR}"

has_screen() {
  local name="$1"
  screen -ls 2>/dev/null | grep -q "\.${name}[[:space:]]"
}

start_services() {
  if has_screen "${BACKEND_SCREEN}"; then
    echo "[backend] Already running in screen '${BACKEND_SCREEN}' on :${BACKEND_PORT}"
  else
    echo "[backend] Starting '${BACKEND_SCREEN}' on http://0.0.0.0:${BACKEND_PORT}/api/v1 ..."
    rm -f "${LOG_DIR}/backend.log"
    screen -L -Logfile "${LOG_DIR}/backend.log" -dmS "${BACKEND_SCREEN}" \
      bash -c "export PATH='${HOME}/.local/bin:${HOME}/miniconda3/bin:'\"\$PATH\"; source '${HOME}/epics/epics_env.sh' 2>/dev/null || true; cd '${SCRIPT_DIR}'; exec env PYTHONUNBUFFERED=1 OAS_HOST=0.0.0.0 OAS_PORT='${BACKEND_PORT}' '${HOME}/miniconda3/bin/python' '${SCRIPT_DIR}/backend/server.py'"
  fi

  if has_screen "${FRONTEND_SCREEN}"; then
    echo "[frontend] Already running in screen '${FRONTEND_SCREEN}' on :${FRONTEND_PORT}"
  else
    echo "[frontend] Starting '${FRONTEND_SCREEN}' on http://0.0.0.0:${FRONTEND_PORT} ..."
    rm -f "${LOG_DIR}/frontend.log"
    screen -L -Logfile "${LOG_DIR}/frontend.log" -dmS "${FRONTEND_SCREEN}" \
      bash -c "export PATH='${HOME}/.local/bin:${HOME}/miniconda3/bin:'\"\$PATH\"; cd '${SCRIPT_DIR}'; exec npm run dev -- --host 0.0.0.0 --port '${FRONTEND_PORT}'"
  fi

  sleep 2
  status_services
}

stop_services() {
  for s in "${FRONTEND_SCREEN}" "${BACKEND_SCREEN}"; do
    if has_screen "${s}"; then
      echo "[${s}] Stopping screen session ..."
      screen -S "${s}" -X quit || true
    else
      echo "[${s}] Not running"
    fi
  done
}

status_services() {
  local host_ip
  host_ip="$(hostname -I 2>/dev/null | awk '{print $1}' || echo 'localhost')"
  echo "=== Feather Finch Status ==="
  if has_screen "${BACKEND_SCREEN}"; then
    echo "  Backend  : RUNNING (screen: ${BACKEND_SCREEN}) -> http://localhost:${BACKEND_PORT}/api/v1/health"
  else
    echo "  Backend  : STOPPED"
  fi
  if has_screen "${FRONTEND_SCREEN}"; then
    echo "  Frontend : RUNNING (screen: ${FRONTEND_SCREEN})"
    echo "    Desktop URL : http://localhost:${FRONTEND_PORT}/-/workbench"
    echo "    MEDM Tab    : http://localhost:${FRONTEND_PORT}/-/medm"
    echo "    Phone URL   : http://${host_ip}:${FRONTEND_PORT}/-/mobile"
  else
    echo "  Frontend : STOPPED"
  fi
}

case "${1:-start}" in
  start)   start_services ;;
  stop)    stop_services ;;
  restart) stop_services; sleep 1; start_services ;;
  status)  status_services ;;
  *)
    echo "Usage: $0 {start|stop|restart|status}"
    exit 1
    ;;
esac
