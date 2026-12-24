#!/usr/bin/env bash
# ==============================================================================
# install_synapps_ubuntu2604.sh
#
# Downloads, configures (with Ubuntu 26.04 LTS / GCC 15 / glibc 2.43 / TIRPC
# substitutions), and compiles the latest EPICS synApps support modules.
#
# Usage:
#   ./install_synapps_ubuntu2604.sh [options]
#
# Options:
#   --epics-base DIR    Path to EPICS Base (default: $HOME/epics/base)
#   --support-dir DIR   Target synApps support directory (default: $HOME/epics/support)
#   --install-deps      Install Ubuntu 26.04 apt build dependencies via sudo
#   --download-only     Clone & configure modules and run 'make release', skip build
#   --clean-support     Wipe existing --support-dir before assembling fresh modules
#   --jobs N            Parallel make jobs (default: $(nproc))
#   --with-pva YES|NO   Enable EPICSv4 PVA / QSRV in areaDetector (default: YES)
#   --ad-submodules S   Space-separated extra areaDetector submodules (e.g. "ADGenICam ADAravis")
#   -h, --help          Show this help message
# ==============================================================================

set -euo pipefail

EPICS_BASE="${EPICS_BASE:-$HOME/epics/base}"
SUPPORT_DIR="${SUPPORT_DIR:-$HOME/epics/support}"
INSTALL_DEPS=0
DOWNLOAD_ONLY=0
CLEAN_SUPPORT=0
JOBS="$(nproc)"
WITH_PVA="${WITH_PVA:-YES}"
AREA_DETECTOR_SUBMODULES="${AREA_DETECTOR_SUBMODULES:-}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --epics-base)
            EPICS_BASE="$2"
            shift 2
            ;;
        --support-dir)
            SUPPORT_DIR="$2"
            shift 2
            ;;
        --install-deps)
            INSTALL_DEPS=1
            shift
            ;;
        --download-only)
            DOWNLOAD_ONLY=1
            shift
            ;;
        --clean-support)
            CLEAN_SUPPORT=1
            shift
            ;;
        --jobs|-j)
            JOBS="$2"
            shift 2
            ;;
        --with-pva)
            WITH_PVA="$2"
            shift 2
            ;;
        --ad-submodules)
            AREA_DETECTOR_SUBMODULES="$2"
            shift 2
            ;;
        -h|--help)
            sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "ERROR: Unknown argument: $1" >&2
            exit 1
            ;;
    esac
done

# ------------------------------------------------------------------------------
# 1. Optional Ubuntu 26.04 (Resolute Raccoon) APT Package Substitutions
#    Notes on Ubuntu 26.04 package renames/removals vs older Ubuntu guides:
#      - libpcre3-dev        -> libpcre2-dev (PCRE1 removed in Ubuntu 26.04)
#      - x11proto-print-dev  -> x11proto-dev
#      - libnet-dev          -> libnet1-dev (+ libpcap-dev for mca Canberra)
#      - glibc SunRPC        -> libtirpc-dev + rpcsvc-proto
# ------------------------------------------------------------------------------
install_ubuntu_2604_deps() {
    echo "==> Installing Ubuntu 26.04 LTS build dependencies for EPICS & synApps..."
    sudo apt-get update
    sudo apt-get install -y \
        build-essential gcc g++ make cmake pkgconf perl python3 \
        git curl wget tar bzip2 xz-utils \
        re2c rpcsvc-proto libtirpc-dev \
        libreadline-dev libncurses-dev \
        libpcre2-dev libxml2-dev libssl-dev zlib1g-dev libbz2-dev libboost-dev \
        libusb-dev libusb-1.0-0-dev libhidapi-dev \
        libnet1-dev libpcap-dev \
        libx11-dev libxext-dev libxt-dev libxrender-dev libxft-dev libmotif-dev x11proto-dev \
        libglib2.0-dev
}

if [[ "$INSTALL_DEPS" -eq 1 ]]; then
    install_ubuntu_2604_deps
fi

# ------------------------------------------------------------------------------
# 2. Validate EPICS Base & Configure Ubuntu 26.04 (GCC 15+) Flags
# ------------------------------------------------------------------------------
EPICS_BASE="$(realpath -m "$EPICS_BASE")"
SUPPORT_DIR="$(realpath -m "$SUPPORT_DIR")"

if [[ ! -f "$EPICS_BASE/include/epicsVersion.h" ]]; then
    echo "ERROR: Valid EPICS Base not found at $EPICS_BASE (missing include/epicsVersion.h)" >&2
    exit 1
fi

export EPICS_BASE
export EPICS_HOST_ARCH="$("$EPICS_BASE/startup/EpicsHostArch")"
export PATH="$EPICS_BASE/bin/$EPICS_HOST_ARCH:$PATH"
export LD_LIBRARY_PATH="$EPICS_BASE/lib/$EPICS_HOST_ARCH:${LD_LIBRARY_PATH:-}"
export GIT_TERMINAL_PROMPT=0

echo "==> EPICS_BASE      = $EPICS_BASE"
echo "==> EPICS_HOST_ARCH = $EPICS_HOST_ARCH"
echo "==> SUPPORT_DIR     = $SUPPORT_DIR"

