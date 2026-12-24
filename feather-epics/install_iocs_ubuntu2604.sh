#!/usr/bin/env bash
# ==============================================================================
# install_iocs_ubuntu2604.sh
#
# Reproducibly downloads required driver/SDK sources (from GitHub & Ubuntu 26.04
# packages), generates, configures, and compiles the ALS-PSD EPICS IOCs:
#
#   1. newport_xps35       (ALSPSD:XPS35:       - Newport XPS-RLD   @ 192.168.10.35)
#   2. newport_esp32       (ALSPSD:ESP32:       - Newport ESP302    @ 192.168.10.32)
#   3. labjack_t4_135      (ALSPSD:LABJACK135:  - LabJack T4        @ 192.168.10.135)
#   4. smaract_picoscale15 (ALSPSD:PICOSCALE15: - SmarAct PICOSCALE @ 192.168.10.15)
#   5. galil_rio123        (ALSPSD:GALILRIO123: - Galil RIO-47142   @ 192.168.10.123)
#   6. basler_131          (ALSPSD:BASLER131:   - Basler a2A1920    @ 192.168.10.131)
#   7. basler_162          (ALSPSD:BASLER162:   - Basler acA5472    @ 192.168.10.162)
#
# Upstream GitHub & SDK Download Sources:
#   - synApps support    : https://github.com/EPICS-synApps/support.git (via install_synapps_ubuntu2604.sh)
#   - Newport XPS driver : https://github.com/epics-modules/motor.git (R7-4)
#                          + submodule https://github.com/epics-modules/motorNewport.git
#   - LabJack T4 driver  : https://github.com/epics-modules/LabJack.git (R3-0)
#                          + https://github.com/labjack/ljm_constants.git (ljm_constants.json)
#   - SmarAct PICOSCALE  : https://github.com/allanbugyi/SMARACT_PICOSCALE_IOC.git (SmarAct SI C SDK)
#   - Galil RIO-47142    : https://github.com/epics-modules/asyn.git (R4-46)
#                          (reference: https://github.com/motorapp/Galil.git V4-1-17)
#   - Basler GigE Camera : https://github.com/areaDetector/areaDetector.git (R3-14)
#                          + https://github.com/areaDetector/ADGenICam.git
#                          + https://github.com/areaDetector/ADAravis.git
#                          + https://github.com/AravisProject/aravis (Ubuntu 26.04 aravis 0.8.34)
#
# Usage:
#   ./install_iocs_ubuntu2604.sh [options]
#
# Options:
#   --epics-base DIR    Path to EPICS Base (default: $HOME/epics/base)
#   --support-dir DIR   Path to synApps support (default: $HOME/epics/support)
#   --iocs-dir DIR      Target directory for IOCs (default: $HOME/epics/iocs)
#   --only IOC[,IOC...] Install/build only specific IOC(s) (comma-separated)
#   --download-only     Download sources & generate IOC files without compiling
#   --jobs N, -j N      Parallel make jobs (default: $(nproc))
#   --list              List all configured IOCs and their GitHub sources
#   -h, --help          Show this help message
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EPICS_BASE="${EPICS_BASE:-$HOME/epics/base}"
SUPPORT_DIR="${SUPPORT_DIR:-$HOME/epics/support}"
IOCS_DIR="${IOCS_DIR:-$HOME/epics/iocs}"
ONLY_IOCS=""
DOWNLOAD_ONLY=0
JOBS="$(nproc)"

# Registry of IOCs (add new IOC names here + an install_<name>() function below)
ALL_IOCS=(
    "newport_xps35"
    "newport_esp32"
    "labjack_t4_135"
    "smaract_picoscale15"
    "attocube_ids77"
    "galil_rio123"
    "basler_131"
    "basler_162"
    "thorlabs_kbd28253462"
)

# Upstream GitHub URLs & tags
GITHUB_THORLABS_APT_REPO="https://github.com/infn-epics/thorlabs-apt-motor.git"
GITHUB_ATTOCUBE_IDS_REPO="https://github.com/dream-beam/attocube-ids-epics-ioc.git"
GITHUB_MOTOR_REPO="https://github.com/epics-modules/motor.git"
GITHUB_MOTOR_TAG="R7-4"

GITHUB_LABJACK_REPO="https://github.com/epics-modules/LabJack.git"
GITHUB_LABJACK_TAG="R3-0"
GITHUB_LJM_CONSTANTS_URL="https://raw.githubusercontent.com/labjack/ljm_constants/master/LabJack/LJM/ljm_constants.json"

GITHUB_PICOSCALE_IOC_REPO="https://github.com/dream-beam/picoscale-epics-ioc.git"
GITHUB_SMARACT_SDK_REPO="https://github.com/allanbugyi/SMARACT_PICOSCALE_IOC.git"

GITHUB_GALIL_REF_REPO="https://github.com/motorapp/Galil.git"
GITHUB_GALIL_REF_TAG="V4-1-17"

GITHUB_AREADETECTOR_REPO="https://github.com/areaDetector/areaDetector.git"
GITHUB_AREADETECTOR_TAG="R3-14"
GITHUB_ADGENICAM_REPO="https://github.com/areaDetector/ADGenICam.git"
GITHUB_ADARAVIS_REPO="https://github.com/areaDetector/ADAravis.git"

print_ioc_sources() {
    cat <<EOF
Configured ALS-PSD EPICS IOCs (target: $IOCS_DIR):
  1. newport_xps35       | Prefix: ALSPSD:XPS35:       | IP: 192.168.10.35:5001
     Source: $GITHUB_MOTOR_REPO ($GITHUB_MOTOR_TAG, motorNewport submodule)
  2. newport_esp32       | Prefix: ALSPSD:ESP32:       | IP: 192.168.10.32:5001
     Source: $GITHUB_MOTOR_REPO ($GITHUB_MOTOR_TAG, Model 3 asynMotor ESP302 driver)
  3. labjack_t4_135      | Prefix: ALSPSD:LABJACK135:  | IP: 192.168.10.135
     Source: $GITHUB_LABJACK_REPO ($GITHUB_LABJACK_TAG) + $GITHUB_LJM_CONSTANTS_URL
  4. smaract_picoscale15 | Prefix: ALSPSD:PICOSCALE15: | IP: 192.168.10.15:55555
     Source: $GITHUB_PICOSCALE_IOC_REPO (64-bit async + NDStats/NDFFT + HDF5)
  5. galil_rio123        | Prefix: ALSPSD:GALILRIO123: | IP: 192.168.10.123:23
     Source: https://github.com/epics-modules/asyn.git + custom 0-10V TAO GalilRioDriver
             (reference: $GITHUB_GALIL_REF_REPO @ $GITHUB_GALIL_REF_TAG)
  6. basler_131          | Prefix: ALSPSD:BASLER131:   | IP: 192.168.10.131
     Source: $GITHUB_AREADETECTOR_REPO ($GITHUB_AREADETECTOR_TAG)
             + $GITHUB_ADGENICAM_REPO + $GITHUB_ADARAVIS_REPO + Aravis 0.8.34
  7. basler_162 (+ auto) | Prefix: ALSPSD:BASLER<IP>:  | IP: 192.168.10.162 (+ Ethernet scan)
     Source: $GITHUB_AREADETECTOR_REPO ($GITHUB_AREADETECTOR_TAG) + discover_and_build_basler_iocs.sh
  8. attocube_ids77      | Prefix: ALSPSD:IDS77:       | IP: 192.168.10.77
     Source: $GITHUB_ATTOCUBE_IDS_REPO
  9. thorlabs_kbd28253462| Prefix: ALSPSD:<MOD><SN>:   | USB (/dev/serial/by-id + auto-scan)
     Source: $GITHUB_THORLABS_APT_REPO (+ patches/thorlabs-apt-motor-kbd101.patch)
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --epics-base)
            EPICS_BASE="$2"; shift 2 ;;
        --support-dir)
            SUPPORT_DIR="$2"; shift 2 ;;
        --iocs-dir)
            IOCS_DIR="$2"; shift 2 ;;
        --only)
            ONLY_IOCS="$2"; shift 2 ;;
        --download-only)
            DOWNLOAD_ONLY=1; shift ;;
        --jobs|-j)
            JOBS="$2"; shift 2 ;;
        --list)
            print_ioc_sources; exit 0 ;;
        -h|--help)
            sed -n '2,42p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *)
            echo "ERROR: Unknown argument: $1" >&2
            exit 1 ;;
    esac
done

EPICS_BASE="$(realpath -m "$EPICS_BASE")"
SUPPORT_DIR="$(realpath -m "$SUPPORT_DIR")"
IOCS_DIR="$(realpath -m "$IOCS_DIR")"

if [[ ! -f "$EPICS_BASE/include/epicsVersion.h" ]]; then
    echo "ERROR: EPICS Base not found at $EPICS_BASE" >&2
    exit 1
fi

if [[ ! -d "$SUPPORT_DIR/asyn-R4-46" ]]; then
    echo "ERROR: synApps support not found at $SUPPORT_DIR." >&2
    echo "       Run $SCRIPT_DIR/install_synapps_ubuntu2604.sh first." >&2
    exit 1
fi

export EPICS_BASE
export EPICS_HOST_ARCH="$("$EPICS_BASE/startup/EpicsHostArch")"
export PATH="$EPICS_BASE/bin/$EPICS_HOST_ARCH:$PATH"
export LD_LIBRARY_PATH="$EPICS_BASE/lib/$EPICS_HOST_ARCH:${LD_LIBRARY_PATH:-}"
export GIT_TERMINAL_PROMPT=0

mkdir -p "$IOCS_DIR"

echo "==> EPICS_BASE      = $EPICS_BASE"
echo "==> EPICS_HOST_ARCH = $EPICS_HOST_ARCH"
echo "==> SUPPORT_DIR     = $SUPPORT_DIR"
echo "==> IOCS_DIR        = $IOCS_DIR"

should_install_ioc() {
    local name="$1"
    if [[ -z "$ONLY_IOCS" ]]; then
        return 0
    fi
    [[ ",${ONLY_IOCS}," == *",${name},"* ]]
}

# Helper: Scaffold an EPICS IOC skeleton with makeBaseApp.pl if not yet initialized
scaffold_ioc() {
    local name="$1"
    local dir="$IOCS_DIR/$name"
    mkdir -p "$dir"
    if [[ ! -f "$dir/Makefile" || ! -d "$dir/${name}App/src" ]]; then
        echo "    Scaffolding $name via makeBaseApp.pl..."
        (
            cd "$dir"
            "$EPICS_BASE/bin/$EPICS_HOST_ARCH/makeBaseApp.pl" -t ioc "$name"
            "$EPICS_BASE/bin/$EPICS_HOST_ARCH/makeBaseApp.pl" -i -t ioc -a "$EPICS_HOST_ARCH" -p "$name" "$name"
        )
    fi
    mkdir -p "$dir/iocBoot/ioc${name}/autosave"
}

build_ioc() {
    local name="$1"
    if [[ "$DOWNLOAD_ONLY" -eq 1 ]]; then
        echo "    [download-only] Skipping make for $name"
        return 0
    fi
    echo "    Compiling $name (-j$JOBS)..."
    make -C "$IOCS_DIR/$name" -j"$JOBS"
}

# ==============================================================================
# 1. newport_xps35 (ALSPSD:XPS35: — Newport XPS-RLD @ 192.168.10.35:5001)
#    GitHub Source: https://github.com/epics-modules/motor.git (R7-4)
#                   + submodule https://github.com/epics-modules/motorNewport.git
# ==============================================================================
install_newport_xps35() {
    echo ""
    echo "==> [1/5] Installing newport_xps35 (ALSPSD:XPS35: @ 192.168.10.35:5001)"
    echo "    Source: $GITHUB_MOTOR_REPO ($GITHUB_MOTOR_TAG, motorNewport)"

    local motor_dir="$SUPPORT_DIR/motor-${GITHUB_MOTOR_TAG//./-}"
    if [[ ! -d "$motor_dir" ]]; then
        git clone -q --branch "$GITHUB_MOTOR_TAG" --depth 1 "$GITHUB_MOTOR_REPO" "$motor_dir"
    fi
    if [[ ! -f "$motor_dir/modules/motorNewport/newportApp/src/XPSController.cpp" ]]; then
        (cd "$motor_dir" && git submodule update --init modules/motorNewport)
    fi
    # Ensure Newport XPS-RL / XPS-RLD firmware string is recognized alongside XPS-D
    if ! grep -q 'XPS-RL' "$motor_dir/modules/motorNewport/newportApp/src/XPSController.cpp"; then
        sed -i 's/strstr(firmwareVersion_, "XPS-D")/strstr(firmwareVersion_, "XPS-D") || strstr(firmwareVersion_, "XPS-RL")/' \
            "$motor_dir/modules/motorNewport/newportApp/src/XPSController.cpp"
        [[ "$DOWNLOAD_ONLY" -eq 0 ]] && make -C "$motor_dir" -j"$JOBS"
    fi

    scaffold_ioc "newport_xps35"
    local top="$IOCS_DIR/newport_xps35"

    cat > "$top/configure/RELEASE" <<EOF
# ==============================================================================
# configure/RELEASE for ALSPSD:XPS35 Newport XPS-RLS/RLD IOC
# ==============================================================================
SUPPORT = $SUPPORT_DIR

ASYN       = \$(SUPPORT)/asyn-R4-46
AUTOSAVE   = \$(SUPPORT)/autosave-R6-0
BUSY       = \$(SUPPORT)/busy-R1-7-5
CALC       = \$(SUPPORT)/calc-R3-8
DEVIOCSTATS= \$(SUPPORT)/iocStats-4-0-1
MOTOR      = \$(SUPPORT)/motor-R7-4
SNCSEQ     = \$(SUPPORT)/sequencer-R2-2-10
SSCAN      = \$(SUPPORT)/sscan-R2-13

EPICS_BASE = $EPICS_BASE

-include \$(TOP)/../RELEASE.local
-include \$(TOP)/../RELEASE.\$(EPICS_HOST_ARCH).local
-include \$(TOP)/configure/RELEASE.local
EOF

    cat > "$top/newport_xps35App/src/Makefile" <<'EOF'
TOP=../..

include $(TOP)/configure/CONFIG
#----------------------------------------
#  ADD MACRO DEFINITIONS AFTER THIS LINE
#=============================

PROD_IOC = newport_xps35
DBD += newport_xps35.dbd

# Base & PVAccess/QSRV support
newport_xps35_DBD += base.dbd
newport_xps35_DBD += qsrv.dbd
newport_xps35_DBD += PVAServerRegister.dbd

# Asyn + Newport XPS motor support
newport_xps35_DBD += asyn.dbd
newport_xps35_DBD += drvAsynIPPort.dbd
newport_xps35_DBD += drvAsynSerialPort.dbd
newport_xps35_DBD += motorSupport.dbd
newport_xps35_DBD += devNewport.dbd

# SynApps utilities (autosave, iocStats, calc, busy)
newport_xps35_DBD += asSupport.dbd
newport_xps35_DBD += devIocStats.dbd
newport_xps35_DBD += calcSupport.dbd
newport_xps35_DBD += busySupport.dbd

# Link support libraries
newport_xps35_LIBS += Newport
newport_xps35_LIBS += motor
newport_xps35_LIBS += asyn
newport_xps35_LIBS += autosave
newport_xps35_LIBS += devIocStats
newport_xps35_LIBS += calc
newport_xps35_LIBS += busy
newport_xps35_LIBS += sscan
newport_xps35_LIBS += seq pv
newport_xps35_LIBS += qsrv
newport_xps35_LIBS += $(EPICS_BASE_PVA_CORE_LIBS)
newport_xps35_LIBS += $(EPICS_BASE_IOC_LIBS)

# Main entry point and DBD registration
newport_xps35_SRCS += newport_xps35_registerRecordDeviceDriver.cpp
newport_xps35_SRCS_DEFAULT += newport_xps35Main.cpp
newport_xps35_SRCS_vxWorks += -nil-

include $(TOP)/configure/RULES
#----------------------------------------
#  ADD RULES AFTER THIS LINE
EOF

    cat > "$top/newport_xps35App/Db/Makefile" <<'EOF'
TOP=../..
include $(TOP)/configure/CONFIG
#----------------------------------------
DB += xps_status_string.db
include $(TOP)/configure/RULES
EOF

    cat > "$top/newport_xps35App/Db/xps_status_string.db" <<'EOF'
# Human-readable Newport XPS group status string (e.g. "Ready state from homing")
record(waveform, "$(P)$(R)STATUS_STR") {
    field(DESC, "XPS Group Status String")
    field(DTYP, "asynOctetRead")
    field(INP,  "@asyn($(PORT),$(ADDR))XPS_STATUS_STRING")
    field(FTVL, "CHAR")
    field(NELM, "256")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}
EOF

    cat > "$top/iocBoot/iocnewport_xps35/motor.substitutions" <<'EOF'
file "$(MOTOR)/db/basic_asyn_motor.db"
{
pattern
{P,               N,  M,           DTYP,         PORT,  ADDR,  DESC,                 EGU,  DIR,  VELO,  VBAS,  ACCL,  BDST,  BVEL,  BACC,  MRES,     PREC,  DHLM,  DLLM,   INIT}
{ALSPSD:XPS35:,   1,  "m$(N)_mm",  "asynMotor",  XPS1,  0,     "Group1.Pos (MLT50)", mm,   Pos,  10.0,  0.1,   0.2,   0.0,   1.0,   0.2,   0.00001,  5,     25.0,  -25.0,  ""}
{ALSPSD:XPS35:,   2,  "m$(N)_mm",  "asynMotor",  XPS1,  1,     "Group2.Pos (MLT50)", mm,   Pos,  10.0,  0.1,   0.2,   0.0,   1.0,   0.2,   0.00001,  5,     25.0,  -25.0,  ""}
}

file "$(MOTOR)/db/XPS_extra.db"
{
pattern
{P,               R,        PORT,  ADDR}
{ALSPSD:XPS35:,   m1_mm:,   XPS1,  0}
{ALSPSD:XPS35:,   m2_mm:,   XPS1,  1}
}

file "$(TOP)/db/xps_status_string.db"
{
pattern
{P,               R,        PORT,  ADDR}
{ALSPSD:XPS35:,   m1_mm:,   XPS1,  0}
{ALSPSD:XPS35:,   m2_mm:,   XPS1,  1}
}
EOF

    cat > "$top/iocBoot/iocnewport_xps35/auto_positions.req" <<'EOF'
file "motor_positions.req", P=$(P), M=m1_mm
file "motor_positions.req", P=$(P), M=m2_mm
EOF

    cat > "$top/iocBoot/iocnewport_xps35/auto_settings.req" <<'EOF'
file "basic_asyn_motor_settings.req", P=$(P), M=m1_mm
file "basic_asyn_motor_settings.req", P=$(P), M=m2_mm
EOF

    cat > "$top/iocBoot/iocnewport_xps35/st.cmd" <<'EOF'
#!../../bin/linux-x86_64/newport_xps35
errlogInit(20000)

< envPaths

epicsEnvSet("P",        "ALSPSD:XPS35:")
epicsEnvSet("IOC_PV",   "ALSPSD:XPS35:IOC")
epicsEnvSet("XPS_PORT", "XPS1")
epicsEnvSet("XPS_IP",   "192.168.10.35")
epicsEnvSet("XPS_TCP",  "5001")

cd "${TOP}"

dbLoadDatabase("dbd/newport_xps35.dbd")
newport_xps35_registerRecordDeviceDriver(pdbbase)

XPSCreateController("$(XPS_PORT)", "$(XPS_IP)", $(XPS_TCP), 2, 20, 500, 0, 500)
XPSNoDisableError("$(XPS_PORT)")
XPSCreateAxis("$(XPS_PORT)", 0, "Group1.Pos", "100000")
XPSCreateAxis("$(XPS_PORT)", 1, "Group2.Pos", "100000")

cd "${TOP}/iocBoot/${IOC}"
dbLoadTemplate("motor.substitutions")

dbLoadRecords("$(DEVIOCSTATS)/db/iocAdminSoft.db", "IOC=$(IOC_PV)")

set_requestfile_path("${TOP}/iocBoot/${IOC}")
set_requestfile_path("$(MOTOR)/db")
set_requestfile_path("$(AUTOSAVE)/db")
set_savefile_path("${TOP}/iocBoot/${IOC}/autosave")

set_pass0_restoreFile("auto_positions.sav")
set_pass0_restoreFile("auto_settings.sav")
set_pass1_restoreFile("auto_settings.sav")

save_restoreSet_status_prefix("$(P)")
dbLoadRecords("$(AUTOSAVE)/db/save_restoreStatus.db", "P=$(P)")

iocInit()

create_monitor_set("auto_positions.req", 5,  "P=$(P)")
create_monitor_set("auto_settings.req",  30, "P=$(P)")

dbpf("$(P)m1_mm.RTRY", "0")
dbpf("$(P)m1_mm.TWV",  "0.1")
dbpf("$(P)m2_mm.RTRY", "0")
dbpf("$(P)m2_mm.TWV",  "0.1")
EOF

    cat > "$top/iocBoot/iocnewport_xps35/start_ioc.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail

export EPICS_BASE="\${EPICS_BASE:-$EPICS_BASE}"
export EPICS_HOST_ARCH="\$("\${EPICS_BASE}/startup/EpicsHostArch")"
export PATH="\${EPICS_BASE}/bin/\${EPICS_HOST_ARCH}:\${PATH}"
export LD_LIBRARY_PATH="\${EPICS_BASE}/lib/\${EPICS_HOST_ARCH}:\${LD_LIBRARY_PATH:-}"

IOC_BOOT_DIR="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "\${IOC_BOOT_DIR}/autosave"
cd "\${IOC_BOOT_DIR}"

exec ../../bin/"\${EPICS_HOST_ARCH}"/newport_xps35 st.cmd
EOF

    chmod +x "$top/iocBoot/iocnewport_xps35/st.cmd" "$top/iocBoot/iocnewport_xps35/start_ioc.sh"
    build_ioc "newport_xps35"
}

