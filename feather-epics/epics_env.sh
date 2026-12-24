#!/usr/bin/env bash
# ==============================================================================
# epics_env.sh — ALS-PSD EPICS Shell Environment
#
# Source from ~/.bashrc (or manually via: source ~/epics/epics_env.sh):
#   - Configures EPICS Base binaries & libraries in PATH / LD_LIBRARY_PATH
#   - Configures Channel Access for dual-NIC hosts + 192.168.10.0/24 subnet
#     (prevents duplicate-PV warnings and reaches all local/remote IOCs)
#   - Raises EPICS_CA_MAX_ARRAY_BYTES to 80 MB for high-resolution Basler
#     GigE Vision camera frames (up to 24.5 MP / 16-bit / RGB)
#   - Exposes Aravis CLI tools (arv-tool-0.8) if present in support/aravis-sysroot
# ==============================================================================

_epics_prepend_path() {
    local var_name="$1"
    local dir_path="$2"
    [[ -d "$dir_path" ]] || return 0
    local current_val="${!var_name:-}"
    case ":${current_val}:" in
        *":${dir_path}:"*) ;;
        "::") export "${var_name}=${dir_path}" ;;
        *)    export "${var_name}=${dir_path}:${current_val}" ;;
    esac
}

export EPICS_ROOT="${EPICS_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
export EPICS_BASE="${EPICS_BASE:-${EPICS_ROOT}/base}"

if [[ -x "${EPICS_BASE}/startup/EpicsHostArch" ]]; then
    export EPICS_HOST_ARCH="$("${EPICS_BASE}/startup/EpicsHostArch")"
    _epics_prepend_path PATH "${EPICS_BASE}/bin/${EPICS_HOST_ARCH}"
    _epics_prepend_path LD_LIBRARY_PATH "${EPICS_BASE}/lib/${EPICS_HOST_ARCH}"
fi

# Expose user-space Aravis GigE Vision tools (e.g., arv-tool-0.8) if installed
if [[ -d "${EPICS_ROOT}/support/aravis-sysroot/usr/bin" ]]; then
    _epics_prepend_path PATH "${EPICS_ROOT}/support/aravis-sysroot/usr/bin"
    _epics_prepend_path LD_LIBRARY_PATH "${EPICS_ROOT}/support/aravis-sysroot/usr/lib/x86_64-linux-gnu"
fi

# Channel Access & PVAccess client/server networking:
#   - Use subnet broadcast (192.168.10.255) with AUTO_ADDR_LIST=NO so multiple
#     local IOCs on dual-NIC PCs all respond without duplicate-PV warnings.
export EPICS_CA_AUTO_ADDR_LIST="${EPICS_CA_AUTO_ADDR_LIST:-NO}"
export EPICS_CA_ADDR_LIST="${EPICS_CA_ADDR_LIST:-192.168.10.255}"

# Allow up to 80 MB arrays over Channel Access (24.5 MP 16-bit Basler a2A5328-4gmPRO = ~49.1 MB)
export EPICS_CA_MAX_ARRAY_BYTES="${EPICS_CA_MAX_ARRAY_BYTES:-80000000}"

unset -f _epics_prepend_path