# Ubuntu 26.04 ships GCC 15, which defaults C compilation to -std=gnu23 (C23)
# and promotes -Wincompatible-pointer-types, -Wint-conversion, and -Wimplicit-int
# to errors. These flags restore GCC <=13 C17 behavior for legacy synApps C drivers
# and bundled third-party C libraries (e.g. libjasper, softGlueZynq).
ensure_gcc_compat_flags() {
    local cfg_file="$1"
    mkdir -p "$(dirname "$cfg_file")"
    touch "$cfg_file"
    if ! grep -q -- "-Wno-error=incompatible-pointer-types" "$cfg_file" 2>/dev/null; then
        cat >> "$cfg_file" <<'EOF'

# Ubuntu 26.04 LTS (GCC 15+) C17 & legacy C compatibility
ifeq ($(findstring -std=gnu17,$(USR_CFLAGS)),)
  USR_CFLAGS += -std=gnu17 -Wno-error=incompatible-pointer-types -Wno-error=int-conversion -Wno-error=implicit-int -Wno-error=stringop-truncation
  USR_CXXFLAGS += -Wno-error=stringop-truncation
endif
EOF
    fi
}

ensure_gcc_compat_flags "$EPICS_BASE/configure/CONFIG_SITE.local"

# Auto-detect optional host headers/tools so builds succeed even without --install-deps
HAVE_HIDAPI="NO"
[[ -f /usr/include/hidapi/hidapi.h ]] && HAVE_HIDAPI="YES"

HAVE_PCAP_LIBNET="NO"
[[ -f /usr/include/pcap.h && -f /usr/include/libnet.h ]] && HAVE_PCAP_LIBNET="YES"

HAVE_TIRPC="NO"
[[ -f /usr/include/tirpc/rpc/rpc.h ]] && HAVE_TIRPC="YES"

HAVE_OPCUA_DEPS="NO"
if command -v cmake >/dev/null 2>&1 && [[ -f /usr/include/openssl/ssl.h ]]; then
    HAVE_OPCUA_DEPS="YES"
fi

echo "==> Detected Ubuntu 26.04 capabilities:"
echo "    TIRPC=$HAVE_TIRPC | HIDAPI=$HAVE_HIDAPI | PCAP+LIBNET=$HAVE_PCAP_LIBNET | OPCUA_DEPS=$HAVE_OPCUA_DEPS"

# ------------------------------------------------------------------------------
# 3. Latest Verified Upstream Release Tags (as of December 2026)
# ------------------------------------------------------------------------------
SUPPORT_TAG="${SUPPORT_TAG:-R6-3}"

ALIVE="${ALIVE:-R1-4-1}"
ALLENBRADLEY="${ALLENBRADLEY:-2.3}"
AREA_DETECTOR="${AREA_DETECTOR:-R3-14}"
ASYN="${ASYN:-R4-46}"
AUTOSAVE="${AUTOSAVE:-R6-0}"
BUSY="${BUSY:-R1-7-5}"
CALC="${CALC:-R3-8}"
CAMAC="${CAMAC:-R2-7-6}"
CAPUTRECORDER="${CAPUTRECORDER:-R1-7-6}"
DAC128V="${DAC128V:-R2-10-1}"
DELAYGEN="${DELAYGEN:-R1-2-4}"
DEVIOCSTATS="${DEVIOCSTATS:-4.0.1}"
DXP="${DXP:-R6-1}"
DXPSITORO="${DXPSITORO:-R1-3}"
ETHERIP="${ETHERIP:-ether_ip-3-10}"
GALIL="${GALIL:-V4-1-17}"
IP="${IP:-R2-23}"
IPAC="${IPAC:-2.17}"
IP330="${IP330:-R2-10}"
IPUNIDIG="${IPUNIDIG:-R2-12}"
LABJACK="${LABJACK:-R3-0}"
LOVE="${LOVE:-R3-2-9}"
LUA="${LUA:-R3-1}"
MCA="${MCA:-R7-10}"
MCOREUTILS="${MCOREUTILS:-1.2.3}"
MEASCOMP="${MEASCOMP:-R4-3}"
ULDAQ="${ULDAQ:-1.2.2}"
MODBUS="${MODBUS:-R3-5}"
MOTOR="${MOTOR:-R7-4}"
OPCUA="${OPCUA:-v0.11.2}"
OPEN62541="${OPEN62541:-v1.3.15}"
OPTICS="${OPTICS:-R2-15}"
QUADEM="${QUADEM:-R9-7}"
SCALER="${SCALER:-4.2}"
SNCSEQ="${SNCSEQ:-R2-2-10}"
SOFTGLUE="${SOFTGLUE:-R2-8-5}"
SOFTGLUEZYNQ="${SOFTGLUEZYNQ:-R3-0}"
SSCAN="${SSCAN:-R2-13}"
STD="${STD:-R3-6-5}"
STREAM="${STREAM:-2.8.26}"
VAC="${VAC:-R1-9-2}"
VME="${VME:-R2-10}"
XSPRESS3="${XSPRESS3:-3.3.0}"
YOKOGAWA_DAS="${YOKOGAWA_DAS:-R2-0-3}"
XXX="${XXX:-R6-3}"

# ------------------------------------------------------------------------------
# 4. Prepare Top-Level synApps Support Repository
# ------------------------------------------------------------------------------
if [[ "$CLEAN_SUPPORT" -eq 1 && -d "$SUPPORT_DIR" ]]; then
    echo "==> Removing existing $SUPPORT_DIR (--clean-support)..."
    rm -rf "$SUPPORT_DIR"
fi

if [[ ! -d "$SUPPORT_DIR/.git" ]]; then
    mkdir -p "$(dirname "$SUPPORT_DIR")"
    echo "==> Cloning EPICS-synApps/support ($SUPPORT_TAG) into $SUPPORT_DIR..."
    git clone -q https://github.com/EPICS-synApps/support.git "$SUPPORT_DIR"
fi