# ==============================================================================
# 2. labjack_t4_135 (ALSPSD:LABJACK135: — LabJack T4 @ 192.168.10.135)
#    GitHub Sources: https://github.com/epics-modules/LabJack.git (R3-0)
#                    + https://github.com/labjack/ljm_constants.git
# ==============================================================================
install_labjack_t4_135() {
    echo ""
    echo "==> [2/5] Installing labjack_t4_135 (ALSPSD:LABJACK135: @ 192.168.10.135)"
    echo "    Sources: $GITHUB_LABJACK_REPO ($GITHUB_LABJACK_TAG)"
    echo "             $GITHUB_LJM_CONSTANTS_URL"

    local lj_dir="$SUPPORT_DIR/LabJack-${GITHUB_LABJACK_TAG//./-}"
    if [[ ! -d "$lj_dir" ]]; then
        git clone -q --branch "$GITHUB_LABJACK_TAG" --depth 1 "$GITHUB_LABJACK_REPO" "$lj_dir"
    fi
    if [[ ! -f "$lj_dir/LabJackSupport/ljm_constants.json" ]]; then
        curl -fsSL "$GITHUB_LJM_CONSTANTS_URL" -o "$lj_dir/LabJackSupport/ljm_constants.json"
    fi

    scaffold_ioc "labjack_t4_135"
    local top="$IOCS_DIR/labjack_t4_135"

    cat > "$top/configure/RELEASE" <<EOF
# ==============================================================================
# configure/RELEASE for ALSPSD:LABJACK135 LabJack T4 IOC
# ==============================================================================
SUPPORT = $SUPPORT_DIR

ASYN        = \$(SUPPORT)/asyn-R4-46
AUTOSAVE    = \$(SUPPORT)/autosave-R6-0
BUSY        = \$(SUPPORT)/busy-R1-7-5
CALC        = \$(SUPPORT)/calc-R3-8
DEVIOCSTATS = \$(SUPPORT)/iocStats-4-0-1
LABJACK     = \$(SUPPORT)/LabJack-R3-0

EPICS_BASE  = $EPICS_BASE

-include \$(TOP)/../RELEASE.local
-include \$(TOP)/../RELEASE.\$(EPICS_HOST_ARCH).local
-include \$(TOP)/configure/RELEASE.local
EOF

    cat > "$top/labjack_t4_135App/src/Makefile" <<'EOF'
TOP=../..

include $(TOP)/configure/CONFIG
#----------------------------------------
PROD_IOC = labjack_t4_135
DBD += labjack_t4_135.dbd

labjack_t4_135_DBD += base.dbd
labjack_t4_135_DBD += qsrv.dbd
labjack_t4_135_DBD += PVAServerRegister.dbd
labjack_t4_135_DBD += asyn.dbd
labjack_t4_135_DBD += LabJackSupport.dbd
labjack_t4_135_DBD += asSupport.dbd
labjack_t4_135_DBD += devIocStats.dbd
labjack_t4_135_DBD += calcSupport.dbd
labjack_t4_135_DBD += busySupport.dbd

labjack_t4_135_LIBS += LabJack
labjack_t4_135_LIBS += LabJackM
labjack_t4_135_LIBS += asyn
labjack_t4_135_LIBS += autosave
labjack_t4_135_LIBS += devIocStats
labjack_t4_135_LIBS += calc
labjack_t4_135_LIBS += busy
labjack_t4_135_LIBS += qsrv
labjack_t4_135_LIBS += $(EPICS_BASE_PVA_CORE_LIBS)
labjack_t4_135_LIBS += $(EPICS_BASE_IOC_LIBS)

labjack_t4_135_SRCS += labjack_t4_135_registerRecordDeviceDriver.cpp
labjack_t4_135_SRCS_DEFAULT += labjack_t4_135Main.cpp
labjack_t4_135_SRCS_vxWorks += -nil-

include $(TOP)/configure/RULES
EOF

    cat > "$top/labjack_t4_135App/Db/Makefile" <<'EOF'
TOP=../..
include $(TOP)/configure/CONFIG
DB += labjack_t4_device.db
DB += labjack_dac.template
include $(TOP)/configure/RULES
EOF

    cat > "$top/labjack_t4_135App/Db/labjack_dac.template" <<'EOF'
record(ao, "$(P)$(R)") {
    field(DESC, "$(DESC)")
    field(DTYP, "asynFloat64")
    field(OUT,  "@asyn($(PORT) $(N))ANALOG_OUT_VALUE")
    field(EGU,  "$(EGU=V)")
    field(PREC, "$(PREC=4)")
    field(HOPR, "$(HOPR=5.0)")
    field(LOPR, "$(LOPR=0.0)")
    field(DRVH, "$(DRVH=5.0)")
    field(DRVL, "$(DRVL=0.0)")
    info(asyn:READBACK, "1")
}

record(ai, "$(P)$(R)_RBV") {
    field(DESC, "$(DESC) Readback")
    field(DTYP, "asynFloat64")
    field(INP,  "@asyn($(PORT) $(N))ANALOG_OUT_VALUE")
    field(EGU,  "$(EGU=V)")
    field(PREC, "$(PREC=4)")
    field(HOPR, "$(HOPR=5.0)")
    field(LOPR, "$(LOPR=0.0)")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}

record(ao, "$(P)$(R):TweakVal") {
    field(DESC, "$(R) Tweak Step")
    field(EGU,  "$(EGU=V)")
    field(PREC, "$(PREC=4)")
    field(VAL,  "0.1")
    field(PINI, "YES")
}

record(calcout, "$(P)$(R):TweakUp") {
    field(DESC, "Step $(R) Up")
    field(CALC, "A+B")
    field(INPA, "$(P)$(R).VAL NPP MS")
    field(INPB, "$(P)$(R):TweakVal.VAL NPP MS")
    field(OUT,  "$(P)$(R).VAL PP MS")
    field(EGU,  "$(EGU=V)")
    field(PREC, "$(PREC=4)")
}

record(calcout, "$(P)$(R):TweakDown") {
    field(DESC, "Step $(R) Down")
    field(CALC, "A-B")
    field(INPA, "$(P)$(R).VAL NPP MS")
    field(INPB, "$(P)$(R):TweakVal.VAL NPP MS")
    field(OUT,  "$(P)$(R).VAL PP MS")
    field(EGU,  "$(EGU=V)")
    field(PREC, "$(PREC=4)")
}
EOF

    cat > "$top/labjack_t4_135App/Db/labjack_t4_device.db" <<'EOF'
record(mbbi, "$(P)ModelName") {
    field(DESC, "LabJack Model")
    field(PINI, "YES")
    field(DTYP, "asynInt32")
    field(ZRVL, "0")
    field(ZRST, "T4")
    field(ONVL, "1")
    field(ONST, "T7")
    field(TWVL, "2")
    field(TWST, "T7-Pro")
    field(THVL, "3")
    field(THST, "T8")
    field(INP,  "@asyn($(PORT) 0)MODEL_NAME")
}

record(stringin, "$(P)FirmwareVersion") {
    field(DESC, "T4 Firmware Version")
    field(PINI, "YES")
    field(DTYP, "asynOctetRead")
    field(INP,  "@asyn($(PORT) 0)FIRMWARE_VERSION")
}

record(stringin, "$(P)SerialNumber") {
    field(DESC, "T4 Serial Number")
    field(PINI, "YES")
    field(DTYP, "asynOctetRead")
    field(INP,  "@asyn($(PORT) 0)SERIAL_NUMBER")
}

record(ai, "$(P)DeviceTemperature") {
    field(DESC, "T4 Internal Temp")
    field(PINI, "YES")
    field(DTYP, "asynFloat64")
    field(INP,  "@asyn($(PORT) 0)DEVICE_TEMPERATURE")
    field(EGU,  "degC")
    field(PREC, "2")
    field(SCAN, "5 second")
}

record(stringin, "$(P)LJMVersion") {
    field(DESC, "LJM Library Version")
    field(PINI, "YES")
    field(DTYP, "asynOctetRead")
    field(INP,  "@asyn($(PORT) 0)LJM_VERSION")
}

record(stringin, "$(P)DriverVersion") {
    field(DESC, "EPICS LabJack Driver")
    field(PINI, "YES")
    field(DTYP, "asynOctetRead")
    field(INP,  "@asyn($(PORT) 0)DRIVER_VERSION")
}

record(ai, "$(P)PollTimeMS") {
    field(DESC, "Poller Cycle Time")
    field(DTYP, "asynFloat64")
    field(INP,  "@asyn($(PORT) 0)POLL_TIME_MS")
    field(EGU,  "ms")
    field(PREC, "1")
    field(SCAN, "I/O Intr")
}

record(ao, "$(P)PollSleepMS") {
    field(DESC, "Poller Sleep Period")
    field(PINI, "YES")
    field(DTYP, "asynFloat64")
    field(OUT,  "@asyn($(PORT) 0)POLL_SLEEP_MS")
    field(EGU,  "ms")
    field(PREC, "1")
}

record(bo, "$(P)DeviceReset") {
    field(DESC, "Reset LabJack T4")
    field(DTYP, "asynInt32")
    field(OUT,  "@asyn($(PORT) 0)DEVICE_RESET")
    field(ZNAM, "Done")
    field(ONAM, "Reset")
}

record(waveform, "$(P)LastErrorMessage") {
    field(DESC, "Last LJM Driver Error")
    field(DTYP, "asynOctetRead")
    field(INP,  "@asyn($(PORT) 0)LAST_ERROR_MESSAGE")
    field(NELM, "256")
    field(FTVL, "CHAR")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}
EOF

    cat > "$top/iocBoot/ioclabjack_t4_135/labjack_t4.substitutions" <<'EOF'
file "$(TOP)/db/labjack_t4_device.db"
{
pattern
{P,                   PORT}
{ALSPSD:LABJACK135:,  LJT4_135}
}

file "$(TOP)/db/labjack_dac.template"
{
pattern
{P,                   PORT,      R,     N,  EGU,  PREC,  LOPR,  HOPR,  DRVL,  DRVH,  DESC}
{ALSPSD:LABJACK135:,  LJT4_135,  DAC0,  0,  V,    4,     0.0,   5.0,   0.0,   5.0,   "LabJack T4 DAC0"}
{ALSPSD:LABJACK135:,  LJT4_135,  DAC1,  1,  V,    4,     0.0,   5.0,   0.0,   5.0,   "LabJack T4 DAC1"}
}
EOF

    cat > "$top/iocBoot/ioclabjack_t4_135/auto_settings.req" <<'EOF'
$(P)PollSleepMS
$(P)DAC0:TweakVal
$(P)DAC1:TweakVal
EOF

    cat > "$top/iocBoot/ioclabjack_t4_135/st.cmd" <<'EOF'
#!../../bin/linux-x86_64/labjack_t4_135
errlogInit(20000)

< envPaths

epicsEnvSet("P",             "ALSPSD:LABJACK135:")
epicsEnvSet("IOC_PV",        "ALSPSD:LABJACK135:IOC")
epicsEnvSet("PORT",          "LJT4_135")
epicsEnvSet("LABJACK_IP",    "192.168.10.135")
epicsEnvSet("WDIG_POINTS",   "2048")
epicsEnvSet("WGEN_POINTS",   "2048")
epicsEnvSet("LJM_CONSTANTS_FILE", "$(LABJACK)/LabJackSupport/ljm_constants.json")

cd "${TOP}"

dbLoadDatabase("dbd/labjack_t4_135.dbd")
labjack_t4_135_registerRecordDeviceDriver(pdbbase)

LabJackConfig("$(PORT)", "$(LABJACK_IP)", $(WDIG_POINTS), $(WGEN_POINTS))

cd "${TOP}/iocBoot/${IOC}"
dbLoadTemplate("labjack_t4.substitutions")

dbLoadRecords("$(DEVIOCSTATS)/db/iocAdminSoft.db", "IOC=$(IOC_PV)")

set_requestfile_path("${TOP}/iocBoot/${IOC}")
set_requestfile_path("$(AUTOSAVE)/db")
set_savefile_path("${TOP}/iocBoot/${IOC}/autosave")

set_pass0_restoreFile("auto_settings.sav")
set_pass1_restoreFile("auto_settings.sav")

save_restoreSet_status_prefix("$(P)")
dbLoadRecords("$(AUTOSAVE)/db/save_restoreStatus.db", "P=$(P)")

iocInit()

create_monitor_set("auto_settings.req", 30, "P=$(P)")
EOF

    cat > "$top/iocBoot/ioclabjack_t4_135/start_ioc.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail

export EPICS_BASE="\${EPICS_BASE:-$EPICS_BASE}"
export EPICS_HOST_ARCH="\$("\${EPICS_BASE}/startup/EpicsHostArch")"
export PATH="\${EPICS_BASE}/bin/\${EPICS_HOST_ARCH}:\${PATH}"
export LD_LIBRARY_PATH="\${EPICS_BASE}/lib/\${EPICS_HOST_ARCH}:\${LD_LIBRARY_PATH:-}"
export LJM_CONSTANTS_FILE="\${LJM_CONSTANTS_FILE:-$SUPPORT_DIR/LabJack-R3-0/LabJackSupport/ljm_constants.json}"

IOC_BOOT_DIR="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "\${IOC_BOOT_DIR}/autosave"
cd "\${IOC_BOOT_DIR}"

exec ../../bin/"\${EPICS_HOST_ARCH}"/labjack_t4_135 st.cmd
EOF

    chmod +x "$top/iocBoot/ioclabjack_t4_135/st.cmd" "$top/iocBoot/ioclabjack_t4_135/start_ioc.sh"
    build_ioc "labjack_t4_135"
}

