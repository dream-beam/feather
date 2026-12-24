#!/usr/bin/env bash
# ==============================================================================
# discover_and_build_basler_iocs.sh
#
# Auto-discovers all Basler GigE Vision cameras connected over Ethernet using
# Aravis (`arv-tool-0.8`), queries their model, serial number, IP address, and
# sensor dimensions (auto-generating ADGenICam `.template` from camera XML if a
# brand-new Basler model is encountered), and builds/registers per-IP IOCs:
#
#   IP 192.168.10.<NNN> -> IOC: basler_<NNN> | Prefix: ALSPSD:BASLER<NNN>:
#
# Never disturbs Basler IOCs that are already running!
#
# Usage:
#   ./discover_and_build_basler_iocs.sh --scan     # Scan Ethernet & list Basler cameras
#   ./discover_and_build_basler_iocs.sh            # Build IOCs for any unbuilt Basler cameras
#   ./discover_and_build_basler_iocs.sh --start    # Build new Basler IOCs & start them
#   ./discover_and_build_basler_iocs.sh --rebuild  # Force rebuild even if IOC binary exists
#   ./discover_and_build_basler_iocs.sh --only 161 # Process only camera(s) matching IP octet/IP
# ==============================================================================

set -euo pipefail

EPICS_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EPICS_BASE="${EPICS_BASE:-${EPICS_ROOT}/base}"
SUPPORT_DIR="${SUPPORT_DIR:-${EPICS_ROOT}/support}"
IOCS_DIR="${IOCS_DIR:-${EPICS_ROOT}/iocs}"
EPICS_HOST_ARCH="$("${EPICS_BASE}/startup/EpicsHostArch")"

if [[ -d "${SUPPORT_DIR}/aravis-sysroot/usr/bin" ]]; then
    export PATH="${SUPPORT_DIR}/aravis-sysroot/usr/bin:${EPICS_BASE}/bin/${EPICS_HOST_ARCH}:${PATH}"
    export LD_LIBRARY_PATH="${SUPPORT_DIR}/aravis-sysroot/usr/lib/x86_64-linux-gnu:${EPICS_BASE}/lib/${EPICS_HOST_ARCH}:${LD_LIBRARY_PATH:-}"
else
    export PATH="${EPICS_BASE}/bin/${EPICS_HOST_ARCH}:${PATH}"
    export LD_LIBRARY_PATH="${EPICS_BASE}/lib/${EPICS_HOST_ARCH}:${LD_LIBRARY_PATH:-}"
fi

AD_DIR="$(find "$SUPPORT_DIR" -maxdepth 1 -mindepth 1 -type d -iname "areaDetector*" | sort -V | tail -n 1)"
ADGENICAM_DIR="${AD_DIR}/ADGenICam"
ADARAVIS_DIR="${AD_DIR}/ADAravis"

SCAN_ONLY=0
AUTO_START=0
FORCE_REBUILD=0
ONLY_FILTER=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --scan|--list|-l) SCAN_ONLY=1; shift ;;
        --start)          AUTO_START=1; shift ;;
        --rebuild|--force) FORCE_REBUILD=1; shift ;;
        --only)           ONLY_FILTER="$2"; shift 2 ;;
        -h|--help)
            sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *)
            echo "ERROR: Unknown argument: $1 (try --help)" >&2
            exit 1 ;;
    esac
done

if ! command -v arv-tool-0.8 >/dev/null 2>&1; then
    echo "ERROR: arv-tool-0.8 not found in PATH (check ${SUPPORT_DIR}/aravis-sysroot/usr/bin)" >&2
    exit 1
fi

matches_only() {
    local ip="$1"
    local octet="$2"
    local ioc="$3"
    [[ -z "$ONLY_FILTER" ]] && return 0
    IFS=',' read -ra toks <<<"$ONLY_FILTER"
    local t
    for t in "${toks[@]}"; do
        if [[ "$t" == "$ip" || "$t" == "$octet" || "$t" == "$ioc" ]]; then
            return 0
        fi
    done
    return 1
}

is_camera_ioc_running() {
    local ioc_name="$1"
    local cam_id="$2"
    if pgrep -f "[/]bin/${EPICS_HOST_ARCH}/${ioc_name}[[:space:]]" >/dev/null 2>&1; then
        return 0
    fi
    # Also check if another running basler_* IOC has this camera ID configured
    local p
    for p in $(pgrep -f "[/]bin/${EPICS_HOST_ARCH}/basler_[0-9]+[[:space:]]" || true); do
        local cwd_link="/proc/${p}/cwd"
        if [[ -f "${cwd_link}/st.cmd" ]] && grep -qF "$cam_id" "${cwd_link}/st.cmd" 2>/dev/null; then
            return 0
        fi
    done
    return 1
}

