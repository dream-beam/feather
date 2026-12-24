#!/usr/bin/env python3
"""
Feather Finch Backend — ophyd-websocket compatible FastAPI server for ALS-PSD EPICS.

Endpoints (default port 8001, base path /api/v1):
  - WS  /api/v1/pv-socket       Live EPICS PV subscribe / set / metadata (Finch useOphydPVSocket)
  - WS  /api/v1/camera-socket   Live AreaDetector JPEG frame stream (Finch CameraCanvas)
  - GET /api/v1/health          Backend & EPICS environment health check
  - GET /api/v1/devices/catalog Auto-discovered ALSPSD motor & camera presets
  - GET /api/v1/adl             List indexed local MEDM (.adl) files
  - GET /api/v1/adl/{file_name} Serve MEDM (.adl) / Phoebus (.bob) screen text
"""

from __future__ import annotations

import asyncio
import ctypes
import io
import json
import logging
import os
import re
import time
import urllib.request
from pathlib import Path
from typing import Any

import numpy as np
import uvicorn
from fastapi import APIRouter, FastAPI, HTTPException, WebSocket, WebSocketDisconnect
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import PlainTextResponse
from ophyd import EpicsSignal, EpicsSignalRO
from PIL import Image, ImageDraw

logging.basicConfig(
    level=os.environ.get("LOG_LEVEL", "INFO").upper(),
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
)
logger = logging.getLogger("feather-finch-backend")

EPICS_ROOT = Path(os.environ.get("EPICS_ROOT", Path.home() / "epics"))
MAX_STREAM_DIMENSION = int(os.environ.get("CAMERA_MAX_DIMENSION", "1368"))
JPEG_QUALITY = int(os.environ.get("CAMERA_JPEG_QUALITY", "85"))


def to_jsonable(obj: Any) -> Any:
    """Convert numpy scalars/arrays and non-serializable objects into plain JSON types."""
    if obj is None or isinstance(obj, (bool, int, float, str)):
        return obj
    if isinstance(obj, np.generic):
        val = obj.item()
        if isinstance(val, float) and (np.isnan(val) or np.isinf(val)):
            return None
        return val
    if isinstance(obj, float) and (np.isnan(obj) or np.isinf(obj)):
        return None
    if isinstance(obj, ctypes.Array):
        try:
            return bytes(obj).split(b"\x00", 1)[0].decode("utf-8", errors="replace")
        except Exception:
            return ""
    if isinstance(obj, (bytes, bytearray)):
        return bytes(obj).split(b"\x00", 1)[0].decode("utf-8", errors="replace")
    if isinstance(obj, np.ndarray):
        if obj.ndim == 1 and obj.dtype.kind in ("i", "u") and obj.size <= 512:
            cleaned = obj[obj != 0]
            if cleaned.size > 0 and np.all((cleaned >= 32) & (cleaned <= 126)):
                return "".join(chr(int(c)) for c in cleaned)
        if obj.size <= 2048:
            return [to_jsonable(x) for x in obj.tolist()]
        return None
    if isinstance(obj, (list, tuple)):
        return [to_jsonable(x) for x in obj]
    if isinstance(obj, dict):
        return {str(k): to_jsonable(v) for k, v in obj.items()}
    return str(obj)


# ---------------------------------------------------------------------------
# Local MEDM (.adl) / Phoebus (.bob) index + GitHub fallback cache
# ---------------------------------------------------------------------------
ADL_INDEX: dict[str, Path] = {}
REMOTE_UI_CACHE: dict[str, str] = {}


def build_adl_index() -> dict[str, Path]:
    index: dict[str, Path] = {}
    search_roots = [
        EPICS_ROOT / "support",
        Path(__file__).resolve().parent.parent / "public" / "adl",
    ]
    for root in search_roots:
        if not root.exists():
            continue
        for ext in ("*.adl", "*.bob"):
            for p in root.rglob(ext):
                # Prefer first match (or ADCore / motor-R7-4 main op/adl)
                if p.name not in index or "ADCore" in str(p) or "motorApp" in str(p):
                    index[p.name] = p
    return index


ADL_INDEX = build_adl_index()
logger.info("Indexed %d local MEDM/Bob screen files from %s", len(ADL_INDEX), EPICS_ROOT)


