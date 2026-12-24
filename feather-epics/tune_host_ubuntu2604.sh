#!/usr/bin/env bash
# ==============================================================================
# tune_host_ubuntu2604.sh
#
# Linux kernel, NIC, and firewall tuning for ALS-PSD EPICS hosts running:
#   - Up to 4+ Basler GigE Vision cameras (ADAravis UDP streaming)
#   - Elasticsearch 8.x (ChannelFinder backend mmap requirement)
#   - Multiple local + subnet EPICS Channel Access & PVAccess IOCs
#
# Usage:
#   ./tune_host_ubuntu2604.sh --check               # Inspect current host settings (no sudo)
#   sudo ./tune_host_ubuntu2604.sh [options]        # Apply persistent host tuning
#
# Options:
#   --check              Read-only audit of current kernel, NIC, and firewall state
#   --subnet CIDR        Instrument subnet CIDR (default: 192.168.10.0/24)
#   --camera-nic IFACE   NIC connected to instrument subnet (auto-detected if omitted)
#   --mtu BYTES          Optional NIC MTU (e.g. 9000 for Jumbo Frames if switch supports it)
#   --skip-ufw           Skip UFW firewall rule configuration
#   -h, --help           Show this help message
# ==============================================================================

set -euo pipefail

MODE="apply"
SUBNET_CIDR="${SUBNET_CIDR:-192.168.10.0/24}"
CAMERA_NIC="${CAMERA_NIC:-}"
TARGET_MTU=""
SKIP_UFW=0

# Recommended kernel thresholds
REC_RMEM_MAX=33554432        # 32 MB max UDP receive buffer (4x GigE Vision cameras)
REC_RMEM_DEFAULT=8388608     # 8 MB default socket receive buffer
REC_WMEM_MAX=16777216        # 16 MB max send buffer (large CA/PVA image arrays)
REC_NETDEV_BACKLOG=10000     # Prevent packet drops during multi-camera bursts
REC_VM_MAX_MAP_COUNT=262144  # Minimum required by Elasticsearch 8.x

while [[ $# -gt 0 ]]; do
    case "$1" in
        --check)
            MODE="check"; shift ;;
        --subnet)
            SUBNET_CIDR="$2"; shift 2 ;;
        --camera-nic)
            CAMERA_NIC="$2"; shift 2 ;;
        --mtu)
            TARGET_MTU="$2"; shift 2 ;;
        --jumbo-frames)
            TARGET_MTU="9000"; shift ;;
        --skip-ufw)
            SKIP_UFW=1; shift ;;
        -h|--help)
            sed -n '2,23p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *)
            echo "ERROR: Unknown argument: $1" >&2
            exit 1 ;;
    esac
done

# Auto-detect the NIC bound to the instrument subnet (e.g., 192.168.10.0/24 -> eno2)
detect_camera_nic() {
    if [[ -n "$CAMERA_NIC" ]]; then
        echo "$CAMERA_NIC"
        return 0
    fi
    local subnet_prefix="${SUBNET_CIDR%.*}."
    ip -o -4 addr show 2>/dev/null | awk -v pfx="$subnet_prefix" '$4 ~ "^"pfx {print $2; exit}' || true
}

NIC="$(detect_camera_nic)"

check_sysctl_ge() {
    local key="$1"
    local min_val="$2"
    local label="$3"
    local cur
    cur="$(sysctl -n "$key" 2>/dev/null || echo 0)"
    if (( cur >= min_val )); then
        printf "  [OK]   %-28s = %-12s (>= %s — %s)\n" "$key" "$cur" "$min_val" "$label"
    else
        printf "  [WARN] %-28s = %-12s (recommended >= %s — %s)\n" "$key" "$cur" "$min_val" "$label"
    fi
}