# ==============================================================================
# 3. smaract_picoscale15 (ALSPSD:PICOSCALE15: — SmarAct PICOSCALE @ 192.168.10.15)
#    GitHub Source: https://github.com/dream-beam/picoscale-epics-ioc.git
#      - True 48-bit -> 64-bit signed picometer unpacking (zero 32-bit overflow)
#      - Uncompressed SA_SI_INT64_DTYPE streaming (>10 kHz up to 312.5+ kHz)
#      - AreaDetector asynNDArrayDriver plugins: Stats1..3:, Stats1..3:TS:, FFT1..3:
#      - Simultaneous single-position caget/camonitor + C++ HDF5 + ophyd-async
# ==============================================================================
install_smaract_picoscale15() {
    echo ""
    echo "==> Installing smaract_picoscale15 (ALSPSD:PICOSCALE15: @ 192.168.10.15:55555)"
    echo "    Source: $GITHUB_PICOSCALE_IOC_REPO (64-bit Async + AreaDetector NDStats/NDFFT + HDF5)"

    scaffold_ioc "smaract_picoscale15"
    local top="$IOCS_DIR/smaract_picoscale15"
    local inc_dir="$top/vendor/include"
    local lib_dir="$top/vendor/lib/$EPICS_HOST_ARCH"
    local py_dir="$top/python"
    mkdir -p "$inc_dir" "$lib_dir" "$py_dir"

    local src_repo=""
    local cleanup_repo=0
    if [[ -d "$HOME/python/picoscale-epics-ioc/picoscaleApp" ]]; then
        src_repo="$HOME/python/picoscale-epics-ioc"
    else
        src_repo="$(mktemp -d)"
        cleanup_repo=1
        git clone -q --depth 1 "$GITHUB_PICOSCALE_IOC_REPO" "$src_repo"
    fi

    cp -f "$src_repo"/vendor/include/*.h "$inc_dir/"
    cp -f "$src_repo"/vendor/lib/"$EPICS_HOST_ARCH"/* "$lib_dir/"
    cp -f "$src_repo/picoscaleApp/src/PicoScaleSupport.dbd" "$top/smaract_picoscale15App/src/PicoScaleSupport.dbd"
    cp -f "$src_repo/picoscaleApp/src/PicoScaleDriver.cpp"  "$top/smaract_picoscale15App/src/PicoScaleDriver.cpp"
    cp -f "$src_repo"/picoscaleApp/Db/picoscale_*.db "$src_repo"/picoscaleApp/Db/picoscale_*.template "$top/smaract_picoscale15App/Db/"
    cp -f "$src_repo/python/picoscale_ophyd_async/__init__.py" "$py_dir/picoscale_ophyd_async.py"

    [[ "$cleanup_repo" -eq 1 ]] && rm -rf "$src_repo"

    (
        cd "$lib_dir"
        ln -sf libftd2xx.so.1.4.6 libftd2xx.so
        ln -sf libsmaractio.so.2.0.3 libsmaractio.so.2
        ln -sf libsmaractio.so.2 libsmaractio.so
        ln -sf libsmaractsi.so.2.0.8 libsmaractsi.so.2
        ln -sf libsmaractsi.so.2 libsmaractsi.so
    )

    local ad_dir
    ad_dir="$(find "$SUPPORT_DIR" -maxdepth 1 -mindepth 1 -type d -iname "areaDetector*" | sort -V | tail -n 1)"

    cat > "$top/configure/RELEASE" <<EOF
SUPPORT       = $SUPPORT_DIR

ASYN          = \$(SUPPORT)/asyn-R4-46
AUTOSAVE      = \$(SUPPORT)/autosave-R6-0
BUSY          = \$(SUPPORT)/busy-R1-7-5
CALC          = \$(SUPPORT)/calc-R3-8
DEVIOCSTATS   = \$(SUPPORT)/iocStats-4-0-1
AREA_DETECTOR = ${ad_dir}
ADCORE        = \$(AREA_DETECTOR)/ADCore
ADSUPPORT     = \$(AREA_DETECTOR)/ADSupport

EPICS_BASE    = $EPICS_BASE

-include \$(TOP)/../RELEASE.local
-include \$(TOP)/../RELEASE.\$(EPICS_HOST_ARCH).local
-include \$(TOP)/configure/RELEASE.local
EOF

    cat > "$top/smaract_picoscale15App/src/Makefile" <<'EOF'
TOP=../..

include $(TOP)/configure/CONFIG
#----------------------------------------
PROD_IOC = smaract_picoscale15
DBD += smaract_picoscale15.dbd

USR_CXXFLAGS += -DPICOSCALE_WITH_AD=1 -DPICOSCALE_WITH_HDF5=1
USR_INCLUDES += -I$(TOP)/vendor/include
USR_INCLUDES += -I$(ADCORE)/include
USR_INCLUDES += -I$(ADSUPPORT)/include/os/Linux -I$(ADSUPPORT)/include
USR_LDFLAGS_Linux += -L$(TOP)/vendor/lib/$(T_A) -Wl,--disable-new-dtags -Wl,-rpath,$(abspath $(TOP)/vendor/lib/$(T_A))
USR_LDFLAGS_Linux += -L$(ADCORE)/lib/$(T_A) -Wl,-rpath,$(ADCORE)/lib/$(T_A)
USR_LDFLAGS_Linux += -L$(ADSUPPORT)/lib/$(T_A) -Wl,-rpath,$(ADSUPPORT)/lib/$(T_A)

smaract_picoscale15_DBD += base.dbd
smaract_picoscale15_DBD += qsrv.dbd
smaract_picoscale15_DBD += PVAServerRegister.dbd
smaract_picoscale15_DBD += asyn.dbd
smaract_picoscale15_DBD += ADSupport.dbd
smaract_picoscale15_DBD += NDPluginSupport.dbd
smaract_picoscale15_DBD += PicoScaleSupport.dbd
smaract_picoscale15_DBD += asSupport.dbd
smaract_picoscale15_DBD += devIocStats.dbd
smaract_picoscale15_DBD += calcSupport.dbd
smaract_picoscale15_DBD += busySupport.dbd

smaract_picoscale15_SRCS += PicoScaleDriver.cpp
smaract_picoscale15_SRCS += smaract_picoscale15_registerRecordDeviceDriver.cpp
smaract_picoscale15_SRCS_DEFAULT += smaract_picoscale15Main.cpp
smaract_picoscale15_SRCS_vxWorks += -nil-

smaract_picoscale15_SYS_LIBS += smaractsi smaractio
smaract_picoscale15_LIBS += NDPlugin ADBase
smaract_picoscale15_LIBS += hdf5 szip zlib
smaract_picoscale15_LIBS += asyn
smaract_picoscale15_LIBS += autosave
smaract_picoscale15_LIBS += devIocStats
smaract_picoscale15_LIBS += calc
smaract_picoscale15_LIBS += busy
smaract_picoscale15_LIBS += qsrv
smaract_picoscale15_LIBS += $(EPICS_BASE_PVA_CORE_LIBS)
smaract_picoscale15_LIBS += $(EPICS_BASE_IOC_LIBS)

include $(TOP)/configure/RULES
EOF

    cat > "$top/smaract_picoscale15App/Db/Makefile" <<'EOF'
TOP=../..
include $(TOP)/configure/CONFIG
DB += picoscale_device.db
DB += picoscale_channel.template
DB += picoscale_stream.db
DB += picoscale_ad_prec.template
include $(TOP)/configure/RULES
EOF

    cat > "$top/iocBoot/iocsmaract_picoscale15/picoscale.substitutions" <<'EOF'
file "$(TOP)/db/picoscale_device.db"
{
pattern
{P,                    PORT}
{ALSPSD:PICOSCALE15:,  PS15}
}

file "$(TOP)/db/picoscale_stream.db"
{
pattern
{P,                    PORT,  NELM}
{ALSPSD:PICOSCALE15:,  PS15,  1000000}
}

file "$(TOP)/db/picoscale_channel.template"
{
pattern
{P,                    PORT,  CH,  ADDR,  NELM}
{ALSPSD:PICOSCALE15:,  PS15,  1,   0,     1000000}
{ALSPSD:PICOSCALE15:,  PS15,  2,   1,     1000000}
{ALSPSD:PICOSCALE15:,  PS15,  3,   2,     1000000}
}
EOF

    cat > "$top/iocBoot/iocsmaract_picoscale15/ad_plugins.cmd" <<'EOF'
# Per-channel AreaDetector NDStats, NDTimeSeries & NDFFT plugins (addr 0..2 -> CH1..CH3)
callbackSetQueueSize(5000)
epicsEnvSet("EPICS_DB_INCLUDE_PATH", "$(ADCORE)/db")

dbLoadRecords("$(ADCORE)/db/NDArrayBase.template", "P=$(P),R=NDArray:,PORT=$(PORT),ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")

NDStatsConfigure("PS_STATS1", 50, 0, "$(PORT)", 0, 0, 0, 0, 0, 2)
dbLoadRecords("$(ADCORE)/db/NDStats.template", "P=$(P),R=Stats1:,PORT=PS_STATS1,ADDR=0,TIMEOUT=1,HIST_SIZE=256,XSIZE=65536,YSIZE=1,NCHANS=2048,NDARRAY_PORT=$(PORT),NDARRAY_ADDR=0,ENABLED=1")
NDTimeSeriesConfigure("PS_STATS1_TS", 50, 0, "PS_STATS1", 1, 23)
dbLoadRecords("$(ADCORE)/db/NDTimeSeries.template", "P=$(P),R=Stats1:TS:,PORT=PS_STATS1_TS,ADDR=0,TIMEOUT=1,NDARRAY_PORT=PS_STATS1,NDARRAY_ADDR=1,NCHANS=2048,ENABLED=1")
NDFFTConfigure("PS_FFT1", 50, 0, "$(PORT)", 4, 0, 0, 0, 0, 2)
dbLoadRecords("$(ADCORE)/db/NDFFT.template", "P=$(P),R=FFT1:,PORT=PS_FFT1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT),NDARRAY_ADDR=4,NAME=CH1,NCHANS=65536,TIME_LINK=$(P)STREAM:SAMPLE_PERIOD_S CP MS,ENABLED=1")
dbLoadRecords("${TOP}/db/picoscale_ad_prec.template", "P=$(P),R=Stats1:,FFTR=FFT1:")

NDStatsConfigure("PS_STATS2", 50, 0, "$(PORT)", 1, 0, 0, 0, 0, 2)
dbLoadRecords("$(ADCORE)/db/NDStats.template", "P=$(P),R=Stats2:,PORT=PS_STATS2,ADDR=0,TIMEOUT=1,HIST_SIZE=256,XSIZE=65536,YSIZE=1,NCHANS=2048,NDARRAY_PORT=$(PORT),NDARRAY_ADDR=1,ENABLED=1")
NDTimeSeriesConfigure("PS_STATS2_TS", 50, 0, "PS_STATS2", 1, 23)
dbLoadRecords("$(ADCORE)/db/NDTimeSeries.template", "P=$(P),R=Stats2:TS:,PORT=PS_STATS2_TS,ADDR=0,TIMEOUT=1,NDARRAY_PORT=PS_STATS2,NDARRAY_ADDR=1,NCHANS=2048,ENABLED=1")
NDFFTConfigure("PS_FFT2", 50, 0, "$(PORT)", 5, 0, 0, 0, 0, 2)
dbLoadRecords("$(ADCORE)/db/NDFFT.template", "P=$(P),R=FFT2:,PORT=PS_FFT2,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT),NDARRAY_ADDR=5,NAME=CH2,NCHANS=65536,TIME_LINK=$(P)STREAM:SAMPLE_PERIOD_S CP MS,ENABLED=1")
dbLoadRecords("${TOP}/db/picoscale_ad_prec.template", "P=$(P),R=Stats2:,FFTR=FFT2:")

NDStatsConfigure("PS_STATS3", 50, 0, "$(PORT)", 2, 0, 0, 0, 0, 2)
dbLoadRecords("$(ADCORE)/db/NDStats.template", "P=$(P),R=Stats3:,PORT=PS_STATS3,ADDR=0,TIMEOUT=1,HIST_SIZE=256,XSIZE=65536,YSIZE=1,NCHANS=2048,NDARRAY_PORT=$(PORT),NDARRAY_ADDR=2,ENABLED=1")
NDTimeSeriesConfigure("PS_STATS3_TS", 50, 0, "PS_STATS3", 1, 23)
dbLoadRecords("$(ADCORE)/db/NDTimeSeries.template", "P=$(P),R=Stats3:TS:,PORT=PS_STATS3_TS,ADDR=0,TIMEOUT=1,NDARRAY_PORT=PS_STATS3,NDARRAY_ADDR=1,NCHANS=2048,ENABLED=1")
NDFFTConfigure("PS_FFT3", 50, 0, "$(PORT)", 6, 0, 0, 0, 0, 2)
dbLoadRecords("$(ADCORE)/db/NDFFT.template", "P=$(P),R=FFT3:,PORT=PS_FFT3,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT),NDARRAY_ADDR=6,NAME=CH3,NCHANS=65536,TIME_LINK=$(P)STREAM:SAMPLE_PERIOD_S CP MS,ENABLED=1")
dbLoadRecords("${TOP}/db/picoscale_ad_prec.template", "P=$(P),R=Stats3:,FFTR=FFT3:")

set_requestfile_path("$(ADCORE)/db")
EOF

    cat > "$top/iocBoot/iocsmaract_picoscale15/auto_settings.req" <<'EOF'
$(P)POLL_PERIOD_MS
$(P)STREAM:RATE_HZ
$(P)STREAM:FILTER_HZ
$(P)STREAM:NUM_SAMPLES
$(P)STREAM:CHUNK_SIZE
$(P)HDF5:FILE_NUMBER
$(P)HDF5:AUTO_INCREMENT
EOF

    cat > "$top/iocBoot/iocsmaract_picoscale15/st.cmd" <<'EOF'
#!../../bin/linux-x86_64/smaract_picoscale15
errlogInit(20000)

< envPaths

epicsEnvSet("P",             "ALSPSD:PICOSCALE15:")
epicsEnvSet("IOC_PV",        "ALSPSD:PICOSCALE15")
epicsEnvSet("PORT",          "PS15")
epicsEnvSet("PICOSCALE_IP",  "192.168.10.15")
epicsEnvSet("PICOSCALE_TCP", "55555")
epicsEnvSet("POLL_MS",       "20.0")
epicsEnvSet("MAX_WF_SAMPLES","1000000")
epicsEnvSet("EPICS_CA_MAX_ARRAY_BYTES", "50000000")

cd "${TOP}"

dbLoadDatabase("dbd/smaract_picoscale15.dbd")
smaract_picoscale15_registerRecordDeviceDriver(pdbbase)

PicoScaleConfig("$(PORT)", "$(PICOSCALE_IP)", $(PICOSCALE_TCP), $(POLL_MS), $(MAX_WF_SAMPLES))

cd "${TOP}/iocBoot/${IOC}"
dbLoadTemplate("picoscale.substitutions")
< ad_plugins.cmd

dbLoadRecords("$(DEVIOCSTATS)/db/iocAdminSoft.db", "IOC=$(IOC_PV)")

set_requestfile_path("${TOP}/iocBoot/${IOC}")
set_requestfile_path("$(AUTOSAVE)/db")
set_savefile_path("${TOP}/iocBoot/${IOC}/autosave")

set_pass0_restoreFile("auto_settings.sav")
set_pass1_restoreFile("auto_settings.sav")

save_restoreSet_status_prefix("$(P)")
dbLoadRecords("$(AUTOSAVE)/db/save_restoreStatus.db", "P=$(P)")

iocInit()

create_monitor_set("auto_settings.req", 30, "P=$(P)")
EOF

    cat > "$top/iocBoot/iocsmaract_picoscale15/start_ioc.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail

export EPICS_BASE="\${EPICS_BASE:-$EPICS_BASE}"
export EPICS_HOST_ARCH="\$("\${EPICS_BASE}/startup/EpicsHostArch")"
export PATH="\${EPICS_BASE}/bin/\${EPICS_HOST_ARCH}:\${PATH}"
export EPICS_CA_MAX_ARRAY_BYTES="\${EPICS_CA_MAX_ARRAY_BYTES:-50000000}"

IOC_BOOT_DIR="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)"
IOC_TOP="\$(cd "\${IOC_BOOT_DIR}/../.." && pwd)"
export LD_LIBRARY_PATH="\${IOC_TOP}/vendor/lib/\${EPICS_HOST_ARCH}:${ad_dir}/ADCore/lib/\${EPICS_HOST_ARCH}:${ad_dir}/ADSupport/lib/\${EPICS_HOST_ARCH}:\${EPICS_BASE}/lib/\${EPICS_HOST_ARCH}:\${LD_LIBRARY_PATH:-}"

mkdir -p "\${IOC_BOOT_DIR}/autosave"
cd "\${IOC_BOOT_DIR}"

exec ../../bin/"\${EPICS_HOST_ARCH}"/smaract_picoscale15 st.cmd
EOF

    chmod +x "$top/iocBoot/iocsmaract_picoscale15/st.cmd" "$top/iocBoot/iocsmaract_picoscale15/start_ioc.sh"
    build_ioc "smaract_picoscale15"
}

# ==============================================================================
# 4. galil_rio123 (ALSPSD:GALILRIO123: — Galil RIO-47142 @ 192.168.10.123:23)
#    GitHub Reference: https://github.com/epics-modules/asyn.git (R4-46)
#                      https://github.com/motorapp/Galil.git (V4-1-17)
#    Uses custom GalilRioDriver enforcing 0.0..10.0 V Adaptive Optics safety clamp
# ==============================================================================
install_galil_rio123() {
    echo ""
    echo "==> [4/5] Installing galil_rio123 (ALSPSD:GALILRIO123: @ 192.168.10.123:23, 0-10V clamp)"
    echo "    Source: https://github.com/epics-modules/asyn.git + custom GalilRioDriver"

    scaffold_ioc "galil_rio123"
    local top="$IOCS_DIR/galil_rio123"

    cat > "$top/configure/RELEASE" <<EOF
SUPPORT = $SUPPORT_DIR

ASYN        = \$(SUPPORT)/asyn-R4-46
AUTOSAVE    = \$(SUPPORT)/autosave-R6-0
BUSY        = \$(SUPPORT)/busy-R1-7-5
CALC        = \$(SUPPORT)/calc-R3-8
DEVIOCSTATS = \$(SUPPORT)/iocStats-4-0-1

EPICS_BASE  = $EPICS_BASE

-include \$(TOP)/../RELEASE.local
-include \$(TOP)/../RELEASE.\$(EPICS_HOST_ARCH).local
-include \$(TOP)/configure/RELEASE.local
EOF

    cat > "$top/galil_rio123App/src/GalilRioSupport.dbd" <<'EOF'
registrar(GalilRioRegister)
EOF

    cat > "$top/galil_rio123App/src/Makefile" <<'EOF'
TOP=../..

include $(TOP)/configure/CONFIG
#----------------------------------------
PROD_IOC = galil_rio123
DBD += galil_rio123.dbd

galil_rio123_DBD += base.dbd
galil_rio123_DBD += qsrv.dbd
galil_rio123_DBD += PVAServerRegister.dbd
galil_rio123_DBD += asyn.dbd
galil_rio123_DBD += GalilRioSupport.dbd
galil_rio123_DBD += asSupport.dbd
galil_rio123_DBD += devIocStats.dbd
galil_rio123_DBD += calcSupport.dbd
galil_rio123_DBD += busySupport.dbd

galil_rio123_SRCS += GalilRioDriver.cpp
galil_rio123_SRCS += galil_rio123_registerRecordDeviceDriver.cpp
galil_rio123_SRCS_DEFAULT += galil_rio123Main.cpp
galil_rio123_SRCS_vxWorks += -nil-

galil_rio123_LIBS += asyn
galil_rio123_LIBS += autosave
galil_rio123_LIBS += devIocStats
galil_rio123_LIBS += calc
galil_rio123_LIBS += busy
galil_rio123_LIBS += qsrv
galil_rio123_LIBS += $(EPICS_BASE_PVA_CORE_LIBS)
galil_rio123_LIBS += $(EPICS_BASE_IOC_LIBS)

include $(TOP)/configure/RULES
EOF

    cat > "$top/galil_rio123App/src/GalilRioDriver.cpp" <<'EOF'
/*
 * GalilRioDriver.cpp
 * Safe, bumpless EPICS asynPortDriver for Galil RIO-47142 Analog Outputs (AO0..AO7)
 * over TCP (192.168.10.123:23), enforcing 0.0 V .. 10.0 V Adaptive Optics clamp.
 */

#include <arpa/inet.h>
#include <cctype>
#include <cerrno>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <string>
#include <sys/socket.h>
#include <unistd.h>

#include <asynPortDriver.h>
#include <epicsExit.h>
#include <epicsExport.h>
#include <epicsString.h>
#include <epicsThread.h>
#include <epicsTime.h>
#include <epicsTypes.h>
#include <iocsh.h>

#define NUM_GALIL_AO_CHANNELS 8

#define RioConnectedString      "RIO_CONNECTED"
#define RioModelString          "RIO_MODEL"
#define RioSerialNumberString   "RIO_SERIAL_NUMBER"
#define RioPollPeriodMSString   "RIO_POLL_PERIOD_MS"
#define RioPollTimeMSString     "RIO_POLL_TIME_MS"
#define RioMinVoltsString       "RIO_MIN_VOLTS"
#define RioMaxVoltsString       "RIO_MAX_VOLTS"
#define RioLastErrorString      "RIO_LAST_ERROR"

#define RioAoSetpointString     "RIO_AO_SETPOINT"
#define RioAoRbvString          "RIO_AO_RBV"
#define RioAoDqCodeString       "RIO_AO_DQ_CODE"
#define RioAoHwRangeString      "RIO_AO_HW_RANGE"

static const char *driverName = "GalilRioDriver";

class GalilRioDriver : public asynPortDriver {
public:
    GalilRioDriver(const char *portName, const char *ipAddr, int tcpPort,
                   double pollPeriodMs, double minVolts, double maxVolts);
    virtual ~GalilRioDriver();

    virtual asynStatus writeFloat64(asynUser *pasynUser, epicsFloat64 value) override;
    void pollTask();
    void shutdown();

private:
    bool connectDevice();
    void disconnectDevice();
    bool sendCommand(const char *cmd, char *reply, size_t replySize, int timeoutMs = 1000);
    bool pollOnce(bool initSetpoints);
    static const char *dqCodeToRangeString(int dqCode);

    std::string ipAddr_;
    int tcpPort_;
    int sock_;
    bool connected_;
    volatile bool shuttingDown_;
    double minVolts_;
    double maxVolts_;
    double lastHwRbv_[NUM_GALIL_AO_CHANNELS];

    int pConnected_;
    int pModel_;
    int pSerialNumber_;
    int pPollPeriodMS_;
    int pPollTimeMS_;
    int pMinVolts_;
    int pMaxVolts_;
    int pLastError_;

    int pAoSetpoint_;
    int pAoRbv_;
    int pAoDqCode_;
    int pAoHwRange_;
};

static void pollerThreadC(void *drvPvt)
{
    static_cast<GalilRioDriver *>(drvPvt)->pollTask();
}

static void exitHandlerC(void *drvPvt)
{
    static_cast<GalilRioDriver *>(drvPvt)->shutdown();
}

const char *GalilRioDriver::dqCodeToRangeString(int dqCode)
{
    switch (dqCode) {
    case 1:  return "0V..+5V (DQ=1)";
    case 2:  return "0V..+10V (DQ=2)";
    case 3:  return "-5V..+5V (DQ=3)";
    case 4:  return "-10V..+10V (DQ=4)";
    default: return "Unknown DQ";
    }
}

GalilRioDriver::GalilRioDriver(const char *portName, const char *ipAddr, int tcpPort,
                               double pollPeriodMs, double minVolts, double maxVolts)
    : asynPortDriver(
          portName,
          NUM_GALIL_AO_CHANNELS,
          asynInt32Mask | asynFloat64Mask | asynOctetMask | asynDrvUserMask,
          asynInt32Mask | asynFloat64Mask | asynOctetMask,
          ASYN_MULTIDEVICE | ASYN_CANBLOCK,
          1, 0, 0),
      ipAddr_(ipAddr ? ipAddr : "192.168.10.123"),
      tcpPort_(tcpPort > 0 ? tcpPort : 23),
      sock_(-1),
      connected_(false),
      shuttingDown_(false),
      minVolts_(minVolts),
      maxVolts_(maxVolts)
{
    if (!std::isfinite(minVolts_) || minVolts_ < 0.0) minVolts_ = 0.0;
    if (!std::isfinite(maxVolts_) || maxVolts_ > 10.0) maxVolts_ = 10.0;
    if (minVolts_ >= maxVolts_) {
        minVolts_ = 0.0;
        maxVolts_ = 10.0;
    }

    createParam(RioConnectedString,    asynParamInt32,   &pConnected_);
    createParam(RioModelString,        asynParamOctet,   &pModel_);
    createParam(RioSerialNumberString, asynParamOctet,   &pSerialNumber_);
    createParam(RioPollPeriodMSString, asynParamFloat64, &pPollPeriodMS_);
    createParam(RioPollTimeMSString,   asynParamFloat64, &pPollTimeMS_);
    createParam(RioMinVoltsString,     asynParamFloat64, &pMinVolts_);
    createParam(RioMaxVoltsString,     asynParamFloat64, &pMaxVolts_);
    createParam(RioLastErrorString,    asynParamOctet,   &pLastError_);

    createParam(RioAoSetpointString,   asynParamFloat64, &pAoSetpoint_);
    createParam(RioAoRbvString,        asynParamFloat64, &pAoRbv_);
    createParam(RioAoDqCodeString,     asynParamInt32,   &pAoDqCode_);
    createParam(RioAoHwRangeString,    asynParamOctet,   &pAoHwRange_);

    if (pollPeriodMs < 10.0) pollPeriodMs = 10.0;
    if (pollPeriodMs > 5000.0) pollPeriodMs = 5000.0;

    setIntegerParam(0, pConnected_,    0);
    setStringParam (0, pModel_,        "Disconnected");
    setStringParam (0, pSerialNumber_, "Unknown");
    setDoubleParam (0, pPollPeriodMS_, pollPeriodMs);
    setDoubleParam (0, pPollTimeMS_,   0.0);
    setDoubleParam (0, pMinVolts_,     minVolts_);
    setDoubleParam (0, pMaxVolts_,     maxVolts_);
    setStringParam (0, pLastError_,    "Initializing");

    for (int ch = 0; ch < NUM_GALIL_AO_CHANNELS; ++ch) {
        lastHwRbv_[ch] = 0.0;
        setDoubleParam (ch, pAoRbv_,      0.0);
        setIntegerParam(ch, pAoDqCode_,   0);
        setStringParam (ch, pAoHwRange_,  "Unknown");
        callParamCallbacks(ch);
    }
    callParamCallbacks(0);

    this->lock();
    connectDevice();
    this->unlock();

    epicsAtExit(exitHandlerC, this);

    std::string threadName = std::string(portName) + "_Poller";
    epicsThreadCreate(
        threadName.c_str(),
        epicsThreadPriorityMedium,
        epicsThreadGetStackSize(epicsThreadStackMedium),
        pollerThreadC,
        this);
}

GalilRioDriver::~GalilRioDriver()
{
    shutdown();
}

void GalilRioDriver::shutdown()
{
    if (shuttingDown_) return;
    shuttingDown_ = true;
    epicsThreadSleep(0.05);
    this->lock();
    disconnectDevice();
    this->unlock();
}

void GalilRioDriver::disconnectDevice()
{
    if (sock_ >= 0) {
        close(sock_);
        sock_ = -1;
    }
    connected_ = false;
    setIntegerParam(0, pConnected_, 0);
    callParamCallbacks(0);
}

bool GalilRioDriver::sendCommand(const char *cmd, char *reply, size_t replySize, int timeoutMs)
{
    if (reply && replySize > 0) reply[0] = '\0';
    if (sock_ < 0) return false;

    struct pollfd pfd;
    pfd.fd = sock_;
    pfd.events = POLLIN;
    char drainBuf[256];
    while (poll(&pfd, 1, 0) > 0 && (pfd.revents & POLLIN)) {
        ssize_t n = recv(sock_, drainBuf, sizeof(drainBuf), MSG_DONTWAIT);
        if (n <= 0) {
            disconnectDevice();
            return false;
        }
    }

    char txBuf[128];
    int txLen = snprintf(txBuf, sizeof(txBuf), "%s\r", cmd);
    if (txLen <= 0 || txLen >= static_cast<int>(sizeof(txBuf))) {
        setStringParam(0, pLastError_, "Command too long");
        return false;
    }

    int sent = 0;
    while (sent < txLen) {
        pfd.fd = sock_;
        pfd.events = POLLOUT;
        int pr = poll(&pfd, 1, timeoutMs);
        if (pr <= 0) {
            setStringParam(0, pLastError_, "TCP send timeout");
            disconnectDevice();
            return false;
        }
        ssize_t n = send(sock_, txBuf + sent, txLen - sent, MSG_NOSIGNAL);
        if (n <= 0) {
            setStringParam(0, pLastError_, "TCP send error");
            disconnectDevice();
            return false;
        }
        sent += static_cast<int>(n);
    }

    char rxBuf[512];
    size_t rxLen = 0;
    rxBuf[0] = '\0';

    while (rxLen + 1 < sizeof(rxBuf)) {
        pfd.fd = sock_;
        pfd.events = POLLIN;
        int pr = poll(&pfd, 1, timeoutMs);
        if (pr <= 0) {
            setStringParam(0, pLastError_, "TCP recv timeout");
            disconnectDevice();
            return false;
        }
        ssize_t n = recv(sock_, rxBuf + rxLen, sizeof(rxBuf) - 1 - rxLen, 0);
        if (n <= 0) {
            setStringParam(0, pLastError_, "TCP connection closed by RIO");
            disconnectDevice();
            return false;
        }
        rxLen += static_cast<size_t>(n);
        rxBuf[rxLen] = '\0';

        if (rxLen > 0 && rxBuf[rxLen - 1] == ':') {
            rxBuf[rxLen - 1] = '\0';
            size_t end = rxLen - 1;
            while (end > 0 && std::isspace(static_cast<unsigned char>(rxBuf[end - 1]))) {
                rxBuf[--end] = '\0';
            }
            const char *start = rxBuf;
            while (*start && std::isspace(static_cast<unsigned char>(*start))) {
                ++start;
            }
            if (reply && replySize > 0) {
                snprintf(reply, replySize, "%s", start);
            }
            return true;
        }
        if (rxLen > 0 && rxBuf[rxLen - 1] == '?') {
            setStringParam(0, pLastError_, "Galil RIO rejected command ('?')");
            return false;
        }
    }

    setStringParam(0, pLastError_, "Galil RIO reply overflow");
    disconnectDevice();
    return false;
}

bool GalilRioDriver::connectDevice()
{
    if (connected_ && sock_ >= 0) return true;
    disconnectDevice();

    int s = socket(AF_INET, SOCK_STREAM, 0);
    if (s < 0) {
        setStringParam(0, pLastError_, "socket() failed");
        callParamCallbacks(0);
        return false;
    }

    int flags = fcntl(s, F_GETFL, 0);
    fcntl(s, F_SETFL, flags | O_NONBLOCK);

    int one = 1;
    setsockopt(s, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));

    struct sockaddr_in addr;
    std::memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(static_cast<uint16_t>(tcpPort_));
    if (inet_pton(AF_INET, ipAddr_.c_str(), &addr.sin_addr) != 1) {
        close(s);
        setStringParam(0, pLastError_, "Invalid IPv4 address");
        callParamCallbacks(0);
        return false;
    }

    int rc = ::connect(s, reinterpret_cast<struct sockaddr *>(&addr), sizeof(addr));
    if (rc < 0 && errno != EINPROGRESS) {
        close(s);
        setStringParam(0, pLastError_, "TCP connect() failed");
        callParamCallbacks(0);
        return false;
    }

    if (rc < 0) {
        struct pollfd pfd;
        pfd.fd = s;
        pfd.events = POLLOUT;
        if (poll(&pfd, 1, 1500) <= 0) {
            close(s);
            setStringParam(0, pLastError_, "TCP connect timeout");
            callParamCallbacks(0);
            return false;
        }
        int soErr = 0;
        socklen_t soLen = sizeof(soErr);
        getsockopt(s, SOL_SOCKET, SO_ERROR, &soErr, &soLen);
        if (soErr != 0) {
            close(s);
            setStringParam(0, pLastError_, "TCP connect refused");
            callParamCallbacks(0);
            return false;
        }
    }

    sock_ = s;
    connected_ = true;

    char reply[256];
    if (sendCommand("\x12\x16", reply, sizeof(reply))) {
        setStringParam(0, pModel_, reply);
    }

    if (sendCommand("MG _BN", reply, sizeof(reply))) {
        double bn = std::strtod(reply, nullptr);
        char snBuf[64];
        snprintf(snBuf, sizeof(snBuf), "%.0f", bn);
        setStringParam(0, pSerialNumber_, snBuf);
    }

    double dqVals[8] = {0};
    if (sendCommand("MG _DQ0,_DQ1,_DQ2,_DQ3", reply, sizeof(reply))) {
        std::sscanf(reply, "%lf %lf %lf %lf", &dqVals[0], &dqVals[1], &dqVals[2], &dqVals[3]);
    }
    if (sendCommand("MG _DQ4,_DQ5,_DQ6,_DQ7", reply, sizeof(reply))) {
        std::sscanf(reply, "%lf %lf %lf %lf", &dqVals[4], &dqVals[5], &dqVals[6], &dqVals[7]);
    }
    for (int ch = 0; ch < NUM_GALIL_AO_CHANNELS; ++ch) {
        int dqCode = static_cast<int>(std::lround(dqVals[ch]));
        setIntegerParam(ch, pAoDqCode_, dqCode);
        setStringParam(ch, pAoHwRange_, dqCodeToRangeString(dqCode));
        callParamCallbacks(ch);
    }

    if (!pollOnce(true)) {
        disconnectDevice();
        return false;
    }

    setIntegerParam(0, pConnected_, 1);
    setStringParam(0, pLastError_, "OK");
    callParamCallbacks(0);

    printf("%s: Connected to %s:%d (AO0..AO7 clamped to [%.1f V, %.1f V])\n",
           driverName, ipAddr_.c_str(), tcpPort_, minVolts_, maxVolts_);
    return true;
}

