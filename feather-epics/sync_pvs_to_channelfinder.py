#!/usr/bin/env python3
"""
sync_pvs_to_channelfinder.py

Discovers PVs defined across the ALS-PSD IOCs in ~/epics/iocs, registers them
in ChannelFinder (http://localhost:8080/ChannelFinder) with standard metadata
properties (iocName, hostName, pvStatus), and optionally archives selected PVs
in EPICS Archiver Appliance (http://localhost:17665).

Usage:
  ./sync_pvs_to_channelfinder.py                  # Register all IOC PVs in ChannelFinder
  ./sync_pvs_to_channelfinder.py --archive-core   # Also submit core physics PVs to Archiver Appliance
"""

import argparse
import base64
import json
import os
import pathlib
import socket
import subprocess
import urllib.parse
import urllib.request

CF_BASE = os.environ.get("CF_URL", "http://127.0.0.1:8080/ChannelFinder")
CF_USER = os.environ.get("CF_USER", "admin")
CF_PASS = os.environ.get("CF_PASS", "adminPass")
AA_MGMT = os.environ.get("AA_URL", "http://127.0.0.1:17665/mgmt/bpl")
EPICS_ROOT = pathlib.Path(os.environ.get("EPICS_ROOT", str(pathlib.Path.home() / "epics")))
EPICS_BASE = pathlib.Path(os.environ.get("EPICS_BASE", str(EPICS_ROOT / "base")))
SUPPORT_DIR = pathlib.Path(os.environ.get("SUPPORT_DIR", str(EPICS_ROOT / "support")))
IOCS_DIR = pathlib.Path(os.environ.get("IOCS_DIR", str(EPICS_ROOT / "iocs")))

# Core physics PVs across our IOCs (excluding giant image waveforms)
CORE_ARCHIVE_PVS = [
    "ALSPSD:XPS35:m1_mm",
    "ALSPSD:XPS35:m1_mm.RBV",
    "ALSPSD:XPS35:m2_mm",
    "ALSPSD:XPS35:m2_mm.RBV",
    "ALSPSD:ESP32:motor1",
    "ALSPSD:ESP32:motor1.RBV",
    "ALSPSD:ESP32:motor2",
    "ALSPSD:ESP32:motor2.RBV",
    "ALSPSD:LABJACK135:DAC0",
    "ALSPSD:LABJACK135:DAC0_RBV",
    "ALSPSD:LABJACK135:DAC1",
    "ALSPSD:LABJACK135:DAC1_RBV",
    "ALSPSD:LABJACK135:DeviceTemperature",
    "ALSPSD:PICOSCALE15:CH1:POS",
    "ALSPSD:PICOSCALE15:CH2:POS",
    "ALSPSD:PICOSCALE15:CH3:POS",
    "ALSPSD:GALILRIO123:AO0",
    "ALSPSD:GALILRIO123:AO0_RBV",
    "ALSPSD:GALILRIO123:AO1",
    "ALSPSD:GALILRIO123:AO1_RBV",
    "ALSPSD:GALILRIO123:AO2",
    "ALSPSD:GALILRIO123:AO2_RBV",
    "ALSPSD:GALILRIO123:AO3",
    "ALSPSD:GALILRIO123:AO3_RBV",
    "ALSPSD:GALILRIO123:AO4",
    "ALSPSD:GALILRIO123:AO4_RBV",
    "ALSPSD:GALILRIO123:AO5",
    "ALSPSD:GALILRIO123:AO5_RBV",
    "ALSPSD:GALILRIO123:AO6",
    "ALSPSD:GALILRIO123:AO6_RBV",
    "ALSPSD:GALILRIO123:AO7",
    "ALSPSD:GALILRIO123:AO7_RBV",
    "ALSPSD:BASLER131:cam1:AcquireTime_RBV",
    "ALSPSD:BASLER131:cam1:ArrayCounter_RBV",
    "ALSPSD:BASLER131:Stats1:MeanValue_RBV",
    "ALSPSD:BASLER131:Stats1:MaxValue_RBV",
    "ALSPSD:BASLER162:cam1:AcquireTime_RBV",
    "ALSPSD:BASLER162:cam1:ArrayCounter_RBV",
    "ALSPSD:BASLER162:Stats1:MeanValue_RBV",
    "ALSPSD:BASLER162:Stats1:MaxValue_RBV",
]


def cf_request(method: str, path: str, payload=None):
    auth = base64.b64encode(f"{CF_USER}:{CF_PASS}".encode()).decode()
    headers = {
        "Authorization": f"Basic {auth}",
        "Content-Type": "application/json",
        "Accept": "application/json",
    }
    data = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(f"{CF_BASE}{path}", data=data, headers=headers, method=method)
    with urllib.request.urlopen(req, timeout=20) as resp:
        raw = resp.read().decode()
        return json.loads(raw) if raw else None


