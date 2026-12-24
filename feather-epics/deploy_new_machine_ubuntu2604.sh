#!/usr/bin/env bash
# ==============================================================================
# deploy_new_machine_ubuntu2604.sh
#
# End-to-end turnkey deployment script for a brand-new Ubuntu 26.04 LTS machine.
# Runs the entire ALS-PSD EPICS stack installation in order:
#
#   Stage 1: Ubuntu 26.04 APT prerequisites (compilers, TIRPC, Aravis, screen...)
#   Stage 2: Linux kernel, NIC & firewall tuning (tune_host_ubuntu2604.sh)
#   Stage 3: EPICS Base R7.0.10 (clone, Ubuntu 26.04 GCC 15 patch, & compile)
#   Stage 4: Shell environment (epics_env.sh + ~/.bashrc integration)
#   Stage 5: synApps R6-3 support modules (install_synapps_ubuntu2604.sh)
#   Stage 6: ALS-PSD Hardware IOCs (install_iocs_ubuntu2604.sh)
#   Stage 7: Archiver Appliance 2.5.0 + ChannelFinder 5.2.1 + Desktop Icon
#   Stage 8: (Optional --start-all) Start IOCs + Services & sync ChannelFinder PVs
#
# Usage on a brand-new Ubuntu 26.04 PC:
#   # Copy the scripts directory (or git repo) to ~/epics, then run:
#   cd ~/epics
#   ./deploy_new_machine_ubuntu2604.sh --start-all
#
# Options:
#   --epics-dir DIR       Root EPICS directory (default: directory of this script)
#   --epics-base-tag TAG  EPICS Base git tag/branch (default: R7.0.10)
#   --subnet CIDR         Instrument subnet CIDR (default: 192.168.10.0/24)
#   --ca-addr-list IP     EPICS_CA_ADDR_LIST broadcast IP (default: 192.168.10.255)
#   --camera-nic IFACE    Instrument NIC name (auto-detected from --subnet if omitted)
#   --jumbo-frames        Enable MTU 9000 on instrument NIC (requires Jumbo-enabled switch)
#   --skip-sudo           Skip Stage 1 (apt) & Stage 2 (sysctl/NIC/ufw) when running without sudo
#   --skip-synapps        Skip Stage 5 if synApps is already built
#   --skip-iocs           Skip Stage 6 if IOCs are already built
#   --skip-services       Skip Stage 7 (Archiver Appliance & ChannelFinder)
#   --rebuild-base        Force clean rebuild of EPICS Base even if already compiled
#   --start-all           Start all IOCs & services and sync PVs to ChannelFinder at the end
#   --jobs N, -j N        Parallel make jobs (default: $(nproc))
#   --dry-run             Print every planned action and validate companion scripts without changes
#   -h, --help            Show this help message
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EPICS_DIR="${EPICS_DIR:-$SCRIPT_DIR}"
EPICS_BASE_REPO="https://github.com/epics-base/epics-base.git"
EPICS_BASE_TAG="R7.0.10"
SUBNET_CIDR="192.168.10.0/24"
CA_ADDR_LIST="192.168.10.255"
CAMERA_NIC=""
JUMBO_FRAMES=0
SKIP_SUDO=0
SKIP_SYNAPPS=0
SKIP_IOCS=0
SKIP_SERVICES=0
REBUILD_BASE=0
START_ALL=0
JOBS="$(nproc)"
DRY_RUN=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --epics-dir)
            EPICS_DIR="$2"; shift 2 ;;
        --epics-base-tag)
            EPICS_BASE_TAG="$2"; shift 2 ;;
        --subnet)
            SUBNET_CIDR="$2"; shift 2 ;;
        --ca-addr-list)
            CA_ADDR_LIST="$2"; shift 2 ;;
        --camera-nic)
            CAMERA_NIC="$2"; shift 2 ;;
        --jumbo-frames)
            JUMBO_FRAMES=1; shift ;;
        --skip-sudo)
            SKIP_SUDO=1; shift ;;
        --skip-synapps)
            SKIP_SYNAPPS=1; shift ;;
        --skip-iocs)
            SKIP_IOCS=1; shift ;;
        --skip-services)
            SKIP_SERVICES=1; shift ;;
        --rebuild-base)
            REBUILD_BASE=1; shift ;;
        --start-all)
            START_ALL=1; shift ;;
        --jobs|-j)
            JOBS="$2"; shift 2 ;;
        --dry-run)
            DRY_RUN=1; shift ;;
        -h|--help)
            sed -n '2,38p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *)
            echo "ERROR: Unknown argument: $1" >&2
            exit 1 ;;
    esac