bool GalilRioDriver::pollOnce(bool initSetpoints)
{
    char reply0[256];
    char reply1[256];
    double v[NUM_GALIL_AO_CHANNELS] = {0.0};

    epicsTimeStamp t0, t1;
    epicsTimeGetCurrent(&t0);

    if (!sendCommand("MG @AO[0],@AO[1],@AO[2],@AO[3]", reply0, sizeof(reply0))) {
        return false;
    }
    if (std::sscanf(reply0, "%lf %lf %lf %lf", &v[0], &v[1], &v[2], &v[3]) != 4) {
        setStringParam(0, pLastError_, "Failed parsing @AO[0..3]");
        return false;
    }

    if (!sendCommand("MG @AO[4],@AO[5],@AO[6],@AO[7]", reply1, sizeof(reply1))) {
        return false;
    }
    if (std::sscanf(reply1, "%lf %lf %lf %lf", &v[4], &v[5], &v[6], &v[7]) != 4) {
        setStringParam(0, pLastError_, "Failed parsing @AO[4..7]");
        return false;
    }

    epicsTimeGetCurrent(&t1);
    double dtMs = epicsTimeDiffInSeconds(&t1, &t0) * 1e3;

    for (int ch = 0; ch < NUM_GALIL_AO_CHANNELS; ++ch) {
        setDoubleParam(ch, pAoRbv_, v[ch]);
        bool externalChange = std::fabs(v[ch] - lastHwRbv_[ch]) > 1e-4;
        if (initSetpoints || externalChange) {
            double clamped = v[ch];
            if (clamped < minVolts_) clamped = minVolts_;
            if (clamped > maxVolts_) clamped = maxVolts_;
            setDoubleParam(ch, pAoSetpoint_, clamped);
        }
        lastHwRbv_[ch] = v[ch];
        callParamCallbacks(ch);
    }

    setDoubleParam(0, pPollTimeMS_, dtMs);
    setIntegerParam(0, pConnected_, 1);
    callParamCallbacks(0);
    return true;
}

asynStatus GalilRioDriver::writeFloat64(asynUser *pasynUser, epicsFloat64 value)
{
    int function = pasynUser->reason;
    int addr = 0;
    getAddress(pasynUser, &addr);

    if (function == pAoSetpoint_) {
        if (addr < 0 || addr >= NUM_GALIL_AO_CHANNELS) {
            return asynError;
        }

        if (!std::isfinite(value) || value < minVolts_ || value > maxVolts_) {
            char err[128];
            snprintf(err, sizeof(err),
                     "REJECTED AO%d=%.4fV (outside %.1f..%.1fV TAO limit)",
                     addr, value, minVolts_, maxVolts_);
            setStringParam(0, pLastError_, err);
            callParamCallbacks(0);
            asynPrint(pasynUser, ASYN_TRACE_ERROR, "%s::writeFloat64 %s\n", driverName, err);
            return asynError;
        }

        if (!connected_ && !connectDevice()) {
            return asynDisconnected;
        }

        char cmd[64];
        char reply[128];
        snprintf(cmd, sizeof(cmd), "AO %d, %.6f", addr, value);
        if (!sendCommand(cmd, reply, sizeof(reply))) {
            callParamCallbacks(0);
            return asynError;
        }

        snprintf(cmd, sizeof(cmd), "MG @AO[%d]", addr);
        double rbv = value;
        if (sendCommand(cmd, reply, sizeof(reply))) {
            char *endPtr = nullptr;
            double parsed = std::strtod(reply, &endPtr);
            if (endPtr != reply) rbv = parsed;
        }

        lastHwRbv_[addr] = rbv;
        setDoubleParam(addr, pAoSetpoint_, value);
        setDoubleParam(addr, pAoRbv_,      rbv);
        setStringParam(0,    pLastError_,  "OK");
        callParamCallbacks(addr);
        callParamCallbacks(0);
        return asynSuccess;
    }

    if (function == pPollPeriodMS_) {
        if (value < 10.0) value = 10.0;
        if (value > 5000.0) value = 5000.0;
        setDoubleParam(0, pPollPeriodMS_, value);
        callParamCallbacks(0);
        return asynSuccess;
    }

    return asynPortDriver::writeFloat64(pasynUser, value);
}

void GalilRioDriver::pollTask()
{
    while (!shuttingDown_) {
        double pollMs = 100.0;

        this->lock();
        getDoubleParam(0, pPollPeriodMS_, &pollMs);
        if (!connected_) {
            connectDevice();
        } else {
            pollOnce(false);
        }
        bool isConn = connected_;
        this->unlock();

        if (!isConn) {
            epicsThreadSleep(1.0);
        } else {
            epicsThreadSleep(pollMs * 1e-3);
        }
    }
}

static const iocshArg initArg0 = {"portName",     iocshArgString};
static const iocshArg initArg1 = {"ipAddress",    iocshArgString};
static const iocshArg initArg2 = {"tcpPort",      iocshArgInt};
static const iocshArg initArg3 = {"pollPeriodMs", iocshArgDouble};
static const iocshArg initArg4 = {"minVolts",     iocshArgDouble};
static const iocshArg initArg5 = {"maxVolts",     iocshArgDouble};
static const iocshArg *const initArgs[] = {
    &initArg0, &initArg1, &initArg2, &initArg3, &initArg4, &initArg5
};
static const iocshFuncDef initFuncDef = {"GalilRioConfig", 6, initArgs};

static void initCallFunc(const iocshArgBuf *args)
{
    new GalilRioDriver(
        args[0].sval, args[1].sval, args[2].ival,
        args[3].dval, args[4].dval, args[5].dval);
}

static void GalilRioRegister(void)
{
    iocshRegister(&initFuncDef, initCallFunc);
}

extern "C" {
epicsExportRegistrar(GalilRioRegister);
}
EOF

    cat > "$top/galil_rio123App/Db/Makefile" <<'EOF'
TOP=../..
include $(TOP)/configure/CONFIG
DB += galil_rio_device.db
DB += galil_rio_ao.template
include $(TOP)/configure/RULES
EOF

    cat > "$top/galil_rio123App/Db/galil_rio_device.db" <<'EOF'
record(bi, "$(P)CONNECTED") {
    field(DESC, "Galil RIO TCP Connection")
    field(DTYP, "asynInt32")
    field(INP,  "@asyn($(PORT) 0)RIO_CONNECTED")
    field(ZNAM, "Disconnected")
    field(ONAM, "Connected")
    field(ZSV,  "MAJOR")
    field(OSV,  "NO_ALARM")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}

record(stringin, "$(P)MODEL") {
    field(DESC, "Galil Controller Model/Rev")
    field(DTYP, "asynOctetRead")
    field(INP,  "@asyn($(PORT) 0)RIO_MODEL")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}

record(stringin, "$(P)SERIAL_NUMBER") {
    field(DESC, "Galil Controller Serial")
    field(DTYP, "asynOctetRead")
    field(INP,  "@asyn($(PORT) 0)RIO_SERIAL_NUMBER")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}

record(ai, "$(P)MIN_VOLTS") {
    field(DESC, "Driver Min Voltage Limit")
    field(DTYP, "asynFloat64")
    field(INP,  "@asyn($(PORT) 0)RIO_MIN_VOLTS")
    field(EGU,  "V")
    field(PREC, "4")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}

record(ai, "$(P)MAX_VOLTS") {
    field(DESC, "Driver Max Voltage Limit")
    field(DTYP, "asynFloat64")
    field(INP,  "@asyn($(PORT) 0)RIO_MAX_VOLTS")
    field(EGU,  "V")
    field(PREC, "4")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}

record(ao, "$(P)POLL_PERIOD_MS") {
    field(DESC, "AO0-7 Poll Period")
    field(DTYP, "asynFloat64")
    field(OUT,  "@asyn($(PORT) 0)RIO_POLL_PERIOD_MS")
    field(EGU,  "ms")
    field(PREC, "1")
    field(DRVL, "10.0")
    field(DRVH, "5000.0")
    field(LOPR, "10.0")
    field(HOPR, "5000.0")
    field(VAL,  "100.0")
    info(asyn:READBACK, "1")
}

record(ai, "$(P)POLL_TIME_MS") {
    field(DESC, "AO0-7 TCP Poll Latency")
    field(DTYP, "asynFloat64")
    field(INP,  "@asyn($(PORT) 0)RIO_POLL_TIME_MS")
    field(EGU,  "ms")
    field(PREC, "3")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}

record(stringin, "$(P)LAST_ERROR") {
    field(DESC, "Last Driver/Safety Status")
    field(DTYP, "asynOctetRead")
    field(INP,  "@asyn($(PORT) 0)RIO_LAST_ERROR")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}
EOF

    cat > "$top/galil_rio123App/Db/galil_rio_ao.template" <<'EOF'
record(ao, "$(P)AO$(N)") {
    field(DESC, "Galil AO$(N) Voltage (0-10V)")
    field(DTYP, "asynFloat64")
    field(OUT,  "@asyn($(PORT) $(N))RIO_AO_SETPOINT")
    field(EGU,  "V")
    field(PREC, "4")
    field(LOPR, "0.0")
    field(HOPR, "10.0")
    field(DRVL, "0.0")
    field(DRVH, "10.0")
    info(asyn:READBACK, "1")
}

record(ai, "$(P)AO$(N)_RBV") {
    field(DESC, "Galil AO$(N) Readback")
    field(DTYP, "asynFloat64")
    field(INP,  "@asyn($(PORT) $(N))RIO_AO_RBV")
    field(EGU,  "V")
    field(PREC, "4")
    field(LOPR, "0.0")
    field(HOPR, "10.0")
    field(LOLO, "-0.05")
    field(HIHI, "10.05")
    field(LLSV, "MAJOR")
    field(HHSV, "MAJOR")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}

record(stringin, "$(P)AO$(N):HW_RANGE") {
    field(DESC, "AO$(N) Hardware DAC Range")
    field(DTYP, "asynOctetRead")
    field(INP,  "@asyn($(PORT) $(N))RIO_AO_HW_RANGE")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}

record(ao, "$(P)AO$(N):TweakVal") {
    field(DESC, "AO$(N) Tweak Step")
    field(EGU,  "V")
    field(PREC, "4")
    field(DRVL, "0.0")
    field(DRVH, "10.0")
    field(LOPR, "0.0")
    field(HOPR, "10.0")
    field(VAL,  "0.1")
    field(PINI, "YES")
}

