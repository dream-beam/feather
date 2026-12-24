#!/usr/bin/env bash
# ==============================================================================
# start_all_services.sh
#
# Starts and manages EPICS Archiver Appliance & ChannelFinder background services:
#   1. elasticsearch  (http://127.0.0.1:9200)
#   2. archiver       (http://localhost:17665/mgmt/ui/index.html)
#   3. channelfinder  (http://localhost:8080/ChannelFinder/resources/channels)
#
# Usage:
#   ./start_all_services.sh                      # Start all services in background
#   ./start_all_services.sh start  [service...]  # Start all or specific service(s)
#   ./start_all_services.sh status               # Show PIDs and live HTTP health
#   ./start_all_services.sh stop   [service...]  # Stop all or specific service(s)
#   ./start_all_services.sh restart [service...] # Restart all or specific service(s)
#   ./start_all_services.sh logs <service>       # Tail elasticsearch|archiver|channelfinder log
# ==============================================================================

set -euo pipefail

EPICS_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVICES_DIR="${SERVICES_DIR:-${EPICS_ROOT}/services}"
LOG_DIR="${LOG_DIR:-${EPICS_ROOT}/logs}"
JAVA_HOME="${SERVICES_DIR}/jdk25"

mkdir -p "${LOG_DIR}"