def expand_ioc_pvs(ioc_dir: pathlib.Path) -> list[str]:
    msi = EPICS_BASE / "bin" / "linux-x86_64" / "msi"
    pvs = set()
    boot_dirs = list((ioc_dir / "iocBoot").glob("ioc*"))
    if not boot_dirs:
        return []
    boot = boot_dirs[0]

    for sub in boot.glob("*.substitutions"):
        txt = sub.read_text().replace("$(TOP)", str(ioc_dir))
        # Expand simple substitutions where possible
        tmp_txt = txt
        for k, v in {
            "$(MOTOR)": str(SUPPORT_DIR / "motor-R7-4"),
            "$(LABJACK)": str(SUPPORT_DIR / "LabJack-R3-0"),
        }.items():
            tmp_txt = tmp_txt.replace(k, v)
        try:
            out = subprocess.check_output(
                [str(msi), "-S", "/dev/stdin"],
                input=tmp_txt,
                text=True,
                stderr=subprocess.DEVNULL,
            )
            import re
            for m in re.finditer(r'record\s*\(\s*[^,]+\s*,\s*"([^"$]+)"\s*\)', out):
                pvs.add(m.group(1))
        except Exception:
            pass

    # For AreaDetector basler IOCs, add key camera/plugin PVs
    st_cmd = boot / "st.cmd"
    if st_cmd.exists():
        import re
        st_txt = st_cmd.read_text()
        m = re.search(r'epicsEnvSet\(\s*"PREFIX"\s*,\s*"([^"]+)"\s*\)', st_txt)
        if m:
            pfx = m.group(1)
            for suffix in [
                "cam1:Acquire", "cam1:Acquire_RBV", "cam1:AcquireTime", "cam1:AcquireTime_RBV",
                "cam1:AcquirePeriod", "cam1:ImageMode", "cam1:NumImages", "cam1:TriggerMode",
                "cam1:PixelFormat", "cam1:PixelFormat_RBV", "cam1:Gain", "cam1:Gain_RBV",
                "cam1:ExposureAuto", "cam1:GainAuto", "cam1:ArrayCounter_RBV",
                "cam1:SizeX_RBV", "cam1:SizeY_RBV", "cam1:Model_RBV", "cam1:SerialNumber_RBV",
                "image1:ArrayData", "image1:EnableCallbacks", "TIFF1:EnableCallbacks",
                "TIFF1:FilePath", "TIFF1:FileName", "TIFF1:AutoSave", "TIFF1:WriteFile",
                "HDF1:EnableCallbacks", "Stats1:MeanValue_RBV", "Stats1:MaxValue_RBV",
                "Pva1:Image",
            ]:
                pvs.add(pfx + suffix)

    return sorted(pvs)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--archive-core", action="store_true", help="Archive core PVs in Archiver Appliance")
    args = parser.parse_args()

    hostname = socket.gethostname()

    # 1. Ensure standard properties exist in ChannelFinder
    for prop in ["hostName", "iocName", "pvStatus", "archive"]:
        cf_request("PUT", f"/resources/properties/{prop}", {"name": prop, "owner": CF_USER})

    # 2. Discover & register PVs per IOC
    channels = []
    for ioc_dir in sorted(IOCS_DIR.iterdir()):
        if not ioc_dir.is_dir():
            continue
        ioc_name = ioc_dir.name
        pvs = expand_ioc_pvs(ioc_dir)
        is_running = subprocess.run(
            ["pgrep", "-f", f"/bin/.*/{ioc_name}[[:space:]]+st\\.cmd"],
            stdout=subprocess.DEVNULL,
        ).returncode == 0
        status = "Active" if is_running else "Inactive"
        for pv in pvs:
            props = [
                {"name": "hostName", "owner": CF_USER, "value": hostname},
                {"name": "iocName", "owner": CF_USER, "value": ioc_name},
                {"name": "pvStatus", "owner": CF_USER, "value": status},
            ]
            if args.archive_core and pv in CORE_ARCHIVE_PVS:
                props.append({"name": "archive", "owner": CF_USER, "value": "default"})
            channels.append({"name": pv, "owner": CF_USER, "properties": props, "tags": []})
        print(f"Discovered {len(pvs):3d} PVs in {ioc_name:22s} (status={status})")

    if channels:
        cf_request("PUT", "/resources/channels", channels)
        print(f"Registered {len(channels)} channels in ChannelFinder ({CF_BASE})")

    # 3. Explicitly ensure core PVs are submitted to Archiver Appliance if --archive-core
    if args.archive_core:
        qs = urllib.parse.urlencode({"pv": ",".join(CORE_ARCHIVE_PVS)})
        with urllib.request.urlopen(f"{AA_MGMT}/archivePV?{qs}", timeout=20) as r:
            res = json.loads(r.read().decode())
            print(f"Submitted {len(res)} core PVs to Archiver Appliance ({AA_MGMT})")


if __name__ == "__main__":
    main()