cd "$SUPPORT_DIR"
git fetch -q --tags origin
# Restore top-level support tracked files (Makefile, utils/, configure/Makefile)
git checkout -q -f "$SUPPORT_TAG"

ensure_gcc_compat_flags "$SUPPORT_DIR/CONFIG_SITE.local"
ensure_gcc_compat_flags "$SUPPORT_DIR/configure/CONFIG_SITE.local"

RELEASE_FILE="$SUPPORT_DIR/configure/RELEASE"
cat > "$RELEASE_FILE" <<EOF
# ==============================================================================
# Auto-generated by install_synapps_ubuntu2604.sh for Ubuntu 26.04 LTS
# ==============================================================================
SUPPORT=$SUPPORT_DIR
-include \$(SUPPORT)/configure/SUPPORT
-include \$(SUPPORT)/configure/SUPPORT.local
-include \$(SUPPORT)/configure/SUPPORT.\$(EPICS_HOST_ARCH)
-include \$(SUPPORT)/configure/SUPPORT.\$(EPICS_HOST_ARCH).local
EPICS_BASE=$EPICS_BASE
-include \$(SUPPORT)/configure/EPICS_BASE
-include \$(SUPPORT)/configure/EPICS_BASE.local
-include \$(SUPPORT)/configure/EPICS_BASE.\$(EPICS_HOST_ARCH)
-include \$(SUPPORT)/configure/EPICS_BASE.\$(EPICS_HOST_ARCH).local

EOF

emit_release() {
    echo "$1" >> "$RELEASE_FILE"
}

# Clone or reset a GitHub repository at a specific tag and register in RELEASE
get_repo() {
    local org="$1"
    local repo="$2"
    local rel_var="$3"
    local tag="$4"
    local folder="${repo}-${tag//./-}"

    if [[ -d "$folder/.git" ]]; then
        echo "==> Updating $folder ($org/$repo @ $tag)"
        (
            cd "$folder"
            git reset -q --hard
            git clean -q -fdx
            git fetch -q --depth 1 origin "refs/tags/$tag:refs/tags/$tag" || git fetch -q --tags origin
            git checkout -q -f "$tag"
        )
    else
        rm -rf "$folder"
        echo "==> Cloning  $folder ($org/$repo @ $tag)"
        git clone -q --branch "$tag" --depth 1 "https://github.com/$org/$repo.git" "$folder"
    fi

    emit_release "${rel_var}=\$(SUPPORT)/${folder}"
}

# ------------------------------------------------------------------------------
# 5. Download All synApps Modules
# ------------------------------------------------------------------------------
[[ -n "$ALIVE" ]]         && get_repo epics-modules          alive          ALIVE          "$ALIVE"
[[ -n "$ASYN" ]]          && get_repo epics-modules          asyn           ASYN           "$ASYN"
[[ -n "$AUTOSAVE" ]]      && get_repo epics-modules          autosave       AUTOSAVE       "$AUTOSAVE"
[[ -n "$BUSY" ]]          && get_repo epics-modules          busy           BUSY           "$BUSY"
[[ -n "$CALC" ]]          && get_repo epics-modules          calc           CALC           "$CALC"
[[ -n "$CAMAC" ]]         && get_repo epics-modules          camac          CAMAC          "$CAMAC"
[[ -n "$CAPUTRECORDER" ]] && get_repo epics-modules          caputRecorder  CAPUTRECORDER  "$CAPUTRECORDER"
[[ -n "$DAC128V" ]]       && get_repo epics-modules          dac128V        DAC128V        "$DAC128V"
[[ -n "$DELAYGEN" ]]      && get_repo epics-modules          delaygen       DELAYGEN       "$DELAYGEN"
[[ -n "$DEVIOCSTATS" ]]   && get_repo epics-modules          iocStats       DEVIOCSTATS    "$DEVIOCSTATS"
[[ -n "$DXP" ]]           && get_repo epics-modules          dxp            DXP            "$DXP"
[[ -n "$DXPSITORO" ]]     && get_repo epics-modules          dxpSITORO      DXPSITORO      "$DXPSITORO"
[[ -n "$ETHERIP" ]]       && get_repo epics-modules          ether_ip       ETHERIP        "$ETHERIP"
[[ -n "$GALIL" ]]         && get_repo motorapp               Galil          GALIL          "$GALIL"
[[ -n "$IP" ]]            && get_repo epics-modules          ip             IP             "$IP"
[[ -n "$IPAC" ]]          && get_repo epics-modules          ipac           IPAC           "$IPAC"
[[ -n "$IP330" ]]         && get_repo epics-modules          ip330          IP330          "$IP330"
[[ -n "$IPUNIDIG" ]]      && get_repo epics-modules          ipUnidig       IPUNIDIG       "$IPUNIDIG"
[[ -n "$LABJACK" ]]       && get_repo epics-modules          LabJack        LABJACK        "$LABJACK"
[[ -n "$LOVE" ]]          && get_repo epics-modules          love           LOVE           "$LOVE"
[[ -n "$LUA" ]]           && get_repo epics-modules          lua            LUA            "$LUA"
[[ -n "$MCA" ]]           && get_repo epics-modules          mca            MCA            "$MCA"
[[ -n "$MCOREUTILS" ]]    && get_repo epics-modules          MCoreUtils     MCOREUTILS     "$MCOREUTILS"
[[ -n "$MEASCOMP" ]]      && get_repo epics-modules          measComp       MEASCOMP       "$MEASCOMP"
[[ -n "$MODBUS" ]]        && get_repo epics-modules          modbus         MODBUS         "$MODBUS"
[[ -n "$MOTOR" ]]         && get_repo epics-modules          motor          MOTOR          "$MOTOR"
[[ -n "$OPTICS" ]]        && get_repo epics-modules          optics         OPTICS         "$OPTICS"
[[ -n "$QUADEM" ]]        && get_repo epics-modules          quadEM         QUADEM         "$QUADEM"
[[ -n "$SCALER" ]]        && get_repo epics-modules          scaler         SCALER         "$SCALER"
[[ -n "$SNCSEQ" ]]        && get_repo epics-modules          sequencer      SNCSEQ         "$SNCSEQ"
[[ -n "$SOFTGLUE" ]]      && get_repo epics-modules          softGlue       SOFTGLUE       "$SOFTGLUE"
[[ -n "$SOFTGLUEZYNQ" ]]  && get_repo epics-modules          softGlueZynq   SOFTGLUEZYNQ   "$SOFTGLUEZYNQ"
[[ -n "$SSCAN" ]]         && get_repo epics-modules          sscan          SSCAN          "$SSCAN"
[[ -n "$STD" ]]           && get_repo epics-modules          std            STD            "$STD"
[[ -n "$STREAM" ]]        && get_repo paulscherrerinstitute  StreamDevice   STREAM         "$STREAM"
[[ -n "$VAC" ]]           && get_repo epics-modules          vac            VAC            "$VAC"
[[ -n "$VME" ]]           && get_repo epics-modules          vme            VME            "$VME"
[[ -n "$XSPRESS3" ]]      && get_repo epics-modules          xspress3       XSPRESS3       "$XSPRESS3"
[[ -n "$YOKOGAWA_DAS" ]]  && get_repo epics-modules          Yokogawa_DAS   YOKOGAWA_DAS   "$YOKOGAWA_DAS"