print_audit() {
    echo "=================================================================="
    echo "  ALS-PSD Host Tuning Audit (Subnet: ${SUBNET_CIDR})"
    echo "=================================================================="
    check_sysctl_ge "net.core.rmem_max"           "$REC_RMEM_MAX"         "GigE Vision max UDP RX buffer"
    check_sysctl_ge "net.core.rmem_default"       "$REC_RMEM_DEFAULT"     "Default socket RX buffer"
    check_sysctl_ge "net.core.wmem_max"           "$REC_WMEM_MAX"         "EPICS CA/PVA array TX buffer"
    check_sysctl_ge "net.core.netdev_max_backlog" "$REC_NETDEV_BACKLOG"   "NIC burst packet backlog"
    check_sysctl_ge "vm.max_map_count"            "$REC_VM_MAX_MAP_COUNT" "Elasticsearch mmap limit"

    echo ""
    if [[ -n "$NIC" && -d "/sys/class/net/$NIC" ]]; then
        local cur_mtu
        cur_mtu="$(cat "/sys/class/net/$NIC/mtu" 2>/dev/null || echo "unknown")"
        echo "  [NIC]  Instrument interface: $NIC (current MTU: $cur_mtu)"
        if (( cur_mtu >= 9000 )); then
            echo "         Jumbo Frames: ENABLED (MTU $cur_mtu)"
        else
            echo "         Jumbo Frames: standard MTU $cur_mtu (pass --jumbo-frames ONLY if Ethernet switch also has Jumbo Frames enabled)"
        fi
        if command -v ethtool >/dev/null 2>&1; then
            local rx_cur rx_max
            rx_max="$(ethtool -g "$NIC" 2>/dev/null | awk '/Pre-set maximums:/{f=1;next} /Current hardware/{f=0} f && /^RX:/{print $2; exit}' || true)"
            rx_cur="$(ethtool -g "$NIC" 2>/dev/null | awk '/Current hardware settings:/{f=1;next} f && /^RX:/{print $2; exit}' || true)"
            [[ -n "$rx_cur" ]] && echo "         NIC RX Ring : current=${rx_cur}, hardware_max=${rx_max:-unknown}"
        fi
    else
        echo "  [NIC]  No active interface detected on ${SUBNET_CIDR} yet (pass --camera-nic <iface> once configured)"
    fi

    if command -v ufw >/dev/null 2>&1; then
        local ufw_state
        ufw_state="$(ufw status 2>/dev/null | head -n 1 || echo "inactive / requires root to inspect")"
        echo "  [UFW]  Firewall status: ${ufw_state}"
    fi
    echo "=================================================================="
}

if [[ "$MODE" == "check" ]]; then
    print_audit
    exit 0
fi

if [[ "${EUID}" -ne 0 ]]; then
    echo "ERROR: Applying kernel/NIC/firewall tuning requires root. Run:" >&2
    echo "  sudo $0 $*" >&2
    echo "Or run a read-only check without sudo:" >&2
    echo "  $0 --check" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# 1. Persistent sysctl settings (/etc/sysctl.d/99-alspsd-epics.conf)
# ------------------------------------------------------------------------------
CUR_MMAP="$(sysctl -n vm.max_map_count 2>/dev/null || echo 0)"
FINAL_MMAP="$REC_VM_MAX_MAP_COUNT"
if (( CUR_MMAP > FINAL_MMAP )); then
    FINAL_MMAP="$CUR_MMAP"
fi

SYSCTL_FILE="/etc/sysctl.d/99-alspsd-epics.conf"
echo "==> Writing persistent kernel parameters to ${SYSCTL_FILE}..."
cat > "$SYSCTL_FILE" <<EOF
# ALS-PSD EPICS, Basler GigE Vision (ADAravis), & Elasticsearch tuning
net.core.rmem_max = ${REC_RMEM_MAX}
net.core.rmem_default = ${REC_RMEM_DEFAULT}
net.core.wmem_max = ${REC_WMEM_MAX}
net.core.netdev_max_backlog = ${REC_NETDEV_BACKLOG}
vm.max_map_count = ${FINAL_MMAP}
EOF

sysctl --system >/dev/null
echo "    Applied sysctl settings (rmem_max=32MB, vm.max_map_count=${FINAL_MMAP})."

