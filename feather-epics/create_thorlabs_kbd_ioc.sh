#!/usr/bin/env bash
# ==============================================================================
# create_thorlabs_kbd_ioc.sh — Generate & build a dedicated per-serial KBD101 IOC
#
# Creates /home/psduser/epics/iocs/thorlabs_kbd<SERIAL> with unique PV prefix
# ALSPSD:KBD<SERIAL>:motor1 bound to:
#   /dev/serial/by-id/usb-Thorlabs_Brushless_Motor_Controller_<SERIAL>-if00-port0
# so multiple computers on the same subnet never have EPICS PV name clashes.
#
# Usage:
#   ./create_thorlabs_kbd_ioc.sh --serial 28253462 [--mres 0.0005] [--egu mm] [--desc "DDS100"]
# ==============================================================================

set -euo pipefail

EPICS_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EPICS_BASE="${EPICS_BASE:-${EPICS_ROOT}/base}"
SUPPORT_DIR="${SUPPORT_DIR:-${EPICS_ROOT}/support}"
IOCS_DIR="${IOCS_DIR:-${EPICS_ROOT}/iocs}"
EPICS_HOST_ARCH="$("${EPICS_BASE}/startup/EpicsHostArch")"

SERIAL=""
MRES="0.0005"
EGU="mm"
STAGE_DESC="Thorlabs KBD101"
REGISTER=1

while [[ $# -gt 0 ]]; do
    case "$1" in
        --serial|-s) SERIAL="$2"; shift 2 ;;
        --mres)      MRES="$2"; shift 2 ;;
        --egu)       EGU="$2"; shift 2 ;;
        --desc)      STAGE_DESC="$2"; shift 2 ;;
        --no-register) REGISTER=0; shift ;;
        *)
            if [[ -z "$SERIAL" && "$1" =~ ^[0-9]{8}$ ]]; then
                SERIAL="$1"; shift
            else
                echo "Usage: $0 --serial <8-digit-SN> [--mres 0.0005] [--egu mm] [--desc 'Stage']" >&2
                exit 1
            fi ;;
    esac
done

if [[ -z "$SERIAL" ]]; then
    echo "ERROR: --serial <8-digit-SN> is required (e.g. 28253462)" >&2
    exit 1
fi

IOC_NAME="thorlabs_kbd${SERIAL}"
PV_PREFIX="ALSPSD:KBD${SERIAL}:"
IOC_PV="ALSPSD:KBD${SERIAL}"
IOC_PV="${IOC_PV:0:20}"
ASYN_PORT="KBD_${SERIAL}"
BY_ID_PATH="/dev/serial/by-id/usb-Thorlabs_Brushless_Motor_Controller_${SERIAL}-if00-port0"
TOP_DIR="${IOCS_DIR}/${IOC_NAME}"

mkdir -p "$TOP_DIR"
if [[ ! -f "${TOP_DIR}/Makefile" ]]; then
    (
        cd "$TOP_DIR"
        "${EPICS_BASE}/bin/${EPICS_HOST_ARCH}/makeBaseApp.pl" -t ioc "$IOC_NAME"
        echo "" | "${EPICS_BASE}/bin/${EPICS_HOST_ARCH}/makeBaseApp.pl" -i -t ioc -p "$IOC_NAME" "$IOC_NAME"
    )
fi

cat > "${TOP_DIR}/configure/RELEASE" <<EOF
SUPPORT      = ${SUPPORT_DIR}

ASYN         = \$(SUPPORT)/asyn-R4-46
AUTOSAVE     = \$(SUPPORT)/autosave-R6-0
BUSY         = \$(SUPPORT)/busy-R1-7-5
CALC         = \$(SUPPORT)/calc-R3-8
DEVIOCSTATS  = \$(SUPPORT)/iocStats-4-0-1
MOTOR        = \$(SUPPORT)/motor-R7-4
SNCSEQ       = \$(SUPPORT)/sequencer-R2-2-10
SSCAN        = \$(SUPPORT)/sscan-R2-13
THORLABS_APT = \$(SUPPORT)/thorlabs-apt-motor

EPICS_BASE   = ${EPICS_BASE}

-include \$(TOP)/../RELEASE.local
-include \$(TOP)/../RELEASE.\$(EPICS_HOST_ARCH).local
-include \$(TOP)/configure/RELEASE.local
EOF

cat > "${TOP_DIR}/${IOC_NAME}App/src/Makefile" <<EOF
TOP=../..