done

EPICS_DIR="$(realpath -m "$EPICS_DIR")"
BASE_DIR="${EPICS_DIR}/base"
SUPPORT_DIR="${EPICS_DIR}/support"
IOCS_DIR="${EPICS_DIR}/iocs"
SERVICES_DIR="${EPICS_DIR}/services"

run_cmd() {
    if [[ "$DRY_RUN" -eq 1 ]]; then
        echo "  [DRY-RUN] $*"
    else
        "$@"
    fi
}

banner() {
    echo ""
    echo "=============================================================================="
    echo "  $1"
    echo "=============================================================================="
}

# Verify companion installer scripts are present alongside this script
REQUIRED_SCRIPTS=(
    "tune_host_ubuntu2604.sh"
    "install_synapps_ubuntu2604.sh"
    "install_iocs_ubuntu2604.sh"
    "install_services_ubuntu2604.sh"
    "start_all_iocs.sh"
    "start_all_services.sh"
)
for s in "${REQUIRED_SCRIPTS[@]}"; do
    if [[ ! -f "${SCRIPT_DIR}/${s}" ]]; then
        echo "ERROR: Required companion script missing: ${SCRIPT_DIR}/${s}" >&2
        exit 1
    fi
done

banner "ALS-PSD Ubuntu 26.04 Full EPICS Deployment"
echo "  Target EPICS Root : ${EPICS_DIR}"
echo "  EPICS Base        : ${BASE_DIR} (${EPICS_BASE_TAG})"
echo "  synApps Support   : ${SUPPORT_DIR}"
echo "  Hardware IOCs     : ${IOCS_DIR}"
echo "  Services          : ${SERVICES_DIR} (Archiver 17665 + ChannelFinder 8080)"
echo "  Instrument Subnet : ${SUBNET_CIDR} (EPICS_CA_ADDR_LIST=${CA_ADDR_LIST})"
echo "  Parallel Jobs     : ${JOBS}"
[[ "$DRY_RUN" -eq 1 ]] && echo "  Mode              : DRY-RUN (no system/disk changes)"

mkdir -p "$EPICS_DIR"

# ------------------------------------------------------------------------------
# Stage 1: Ubuntu 26.04 APT Packages
# ------------------------------------------------------------------------------
banner "Stage 1/7: Ubuntu 26.04 LTS System & Build Dependencies"
APT_PACKAGES=(
    # Core build toolchain & utilities
    build-essential gcc g++ make cmake pkgconf perl
    python3 python3-pip python3-venv python3-requests
    git curl wget tar bzip2 xz-utils unzip jq
    screen ethtool net-tools iproute2 libnotify-bin
    # Ubuntu 26.04 EPICS & synApps library substitutions
    re2c rpcsvc-proto libtirpc-dev
    libreadline-dev libncurses-dev
    libpcre2-dev libxml2-dev libssl-dev zlib1g-dev libbz2-dev libboost-dev
    libusb-dev libusb-1.0-0-dev libhidapi-dev
    libnet1-dev libpcap-dev
    libx11-dev libxext-dev libxt-dev libxrender-dev libxft-dev libmotif-dev x11proto-dev
    libglib2.0-dev libgio-2.0-dev
    # Aravis 0.8 GigE Vision SDK & CLI tools for Basler cameras
    libaravis-0.8-0 libaravis-dev aravis-tools aravis-tools-cli
)