if [[ -n "$OPCUA" && "$HAVE_OPCUA_DEPS" == "YES" ]]; then
    get_repo epics-modules opcua OPCUA "$OPCUA"
elif [[ -n "$OPCUA" ]]; then
    echo "==> Skipping OPCUA ($OPCUA): cmake and/or libssl-dev not installed (run with --install-deps to enable)"
    emit_release "#OPCUA=\$(SUPPORT)/opcua-${OPCUA//./-}"
fi

[[ -n "$XXX" ]]           && get_repo epics-modules          xxx            XXX            "$XXX"

# allenBradley (distributed via APS tarball)
if [[ -n "$ALLENBRADLEY" ]]; then
    AB_FOLDER="allenBradley-${ALLENBRADLEY//./-}"
    echo "==> Downloading $AB_FOLDER tarball from epics.anl.gov"
    rm -rf "$AB_FOLDER" "allenBradley-${ALLENBRADLEY}" "allenBradley-${ALLENBRADLEY}.tar.gz"
    curl -fsSLO "https://epics.anl.gov/download/modules/allenBradley-${ALLENBRADLEY}.tar.gz"
    tar -zxf "allenBradley-${ALLENBRADLEY}.tar.gz"
    mv "allenBradley-${ALLENBRADLEY}" "$AB_FOLDER"
    rm -f "allenBradley-${ALLENBRADLEY}.tar.gz"
    cat >> "$AB_FOLDER/configure/RELEASE" <<'EOF'
-include $(TOP)/../RELEASE.local
-include $(TOP)/../RELEASE.$(EPICS_HOST_ARCH).local
-include $(TOP)/configure/RELEASE.local
EOF
    emit_release "ALLEN_BRADLEY=\$(SUPPORT)/${AB_FOLDER}"
fi

# areaDetector + ADCore + ADSupport + ADSimDetector (+ optional submodules)
if [[ -n "$AREA_DETECTOR" ]]; then
    get_repo areaDetector areaDetector AREA_DETECTOR "$AREA_DETECTOR"
    AD_FOLDER="areaDetector-${AREA_DETECTOR//./-}"
    emit_release "ADCORE=\$(AREA_DETECTOR)/ADCore"
    emit_release "ADSUPPORT=\$(AREA_DETECTOR)/ADSupport"

    (
        cd "$AD_FOLDER"
        git submodule init
        AD_SUBMODS=(ADCore ADSupport ADSimDetector)
        if [[ -n "$AREA_DETECTOR_SUBMODULES" ]]; then
            # shellcheck disable=SC2206
            AD_SUBMODS+=($AREA_DETECTOR_SUBMODULES)
        fi
        git submodule update --depth 1 "${AD_SUBMODS[@]}" || git submodule update "${AD_SUBMODS[@]}"

        cd configure
        cp EXAMPLE_CONFIG_SITE.local       CONFIG_SITE.local
        cp EXAMPLE_CONFIG_SITE.local.WIN32 CONFIG_SITE.local.WIN32
        cp EXAMPLE_RELEASE_PRODS.local     RELEASE_PRODS.local
        cp EXAMPLE_RELEASE_LIBS.local      RELEASE_LIBS.local
        cp EXAMPLE_RELEASE.local           RELEASE.local

        if [[ "$WITH_PVA" == "YES" ]]; then
            # EPICS Base 7 provides PVA + QSRV directly (disable external PVXS unless separately installed)
            sed -i -E 's/^WITH_PVXS[[:space:]]*=[[:space:]]*YES/#WITH_PVXS = YES/' CONFIG_SITE.local
            sed -i -E 's/^#WITH_QSRV[[:space:]]*=[[:space:]]*YES/WITH_QSRV = YES/' CONFIG_SITE.local
        else
            sed -i -E 's/^WITH_PVA[[:space:]]*=[[:space:]]*YES/WITH_PVA = NO/' CONFIG_SITE.local
            sed -i -E 's/^WITH_PVXS[[:space:]]*=[[:space:]]*YES/WITH_PVXS = NO/' CONFIG_SITE.local
            sed -i -E 's/^WITH_QSRV[[:space:]]*=[[:space:]]*YES/WITH_QSRV = NO/' CONFIG_SITE.local
        fi

        # Enable checked-out detector submodules in RELEASE.local
        for sm in "${AD_SUBMODS[@]}"; do
            upper_sm="$(echo "$sm" | tr '[:lower:]' '[:upper:]')"
            sed -i "s/^#${upper_sm}=/${upper_sm}=/g" RELEASE.local
        done

        # Ensure Ubuntu 26.04 GCC 15 C17 compatibility for bundled ADSupport C libs (jasper, tiff, hdf5, netcdf, xml2)
        ensure_gcc_compat_flags "CONFIG_SITE.local"

        cd ../ADCore/iocBoot
        cp EXAMPLE_commonPlugins.cmd commonPlugins.cmd
        cp EXAMPLE_commonPlugin_settings.req commonPlugin_settings.req
        if [[ "$WITH_PVA" == "YES" ]]; then
            sed -i 's/#NDPvaConfigure/NDPvaConfigure/g' commonPlugins.cmd
            sed -i 's/#dbLoadRecords("NDPva/dbLoadRecords("NDPva/g' commonPlugins.cmd
            sed -i 's/#startPVAServer/startPVAServer/g' commonPlugins.cmd
        fi
    )
