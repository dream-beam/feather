#!/usr/bin/env bash
# Wrapper invoked by the Desktop launcher for EPICS Archiver & ChannelFinder
set -uo pipefail

ACTION="${1:-start}"
EPICS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "=================================================================="
echo "  ALS-PSD EPICS Services (${ACTION})"
echo "=================================================================="

case "$ACTION" in
    start)
        "${EPICS_DIR}/start_all_services.sh" start
        echo ""
        "${EPICS_DIR}/start_all_services.sh" status
        if command -v notify-send >/dev/null 2>&1; then
            notify-send -i "${EPICS_DIR}/services/epics_services.svg" \
                "EPICS Services Ready" \
                "Archiver (localhost:17665) & ChannelFinder (localhost:8080) are running." || true
        fi
        ;;
    start-all)
        "${EPICS_DIR}/start_all_iocs.sh" start
        echo ""
        "${EPICS_DIR}/start_all_services.sh" start
        echo ""
        "${EPICS_DIR}/start_all_iocs.sh" status
        echo ""
        "${EPICS_DIR}/start_all_services.sh" status
        if command -v notify-send >/dev/null 2>&1; then
            notify-send -i "${EPICS_DIR}/services/epics_services.svg" \
                "EPICS IOCs & Services Ready" \
                "All IOCs, Archiver (17665), and ChannelFinder (8080) are running." || true
        fi
        ;;
    status)
        "${EPICS_DIR}/start_all_services.sh" status
        echo ""
        "${EPICS_DIR}/start_all_iocs.sh" status
        ;;
    stop)
        "${EPICS_DIR}/start_all_services.sh" stop
        if command -v notify-send >/dev/null 2>&1; then
            notify-send -i "${EPICS_DIR}/services/epics_services.svg" \
                "EPICS Services Stopped" \
                "EPICS Archiver Appliance & ChannelFinder stopped." || true
        fi
        ;;
esac

echo ""
echo "Archiver Web UI : http://localhost:17665/mgmt/ui/index.html"
echo "ChannelFinder   : http://localhost:8080/ChannelFinder/resources/channels"
echo ""
read -r -t 15 -p "Press Enter to close (auto-closes in 15s)..." || true