matches_svc() {
    local svc="$1"
    shift
    [[ $# -eq 0 ]] && return 0
    local a
    for a in "$@"; do
        [[ "$a" == "$svc" ]] && return 0
    done
    return 1
}

get_es_pid() {
    pgrep -f "${SERVICES_DIR}/elasticsearch/.*org\.elasticsearch\.bootstrap\.Elasticsearch" || true
}

get_aa_pid() {
    pgrep -f "Dcatalina\.base=${SERVICES_DIR}/archiver/tomcat" || true
}

get_cf_pid() {
    pgrep -f "${SERVICES_DIR}/channelfinder/ChannelFinder\.jar" || true
}

start_elasticsearch() {
    local pid
    pid="$(get_es_pid | head -n 1)"
    if [[ -n "$pid" ]]; then
        echo "[SKIP]  elasticsearch is already running (PID $pid)"
    else
        echo "[START] elasticsearch -> http://127.0.0.1:9200 (log: ${LOG_DIR}/elasticsearch/channelfinder.log)"
        nohup setsid "${SERVICES_DIR}/elasticsearch/bin/elasticsearch" \
            -p "${SERVICES_DIR}/elasticsearch/es.pid" \
            >> "${LOG_DIR}/elasticsearch/stdout.log" 2>&1 < /dev/null &
    fi

    echo -n "        Waiting for Elasticsearch HTTP 9200..."
    for _ in {1..45}; do
        if curl -fsS "http://127.0.0.1:9200/_cluster/health" >/dev/null 2>&1; then
            echo " READY"
            return 0
        fi
        sleep 1
    done
    echo " TIMEOUT (check ${LOG_DIR}/elasticsearch/channelfinder.log)" >&2
    return 1
}

stop_elasticsearch() {
    local pids
    pids="$(get_es_pid)"
    if [[ -z "$pids" ]]; then
        echo "[STOP]  elasticsearch is not running"
        return 0
    fi
    echo "[STOP]  Stopping elasticsearch (PID: $(echo "$pids" | tr '\n' ' '))..."
    kill -TERM $pids 2>/dev/null || true
    for _ in {1..30}; do
        [[ -z "$(get_es_pid)" ]] && break
        sleep 0.5
    done
    rm -f "${SERVICES_DIR}/elasticsearch/es.pid"
    echo "        Stopped elasticsearch"
}

start_archiver() {
    local pid
    pid="$(get_aa_pid | head -n 1)"
    if [[ -n "$pid" ]]; then
        echo "[SKIP]  archiver is already running (PID $pid)"
        return 0
    fi
    echo "[START] archiver -> http://localhost:17665/mgmt/ui/index.html (log: ${LOG_DIR}/archiver.log)"
    nohup setsid "${SERVICES_DIR}/archiver/tomcat/bin/catalina.sh" run \
        >> "${LOG_DIR}/archiver.log" 2>&1 < /dev/null &
    echo $! > "${SERVICES_DIR}/archiver/archiver.pid"

    echo -n "        Waiting for Archiver Appliance HTTP 17665..."
    for _ in {1..90}; do
        if curl -fsS "http://127.0.0.1:17665/mgmt/bpl/getApplianceInfo" >/dev/null 2>&1; then
            echo " READY"
            return 0
        fi
        sleep 1
    done
    echo " STARTING IN BACKGROUND (check ${LOG_DIR}/archiver.log)"
}

stop_archiver() {
    local pids
    pids="$(get_aa_pid)"
    if [[ -z "$pids" ]]; then
        echo "[STOP]  archiver is not running"
        return 0
    fi
    echo "[STOP]  Stopping archiver (PID: $(echo "$pids" | tr '\n' ' '))..."
    "${SERVICES_DIR}/archiver/tomcat/bin/catalina.sh" stop 15 -force >/dev/null 2>&1 || kill -TERM $pids 2>/dev/null || true
    for _ in {1..20}; do
        [[ -z "$(get_aa_pid)" ]] && break
        sleep 0.5
    done
    rm -f "${SERVICES_DIR}/archiver/archiver.pid"
    echo "        Stopped archiver"
}

start_channelfinder() {
    local pid
    pid="$(get_cf_pid | head -n 1)"
    if [[ -n "$pid" ]]; then
        echo "[SKIP]  channelfinder is already running (PID $pid)"
        return 0
    fi

    # Ensure Elasticsearch is running before ChannelFinder starts
    if ! curl -fsS "http://127.0.0.1:9200/_cluster/health" >/dev/null 2>&1; then
        start_elasticsearch
    fi

    echo "[START] channelfinder -> http://localhost:8080/ChannelFinder (log: ${LOG_DIR}/channelfinder.log)"
    nohup setsid "${JAVA_HOME}/bin/java" \
        -Xms256m -Xmx512m \
        -jar "${SERVICES_DIR}/channelfinder/ChannelFinder.jar" \
        --spring.config.additional-location="file:${SERVICES_DIR}/channelfinder/application.properties" \
        >> "${LOG_DIR}/channelfinder.log" 2>&1 < /dev/null &
    echo $! > "${SERVICES_DIR}/channelfinder/channelfinder.pid"

    echo -n "        Waiting for ChannelFinder HTTP 8080..."
    for _ in {1..45}; do
        if curl -fsS "http://127.0.0.1:8080/ChannelFinder" >/dev/null 2>&1; then
            echo " READY"
            return 0
        fi
        sleep 1
    done
    echo " TIMEOUT (check ${LOG_DIR}/channelfinder.log)" >&2
    return 1
}

stop_channelfinder() {
    local pids
    pids="$(get_cf_pid)"
    if [[ -z "$pids" ]]; then
        echo "[STOP]  channelfinder is not running"
        return 0
    fi
    echo "[STOP]  Stopping channelfinder (PID: $(echo "$pids" | tr '\n' ' '))..."
    kill -TERM $pids 2>/dev/null || true
    for _ in {1..20}; do
        [[ -z "$(get_cf_pid)" ]] && break
        sleep 0.5
    done
    rm -f "${SERVICES_DIR}/channelfinder/channelfinder.pid"
    echo "        Stopped channelfinder"
}

status_services() {
    printf "%-18s %-10s %-8s %s\n" "SERVICE" "STATE" "PID" "ENDPOINT & LIVE HEALTH"
    printf "%-18s %-10s %-8s %s\n" "------------------" "----------" "--------" "------------------------------------------------"

    local es_pid aa_pid cf_pid
    es_pid="$(get_es_pid | head -n 1)"
    if [[ -n "$es_pid" ]]; then
        local es_st
        es_st="$(curl -fsS http://127.0.0.1:9200/_cluster/health 2>/dev/null | grep -oE '"status":"[^"]+"' || echo "starting")"
        printf "%-18s %-10s %-8s %s (%s)\n" "elasticsearch" "RUNNING" "$es_pid" "http://127.0.0.1:9200" "$es_st"
    else
        printf "%-18s %-10s %-8s %s\n" "elasticsearch" "STOPPED" "-" "http://127.0.0.1:9200"
    fi

    aa_pid="$(get_aa_pid | head -n 1)"
    if [[ -n "$aa_pid" ]]; then
        local aa_st
        aa_st="$(curl -fsS http://127.0.0.1:17665/mgmt/bpl/getApplianceInfo 2>/dev/null | grep -oE '"version"[[:space:]]*:[[:space:]]*"[^"]+"' || echo "starting")"
        printf "%-18s %-10s %-8s %s (%s)\n" "archiver" "RUNNING" "$aa_pid" "http://localhost:17665/mgmt/ui/index.html" "${aa_st:-HTTP OK}"
    else
        printf "%-18s %-10s %-8s %s\n" "archiver" "STOPPED" "-" "http://localhost:17665/mgmt/ui/index.html"
    fi

    cf_pid="$(get_cf_pid | head -n 1)"
    if [[ -n "$cf_pid" ]]; then
        local cf_cnt
        cf_cnt="$(curl -fsS http://127.0.0.1:8080/ChannelFinder/resources/channels 2>/dev/null | python3 -c 'import sys,json; print(f"{len(json.load(sys.stdin))} channels")' 2>/dev/null || echo "starting")"
        printf "%-18s %-10s %-8s %s (%s)\n" "channelfinder" "RUNNING" "$cf_pid" "http://localhost:8080/ChannelFinder" "$cf_cnt"
    else
        printf "%-18s %-10s %-8s %s\n" "channelfinder" "STOPPED" "-" "http://localhost:8080/ChannelFinder"
    fi
}

ACTION="${1:-start}"
[[ $# -gt 0 ]] && shift

case "$ACTION" in
    start)
        matches_svc "elasticsearch" "$@" && start_elasticsearch
        matches_svc "archiver"      "$@" && start_archiver
        matches_svc "channelfinder" "$@" && start_channelfinder
        ;;
    stop)
        matches_svc "channelfinder" "$@" && stop_channelfinder
        matches_svc "archiver"      "$@" && stop_archiver
        matches_svc "elasticsearch" "$@" && stop_elasticsearch
        ;;
    restart)
        "$0" stop "$@"
        "$0" start "$@"
        ;;
    status)
        status_services
        ;;
    logs)
        case "${1:-}" in
            elasticsearch) tail -n 50 -f "${LOG_DIR}/elasticsearch/channelfinder.log" ;;
            archiver)      tail -n 50 -f "${LOG_DIR}/archiver.log" ;;
            channelfinder) tail -n 50 -f "${LOG_DIR}/channelfinder.log" ;;
            *) echo "Usage: $0 logs <elasticsearch|archiver|channelfinder>" >&2; exit 1 ;;
        esac
        ;;
    -h|--help|help)
        sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
        ;;
    *)
        echo "ERROR: Unknown command '$ACTION'. Run '$0 --help'." >&2
        exit 1
        ;;
esac
