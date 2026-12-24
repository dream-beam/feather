#!/usr/bin/env bash
# ==============================================================================
# start_all_iocs.sh
#
# Starts (and manages) all ALS-PSD EPICS IOCs as detached background processes.
# Safe to run repeatedly: skips any IOC that is already running so duplicate PVs
# are never created.
#
# Usage:
#   ./start_all_iocs.sh                  # Start all IOCs in the background
#   ./start_all_iocs.sh start  [ioc...]  # Start all (or specified) IOCs
#   ./start_all_iocs.sh status [ioc...]  # Show PID, state, and live PV readback
#   ./start_all_iocs.sh stop   [ioc...]  # Cleanly stop all (or specified) IOCs
#   ./start_all_iocs.sh restart [ioc...] # Restart all (or specified) IOCs
#   ./start_all_iocs.sh logs <ioc>       # Tail the log file of an IOC
#   ./start_all_iocs.sh attach <ioc>     # Attach to an IOC's screen console (Ctrl+A D to detach)
# ==============================================================================

set -euo pipefail

EPICS_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EPICS_BASE="${EPICS_BASE:-${EPICS_ROOT}/base}"
EPICS_HOST_ARCH="$("${EPICS_BASE}/startup/EpicsHostArch")"
IOCS_DIR="${IOCS_DIR:-${EPICS_ROOT}/iocs}"
LOG_DIR="${LOG_DIR:-${EPICS_ROOT}/logs}"
RUN_DIR="${RUN_DIR:-${EPICS_ROOT}/logs/run}"

export EPICS_BASE EPICS_HOST_ARCH
export PATH="${EPICS_BASE}/bin/${EPICS_HOST_ARCH}:${PATH}"

# ------------------------------------------------------------------------------
# IOC Registry — Add new IOCs here (1 line per IOC):
#   Format: "IOC_NAME|START_SCRIPT|CHECK_PV|DESCRIPTION"
# ------------------------------------------------------------------------------
IOC_REGISTRY=(
    "newport_xps35|${IOCS_DIR}/newport_xps35/iocBoot/iocnewport_xps35/start_ioc.sh|ALSPSD:XPS35:m1_mm.RBV|Newport XPS-RLD (192.168.10.35)"
    "newport_esp32|${IOCS_DIR}/newport_esp32/iocBoot/iocnewport_esp32/start_ioc.sh|ALSPSD:ESP32:motor1.RBV|Newport ESP302 (192.168.10.32)"
    "thorlabs_kbd28253462|${IOCS_DIR}/thorlabs_kbd28253462/iocBoot/iocthorlabs_kbd28253462/start_ioc.sh|ALSPSD:KBD28253462:motor1.RBV|Thorlabs KBD101 (USB S/N 28253462)"
    "labjack_t4_135|${IOCS_DIR}/labjack_t4_135/iocBoot/ioclabjack_t4_135/start_ioc.sh|ALSPSD:LABJACK135:DAC0_RBV|LabJack T4 (192.168.10.135)"
    "smaract_picoscale15|${IOCS_DIR}/smaract_picoscale15/iocBoot/iocsmaract_picoscale15/start_ioc.sh|ALSPSD:PICOSCALE15:CH2:POS|SmarAct PICOSCALE (192.168.10.15)"
    "attocube_ids77|${IOCS_DIR}/attocube_ids77/iocBoot/iocattocube_ids77/start_ioc.sh|ALSPSD:IDS77:CH1:POS|Attocube IDS3010 (192.168.10.77)"
    "galil_rio123|${IOCS_DIR}/galil_rio123/iocBoot/iocgalil_rio123/start_ioc.sh|ALSPSD:GALILRIO123:AO0_RBV|Galil RIO-47142 (192.168.10.123)"
    "basler_131|${IOCS_DIR}/basler_131/iocBoot/iocbasler_131/start_ioc.sh|ALSPSD:BASLER131:cam1:Model_RBV|Basler a2A1920-51gc-131 (192.168.10.131)"
    "basler_162|${IOCS_DIR}/basler_162/iocBoot/iocbasler_162/start_ioc.sh|ALSPSD:BASLER162:cam1:Model_RBV|Basler acA5472-5gm-162 (192.168.10.162)"
    "thorlabs_kim74000952|${IOCS_DIR}/thorlabs_kim74000952/iocBoot/iocthorlabs_kim74000952/start_ioc.sh|ALSPSD:KIM74000952:motor1.RBV|Thorlabs KIM001 (USB S/N 74000952)"
    "basler_155|${IOCS_DIR}/basler_155/iocBoot/iocbasler_155/start_ioc.sh|ALSPSD:BASLER155:cam1:Model_RBV|Basler acA1920-25gc (192.168.10.155)"
    "basler_161|${IOCS_DIR}/basler_161/iocBoot/iocbasler_161/start_ioc.sh|ALSPSD:BASLER161:cam1:Model_RBV|Basler a2A5328-4gmPRO (192.168.10.161)"
    "basler_195|${IOCS_DIR}/basler_195/iocBoot/iocbasler_195/start_ioc.sh|ALSPSD:BASLER195:cam1:Model_RBV|Basler a2A1920-51gcBAS (192.168.10.195)"
    # Future IOCs (uncomment as added):
)