fi

# ------------------------------------------------------------------------------
# 6. Apply Ubuntu 26.04 & synApps Module Substitutions
# ------------------------------------------------------------------------------
echo "==> Applying Ubuntu 26.04 and synApps module substitutions..."

# ASYN: Enable TIRPC on Ubuntu 26.04 (glibc 2.43 has no built-in SunRPC) and VXI11
if [[ -n "$ASYN" ]]; then
    ASYN_DIR="asyn-${ASYN//./-}"
    cat > "$ASYN_DIR/configure/RELEASE.local" <<'EOF'
EPICS_BASE=
SUPPORT=
IPAC=
SNCSEQ=
EOF
    if [[ "$HAVE_TIRPC" == "YES" ]]; then
        echo "TIRPC = YES" > "$ASYN_DIR/configure/CONFIG_SITE.Common.linux-x86_64"
        cp "$ASYN_DIR/configure/CONFIG_SITE.Common.linux-x86_64" \
           "$ASYN_DIR/configure/CONFIG_SITE.Common.linux-x86_64-debug"
    fi
    sed -i 's/^#DRV_VXI11/DRV_VXI11/g' "$ASYN_DIR/configure/CONFIG_SITE"
fi

# CALC: Enable sseq record support when SNCSEQ is present
if [[ -n "$CALC" && -n "$SNCSEQ" ]]; then
    CALC_DIR="calc-${CALC//./-}"
    sed -i 's/^#SNCSEQ/SNCSEQ/g' "$CALC_DIR/configure/RELEASE"
fi

# DXP: Ensure EPICS_BASE placeholder & cross-target USB guards
if [[ -n "$DXP" ]]; then
    DXP_DIR="dxp-${DXP//./-}"
    echo "EPICS_BASE=" >> "$DXP_DIR/configure/RELEASE"
    echo "LINUX_USB_INSTALLED = NO" > "$DXP_DIR/configure/CONFIG_SITE.linux-x86.linux-arm"
    echo "LINUX_USB_INSTALLED = NO" > "$DXP_DIR/configure/CONFIG_SITE.linux-x86_64.linux-arm"
fi

# ETHERIP: Disable broken testether_ipApp and fix Linux/Darwin CFLAGS
if [[ -n "$ETHERIP" ]]; then
    EIP_DIR="ether_ip-${ETHERIP//./-}"
    echo "EPICS_BASE=" >> "$EIP_DIR/configure/RELEASE"
    sed -i 's/^DIRS += testether_ipApp/#DIRS += testether_ipApp/g' "$EIP_DIR/Makefile"
    if [[ -f "$EIP_DIR/ether_ipApp/src/Makefile" ]]; then
        sed -i 's/USR_CFLAGS += -Wno-unused-value/USR_CFLAGS_Darwin += -Wno-unused-value/g' "$EIP_DIR/ether_ipApp/src/Makefile"
        sed -i 's/SYS_DLL_LIBS/USR_SYS_LIBS_WIN32/g' "$EIP_DIR/ether_ipApp/src/Makefile"
    fi
fi

# IPAC: Enable VME/VIPC registrars and local RELEASE includes
if [[ -n "$IPAC" ]]; then
    IPAC_DIR="ipac-${IPAC//./-}"
    cat >> "$IPAC_DIR/configure/RELEASE" <<'EOF'
-include $(TOP)/../RELEASE.local
-include $(TOP)/../RELEASE.$(EPICS_HOST_ARCH).local
-include $(TOP)/configure/RELEASE.local
EOF
    sed -i \
        -e 's/^#registrar(vipc/registrar(vipc/g' \
        -e 's/^#registrar(tvme/registrar(tvme/g' \
        -e 's/^#registrar(xy96/registrar(xy96/g' \
        "$IPAC_DIR/drvIpac/drvIpac.dbd"
fi

# LABJACK: Guard Windows-only targets & bundle user-space ljm_constants.json (avoids root install)
if [[ -n "$LABJACK" ]]; then
    LJ_DIR="LabJack-${LABJACK//./-}"
    curl -fsSL "https://raw.githubusercontent.com/labjack/ljm_constants/master/LabJack/LJM/ljm_constants.json" \
        -o "$LJ_DIR/LabJackSupport/ljm_constants.json"
    if [[ -f "$LJ_DIR/LabJackApp/src/Makefile" ]]; then
        python3 - "$LJ_DIR/LabJackApp/src/Makefile" <<'PYEOF'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