include \$(TOP)/configure/CONFIG
#----------------------------------------
PROD_IOC = ${IOC_NAME}
DBD += ${IOC_NAME}.dbd

${IOC_NAME}_DBD += base.dbd
${IOC_NAME}_DBD += qsrv.dbd
${IOC_NAME}_DBD += PVAServerRegister.dbd
${IOC_NAME}_DBD += asyn.dbd
${IOC_NAME}_DBD += drvAsynSerialPort.dbd
${IOC_NAME}_DBD += drvAsynIPPort.dbd
${IOC_NAME}_DBD += motorSupport.dbd
${IOC_NAME}_DBD += devThorLabsApt.dbd
${IOC_NAME}_DBD += asSupport.dbd
${IOC_NAME}_DBD += devIocStats.dbd
${IOC_NAME}_DBD += calcSupport.dbd
${IOC_NAME}_DBD += busySupport.dbd

${IOC_NAME}_SRCS += ${IOC_NAME}_registerRecordDeviceDriver.cpp
${IOC_NAME}_SRCS_DEFAULT += ${IOC_NAME}Main.cpp
${IOC_NAME}_SRCS_vxWorks += -nil-

${IOC_NAME}_LIBS += thorlabsSupport
${IOC_NAME}_LIBS += motor
${IOC_NAME}_LIBS += asyn
${IOC_NAME}_LIBS += autosave
${IOC_NAME}_LIBS += devIocStats
${IOC_NAME}_LIBS += calc
${IOC_NAME}_LIBS += busy
${IOC_NAME}_LIBS += sscan
${IOC_NAME}_LIBS += seq pv
${IOC_NAME}_LIBS += qsrv
${IOC_NAME}_LIBS += \$(EPICS_BASE_PVA_CORE_LIBS)
${IOC_NAME}_LIBS += \$(EPICS_BASE_IOC_LIBS)

include \$(TOP)/configure/RULES
EOF

BOOT_DIR="${TOP_DIR}/iocBoot/ioc${IOC_NAME}"

cat > "${BOOT_DIR}/motor.substitutions" <<EOF
# ==============================================================================
# Motor substitutions for Thorlabs KBD101 (USB S/N ${SERIAL})
#
# Common KBD101 stage resolutions (MRES = 1 / CountsPerUnit):
#   - DDSM50 / DDSM100 : 2,000 counts/mm    -> MRES = 0.0005   (EGU = mm)
#   - DDS220 / DDS300  : 20,000 counts/mm   -> MRES = 0.00005  (EGU = mm)
#   - MLS203           : 20,000 counts/mm   -> MRES = 0.00005  (EGU = mm)
#   - DDR25            : 4,000 counts/deg   -> MRES = 0.00025  (EGU = deg)
#   - DDR05            : 5,555.5556 cnt/deg -> MRES = 0.00018  (EGU = deg)
#   - DDR100           : 9,102.2222 cnt/deg -> MRES = 0.00010986328125 (EGU = deg)
# ==============================================================================

file "\$(MOTOR)/db/basic_asyn_motor.db"
{
pattern
{P,               N,  M,           DTYP,         PORT,          ADDR,  DESC,             EGU,    DIR,  VELO,  VBAS,  ACCL,  BDST,  BVEL,  BACC,  MRES,    PREC,  DHLM,   DLLM,    INIT}
{${PV_PREFIX},    1,  "motor\$(N)", "asynMotor",  ${ASYN_PORT},  0,     "${STAGE_DESC}",  ${EGU}, Pos,  5.0,   0.1,   0.5,   0.0,   1.0,   0.5,   ${MRES}, 4,     105.0,  -105.0,  ""}
}
EOF

cat > "${BOOT_DIR}/auto_positions.req" <<'EOF'
file "asyn_motor_positions.req", P=$(P), M=motor1
EOF

cat > "${BOOT_DIR}/auto_settings.req" <<'EOF'
file "basic_motor_settings.req", P=$(P), M=motor1
EOF

cat > "${BOOT_DIR}/st.cmd" <<EOF
#!../../bin/${EPICS_HOST_ARCH}/${IOC_NAME}
# ==============================================================================
# Startup script for Thorlabs KBD101 Brushless DC Controller (USB S/N ${SERIAL})
# PVs:
#   Motor  : ${PV_PREFIX}motor1
#   Util   : ${PV_PREFIX}allstop, ${PV_PREFIX}alldone
#   Health : ${IOC_PV}:HEARTBEAT, ${IOC_PV}:UPTIME, ...
# ==============================================================================

errlogInit(20000)

< envPaths