def fetch_remote_ui_file(file_name: str) -> str | None:
    base_name = Path(file_name).name
    if base_name in REMOTE_UI_CACHE:
        return REMOTE_UI_CACHE[base_name]

    ext = base_name.rsplit(".", 1)[-1].upper() if "." in base_name else "ADL"
    repo = f"ReactEDM_{ext}_files"
    candidates = [
        f"https://raw.githubusercontent.com/als-computing/{repo}/main/{base_name}",
        f"https://raw.githubusercontent.com/als-computing/{repo}/main/synapps/adls/{base_name}",
    ]
    for url in candidates:
        try:
            with urllib.request.urlopen(url, timeout=5) as resp:
                if resp.status == 200:
                    text = resp.read().decode("utf-8", errors="replace")
                    REMOTE_UI_CACHE[base_name] = text
                    return text
        except Exception:
            continue
    return None


# ---------------------------------------------------------------------------
# Auto-discover ALSPSD Motor & Camera IOCs from ~/epics/iocs
# ---------------------------------------------------------------------------
def discover_alspsd_catalog() -> dict[str, list[dict[str, str]]]:
    motors: list[dict[str, str]] = []
    cameras: list[dict[str, str]] = []

    iocs_dir = EPICS_ROOT / "iocs"
    if iocs_dir.exists():
        for ioc_dir in sorted(iocs_dir.iterdir()):
            if not ioc_dir.is_dir():
                continue
            name = ioc_dir.name
            st_candidates = list(ioc_dir.glob("iocBoot/*/st.cmd"))
            st_text = st_candidates[0].read_text(errors="ignore") if st_candidates else ""

            if name.startswith("thorlabs_"):
                m_pref = re.search(r'epicsEnvSet\("P",\s*"([^"]+)"\)', st_text)
                prefix = m_pref.group(1) if m_pref else f"ALSPSD:{name.replace('thorlabs_', '').upper()}:"
                pv = f"{prefix}motor1"
                is_kbd = "kbd" in name.lower()
                label = f"Thorlabs {'KBD101' if is_kbd else 'APT'} ({pv})"
                motors.insert(0 if is_kbd else len(motors), {
                    "id": name,
                    "label": label,
                    "pv": pv,
                    "prefix": prefix,
                    "motor": "motor1",
                    "stopPv": f"{prefix}motor1.STOP",
                    "allStopPv": f"{prefix}allstop",
                })
            elif name.startswith("newport_esp"):
                m_pref = re.search(r'epicsEnvSet\("P",\s*"([^"]+)"\)', st_text)
                prefix = m_pref.group(1) if m_pref else "ALSPSD:ESP32:"
                for idx in (1, 2, 3):
                    motors.append({
                        "id": f"{name}_m{idx}",
                        "label": f"Newport ESP302 Axis {idx} ({prefix}motor{idx})",
                        "pv": f"{prefix}motor{idx}",
                        "prefix": prefix,
                        "motor": f"motor{idx}",
                        "stopPv": f"{prefix}motor{idx}.STOP",
                        "allStopPv": f"{prefix}allstop",
                    })
            elif name.startswith("basler_"):
                m_pref = re.search(r'epicsEnvSet\("PREFIX",\s*"([^"]+)"\)', st_text)
                raw_prefix = m_pref.group(1) if m_pref else f"ALSPSD:{name.replace('_', '').upper()}:"
                clean_prefix = raw_prefix.rstrip(":")
                m_model = re.search(r"Model\s*:\s*([^\n\r]+)", st_text)
                model_desc = m_model.group(1).strip() if m_model else name
                is_162 = "162" in name
                cameras.insert(0 if is_162 else len(cameras), {
                    "id": name,
                    "label": f"Basler {name.split('_')[-1]} — {model_desc}",
                    "prefix": clean_prefix,
                    "imagePv": f"{clean_prefix}:image1:ArrayData",
                })

    if not motors:
        motors.append({
            "id": "thorlabs_kbd28253462",
            "label": "Thorlabs KBD101 (ALSPSD:KBD28253462:motor1)",
            "pv": "ALSPSD:KBD28253462:motor1",
            "prefix": "ALSPSD:KBD28253462:",
            "motor": "motor1",
            "stopPv": "ALSPSD:KBD28253462:motor1.STOP",
            "allStopPv": "ALSPSD:KBD28253462:allstop",
        })
    if not cameras:
        cameras.append({
            "id": "basler_162",
            "label": "Basler 162 (ALSPSD:BASLER162)",
            "prefix": "ALSPSD:BASLER162",
            "imagePv": "ALSPSD:BASLER162:image1:ArrayData",
        })

    return {"motors": motors, "cameras": cameras}