# ------------------------------------------------------------------------------
# 2. Instrument NIC Optimization (RX ring buffer + optional Jumbo Frames MTU)
# ------------------------------------------------------------------------------
if [[ -n "$NIC" && -d "/sys/class/net/$NIC" ]]; then
    echo "==> Tuning instrument network interface: ${NIC}..."
    if command -v ethtool >/dev/null 2>&1; then
        RX_MAX="$(ethtool -g "$NIC" 2>/dev/null | awk '/Pre-set maximums:/{f=1;next} /Current hardware/{f=0} f && /^RX:/{print $2; exit}' || true)"
        if [[ -n "$RX_MAX" && "$RX_MAX" =~ ^[0-9]+$ ]]; then
            ethtool -G "$NIC" rx "$RX_MAX" 2>/dev/null && \
                echo "    Raised ${NIC} RX ring buffer to hardware max (${RX_MAX})" || true
        fi
    fi

    if [[ -n "$TARGET_MTU" ]]; then
        ip link set dev "$NIC" mtu "$TARGET_MTU"
        echo "    Set runtime MTU=${TARGET_MTU} on ${NIC}"
        if command -v nmcli >/dev/null 2>&1; then
            CONN_NAME="$(nmcli -g GENERAL.CONNECTION device show "$NIC" 2>/dev/null || true)"
            if [[ -n "$CONN_NAME" && "$CONN_NAME" != "--" ]]; then
                nmcli connection modify "$CONN_NAME" 802-3-ethernet.mtu "$TARGET_MTU" && \
                    echo "    Persisted MTU=${TARGET_MTU} in NetworkManager connection '${CONN_NAME}'" || true
            fi
        fi
    fi

    # Persist NIC RX ring tuning across reboots via networkd-dispatcher if installed
    if [[ -d /etc/networkd-dispatcher/routable.d ]]; then
        HOOK_FILE="/etc/networkd-dispatcher/routable.d/50-alspsd-epics-nic"
        cat > "$HOOK_FILE" <<HOOKEOF
#!/usr/bin/env bash
if [[ "\${IFACE:-}" == "${NIC}" ]]; then
    if command -v ethtool >/dev/null 2>&1; then
        rx_max="\$(ethtool -g "${NIC}" 2>/dev/null | awk '/Pre-set maximums:/{f=1;next} /Current hardware/{f=0} f && /^RX:/{print \$2; exit}')"
        [[ -n "\$rx_max" ]] && ethtool -G "${NIC}" rx "\$rx_max" 2>/dev/null || true
    fi
    ${TARGET_MTU:+ip link set dev "${NIC}" mtu "${TARGET_MTU}" 2>/dev/null || true}
fi
HOOKEOF
        chmod 755 "$HOOK_FILE"
    fi
else
    echo "==> [Note] Instrument NIC for ${SUBNET_CIDR} not yet active; skipped NIC ring/MTU step."
fi

# ------------------------------------------------------------------------------
# 3. Firewall Rules (if UFW is installed and active)
# ------------------------------------------------------------------------------
if [[ "$SKIP_UFW" -eq 0 ]] && command -v ufw >/dev/null 2>&1; then
    if ufw status 2>/dev/null | head -n 1 | grep -q "Status: active"; then
        echo "==> Configuring UFW rules for EPICS & GigE Vision subnet (${SUBNET_CIDR})..."
        # Allow all traffic (including ephemeral GigE Vision UDP stream ports) from instrument subnet
        ufw allow from "$SUBNET_CIDR" comment "ALS-PSD Instruments & GigE Vision Cameras" >/dev/null
        # Allow EPICS CA, PVA, Archiver Appliance, and ChannelFinder for lab clients
        ufw allow 5064:5065/tcp comment "EPICS Channel Access TCP" >/dev/null
        ufw allow 5064:5065/udp comment "EPICS Channel Access UDP" >/dev/null
        ufw allow 5075:5076/tcp comment "EPICS PVAccess TCP" >/dev/null
        ufw allow 5075:5076/udp comment "EPICS PVAccess UDP" >/dev/null
        ufw allow 17665/tcp comment "EPICS Archiver Appliance UI" >/dev/null
        ufw allow 8080/tcp comment "EPICS ChannelFinder HTTP" >/dev/null
        echo "    Updated UFW rules."
    else
        echo "==> UFW firewall is inactive; no firewall rules needed."
    fi
fi

echo ""
print_audit
