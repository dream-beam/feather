#!/usr/bin/env bash
# ==============================================================================
# discover_and_build_thorlabs_iocs.sh
#
# Auto-discovers all Thorlabs APT controllers connected over USB (via FTDI
# /dev/serial/by-id/usb-Thorlabs_*), identifies their exact model & stage
# (via APT HW_REQ_INFO 0x0005 when idle, or USB serial prefix if an IOC already
# holds the port open), generates dedicated per-serial EPICS IOCs:
#
#   - KBD101 (28xxxxxx) -> thorlabs_kbd<SN>  | ALSPSD:KBD<SN>:motor1
#   - KDC101 (27xxxxxx) -> thorlabs_kdc<SN>  | ALSPSD:KDC<SN>:motor1
#   - TDC001 (83xxxxxx) -> thorlabs_tdc<SN>  | ALSPSD:TDC<SN>:motor1
#   - KIM001 (74xxxxxx) -> thorlabs_kim<SN>  | ALSPSD:KIM<SN>:motor1
#   - KIM101 (97xxxxxx) -> thorlabs_kim<SN>  | ALSPSD:KIM<SN>:motor1..motor4
#   - TIM101 (65/73xxx) -> thorlabs_tim<SN>  | ALSPSD:TIM<SN>:motor1..motor4
#   - KST101 (26xxxxxx) -> thorlabs_kst<SN>  | ALSPSD:KST<SN>:motor1
#   - TST001 (80xxxxxx) -> thorlabs_tst<SN>  | ALSPSD:TST<SN>:motor1
#   - KPZ101 (29xxxxxx) -> thorlabs_kpz<SN>  | ALSPSD:KPZ<SN>:motor1
#   - TPZ001 (81xxxxxx) -> thorlabs_tpz<SN>  | ALSPSD:TPZ<SN>:motor1
#
# Usage:
#   ./discover_and_build_thorlabs_iocs.sh --scan          # Scan & list USB devices only
#   ./discover_and_build_thorlabs_iocs.sh                 # Build IOCs for any new USB units
#   ./discover_and_build_thorlabs_iocs.sh --start         # Build new IOCs & start them
#   ./discover_and_build_thorlabs_iocs.sh --rebuild       # Rebuild even if IOC folder exists
#   ./discover_and_build_thorlabs_iocs.sh --serial <SN> --model <MODEL>  # Pre-build offline
# ==============================================================================

set -euo pipefail

EPICS_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EPICS_BASE="${EPICS_BASE:-${EPICS_ROOT}/base}"
SUPPORT_DIR="${SUPPORT_DIR:-${EPICS_ROOT}/support}"
IOCS_DIR="${IOCS_DIR:-${EPICS_ROOT}/iocs}"
EPICS_HOST_ARCH="$("${EPICS_BASE}/startup/EpicsHostArch")"

SCAN_ONLY=0
AUTO_START=0
FORCE_REBUILD=0
MANUAL_SERIAL=""
MANUAL_MODEL=""
OVERRIDE_MRES=""
OVERRIDE_EGU=""
OVERRIDE_DESC=""
NO_REGISTER=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --scan|--list|-l) SCAN_ONLY=1; shift ;;
        --start)          AUTO_START=1; shift ;;
        --rebuild|--force) FORCE_REBUILD=1; shift ;;
        --serial|-s)      MANUAL_SERIAL="$2"; shift 2 ;;
        --model|-m)       MANUAL_MODEL="$2"; shift 2 ;;
        --mres)           OVERRIDE_MRES="$2"; shift 2 ;;
        --egu)            OVERRIDE_EGU="$2"; shift 2 ;;
        --desc)           OVERRIDE_DESC="$2"; shift 2 ;;
        --no-register)    NO_REGISTER=1; shift ;;
        -h|--help)
            sed -n '2,28p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *)
            echo "ERROR: Unknown argument: $1 (try --help)" >&2
            exit 1 ;;
    esac
done