# ---------------------------------------------------------------------------
# FastAPI Router (/api/v1)
# ---------------------------------------------------------------------------
api_router = APIRouter(prefix="/api/v1")


@api_router.get("/health")
async def health_check():
    return {
        "status": "ok",
        "epics_ca_addr_list": os.environ.get("EPICS_CA_ADDR_LIST", ""),
        "epics_ca_auto_addr_list": os.environ.get("EPICS_CA_AUTO_ADDR_LIST", ""),
        "epics_ca_max_array_bytes": os.environ.get("EPICS_CA_MAX_ARRAY_BYTES", ""),
        "local_adl_count": len(ADL_INDEX),
    }


@api_router.get("/devices/catalog")
async def get_devices_catalog():
    return discover_alspsd_catalog()


@api_router.get("/adl")
async def list_adl_files():
    return {"files": sorted(ADL_INDEX.keys())}


@api_router.get("/adl/{file_name:path}", response_class=PlainTextResponse)
async def get_adl_file(file_name: str):
    base_name = Path(file_name).name
    local_path = ADL_INDEX.get(base_name)
    if local_path and local_path.exists():
        return local_path.read_text(encoding="utf-8", errors="replace")

    remote_text = await asyncio.to_thread(fetch_remote_ui_file, base_name)
    if remote_text is not None:
        return remote_text

    raise HTTPException(status_code=404, detail=f"Screen file '{base_name}' not found")