if [[ "$SKIP_SUDO" -eq 1 ]]; then
    echo "  [SKIP] --skip-sudo passed; skipping apt-get install."
else
    run_cmd sudo apt-get update
    run_cmd sudo apt-get install -y "${APT_PACKAGES[@]}"
fi

# ------------------------------------------------------------------------------
# Stage 2: Linux Kernel, NIC & Firewall Tuning
# ------------------------------------------------------------------------------
banner "Stage 2/7: Linux Kernel (UDP/mmap), NIC & Firewall Tuning"
TUNE_ARGS=(--subnet "$SUBNET_CIDR")
[[ -n "$CAMERA_NIC" ]] && TUNE_ARGS+=(--camera-nic "$CAMERA_NIC")
[[ "$JUMBO_FRAMES" -eq 1 ]] && TUNE_ARGS+=(--jumbo-frames)

if [[ "$SKIP_SUDO" -eq 1 ]]; then
    echo "  [SKIP] --skip-sudo passed; running read-only host audit instead:"
    "${SCRIPT_DIR}/tune_host_ubuntu2604.sh" --check || true
else
    run_cmd sudo "${SCRIPT_DIR}/tune_host_ubuntu2604.sh" "${TUNE_ARGS[@]}"
fi

# ------------------------------------------------------------------------------
# Stage 3: EPICS Base R7.0.10 (Clone + Ubuntu 26.04 GCC 15 Patch + Build)
# ------------------------------------------------------------------------------
banner "Stage 3/7: EPICS Base (${EPICS_BASE_TAG}) in ${BASE_DIR}"
write_epics_base_config() {
    cat > "${BASE_DIR}/configure/CONFIG_SITE.local" <<'EOF'
# Ubuntu 26.04 LTS (GCC 15+) C17 & legacy C compatibility
ifeq ($(findstring -std=gnu17,$(USR_CFLAGS)),)
  USR_CFLAGS += -std=gnu17 -Wno-error=incompatible-pointer-types -Wno-error=int-conversion -Wno-error=implicit-int -Wno-error=stringop-truncation
  USR_CXXFLAGS += -Wno-error=stringop-truncation
endif
EOF
}

if [[ "$DRY_RUN" -eq 1 ]]; then
    if [[ -x "${BASE_DIR}/bin/linux-x86_64/softIoc" && "$REBUILD_BASE" -eq 0 ]]; then
        echo "  [DRY-RUN] EPICS Base already compiled at ${BASE_DIR} (would skip build)"
    else
        echo "  [DRY-RUN] git clone --recursive --branch ${EPICS_BASE_TAG} ${EPICS_BASE_REPO} ${BASE_DIR}"
        echo "  [DRY-RUN] Write Ubuntu 26.04 GCC 15 CONFIG_SITE.local & make -C ${BASE_DIR} -j${JOBS}"
    fi
else
    if [[ ! -d "${BASE_DIR}/.git" && ! -f "${BASE_DIR}/include/epicsVersion.h" ]]; then
        echo "==> Cloning EPICS Base (${EPICS_BASE_TAG}) from ${EPICS_BASE_REPO}..."
        git clone --recursive --branch "${EPICS_BASE_TAG}" "${EPICS_BASE_REPO}" "${BASE_DIR}"
    fi

    write_epics_base_config
    EPICS_HOST_ARCH="$("${BASE_DIR}/startup/EpicsHostArch")"

    if [[ "$REBUILD_BASE" -eq 1 ]]; then
        echo "==> Cleaning EPICS Base (--rebuild-base)..."
        make -C "${BASE_DIR}" distclean || true
        write_epics_base_config
    fi

    if [[ ! -x "${BASE_DIR}/bin/${EPICS_HOST_ARCH}/softIoc" || ! -x "${BASE_DIR}/bin/${EPICS_HOST_ARCH}/caget" ]]; then
        echo "==> Compiling EPICS Base (${EPICS_HOST_ARCH}) with ${JOBS} jobs..."
        make -C "${BASE_DIR}" -j"${JOBS}"
    else
        echo "  [OK] EPICS Base already built at ${BASE_DIR}/bin/${EPICS_HOST_ARCH}"
    fi
