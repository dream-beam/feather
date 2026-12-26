# Feather Finch — ALS-PSD Optics & Camera Web GUI

Web-based beamline/optics control GUI built on [`@blueskyproject/finch`](https://github.com/bluesky/finch) (`v0.1.14`) and an `ophyd-websocket`-compatible FastAPI backend wired to the ALS-PSD (`ALSPSD:`) EPICS7 stack.

## Features

1. **Workbench Tab (`/-/workbench`)**
   - **Thorlabs KBD101 Brushless Motor Jog & Absolute Control** (`ALSPSD:KBD28253462:motor1` by default, plus dropdown/custom PV selector for `KIM74000952`, `ESP32`, etc.) using Finch's `DeviceControllerBox`, preset step-size jogger (`0.01`–`5.0 mm`), live `.RBV` / `.DMOV` / limit indicators, and immediate `.STOP` button.
   - **Live Camera Stream & AreaDetector Controls** (`ALSPSD:BASLER162` by default, with dropdown + custom prefix input for switching to USB or other GigE cameras) using Finch's `CameraContainer`.
2. **Web MEDM / Phoebus Screens Tab (`/-/medm`)**
   - Uses Finch's `ReactEDM` component (from [`bluesky/finch#13`](https://github.com/bluesky/finch/pull/13)) with multi-colon `ALSPSD:` macro support and local `~/epics/support` `.adl` serving (`3,504` indexed `.adl` screens).
   - 1-click presets for **Basler 162 `ADBase.adl`**, **`aravisCamera.adl`**, **`NDStats.adl`**, and **Thorlabs KBD `motorx.adl` / `motorx_all.adl`**, plus custom `.adl`/`.bob` loader.
3. **Phone / Simple View Tab (`/-/mobile` or `/phone`)**
   - Mobile-first interface modeled after the ALS 5.3.1 mobile prototype:
     - Live camera viewport with toggleable center alignment crosshair (`+`)
     - **`Jog Translate`** | **`Jog Aux / KIM`** | **`Absolute`** segmented tabs with circular D-pad, `Step size` control, and **`Start` / `Stop`** controls
     - **`Save position`** and **`Return to position`** footer with the **`"Return to safe position?"`** confirmation modal
4. **Beamline Tab (`/-/beamline`)**
   - 3D view of a syned / shadow4 beamline ([`src/beamline-renderer`](src/beamline-renderer/README.md)), shown here with ALS 5.3.1
   - Follows the `ALS531S4:DOF:*` PVs of `als531_shadow4_ioc.py` (dream-beam/nabla) when that IOC is reachable; elements are marked `Disconnected` otherwise
5. **COSMIC Tab (`/-/cosmic`)**
   - ALS-U 7.0.1 from its shadow4 model, with pre-mirror and grating angles linked by the VIA-VLS relations, photon energy and bandwidth sliders, and the dispersed beam. No PVs

## Quick Start

```bash
cd ~/python/feather/feather-finch
chmod +x start_feather_finch.sh
./start_feather_finch.sh start
```

Check status or stop:

```bash
./start_feather_finch.sh status
./start_feather_finch.sh stop
```

### URLs
- **Workbench:** `http://localhost:5173/-/workbench`
- **Web MEDM (`ADBase.adl` / `motorx.adl`):** `http://localhost:5173/-/medm`
- **Phone / Simplified View:** `http://<host-ip>:5173/-/mobile` (works directly from a phone on the lab subnet; backend URL resolves dynamically from `window.location.hostname`)