txt = p.read_text()
txt = txt.replace(
    "PROD_IOC_WIN32 = LabJackApp",
    "ifeq (windows-x64, $(findstring windows-x64, $(T_A)))\nPROD_IOC_WIN32 = LabJackApp\nendif"
)
txt = txt.replace(
    "LIBRARY_IOC_WIN32 += LabJack",
    "ifeq (windows-x64, $(findstring windows-x64, $(T_A)))\nLIBRARY_IOC_WIN32 += LabJack\nendif"
)
p.write_text(txt)
PYEOF
    fi
    if [[ -f "$LJ_DIR/LabJackApp/src/LabJackDriver.cpp" ]]; then
        python3 - "$LJ_DIR/LabJackApp/src/LabJackDriver.cpp" "$SUPPORT_DIR/$LJ_DIR/LabJackSupport/ljm_constants.json" <<'PYEOF'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
const_path = sys.argv[2]
txt = p.read_text()
helper = f'''static const char *driverName = "LabJackDriver";

static void ensureLJMConstantsFile()
{{
  const char *defaultSysPath = "/usr/local/share/LabJack/LJM/ljm_constants.json";
  FILE *fp = fopen(defaultSysPath, "r");
  if (fp) {{ fclose(fp); return; }}
  const char *altPath = getenv("LJM_CONSTANTS_FILE");
  if (!altPath || !altPath[0]) altPath = "{const_path}";
  fp = fopen(altPath, "r");
  if (fp) {{ fclose(fp); LJM_WriteLibraryConfigStringS(LJM_CONSTANTS_FILE, altPath); }}
}}'''
if "ensureLJMConstantsFile" not in txt:
    txt = txt.replace('static const char *driverName = "LabJackDriver";', helper)
    txt = txt.replace('static const char *functionName = "LabJackDriver";',
                      'static const char *functionName = "LabJackDriver";\n  ensureLJMConstantsFile();')
    txt = txt.replace('static const char *functionName = "LabJackShowDevices";',
                      'static const char *functionName = "LabJackShowDevices";\n  ensureLJMConstantsFile();')
    p.write_text(txt)
PYEOF
    fi
fi

# MCA: Add SCALER dependency & auto-disable Canberra raw-socket build if libpcap-dev is absent
if [[ -n "$MCA" ]]; then
    MCA_DIR="mca-${MCA//./-}"
    echo "SCALER=" >> "$MCA_DIR/configure/RELEASE"
    echo "LINUX_LIBUSB-1.0_INSTALLED = NO" > "$MCA_DIR/configure/CONFIG_SITE.linux-x86_64.linux-arm"
    echo "LINUX_LIBUSB-1.0_INSTALLED = NO" > "$MCA_DIR/configure/CONFIG_SITE.linux-x86.linux-arm"
    if [[ "$HAVE_PCAP_LIBNET" == "NO" ]]; then
        echo "    [mca] pcap.h/libnet.h missing -> setting LINUX_NET_INSTALLED = NO in $MCA_DIR/configure/CONFIG_SITE.local"
        echo "LINUX_NET_INSTALLED = NO" > "$MCA_DIR/configure/CONFIG_SITE.local"
    fi
fi

# MCOREUTILS: Add RELEASE.local placeholders
if [[ -n "$MCOREUTILS" ]]; then
    MCU_DIR="MCoreUtils-${MCOREUTILS//./-}"
    cat > "$MCU_DIR/configure/RELEASE.local" <<'EOF'
EPICS_BASE=
SUPPORT=
SNCSEQ=
EOF
fi