# ---------------------------------------------------------------------------
# PV WebSocket (/api/v1/pv-socket) — compatible with Finch useOphydPVSocket
# ---------------------------------------------------------------------------
@api_router.websocket("/pv-socket")
async def pv_socket_endpoint(websocket: WebSocket):
    await websocket.accept()
    loop = asyncio.get_running_loop()
    subscriptions: dict[str, tuple[EpicsSignal | EpicsSignalRO, list[int]]] = {}
    closed = False

    def safe_send_json(payload: dict[str, Any]) -> None:
        if closed:
            return
        clean_payload = to_jsonable(payload)
        try:
            asyncio.run_coroutine_threadsafe(websocket.send_json(clean_payload), loop)
        except Exception:
            pass

    def attach_signal(pv_name: str, signal: EpicsSignal | EpicsSignalRO) -> list[int]:
        def on_meta(**kwargs: Any) -> None:
            msg = {k: v for k, v in kwargs.items() if k != "obj"}
            msg["obj"] = pv_name
            msg["pv"] = pv_name
            msg["sub_type"] = "meta"
            safe_send_json(msg)

        def on_value(value: Any = None, timestamp: float | None = None, **kwargs: Any) -> None:
            val = to_jsonable(value)
            safe_send_json({
                "pv": pv_name,
                "value": val,
                "timestamp": timestamp if timestamp is not None else time.time(),
                "connected": bool(signal.connected),
                "read_access": bool(signal.read_access),
                "write_access": bool(signal.write_access),
            })

        cid_meta = signal.subscribe(on_meta, event_type="meta")
        cid_val = signal.subscribe(on_value, event_type="value")
        return [cid_meta, cid_val]

    def parse_set_value(raw_val: Any, signal: EpicsSignal | EpicsSignalRO) -> Any:
        if isinstance(raw_val, (int, float)):
            return raw_val
        if isinstance(raw_val, bool):
            return int(raw_val)
        if isinstance(raw_val, str):
            stripped = raw_val.strip()
            # Check enum strings first if exact match
            enum_strs = getattr(signal, "enum_strs", None)
            if enum_strs and stripped in enum_strs:
                return list(enum_strs).index(stripped)
            try:
                if "." in stripped or "e" in stripped.lower():
                    return float(stripped)
                return int(stripped)
            except ValueError:
                return raw_val
        return raw_val

    try:
        while True:
            raw_text = await websocket.receive_text()
            try:
                data = json.loads(raw_text)
            except json.JSONDecodeError:
                await websocket.send_json({"error": "Invalid JSON format"})
                continue

            action = data.get("action")
            if action in ("subscribe", "subscribeSafely", "subscribeReadOnly"):
                pv_name = (data.get("pv") or "").strip()
                if not pv_name:
                    continue
                if pv_name in subscriptions:
                    continue

                read_only = action == "subscribeReadOnly"
                require_conn = action == "subscribeSafely"
                try:
                    sig_cls = EpicsSignalRO if read_only else EpicsSignal
                    sig = sig_cls(pv_name, name=pv_name)
                    if require_conn:
                        await asyncio.to_thread(sig.wait_for_connection, timeout=2.0)
                    cids = await asyncio.to_thread(attach_signal, pv_name, sig)
                    subscriptions[pv_name] = (sig, cids)
                    await websocket.send_json({"message": f"Subscribed to {pv_name}"})
                except Exception as exc:
                    logger.warning("Failed subscribing to %s: %s", pv_name, exc)
                    await websocket.send_json({"connected": False, "pv": pv_name, "error": str(exc)})

            elif action == "unsubscribe":
                pv_name = (data.get("pv") or "").strip()
                entry = subscriptions.pop(pv_name, None)
                if entry is not None:
                    sig, cids = entry
                    for cid in cids:
                        try:
                            sig.unsubscribe(cid)
                        except Exception:
                            pass
                    await websocket.send_json({"message": f"Unsubscribed from {pv_name}"})

            elif action == "refresh":
                for pv_name, (sig, _) in list(subscriptions.items()):
                    if sig.connected:
                        try:
                            val = await asyncio.to_thread(sig.get)
                            safe_send_json({
                                "pv": pv_name,
                                "value": to_jsonable(val),
                                "timestamp": time.time(),
                                "connected": True,
                                "read_access": bool(sig.read_access),
                                "write_access": bool(sig.write_access),
                            })
                        except Exception:
                            pass
                await websocket.send_json({"message": "Refreshed all PVs"})

            elif action == "set":
                pv_name = (data.get("pv") or "").strip()
                if not pv_name:
                    await websocket.send_json({"error": "No PV specified"})
                    continue
                entry = subscriptions.get(pv_name)
                if entry is None:
                    # Auto-create signal on demand so one-shot writes (e.g. .STOP / .TWF) always succeed
                    sig = EpicsSignal(pv_name, name=pv_name)
                    await asyncio.to_thread(sig.wait_for_connection, timeout=2.0)
                    cids = await asyncio.to_thread(attach_signal, pv_name, sig)
                    subscriptions[pv_name] = (sig, cids)
                else:
                    sig = entry[0]

                if not sig.connected:
                    await websocket.send_json({"error": f"PV {pv_name} is not connected"})
                    continue
                if not sig.write_access:
                    await websocket.send_json({"error": f"Write access disabled for {pv_name}"})
                    continue

                value = parse_set_value(data.get("value"), sig)
                if isinstance(value, (int, float)):
                    low_lim = getattr(sig, "low_limit", None)
                    high_lim = getattr(sig, "high_limit", None)
                    if (
                        low_lim is not None
                        and high_lim is not None
                        and low_lim != high_lim
                        and not pv_name.endswith((".STOP", ".TWF", ".TWR"))
                    ):
                        if value < low_lim or value > high_lim:
                            await websocket.send_json({
                                "error": f"Value {value} outside limits [{low_lim}, {high_lim}] for {pv_name}"
                            })
                            continue

                try:
                    # Non-blocking put so physical motor moves stream .RBV smoothly and allow instant STOP
                    await asyncio.to_thread(sig.put, value, wait=False)
                except Exception as exc:
                    await websocket.send_json({"error": f"Could not set {pv_name} to {value}: {exc}"})
            else:
                await websocket.send_json({"error": f"Unsupported action: {action}"})

    except WebSocketDisconnect:
        pass
    except Exception as exc:
        logger.debug("PV socket closed: %s", exc)
    finally:
        closed = True
        for _, (sig, cids) in list(subscriptions.items()):
            for cid in cids:
                try:
                    sig.unsubscribe(cid)
                except Exception:
                    pass
        subscriptions.clear()