fi

# ------------------------------------------------------------------------------
# Stage 4: Shell Environment (epics_env.sh + ~/.bashrc)
# ------------------------------------------------------------------------------
banner "Stage 4/7: Shell Environment (${EPICS_DIR}/epics_env.sh & ~/.bashrc)"
write_epics_env_and_bashrc() {
    cat > "${EPICS_DIR}/epics_env.sh" <<EOF
#!/usr/bin/env bash
# ==============================================================================
# epics_env.sh — ALS-PSD EPICS Shell Environment
# ==============================================================================

_epics_prepend_path() {
    local var_name="\$1"
    local dir_path="\$2"
    [[ -d "\$dir_path" ]] || return 0
    local current_val="\${!var_name:-}"
    case ":\${current_val}:" in
        *":\${dir_path}:"*) ;;
        "::") export "\${var_name}=\${dir_path}" ;;
        *)    export "\${var_name}=\${dir_path}:\${current_val}" ;;
    esac
}

export EPICS_ROOT="\${EPICS_ROOT:-\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)}"
export EPICS_BASE="\${EPICS_BASE:-\${EPICS_ROOT}/base}"

if [[ -x "\${EPICS_BASE}/startup/EpicsHostArch" ]]; then
    export EPICS_HOST_ARCH="\$("\${EPICS_BASE}/startup/EpicsHostArch")"
    _epics_prepend_path PATH "\${EPICS_BASE}/bin/\${EPICS_HOST_ARCH}"
    _epics_prepend_path LD_LIBRARY_PATH "\${EPICS_BASE}/lib/\${EPICS_HOST_ARCH}"
fi

if [[ -d "\${EPICS_ROOT}/support/aravis-sysroot/usr/bin" ]]; then
    _epics_prepend_path PATH "\${EPICS_ROOT}/support/aravis-sysroot/usr/bin"
    _epics_prepend_path LD_LIBRARY_PATH "\${EPICS_ROOT}/support/aravis-sysroot/usr/lib/x86_64-linux-gnu"
fi

export EPICS_CA_AUTO_ADDR_LIST="\${EPICS_CA_AUTO_ADDR_LIST:-NO}"
export EPICS_CA_ADDR_LIST="\${EPICS_CA_ADDR_LIST:-${CA_ADDR_LIST}}"
export EPICS_CA_MAX_ARRAY_BYTES="\${EPICS_CA_MAX_ARRAY_BYTES:-50000000}"

unset -f _epics_prepend_path
EOF
    chmod +x "${EPICS_DIR}/epics_env.sh"

    local bashrc="${HOME}/.bashrc"
    touch "$bashrc"
    if ! grep -Fq "${EPICS_DIR}/epics_env.sh" "$bashrc" && ! grep -Fq '${HOME}/epics/epics_env.sh' "$bashrc"; then
        cat >> "$bashrc" <<EOF

# ALS-PSD EPICS environment (Base, CA subnet broadcast, 40 MB image arrays, Aravis CLI)
if [ -f "${EPICS_DIR}/epics_env.sh" ]; then
    . "${EPICS_DIR}/epics_env.sh"
fi
EOF
        echo "  Added epics_env.sh hook to ${bashrc}"
    else
        echo "  [OK] ${bashrc} already sources epics_env.sh"
    fi
}