record(calcout, "$(P)AO$(N):TweakUp") {
    field(DESC, "Step AO$(N) Up (<=10V)")
    field(CALC, "MIN(10.0, MAX(0.0, A+B))")
    field(INPA, "$(P)AO$(N).VAL NPP MS")
    field(INPB, "$(P)AO$(N):TweakVal.VAL NPP MS")
    field(OUT,  "$(P)AO$(N).VAL PP MS")
    field(EGU,  "V")
    field(PREC, "4")
}

record(calcout, "$(P)AO$(N):TweakDown") {
    field(DESC, "Step AO$(N) Down (>=0V)")
    field(CALC, "MAX(0.0, MIN(10.0, A-B))")
    field(INPA, "$(P)AO$(N).VAL NPP MS")
    field(INPB, "$(P)AO$(N):TweakVal.VAL NPP MS")
    field(OUT,  "$(P)AO$(N).VAL PP MS")
    field(EGU,  "V")
    field(PREC, "4")
}
EOF

    cat > "$top/iocBoot/iocgalil_rio123/galil_rio.substitutions" <<'EOF'
file "$(TOP)/db/galil_rio_device.db"
{
pattern
{P,                     PORT}
{ALSPSD:GALILRIO123:,   RIO123}
}

file "$(TOP)/db/galil_rio_ao.template"
{
pattern
{P,                     PORT,    N}
{ALSPSD:GALILRIO123:,   RIO123,  0}
{ALSPSD:GALILRIO123:,   RIO123,  1}
{ALSPSD:GALILRIO123:,   RIO123,  2}
{ALSPSD:GALILRIO123:,   RIO123,  3}
{ALSPSD:GALILRIO123:,   RIO123,  4}
{ALSPSD:GALILRIO123:,   RIO123,  5}
{ALSPSD:GALILRIO123:,   RIO123,  6}
{ALSPSD:GALILRIO123:,   RIO123,  7}
}
EOF

    cat > "$top/iocBoot/iocgalil_rio123/auto_settings.req" <<'EOF'
$(P)POLL_PERIOD_MS
$(P)AO0:TweakVal
$(P)AO1:TweakVal
$(P)AO2:TweakVal
$(P)AO3:TweakVal
$(P)AO4:TweakVal
$(P)AO5:TweakVal
$(P)AO6:TweakVal
$(P)AO7:TweakVal
EOF

    cat > "$top/iocBoot/iocgalil_rio123/st.cmd" <<'EOF'
#!../../bin/linux-x86_64/galil_rio123
errlogInit(20000)

< envPaths

epicsEnvSet("P",         "ALSPSD:GALILRIO123:")
epicsEnvSet("IOC_PV",    "ALSPSD:GALILRIO123")
epicsEnvSet("PORT",      "RIO123")
epicsEnvSet("RIO_IP",    "192.168.10.123")
epicsEnvSet("RIO_TCP",   "23")
epicsEnvSet("POLL_MS",   "100.0")
epicsEnvSet("MIN_VOLTS", "0.0")
epicsEnvSet("MAX_VOLTS", "10.0")

cd "${TOP}"

dbLoadDatabase("dbd/galil_rio123.dbd")
galil_rio123_registerRecordDeviceDriver(pdbbase)

GalilRioConfig("$(PORT)", "$(RIO_IP)", $(RIO_TCP), $(POLL_MS), $(MIN_VOLTS), $(MAX_VOLTS))

cd "${TOP}/iocBoot/${IOC}"
dbLoadTemplate("galil_rio.substitutions")

dbLoadRecords("$(DEVIOCSTATS)/db/iocAdminSoft.db", "IOC=$(IOC_PV)")

set_requestfile_path("${TOP}/iocBoot/${IOC}")
set_requestfile_path("$(AUTOSAVE)/db")
set_savefile_path("${TOP}/iocBoot/${IOC}/autosave")

set_pass0_restoreFile("auto_settings.sav")
set_pass1_restoreFile("auto_settings.sav")

save_restoreSet_status_prefix("$(P)")
dbLoadRecords("$(AUTOSAVE)/db/save_restoreStatus.db", "P=$(P)")

iocInit()

create_monitor_set("auto_settings.req", 30, "P=$(P)")
EOF

    cat > "$top/iocBoot/iocgalil_rio123/start_ioc.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail

export EPICS_BASE="\${EPICS_BASE:-$EPICS_BASE}"
export EPICS_HOST_ARCH="\$("\${EPICS_BASE}/startup/EpicsHostArch")"
export PATH="\${EPICS_BASE}/bin/\${EPICS_HOST_ARCH}:\${PATH}"
export LD_LIBRARY_PATH="\${EPICS_BASE}/lib/\${EPICS_HOST_ARCH}:\${LD_LIBRARY_PATH:-}"

IOC_BOOT_DIR="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)"

mkdir -p "\${IOC_BOOT_DIR}/autosave"
cd "\${IOC_BOOT_DIR}"

exec ../../bin/"\${EPICS_HOST_ARCH}"/galil_rio123 st.cmd
EOF

    chmod +x "$top/iocBoot/iocgalil_rio123/st.cmd" "$top/iocBoot/iocgalil_rio123/start_ioc.sh"
    build_ioc "galil_rio123"
}

# ==============================================================================
# 5. basler_131 (ALSPSD:BASLER131: — Basler a2A1920-51gcBAS @ 192.168.10.131)
#    GitHub Sources: https://github.com/areaDetector/areaDetector.git (R3-14)
#                    + https://github.com/areaDetector/ADGenICam.git
#                    + https://github.com/areaDetector/ADAravis.git
#                    + Aravis 0.8 (https://github.com/AravisProject/aravis)
# ==============================================================================
ensure_aravis_and_adgenicam() {
    local ad_dir="$SUPPORT_DIR/areaDetector-${GITHUB_AREADETECTOR_TAG//./-}"
    local sysroot="$SUPPORT_DIR/aravis-sysroot"
    local libdir="$sysroot/usr/lib/x86_64-linux-gnu"

    # 1. Ensure user-space Aravis 0.8 + GLib/XML2 dev headers on Ubuntu 26.04 (no sudo needed)
    if [[ ! -f "$libdir/libaravis-0.8.so" || ! -f "$sysroot/usr/include/libxml2/libxml/parser.h" ]]; then
        echo "    Fetching Ubuntu 26.04 Aravis 0.8 & GLib/XML2 dev packages into $sysroot..."
        mkdir -p "$sysroot/debs"
        (
            cd "$sysroot/debs"
            apt-get download libaravis-0.8-0 libaravis-dev aravis-tools aravis-tools-cli libgio-2.0-dev libxml2-dev
            for deb in *.deb; do
                dpkg-deb -x "$deb" "$sysroot"
            done
        )
        for l in glib-2.0 gobject-2.0 gio-2.0 gthread-2.0 gmodule-2.0; do
            ln -sf "/usr/lib/x86_64-linux-gnu/lib${l}.so.0" "$libdir/lib${l}.so"
        done
        ln -sf /usr/lib/x86_64-linux-gnu/libxml2.so.16 "$libdir/libxml2.so"
    fi

    # 2. Ensure ADGenICam & ADAravis submodules are checked out from GitHub
    (
        cd "$ad_dir"
        if [[ ! -f ADGenICam/Makefile || ! -f ADAravis/Makefile ]]; then
            git submodule update --init ADGenICam ADAravis
        fi
    )

    # 3. Apply Ubuntu 26.04 libxml2 2.15 & Aravis configuration in areaDetector
    local rebuild_ad=0
    if ! grep -q "^ADARAVIS=" "$ad_dir/configure/RELEASE.local"; then
        sed -i 's/^#ADARAVIS=/ADARAVIS=/; s/^#ADGENICAM=/ADGENICAM=/' "$ad_dir/configure/RELEASE.local"
        rebuild_ad=1
    fi

    if [[ -f "$ad_dir/ADSupport/lib/$EPICS_HOST_ARCH/libnanohttp_stream.so" ]] || ! grep -q "^XML2_EXTERNAL = YES" "$ad_dir/configure/CONFIG_SITE.local"; then
        rm -rf "$ad_dir/ADSupport/lib/$EPICS_HOST_ARCH/libnanohttp_stream"* \
               "$ad_dir/ADSupport/lib/$EPICS_HOST_ARCH/libxml2"* \
               "$ad_dir/ADSupport/include/os/Linux/libxml"* \
               "$ad_dir/ADSupport/include/libxml"*
        ln -sf /usr/lib/x86_64-linux-gnu/libxml2.so.16 "$ad_dir/ADSupport/lib/$EPICS_HOST_ARCH/libxml2.so"

        python3 - "$ad_dir/configure/CONFIG_SITE.local" "$sysroot" <<'PYEOF'
import sys, pathlib, re
p = pathlib.Path(sys.argv[1])
sr = sys.argv[2]
txt = p.read_text()
txt = re.sub(r"^WITH_GRAPHICSMAGICK\s*=\s*YES", "WITH_GRAPHICSMAGICK     = NO", txt, flags=re.M)
txt = re.sub(
    r"XML2_EXTERNAL\s*=\s*NO.*?#XML2_LIB\s*=",
    f"XML2_EXTERNAL = YES\nXML2_INCLUDE  = {sr}/usr/include/libxml2\nXML2_LIB      = {sr}/usr/lib/x86_64-linux-gnu",
    txt,
    flags=re.S,
)
aravis_block = (
    f"ARAVIS_LIB      = {sr}/usr/lib/x86_64-linux-gnu\n"
    f"ARAVIS_INCLUDE  = {sr}/usr/include/aravis-0.8\n"
    f"GLIB_INCLUDE = {sr}/usr/include/glib-2.0 {sr}/usr/lib/x86_64-linux-gnu/glib-2.0/include\n"
    f"glib-2.0_DIR = {sr}/usr/lib/x86_64-linux-gnu\n"
    f"USR_LDFLAGS_Linux += -L{sr}/usr/lib/x86_64-linux-gnu -Wl,-rpath,{sr}/usr/lib/x86_64-linux-gnu\n"
)
if sr not in txt:
    txt += "\n" + aravis_block
p.write_text(txt)
PYEOF
        # Fix libxml2 >= 2.13 xmlGetGlobalState() removal in ADCore R3-14
        sed -i 's/xmlGetGlobalState()->xmlFree(/xmlFree(/g' "$ad_dir/ADCore/ADApp/pluginSrc/NDFileHDF5LayoutXML.cpp"
        rebuild_ad=1
    fi

    # 4. Extract GenICam XML -> EPICS templates if cameras are online (or use Basler-a2A2600 fallback if offline)
    local arvtool="$sysroot/usr/bin/arv-tool-0.8"
    if [[ ! -f "$ad_dir/ADGenICam/GenICamApp/Db/Basler-a2A1920-51gcBAS.template" ]]; then
        (
            cd "$ad_dir/ADGenICam"
            if LD_LIBRARY_PATH="$libdir" "$arvtool" -n "Basler-a2A1920-51gcBAS-40493154" genicam > xml/Basler-a2A1920-51gcBAS.xml 2>/dev/null && [[ -s xml/Basler-a2A1920-51gcBAS.xml ]]; then
                echo "    Extracted live GenICam XML from Basler-a2A1920-51gcBAS-40493154"
            else
                cp -f xml/Basler-a2A2600-20gmBAS.xml xml/Basler-a2A1920-51gcBAS.xml
            fi
            python3 scripts/makeDb.py xml/Basler-a2A1920-51gcBAS.xml GenICamApp/Db/Basler-a2A1920-51gcBAS.template
        )
        rebuild_ad=1
    fi
    if [[ ! -f "$ad_dir/ADGenICam/GenICamApp/Db/Basler-acA5472-5gm.template" ]]; then
        (
            cd "$ad_dir/ADGenICam"
            if LD_LIBRARY_PATH="$libdir" "$arvtool" -n "Basler-acA5472-5gm-24462081" genicam > xml/Basler-acA5472-5gm.xml 2>/dev/null && [[ -s xml/Basler-acA5472-5gm.xml ]]; then
                echo "    Extracted live GenICam XML from Basler-acA5472-5gm-24462081"
            else
                cp -f xml/Basler-acA3088-16gm.xml xml/Basler-acA5472-5gm.xml
            fi
            python3 scripts/makeDb.py xml/Basler-acA5472-5gm.xml GenICamApp/Db/Basler-acA5472-5gm.template
        )
        rebuild_ad=1
    fi

    if [[ "$DOWNLOAD_ONLY" -eq 0 ]]; then
        if [[ "$rebuild_ad" -eq 1 || ! -f "$ad_dir/ADAravis/lib/$EPICS_HOST_ARCH/libADAravis.so" ]]; then
            echo "    Building ADCore, ADGenICam, and ADAravis..."
            make -C "$ad_dir/ADCore" -j"$JOBS"
            make -C "$ad_dir/ADGenICam" -j"$JOBS"
            make -C "$ad_dir/ADAravis" -j"$JOBS"
        fi
    fi
}

install_basler_131() {
    echo ""
    echo "==> [5/5] Installing basler_131 (ALSPSD:BASLER131: @ 192.168.10.131)"
    echo "    Sources: $GITHUB_AREADETECTOR_REPO ($GITHUB_AREADETECTOR_TAG)"
    echo "             $GITHUB_ADGENICAM_REPO + $GITHUB_ADARAVIS_REPO"

    ensure_aravis_and_adgenicam

    scaffold_ioc "basler_131"
    local top="$IOCS_DIR/basler_131"

    cat > "$top/configure/RELEASE" <<EOF
SUPPORT       = $SUPPORT_DIR
AREA_DETECTOR = \$(SUPPORT)/areaDetector-R3-14

-include \$(AREA_DETECTOR)/configure/RELEASE_PRODS.local

ADGENICAM     = \$(AREA_DETECTOR)/ADGenICam
ADARAVIS      = \$(AREA_DETECTOR)/ADAravis

-include \$(TOP)/../RELEASE.local
-include \$(TOP)/../RELEASE.\$(EPICS_HOST_ARCH).local
-include \$(TOP)/configure/RELEASE.local
EOF

    cat > "$top/configure/CONFIG_SITE" <<'EOF'
CHECK_RELEASE = YES

-include $(AREA_DETECTOR)/configure/CONFIG_SITE
-include $(AREA_DETECTOR)/configure/CONFIG_SITE.local

WITH_GRAPHICSMAGICK = NO
WITH_NEXUS          = NO
EOF

    cat > "$top/basler_131App/src/Makefile" <<'EOF'
TOP=../..
include $(TOP)/configure/CONFIG

PROD_NAME = basler_131
PROD_IOC_Linux += $(PROD_NAME)

DBD += $(PROD_NAME).dbd
$(PROD_NAME)_DBD += ADGenICamSupport.dbd
$(PROD_NAME)_DBD += ADAravisSupport.dbd

PROD_SRCS += $(PROD_NAME)_registerRecordDeviceDriver.cpp
PROD_SRCS += basler_131Main.cpp

PROD_LIBS += ADAravis
PROD_LIBS += ADGenICam

ifdef ARAVIS_LIB
  aravis-0.8_DIR = $(ARAVIS_LIB)
  PROD_LIBS     += aravis-0.8
else
  PROD_SYS_LIBS += aravis-0.8
endif

PROD_SYS_LIBS += gio-2.0 gobject-2.0 gthread-2.0 glib-2.0
PROD_SYS_LIBS += usb-1.0

include $(ADCORE)/ADApp/commonDriverMakefile

include $(TOP)/configure/RULES
EOF

    cat > "$top/iocBoot/iocbasler_131/commonPlugins.cmd" <<'EOF'
NDFileTIFFConfigure("FileTIFF1", $(QSIZE), 0, "$(PORT)", 0)
dbLoadRecords("NDFileTIFF.template",  "P=$(PREFIX),R=TIFF1:,PORT=FileTIFF1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")

NDFileHDF5Configure("FileHDF1", $(QSIZE), 0, "$(PORT)", 0)
dbLoadRecords("NDFileHDF5.template",  "P=$(PREFIX),R=HDF1:,PORT=FileHDF1,ADDR=0,TIMEOUT=1,XMLSIZE=2048,NDARRAY_PORT=$(PORT)")

NDFileJPEGConfigure("FileJPEG1", $(QSIZE), 0, "$(PORT)", 0)
dbLoadRecords("NDFileJPEG.template",  "P=$(PREFIX),R=JPEG1:,PORT=FileJPEG1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")

NDROIConfigure("ROI1", $(QSIZE), 0, "$(PORT)", 0, 0, 0, 0, 0, $(MAX_THREADS=5))
dbLoadRecords("NDROI.template",       "P=$(PREFIX),R=ROI1:,PORT=ROI1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")
NDROIConfigure("ROI2", $(QSIZE), 0, "$(PORT)", 0, 0, 0, 0, 0, $(MAX_THREADS=5))
dbLoadRecords("NDROI.template",       "P=$(PREFIX),R=ROI2:,PORT=ROI2,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")
NDROIConfigure("ROI3", $(QSIZE), 0, "$(PORT)", 0, 0, 0, 0, 0, $(MAX_THREADS=5))
dbLoadRecords("NDROI.template",       "P=$(PREFIX),R=ROI3:,PORT=ROI3,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")
NDROIConfigure("ROI4", $(QSIZE), 0, "$(PORT)", 0, 0, 0, 0, 0, $(MAX_THREADS=5))
dbLoadRecords("NDROI.template",       "P=$(PREFIX),R=ROI4:,PORT=ROI4,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")

NDStatsConfigure("STATS1", $(QSIZE), 0, "$(PORT)", 0, 0, 0, 0, 0, $(MAX_THREADS=5))
dbLoadRecords("NDStats.template",     "P=$(PREFIX),R=Stats1:,PORT=STATS1,ADDR=0,TIMEOUT=1,HIST_SIZE=256,XSIZE=$(XSIZE),YSIZE=$(YSIZE),NCHANS=$(NCHANS),NDARRAY_PORT=$(PORT)")
NDTimeSeriesConfigure("STATS1_TS", $(QSIZE), 0, "STATS1", 1, 23)
dbLoadRecords("$(ADCORE)/db/NDTimeSeries.template", "P=$(PREFIX),R=Stats1:TS:,PORT=STATS1_TS,ADDR=0,TIMEOUT=1,NDARRAY_PORT=STATS1,NDARRAY_ADDR=1,NCHANS=$(NCHANS),ENABLED=1")

NDProcessConfigure("PROC1", $(QSIZE), 0, "$(PORT)", 0, 0, 0)
dbLoadRecords("NDProcess.template",      "P=$(PREFIX),R=Proc1:,PORT=PROC1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")

NDTransformConfigure("TRANS1", $(QSIZE), 0, "$(PORT)", 0, 0, 0, 0, 0, $(MAX_THREADS=5))
dbLoadRecords("NDTransform.template",    "P=$(PREFIX),R=Trans1:,PORT=TRANS1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")

NDColorConvertConfigure("CC1", $(QSIZE), 0, "$(PORT)", 0, 0, 0, 0, 0, $(MAX_THREADS=5))
dbLoadRecords("NDColorConvert.template", "P=$(PREFIX),R=CC1:,PORT=CC1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")

NDCodecConfigure("CODEC1", $(QSIZE), 0, "$(PORT)", 0, 0, 0, 0, 0, 5)
dbLoadRecords("NDCodec.template",        "P=$(PREFIX),R=Codec1:,PORT=CODEC1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")

NDPvaConfigure("PVA1", $(QSIZE), 0, "$(PORT)", 0, $(PREFIX)Pva1:Image, 0, 0, 0)
dbLoadRecords("NDPva.template",          "P=$(PREFIX),R=Pva1:,PORT=PVA1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")
startPVAServer

dbLoadRecords("$(DEVIOCSTATS)/db/iocAdminSoft.db", "IOC=$(IOC_PV)")

set_requestfile_path("./")
set_requestfile_path("$(ADCORE)/db")
set_requestfile_path("$(ADCORE)/iocBoot")
set_requestfile_path("$(ADGENICAM)/GenICamApp/Db")
set_requestfile_path("$(ADARAVIS)/aravisApp/Db")
set_requestfile_path("$(CALC)/db")
set_requestfile_path("$(SSCAN)/db")
set_requestfile_path("$(AUTOSAVE)/db")
set_savefile_path("./autosave")
set_pass0_restoreFile("auto_settings.sav")
set_pass1_restoreFile("auto_settings.sav")
save_restoreSet_status_prefix("$(PREFIX)")
dbLoadRecords("$(AUTOSAVE)/db/save_restoreStatus.db", "P=$(PREFIX)")

callbackSetQueueSize(5000)
EOF

    cat > "$top/iocBoot/iocbasler_131/auto_settings.req" <<'EOF'
file "NDStdArrays_settings.req",    P=$(P), R=image1:
file "NDFileTIFF_settings.req",     P=$(P), R=TIFF1:
file "NDFileHDF5_settings.req",     P=$(P), R=HDF1:
file "NDFileJPEG_settings.req",     P=$(P), R=JPEG1:
file "NDROI_settings.req",          P=$(P), R=ROI1:
file "NDROI_settings.req",          P=$(P), R=ROI2:
file "NDROI_settings.req",          P=$(P), R=ROI3:
file "NDROI_settings.req",          P=$(P), R=ROI4:
file "NDStats_settings.req",        P=$(P), R=Stats1:
file "NDProcess_settings.req",      P=$(P), R=Proc1:
file "NDTransform_settings.req",    P=$(P), R=Trans1:
file "NDColorConvert_settings.req", P=$(P), R=CC1:
file "NDPva_settings.req",          P=$(P), R=Pva1:
EOF

    cat > "$top/iocBoot/iocbasler_131/st.cmd" <<'EOF'
#!../../bin/linux-x86_64/basler_131
< envPaths
errlogInit(20000)

epicsEnvSet("PREFIX",          "ALSPSD:BASLER131:")
epicsEnvSet("IOC_PV",          "ALSPSD:BASLER131")
epicsEnvSet("PORT",            "BASLER131")
epicsEnvSet("CAMERA_NAME",     "$(CAMERA_NAME=Basler-a2A1920-51gcBAS-40493154)")
epicsEnvSet("XSIZE",           "1936")
epicsEnvSet("YSIZE",           "1216")
epicsEnvSet("NELEMENTS",       "7062528")
epicsEnvSet("QSIZE",           "200")
epicsEnvSet("NCHANS",          "2048")
epicsEnvSet("CBUFFS",          "100")
epicsEnvSet("ENABLE_CACHING",  "1")
epicsEnvSet("GENICAM_DB_FILE", "$(ADGENICAM)/db/Basler-a2A1920-51gcBAS.template")
epicsEnvSet("EPICS_DB_INCLUDE_PATH", "$(ADCORE)/db:$(ADGENICAM)/db:$(ADARAVIS)/db")
epicsEnvSet("EPICS_CA_MAX_ARRAY_BYTES", "33554432")

cd "${TOP}"

dbLoadDatabase("dbd/basler_131.dbd")
basler_131_registerRecordDeviceDriver(pdbbase)

aravisConfig("$(PORT)", "$(CAMERA_NAME)", $(ENABLE_CACHING), 0, 0, 0)
asynSetTraceIOMask("$(PORT)", 0, 2)

dbLoadRecords("$(ADARAVIS)/db/aravisCamera.template", "P=$(PREFIX),R=cam1:,PORT=$(PORT)")
dbLoadRecords("$(GENICAM_DB_FILE)", "P=$(PREFIX),R=cam1:,PORT=$(PORT)")

NDStdArraysConfigure("Image1", 20, 0, "$(PORT)", 0, 0)
dbLoadRecords("$(ADCORE)/db/NDStdArrays.template", "P=$(PREFIX),R=image1:,PORT=Image1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT),TYPE=Int16,FTVL=SHORT,NELEMENTS=$(NELEMENTS)")

cd "${TOP}/iocBoot/${IOC}"
< commonPlugins.cmd

iocInit()

dbpf "$(PREFIX)cam1:ArrayCallbacks" "Enable"
dbpf "$(PREFIX)image1:EnableCallbacks" "Enable"
dbpf "$(PREFIX)Stats1:EnableCallbacks" "Enable"
dbpf "$(PREFIX)Stats1:ComputeStatistics" "Yes"
dbpf "$(PREFIX)Pva1:EnableCallbacks" "Enable"

create_monitor_set("auto_settings.req", 30, "P=$(PREFIX)")
EOF

    cat > "$top/iocBoot/iocbasler_131/start_ioc.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail

export EPICS_BASE="\${EPICS_BASE:-$EPICS_BASE}"
export EPICS_HOST_ARCH="\$("\${EPICS_BASE}/startup/EpicsHostArch")"
export PATH="$SUPPORT_DIR/aravis-sysroot/usr/bin:\${EPICS_BASE}/bin/\${EPICS_HOST_ARCH}:\${PATH}"
export LD_LIBRARY_PATH="$SUPPORT_DIR/aravis-sysroot/usr/lib/x86_64-linux-gnu:\${EPICS_BASE}/lib/\${EPICS_HOST_ARCH}:\${LD_LIBRARY_PATH:-}"
export EPICS_CA_MAX_ARRAY_BYTES="\${EPICS_CA_MAX_ARRAY_BYTES:-33554432}"

IOC_BOOT_DIR="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)"

mkdir -p "\${IOC_BOOT_DIR}/autosave"
cd "\${IOC_BOOT_DIR}"

exec ../../bin/"\${EPICS_HOST_ARCH}"/basler_131 st.cmd
EOF

    chmod +x "$top/iocBoot/iocbasler_131/st.cmd" "$top/iocBoot/iocbasler_131/start_ioc.sh"
    build_ioc "basler_131"
}

