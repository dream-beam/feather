# Feather EPICS — ALS-PSD Optics & Metrology EPICS Stack

Reproducible installation, hardware auto-discovery, and day-to-day terminal management scripts for the **ALS-PSD (`ALSPSD:`)** EPICS7 control system on **Ubuntu 26.04 LTS**.

By default, the runtime installation lives in `~/epics` (`base/`, `support/`, `iocs/`, `services/`, `logs/`), while this folder (`feather-epics/`) tracks all build scripts, hardware discovery tools, `udev` rules, driver patches, and service managers in Git.

---

## 1. Quick Reference — Terminal Operations

### Load the EPICS Shell Environment
Add this once to `~/.bashrc` (or run it in any new terminal before using `caget` / `caput` / `camonitor` / `pvget`):

```bash
source ~/epics/epics_env.sh
```

What `epics_env.sh` configures:
- Adds EPICS Base binaries (`caget`, `caput`, `camonitor`, `pvget`, `pvput`, `softIocPVA`) and `arv-tool-0.8` to `PATH` and `LD_LIBRARY_PATH`.
- Sets `EPICS_CA_AUTO_ADDR_LIST=NO` and `EPICS_CA_ADDR_LIST=192.168.10.255` so multiple IOCs running on the same dual-NIC host respond cleanly without duplicate-PV warnings.
- Sets `EPICS_CA_MAX_ARRAY_BYTES=80000000` (80 MB) so full-frame 20–24.5 MP 16-bit camera waveforms transfer without truncation.

---

### Start, Stop, and Check IOCs (`start_all_iocs.sh`)

All IOCs run as detached background `screen` sessions (`ioc_<name>`) so they survive closing SSH/terminal windows and never clash if started twice.

```bash
# Check which IOCs are running, their PIDs, and a live PV readback for each
~/epics/start_all_iocs.sh status

# Check status of specific IOC(s) only
~/epics/start_all_iocs.sh status smaract_picoscale15 basler_162

# Start ALL registered IOCs (safely skips any IOC already running)
~/epics/start_all_iocs.sh start

# Start one or more specific IOCs
~/epics/start_all_iocs.sh start basler_161 thorlabs_kbd28253462

# Stop one specific IOC cleanly
~/epics/start_all_iocs.sh stop basler_155

# Stop ALL running IOCs
~/epics/start_all_iocs.sh stop

# Restart specific IOC(s) (or omit names to restart all)
~/epics/start_all_iocs.sh restart smaract_picoscale15

# Tail the live console log of an IOC (Ctrl+C exits tail without stopping the IOC)
~/epics/start_all_iocs.sh logs basler_161

# Attach to an IOC's interactive EPICS iocsh shell (e.g. to run dbl, dbpr, asynReport)
# IMPORTANT: Detach with Ctrl+A followed by D (do NOT press Ctrl+C or type exit, which stops the IOC!)
~/epics/start_all_iocs.sh attach smaract_picoscale15
```

---

### Start, Stop, and Check Services (`start_all_services.sh`)

Manages the local **Elasticsearch 8.18**, **EPICS Archiver Appliance 2.5.0**, and **ChannelFinder 5.2.1** stack in user space (no Docker or `sudo` needed):

```bash
# Check PIDs and live HTTP health of Elasticsearch, Archiver, and ChannelFinder
~/epics/start_all_services.sh status

# Start all 3 services in order
~/epics/start_all_services.sh start

# Stop or restart all (or individual: elasticsearch | archiver | channelfinder)
~/epics/start_all_services.sh stop
~/epics/start_all_services.sh restart archiver

# Tail service logs
~/epics/start_all_services.sh logs archiver

# Sync all IOC PV names & metadata tags into ChannelFinder (+ optional --archive-core)
~/epics/sync_pvs_to_channelfinder.py
```

**Service Endpoints:**
- **EPICS Archiver Appliance UI:** http://localhost:17665/mgmt/ui/index.html
- **ChannelFinder REST API:** http://localhost:8080/ChannelFinder/resources/channels
- **Elasticsearch Health:** http://127.0.0.1:9200/_cluster/health

---

## 2. Plug-and-Play Hardware Auto-Discovery