# ------------------------------------------------------------------------------
# Helper: Probe USB Thorlabs devices safely in Python (skips open serial ports!)
# Output lines: SERIAL|BY_ID_PATH|TTY_DEV|PORT_BUSY|MODEL|FW|NUM_AXES|STAGE_PART|COUNTS_PER_UNIT
# ------------------------------------------------------------------------------
discover_usb_thorlabs() {
    python3 - <<'PY'
import fcntl, glob, os, re, select, struct, termios, time

PREFIX_MODEL_MAP = {
    "26": ("KST101", 1),
    "27": ("KDC101", 1),
    "28": ("KBD101", 1),
    "29": ("KPZ101", 1),
    "65": ("TIM101", 4),
    "70": ("BSC103", 3),
    "73": ("BBD103", 3),
    "74": ("KIM001", 1),
    "80": ("TST001", 1),
    "81": ("TPZ001", 1),
    "83": ("TDC001", 1),
    "94": ("BBD203", 3),
    "97": ("KIM101", 4),
}

def is_tty_open(real_tty: str) -> bool:
    for fd_link in glob.glob("/proc/[0-9]*/fd/*"):
        try:
            if os.readlink(fd_link) == real_tty:
                return True
        except OSError:
            pass
    return False

def probe_apt_serial(dev_path: str):
    fd = -1
    try:
        fd = os.open(dev_path, os.O_RDWR | os.O_NOCTTY | os.O_NDELAY)
        fl = fcntl.fcntl(fd, fcntl.F_GETFL)
        fcntl.fcntl(fd, fcntl.F_SETFL, fl & ~os.O_NDELAY)
        attrs = termios.tcgetattr(fd)
        attrs[0] = attrs[1] = attrs[3] = 0
        attrs[2] = termios.CS8 | termios.CREAD | termios.CLOCAL | termios.CRTSCTS
        attrs[4] = attrs[5] = termios.B115200
        attrs[6][termios.VMIN], attrs[6][termios.VTIME] = 1, 0
        termios.tcsetattr(fd, termios.TCSANOW, attrs)
        time.sleep(0.04)
        termios.tcflush(fd, termios.TCIOFLUSH)

        def recv_msg(timeout=0.5):
            r, _, _ = select.select([fd], [], [], timeout)
            if not r:
                return None, b""
            hdr = b""
            while len(hdr) < 6:
                chunk = os.read(fd, 6 - len(hdr))
                if not chunk:
                    return None, b""
                hdr += chunk
            mid = struct.unpack_from("<H", hdr, 0)[0]
            if hdr[4] & 0x80:
                plen = struct.unpack_from("<H", hdr, 2)[0]
                if plen > 512:
                    return None, b""
                payload = b""
                while len(payload) < plen:
                    chunk = os.read(fd, plen - len(payload))
                    if not chunk:
                        break
                    payload += chunk
                return mid, payload
            return mid, hdr[2:4]

        # Drain any pending frames
        while recv_msg(0.05)[0] is not None:
            pass

        # Send MGMSG_HW_REQ_INFO (0x0005)
        os.write(fd, struct.pack("<HBBBB", 0x0005, 0, 0, 0x50, 0x01))
        model, fw_str, hw_nchan = "", "", 1
        for _ in range(5):
            mid, data = recv_msg(0.6)
            if mid is None:
                break
            if mid == 0x0006 and len(data) >= 84:
                sn, mraw, htype, fw_min, fw_int, fw_maj, _, hw_ver, mod_st, nchan = struct.unpack_from("<I8sHBBBB60xHHH", data)
                model = mraw.decode(errors="replace").strip("\x00 ").upper()
                fw_str = f"{fw_maj}.{fw_int}.{fw_min}"
                hw_nchan = nchan
                break

        # If Brushless DC (KBD/BBD/TBD), also query MGMSG_MOT_REQ_STAGEAXISPARAMS (0x04F1)
        stage_part, counts_per_unit = "", 0
        if model.startswith(("KBD", "BBD", "TBD")):
            os.write(fd, struct.pack("<HBBBB", 0x04F1, 1, 0, 0x50, 0x01))
            for _ in range(4):
                mid, data = recv_msg(0.4)
                if mid is None:
                    break
                if mid == 0x04F2 and len(data) >= 74:
                    raw_part = data[6:22].decode(errors="replace").strip("\x00 ")
                    cnt = struct.unpack_from("<I", data, 26)[0]
                    stage_part = raw_part
                    counts_per_unit = cnt
                    break

        return model, fw_str, hw_nchan, stage_part, counts_per_unit
    except Exception:
        return "", "", 0, "", 0
    finally:
        if fd >= 0:
            try:
                os.close(fd)
            except OSError:
                pass

paths = sorted(glob.glob("/dev/serial/by-id/usb-Thorlabs_*-port0"))
for by_id in paths:
    real_tty = os.path.realpath(by_id)
    m = re.search(r"_([0-9]{8})-if00-port0$", by_id)
    serial = m.group(1) if m else ""
    if not serial:
        continue

    busy = is_tty_open(real_tty)
    fb_model, fb_axes = PREFIX_MODEL_MAP.get(serial[:2], ("APT", 1))
    model, fw, hw_nchan, stage_part, cnt_unit = "", "", 0, "", 0

    if not busy and os.access(real_tty, os.R_OK | os.W_OK):
        model, fw, hw_nchan, stage_part, cnt_unit = probe_apt_serial(real_tty)

    if not model:
        model = fb_model

    # Authoritative physical channel count overrides (KIM001 reports nChannels=4 in FW!)
    if model == "KIM001":
        n_axes = 1
    elif model in ("KIM101", "TIM101"):
        n_axes = 4
    elif model in ("KBD101", "KDC101", "TDC001", "KST101", "TST001", "KPZ101", "TPZ001"):
        n_axes = 1
    else:
        n_axes = hw_nchan if hw_nchan > 0 else fb_axes

    print(f"{serial}|{by_id}|{real_tty}|{'BUSY' if busy else 'IDLE'}|{model}|{fw or '-'}|{n_axes}|{stage_part}|{cnt_unit}")
PY
}