# ==============================================================================
# 6. newport_esp32 (ALSPSD:ESP32: — Newport ESP302 @ 192.168.10.32:5001)
#    GitHub Source: https://github.com/epics-modules/motor.git (R7-4)
#                   + Model 3 asynMotorController ESP302 TCP ASCII driver
# ==============================================================================
install_newport_esp32() {
    echo ""
    echo "==> Installing newport_esp32 (ALSPSD:ESP32: @ 192.168.10.32:5001)"
    echo "    Source: $GITHUB_MOTOR_REPO ($GITHUB_MOTOR_TAG, Model 3 asynMotor)"

    local motor_dir="$SUPPORT_DIR/motor-${GITHUB_MOTOR_TAG//./-}"
    if [[ ! -d "$motor_dir" ]]; then
        git clone -q --branch "$GITHUB_MOTOR_TAG" --depth 1 "$GITHUB_MOTOR_REPO" "$motor_dir"
    fi

    scaffold_ioc "newport_esp32"
    local top="$IOCS_DIR/newport_esp32"

    cat > "$top/configure/RELEASE" <<EOF
# ==============================================================================
# configure/RELEASE for ALSPSD:ESP32 Newport ESP302 IOC
# ==============================================================================
SUPPORT = $SUPPORT_DIR

ASYN       = \$(SUPPORT)/asyn-R4-46
AUTOSAVE   = \$(SUPPORT)/autosave-R6-0
BUSY       = \$(SUPPORT)/busy-R1-7-5
CALC       = \$(SUPPORT)/calc-R3-8
DEVIOCSTATS= \$(SUPPORT)/iocStats-4-0-1
MOTOR      = \$(SUPPORT)/motor-R7-4
SNCSEQ     = \$(SUPPORT)/sequencer-R2-2-10
SSCAN      = \$(SUPPORT)/sscan-R2-13

EPICS_BASE = $EPICS_BASE

-include \$(TOP)/../RELEASE.local
-include \$(TOP)/../RELEASE.\$(EPICS_HOST_ARCH).local
-include \$(TOP)/configure/RELEASE.local
EOF

    cat > "$top/newport_esp32App/src/ESP302Driver.h" <<'EOF'
#ifndef ESP302_DRIVER_H
#define ESP302_DRIVER_H

#include <asynMotorController.h>
#include <asynMotorAxis.h>

#define ESP302_FIRMWARE_STR        "ESP302_FIRMWARE"
#define ESP302_LAST_ERROR_STR      "ESP302_LAST_ERROR"
#define ESP302_STAGE_ID_STR        "ESP302_STAGE_ID"
#define ESP302_STAGE_CONNECTED_STR "ESP302_STAGE_CONNECTED"
#define ESP302_UNIT_STR            "ESP302_UNIT_STR"

class ESP302Controller;

class epicsShareClass ESP302Axis : public asynMotorAxis {
public:
    ESP302Axis(ESP302Controller *pC, int axisNo, double stepSize);
    void report(FILE *fp, int level) override;
    asynStatus move(double position, int relative, double minVelocity, double maxVelocity, double acceleration) override;
    asynStatus moveVelocity(double minVelocity, double maxVelocity, double acceleration) override;
    asynStatus home(double minVelocity, double maxVelocity, double acceleration, int forwards) override;
    asynStatus stop(double acceleration) override;
    asynStatus poll(bool *moving) override;
    asynStatus setPosition(double position) override;
    asynStatus setClosedLoop(bool closedLoop) override;

    void setStepSize(double stepSize);
    void refreshStageInfo();

private:
    asynStatus sendAccelAndVelocity(double acceleration, double velocity);

    ESP302Controller *pC_;
    double stepSize_;
    double maxVelEgu_;
    double maxAccEgu_;
    bool stageConnected_;

    friend class ESP302Controller;
};

class epicsShareClass ESP302Controller : public asynMotorController {
public:
    ESP302Controller(const char *portName, const char *ipPortName, int numAxes,
                     double movingPollPeriod, double idlePollPeriod, int enableSetPosition);
    void report(FILE *fp, int level) override;
    ESP302Axis *getAxis(asynUser *pasynUser) override;
    ESP302Axis *getAxis(int axisNo) override;

    asynStatus sendCmd(const char *cmd);
    asynStatus queryCmd(const char *cmd, char *resp, size_t respLen);
    void checkControllerError();

protected:
    int pFirmware_;
    int pLastError_;
    int pStageId_;
    int pStageConnected_;
    int pUnitStr_;

private:
    int enableSetPosition_;

    friend class ESP302Axis;
};

#endif // ESP302_DRIVER_H
EOF

    cat > "$top/newport_esp32App/src/ESP302Driver.cpp" <<'EOF'
/*
 * ESP302Driver.cpp
 *
 * EPICS Model 3 asynMotorController / asynMotorAxis driver for the
 * Newport ESP302 (and ESP301) Ethernet/TCP ASCII motion controller.
 *
 * Features:
 *   - Native CRLF TCP socket protocol (port 5001) via drvAsynIPPort
 *   - Graceful handling of unconnected axes ("NO STAGE") without poisoning
 *     connected axes with controller-wide error flags
 *   - Hardware limit & home switch decoding (PH?), homed state (TS?),
 *     closed-loop motor power control (.CNEN -> MO / MF), and velocity/accel
 *     clamping against stage VU?/AU? maxima
 */

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <cctype>

#include <iocsh.h>
#include <epicsThread.h>
#include <epicsString.h>
#include <asynOctetSyncIO.h>
#include <epicsExport.h>

#include "ESP302Driver.h"

static const char *unitCodeToStr(int code) {
    switch (code) {
        case 0:  return "cnt";
        case 1:  return "step";
        case 2:  return "mm";
        case 3:  return "um";
        case 4:  return "in";
        case 5:  return "mil";
        case 6:  return "uIn";
        case 7:  return "deg";
        case 8:  return "grad";
        case 9:  return "rad";
        case 10: return "mrad";
        case 11: return "urad";
        default: return "EGU";
    }
}

static void trimTrailingSpace(char *s) {
    if (!s) return;
    size_t n = strlen(s);
    while (n > 0 && (s[n - 1] == '\r' || s[n - 1] == '\n' || s[n - 1] == ' ' || s[n - 1] == '\t')) {
        s[--n] = '\0';
    }
}

ESP302Controller::ESP302Controller(const char *portName, const char *ipPortName, int numAxes,
                                   double movingPollPeriod, double idlePollPeriod, int enableSetPosition)
    : asynMotorController(portName, numAxes, 5,
                          0, 0,
                          ASYN_CANBLOCK | ASYN_MULTIDEVICE,
                          1, 0, 0),
      enableSetPosition_(enableSetPosition)
{
    createParam(ESP302_FIRMWARE_STR,        asynParamOctet, &pFirmware_);
    createParam(ESP302_LAST_ERROR_STR,      asynParamOctet, &pLastError_);
    createParam(ESP302_STAGE_ID_STR,        asynParamOctet, &pStageId_);
    createParam(ESP302_STAGE_CONNECTED_STR, asynParamInt32, &pStageConnected_);
    createParam(ESP302_UNIT_STR,            asynParamOctet, &pUnitStr_);

    asynStatus status = pasynOctetSyncIO->connect(ipPortName, 0, &pasynUserController_, NULL);
    if (status != asynSuccess) {
        asynPrint(this->pasynUserSelf, ASYN_TRACE_ERROR,
                  "ESP302Controller: cannot connect to asyn port %s\n", ipPortName);
    } else {
        pasynOctetSyncIO->setInputEos(pasynUserController_, "\r\n", 2);
        pasynOctetSyncIO->setOutputEos(pasynUserController_, "\r\n", 2);
        pasynOctetSyncIO->flush(pasynUserController_);
    }

    char resp[256] = {0};
    if (queryCmd("VE?", resp, sizeof(resp)) == asynSuccess && resp[0] != '\0') {
        setStringParam(pFirmware_, resp);
    } else {
        setStringParam(pFirmware_, "Unknown / Disconnected");
    }

    // Drain any stale startup error from the controller FIFO
    checkControllerError();
    setStringParam(pLastError_, "OK");

    for (int axis = 0; axis < numAxes; axis++) {
        new ESP302Axis(this, axis, 0.001);
    }

    startPoller(movingPollPeriod, idlePollPeriod, 2);
}

asynStatus ESP302Controller::sendCmd(const char *cmd) {
    size_t nwrite = 0;
    return pasynOctetSyncIO->write(pasynUserController_, cmd, strlen(cmd), 2.0, &nwrite);
}

asynStatus ESP302Controller::queryCmd(const char *cmd, char *resp, size_t respLen) {
    size_t nwrite = 0, nread = 0;
    int eomReason = 0;
    if (respLen == 0) return asynError;
    resp[0] = '\0';
    asynStatus status = pasynOctetSyncIO->writeRead(
        pasynUserController_, cmd, strlen(cmd), resp, respLen - 1, 2.0, &nwrite, &nread, &eomReason);
    if (status == asynSuccess) {
        resp[nread < respLen ? nread : respLen - 1] = '\0';
        trimTrailingSpace(resp);
    }
    return status;
}

void ESP302Controller::checkControllerError() {
    char tb[256] = {0};
    if (queryCmd("TB?", tb, sizeof(tb)) == asynSuccess && tb[0] != '\0') {
        int code = atoi(tb);
        if (code != 0) {
            setStringParam(pLastError_, tb);
        }
    }
}

void ESP302Controller::report(FILE *fp, int level) {
    char fw[128] = {0};
    getStringParam(pFirmware_, sizeof(fw), fw);
    fprintf(fp, "Newport ESP302 driver %s: numAxes=%d, firmware='%s', poll=(%.3fs moving, %.3fs idle)\n",
            this->portName, numAxes_, fw, movingPollPeriod_, idlePollPeriod_);
    asynMotorController::report(fp, level);
}

ESP302Axis *ESP302Controller::getAxis(asynUser *pasynUser) {
    return static_cast<ESP302Axis *>(asynMotorController::getAxis(pasynUser));
}

ESP302Axis *ESP302Controller::getAxis(int axisNo) {
    return static_cast<ESP302Axis *>(asynMotorController::getAxis(axisNo));
}

// =============================================================================
// ESP302Axis Implementation
// =============================================================================

ESP302Axis::ESP302Axis(ESP302Controller *pC, int axisNo, double stepSize)
    : asynMotorAxis(pC, axisNo),
      pC_(pC),
      stepSize_(stepSize > 0.0 ? stepSize : 0.001),
      maxVelEgu_(50.0),
      maxAccEgu_(200.0),
      stageConnected_(false)
{
    setIntegerParam(pC_->motorStatusHasEncoder_, 1);
    setIntegerParam(pC_->motorStatusGainSupport_, 1);
    refreshStageInfo();
    callParamCallbacks();
}

void ESP302Axis::setStepSize(double stepSize) {
    if (stepSize > 0.0) {
        stepSize_ = stepSize;
    }
}

void ESP302Axis::refreshStageInfo() {
    char cmd[64], resp[256];
    int ax = axisNo_ + 1;

    snprintf(cmd, sizeof(cmd), "%dID?", ax);
    if (pC_->queryCmd(cmd, resp, sizeof(resp)) == asynSuccess && resp[0] != '\0') {
        pC_->setStringParam(axisNo_, pC_->pStageId_, resp);
        stageConnected_ = (epicsStrnCaseCmp(resp, "NO STAGE", 8) != 0);
    } else {
        pC_->setStringParam(axisNo_, pC_->pStageId_, "UNKNOWN");
        stageConnected_ = false;
    }
    pC_->setIntegerParam(axisNo_, pC_->pStageConnected_, stageConnected_ ? 1 : 0);

    snprintf(cmd, sizeof(cmd), "%dSN?", ax);
    if (pC_->queryCmd(cmd, resp, sizeof(resp)) == asynSuccess && resp[0] != '\0') {
        pC_->setStringParam(axisNo_, pC_->pUnitStr_, unitCodeToStr(atoi(resp)));
    }

    snprintf(cmd, sizeof(cmd), "%dSU?", ax);
    if (pC_->queryCmd(cmd, resp, sizeof(resp)) == asynSuccess) {
        double su = atof(resp);
        if (su > 0.0) stepSize_ = su;
    }

    snprintf(cmd, sizeof(cmd), "%dVU?", ax);
    if (pC_->queryCmd(cmd, resp, sizeof(resp)) == asynSuccess) {
        double vu = atof(resp);
        if (vu > 0.0) maxVelEgu_ = vu;
    }

    snprintf(cmd, sizeof(cmd), "%dAU?", ax);
    if (pC_->queryCmd(cmd, resp, sizeof(resp)) == asynSuccess) {
        double au = atof(resp);
        if (au > 0.0) maxAccEgu_ = au;
    }

    // Drain any benign startup query error
    pC_->checkControllerError();
}

void ESP302Axis::report(FILE *fp, int level) {
    if (level > 0) {
        fprintf(fp, "  Axis %d: connected=%d, stepSize=%.6f, maxVel=%.3f, maxAcc=%.3f\n",
                axisNo_ + 1, stageConnected_ ? 1 : 0, stepSize_, maxVelEgu_, maxAccEgu_);
    }
    asynMotorAxis::report(fp, level);
}

asynStatus ESP302Axis::sendAccelAndVelocity(double acceleration, double velocity) {
    char cmd[128];
    int ax = axisNo_ + 1;

    double velEgu = fabs(velocity * stepSize_);
    if (velEgu <= 0.0) velEgu = stepSize_;
    if (velEgu > maxVelEgu_) velEgu = maxVelEgu_;

    double accEgu = fabs(acceleration * stepSize_);
    if (accEgu <= 0.0) accEgu = maxAccEgu_ * 0.1;
    if (accEgu > maxAccEgu_) accEgu = maxAccEgu_;

    snprintf(cmd, sizeof(cmd), "%dVA%.6f", ax, velEgu);
    asynStatus st = pC_->sendCmd(cmd);
    if (st != asynSuccess) return st;

    snprintf(cmd, sizeof(cmd), "%dAC%.6f;%dAG%.6f", ax, accEgu, ax, accEgu);
    return pC_->sendCmd(cmd);
}

asynStatus ESP302Axis::move(double position, int relative, double minVelocity,
                            double maxVelocity, double acceleration) {
    int ax = axisNo_ + 1;
    if (!stageConnected_) {
        refreshStageInfo();
        if (!stageConnected_) {
            char msg[80];
            snprintf(msg, sizeof(msg), "Axis %d move rejected: NO STAGE connected", ax);
            pC_->setStringParam(pC_->pLastError_, msg);
            callParamCallbacks();
            return asynError;
        }
    }

    // Ensure motor power is enabled before commanding motion
    char cmd[128], resp[64];
    snprintf(cmd, sizeof(cmd), "%dMO?", ax);
    if (pC_->queryCmd(cmd, resp, sizeof(resp)) == asynSuccess && atoi(resp) == 0) {
        snprintf(cmd, sizeof(cmd), "%dMO", ax);
        pC_->sendCmd(cmd);
    }

    asynStatus st = sendAccelAndVelocity(acceleration, maxVelocity);
    if (st != asynSuccess) return st;

    double targetEgu = position * stepSize_;
    if (relative) {
        snprintf(cmd, sizeof(cmd), "%dPR%.6f", ax, targetEgu);
    } else {
        snprintf(cmd, sizeof(cmd), "%dPA%.6f", ax, targetEgu);
    }
    st = pC_->sendCmd(cmd);
    pC_->checkControllerError();
    callParamCallbacks();
    return st;
}

asynStatus ESP302Axis::moveVelocity(double minVelocity, double maxVelocity, double acceleration) {
    int ax = axisNo_ + 1;
    if (!stageConnected_) return asynError;

    asynStatus st = sendAccelAndVelocity(acceleration, fabs(maxVelocity));
    if (st != asynSuccess) return st;

    char cmd[64];
    snprintf(cmd, sizeof(cmd), "%dMV%c", ax, (maxVelocity >= 0.0) ? '+' : '-');
    st = pC_->sendCmd(cmd);
    pC_->checkControllerError();
    return st;
}

asynStatus ESP302Axis::home(double minVelocity, double maxVelocity, double acceleration, int forwards) {
    int ax = axisNo_ + 1;
    if (!stageConnected_) return asynError;

    char cmd[64], resp[64];
    snprintf(cmd, sizeof(cmd), "%dMO?", ax);
    if (pC_->queryCmd(cmd, resp, sizeof(resp)) == asynSuccess && atoi(resp) == 0) {
        snprintf(cmd, sizeof(cmd), "%dMO", ax);
        pC_->sendCmd(cmd);
    }

    snprintf(cmd, sizeof(cmd), "%dOR", ax);
    asynStatus st = pC_->sendCmd(cmd);
    pC_->checkControllerError();
    return st;
}

asynStatus ESP302Axis::stop(double acceleration) {
    char cmd[64];
    snprintf(cmd, sizeof(cmd), "%dST", axisNo_ + 1);
    return pC_->sendCmd(cmd);
}

asynStatus ESP302Axis::setPosition(double position) {
    if (!pC_->enableSetPosition_) {
        pC_->setStringParam(pC_->pLastError_, "Set position disabled (preserve home calibration)");
        callParamCallbacks();
        return asynError;
    }
    if (!stageConnected_) return asynError;
    char cmd[64];
    snprintf(cmd, sizeof(cmd), "%dDH%.6f", axisNo_ + 1, position * stepSize_);
    return pC_->sendCmd(cmd);
}

asynStatus ESP302Axis::setClosedLoop(bool closedLoop) {
    if (!stageConnected_) return asynError;
    char cmd[64];
    snprintf(cmd, sizeof(cmd), "%d%s", axisNo_ + 1, closedLoop ? "MO" : "MF");
    return pC_->sendCmd(cmd);
}

asynStatus ESP302Axis::poll(bool *moving) {
    char cmd[64], resp[128];
    int ax = axisNo_ + 1;
    *moving = false;

    // 1. Position readback (TP?)
    snprintf(cmd, sizeof(cmd), "%dTP?", ax);
    asynStatus st = pC_->queryCmd(cmd, resp, sizeof(resp));
    if (st != asynSuccess) {
        setIntegerParam(pC_->motorStatusCommsError_, 1);
        setIntegerParam(pC_->motorStatusProblem_, 1);
        callParamCallbacks();
        return st;
    }
    setIntegerParam(pC_->motorStatusCommsError_, 0);
    setIntegerParam(pC_->motorStatusProblem_, 0);

    double posSteps = atof(resp) / stepSize_;
    setDoubleParam(pC_->motorPosition_, posSteps);
    setDoubleParam(pC_->motorEncoderPosition_, posSteps);

    if (!stageConnected_) {
        setIntegerParam(pC_->motorStatusDone_, 1);
        setIntegerParam(pC_->motorStatusMoving_, 0);
        setIntegerParam(pC_->motorStatusPowerOn_, 0);
        setIntegerParam(pC_->motorStatusHighLimit_, 0);
        setIntegerParam(pC_->motorStatusLowLimit_, 0);
        setIntegerParam(pC_->motorStatusAtHome_, 0);
        setIntegerParam(pC_->motorStatusHomed_, 0);
        callParamCallbacks();
        return asynSuccess;
    }

    // 2. Motion Done (MD?) -> 1 = done, 0 = moving
    snprintf(cmd, sizeof(cmd), "%dMD?", ax);
    if (pC_->queryCmd(cmd, resp, sizeof(resp)) == asynSuccess && resp[0] != '\0') {
        int done = (atoi(resp) != 0) ? 1 : 0;
        setIntegerParam(pC_->motorStatusDone_, done);
        setIntegerParam(pC_->motorStatusMoving_, done ? 0 : 1);
        *moving = (done == 0);
    }

    // 3. Motor Power On/Off (MO?)
    snprintf(cmd, sizeof(cmd), "%dMO?", ax);
    if (pC_->queryCmd(cmd, resp, sizeof(resp)) == asynSuccess && resp[0] != '\0') {
        setIntegerParam(pC_->motorStatusPowerOn_, (atoi(resp) != 0) ? 1 : 0);
    }

    // 4. Axis Status byte (TS?) -> bit 4 (0x10) == 0 means Homed on ESP301/ESP302
    snprintf(cmd, sizeof(cmd), "%dTS?", ax);
    if (pC_->queryCmd(cmd, resp, sizeof(resp)) == asynSuccess && resp[0] >= '@') {
        unsigned char statusByte = static_cast<unsigned char>(resp[0]);
        int homed = ((statusByte & 0x10) == 0) ? 1 : 0;
        setIntegerParam(pC_->motorStatusHomed_, homed);
    }

    // 5. Hardware limit & home switches (PH? -> "<limHex>H, <homeHex>H")
    if (pC_->queryCmd("PH?", resp, sizeof(resp)) == asynSuccess && resp[0] != '\0') {
        char *endPtr = NULL;
        unsigned long limBits = strtoul(resp, &endPtr, 16);
        int plusLs  = ((limBits >> axisNo_) & 0x1) ? 1 : 0;
        int minusLs = ((limBits >> (axisNo_ + 8)) & 0x1) ? 1 : 0;
        setIntegerParam(pC_->motorStatusHighLimit_, plusLs);
        setIntegerParam(pC_->motorStatusLowLimit_, minusLs);

        const char *comma = strchr(resp, ',');
        if (comma) {
            unsigned long homeBits = strtoul(comma + 1, NULL, 16);
            setIntegerParam(pC_->motorStatusAtHome_, ((homeBits >> axisNo_) & 0x1) ? 1 : 0);
        }
    }

    callParamCallbacks();
    return asynSuccess;
}

// =============================================================================
// iocsh Registration
// =============================================================================

extern "C" {

int ESP302CreateController(const char *portName, const char *ipPortName, int numAxes,
                           int movingPollMs, int idlePollMs, int enableSetPosition) {
    new ESP302Controller(portName, ipPortName, numAxes,
                         movingPollMs / 1000.0, idlePollMs / 1000.0, enableSetPosition);
    return asynSuccess;
}

int ESP302ConfigureAxis(const char *portName, int axisNo, double stepSize) {
    ESP302Controller *pC = static_cast<ESP302Controller *>(findAsynPortDriver(portName));
    if (!pC) {
        printf("ESP302ConfigureAxis: port '%s' not found\n", portName);
        return asynError;
    }
    ESP302Axis *pAxis = pC->getAxis(axisNo);
    if (!pAxis) {
        printf("ESP302ConfigureAxis: invalid axis %d on port '%s'\n", axisNo, portName);
        return asynError;
    }
    pAxis->setStepSize(stepSize);
    return asynSuccess;
}

static const iocshArg createArg0 = {"portName",          iocshArgString};
static const iocshArg createArg1 = {"ipPortName",        iocshArgString};
static const iocshArg createArg2 = {"numAxes",           iocshArgInt};
static const iocshArg createArg3 = {"movingPollMs",      iocshArgInt};
static const iocshArg createArg4 = {"idlePollMs",        iocshArgInt};
static const iocshArg createArg5 = {"enableSetPosition", iocshArgInt};
static const iocshArg *const createArgs[] = {
    &createArg0, &createArg1, &createArg2, &createArg3, &createArg4, &createArg5
};
static const iocshFuncDef createDef = {"ESP302CreateController", 6, createArgs};
static void createCallFunc(const iocshArgBuf *args) {
    ESP302CreateController(args[0].sval, args[1].sval, args[2].ival,
                           args[3].ival, args[4].ival, args[5].ival);
}

static const iocshArg axisArg0 = {"portName", iocshArgString};
static const iocshArg axisArg1 = {"axisNo",   iocshArgInt};
static const iocshArg axisArg2 = {"stepSize", iocshArgDouble};
static const iocshArg *const axisArgs[] = {&axisArg0, &axisArg1, &axisArg2};
static const iocshFuncDef axisDef = {"ESP302ConfigureAxis", 3, axisArgs};
static void axisCallFunc(const iocshArgBuf *args) {
    ESP302ConfigureAxis(args[0].sval, args[1].ival, args[2].dval);
}

static void ESP302Register(void) {
    iocshRegister(&createDef, createCallFunc);
    iocshRegister(&axisDef, axisCallFunc);
}

epicsExportRegistrar(ESP302Register);

} // extern "C"
EOF

    cat > "$top/newport_esp32App/src/ESP302Support.dbd" <<'EOF'
registrar(ESP302Register)
EOF

    cat > "$top/newport_esp32App/src/Makefile" <<'EOF'
TOP=../..

include $(TOP)/configure/CONFIG
#----------------------------------------
#  ADD MACRO DEFINITIONS AFTER THIS LINE
#=============================

PROD_IOC = newport_esp32
DBD += newport_esp32.dbd

newport_esp32_DBD += base.dbd
newport_esp32_DBD += qsrv.dbd
newport_esp32_DBD += PVAServerRegister.dbd
newport_esp32_DBD += asyn.dbd
newport_esp32_DBD += drvAsynIPPort.dbd
newport_esp32_DBD += drvAsynSerialPort.dbd
newport_esp32_DBD += motorSupport.dbd
newport_esp32_DBD += ESP302Support.dbd
newport_esp32_DBD += asSupport.dbd
newport_esp32_DBD += devIocStats.dbd
newport_esp32_DBD += calcSupport.dbd
newport_esp32_DBD += busySupport.dbd

newport_esp32_SRCS += ESP302Driver.cpp
newport_esp32_SRCS += newport_esp32_registerRecordDeviceDriver.cpp
newport_esp32_SRCS_DEFAULT += newport_esp32Main.cpp
newport_esp32_SRCS_vxWorks += -nil-

newport_esp32_LIBS += motor
newport_esp32_LIBS += asyn
newport_esp32_LIBS += autosave
newport_esp32_LIBS += devIocStats
newport_esp32_LIBS += calc
newport_esp32_LIBS += busy
newport_esp32_LIBS += sscan
newport_esp32_LIBS += seq pv
newport_esp32_LIBS += qsrv
newport_esp32_LIBS += $(EPICS_BASE_PVA_CORE_LIBS)
newport_esp32_LIBS += $(EPICS_BASE_IOC_LIBS)

include $(TOP)/configure/RULES
EOF

    cat > "$top/newport_esp32App/Db/Makefile" <<'EOF'
TOP=../..
include $(TOP)/configure/CONFIG
DB += esp302_extra.db
include $(TOP)/configure/RULES
EOF

    cat > "$top/newport_esp32App/Db/esp302_extra.db" <<'EOF'
record(stringin, "$(P)FIRMWARE") {
    field(DESC, "ESP302 Firmware Version")
    field(DTYP, "asynOctetRead")
    field(INP,  "@asyn($(PORT) 0)ESP302_FIRMWARE")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}

record(stringin, "$(P)LAST_ERROR") {
    field(DESC, "Last ESP302 Status/Error")
    field(DTYP, "asynOctetRead")
    field(INP,  "@asyn($(PORT) 0)ESP302_LAST_ERROR")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}

record(stringin, "$(P)motor1:STAGE_ID") {
    field(DESC, "Axis 1 Stage ID")
    field(DTYP, "asynOctetRead")
    field(INP,  "@asyn($(PORT) 0)ESP302_STAGE_ID")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}

record(bi, "$(P)motor1:STAGE_CONNECTED") {
    field(DESC, "Axis 1 Stage Connected")
    field(DTYP, "asynInt32")
    field(INP,  "@asyn($(PORT) 0)ESP302_STAGE_CONNECTED")
    field(ZNAM, "Disconnected")
    field(ONAM, "Connected")
    field(ZSV,  "MINOR")
    field(OSV,  "NO_ALARM")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}

record(stringin, "$(P)motor1:UNIT_STR") {
    field(DESC, "Axis 1 Controller Unit")
    field(DTYP, "asynOctetRead")
    field(INP,  "@asyn($(PORT) 0)ESP302_UNIT_STR")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}

record(stringin, "$(P)motor2:STAGE_ID") {
    field(DESC, "Axis 2 Stage ID")
    field(DTYP, "asynOctetRead")
    field(INP,  "@asyn($(PORT) 1)ESP302_STAGE_ID")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}

record(bi, "$(P)motor2:STAGE_CONNECTED") {
    field(DESC, "Axis 2 Stage Connected")
    field(DTYP, "asynInt32")
    field(INP,  "@asyn($(PORT) 1)ESP302_STAGE_CONNECTED")
    field(ZNAM, "Disconnected")
    field(ONAM, "Connected")
    field(ZSV,  "NO_ALARM")
    field(OSV,  "NO_ALARM")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}

record(stringin, "$(P)motor2:UNIT_STR") {
    field(DESC, "Axis 2 Controller Unit")
    field(DTYP, "asynOctetRead")
    field(INP,  "@asyn($(PORT) 1)ESP302_UNIT_STR")
    field(SCAN, "I/O Intr")
    field(PINI, "YES")
}
EOF

    cat > "$top/iocBoot/iocnewport_esp32/motor.substitutions" <<'EOF'
# ==============================================================================
# Motor substitutions for Newport ESP302 at 192.168.10.32:5001
#
# Live stages queried from 192.168.10.32:5001:
#   Axis 1 (ADDR 0) -> ILS250PP (SNB170093, Unit=mm, -125..+125 mm, SU=0.0005 mm, VU=50 mm/s)
#   Axis 2 (ADDR 1) -> Spare / NO STAGE (Unit=mm, SU=0.001 mm)
# ==============================================================================

file "$(MOTOR)/db/basic_asyn_motor.db"
{
pattern
{P,               N,  M,           DTYP,         PORT,   ADDR,  DESC,                 EGU,  DIR,  VELO,  VBAS,  ACCL,  BDST,  BVEL,  BACC,  MRES,    PREC,  DHLM,    DLLM,     INIT}
{ALSPSD:ESP32:,   1,  "motor$(N)", "asynMotor",  ESP32,  0,     "Axis 1 (ILS250PP)",  mm,   Pos,  10.0,  0.1,   0.2,   0.0,   1.0,   0.2,   0.0005,  4,     125.0,   -125.0,   ""}
{ALSPSD:ESP32:,   2,  "motor$(N)", "asynMotor",  ESP32,  1,     "Axis 2 (ESP302)",    mm,   Pos,  10.0,  0.1,   0.2,   0.0,   1.0,   0.2,   0.001,   3,     5000.0,  -5000.0,  ""}
}

file "$(TOP)/db/esp302_extra.db"
{
pattern
{P,               PORT}
{ALSPSD:ESP32:,   ESP32}
}
EOF

    cat > "$top/iocBoot/iocnewport_esp32/auto_positions.req" <<'EOF'
file "asyn_motor_positions.req", P=$(P), M=motor1
file "asyn_motor_positions.req", P=$(P), M=motor2
EOF

    cat > "$top/iocBoot/iocnewport_esp32/auto_settings.req" <<'EOF'
file "basic_motor_settings.req", P=$(P), M=motor1
file "basic_motor_settings.req", P=$(P), M=motor2
EOF

    cat > "$top/iocBoot/iocnewport_esp32/st.cmd" <<'EOF'
#!../../bin/linux-x86_64/newport_esp32
# ==============================================================================
# Startup script for Newport ESP302 IOC (192.168.10.32:5001)
# PVs:
#   Motors : ALSPSD:ESP32:motor1  (Axis 1: Newport ILS250PP, mm, -125..+125 mm)
#            ALSPSD:ESP32:motor2  (Axis 2: Spare ESP302 channel, mm)
#   Info   : ALSPSD:ESP32:FIRMWARE, ALSPSD:ESP32:LAST_ERROR,
#            ALSPSD:ESP32:motor1:STAGE_ID, ALSPSD:ESP32:motor1:STAGE_CONNECTED
#   Health : ALSPSD:ESP32:HEARTBEAT, ALSPSD:ESP32:UPTIME, ...
# ==============================================================================

errlogInit(20000)

< envPaths

epicsEnvSet("P",        "ALSPSD:ESP32:")
# Keep IOC_PV <= 21 chars for devIocStats ':ALLOW_POSIX_THREAD_PRIORITY_SCHEDULING'
epicsEnvSet("IOC_PV",   "ALSPSD:ESP32")
epicsEnvSet("PORT",     "ESP32")
epicsEnvSet("IP_PORT",  "ESP32_IP")
epicsEnvSet("ESP_IP",   "192.168.10.32")
epicsEnvSet("ESP_TCP",  "5001")

cd "${TOP}"

dbLoadDatabase("dbd/newport_esp32.dbd")
newport_esp32_registerRecordDeviceDriver(pdbbase)

# TCP socket to Newport ESP302 ASCII command port (5001)
drvAsynIPPortConfigure("$(IP_PORT)", "$(ESP_IP):$(ESP_TCP)", 0, 0, 0)
asynOctetSetInputEos("$(IP_PORT)", 0, "\r\n")
asynOctetSetOutputEos("$(IP_PORT)", 0, "\r\n")

# ESP302CreateController(portName, ipPortName, numAxes, movingPollMs, idlePollMs, enableSetPosition)
ESP302CreateController("$(PORT)", "$(IP_PORT)", 2, 50, 500, 0)

# Match MRES in motor.substitutions (0.0005 mm for ILS250PP on Axis 1, 0.001 mm on Axis 2)
ESP302ConfigureAxis("$(PORT)", 0, 0.0005)
ESP302ConfigureAxis("$(PORT)", 1, 0.001)

cd "${TOP}/iocBoot/${IOC}"
dbLoadTemplate("motor.substitutions")

# IOC health monitoring (devIocStats)
dbLoadRecords("$(DEVIOCSTATS)/db/iocAdminSoft.db", "IOC=$(IOC_PV)")

# Configure Autosave
set_requestfile_path("${TOP}/iocBoot/${IOC}")
set_requestfile_path("$(MOTOR)/db")
set_requestfile_path("$(AUTOSAVE)/db")
set_savefile_path("${TOP}/iocBoot/${IOC}/autosave")

set_pass0_restoreFile("auto_positions.sav")
set_pass0_restoreFile("auto_settings.sav")
set_pass1_restoreFile("auto_settings.sav")

save_restoreSet_status_prefix("$(P)")
dbLoadRecords("$(AUTOSAVE)/db/save_restoreStatus.db", "P=$(P)")

iocInit()

create_monitor_set("auto_positions.req", 5,  "P=$(P)")
create_monitor_set("auto_settings.req",  30, "P=$(P)")

# Disable EPICS motor-record retries (ESP302 internal closed-loop PID handles positioning)
dbpf("$(P)motor1.RTRY", "0")
dbpf("$(P)motor1.TWV",  "0.1")
dbpf("$(P)motor1.VMAX", "50.0")
dbpf("$(P)motor2.RTRY", "0")
dbpf("$(P)motor2.TWV",  "0.1")
EOF

    cat > "$top/iocBoot/iocnewport_esp32/start_ioc.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail

export EPICS_BASE="\${EPICS_BASE:-$EPICS_BASE}"
export EPICS_HOST_ARCH="\$("\${EPICS_BASE}/startup/EpicsHostArch")"
export PATH="\${EPICS_BASE}/bin/\${EPICS_HOST_ARCH}:\${PATH}"
export LD_LIBRARY_PATH="\${EPICS_BASE}/lib/\${EPICS_HOST_ARCH}:\${LD_LIBRARY_PATH:-}"

IOC_BOOT_DIR="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)"

mkdir -p "\${IOC_BOOT_DIR}/autosave"
cd "\${IOC_BOOT_DIR}"

exec ../../bin/"\${EPICS_HOST_ARCH}"/newport_esp32 st.cmd
EOF

    chmod +x "$top/iocBoot/iocnewport_esp32/st.cmd" "$top/iocBoot/iocnewport_esp32/start_ioc.sh"
    build_ioc "newport_esp32"
}