is_color_model() {
    local model="$1"
    local pixfmt="$2"
    if [[ "$model" =~ (gc|uc|gcBAS|gcPRO|ucBAS|ucPRO)$ ]] || [[ "$pixfmt" =~ (Bayer|RGB|BGR|YUV) ]]; then
        return 0
    fi
    return 1
}

ensure_genicam_template() {
    local cam_id="$1"
    local model="$2"
    local db_out="${ADGENICAM_DIR}/db/Basler-${model}.template"

    if [[ -f "$db_out" ]]; then
        echo "$db_out"
        return 0
    fi

    echo "    [ADGenICam] Generating new template Basler-${model}.template from camera XML..." >&2
    mkdir -p "${ADGENICAM_DIR}/xml" "${ADGENICAM_DIR}/db"
    local xml_file="${ADGENICAM_DIR}/xml/Basler-${model}.xml"
    arv-tool-0.8 -n "$cam_id" genicam > "$xml_file"
    python3 "${ADGENICAM_DIR}/scripts/makeDb.py" "$xml_file" "$db_out"
    if [[ -d "${ADGENICAM_DIR}/GenICamApp/Db" ]]; then
        cp -f "$db_out" "${ADGENICAM_DIR}/GenICamApp/Db/" 2>/dev/null || true
    fi
    echo "$db_out"
}

query_camera_geometry() {
    local cam_id="$1"
    local model="$2"
    local ioc_name="$3"

    # If IOC already exists and we know XSIZE/YSIZE from its st.cmd, allow fast read when camera is busy
    local existing_st="${IOCS_DIR}/${ioc_name}/iocBoot/ioc${ioc_name}/st.cmd"
    if is_camera_ioc_running "$ioc_name" "$cam_id"; then
        local ex_w="1920" ex_h="1200"
        if [[ -f "$existing_st" ]]; then
            ex_w="$(sed -n 's/^epicsEnvSet("XSIZE",[[:space:]]*"\([0-9]*\)").*/\1/p' "$existing_st" | head -n 1)"
            ex_h="$(sed -n 's/^epicsEnvSet("YSIZE",[[:space:]]*"\([0-9]*\)").*/\1/p' "$existing_st" | head -n 1)"
        fi
        echo "${ex_w:-1920}|${ex_h:-1200}|BUSY"
        return 0
    fi

    local ctrl_out
    ctrl_out="$(arv-tool-0.8 -n "$cam_id" control WidthMax HeightMax PixelFormat 2>/dev/null || true)"
    local w h pfmt
    w="$(echo "$ctrl_out" | awk -F'[ =]+' '$1=="WidthMax"{print $2; exit}')"
    h="$(echo "$ctrl_out" | awk -F'[ =]+' '$1=="HeightMax"{print $2; exit}')"
    pfmt="$(echo "$ctrl_out" | awk -F'[ =]+' '$1=="PixelFormat"{print $2; exit}')"
    echo "${w:-1936}|${h:-1216}|${pfmt:-Mono8}"
}