# MEASCOMP + bundled libuldaq (built automatically into measComp/lib/linux-x86_64)
if [[ -n "$MEASCOMP" ]]; then
    MC_DIR="measComp-${MEASCOMP//./-}"
    (
        cd "$MC_DIR"
        if [[ -n "$ULDAQ" ]]; then
            echo "==> Downloading libuldaq-${ULDAQ} for $MC_DIR"
            rm -rf libuldaq "libuldaq-${ULDAQ}" "libuldaq-${ULDAQ}.tar.bz2"
            curl -fsSLO "https://github.com/mccdaq/uldaq/releases/download/v${ULDAQ}/libuldaq-${ULDAQ}.tar.bz2"
            tar -xjf "libuldaq-${ULDAQ}.tar.bz2"
            mv "libuldaq-${ULDAQ}" libuldaq
            rm -f "libuldaq-${ULDAQ}.tar.bz2"

            cat > libuldaq/Makefile <<'ULDAQ_EOF'
TOP_DIR      := $(abspath .)
MEASCOMP_TOP := $(abspath $(TOP_DIR)/..)
BUILD_DIR    := $(TOP_DIR)/build-$(EPICS_HOST_ARCH)
INSTALL_LIB  := $(MEASCOMP_TOP)/lib/$(EPICS_HOST_ARCH)
INSTALL_INC  := $(MEASCOMP_TOP)/include

all install: $(INSTALL_LIB)/libuldaq.a

$(INSTALL_LIB)/libuldaq.a:
	@echo "Building libuldaq for $(EPICS_HOST_ARCH)..."
	mkdir -p $(BUILD_DIR) $(INSTALL_LIB) $(INSTALL_INC)
	cd $(BUILD_DIR) && CFLAGS="-O2 -g -std=gnu17" $(TOP_DIR)/configure \
		--prefix=$(MEASCOMP_TOP) \
		--libdir=$(INSTALL_LIB) \
		--includedir=$(INSTALL_INC)
	$(MAKE) -C $(BUILD_DIR)
	$(MAKE) -C $(BUILD_DIR) rulesdatadir=$(MEASCOMP_TOP)/etc/udev/rules.d install

clean:
	rm -rf $(BUILD_DIR)

distclean realclean: clean
	rm -f $(INSTALL_LIB)/libuldaq.* $(INSTALL_INC)/uldaq.h
	rm -rf build-*

.PHONY: all install clean distclean realclean
ULDAQ_EOF

            cat > configure/CONFIG_SITE.local <<'EOF'
ULDAQ_DIR=$(TOP)/lib/$(EPICS_HOST_ARCH)
ULDAQ_INCLUDE=$(TOP)/include
EOF
            python3 - Makefile <<'PYEOF'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
txt = p.read_text()
txt = txt.replace(
    "DIRS := $(DIRS) measCompSupport",
    "DIRS := $(DIRS) $(filter-out $(DIRS), $(wildcard libuldaq))\nDIRS := $(DIRS) measCompSupport"
)
# Place DEPEND_DIRS after DIR_template loop (which resets *_DEPEND_DIRS = configure)
txt = txt.replace(
    "include $(TOP)/configure/RULES_TOP",
    "measCompSupport_DEPEND_DIRS += libuldaq\nmeasCompApp_DEPEND_DIRS += libuldaq measCompSupport\n\ninclude $(TOP)/configure/RULES_TOP"
)
p.write_text(txt)
PYEOF
            emit_release "ULDAQ=\$(SUPPORT)/${MC_DIR}/libuldaq"
        fi

        if [[ "$HAVE_HIDAPI" == "NO" ]]; then
            sed -i 's/HAVE_HIDAPI=YES/HAVE_HIDAPI=NO/g' configure/CONFIG_SITE*
        fi
    )
fi

# MOTOR: Initialize motor driver submodules, enable LUA support, & support XPS-RL/RLD firmware string
if [[ -n "$MOTOR" ]]; then
    MOTOR_DIR="motor-${MOTOR//./-}"
    (
        cd "$MOTOR_DIR"
        git submodule update --init
        if [[ -n "$LUA" ]]; then
            sed -i 's/^#!LUA=/LUA=/g' configure/RELEASE
        fi
        if [[ -f modules/motorNewport/newportApp/src/XPSController.cpp ]]; then
            sed -i 's/strstr(firmwareVersion_, "XPS-D")/strstr(firmwareVersion_, "XPS-D") || strstr(firmwareVersion_, "XPS-RL")/' \
                modules/motorNewport/newportApp/src/XPSController.cpp
        fi
    )
fi

# OPCUA + bundled open62541 (when cmake & libssl-dev are available)
if [[ -n "$OPCUA" && "$HAVE_OPCUA_DEPS" == "YES" ]]; then
    OPCUA_DIR="opcua-${OPCUA//./-}"
    (
        cd "$OPCUA_DIR"
        cat > configure/RELEASE.local <<'EOF'
EPICS_BASE=
SUPPORT=
EOF
        OPEN62541_BARE="${OPEN62541#v}"
        echo "==> Downloading open62541 ${OPEN62541} for $OPCUA_DIR"
        rm -rf open62541 "open62541-${OPEN62541_BARE}" "${OPEN62541}.tar.gz"
        curl -fsSLO "https://github.com/open62541/open62541/archive/refs/tags/${OPEN62541}.tar.gz"
        tar -zxf "${OPEN62541}.tar.gz"
        mv "open62541-${OPEN62541_BARE}" open62541
        rm -f "${OPEN62541}.tar.gz"

        cat > open62541/Makefile <<'OPEN62541_EOF'
TOP_DIR      := $(abspath .)
OPCUA_TOP    := $(abspath $(TOP_DIR)/..)
INSTALL_DIR  := $(OPCUA_TOP)/open62541-install
BUILD_DIR    := $(TOP_DIR)/build-$(EPICS_HOST_ARCH)

all install: $(INSTALL_DIR)/lib/libopen62541.a

$(INSTALL_DIR)/lib/libopen62541.a:
	mkdir -p $(BUILD_DIR)
	cd $(BUILD_DIR) && CFLAGS="-O2 -g -std=gnu17" cmake $(TOP_DIR) \
		-DBUILD_SHARED_LIBS=OFF \
		-DCMAKE_BUILD_TYPE=RelWithDebInfo \
		-DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF \
		-DCMAKE_POSITION_INDEPENDENT_CODE=ON \
		-DUA_ENABLE_ENCRYPTION=OPENSSL \
		-DCMAKE_INSTALL_LIBDIR=lib \
		-DCMAKE_INSTALL_PREFIX=$(INSTALL_DIR)
	$(MAKE) -C $(BUILD_DIR)
	$(MAKE) -C $(BUILD_DIR) install

clean:
	rm -rf $(BUILD_DIR)

distclean realclean: clean
	rm -rf $(INSTALL_DIR) build-*

.PHONY: all install clean distclean realclean
OPEN62541_EOF

        XML_OPT="NO"
        [[ -f /usr/include/libxml2/libxml/parser.h ]] && XML_OPT="YES"
        cat > configure/CONFIG_SITE.local <<EOF
OPEN62541 = \$(TOP)/open62541-install
OPEN62541_DEPLOY_MODE = EMBED
OPEN62541_LIB_DIR = \$(OPEN62541)/lib
OPEN62541_SHRLIB_DIR = \$(OPEN62541_LIB_DIR)
OPEN62541_USE_CRYPTO = YES
OPEN62541_USE_XMLPARSER = ${XML_OPT}
EOF
        sed -i 's/DIRS += $(wildcard \*Sup)/DIRS += $(wildcard *Sup)\nDIRS += open62541/' Makefile
        sed -i 's/# Add any additional dependency rules here:/# Add any additional dependency rules here:\ndevOpcuaSup_DEPEND_DIRS += open62541/' Makefile
    )
