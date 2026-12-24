# Feather — PandABox EPICS Control & Laser Modulation (`192.168.10.180`)

EPICS Channel Access (`pyepics` / `ophyd`) setup, ~10 Hz `0–5 V` laser modulation workflows, and FPGA duty-cycle loopback monitoring for the PandABox at **`192.168.10.180`** (connected on instrument subnet `192.168.10.205`).

![10 Hz PWM Laser Modulation & Physical TTLIN1 Loopback](./assets/pandabox_10hz_loopback.png)

---

## Directory Contents

| File / Folder | Purpose |
| :--- | :--- |
| `pandabox_epics_laser_modulation.ipynb` | Main Jupyter notebook (`base` Anaconda kernel) demonstrating live EPICS connection, layout inspection/restore, ~10 Hz `0–5 V` laser modulation, `TTLIN1` loopback voltage plotting, and an `ophyd.Device` (`PandALaserModulator`) for Bluesky plans. |
| `start_panda_ioc.py` / `start_panda_ioc.ps1` | Local EPICS Soft IOC launcher wrapping `pandablocks-ioc` (`PANDA:` PV prefix, 100 Hz poll rate) with Windows compatibility fixes (`os.pathconf` shim and >39-char `*IDN?` rootfs string trimming). |
| `setup_ioc_venv.ps1` / `requirements-ioc.txt` | One-command builder for `.ioc-venv` (isolates `pandablocks-ioc`'s `numpy<2` requirement so the `base` Anaconda environment stays untouched). |
| `backups/Damon_English__test_Sept_2026_backup.sav` | Full 820-line state backup of the PandABox's saved `Damon_English__test_Sept_2026` layout. |
| `assets/pandabox_10hz_loopback.png` | Measured 10 Hz `0–5 V` PWM sine modulation outgoing reference vs. physical front-panel `TTLOUT1` → `TTLIN1` loopback readback over EPICS. |

---

## Quick Start

1. **(First time only, if `.ioc-venv` is missing)** Build the Soft IOC virtual environment:
   ```powershell
   .\setup_ioc_venv.ps1
   ```
2. **Open `pandabox_epics_laser_modulation.ipynb`** using the **`base`** Python kernel (`C:\Users\admin\anaconda3\python.exe`).
   * **Cell 1** checks `PANDA:SYSTEM:HEALTH` and automatically launches `start_panda_ioc.py` in the background if the Soft IOC is not already running.
   * Alternatively, run `.\start_panda_ioc.ps1` in a dedicated PowerShell terminal to keep the `PANDA:` Soft IOC running across notebook restarts.

---

## Architecture & Hardware Notes

### 1. How EPICS Connects to the PandABox
* **Onboard services (`192.168.10.180`):**
  * Port **`8888`**: `PandABlocks-server` ASCII control socket.
  * Port **`8889`**: `PandABlocks-server` binary `PCAP` data stream.
  * Port **`80` / `8008`**: Web landing page (`http://192.168.10.180/`) and Malcolm Web GUI (`http://192.168.10.180:8008/gui/PANDA/layout`).
* **EPICS Soft IOC (`localhost:5064`):**
  * PandABox does not run an onboard Channel Access server on port `5064`. Instead, `start_panda_ioc.py` connects to `192.168.10.180:8888`, dynamically introspects all FPGA blocks, and serves `PANDA:<BLOCK>:<FIELD>` PVs over EPICS Channel Access at **100 Hz** (`--poll-period 0.01`).
  * No Web GUI interaction is required: block wiring (e.g., `epics.caput("PANDA:TTLOUT1:VAL", "CLOCK1.OUT")`), timing parameters, and enables are all standard EPICS PVs.
  * **Import order note:** In notebooks mixing `pyepics` and `ophyd`, always `import ophyd` *before* calling `epics.caget()` so `ophyd`'s `PyepicsShimPV` cache is registered first.

### 2. Digital TTL vs. Analog `0–5 V` Laser Modulation
* This PandABox runs firmware **`panda-fpga-pandabox-no-fmc-poslut-nosfp`** (`4.1.0C69`) — **no FMC analog DAC or ADC mezzanine card** is currently installed.
* Front-panel outputs `TTLOUT1`–`TTLOUT10` are **digital `0.0 V` / `5.0 V` TTL drivers** (`IO_5V0 = 5.01 V`), and `TTLIN1`–`TTLIN6` are **digital `5 V` TTL inputs** (`High-Z` or `50-Ohm` selectable via `PANDA:TTLIN1:TERM`).
* Depending on what your laser modulation input expects:
  1. **10 Hz `0–5 V` Digital / Variable-Duty Pulse:** Route `CLOCK1.OUT` → `TTLOUT1.VAL` via EPICS with `PANDA:CLOCK1:PERIOD = 0.1` s and `PANDA:CLOCK1:WIDTH = 0.05` s (or any duty cycle). Hardware-timed with 8 ns resolution and zero network jitter.
  2. **Smooth Continuous `0–5 V` Analog Waveform at 10 Hz (PWM + RC Filter):** Run `CLOCK1` at **50 kHz** (`PERIOD = 20 µs`) and stream 10 Hz updates to `PANDA:CLOCK1:WIDTH` (`0`–`20 µs` $\leftrightarrow$ `0`–`5 V`). Place a simple passive RC low-pass filter inline before the laser's analog input (e.g., $R = 1\text{ k}\Omega, C = 1\text{ }\mu\text{F} \Rightarrow f_c \approx 159\text{ Hz}$).
     * *PandA `CLOCK` quirk handled in code:* Setting `CLOCK1:WIDTH = 0` defaults to a 50% square wave (`2.5 V`), so `set_pwm_analog_voltage_epics()` gates `PANDA:CLOCK1:ENABLE = "ZERO"` whenever the target voltage is `< 1` tick (`8 ns`).

### 3. Loopback Monitoring ("Tricking" `TTLIN1` into a `0–5 V` Voltmeter)
Even without an analog input card, you can monitor the `0–5 V` PWM signal by jumpering **`TTLOUT1` → `TTLIN1`** (*before* any RC filter, with `PANDA:TTLIN1:TERM = "High-Z"`):
* `CLOCK2` generates a **10 MHz** reference tick (`0.1 µs`), divided by `DIV1` (`50,000`) to form an exact **200 Hz (`5 ms`)** synchronous window.
* `LUT1` (`FUNC = "A&B"`) gates the 10 MHz ticks while `TTLIN1.VAL` is HIGH, `COUNTER2` accumulates them, and `FILTER1` (`MODE = "difference"`, `SCALE = 0.0001`, `UNITS = "V"`) publishes the live `0.000–5.000 V` equivalent voltage directly to **`PANDA:FILTER1:OUT:SCALED`**.
* **Parallel laser loading note:** Because `TTLIN1` is a digital threshold detector (~2.0 V logic-HIGH threshold), teeing in a low-impedance (50 Ω) or unpowered/clamped laser analog input can pull pulse peaks below ~2.0 V, causing `TTLIN1` to read `0.00 V`. With a high-impedance ($\ge 2\text{ k}\Omega$, powered) analog modulation input, `TTLIN1` tracks the full `0–5 V` duty cycle.

### 4. Saved Layouts (`Damon_English__test_Sept_2026`)
* Saved Web GUI designs live in the onboard **Malcolm** service (`ws://192.168.10.180:8008/ws`, attribute `PANDA.design`) rather than port `8888`.
* `Damon_English__test_Sept_2026` remains saved on the PandABox (`choices` list on port `8008`) and is also backed up locally in `backups/Damon_English__test_Sept_2026_backup.sav` (restorable anytime via Section 5 of the notebook).