build_one_basler_ioc() {
    local cam_id="$1"
    local model="$2"
    local serial="$3"
    local ip_addr="$4"
    local ip_octet="$5"
    local width="$6"
    local height="$7"
    local pixfmt="$8"

    local ioc_name="basler_${ip_octet}"
    local pv_prefix="ALSPSD:BASLER${ip_octet}:"
    local ioc_pv="ALSPSD:BASLER${ip_octet}"
    ioc_pv="${ioc_pv:0:20}"
    local asyn_port="BASLER${ip_octet}"
    local top_dir="${IOCS_DIR}/${ioc_name}"

    if [[ -x "${top_dir}/bin/${EPICS_HOST_ARCH}/${ioc_name}" && "$FORCE_REBUILD" -eq 0 ]]; then
        echo "[SKIP]  ${ioc_name} (${pv_prefix} @ ${ip_addr}) is already built at ${top_dir} (pass --rebuild to force)"
        return 0
    fi

    local n_chan=1
    if is_color_model "$model" "$pixfmt"; then
        n_chan=3
    fi
    local nelements=$(( width * height * n_chan ))
    local ca_max_bytes=$(( nelements * 2 + 4194304 ))
    (( ca_max_bytes < 50000000 )) && ca_max_bytes=50000000

    local qsize=100
    local cbuffs=50
    if (( width * height > 10000000 )); then
        qsize=50
    fi

    echo ""
    echo "==> Building ${ioc_name} for Basler ${model} (S/N ${serial} @ ${ip_addr})"
    echo "    PV Prefix : ${pv_prefix}cam1: / image1: / Stats1: / TIFF1: / HDF1: / Pva1:"
    echo "    Sensor    : ${width} x ${height} (${n_chan} ch, NELEMENTS=${nelements}, CA_MAX=${ca_max_bytes} B)"

    if ! is_camera_ioc_running "$ioc_name" "$cam_id"; then
        ensure_genicam_template "$cam_id" "$model" >/dev/null
    fi
    local genicam_db="\$(ADGENICAM)/db/Basler-${model}.template"

    mkdir -p "$top_dir"
    if [[ ! -f "${top_dir}/Makefile" ]]; then
        (
            cd "$top_dir"
            "${EPICS_BASE}/bin/${EPICS_HOST_ARCH}/makeBaseApp.pl" -t ioc "$ioc_name"
            echo "" | "${EPICS_BASE}/bin/${EPICS_HOST_ARCH}/makeBaseApp.pl" -i -t ioc -p "$ioc_name" "$ioc_name"
        )
    fi

    cat > "${top_dir}/configure/RELEASE" <<EOF
SUPPORT       = ${SUPPORT_DIR}
AREA_DETECTOR = ${AD_DIR}

-include \$(AREA_DETECTOR)/configure/RELEASE_PRODS.local

ADGENICAM     = \$(AREA_DETECTOR)/ADGenICam
ADARAVIS      = \$(AREA_DETECTOR)/ADAravis

-include \$(TOP)/../RELEASE.local
-include \$(TOP)/../RELEASE.\$(EPICS_HOST_ARCH).local
-include \$(TOP)/configure/RELEASE.local
EOF

    cat > "${top_dir}/configure/CONFIG_SITE" <<'EOF'
CHECK_RELEASE = YES

-include $(AREA_DETECTOR)/configure/CONFIG_SITE
-include $(AREA_DETECTOR)/configure/CONFIG_SITE.local

WITH_GRAPHICSMAGICK = NO
WITH_NEXUS          = NO
EOF

    local aravis_lib_line=""
    if [[ -d "${SUPPORT_DIR}/aravis-sysroot/usr/lib/x86_64-linux-gnu" ]]; then
        aravis_lib_line="ARAVIS_LIB = ${SUPPORT_DIR}/aravis-sysroot/usr/lib/x86_64-linux-gnu"
    fi

    cat > "${top_dir}/${ioc_name}App/src/Makefile" <<EOF
TOP=../..
include \$(TOP)/configure/CONFIG

${aravis_lib_line}

PROD_NAME = ${ioc_name}
PROD_IOC_Linux += \$(PROD_NAME)

DBD += \$(PROD_NAME).dbd
\$(PROD_NAME)_DBD += ADGenICamSupport.dbd
\$(PROD_NAME)_DBD += ADAravisSupport.dbd

PROD_SRCS += \$(PROD_NAME)_registerRecordDeviceDriver.cpp
PROD_SRCS += ${ioc_name}Main.cpp

PROD_LIBS += ADAravis
PROD_LIBS += ADGenICam

ifdef ARAVIS_LIB
  aravis-0.8_DIR = \$(ARAVIS_LIB)
  PROD_LIBS     += aravis-0.8
else
  PROD_SYS_LIBS += aravis-0.8
endif

PROD_SYS_LIBS += gio-2.0 gobject-2.0 gthread-2.0 glib-2.0
PROD_SYS_LIBS += usb-1.0

include \$(ADCORE)/ADApp/commonDriverMakefile

include \$(TOP)/configure/RULES
EOF

    local boot_dir="${top_dir}/iocBoot/ioc${ioc_name}"

    cat > "${boot_dir}/commonPlugins.cmd" <<'EOF'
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

    cat > "${boot_dir}/auto_settings.req" <<'EOF'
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

    cat > "${boot_dir}/st.cmd" <<EOF
#!../../bin/${EPICS_HOST_ARCH}/${ioc_name}
# ==============================================================================
# Startup script for Basler ${model} IOC @ ${ip_addr}
#   Model  : Basler ${model} (${width} x ${height}, ${n_chan} ch)
#   SN     : ${serial} (Aravis ID: ${cam_id})
#   Prefix : ${pv_prefix}
# ==============================================================================
< envPaths
errlogInit(20000)

epicsEnvSet("PREFIX",          "${pv_prefix}")
epicsEnvSet("IOC_PV",          "${ioc_pv}")
epicsEnvSet("PORT",            "${asyn_port}")
epicsEnvSet("CAMERA_NAME",     "\$(CAMERA_NAME=${cam_id})")
epicsEnvSet("XSIZE",           "${width}")
epicsEnvSet("YSIZE",           "${height}")
epicsEnvSet("NELEMENTS",       "${nelements}")
epicsEnvSet("QSIZE",           "${qsize}")
epicsEnvSet("NCHANS",          "2048")
epicsEnvSet("CBUFFS",          "${cbuffs}")
epicsEnvSet("ENABLE_CACHING",  "1")
epicsEnvSet("GENICAM_DB_FILE", "${genicam_db}")
epicsEnvSet("EPICS_DB_INCLUDE_PATH", "\$(ADCORE)/db:\$(ADGENICAM)/db:\$(ADARAVIS)/db")
epicsEnvSet("EPICS_CA_MAX_ARRAY_BYTES", "${ca_max_bytes}")

cd "\${TOP}"

dbLoadDatabase("dbd/${ioc_name}.dbd")
${ioc_name}_registerRecordDeviceDriver(pdbbase)

aravisConfig("\$(PORT)", "\$(CAMERA_NAME)", \$(ENABLE_CACHING), 0, 0, 0)
asynSetTraceIOMask("\$(PORT)", 0, 2)

dbLoadRecords("\$(ADARAVIS)/db/aravisCamera.template", "P=\$(PREFIX),R=cam1:,PORT=\$(PORT)")
dbLoadRecords("\$(GENICAM_DB_FILE)", "P=\$(PREFIX),R=cam1:,PORT=\$(PORT)")

NDStdArraysConfigure("Image1", 20, 0, "\$(PORT)", 0, 0)
dbLoadRecords("\$(ADCORE)/db/NDStdArrays.template", "P=\$(PREFIX),R=image1:,PORT=Image1,ADDR=0,TIMEOUT=1,NDARRAY_PORT=\$(PORT),TYPE=Int16,FTVL=SHORT,NELEMENTS=\$(NELEMENTS)")

cd "\${TOP}/iocBoot/\${IOC}"
< commonPlugins.cmd

iocInit()

dbpf "\$(PREFIX)cam1:ArrayCallbacks" "Enable"
dbpf "\$(PREFIX)image1:EnableCallbacks" "Enable"
dbpf "\$(PREFIX)Stats1:EnableCallbacks" "Enable"
dbpf "\$(PREFIX)Stats1:ComputeStatistics" "Yes"
dbpf "\$(PREFIX)Pva1:EnableCallbacks" "Enable"

create_monitor_set("auto_settings.req", 30, "P=\$(PREFIX)")
EOF

    cat > "${boot_dir}/start_ioc.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail

export EPICS_BASE="\${EPICS_BASE:-${EPICS_BASE}}"
export EPICS_HOST_ARCH="\$("\${EPICS_BASE}/startup/EpicsHostArch")"
export PATH="${SUPPORT_DIR}/aravis-sysroot/usr/bin:\${EPICS_BASE}/bin/\${EPICS_HOST_ARCH}:\${PATH}"
export LD_LIBRARY_PATH="${SUPPORT_DIR}/aravis-sysroot/usr/lib/x86_64-linux-gnu:\${EPICS_BASE}/lib/\${EPICS_HOST_ARCH}:\${LD_LIBRARY_PATH:-}"
export EPICS_CA_MAX_ARRAY_BYTES="\${EPICS_CA_MAX_ARRAY_BYTES:-${ca_max_bytes}}"

IOC_BOOT_DIR="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)"

mkdir -p "\${IOC_BOOT_DIR}/autosave"
cd "\${IOC_BOOT_DIR}"

exec ../../bin/"\${EPICS_HOST_ARCH}"/${ioc_name} st.cmd
EOF

    chmod +x "${boot_dir}/st.cmd" "${boot_dir}/start_ioc.sh"
    make -C "$top_dir" -j"$(nproc)" >/dev/null

    if [[ -f "${EPICS_ROOT}/start_all_iocs.sh" ]]; then
        # Remove any old commented placeholder for this basler_<octet>
        sed -i "\|^[[:space:]]*#[[:space:]]*\"${ioc_name}|d" "${EPICS_ROOT}/start_all_iocs.sh"
        if ! grep -q "^[[:space:]]*\"${ioc_name}|" "${EPICS_ROOT}/start_all_iocs.sh"; then
            if grep -q "^[[:space:]]*# Future IOCs" "${EPICS_ROOT}/start_all_iocs.sh"; then
                sed -i "/# Future IOCs/i\\    \"${ioc_name}|\${IOCS_DIR}/${ioc_name}/iocBoot/ioc${ioc_name}/start_ioc.sh|${pv_prefix}cam1:Model_RBV|Basler ${model} (${ip_addr})\"" "${EPICS_ROOT}/start_all_iocs.sh"
            else
                sed -i "/basler_162|/a\\    \"${ioc_name}|\${IOCS_DIR}/${ioc_name}/iocBoot/ioc${ioc_name}/start_ioc.sh|${pv_prefix}cam1:Model_RBV|Basler ${model} (${ip_addr})\"" "${EPICS_ROOT}/start_all_iocs.sh"
            fi
            echo "    Registered ${ioc_name} in ${EPICS_ROOT}/start_all_iocs.sh"
        fi
    fi

    echo "    Built ${ioc_name} successfully!"
    if [[ "$AUTO_START" -eq 1 ]]; then
        "${EPICS_ROOT}/start_all_iocs.sh" start "$ioc_name"
    fi
}