if [[ "$DRY_RUN" -eq 1 ]]; then
    echo "  [DRY-RUN] Write ${EPICS_DIR}/epics_env.sh (EPICS_CA_ADDR_LIST=${CA_ADDR_LIST}, EPICS_CA_MAX_ARRAY_BYTES=40000000)"
    echo "  [DRY-RUN] Ensure ~/.bashrc sources ${EPICS_DIR}/epics_env.sh"
else
    write_epics_env_and_bashrc
    # shellcheck disable=SC1091
    source "${EPICS_DIR}/epics_env.sh"
fi

# ------------------------------------------------------------------------------
# Stage 5: synApps Support Modules
# ------------------------------------------------------------------------------
banner "Stage 5/7: synApps Support Modules (${SUPPORT_DIR})"
if [[ "$SKIP_SYNAPPS" -eq 1 ]]; then
    echo "  [SKIP] --skip-synapps passed."
else
    run_cmd "${SCRIPT_DIR}/install_synapps_ubuntu2604.sh" \
        --epics-base "${BASE_DIR}" \
        --support-dir "${SUPPORT_DIR}" \
        --ad-submodules "ADGenICam ADAravis" \
        --jobs "${JOBS}"
fi

# ------------------------------------------------------------------------------
# Stage 6: ALS-PSD Hardware IOCs
# ------------------------------------------------------------------------------
banner "Stage 6/7: ALS-PSD Hardware IOCs (${IOCS_DIR})"
if [[ "$SKIP_IOCS" -eq 1 ]]; then
    echo "  [SKIP] --skip-iocs passed."
else
    run_cmd "${SCRIPT_DIR}/install_iocs_ubuntu2604.sh" \
        --epics-base "${BASE_DIR}" \
        --support-dir "${SUPPORT_DIR}" \
        --iocs-dir "${IOCS_DIR}" \
        --jobs "${JOBS}"
fi

# ------------------------------------------------------------------------------
# Stage 7: Archiver Appliance 2.5.0 + ChannelFinder 5.2.1 + Desktop Icon
# ------------------------------------------------------------------------------
banner "Stage 7/7: EPICS Archiver Appliance & ChannelFinder (${SERVICES_DIR})"
if [[ "$SKIP_SERVICES" -eq 1 ]]; then
    echo "  [SKIP] --skip-services passed."
else
    run_cmd "${SCRIPT_DIR}/install_services_ubuntu2604.sh" \
        --services-dir "${SERVICES_DIR}" \
        --ca-addr-list "${CA_ADDR_LIST}"
fi

# ------------------------------------------------------------------------------
# Optional Stage 8: Start All IOCs + Services & Sync ChannelFinder PVs
# ------------------------------------------------------------------------------
if [[ "$START_ALL" -eq 1 ]]; then
    banner "Starting All IOCs, Services & Syncing ChannelFinder"
    run_cmd "${SCRIPT_DIR}/start_all_iocs.sh" start
    run_cmd "${SCRIPT_DIR}/start_all_services.sh" start
    if [[ -x "${SCRIPT_DIR}/sync_pvs_to_channelfinder.py" ]]; then
        run_cmd "${SCRIPT_DIR}/sync_pvs_to_channelfinder.py" --archive-core
    fi
    run_cmd "${SCRIPT_DIR}/start_all_iocs.sh" status
    run_cmd "${SCRIPT_DIR}/start_all_services.sh" status
fi

banner "Deployment Complete!"
cat <<EOF
Next steps (if you did not pass --start-all):
  1. Open a new terminal (or run: source ${EPICS_DIR}/epics_env.sh)
  2. Start all hardware IOCs : ${SCRIPT_DIR}/start_all_iocs.sh start
  3. Start Archiver & CF     : ${SCRIPT_DIR}/start_all_services.sh start
     (or double-click "EPICS Archiver & ChannelFinder" on the Desktop)
  4. Sync PVs to CF/Archiver : ${SCRIPT_DIR}/sync_pvs_to_channelfinder.py --archive-core
EOF