# ------------------------------------------------------------------------------
# Map MODEL -> (short_tag, pv_tag, apt_driver_type, default_axes, egu, mres, prec, velo, vmax, accl, twv, dhlm, dllm, desc_default)
# ------------------------------------------------------------------------------
get_model_defaults() {
    local model="${1^^}"
    case "$model" in
        KBD101|TBD001|BBD*)
            # Brushless DC (T=102.4us): DDSM50/DDSM100 = 2000 cnt/mm (0.0005), DDS220/300/MLS203 = 20000 cnt/mm (0.00005)
            echo "kbd|KBD|kbd|1|mm|0.0005|4|5.0|50.0|0.5|0.5|105.0|-105.0|Thorlabs ${model}" ;;
        KDC101|KDC001)
            # Brushed DC K-Cube (T=2048/6MHz): Z8xx = 34554.96 cnt/mm (MRES=0.000028939405515), PRM1-Z8 = 1919.64186 cnt/deg
            echo "kdc|KDC|dc|1|mm|0.000028939405515|5|1.5|2.3|0.5|0.5|50.0|-50.0|Thorlabs ${model} DC Servo" ;;
        TDC001)
            # Brushed DC T-Cube (T=2048/6MHz): Z8xx = 34554.96 cnt/mm (MRES=0.000028939405515)
            echo "tdc|TDC|dc|1|mm|0.000028939405515|5|1.5|2.3|0.5|0.5|50.0|-50.0|Thorlabs TDC001 DC Servo" ;;
        KIM001)
            # 1-Channel Piezo Inertial K-Cube (PZMOT_*): integer actuator steps
            echo "kim|KIM|kim|1|steps|1.0|0|500.0|2000.0|0.5|100.0|10000000|-10000000|Thorlabs KIM001 Piezo" ;;
        KIM101)
            # 4-Channel Piezo Inertial K-Cube (PZMOT_*): 4 channels (motor1..motor4)
            echo "kim|KIM|kim|4|steps|1.0|0|500.0|2000.0|0.5|100.0|10000000|-10000000|Thorlabs KIM101 Piezo" ;;
        TIM101)
            echo "tim|TIM|kim|4|steps|1.0|0|500.0|2000.0|0.5|100.0|10000000|-10000000|Thorlabs TIM101 Piezo" ;;
        KST101)
            echo "kst|KST|stepper|1|mm|0.00000049|6|1.5|2.5|0.5|0.5|50.0|-50.0|Thorlabs KST101 Stepper" ;;
        TST001|BSC*)
            echo "tst|TST|stepper|1|mm|0.0000244140625|5|2.0|5.0|0.5|0.5|150.0|-150.0|Thorlabs ${model} Stepper" ;;
        KPZ101|TPZ001)
            echo "kpz|KPZ|piezo|1|pct|0.0030518509476|3|10.0|100.0|0.2|1.0|100.0|0.0|Thorlabs ${model} Piezo" ;;
        *)
            echo "apt|APT|dc|1|mm|0.0005|4|2.0|10.0|0.5|0.5|100.0|-100.0|Thorlabs ${model}" ;;
    esac
}