# ---------------------------------------------------------------------------
# Camera WebSocket (/api/v1/camera-socket) — compatible with Finch CameraCanvas
# ---------------------------------------------------------------------------
COLOR_MODES = ["Mono", "RGB1", "RGB2", "RGB3"]
DATA_TYPES = [
    "Int8", "UInt8", "Int16", "UInt16",
    "Int32", "UInt32", "Int64", "UInt64",
    "Float32", "Float64",
]


def extract_detector_prefix(image_array_pv: str) -> str:
    """Extract AreaDetector base prefix preserving internal colons (e.g. ALSPSD:BASLER162)."""
    for marker in (":image1:", ":Pva1:", ":ROI1:", ":Trans1:", ":Proc1:"):
        if marker in image_array_pv:
            return image_array_pv.split(marker)[0]
    parts = image_array_pv.split(":")
    if len(parts) >= 3:
        return ":".join(parts[:-2])
    return parts[0]


def make_placeholder_jpeg(message: str, width: int = 640, height: int = 426) -> bytes:
    img = Image.new("L", (width, height), color=28)
    draw = ImageDraw.Draw(img)
    cx, cy = width // 2, height // 2
    draw.line((cx - 24, cy, cx + 24, cy), fill=95, width=1)
    draw.line((cx, cy - 24, cx, cy + 24), fill=95, width=1)
    draw.text((24, height - 34), message, fill=190)
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=82)
    return buf.getvalue()


def encode_frame_jpeg(
    raw_array: Any,
    width: int,
    height: int,
    color_mode: str,
    data_type: str,
    use_log: bool,
) -> bytes | None:
    if raw_array is None:
        return make_placeholder_jpeg("No frame in image1:ArrayData yet - click Acquire to capture")

    arr = np.asarray(raw_array)
    if arr.size == 0 or width <= 0 or height <= 0:
        return make_placeholder_jpeg("Camera idle (0 px in buffer) - click Acquire to capture")

    # Handle unsigned 16-bit carried in EPICS SHORT (int16) waveform records
    if arr.dtype == np.int16 and data_type == "UInt16":
        arr = arr.view(np.uint16)
    elif arr.dtype == np.int8 and data_type == "UInt8":
        arr = arr.view(np.uint8)

    # Reshape + fast 2D stride decimation BEFORE expensive float/log math on 20 MP arrays
    if color_mode == "Mono":
        expected = width * height
        if arr.size < expected:
            return make_placeholder_jpeg(f"Frame size mismatch ({arr.size} < {width}x{height})")
        frame = arr[:expected].reshape((height, width))
        step = max(1, int(np.ceil(max(width, height) / MAX_STREAM_DIMENSION)))
        if step > 1:
            frame = frame[::step, ::step]
        pil_mode = "L"
    elif color_mode == "RGB1":
        expected = width * height * 3
        if arr.size < expected:
            return None
        frame = arr[:expected].reshape((height, width, 3))
        step = max(1, int(np.ceil(max(width, height) / MAX_STREAM_DIMENSION)))
        if step > 1:
            frame = frame[::step, ::step, :]
        pil_mode = "RGB"
    elif color_mode == "RGB2":
        expected = width * height * 3
        if arr.size < expected:
            return None
        rows = arr[:expected].reshape((height, width * 3))
        frame = np.stack((rows[:, :width], rows[:, width:2 * width], rows[:, 2 * width:3 * width]), axis=-1)
        step = max(1, int(np.ceil(max(width, height) / MAX_STREAM_DIMENSION)))
        if step > 1:
            frame = frame[::step, ::step, :]
        pil_mode = "RGB"
    elif color_mode == "RGB3":
        plane = width * height
        if arr.size < plane * 3:
            return None
        frame = np.stack(
            (
                arr[:plane].reshape((height, width)),
                arr[plane:2 * plane].reshape((height, width)),
                arr[2 * plane:3 * plane].reshape((height, width)),
            ),
            axis=-1,
        )
        step = max(1, int(np.ceil(max(width, height) / MAX_STREAM_DIMENSION)))
        if step > 1:
            frame = frame[::step, ::step, :]
        pil_mode = "RGB"
    else:
        return None

    f = frame.astype(np.float32, copy=False)
    min_val = float(np.min(f))
    if min_val < 0:
        f = f - min_val

    if use_log:
        f = np.log1p(f)

    lo = float(np.min(f))
    hi = float(np.max(f))
    if hi > lo:
        norm = ((f - lo) * (255.0 / (hi - lo))).astype(np.uint8)
    else:
        norm = np.zeros(f.shape, dtype=np.uint8)

    img = Image.fromarray(norm, mode=pil_mode)
    buf = io.BytesIO()
    img.save(buf, format="JPEG", quality=JPEG_QUALITY)
    return buf.getvalue()