### Basler GigE Vision Cameras (Ethernet)
Whenever new Basler cameras are plugged into the `192.168.10.0/24` switch, use `discover_and_build_basler_iocs.sh`. It broadcasts a non-intrusive GigE Vision discovery packet (`arv-tool-0.8`), filters strictly to `Basler-*` cameras, queries sensor dimensions (generating a new `ADGenICam` `.template` from camera XML automatically if a brand-new Basler model is encountered), and builds/registers `basler_<IP_LAST_OCTET>` with prefix `ALSPSD:BASLER<IP_LAST_OCTET>:`. Running camera IOCs are never interrupted.

```bash
# Scan Ethernet and display all online Basler cameras + IOC status
~/epics/discover_and_build_basler_iocs.sh --scan

# Build IOCs for any newly plugged-in Basler cameras, register in start_all_iocs.sh, and start them
~/epics/discover_and_build_basler_iocs.sh --start

# Rebuild or target a single camera by IP or last octet
~/epics/discover_and_build_basler_iocs.sh --only 161 --rebuild
```

### Thorlabs APT Controllers (USB)
Whenever Thorlabs USB controllers (`KBD101`, `KIM001`, `KIM101`, `TDC001`, `KDC101`, `KST101`, `TST001`, `KPZ101`, `TPZ001`) are plugged into USB, Linux exposes them via `/dev/serial/by-id/usb-Thorlabs_*_<SERIAL>-if00-port0` (configured by `99-thorlabs-apt.rules`).

To prevent PV name clashes across multiple lab computers, each USB controller gets an IOC named after its **model + 8-digit USB serial number** (`ALSPSD:<MODEL><SERIAL>:`, e.g. `ALSPSD:KBD28253462:motor1`, `ALSPSD:KIM74000952:motor1`).

```bash
# One-time udev rule install on a new Linux PC (enables non-root USB access + FTDI driver binding):
sudo cp ~/epics/99-thorlabs-apt.rules /etc/udev/rules.d/
sudo udevadm control --reload-rules && sudo udevadm trigger

# Scan USB and list all connected Thorlabs controllers, serial numbers, stages, and IOC status
~/epics/discover_and_build_thorlabs_iocs.sh --scan

# Build IOCs for any newly plugged-in Thorlabs USB controllers, register, and start them
~/epics/discover_and_build_thorlabs_iocs.sh --start
```

---

## 3. Hardware IOC Provenance, Upstream Sources & Modifications

Every IOC is built under `~/epics/iocs/<ioc_name>` by `install_iocs_ubuntu2604.sh` (and the two auto-discovery scripts). Below is where each driver/IOC comes from and what was modified or written specifically for ALS-PSD:

| IOC Name(s) | Hardware & Address | PV Prefix | Upstream Source | Modified? & Details |
| :--- | :--- | :--- | :--- | :--- |
| `newport_xps35` | Newport XPS-RLD4 (`192.168.10.35:5001`) | `ALSPSD:XPS35:` (`m1_mm`, `m2_mm`) | [`epics-modules/motor`](https://github.com/epics-modules/motor) (`R7-4`) + submodule [`epics-modules/motorNewport`](https://github.com/epics-modules/motorNewport) | **Patched (`XPSController.cpp`):** Upstream only recognized `XPS-C`, `XPS-Q`, and `XPS-D` firmware strings for SFTP trajectory paths. Added `strstr(firmwareVersion_, "XPS-RL")` so `XPS-RLD` controllers initialize cleanly without trajectory directory errors. |
| `newport_esp32` | Newport ESP302 (`192.168.10.32:5001`) | `ALSPSD:ESP32:` (`motor1..3`) | [`epics-modules/motor`](https://github.com/epics-modules/motor) (`R7-4`, `motorNewport` Model-3 `ESP300Config` driver) | **Unmodified upstream driver.** Configured over `drvAsynIPPortConfigure` TCP socket (`5001`) with engineering units read from controller stage configuration. |
| `labjack_t4_135` | LabJack T4 (`192.168.10.135`) | `ALSPSD:LABJACK135:` (`DAC0`, `DAC1` in `V`, `Ai*`) | [`epics-modules/LabJack`](https://github.com/epics-modules/LabJack) (`R3-0`) + [`labjack/ljm_constants`](https://github.com/labjack/ljm_constants) + LabJack LJM C library | **Patched (`LabJackDriver.cpp`, `Makefile`):** (1) Added `ensureLJMConstantsFile()` so `libLabJackM` can load `ljm_constants.json` from user space (`LJM_CONSTANTS_FILE` / `support/LabJack-R3-0/LabJackSupport/`) without requiring root writes to `/usr/local/share/LabJack`. (2) Guarded `WIN32` targets in `LabJackApp/src/Makefile` for clean Linux builds. (3) Configured `DAC0`/`DAC1` limits to `0–5 V` (`EGU=V`). |
| `galil_rio123` | Galil RIO-47142 (`192.168.10.123:23`) | `ALSPSD:GALILRIO123:` (`AO0..AO7`, `AO0_RBV..AO7_RBV`) | Written from scratch on [`epics-modules/asyn`](https://github.com/epics-modules/asyn) (`R4-46`) (`motorapp/Galil` `V4-1-17` kept as reference) | **Custom C++ `asynPortDriver` (`GalilRioDriver.cpp`):** Stock Galil templates previously suffered from setpoint/readback (`RBV`) mismatches. Our custom driver issues `AQ ch,4` (`-10..+10 V` DAC mode), enforces a hard **0.0 V to 10.0 V** clamp in both EPICS records (`DRVL`/`DRVH`) and C++ for adaptive-optics safety, and polls true hardware DAC readback via Galil's `TAO n` command. |
| `smaract_picoscale15` | SmarAct PICOSCALE (`192.168.10.15:55555`) | `ALSPSD:PICOSCALE15:` (`CH1..3:POS`, `Stats1..3:`, `FFT1..3:`, `HDF5:`) | Custom rewrite in [`dream-beam/picoscale-epics-ioc`](https://github.com/dream-beam/picoscale-epics-ioc) (forked from [`allanbugyi/SMARACT_PICOSCALE_IOC`](https://github.com/allanbugyi/SMARACT_PICOSCALE_IOC), reusing vendor SmarAct SI C SDK `libsmaractsi.so.2.0.8`) | **Rewritten from scratch (`PicoScaleDriver.cpp`):** Replaced the slow, synchronous 32-bit driver (which overflowed at ±2.15 mm) with a full 64-bit (`int64_t` pm → `Float64` µm) asynchronous AreaDetector `asynNDArrayDriver` supporting >10 kHz hardware-clocked streaming (`SA_SI_StreamBuffer`), native C++ HDF5 file writing (`ophyd-async` `Flyable` compatible), live `NDStats` RMS & `NDFFT` spectra (with DC-subtracted `addr 4..6` outputs to eliminate zero-padding spectral leakage), and GUI-free optical alignment & `PerformAdjustment` calibration PVs. |
| `attocube_ids77` | Attocube IDS3010 (`192.168.10.77`, RPC `9090` / Stream `8888`) | `ALSPSD:IDS77:` (`CH1..3:POS`) | Custom driver in [`dream-beam/attocube-ids-epics-ioc`](https://github.com/dream-beam/attocube-ids-epics-ioc) | **Custom C++ `asynPortDriver`:** Combines JSON-RPC control (`9090`) + high-speed HTTP WAVE streaming (`8888`) + native HDF5 writer and `attocube-ids-ophyd-async` Python device. |
| `basler_131`, `basler_155`, `basler_161`, `basler_162`, `basler_195` | Basler GigE Vision Cameras (`192.168.10.131`, `.155`, `.161`, `.162`, `.195`) | `ALSPSD:BASLER<IP>:` (`cam1:`, `image1:`, `Stats1:`, `ROI1..4:`, `TIFF1:`, `HDF1:`, `Pva1:`) | [`areaDetector/areaDetector`](https://github.com/areaDetector/areaDetector) (`R3-14`) + [`ADGenICam`](https://github.com/areaDetector/ADGenICam) + [`ADAravis`](https://github.com/areaDetector/ADAravis) + Ubuntu `aravis` `0.8.34` | **Patched (`ADCore` for Ubuntu 26.04):** Replaced deprecated `xmlGetGlobalState()->xmlFree(...)` with `xmlFree(...)` in `NDFileHDF5LayoutXML.cpp` for `libxml2` 2.13+ compatibility on Ubuntu 26.04. Extracted Ubuntu's `libaravis-0.8` + `arv-tool-0.8` into `support/aravis-sysroot` and auto-sized `NELEMENTS`/`EPICS_CA_MAX_ARRAY_BYTES` per sensor (up to 24.5 MP). |
| `thorlabs_kbd28253462`, `thorlabs_kim74000952` (+ `TDC001`, `KDC101`, etc.) | Thorlabs KBD101 (`28253462`, DDS100 stage), KIM001 (`74000952`) via USB | `ALSPSD:KBD28253462:`, `ALSPSD:KIM74000952:` | [`infn-epics/thorlabs-apt-motor`](https://github.com/infn-epics/thorlabs-apt-motor) | **Patched (`patches/thorlabs-apt-motor-kbd101.patch`):** (1) Upstream hardcoded the brushed DC `KDC101` timebase (`T = 341.33 µs`), which caused brushless `KBD101`/`BBD10x`/`TBD001` controllers to run at erroneous speeds and fail readback verification; added exact brushless `T = 102.4 µs` scaling (`velScale = 6.7108864`, `accScale = 0.000687195`) and `±2` count quantization tolerance. (2) Added `MGMSG_MOT_REQ_STAGEAXISPARAMS` (`0x04F1`/`0x04F2`) EEPROM query to auto-detect stage model & counts/mm (`DDS100` → `2000 cnt/mm` → `MRES = 0.0005 mm`). (3) Handled `KIM001` reporting `numChannels=4` in firmware despite having 1 physical channel. |

---

### Ubuntu 26.04 LTS (`synApps` R6-3 & EPICS Base R7.0.10) Build Substitutions
`install_synapps_ubuntu2604.sh` automatically handles package and compiler breaking changes in Ubuntu 26.04 (GCC 15 / glibc 2.43):
- `libpcre3-dev` (removed in Ubuntu 26.04) → replaced with `libpcre2-dev` (`StreamDevice` configured accordingly).
- SunRPC removed from `glibc` → linked `asyn` against `libtirpc-dev` (`TIRPC=YES`) + `rpcsvc-proto`.
- `x11proto-print-dev` / `libnet-dev` → replaced with `x11proto-dev` and `libnet1-dev` + `libpcap-dev`.
- GCC 15 defaults to `-std=gnu23` (strict K&R prototypes) → applies `-std=gnu17` where needed in legacy synApps C modules (`ipac`, `sscan`, `ADCore` `libxml2`).

---

## 4. Useful Terminal Commands & Diagnostics

### Inspecting & Driving Devices from Terminal

```bash
# Source environment first
source ~/epics/epics_env.sh

# 1. Read motor positions & interferometer channels
caget ALSPSD:ESP32:motor1.RBV ALSPSD:KBD28253462:motor1.RBV ALSPSD:KIM74000952:motor1.RBV
caget -f 6 ALSPSD:PICOSCALE15:CH1:POS ALSPSD:PICOSCALE15:CH2:POS

# 2. Move a motor and wait (-c) until motion completes
caput -c -w 30 ALSPSD:KBD28253462:motor1 10.0

# 3. Monitor a PV live with timestamps
camonitor ALSPSD:PICOSCALE15:CH2:POS

# 4. Trigger a single frame on a Basler camera and inspect image stats
caput ALSPSD:BASLER195:cam1:ImageMode "Single"
caput -c -w 5 ALSPSD:BASLER195:cam1:Acquire 1
caget ALSPSD:BASLER195:cam1:Model_RBV ALSPSD:BASLER195:cam1:ArrayCounter_RBV ALSPSD:BASLER195:Stats1:MeanValue_RBV

# 5. List every PV hosted by a specific IOC (without attaching to its console)
grep -h 'record(' ~/epics/iocs/smaract_picoscale15/db/*.db
```

### Auditing Host Network & Kernel Buffers (GigE Vision Cameras)
Running 4+ high-resolution GigE Vision cameras over UDP benefits from enlarged Linux socket receive buffers (`net.core.rmem_max = 33554432`) and `vm.max_map_count >= 262144` for Elasticsearch:

```bash
# Read-only check (no sudo required)
~/epics/tune_host_ubuntu2604.sh --check

# Apply persistent sysctl / NIC / UFW tuning
sudo ~/epics/tune_host_ubuntu2604.sh
```

---

## 5. Deploying on a Brand-New Ubuntu 26.04 Computer

To replicate this entire EPICS installation from scratch on a new Ubuntu 26.04 LTS machine:

```bash
# 1. Copy feather-epics scripts into ~/epics
mkdir -p ~/epics
cp -r /path/to/feather/feather-epics/* ~/epics/

# 2. Install Thorlabs USB udev rules (once)
sudo cp ~/epics/99-thorlabs-apt.rules /etc/udev/rules.d/
sudo udevadm control --reload-rules && sudo udevadm trigger

# 3. Run full turnkey deployment (APT deps -> host tuning -> EPICS Base -> synApps -> IOCs -> Archiver & ChannelFinder -> start all)
cd ~/epics
./deploy_new_machine_ubuntu2604.sh --start-all
```

*(Pass `--dry-run` first to preview every stage, or `--skip-services` if you only want EPICS Base + synApps + hardware IOCs without Archiver/ChannelFinder.)*

---

## 6. Files in `feather-epics/`

| File | Purpose |
| :--- | :--- |
| `deploy_new_machine_ubuntu2604.sh` | End-to-end 8-stage bootstrap script for a brand-new Ubuntu 26.04 LTS host. |
| `tune_host_ubuntu2604.sh` | Audits (`--check`) or applies Linux kernel UDP buffer, NIC, and UFW tuning for GigE Vision & Elasticsearch. |
| `install_synapps_ubuntu2604.sh` | Clones, patches, and compiles EPICS synApps R6-3 + AreaDetector R3-14 (`ADGenICam`, `ADAravis`) for Ubuntu 26.04. |
| `install_iocs_ubuntu2604.sh` | Downloads upstream drivers, applies patches, and builds all ALS-PSD hardware IOCs (`--list`, `--only <ioc>`). |
| `install_services_ubuntu2604.sh` | User-space installer for Adoptium JDK 25, Tomcat 11, Archiver Appliance 2.5.0, Elasticsearch 8.18.0, and ChannelFinder 5.2.1. |
| `epics_env.sh` | Shell environment setup (`PATH`, `LD_LIBRARY_PATH`, subnet broadcast CA variables, `80 MB` max array bytes). |
| `start_all_iocs.sh` | Background IOC process manager (`start`, `stop`, `restart`, `status`, `logs`, `attach`). |
| `start_all_services.sh` | Background service manager for Elasticsearch, Archiver Appliance, and ChannelFinder (`start`, `stop`, `restart`, `status`, `logs`). |
| `launch_services_desktop.sh` | Wrapper script used by the Ubuntu desktop `.desktop` icon to launch/check services with desktop notifications. |
| `sync_pvs_to_channelfinder.py` | Registers IOC PVs & metadata tags in ChannelFinder and optionally submits core PVs to Archiver Appliance (`--archive-core`). |
| `discover_and_build_basler_iocs.sh` | Auto-discovers Ethernet Basler GigE cameras (`arv-tool-0.8`) and builds/starts `ALSPSD:BASLER<IP>:` IOCs. |
| `discover_and_build_thorlabs_iocs.sh` | Auto-discovers USB Thorlabs APT controllers (`/dev/serial/by-id`) and builds/starts `ALSPSD:<MOD><SN>:` IOCs. |
| `create_thorlabs_kbd_ioc.sh` | Helper to generate a single Thorlabs `KBD101` IOC with custom `--serial`, `--mres`, `--egu`, and `--desc`. |
| `99-thorlabs-apt.rules` | Linux `udev` rules binding FTDI `0403:faf0` Thorlabs APT controllers to `ftdi_sio` with non-root permissions. |
| `patches/thorlabs-apt-motor-kbd101.patch` | C++ patch for `infn-epics/thorlabs-apt-motor` adding `KBD101`/`BBD10x` `102.4 µs` velocity scaling & stage EEPROM readback. |