build_one_thorlabs_ioc() {
    local serial="$1"
    local by_id_path="$2"
    local model="$3"
    local n_axes="$4"
    local stage_part="$5"
    local cnt_unit="$6"

    IFS='|' read -r short_tag pv_tag apt_type def_axes egu mres prec velo vmax accl twv dhlm dllm desc_def <<<"$(get_model_defaults "$model")"

    [[ "$n_axes" -le 0 ]] && n_axes="$def_axes"
    if [[ -n "$cnt_unit" && "$cnt_unit" -gt 0 ]]; then
        mres="$(python3 -c "print(f'{1.0 / $cnt_unit:.12g}')")"
    fi
    [[ -n "$OVERRIDE_MRES" ]] && mres="$OVERRIDE_MRES"
    [[ -n "$OVERRIDE_EGU" ]]  && egu="$OVERRIDE_EGU"

    local stage_desc="$desc_def"
    [[ -n "$stage_part" ]] && stage_desc="${model} ${stage_part}"
    [[ -n "$OVERRIDE_DESC" ]] && stage_desc="$OVERRIDE_DESC"

    local ioc_name="thorlabs_${short_tag}${serial}"
    local pv_prefix="ALSPSD:${pv_tag}${serial}:"
    local ioc_pv="ALSPSD:${pv_tag}${serial}"
    ioc_pv="${ioc_pv:0:20}"
    local asyn_port="${pv_tag}_${serial}"
    local top_dir="${IOCS_DIR}/${ioc_name}"

    if [[ -x "${top_dir}/bin/${EPICS_HOST_ARCH}/${ioc_name}" && "$FORCE_REBUILD" -eq 0 ]]; then
        echo "[SKIP]  ${ioc_name} (${pv_prefix}) is already built at ${top_dir} (pass --rebuild to force)"
        return 0
    fi

    echo ""
    echo "==> Building ${ioc_name} for ${model} (S/N ${serial}, ${n_axes} axis/axes)"
    echo "    PV Prefix : ${pv_prefix}motor1$( [[ "$n_axes" -gt 1 ]] && echo "..motor${n_axes}" || true )"
    echo "    USB Path  : ${by_id_path}"
    echo "    Defaults  : type=${apt_type}, EGU=${egu}, MRES=${mres}, DESC='${stage_desc}'"

    mkdir -p "$top_dir"
    if [[ ! -f "${top_dir}/Makefile" ]]; then
        (
            cd "$top_dir"
            "${EPICS_BASE}/bin/${EPICS_HOST_ARCH}/makeBaseApp.pl" -t ioc "$ioc_name"
            echo "" | "${EPICS_BASE}/bin/${EPICS_HOST_ARCH}/makeBaseApp.pl" -i -t ioc -p "$ioc_name" "$ioc_name"
        )
    fi

    cat > "${top_dir}/configure/RELEASE" <<EOF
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

    cat > "${top_dir}/${ioc_name}App/src/Makefile" <<EOF
TOP=../..

include \$(TOP)/configure/CONFIG
#----------------------------------------
PROD_IOC = ${ioc_name}
DBD += ${ioc_name}.dbd

${ioc_name}_DBD += base.dbd
${ioc_name}_DBD += qsrv.dbd
${ioc_name}_DBD += PVAServerRegister.dbd
${ioc_name}_DBD += asyn.dbd
${ioc_name}_DBD += drvAsynSerialPort.dbd
${ioc_name}_DBD += drvAsynIPPort.dbd
${ioc_name}_DBD += motorSupport.dbd
${ioc_name}_DBD += devThorLabsApt.dbd
${ioc_name}_DBD += asSupport.dbd
${ioc_name}_DBD += devIocStats.dbd
${ioc_name}_DBD += calcSupport.dbd
${ioc_name}_DBD += busySupport.dbd

${ioc_name}_SRCS += ${ioc_name}_registerRecordDeviceDriver.cpp
${ioc_name}_SRCS_DEFAULT += ${ioc_name}Main.cpp
${ioc_name}_SRCS_vxWorks += -nil-

${ioc_name}_LIBS += thorlabsSupport
${ioc_name}_LIBS += motor
${ioc_name}_LIBS += asyn
${ioc_name}_LIBS += autosave
${ioc_name}_LIBS += devIocStats
${ioc_name}_LIBS += calc
${ioc_name}_LIBS += busy
${ioc_name}_LIBS += sscan
${ioc_name}_LIBS += seq pv
${ioc_name}_LIBS += qsrv
${ioc_name}_LIBS += \$(EPICS_BASE_PVA_CORE_LIBS)
${ioc_name}_LIBS += \$(EPICS_BASE_IOC_LIBS)

include \$(TOP)/configure/RULES
EOF

    local boot_dir="${top_dir}/iocBoot/ioc${ioc_name}"

    {
        echo "# =============================================================================="
        echo "# Motor substitutions for Thorlabs ${model} (USB S/N ${serial})"
        echo "# Common stage MRES reference:"
        echo "#   - Z806 / Z812 / Z825B (TDC001 / KDC101) : MRES = 0.000028939405515 (mm)"
        echo "#   - PRM1-Z8 / PRMTZ8    (TDC001 / KDC101) : MRES = 0.0005209305024   (deg)"
        echo "#   - DDSM50 / DDSM100    (KBD101)          : MRES = 0.0005            (mm)"
        echo "#   - DDS220 / MLS203     (KBD101)          : MRES = 0.00005           (mm)"
        echo "#   - PIA / PD1 / PDR1    (KIM001 / KIM101) : MRES = 1.0               (steps)"
        echo "# =============================================================================="
        echo ""
        echo "file \"\$(MOTOR)/db/basic_asyn_motor.db\""
        echo "{"
        echo "pattern"
        echo "{P,                  N,  M,            DTYP,         PORT,          ADDR,  DESC,                 EGU,    DIR,  VELO,    VBAS,  ACCL,    BDST,  BVEL,  BACC,  MRES,    PREC,   DHLM,      DLLM,       INIT}"
        local ax
        for ((ax = 1; ax <= n_axes; ax++)); do
            local addr=$((ax - 1))
            local d_str="${stage_desc}"
            [[ "$n_axes" -gt 1 ]] && d_str="${stage_desc} Ch${ax}"
            echo "{${pv_prefix},  ${ax},  \"motor\$(N)\",  \"asynMotor\",  ${asyn_port},  ${addr},     \"${d_str}\",  ${egu}, Pos,  ${velo}, 0.0,   ${accl}, 0.0,   1.0,   0.5,   ${mres}, ${prec}, ${dhlm}, ${dllm}, \"\"}"
        done
        echo "}"
    } > "${boot_dir}/motor.substitutions"

    : > "${boot_dir}/auto_positions.req"
    : > "${boot_dir}/auto_settings.req"
    for ((ax = 1; ax <= n_axes; ax++)); do
        echo "file \"asyn_motor_positions.req\", P=\$(P), M=motor${ax}" >> "${boot_dir}/auto_positions.req"
        echo "file \"basic_motor_settings.req\", P=\$(P), M=motor${ax}"  >> "${boot_dir}/auto_settings.req"
    done

    {
        cat <<EOF
#!../../bin/${EPICS_HOST_ARCH}/${ioc_name}
# ==============================================================================
# Startup script for Thorlabs ${model} (USB S/N ${serial})
#   Bound USB ID : ${by_id_path}
#   Motor PV(s)  : ${pv_prefix}motor1$( [[ "$n_axes" -gt 1 ]] && echo "..motor${n_axes}" || true )
# ==============================================================================

errlogInit(20000)

< envPaths

epicsEnvSet("P",       "${pv_prefix}")
epicsEnvSet("IOC_PV",  "${ioc_pv}")
epicsEnvSet("PORT",    "${asyn_port}")
epicsEnvSet("APT_DEV", "\$(APT_DEV=${by_id_path})")

cd "\${TOP}"

dbLoadDatabase("dbd/${ioc_name}.dbd")
${ioc_name}_registerRecordDeviceDriver(pdbbase)

# AptControllerConfig(portName, devicePath, motorType, numAxes, movingPollSec, idlePollSec)
AptControllerConfig("\$(PORT)", "\$(APT_DEV)", "${apt_type}", ${n_axes}, 0.1, 0.5)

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
EOF
        for ((ax = 1; ax <= n_axes; ax++)); do
            echo "dbpf(\"\$(P)motor${ax}.RTRY\", \"0\")"
            echo "dbpf(\"\$(P)motor${ax}.TWV\",  \"${twv}\")"
            echo "dbpf(\"\$(P)motor${ax}.VMAX\", \"${vmax}\")"
        done
    } > "${boot_dir}/st.cmd"

    cat > "${boot_dir}/start_ioc.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail

export EPICS_BASE="\${EPICS_BASE:-${EPICS_BASE}}"
export EPICS_HOST_ARCH="\$("\${EPICS_BASE}/startup/EpicsHostArch")"
export PATH="\${EPICS_BASE}/bin/\${EPICS_HOST_ARCH}:\${PATH}"
export LD_LIBRARY_PATH="${SUPPORT_DIR}/thorlabs-apt-motor/lib/\${EPICS_HOST_ARCH}:\${EPICS_BASE}/lib/\${EPICS_HOST_ARCH}:\${LD_LIBRARY_PATH:-}"

if [[ -z "\${APT_DEV:-}" ]]; then
    match_by_id="\$(ls -1 /dev/serial/by-id/usb-Thorlabs_*_${serial}-if00-port0 2>/dev/null | head -n 1 || true)"
    if [[ -n "\$match_by_id" && -e "\$match_by_id" ]]; then
        export APT_DEV="\$match_by_id"
    elif [[ -e "/dev/thorlabs_apt_${serial}" ]]; then
        export APT_DEV="/dev/thorlabs_apt_${serial}"
    else
        export APT_DEV="${by_id_path}"
    fi
fi

IOC_BOOT_DIR="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "\${IOC_BOOT_DIR}/autosave"
cd "\${IOC_BOOT_DIR}"

exec ../../bin/"\${EPICS_HOST_ARCH}"/${ioc_name} st.cmd
EOF

    chmod +x "${boot_dir}/st.cmd" "${boot_dir}/start_ioc.sh"
    make -C "$top_dir" -j"$(nproc)" >/dev/null

    if [[ "$NO_REGISTER" -eq 0 && -f "${EPICS_ROOT}/start_all_iocs.sh" ]]; then
        if ! grep -q "^[[:space:]]*\"${ioc_name}|" "${EPICS_ROOT}/start_all_iocs.sh"; then
            sed -i "/# Future IOCs/i\\    \"${ioc_name}|\${IOCS_DIR}/${ioc_name}/iocBoot/ioc${ioc_name}/start_ioc.sh|${pv_prefix}motor1.RBV|Thorlabs ${model} (USB S/N ${serial})\"" "${EPICS_ROOT}/start_all_iocs.sh"
            echo "    Registered ${ioc_name} in ${EPICS_ROOT}/start_all_iocs.sh"
        fi
    fi

    echo "    Built ${ioc_name} successfully!"
    if [[ "$AUTO_START" -eq 1 ]]; then
        "${EPICS_ROOT}/start_all_iocs.sh" start "$ioc_name"
    fi
}