# ==============================================================================
# 7. basler_162 (ALSPSD:BASLER162: — Basler acA5472-5gm @ 192.168.10.162)
#    GitHub Sources: https://github.com/areaDetector/areaDetector.git (R3-14)
#                    + https://github.com/areaDetector/ADGenICam.git
#                    + https://github.com/areaDetector/ADAravis.git
#                    + Aravis 0.8 (https://github.com/AravisProject/aravis)
# ==============================================================================
install_basler_162() {
    echo ""
    echo "==> Installing basler_162 (ALSPSD:BASLER162: @ 192.168.10.162)"
    echo "    Sources: $GITHUB_AREADETECTOR_REPO ($GITHUB_AREADETECTOR_TAG)"
    echo "             $GITHUB_ADGENICAM_REPO + $GITHUB_ADARAVIS_REPO"

    ensure_aravis_and_adgenicam

    scaffold_ioc "basler_162"
    local top="$IOCS_DIR/basler_162"

    cat > "$top/configure/RELEASE" <<EOF
SUPPORT       = $SUPPORT_DIR
AREA_DETECTOR = \$(SUPPORT)/areaDetector-R3-14

-include \$(AREA_DETECTOR)/configure/RELEASE_PRODS.local

ADGENICAM     = \$(AREA_DETECTOR)/ADGenICam
ADARAVIS      = \$(AREA_DETECTOR)/ADAravis

-include \$(TOP)/../RELEASE.local
-include \$(TOP)/../RELEASE.\$(EPICS_HOST_ARCH).local
-include \$(TOP)/configure/RELEASE.local
EOF

    cat > "$top/configure/CONFIG_SITE" <<'EOF'
CHECK_RELEASE = YES

-include $(AREA_DETECTOR)/configure/CONFIG_SITE
-include $(AREA_DETECTOR)/configure/CONFIG_SITE.local

WITH_GRAPHICSMAGICK = NO
WITH_NEXUS          = NO
EOF

    cat > "$top/basler_162App/src/Makefile" <<'EOF'
TOP=../..
include $(TOP)/configure/CONFIG

PROD_NAME = basler_162
PROD_IOC_Linux += $(PROD_NAME)

DBD += $(PROD_NAME).dbd
$(PROD_NAME)_DBD += ADGenICamSupport.dbd
$(PROD_NAME)_DBD += ADAravisSupport.dbd

PROD_SRCS += $(PROD_NAME)_registerRecordDeviceDriver.cpp
PROD_SRCS += basler_162Main.cpp

PROD_LIBS += ADAravis
PROD_LIBS += ADGenICam

ifdef ARAVIS_LIB
  aravis-0.8_DIR = $(ARAVIS_LIB)
  PROD_LIBS     += aravis-0.8
else
  PROD_SYS_LIBS += aravis-0.8
endif

PROD_SYS_LIBS += gio-2.0 gobject-2.0 gthread-2.0 glib-2.0
PROD_SYS_LIBS += usb-1.0

include $(ADCORE)/ADApp/commonDriverMakefile

include $(TOP)/configure/RULES
EOF

    cat > "$top/iocBoot/iocbasler_162/commonPlugins.cmd" <<'EOF'
NDFileTIFFConfigure("FileTIFF1", $(QSIZE), 0, "$(PORT)", 0)
dbLoadRecords("NDFileTIFF.template",  "P=$(PREFIX),R=TIFF1:,PORT=FileTIFF1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")

NDFileHDF5Configure("FileHDF1", $(QSIZE), 0, "$(PORT)", 0)
dbLoadRecords("NDFileHDF5.template",  "P=$(PREFIX),R=HDF1:,PORT=FileHDF1,ADDR=0,TIMEOUT=1,XMLSIZE=2048,NDARRAY_PORT=$(PORT)")

NDFileJPEGConfigure("FileJPEG1", $(QSIZE), 0, "$(PORT)", 0)
dbLoadRecords("NDFileJPEG.template",  "P=$(PREFIX),R=JPEG1:,PORT=FileJPEG1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")

NDROIConfigure("ROI1", $(QSIZE), 0, "$(PORT)", 0, 0, 0, 0, 0, $(MAX_THREADS=5))
dbLoadRecords("NDROI.template",       "P=$(PREFIX),R=ROI1:,PORT=ROI1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")
NDROIConfigure("ROI2", $(QSIZE), 0, "$(PORT)", 0, 0, 0, 0, 0, $(MAX_THREADS=5))
dbLoadRecords("NDROI.template",       "P=$(PREFIX),R=ROI2:,PORT=ROI2,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")
NDROIConfigure("ROI3", $(QSIZE), 0, "$(PORT)", 0, 0, 0, 0, 0, $(MAX_THREADS=5))
dbLoadRecords("NDROI.template",       "P=$(PREFIX),R=ROI3:,PORT=ROI3,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")
NDROIConfigure("ROI4", $(QSIZE), 0, "$(PORT)", 0, 0, 0, 0, 0, $(MAX_THREADS=5))
dbLoadRecords("NDROI.template",       "P=$(PREFIX),R=ROI4:,PORT=ROI4,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")

NDStatsConfigure("STATS1", $(QSIZE), 0, "$(PORT)", 0, 0, 0, 0, 0, $(MAX_THREADS=5))
dbLoadRecords("NDStats.template",     "P=$(PREFIX),R=Stats1:,PORT=STATS1,ADDR=0,TIMEOUT=1,HIST_SIZE=256,XSIZE=$(XSIZE),YSIZE=$(YSIZE),NCHANS=$(NCHANS),NDARRAY_PORT=$(PORT)")
NDTimeSeriesConfigure("STATS1_TS", $(QSIZE), 0, "STATS1", 1, 23)
dbLoadRecords("$(ADCORE)/db/NDTimeSeries.template", "P=$(PREFIX),R=Stats1:TS:,PORT=STATS1_TS,ADDR=0,TIMEOUT=1,NDARRAY_PORT=STATS1,NDARRAY_ADDR=1,NCHANS=$(NCHANS),ENABLED=1")

NDProcessConfigure("PROC1", $(QSIZE), 0, "$(PORT)", 0, 0, 0)
dbLoadRecords("NDProcess.template",      "P=$(PREFIX),R=Proc1:,PORT=PROC1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")

NDTransformConfigure("TRANS1", $(QSIZE), 0, "$(PORT)", 0, 0, 0, 0, 0, $(MAX_THREADS=5))
dbLoadRecords("NDTransform.template",    "P=$(PREFIX),R=Trans1:,PORT=TRANS1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")

NDColorConvertConfigure("CC1", $(QSIZE), 0, "$(PORT)", 0, 0, 0, 0, 0, $(MAX_THREADS=5))
dbLoadRecords("NDColorConvert.template", "P=$(PREFIX),R=CC1:,PORT=CC1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")

NDCodecConfigure("CODEC1", $(QSIZE), 0, "$(PORT)", 0, 0, 0, 0, 0, 5)
dbLoadRecords("NDCodec.template",        "P=$(PREFIX),R=Codec1:,PORT=CODEC1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")

NDPvaConfigure("PVA1", $(QSIZE), 0, "$(PORT)", 0, $(PREFIX)Pva1:Image, 0, 0, 0)
dbLoadRecords("NDPva.template",          "P=$(PREFIX),R=Pva1:,PORT=PVA1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT)")
startPVAServer

dbLoadRecords("$(DEVIOCSTATS)/db/iocAdminSoft.db", "IOC=$(IOC_PV)")

set_requestfile_path("./")
set_requestfile_path("$(ADCORE)/db")
set_requestfile_path("$(ADCORE)/iocBoot")
set_requestfile_path("$(ADGENICAM)/GenICamApp/Db")
set_requestfile_path("$(ADARAVIS)/aravisApp/Db")
set_requestfile_path("$(CALC)/db")
set_requestfile_path("$(SSCAN)/db")
set_requestfile_path("$(AUTOSAVE)/db")
set_savefile_path("./autosave")
set_pass0_restoreFile("auto_settings.sav")
set_pass1_restoreFile("auto_settings.sav")
save_restoreSet_status_prefix("$(PREFIX)")
dbLoadRecords("$(AUTOSAVE)/db/save_restoreStatus.db", "P=$(PREFIX)")

callbackSetQueueSize(5000)
EOF

    cat > "$top/iocBoot/iocbasler_162/auto_settings.req" <<'EOF'
file "NDStdArrays_settings.req",    P=$(P), R=image1:
file "NDFileTIFF_settings.req",     P=$(P), R=TIFF1:
file "NDFileHDF5_settings.req",     P=$(P), R=HDF1:
file "NDFileJPEG_settings.req",     P=$(P), R=JPEG1:
file "NDROI_settings.req",          P=$(P), R=ROI1:
file "NDROI_settings.req",          P=$(P), R=ROI2:
file "NDROI_settings.req",          P=$(P), R=ROI3:
file "NDROI_settings.req",          P=$(P), R=ROI4:
file "NDStats_settings.req",        P=$(P), R=Stats1:
file "NDProcess_settings.req",      P=$(P), R=Proc1:
file "NDTransform_settings.req",    P=$(P), R=Trans1:
file "NDColorConvert_settings.req", P=$(P), R=CC1:
file "NDPva_settings.req",          P=$(P), R=Pva1:
EOF

    cat > "$top/iocBoot/iocbasler_162/st.cmd" <<'EOF'
#!../../bin/linux-x86_64/basler_162
# ==============================================================================
# Startup script for Basler acA5472-5gm ('acA5472-5gm-162') IOC @ 192.168.10.162
#   Model  : Basler acA5472-5gm (20 MP Monochrome, up to 5484 x 3660)
#   SN     : 24462081 (Aravis ID: Basler-acA5472-5gm-24462081)
#   Prefix : ALSPSD:BASLER162:
# ==============================================================================
< envPaths
errlogInit(20000)

epicsEnvSet("PREFIX",          "ALSPSD:BASLER162:")
# Keep IOC_PV <= 21 chars for devIocStats ':ALLOW_POSIX_THREAD_PRIORITY_SCHEDULING'
epicsEnvSet("IOC_PV",          "ALSPSD:BASLER162")
epicsEnvSet("PORT",            "BASLER162")
epicsEnvSet("CAMERA_NAME",     "$(CAMERA_NAME=Basler-acA5472-5gm-24462081)")
epicsEnvSet("XSIZE",           "5484")
epicsEnvSet("YSIZE",           "3660")
# 5484 * 3660 = 20071440 elements (~40.14 MB for 16-bit Mono12/Int16)
epicsEnvSet("NELEMENTS",       "20071440")
epicsEnvSet("QSIZE",           "50")
epicsEnvSet("NCHANS",          "2048")
epicsEnvSet("CBUFFS",          "50")
epicsEnvSet("ENABLE_CACHING",  "1")
epicsEnvSet("GENICAM_DB_FILE", "$(ADGENICAM)/db/Basler-acA5472-5gm.template")
epicsEnvSet("EPICS_DB_INCLUDE_PATH", "$(ADCORE)/db:$(ADGENICAM)/db:$(ADARAVIS)/db")
# Allow full 20 MP 16-bit arrays (~40.14 MB) over EPICS Channel Access (50 MB limit)
epicsEnvSet("EPICS_CA_MAX_ARRAY_BYTES", "50000000")

cd "${TOP}"

dbLoadDatabase("dbd/basler_162.dbd")
basler_162_registerRecordDeviceDriver(pdbbase)

aravisConfig("$(PORT)", "$(CAMERA_NAME)", $(ENABLE_CACHING), 0, 0, 0)
asynSetTraceIOMask("$(PORT)", 0, 2)

dbLoadRecords("$(ADARAVIS)/db/aravisCamera.template", "P=$(PREFIX),R=cam1:,PORT=$(PORT)")
dbLoadRecords("$(GENICAM_DB_FILE)", "P=$(PREFIX),R=cam1:,PORT=$(PORT)")

NDStdArraysConfigure("Image1", 10, 0, "$(PORT)", 0, 0)
dbLoadRecords("$(ADCORE)/db/NDStdArrays.template", "P=$(PREFIX),R=image1:,PORT=Image1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=$(PORT),TYPE=Int16,FTVL=SHORT,NELEMENTS=$(NELEMENTS)")

cd "${TOP}/iocBoot/${IOC}"
< commonPlugins.cmd

iocInit()

dbpf "$(PREFIX)cam1:ArrayCallbacks" "Enable"
dbpf "$(PREFIX)image1:EnableCallbacks" "Enable"
dbpf "$(PREFIX)Stats1:EnableCallbacks" "Enable"
dbpf "$(PREFIX)Stats1:ComputeStatistics" "Yes"
dbpf "$(PREFIX)Pva1:EnableCallbacks" "Enable"

create_monitor_set("auto_settings.req", 30, "P=$(PREFIX)")
EOF

    cat > "$top/iocBoot/iocbasler_162/start_ioc.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail

export EPICS_BASE="\${EPICS_BASE:-$EPICS_BASE}"
export EPICS_HOST_ARCH="\$("\${EPICS_BASE}/startup/EpicsHostArch")"
export PATH="$SUPPORT_DIR/aravis-sysroot/usr/bin:\${EPICS_BASE}/bin/\${EPICS_HOST_ARCH}:\${PATH}"
export LD_LIBRARY_PATH="$SUPPORT_DIR/aravis-sysroot/usr/lib/x86_64-linux-gnu:\${EPICS_BASE}/lib/\${EPICS_HOST_ARCH}:\${LD_LIBRARY_PATH:-}"
export EPICS_CA_MAX_ARRAY_BYTES="\${EPICS_CA_MAX_ARRAY_BYTES:-50000000}"

IOC_BOOT_DIR="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)"

mkdir -p "\${IOC_BOOT_DIR}/autosave"
cd "\${IOC_BOOT_DIR}"

exec ../../bin/"\${EPICS_HOST_ARCH}"/basler_162 st.cmd
EOF

    chmod +x "$top/iocBoot/iocbasler_162/st.cmd" "$top/iocBoot/iocbasler_162/start_ioc.sh"
    build_ioc "basler_162"
    if [[ "$DOWNLOAD_ONLY" -eq 0 && -x "$SCRIPT_DIR/discover_and_build_basler_iocs.sh" ]]; then
        # Auto-discover and build IOCs for any other Basler GigE cameras connected on Ethernet
        "$SCRIPT_DIR/discover_and_build_basler_iocs.sh"
    fi
}