epicsEnvSet("P",       "${PV_PREFIX}")
epicsEnvSet("IOC_PV",  "${IOC_PV}")
epicsEnvSet("PORT",    "${ASYN_PORT}")
epicsEnvSet("KBD_DEV", "\$(KBD_DEV=${BY_ID_PATH})")

cd "\${TOP}"

dbLoadDatabase("dbd/${IOC_NAME}.dbd")
${IOC_NAME}_registerRecordDeviceDriver(pdbbase)

# AptControllerConfig(portName, devicePath, motorType, numAxes, movingPollSec, idlePollSec)
# "kbd" selects APT_DC_MOTOR with Brushless DC timebase (T = 102.4 us)
AptControllerConfig("\$(PORT)", "\$(KBD_DEV)", "kbd", 1, 0.1, 0.5)

cd "\${TOP}/iocBoot/\${IOC}"
dbLoadTemplate("motor.substitutions")
dbLoadRecords("\$(MOTOR)/db/motorUtil.db", "P=\$(P)")

dbLoadRecords("\$(DEVIOCSTATS)/db/iocAdminSoft.db", "IOC=\$(IOC_PV)")

set_requestfile_path("\${TOP}/iocBoot/\${IOC}")
set_requestfile_path("\$(MOTOR)/db")
set_requestfile_path("\$(AUTOSAVE)/db")
set_savefile_path("\${TOP}/iocBoot/\${IOC}/autosave")

set_pass0_restoreFile("auto_positions.sav")
set_pass0_restoreFile("auto_settings.sav")
set_pass1_restoreFile("auto_settings.sav")

save_restoreSet_status_prefix("\$(P)")
dbLoadRecords("\$(AUTOSAVE)/db/save_restoreStatus.db", "P=\$(P)")

iocInit()

motorUtilInit("\$(P)")

create_monitor_set("auto_positions.req", 5,  "P=\$(P)")
create_monitor_set("auto_settings.req",  30, "P=\$(P)")

dbpf("\$(P)motor1.RTRY", "0")
dbpf("\$(P)motor1.TWV",  "0.5")
EOF

cat > "${BOOT_DIR}/start_ioc.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail

export EPICS_BASE="\${EPICS_BASE:-${EPICS_BASE}}"
export EPICS_HOST_ARCH="\$("\${EPICS_BASE}/startup/EpicsHostArch")"
export PATH="\${EPICS_BASE}/bin/\${EPICS_HOST_ARCH}:\${PATH}"
export LD_LIBRARY_PATH="${SUPPORT_DIR}/thorlabs-apt-motor/lib/\${EPICS_HOST_ARCH}:\${EPICS_BASE}/lib/\${EPICS_HOST_ARCH}:\${LD_LIBRARY_PATH:-}"

if [[ -z "\${KBD_DEV:-}" ]]; then
    if [[ -e "${BY_ID_PATH}" ]]; then
        export KBD_DEV="${BY_ID_PATH}"
    elif [[ -e "/dev/thorlabs_apt_${SERIAL}" ]]; then
        export KBD_DEV="/dev/thorlabs_apt_${SERIAL}"
    else
        export KBD_DEV="${BY_ID_PATH}"
    fi
fi

IOC_BOOT_DIR="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "\${IOC_BOOT_DIR}/autosave"
cd "\${IOC_BOOT_DIR}"

exec ../../bin/"\${EPICS_HOST_ARCH}"/${IOC_NAME} st.cmd
EOF

chmod +x "${BOOT_DIR}/st.cmd" "${BOOT_DIR}/start_ioc.sh"
make -C "$TOP_DIR" -j"$(nproc)"

if [[ "$REGISTER" -eq 1 && -f "${EPICS_ROOT}/start_all_iocs.sh" ]]; then
    if ! grep -q "^[[:space:]]*\"${IOC_NAME}|" "${EPICS_ROOT}/start_all_iocs.sh"; then
        sed -i "/thorlabs_kbd28253462|/a\\    \"${IOC_NAME}|\${IOCS_DIR}/${IOC_NAME}/iocBoot/ioc${IOC_NAME}/start_ioc.sh|${PV_PREFIX}motor1.RBV|Thorlabs KBD101 (USB S/N ${SERIAL})\"" "${EPICS_ROOT}/start_all_iocs.sh"
        echo "==> Registered ${IOC_NAME} in ${EPICS_ROOT}/start_all_iocs.sh"
    fi
fi

echo "==> Built ${IOC_NAME} (${PV_PREFIX}motor1 -> ${BY_ID_PATH})"