# ------------------------------------------------------------------------------
# Mode 1: Manual / offline pre-staging (--serial <SN> [--model <MODEL>])
# ------------------------------------------------------------------------------
if [[ -n "$MANUAL_SERIAL" ]]; then
    if [[ -z "$MANUAL_MODEL" ]]; then
        case "${MANUAL_SERIAL:0:2}" in
            28) MANUAL_MODEL="KBD101" ;;
            27) MANUAL_MODEL="KDC101" ;;
            83) MANUAL_MODEL="TDC001" ;;
            74) MANUAL_MODEL="KIM001" ;;
            97) MANUAL_MODEL="KIM101" ;;
            26) MANUAL_MODEL="KST101" ;;
            80) MANUAL_MODEL="TST001" ;;
            29) MANUAL_MODEL="KPZ101" ;;
            81) MANUAL_MODEL="TPZ001" ;;
            *)  echo "ERROR: Pass --model <KBD101|KDC101|TDC001|KIM001|KIM101|...>" >&2; exit 1 ;;
        esac
    fi
    existing_by_id="$(ls -1 /dev/serial/by-id/usb-Thorlabs_*_"${MANUAL_SERIAL}"-if00-port0 2>/dev/null | head -n 1 || true)"
    [[ -z "$existing_by_id" ]] && existing_by_id="/dev/thorlabs_apt_${MANUAL_SERIAL}"
    build_one_thorlabs_ioc "$MANUAL_SERIAL" "$existing_by_id" "$MANUAL_MODEL" 0 "" 0
    exit 0