@api_router.websocket("/camera-socket")
async def camera_socket_endpoint(websocket: WebSocket):
    await websocket.accept()
    loop = asyncio.get_running_loop()
    use_log_norm = False  # Linear default looks much cleaner for optical lab Basler cameras; toggleable from UI
    signals_to_cleanup: list[tuple[EpicsSignalRO, int]] = []
    frame_queue: asyncio.Queue[tuple[str, Any]] = asyncio.Queue(maxsize=3)

    def push_event(kind: str, payload: Any) -> None:
        def _put() -> None:
            if frame_queue.full():
                try:
                    frame_queue.get_nowait()
                except asyncio.QueueEmpty:
                    pass
            try:
                frame_queue.put_nowait((kind, payload))
            except asyncio.QueueFull:
                pass

        loop.call_soon_threadsafe(_put)

    try:
        init_raw = await websocket.receive_text()
        init_msg = json.loads(init_raw)
        image_pv = (init_msg.get("imageArray_PV") or "ALSPSD:BASLER162:image1:ArrayData").strip()
        prefix = extract_detector_prefix(image_pv)

        pv_names = {
            "sizeX": init_msg.get("sizeX") or f"{prefix}:cam1:SizeX_RBV",
            "sizeY": init_msg.get("sizeY") or f"{prefix}:cam1:SizeY_RBV",
            "binX": init_msg.get("binX") or f"{prefix}:cam1:BinX_RBV",
            "binY": init_msg.get("binY") or f"{prefix}:cam1:BinY_RBV",
            "arrSize0": f"{prefix}:image1:ArraySize0_RBV",
            "arrSize1": f"{prefix}:image1:ArraySize1_RBV",
            "colorMode": init_msg.get("colorMode") or f"{prefix}:cam1:ColorMode_RBV",
            "dataType": init_msg.get("dataType") or f"{prefix}:cam1:DataType_RBV",
        }

        def connect_camera_signals():
            sigs: dict[str, EpicsSignalRO] = {}
            for key, pv in pv_names.items():
                s = EpicsSignalRO(pv, name=key)
                try:
                    s.wait_for_connection(timeout=2.0)
                except Exception:
                    pass
                sigs[key] = s
            arr_sig = EpicsSignalRO(image_pv, name="image_array")
            arr_sig.wait_for_connection(timeout=3.0)
            return sigs, arr_sig

        setting_sigs, array_sig = await asyncio.to_thread(connect_camera_signals)

        if not array_sig.connected:
            await websocket.send_text(json.dumps({"error": f"Camera PV {image_pv} could not connect"}))
            await websocket.close()
            return

        def read_current_settings() -> dict[str, Any]:
            arr_w = int(setting_sigs["arrSize0"].get() or 0) if setting_sigs["arrSize0"].connected else 0
            arr_h = int(setting_sigs["arrSize1"].get() or 0) if setting_sigs["arrSize1"].connected else 0
            if arr_w > 0 and arr_h > 0:
                w, h = arr_w, arr_h
            else:
                sx = int(setting_sigs["sizeX"].get() or 0) if setting_sigs["sizeX"].connected else 0
                sy = int(setting_sigs["sizeY"].get() or 0) if setting_sigs["sizeY"].connected else 0
                bx = max(1, int(setting_sigs["binX"].get() or 1)) if setting_sigs["binX"].connected else 1
                by = max(1, int(setting_sigs["binY"].get() or 1)) if setting_sigs["binY"].connected else 1
                w = max(1, sx // bx) if sx > 0 else 640
                h = max(1, sy // by) if sy > 0 else 480

            cm_sig = setting_sigs["colorMode"]
            cm_enums = getattr(cm_sig, "enum_strs", None) or COLOR_MODES
            cm_idx = int(cm_sig.get() or 0) if cm_sig.connected else 0
            color_mode = cm_enums[cm_idx] if 0 <= cm_idx < len(cm_enums) else "Mono"

            dt_sig = setting_sigs["dataType"]
            dt_enums = getattr(dt_sig, "enum_strs", None) or DATA_TYPES
            dt_idx = int(dt_sig.get() or 0) if dt_sig.connected else 1
            data_type = dt_enums[dt_idx] if 0 <= dt_idx < len(dt_enums) else "UInt8"

            return {
                "x": w,
                "y": h,
                "colorMode": color_mode,
                "dataType": data_type,
            }

        current_settings = await asyncio.to_thread(read_current_settings)
        await websocket.send_text(json.dumps(current_settings))
        await websocket.send_text(json.dumps({"logNormalization": use_log_norm}))

        def on_settings_change(**_kwargs: Any) -> None:
            try:
                push_event("settings", read_current_settings())
            except Exception:
                pass

        def on_array_change(value: Any = None, **_kwargs: Any) -> None:
            push_event("frame", value)

        for key in ("sizeX", "sizeY", "arrSize0", "arrSize1", "colorMode", "dataType"):
            sig = setting_sigs[key]
            if sig.connected:
                cid = sig.subscribe(on_settings_change, run=False)
                signals_to_cleanup.append((sig, cid))

        cid_arr = array_sig.subscribe(on_array_change, run=False)
        signals_to_cleanup.append((array_sig, cid_arr))

        # Push initial snapshot immediately so the canvas renders right away even when camera is idle
        initial_frame = await asyncio.to_thread(array_sig.get)
        push_event("frame", initial_frame)

        async def client_reader() -> None:
            nonlocal use_log_norm
            while True:
                msg_text = await websocket.receive_text()
                try:
                    msg = json.loads(msg_text)
                except json.JSONDecodeError:
                    continue
                if "toggleLogNormalization" in msg:
                    use_log_norm = bool(msg["toggleLogNormalization"])
                    await websocket.send_text(json.dumps({"logNormalization": use_log_norm}))
                    snap = await asyncio.to_thread(array_sig.get)
                    push_event("frame", snap)

        reader_task = asyncio.create_task(client_reader())
        try:
            while True:
                kind, payload = await frame_queue.get()
                if kind == "settings":
                    current_settings = payload
                    await websocket.send_text(json.dumps(current_settings))
                elif kind == "frame":
                    # Refresh dimensions if ArraySize0_RBV just became non-zero on first frame
                    if payload is not None and np.asarray(payload).size > 0:
                        expected_px = current_settings["x"] * current_settings["y"]
                        if np.asarray(payload).size != expected_px:
                            current_settings = await asyncio.to_thread(read_current_settings)
                            await websocket.send_text(json.dumps(current_settings))

                    jpeg_bytes = await asyncio.to_thread(
                        encode_frame_jpeg,
                        payload,
                        current_settings["x"],
                        current_settings["y"],
                        current_settings["colorMode"],
                        current_settings["dataType"],
                        use_log_norm,
                    )
                    if jpeg_bytes is not None:
                        await websocket.send_bytes(jpeg_bytes)
        finally:
            reader_task.cancel()

    except WebSocketDisconnect:
        pass
    except Exception as exc:
        logger.warning("Camera socket error: %s", exc)
        try:
            await websocket.send_text(json.dumps({"error": str(exc)}))
        except Exception:
            pass
    finally:
        for sig, cid in signals_to_cleanup:
            try:
                sig.unsubscribe(cid)
            except Exception:
                pass


app = FastAPI(title="Feather Finch Backend", version="0.1.0")
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)
app.include_router(api_router)


def main() -> None:
    host = os.environ.get("OAS_HOST", "0.0.0.0")
    port = int(os.environ.get("OAS_PORT", "8001"))
    uvicorn.run(app, host=host, port=port, log_level="info")


if __name__ == "__main__":
    main()