# ==============================================================================
# 8. thorlabs_kbd28253462 (ALSPSD:KBD28253462: — Thorlabs KBD101 @ USB S/N 28253462)
#    GitHub Source: https://github.com/infn-epics/thorlabs-apt-motor.git
# ==============================================================================
install_thorlabs_kbd28253462() {
    echo ""
    echo "==> Installing thorlabs_kbd28253462 (ALSPSD:KBD28253462: @ USB S/N 28253462)"
    echo "    Source: $GITHUB_THORLABS_APT_REPO"

    local apt_sup="$SUPPORT_DIR/thorlabs-apt-motor"
    if [[ ! -d "$apt_sup" ]]; then
        git clone --depth 1 "$GITHUB_THORLABS_APT_REPO" "$apt_sup"
    fi
    local apt_patch="$SCRIPT_DIR/patches/thorlabs-apt-motor-kbd101.patch"
    if [[ -f "$apt_patch" ]] && ! grep -q "KBD_TIMEBASE" "$apt_sup/thorlabsSup/src/drvAptDC.cpp" 2>/dev/null; then
        echo "    Applying KBD101 brushless timebase & stage EEPROM patch..."
        git -C "$apt_sup" apply "$apt_patch"
    fi
    cat > "$apt_sup/configure/RELEASE.local" <<EOF
SUPPORT    = $SUPPORT_DIR
ASYN       = \$(SUPPORT)/asyn-R4-46
MOTOR      = \$(SUPPORT)/motor-R7-4
EPICS_BASE = $EPICS_BASE
EOF
    if [[ "$DOWNLOAD_ONLY" -eq 0 ]]; then
        make -C "$apt_sup" -j"$JOBS"
    fi

    "$SCRIPT_DIR/create_thorlabs_kbd_ioc.sh" --serial 28253462 --mres 0.0005 --egu mm --desc "DDS100 (S/N 194455)" --no-register
    # Auto-discover and build IOCs for any other connected Thorlabs APT USB controllers (KIM001, TDC001, KDC101, etc.)
    "$SCRIPT_DIR/discover_and_build_thorlabs_iocs.sh"
}

# ==============================================================================
# 9. attocube_ids77 (ALSPSD:IDS77: — Attocube IDS3010 @ 192.168.10.77)
#    GitHub Source: https://github.com/dream-beam/attocube-ids-epics-ioc.git
# ==============================================================================
install_attocube_ids77() {
    echo ""
    echo "==> Installing attocube_ids77 (ALSPSD:IDS77: @ 192.168.10.77)"
    echo "    Source: $GITHUB_ATTOCUBE_IDS_REPO"

    local dst="$IOCS_DIR/attocube_ids77"
    if [[ ! -d "$dst/.git" ]]; then
        if [[ -d "$HOME/python/attocube-ids-epics-ioc/.git" ]]; then
            rm -rf "$dst"
            git clone "$HOME/python/attocube-ids-epics-ioc" "$dst"
            git -C "$dst" remote set-url origin "$GITHUB_ATTOCUBE_IDS_REPO" || true
        else
            rm -rf "$dst"
            git clone --depth 1 "$GITHUB_ATTOCUBE_IDS_REPO" "$dst"
        fi
    fi
    if [[ "$DOWNLOAD_ONLY" -eq 0 ]]; then
        "$dst/install.sh" --epics-base "$EPICS_BASE" --support-dir "$SUPPORT_DIR" \
            --prefix "ALSPSD:IDS77:" --ip "192.168.10.77" --jobs "$JOBS"
    fi
    if [[ -d "$dst/iocBoot/iocattocube_ids" && ! -e "$dst/iocBoot/iocattocube_ids77" ]]; then
        ln -s iocattocube_ids "$dst/iocBoot/iocattocube_ids77"
    fi
}

# ==============================================================================
# Run Selected IOC Installations
# ==============================================================================
INSTALLED_COUNT=0
for ioc in "${ALL_IOCS[@]}"; do
    if should_install_ioc "$ioc"; then
        "install_${ioc}"
        INSTALLED_COUNT=$((INSTALLED_COUNT + 1))
    fi
done

if [[ "$INSTALLED_COUNT" -eq 0 ]]; then
    echo "ERROR: No matching IOC found for --only '$ONLY_IOCS' (available: ${ALL_IOCS[*]})" >&2
    exit 1
fi

echo ""
echo "==> Successfully processed $INSTALLED_COUNT IOC(s) in $IOCS_DIR!"
echo "    Use $SCRIPT_DIR/start_all_iocs.sh to start/manage them in the background."