fi

# ------------------------------------------------------------------------------
# Mode 2: Live USB Auto-Discovery
# ------------------------------------------------------------------------------
mapfile -t FOUND_DEVICES < <(discover_usb_thorlabs)

if [[ "${#FOUND_DEVICES[@]}" -eq 0 ]]; then
    echo "No Thorlabs APT USB controllers detected under /dev/serial/by-id/usb-Thorlabs_*"
    exit 0
fi

printf "\n%-10s %-8s %-6s %-10s %-14s %-24s %s\n" "SERIAL" "MODEL" "AXES" "USB_PORT" "IOC_STATUS" "IOC_NAME" "PV_PREFIX"
printf "%-10s %-8s %-6s %-10s %-14s %-24s %s\n" "----------" "--------" "------" "----------" "--------------" "------------------------" "-----------------------"

for entry in "${FOUND_DEVICES[@]}"; do
    IFS='|' read -r serial by_id real_tty busy model fw n_axes stage_part cnt_unit <<<"$entry"
    IFS='|' read -r short_tag pv_tag _ <<<"$(get_model_defaults "$model")"
    ioc_name="thorlabs_${short_tag}${serial}"
    pv_prefix="ALSPSD:${pv_tag}${serial}:"
    if pgrep -f "[/]bin/${EPICS_HOST_ARCH}/${ioc_name}[[:space:]]" >/dev/null 2>&1; then
        ioc_st="RUNNING"
    elif [[ -x "${IOCS_DIR}/${ioc_name}/bin/${EPICS_HOST_ARCH}/${ioc_name}" ]]; then
        ioc_st="BUILT (STOP)"
    else
        ioc_st="NEW (UNBUILT)"
    fi
    printf "%-10s %-8s %-6s %-10s %-14s %-24s %s\n" "$serial" "$model" "$n_axes" "$(basename "$real_tty")" "$ioc_st" "$ioc_name" "${pv_prefix}motor1"
done

if [[ "$SCAN_ONLY" -eq 1 ]]; then
    exit 0
fi

for entry in "${FOUND_DEVICES[@]}"; do
    IFS='|' read -r serial by_id real_tty busy model fw n_axes stage_part cnt_unit <<<"$entry"
    build_one_thorlabs_ioc "$serial" "$by_id" "$model" "$n_axes" "$stage_part" "$cnt_unit"
done
