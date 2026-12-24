import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useOphydPVSocket } from '@blueskyproject/finch';
import {
  ArrowCounterClockwise,
  BookmarkSimple,
  Camera,
  CaretDown,
  CaretLeft,
  CaretRight,
  CaretUp,
  Crosshair,
  DeviceMobile,
  GearSix,
  Minus,
  Pause,
  Play,
  Plus,
  Stop,
} from '@phosphor-icons/react';
import { getOphydWsBaseUrl, useDeviceCatalog } from '../config';

type ControlSubTab = 'jog_translate' | 'jog_aux' | 'absolute';

interface SavedPosition {
  primaryPv: string;
  primaryVal: number;
  secondaryPv: string;
  secondaryVal: number | null;
  auxPv: string;
  auxVal: number | null;
  savedAt: string;
}

const SAFE_POS_STORAGE_KEY = 'feather_finch_safe_position_v1';

function loadSavedPosition(): SavedPosition | null {
  try {
    const raw = localStorage.getItem(SAFE_POS_STORAGE_KEY);
    return raw ? (JSON.parse(raw) as SavedPosition) : null;
  } catch {
    return null;
  }
}

export default function PhoneSimpleTab() {
  const catalog = useDeviceCatalog();

  // Axes & camera bindings (defaults to Thorlabs KBD101 + KIM / Aux + Basler 162)
  const [primaryPv, setPrimaryPv] = useState<string>('ALSPSD:KBD28253462:motor1');
  const [secondaryPv, setSecondaryPv] = useState<string>('');
  const [auxPv, setAuxPv] = useState<string>('ALSPSD:KIM74000952:motor1');
  const [cameraPrefix, setCameraPrefix] = useState<string>('ALSPSD:BASLER162');

  const [subTab, setSubTab] = useState<ControlSubTab>('jog_translate');
  const [translateStep, setTranslateStep] = useState<number>(0.5);
  const [auxStep, setAuxStep] = useState<number>(50);

  const [absPrimaryInput, setAbsPrimaryInput] = useState<string>('0.00');
  const [absSecondaryInput, setAbsSecondaryInput] = useState<string>('0.00');
  const [absAuxInput, setAbsAuxInput] = useState<string>('0.00');

  const [savedPosition, setSavedPosition] = useState<SavedPosition | null>(() => loadSavedPosition());
  const [showSaveToast, setShowSaveToast] = useState<boolean>(false);
  const [showReturnModal, setShowReturnModal] = useState<boolean>(false);
  const [showConfigDrawer, setShowConfigDrawer] = useState<boolean>(false);
  const [phonePreviewFrame, setPhonePreviewFrame] = useState<boolean>(true);
  const [showCrosshair, setShowCrosshair] = useState<boolean>(true);

  // Live lightweight camera canvas over /api/v1/camera-socket
  const canvasRef = useRef<HTMLCanvasElement | null>(null);
  const wsRef = useRef<WebSocket | null>(null);
  const [streamOpen, setStreamOpen] = useState<boolean>(false);
  const [fps, setFps] = useState<string>('0');

  const connectCameraStream = useCallback(() => {
    if (wsRef.current) {
      wsRef.current.close();
      wsRef.current = null;
    }
    const cleanPref = cameraPrefix.replace(/:+$/, '');
    const ws = new WebSocket(`${getOphydWsBaseUrl()}/camera-socket`);
    wsRef.current = ws;

    let frames = 0;
    let t0 = performance.now();

    ws.onopen = () => {
      setStreamOpen(true);
      ws.send(
        JSON.stringify({
          imageArray_PV: `${cleanPref}:image1:ArrayData`,
          startX: `${cleanPref}:cam1:MinX_RBV`,
          startY: `${cleanPref}:cam1:MinY_RBV`,
          sizeX: `${cleanPref}:cam1:SizeX_RBV`,
          sizeY: `${cleanPref}:cam1:SizeY_RBV`,
          colorMode: `${cleanPref}:cam1:ColorMode_RBV`,
          dataType: `${cleanPref}:cam1:DataType_RBV`,
        }),
      );
    };

    ws.onmessage = async (ev) => {
      if (typeof ev.data === 'string') return;
      const canvas = canvasRef.current;
      if (!canvas) return;
      try {
        const blob = new Blob([ev.data], { type: 'image/jpeg' });
        const bmp = await createImageBitmap(blob);
        if (canvas.width !== bmp.width || canvas.height !== bmp.height) {
          canvas.width = bmp.width;
          canvas.height = bmp.height;
        }
        const ctx = canvas.getContext('2d');
        if (ctx) {
          ctx.drawImage(bmp, 0, 0);
        }
        bmp.close();
        frames += 1;
        const elapsed = (performance.now() - t0) / 1000;
        if (elapsed >= 1.0) {
          setFps((frames / elapsed).toFixed(1));
          frames = 0;
          t0 = performance.now();
        }
      } catch {
        // Ignore transient decode errors
      }
    };

    ws.onclose = () => {
      setStreamOpen(false);
      setFps('0');
    };
    ws.onerror = () => {
      setStreamOpen(false);
    };
  }, [cameraPrefix]);

  const disconnectCameraStream = useCallback(() => {
    if (wsRef.current) {
      wsRef.current.close();
      wsRef.current = null;
    }
    setStreamOpen(false);
  }, []);

  useEffect(() => {
    connectCameraStream();
    return () => disconnectCameraStream();
  }, [connectCameraStream, disconnectCameraStream]);

  // Subscribe to stage & camera control PVs via Finch's useOphydPVSocket
  const pvNames = useMemo(() => {
    const cleanPref = cameraPrefix.replace(/:+$/, '');
    const list = [
      primaryPv,
      `${primaryPv}.RBV`,
      `${primaryPv}.DMOV`,
      `${primaryPv}.STOP`,
      `${cleanPref}:cam1:Acquire`,
      `${cleanPref}:cam1:ImageMode`,
    ];
    if (secondaryPv) {
      list.push(secondaryPv, `${secondaryPv}.RBV`, `${secondaryPv}.DMOV`, `${secondaryPv}.STOP`);
    }
    if (auxPv) {
      list.push(auxPv, `${auxPv}.RBV`, `${auxPv}.DMOV`, `${auxPv}.STOP`);
    }
    return Array.from(new Set(list));
  }, [primaryPv, secondaryPv, auxPv, cameraPrefix]);

  const { devices, handleSetValueRequest } = useOphydPVSocket(pvNames);

  const primaryRbv =
    typeof devices[`${primaryPv}.RBV`]?.value === 'number'
      ? (devices[`${primaryPv}.RBV`].value as number)
      : 0;
  const primaryUnits = devices[primaryPv]?.units || devices[`${primaryPv}.RBV`]?.units || 'mm';
  const primaryMoving = Number(devices[`${primaryPv}.DMOV`]?.value ?? 1) === 0;

  const secondaryRbv =
    secondaryPv && typeof devices[`${secondaryPv}.RBV`]?.value === 'number'
      ? (devices[`${secondaryPv}.RBV`].value as number)
      : 0;
  const secondaryUnits = secondaryPv
    ? devices[secondaryPv]?.units || devices[`${secondaryPv}.RBV`]?.units || 'mm'
    : 'mm';

  const auxRbv =
    auxPv && typeof devices[`${auxPv}.RBV`]?.value === 'number'
      ? (devices[`${auxPv}.RBV`].value as number)
      : 0;
  const auxUnits = auxPv ? devices[auxPv]?.units || devices[`${auxPv}.RBV`]?.units || 'step' : 'deg';
  const auxMoving = auxPv ? Number(devices[`${auxPv}.DMOV`]?.value ?? 1) === 0 : false;

  const anyMoving = primaryMoving || auxMoving;

  const jogAxis = (pv: string, current: number, delta: number) => {
    if (!pv) return;
    const next = Number((current + delta).toFixed(5));
    handleSetValueRequest(pv, next);
  };

  const stopAllStages = () => {
    handleSetValueRequest(`${primaryPv}.STOP`, 1);
    if (secondaryPv) handleSetValueRequest(`${secondaryPv}.STOP`, 1);
    if (auxPv) handleSetValueRequest(`${auxPv}.STOP`, 1);
  };

  const startAbsoluteMove = () => {
    const pTarget = parseFloat(absPrimaryInput);
    if (!Number.isNaN(pTarget)) {
      handleSetValueRequest(primaryPv, pTarget);
    }
    if (secondaryPv) {
      const sTarget = parseFloat(absSecondaryInput);
      if (!Number.isNaN(sTarget)) {
        handleSetValueRequest(secondaryPv, sTarget);
      }
    }
    if (auxPv) {
      const aTarget = parseFloat(absAuxInput);
      if (!Number.isNaN(aTarget)) {
        handleSetValueRequest(auxPv, aTarget);
      }
    }
  };

  const handleSavePosition = () => {
    const entry: SavedPosition = {
      primaryPv,
      primaryVal: primaryRbv,
      secondaryPv,
      secondaryVal: secondaryPv ? secondaryRbv : null,
      auxPv,
      auxVal: auxPv ? auxRbv : null,
      savedAt: new Date().toLocaleTimeString(),
    };
    setSavedPosition(entry);
    try {
      localStorage.setItem(SAFE_POS_STORAGE_KEY, JSON.stringify(entry));
    } catch {
      // Ignore storage quota errors
    }
    setShowSaveToast(true);
    setTimeout(() => setShowSaveToast(false), 2000);
  };

  const confirmReturnToPosition = () => {
    if (!savedPosition) return;
    handleSetValueRequest(savedPosition.primaryPv, savedPosition.primaryVal);
    if (savedPosition.secondaryPv && savedPosition.secondaryVal !== null) {
      handleSetValueRequest(savedPosition.secondaryPv, savedPosition.secondaryVal);
    }
    if (savedPosition.auxPv && savedPosition.auxVal !== null) {
      handleSetValueRequest(savedPosition.auxPv, savedPosition.auxVal);
    }
    setShowReturnModal(false);
  };

  const triggerCameraAcquire = () => {
    const cleanPref = cameraPrefix.replace(/:+$/, '');
    handleSetValueRequest(`${cleanPref}:cam1:ImageMode`, 2);
    setTimeout(() => handleSetValueRequest(`${cleanPref}:cam1:Acquire`, 1), 60);
    if (!streamOpen) connectCameraStream();
  };

  return (
    <div className="flex flex-col items-center py-3 px-2">
      {/* Desktop Preview Frame Toggle */}
      <div className="mb-3 hidden items-center gap-3 sm:flex">
        <button
          type="button"
          onClick={() => setPhonePreviewFrame((v) => !v)}
          className="flex items-center gap-1.5 rounded-full border border-slate-300 bg-white px-3 py-1 text-xs font-medium text-slate-700 shadow-sm hover:bg-slate-50"
        >
          <DeviceMobile size={15} />
          {phonePreviewFrame ? 'Switch to Full-Width Tablet Layout' : 'Preview Phone Frame (390 px)'}
        </button>
        <span className="text-xs text-sky-100/90">
          Open <code className="rounded bg-slate-900/50 px-1.5 py-0.5 text-white">{window.location.href}</code> on a phone on the lab network for native touch view.
        </span>
      </div>

      {/* Mobile App Container (matches Seij's Prototype UI) */}
      <div
        className={`relative flex flex-col overflow-hidden bg-[#eef1fb] text-slate-900 shadow-2xl transition-all ${
          phonePreviewFrame
            ? 'w-full max-w-[392px] rounded-[2.4rem] border-[6px] border-slate-900 min-h-[760px]'
            : 'w-full max-w-2xl rounded-2xl border border-slate-300 min-h-[700px]'
        }`}
      >
        {/* Deep Navy Prototype App Header */}
        <header className="flex items-center justify-between bg-[#1b2b65] px-4 py-3 text-white">
          <div className="flex items-center gap-2">
            <span
              className={`h-2.5 w-2.5 rounded-full ${
                devices[primaryPv]?.connected ? 'bg-emerald-400' : 'bg-amber-400'
              }`}
            />
            <span className="text-sm font-semibold tracking-tight">
              Stage — Feather Optics
            </span>
          </div>
          <div className="flex items-center gap-1.5">
            {anyMoving && (
              <span className="animate-pulse rounded-full bg-amber-400/20 px-2 py-0.5 text-[10px] font-bold text-amber-200">
                MOVING
              </span>
            )}
            <button
              type="button"
              onClick={() => setShowCrosshair((v) => !v)}
              title="Toggle crosshair"
              className={`rounded-lg p-1.5 transition ${
                showCrosshair ? 'bg-white/20 text-white' : 'text-white/60 hover:text-white'
              }`}
            >
              <Crosshair size={16} />
            </button>
            <button
              type="button"
              onClick={() => setShowConfigDrawer((v) => !v)}
              title="Configure axes & camera"
              className="rounded-lg p-1.5 text-white/80 hover:bg-white/15 hover:text-white"
            >
              <GearSix size={16} />
            </button>
          </div>
        </header>

        {/* Collapsible Device Mapping Drawer */}
        {showConfigDrawer && (
          <div className="border-b border-indigo-200 bg-white px-4 py-3 text-xs shadow-inner">
            <div className="grid grid-cols-1 gap-2">
              <label className="flex items-center justify-between gap-2">
                <span className="font-semibold text-slate-600">X / KBD PV:</span>
                <select
                  value={primaryPv}
                  onChange={(e) => setPrimaryPv(e.target.value)}
                  className="w-52 rounded border border-slate-300 bg-slate-50 px-2 py-1 text-xs"
                >
                  {catalog.motors.map((m) => (
                    <option key={m.pv} value={m.pv}>
                      {m.pv}
                    </option>
                  ))}
                </select>
              </label>
              <label className="flex items-center justify-between gap-2">
                <span className="font-semibold text-slate-600">Y Stage PV:</span>
                <select
                  value={secondaryPv}
                  onChange={(e) => setSecondaryPv(e.target.value)}
                  className="w-52 rounded border border-slate-300 bg-slate-50 px-2 py-1 text-xs"
                >
                  <option value="">None (Single-Axis KBD)</option>
                  {catalog.motors.map((m) => (
                    <option key={m.pv} value={m.pv}>
                      {m.pv}
                    </option>
                  ))}
                </select>
              </label>
              <label className="flex items-center justify-between gap-2">
                <span className="font-semibold text-slate-600">Aux / KIM PV:</span>
                <select
                  value={auxPv}
                  onChange={(e) => setAuxPv(e.target.value)}
                  className="w-52 rounded border border-slate-300 bg-slate-50 px-2 py-1 text-xs"
                >
                  <option value="">None</option>
                  {catalog.motors.map((m) => (
                    <option key={m.pv} value={m.pv}>
                      {m.pv}
                    </option>
                  ))}
                </select>
              </label>
              <label className="flex items-center justify-between gap-2">
                <span className="font-semibold text-slate-600">Camera:</span>
                <select
                  value={cameraPrefix}
                  onChange={(e) => setCameraPrefix(e.target.value)}
                  className="w-52 rounded border border-slate-300 bg-slate-50 px-2 py-1 text-xs"
                >
                  {catalog.cameras.map((c) => (
                    <option key={c.prefix} value={c.prefix}>
                      {c.prefix}
                    </option>
                  ))}
                </select>
              </label>
            </div>
          </div>
        )}

        {/* Top Camera Viewport with Crosshair */}
        <div className="p-2.5 pb-1.5">
          <div className="relative aspect-[4/3] w-full overflow-hidden rounded-2xl border-2 border-[#4663ac] bg-[#dce5f7] shadow-inner">
            <canvas
              ref={canvasRef}
              width={640}
              height={480}
              className="h-full w-full object-contain bg-slate-900"
            />

            {/* Subtle Center Crosshair (+) */}
            {showCrosshair && (
              <div className="pointer-events-none absolute inset-0 flex items-center justify-center">
                <div className="relative h-8 w-8">
                  <div className="absolute left-1/2 top-0 h-full w-px -translate-x-1/2 bg-sky-300/75" />
                  <div className="absolute top-1/2 left-0 h-px w-full -translate-y-1/2 bg-sky-300/75" />
                </div>
              </div>
            )}

            {/* Camera Mini HUD */}
            <div className="absolute left-2.5 top-2 flex items-center gap-1.5 rounded-full bg-slate-900/65 px-2.5 py-0.5 text-[11px] font-medium text-white backdrop-blur-sm">
              <span className={`h-1.5 w-1.5 rounded-full ${streamOpen ? 'bg-emerald-400' : 'bg-slate-400'}`} />
              <span>{cameraPrefix.split(':').pop()}</span>
              {streamOpen && <span className="text-sky-200">· {fps} fps</span>}
            </div>

            <div className="absolute right-2 top-2 flex items-center gap-1">
              <button
                type="button"
                onClick={triggerCameraAcquire}
                title="Start camera acquisition & stream"
                className="flex items-center gap-1 rounded-full bg-indigo-600/90 px-2.5 py-1 text-[11px] font-semibold text-white shadow hover:bg-indigo-700"
              >
                <Camera size={13} weight="bold" />
                Live
              </button>
              <button
                type="button"
                onClick={streamOpen ? disconnectCameraStream : connectCameraStream}
                title={streamOpen ? 'Pause video stream' : 'Resume video stream'}
                className="rounded-full bg-slate-900/65 p-1 text-white hover:bg-slate-900"
              >
                {streamOpen ? <Pause size={13} weight="fill" /> : <Play size={13} weight="fill" />}
              </button>
            </div>
          </div>
        </div>

        {/* Segmented Control Tabs: Jog Translate | Jog Rotate/Aux | Absolute */}
        <div className="mx-3 mt-1 grid grid-cols-3 rounded-xl bg-[#dce2f5] p-1 text-xs font-semibold text-slate-600">
          <button
            type="button"
            onClick={() => setSubTab('jog_translate')}
            className={`rounded-lg py-1.5 transition ${
              subTab === 'jog_translate' ? 'bg-white text-[#23326b] shadow-sm' : 'hover:text-slate-900'
            }`}
          >
            Jog Translate
          </button>
          <button
            type="button"
            onClick={() => setSubTab('jog_aux')}
            className={`rounded-lg py-1.5 transition ${
              subTab === 'jog_aux' ? 'bg-white text-[#23326b] shadow-sm' : 'hover:text-slate-900'
            }`}
          >
            Jog Aux / KIM
          </button>
          <button
            type="button"
            onClick={() => setSubTab('absolute')}
            className={`rounded-lg py-1.5 transition ${
              subTab === 'absolute' ? 'bg-white text-[#23326b] shadow-sm' : 'hover:text-slate-900'
            }`}
          >
            Absolute
          </button>
        </div>

        {/* Interactive Stage Control Body */}
        <div className="flex flex-1 flex-col justify-between px-4 py-3">
          {subTab === 'jog_translate' && (
            <div className="flex flex-1 flex-col justify-between">
              {/* Live Readback Pill Row */}
              <div className="flex items-center justify-center gap-4 text-xs text-slate-600">
                <span className="rounded-full bg-white px-3 py-1 font-mono font-semibold text-slate-800 shadow-sm">
                  KBD X: {primaryRbv.toFixed(3)} {primaryUnits}
                </span>
                {secondaryPv && (
                  <span className="rounded-full bg-white px-3 py-1 font-mono font-semibold text-slate-800 shadow-sm">
                    Y: {secondaryRbv.toFixed(3)} {secondaryUnits}
                  </span>
                )}
              </div>

              {/* Prototype Circular D-Pad + Right Step Adjuster */}
              <div className="my-2 flex items-center justify-center gap-5">
                <div className="relative grid h-44 w-44 grid-cols-3 grid-rows-3 place-items-center rounded-full bg-[#e3e8f8] p-2 shadow-inner">
                  <div />
                  {/* Up (TX+ / Y+) */}
                  <button
                    type="button"
                    disabled={!secondaryPv}
                    onClick={() => jogAxis(secondaryPv, secondaryRbv, translateStep)}
                    title={secondaryPv ? 'Jog Y +' : 'Configure Y Stage PV in gear menu'}
                    className="flex h-12 w-12 flex-col items-center justify-center rounded-full bg-white text-[#2b3b78] shadow hover:bg-indigo-50 active:scale-95 disabled:opacity-35"
                  >
                    <CaretUp size={20} weight="bold" />
                    <span className="text-[9px] font-bold">Y+</span>
                  </button>
                  <div />

                  {/* Left (KBD -) */}
                  <button
                    type="button"
                    onClick={() => jogAxis(primaryPv, primaryRbv, -translateStep)}
                    className="flex h-12 w-12 items-center justify-center gap-0.5 rounded-full bg-white text-[#2b3b78] shadow-md hover:bg-indigo-50 active:scale-95"
                  >
                    <CaretLeft size={20} weight="bold" />
                    <span className="text-[10px] font-bold">X-</span>
                  </button>

                  {/* Center Stop Button */}
                  <button
                    type="button"
                    onClick={stopAllStages}
                    title="Stop stage motion"
                    className={`flex h-11 w-11 items-center justify-center rounded-full shadow transition active:scale-95 ${
                      anyMoving
                        ? 'bg-red-600 text-white animate-pulse'
                        : 'bg-white/90 text-slate-600 hover:bg-red-50 hover:text-red-600'
                    }`}
                  >
                    <Stop size={18} weight="fill" />
                  </button>

                  {/* Right (KBD +) */}
                  <button
                    type="button"
                    onClick={() => jogAxis(primaryPv, primaryRbv, translateStep)}
                    className="flex h-12 w-12 items-center justify-center gap-0.5 rounded-full bg-white text-[#2b3b78] shadow-md hover:bg-indigo-50 active:scale-95"
                  >
                    <span className="text-[10px] font-bold">X+</span>
                    <CaretRight size={20} weight="bold" />
                  </button>

                  <div />
                  {/* Down (Y-) */}
                  <button
                    type="button"
                    disabled={!secondaryPv}
                    onClick={() => jogAxis(secondaryPv, secondaryRbv, -translateStep)}
                    title={secondaryPv ? 'Jog Y -' : 'Configure Y Stage PV in gear menu'}
                    className="flex h-12 w-12 flex-col items-center justify-center rounded-full bg-white text-[#2b3b78] shadow hover:bg-indigo-50 active:scale-95 disabled:opacity-35"
                  >
                    <span className="text-[9px] font-bold">Y-</span>
                    <CaretDown size={20} weight="bold" />
                  </button>
                  <div />
                </div>

                {/* Right-side Fine/Coarse Step Multiplier Column (matches prototype) */}
                <div className="flex flex-col items-center gap-2">
                  <span className="text-[10px] font-semibold text-slate-500">Step ×2</span>
                  <button
                    type="button"
                    onClick={() => setTranslateStep((s) => Number(Math.min(20, s * 2).toPrecision(3)))}
                    className="flex h-10 w-10 items-center justify-center rounded-full bg-white text-[#2b3b78] shadow hover:bg-indigo-50 active:scale-95"
                  >
                    <Plus size={16} weight="bold" />
                  </button>
                  <button
                    type="button"
                    onClick={() => setTranslateStep((s) => Number(Math.max(0.001, s / 2).toPrecision(3)))}
                    className="flex h-10 w-10 items-center justify-center rounded-full bg-white text-[#2b3b78] shadow hover:bg-indigo-50 active:scale-95"
                  >
                    <Minus size={16} weight="bold" />
                  </button>
                  <span className="text-[10px] font-semibold text-slate-500">Step ÷2</span>
                </div>
              </div>

              {/* Step Size Input Row */}
              <div className="flex flex-col items-center gap-1">
                <span className="text-xs font-medium text-slate-600">Step size (KBD)</span>
                <div className="flex items-center gap-1.5">
                  <input
                    type="number"
                    step="any"
                    min={0.0005}
                    value={translateStep}
                    onChange={(e) => {
                      const v = parseFloat(e.target.value);
                      if (!Number.isNaN(v) && v > 0) setTranslateStep(v);
                    }}
                    className="w-24 rounded-lg border border-indigo-200 bg-white px-2.5 py-1.5 text-center font-mono text-sm font-semibold text-slate-900 shadow-sm"
                  />
                  <span className="text-xs font-medium text-slate-600">{primaryUnits}</span>
                </div>
              </div>
            </div>
          )}

          {subTab === 'jog_aux' && (
            <div className="flex flex-1 flex-col justify-between">
              <div className="flex items-center justify-center">
                <span className="rounded-full bg-white px-3 py-1 font-mono text-xs font-semibold text-slate-800 shadow-sm">
                  {auxPv ? `Aux (${auxPv.split(':').slice(-2).join(':')}): ${auxRbv.toFixed(2)} ${auxUnits}` : 'No Aux Stage Selected'}
                </span>
              </div>

              <div className="my-2 flex items-center justify-center gap-5">
                <div className="relative grid h-44 w-44 grid-cols-3 grid-rows-3 place-items-center rounded-full bg-[#e3e8f8] p-2 shadow-inner">
                  <div />
                  <button
                    type="button"
                    disabled={!auxPv}
                    onClick={() => jogAxis(auxPv, auxRbv, auxStep)}
                    className="flex h-12 w-12 flex-col items-center justify-center rounded-full bg-white text-[#2b3b78] shadow hover:bg-indigo-50 active:scale-95 disabled:opacity-40"
                  >
                    <CaretUp size={20} weight="bold" />
                    <span className="text-[9px] font-bold">R+</span>
                  </button>
                  <div />

                  <button
                    type="button"
                    disabled={!auxPv}
                    onClick={() => jogAxis(auxPv, auxRbv, -auxStep)}
                    className="flex h-12 w-12 items-center justify-center gap-0.5 rounded-full bg-white text-[#2b3b78] shadow-md hover:bg-indigo-50 active:scale-95 disabled:opacity-40"
                  >
                    <CaretLeft size={20} weight="bold" />
                    <span className="text-[10px] font-bold">-</span>
                  </button>

                  <button
                    type="button"
                    onClick={stopAllStages}
                    className="flex h-11 w-11 items-center justify-center rounded-full bg-white/90 text-slate-600 shadow hover:bg-red-50 hover:text-red-600"
                  >
                    <Stop size={18} weight="fill" />
                  </button>

                  <button
                    type="button"
                    disabled={!auxPv}
                    onClick={() => jogAxis(auxPv, auxRbv, auxStep)}
                    className="flex h-12 w-12 items-center justify-center gap-0.5 rounded-full bg-white text-[#2b3b78] shadow-md hover:bg-indigo-50 active:scale-95 disabled:opacity-40"
                  >
                    <span className="text-[10px] font-bold">+</span>
                    <CaretRight size={20} weight="bold" />
                  </button>

                  <div />
                  <button
                    type="button"
                    disabled={!auxPv}
                    onClick={() => jogAxis(auxPv, auxRbv, -auxStep)}
                    className="flex h-12 w-12 flex-col items-center justify-center rounded-full bg-white text-[#2b3b78] shadow hover:bg-indigo-50 active:scale-95 disabled:opacity-40"
                  >
                    <span className="text-[9px] font-bold">R-</span>
                    <CaretDown size={20} weight="bold" />
                  </button>
                  <div />
                </div>
              </div>

              <div className="flex flex-col items-center gap-1">
                <span className="text-xs font-medium text-slate-600">Step size (Aux)</span>
                <div className="flex items-center gap-1.5">
                  <input
                    type="number"
                    step="any"
                    value={auxStep}
                    onChange={(e) => {
                      const v = parseFloat(e.target.value);
                      if (!Number.isNaN(v) && v > 0) setAuxStep(v);
                    }}
                    className="w-24 rounded-lg border border-indigo-200 bg-white px-2.5 py-1.5 text-center font-mono text-sm font-semibold text-slate-900 shadow-sm"
                  />
                  <span className="text-xs font-medium text-slate-600">{auxUnits}</span>
                </div>
              </div>
            </div>
          )}

          {subTab === 'absolute' && (
            <div className="flex flex-1 flex-col justify-between py-1">
              <div className="space-y-3">
                <div>
                  <h3 className="mb-1.5 text-xs font-bold uppercase tracking-wider text-slate-600">
                    Translate
                  </h3>
                  <div className="rounded-xl bg-white p-3 shadow-sm">
                    <div className="flex items-center justify-between text-xs text-slate-500">
                      <span className="font-semibold text-slate-700">KBD101 (TX)</span>
                      <span className="font-mono font-semibold text-indigo-700">
                        {primaryRbv.toFixed(3)} {primaryUnits}
                      </span>
                    </div>
                    <div className="mt-1.5 flex items-center gap-2">
                      <input
                        type="number"
                        step="any"
                        value={absPrimaryInput}
                        onChange={(e) => setAbsPrimaryInput(e.target.value)}
                        className="flex-1 rounded-lg border border-indigo-200 bg-[#eef2ff] px-3 py-1.5 font-mono text-sm font-semibold text-slate-900"
                      />
                      <span className="text-xs font-medium text-slate-500">{primaryUnits}</span>
                    </div>

                    {secondaryPv && (
                      <div className="mt-3 border-t border-slate-100 pt-2">
                        <div className="flex items-center justify-between text-xs text-slate-500">
                          <span className="font-semibold text-slate-700">Stage Y (TY)</span>
                          <span className="font-mono font-semibold text-indigo-700">
                            {secondaryRbv.toFixed(3)} {secondaryUnits}
                          </span>
                        </div>
                        <div className="mt-1.5 flex items-center gap-2">
                          <input
                            type="number"
                            step="any"
                            value={absSecondaryInput}
                            onChange={(e) => setAbsSecondaryInput(e.target.value)}
                            className="flex-1 rounded-lg border border-indigo-200 bg-[#eef2ff] px-3 py-1.5 font-mono text-sm font-semibold text-slate-900"
                          />
                          <span className="text-xs font-medium text-slate-500">{secondaryUnits}</span>
                        </div>
                      </div>
                    )}
                  </div>
                </div>

                {auxPv && (
                  <div>
                    <h3 className="mb-1.5 text-xs font-bold uppercase tracking-wider text-slate-600">
                      Aux / Piezo
                    </h3>
                    <div className="rounded-xl bg-white p-3 shadow-sm">
                      <div className="flex items-center justify-between text-xs text-slate-500">
                        <span className="font-semibold text-slate-700">KIM001</span>
                        <span className="font-mono font-semibold text-indigo-700">
                          {auxRbv.toFixed(2)} {auxUnits}
                        </span>
                      </div>
                      <div className="mt-1.5 flex items-center gap-2">
                        <input
                          type="number"
                          step="any"
                          value={absAuxInput}
                          onChange={(e) => setAbsAuxInput(e.target.value)}
                          className="flex-1 rounded-lg border border-indigo-200 bg-[#eef2ff] px-3 py-1.5 font-mono text-sm font-semibold text-slate-900"
                        />
                        <span className="text-xs font-medium text-slate-500">{auxUnits}</span>
                      </div>
                    </div>
                  </div>
                )}
              </div>

              {/* Start / Stop Action Row (matches Prototype Screen 4) */}
              <div className="my-2 flex items-center justify-center gap-3">
                <button
                  type="button"
                  onClick={startAbsoluteMove}
                  className="flex items-center gap-1.5 rounded-xl bg-[#4c46b6] px-6 py-2.5 text-xs font-bold text-white shadow-md hover:bg-[#3f39a1] active:scale-95"
                >
                  <Play size={14} weight="fill" />
                  Start
                </button>
                <button
                  type="button"
                  onClick={stopAllStages}
                  className="flex items-center gap-1.5 rounded-xl border border-slate-300 bg-white px-6 py-2.5 text-xs font-bold text-slate-700 shadow-sm hover:bg-red-50 hover:text-red-600 active:scale-95"
                >
                  <Stop size={14} weight="fill" />
                  Stop
                </button>
              </div>
            </div>
          )}

          {/* Bottom Safe-Position Footer (Save position | Return to position) */}
          <div className="mt-3 flex items-center justify-between gap-2 border-t border-indigo-200/70 pt-3">
            <button
              type="button"
              onClick={handleSavePosition}
              className="flex items-center gap-1.5 rounded-xl bg-white px-3 py-2 text-xs font-semibold text-slate-700 shadow-sm hover:bg-slate-50 active:scale-95"
            >
              <BookmarkSimple size={15} weight="bold" className="text-indigo-600" />
              {showSaveToast ? 'Saved!' : 'Save position'}
            </button>

            <button
              type="button"
              disabled={!savedPosition}
              onClick={() => setShowReturnModal(true)}
              className="flex flex-1 items-center justify-center gap-1.5 rounded-xl bg-[#4c46b6] px-4 py-2 text-xs font-semibold text-white shadow-md hover:bg-[#3f39a1] active:scale-95 disabled:opacity-45"
            >
              <ArrowCounterClockwise size={15} weight="bold" />
              Return to position
            </button>
          </div>
        </div>

        {/* Confirmation Modal: "Return to safe position?" (matches Prototype Screen 5) */}
        {showReturnModal && savedPosition && (
          <div className="absolute inset-0 z-40 flex items-center justify-center bg-slate-900/35 px-6 backdrop-blur-[2px]">
            <div className="w-full max-w-xs rounded-2xl bg-white p-5 shadow-2xl">
              <h4 className="text-base font-semibold text-slate-900">
                Return to safe position?
              </h4>
              <p className="mt-1.5 text-xs text-slate-500">
                Saved at {savedPosition.savedAt}:{' '}
                <span className="font-mono font-semibold text-slate-700">
                  {savedPosition.primaryVal.toFixed(3)} {primaryUnits}
                </span>
              </p>
              <div className="mt-5 flex items-center justify-end gap-3">
                <button
                  type="button"
                  onClick={() => setShowReturnModal(false)}
                  className="rounded-full px-3 py-1.5 text-xs font-semibold text-slate-600 hover:bg-slate-100"
                >
                  Cancel
                </button>
                <button
                  type="button"
                  onClick={confirmReturnToPosition}
                  className="rounded-full bg-[#4c46b6] px-4 py-1.5 text-xs font-semibold text-white shadow hover:bg-[#3f39a1]"
                >
                  Confirm
                </button>
              </div>
            </div>
          </div>
        )}
      </div>
    </div>
  );
}