fi

# QUADEM: Remove broken pre-generated .ui files & define MSGPACK_NO_BOOST for FX4Src on Linux
if [[ -n "$QUADEM" ]]; then
    QEM_DIR="quadEM-${QUADEM//./-}"
    rm -f "$QEM_DIR"/quadEMApp/op/ui/*.ui 2>/dev/null || true
    if [[ -f "$QEM_DIR/quadEMApp/FX4Src/Makefile" ]]; then
        sed -i 's|^USR_CPPFLAGS_WIN32 += /std:c++17 -DNOMINMAX -DMSGPACK_NO_BOOST|USR_CPPFLAGS_WIN32 += /std:c++17 -DNOMINMAX -DMSGPACK_NO_BOOST\nUSR_CPPFLAGS_Linux += -DMSGPACK_NO_BOOST|' \
            "$QEM_DIR/quadEMApp/FX4Src/Makefile"
    fi
fi

# SOFTGLUEZYNQ: Disable linux-arm cross-compile on x86_64 host
if [[ -n "$SOFTGLUEZYNQ" ]]; then
    SGZ_DIR="softGlueZynq-${SOFTGLUEZYNQ//./-}"
    sed -i 's/^CROSS_COMPILER_TARGET_ARCHS = linux-arm/#CROSS_COMPILER_TARGET_ARCHS = linux-arm/g' "$SGZ_DIR/configure/CONFIG_SITE"
    if [[ -f "$SGZ_DIR/softGlueApp/src/Makefile" ]]; then
        sed -i 's/^PROD += socket_test/PROD_Linux += socket_test/g' "$SGZ_DIR/softGlueApp/src/Makefile"
    fi
fi

# STREAMDEVICE: Use EPICS build rules instead of PSI GNUmakefile; disable PCRE1 (removed in Ubuntu 26.04)
if [[ -n "$STREAM" ]]; then
    STREAM_DIR="StreamDevice-${STREAM//./-}"
    rm -f "$STREAM_DIR/GNUmakefile"
    sed -i 's/^PCRE=/#PCRE=/g' "$STREAM_DIR/configure/RELEASE"
    {
        [[ -n "$SNCSEQ" ]] && echo "SNCSEQ="
        echo "SSCAN="
        echo "STREAM="
    } >> "$STREAM_DIR/configure/RELEASE"
fi

# XSPRESS3: Fix architecture path in Makefiles
if [[ -n "$XSPRESS3" ]]; then
    XSP_DIR="xspress3-${XSPRESS3//./-}"
    for mf in "$XSP_DIR/xspress3App/src/Makefile" "$XSP_DIR/iocs/xspress3IOC/xspress3App/src/Makefile"; do
        [[ -f "$mf" ]] && sed -i 's/linux-x86_64/x86_64/g' "$mf"
    done
fi

# YOKOGAWA_DAS: Disable cross-compiler target archs
if [[ -n "$YOKOGAWA_DAS" ]]; then
    YOKO_DIR="Yokogawa_DAS-${YOKOGAWA_DAS//./-}"
    sed -i 's/^CROSS_COMPILER_TARGET_ARCHS/#CROSS_COMPILER_TARGET_ARCHS/g' "$YOKO_DIR/configure/CONFIG_SITE"
fi

# XXX: Update for quadEM >= R9-6 split library (caenQuadEM) & comment OPCUA if skipped
if [[ -n "$XXX" ]]; then
    XXX_DIR="xxx-${XXX//./-}"
    if [[ -n "$QUADEM" && -f "$XXX_DIR/xxxApp/src/Makefile" ]]; then
        sed -i 's/\$(PROD_NAME)_LIBS := quadEM \$(\$(PROD_NAME)_LIBS)/$(PROD_NAME)_LIBS := caenQuadEM quadEM $($(PROD_NAME)_LIBS)/' \
            "$XXX_DIR/xxxApp/src/Makefile"
    fi
    if [[ -z "$OPCUA" || "$HAVE_OPCUA_DEPS" != "YES" ]]; then
        sed -i 's/^OPCUA=/#OPCUA=/g' "$XXX_DIR/configure/RELEASE"
    fi
fi

# Append local override includes at footer of configure/RELEASE
cat >> "$RELEASE_FILE" <<'EOF'

-include $(SUPPORT)/RELEASE.local
-include $(SUPPORT)/RELEASE.$(EPICS_HOST_ARCH).local
-include $(SUPPORT)/configure/RELEASE.local
-include $(SUPPORT)/configure/RELEASE.$(EPICS_HOST_ARCH).local
EOF

# ------------------------------------------------------------------------------
# 7. Propagate RELEASE Paths & Build synApps
# ------------------------------------------------------------------------------
echo "==> Running 'make release' in $SUPPORT_DIR..."
make release

if [[ "$DOWNLOAD_ONLY" -eq 1 ]]; then
    echo "==> Download and configuration complete (--download-only). Run 'make -C $SUPPORT_DIR -j$JOBS' to compile."
    exit 0
fi

echo "==> Building all synApps modules with -j${JOBS}..."
make -j"$JOBS"

echo "==> synApps installation and build complete in $SUPPORT_DIR!"