# ------------------------------------------------------------------------------
# Discover all Basler GigE Vision cameras on Ethernet via arv-tool-0.8
# Output format of arv-tool-0.8:
#   Basler-a2A5328-4gmPRO-40483671 (192.168.10.161)
# ------------------------------------------------------------------------------
mapfile -t ARV_LINES < <(arv-tool-0.8 2>/dev/null | grep -E "^Basler-" || true)

if [[ "${#ARV_LINES[@]}" -eq 0 ]]; then
    echo "No Basler cameras detected on Ethernet via arv-tool-0.8."
    exit 0
fi

declare -a PARSED_CAMS=()
for line in "${ARV_LINES[@]}"; do
    if [[ "$line" =~ ^(Basler-(.+)-([0-9A-Za-z]+))[[:space:]]+\(([0-9]+\.[0-9]+\.[0-9]+\.([0-9]+))\)$ ]]; then
        cam_id="${BASH_REMATCH[1]}"
        model="${BASH_REMATCH[2]}"
        serial="${BASH_REMATCH[3]}"
        ip_addr="${BASH_REMATCH[4]}"
        ip_octet="${BASH_REMATCH[5]}"
        ioc_name="basler_${ip_octet}"
        if ! matches_only "$ip_addr" "$ip_octet" "$ioc_name"; then
            continue
        fi
        IFS='|' read -r width height pixfmt <<<"$(query_camera_geometry "$cam_id" "$model" "$ioc_name")"
        PARSED_CAMS+=("${ip_octet}|${ip_addr}|${cam_id}|${model}|${serial}|${width}|${height}|${pixfmt}")
    fi