mkdir -p "${LOG_DIR}" "${RUN_DIR}"

# Return PID(s) of a running IOC binary (whether started in screen, terminal, or setsid)
get_ioc_pid() {
    local name="$1"
    pgrep -f "/bin/${EPICS_HOST_ARCH}/${name}[[:space:]]+st\.cmd" || true
}

matches_filter() {
    local name="$1"
    shift
    if [[ $# -eq 0 ]]; then
        return 0
    fi
    local arg
    for arg in "$@"; do
        [[ "$arg" == "$name" ]] && return 0
    done
    return 1
}

start_one_ioc() {
    local name="$1"
    local script="$2"
    local desc="$3"
    local log_file="${LOG_DIR}/${name}.log"
    local screen_name="ioc_${name}"

    if [[ ! -x "$script" ]]; then
        echo "[ERROR] ${name}: start script not found or not executable: $script" >&2
        return 1
    fi

    local existing_pid
    existing_pid="$(get_ioc_pid "$name" | head -n 1)"
    if [[ -n "$existing_pid" ]]; then
        echo "[SKIP]  ${name} is already running (PID ${existing_pid}) — ${desc}"
        return 0
    fi

    echo "[START] ${name} -> ${desc} (log: ${log_file})"
    if command -v screen >/dev/null 2>&1; then
        # Detached screen keeps a PTY open so EPICS iocsh(NULL) never exits on stdin EOF
        screen -L -Logfile "${log_file}" -dmS "${screen_name}" "${script}"
    else
        # Fallback if screen is not installed: keep stdin open via background sleep pipe
        local fifo="${RUN_DIR}/${name}.stdin"
        rm -f "${fifo}"
        mkfifo "${fifo}"
        (sleep infinity > "${fifo}") &
        echo $! > "${RUN_DIR}/${name}.keepalive.pid"
        nohup setsid "${script}" < "${fifo}" >> "${log_file}" 2>&1 &
    fi

    sleep 0.6
    local new_pid
    new_pid="$(get_ioc_pid "$name" | head -n 1)"
    if [[ -n "$new_pid" ]]; then
        echo "        Started ${name} (PID ${new_pid})"
    else
        echo "[WARN]  ${name} exited early — check ${log_file}" >&2
    fi
}

stop_one_ioc() {
    local name="$1"
    local screen_name="ioc_${name}"
    local pids
    pids="$(get_ioc_pid "$name")"

    if [[ -z "$pids" ]]; then
        echo "[STOP]  ${name} is not running"
        return 0
    fi

    echo "[STOP]  Stopping ${name} (PID: $(echo "$pids" | tr '\n' ' '))..."
    if command -v screen >/dev/null 2>&1 && screen -list | grep -q "\.${screen_name}[[:space:]]"; then
        screen -S "${screen_name}" -p 0 -X stuff $'exit\r' || true
    else
        kill -TERM $pids 2>/dev/null || true
    fi

    for _ in {1..15}; do
        [[ -z "$(get_ioc_pid "$name")" ]] && break
        sleep 0.2
    done

    local rem
    rem="$(get_ioc_pid "$name")"
    if [[ -n "$rem" ]]; then
        kill -TERM $rem 2>/dev/null || true
    fi

    if [[ -f "${RUN_DIR}/${name}.keepalive.pid" ]]; then
        kill "$(cat "${RUN_DIR}/${name}.keepalive.pid")" 2>/dev/null || true
        rm -f "${RUN_DIR}/${name}.keepalive.pid" "${RUN_DIR}/${name}.stdin"
    fi
    echo "        Stopped ${name}"
}

status_all() {
    printf "%-22s %-10s %-8s %-42s\n" "IOC NAME" "STATE" "PID" "CHECK PV / LIVE VALUE"
    printf "%-22s %-10s %-8s %-42s\n" "----------------------" "----------" "--------" "------------------------------------------"
    local entry name script pv desc pid val
    for entry in "${IOC_REGISTRY[@]}"; do
        IFS='|' read -r name script pv desc <<< "$entry"
        matches_filter "$name" "$@" || continue
        pid="$(get_ioc_pid "$name" | head -n 1)"
        if [[ -n "$pid" ]]; then
            val="$(EPICS_CA_AUTO_ADDR_LIST=NO EPICS_CA_ADDR_LIST=192.168.10.255 caget -t -w 1.0 "$pv" 2>/dev/null || echo "<connecting/no reply>")"
            printf "%-22s %-10s %-8s %s = %s\n" "$name" "RUNNING" "$pid" "$pv" "$val"
        else
            printf "%-22s %-10s %-8s %s\n" "$name" "STOPPED" "-" "($desc)"
        fi
    done
}

ACTION="${1:-start}"
if [[ $# -gt 0 ]]; then
    shift
fi

case "$ACTION" in
    start)
        for entry in "${IOC_REGISTRY[@]}"; do
            IFS='|' read -r name script pv desc <<< "$entry"
            matches_filter "$name" "$@" || continue
            start_one_ioc "$name" "$script" "$desc"
        done
        ;;
    stop)
        for entry in "${IOC_REGISTRY[@]}"; do
            IFS='|' read -r name script pv desc <<< "$entry"
            matches_filter "$name" "$@" || continue
            stop_one_ioc "$name"
        done
        ;;
    restart)
        for entry in "${IOC_REGISTRY[@]}"; do
            IFS='|' read -r name script pv desc <<< "$entry"
            matches_filter "$name" "$@" || continue
            stop_one_ioc "$name"
            start_one_ioc "$name" "$script" "$desc"
        done
        ;;
    status)
        status_all "$@"
        ;;
    logs)
        if [[ $# -lt 1 ]]; then
            echo "Usage: $0 logs <ioc_name>" >&2
            exit 1
        fi
        tail -n 50 -f "${LOG_DIR}/${1}.log"
        ;;
    attach)
        if [[ $# -lt 1 ]]; then
            echo "Usage: $0 attach <ioc_name>  (detach with Ctrl+A then D)" >&2
            exit 1
        fi
        exec screen -r "ioc_${1}"
        ;;
    -h|--help|help)
        sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
        ;;
    *)
        # Allow passing IOC names directly as shorthand for 'start <ioc...>'
        start_found=0
        for entry in "${IOC_REGISTRY[@]}"; do
            IFS='|' read -r name script pv desc <<< "$entry"
            if [[ "$name" == "$ACTION" ]]; then
                start_found=1
                break
            fi
        done
        if [[ "$start_found" -eq 1 ]]; then
            for entry in "${IOC_REGISTRY[@]}"; do
                IFS='|' read -r name script pv desc <<< "$entry"
                matches_filter "$name" "$ACTION" "$@" || continue
                start_one_ioc "$name" "$script" "$desc"
            done
        else
            echo "ERROR: Unknown command '$ACTION'. Run '$0 --help' for usage." >&2
            exit 1
        fi
        ;;
esac