done

if [[ "${#PARSED_CAMS[@]}" -eq 0 ]]; then
    echo "No matching Basler cameras found."
    exit 0
fi

# Sort by IP last octet numerically
IFS=$'\n' PARSED_CAMS=($(printf "%s\n" "${PARSED_CAMS[@]}" | sort -t'|' -k1,1n))
unset IFS

printf "\n%-15s %-18s %-10s %-12s %-14s %-12s %s\n" "IP_ADDRESS" "BASLER_MODEL" "SERIAL" "SENSOR" "IOC_STATUS" "IOC_NAME" "PV_PREFIX"
printf "%-15s %-18s %-10s %-12s %-14s %-12s %s\n" "---------------" "------------------" "----------" "------------" "--------------" "------------" "------------------"

for entry in "${PARSED_CAMS[@]}"; do
    IFS='|' read -r ip_octet ip_addr cam_id model serial width height pixfmt <<<"$entry"
    ioc_name="basler_${ip_octet}"
    pv_prefix="ALSPSD:BASLER${ip_octet}:"
    if is_camera_ioc_running "$ioc_name" "$cam_id"; then
        ioc_st="RUNNING"
    elif [[ -x "${IOCS_DIR}/${ioc_name}/bin/${EPICS_HOST_ARCH}/${ioc_name}" ]]; then
        ioc_st="BUILT (STOP)"
    else
        ioc_st="NEW (UNBUILT)"
    fi
    printf "%-15s %-18s %-10s %-12s %-14s %-12s %s\n" "$ip_addr" "$model" "$serial" "${width}x${height}" "$ioc_st" "$ioc_name" "$pv_prefix"
done

if [[ "$SCAN_ONLY" -eq 1 ]]; then
    exit 0
fi

for entry in "${PARSED_CAMS[@]}"; do
    IFS='|' read -r ip_octet ip_addr cam_id model serial width height pixfmt <<<"$entry"
    build_one_basler_ioc "$cam_id" "$model" "$serial" "$ip_addr" "$ip_octet" "$width" "$height" "$pixfmt"
done
