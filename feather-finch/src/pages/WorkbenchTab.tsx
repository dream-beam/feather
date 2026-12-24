import { useMemo, useState } from 'react';
import {
  Bento,
  CameraContainer,
  DeviceControllerBox,
  Paper,
  useOphydPVSocket,
} from '@blueskyproject/finch';
import {
  Aperture,
  ArrowsHorizontal,
  Camera,
  CaretLeft,
  CaretRight,
  Octagon,
  Sliders,
} from '@phosphor-icons/react';
import { BASLER_CAMERA_SETTINGS, useDeviceCatalog } from '../config';

const STEP_PRESETS = [0.01, 0.05, 0.1, 0.5, 1.0, 5.0];

export default function WorkbenchTab() {
  const catalog = useDeviceCatalog();

  const [selectedMotorPv, setSelectedMotorPv] = useState<string>('ALSPSD:KBD28253462:motor1');
  const [customMotorPv, setCustomMotorPv] = useState<string>('');
  const [useCustomMotor, setUseCustomMotor] = useState<boolean>(false);

  const [selectedCameraPrefix, setSelectedCameraPrefix] = useState<string>('ALSPSD:BASLER162');
  const [customCameraPrefix, setCustomCameraPrefix] = useState<string>('');
  const [useCustomCamera, setUseCustomCamera] = useState<boolean>(false);

  const [jogStep, setJogStep] = useState<number>(0.5);
  const [showCameraSettings, setShowCameraSettings] = useState<boolean>(true);

  const activeMotorPv = (useCustomMotor && customMotorPv.trim()
    ? customMotorPv.trim()
    : selectedMotorPv
  ).replace(/\.VAL$/, '');

  const activeCameraPrefix = (useCustomCamera && customCameraPrefix.trim()
    ? customCameraPrefix.trim()
    : selectedCameraPrefix
  ).replace(/:+$/, '');

  const pvList = useMemo(
    () => [
      activeMotorPv,
      `${activeMotorPv}.RBV`,
      `${activeMotorPv}.DESC`,
      `${activeMotorPv}.DMOV`,
      `${activeMotorPv}.MOVN`,
      `${activeMotorPv}.VELO`,
      `${activeMotorPv}.LLM`,
      `${activeMotorPv}.HLM`,
      `${activeMotorPv}.LLS`,
      `${activeMotorPv}.HLS`,
      `${activeMotorPv}.STOP`,
      `${activeMotorPv}.TWV`,
      `${activeMotorPv}.TWF`,
      `${activeMotorPv}.TWR`,
      `${activeCameraPrefix}:cam1:Model_RBV`,
      `${activeCameraPrefix}:cam1:Acquire`,
      `${activeCameraPrefix}:cam1:ImageMode`,
      `${activeCameraPrefix}:cam1:ArrayCounter_RBV`,
      `${activeCameraPrefix}:cam1:ArrayRate_RBV`,
      `${activeCameraPrefix}:Stats1:MeanValue_RBV`,
    ],
    [activeMotorPv, activeCameraPrefix],
  );

  const { devices, handleSetValueRequest, toggleDeviceLock } = useOphydPVSocket(pvList);

  const motorDevice = devices[activeMotorPv];
  const motorRbvDevice = devices[`${activeMotorPv}.RBV`];
  const motorDesc = String(devices[`${activeMotorPv}.DESC`]?.value || 'Thorlabs KBD Stage');
  const dmov = Number(devices[`${activeMotorPv}.DMOV`]?.value ?? 1);
  const movn = Number(devices[`${activeMotorPv}.MOVN`]?.value ?? 0);
  const isMoving = movn === 1 || dmov === 0;
  const velo = devices[`${activeMotorPv}.VELO`]?.value;
  const llm = devices[`${activeMotorPv}.LLM`]?.value;
  const hlm = devices[`${activeMotorPv}.HLM`]?.value;
  const lls = Number(devices[`${activeMotorPv}.LLS`]?.value ?? 0);
  const hls = Number(devices[`${activeMotorPv}.HLS`]?.value ?? 0);

  const rbvNum =
    typeof motorRbvDevice?.value === 'number'
      ? motorRbvDevice.value
      : typeof motorDevice?.value === 'number'
        ? motorDevice.value
        : 0;
  const units = motorDevice?.units || motorRbvDevice?.units || 'mm';

  const camModel = String(devices[`${activeCameraPrefix}:cam1:Model_RBV`]?.value || '');
  const frameCount = devices[`${activeCameraPrefix}:cam1:ArrayCounter_RBV`]?.value;
  const frameRate = devices[`${activeCameraPrefix}:cam1:ArrayRate_RBV`]?.value;
  const meanIntensity = devices[`${activeCameraPrefix}:Stats1:MeanValue_RBV`]?.value;

  const sizePVs = useMemo(
    () => ({
      startX: `${activeCameraPrefix}:cam1:MinX_RBV`,
      startY: `${activeCameraPrefix}:cam1:MinY_RBV`,
      sizeX: `${activeCameraPrefix}:cam1:SizeX_RBV`,
      sizeY: `${activeCameraPrefix}:cam1:SizeY_RBV`,
      colorMode: `${activeCameraPrefix}:cam1:ColorMode_RBV`,
      dataType: `${activeCameraPrefix}:cam1:DataType_RBV`,
    }),
    [activeCameraPrefix],
  );

  const handleQuickJog = (direction: -1 | 1) => {
    if (motorDevice?.locked) return;
    const target = Number((rbvNum + direction * jogStep).toFixed(5));
    handleSetValueRequest(activeMotorPv, target);
  };

  const handleStopMotor = () => {
    handleSetValueRequest(`${activeMotorPv}.STOP`, 1);
  };

  const handleSingleShot = () => {
    handleSetValueRequest(`${activeCameraPrefix}:cam1:ImageMode`, 0); // Single
    setTimeout(() => {
      handleSetValueRequest(`${activeCameraPrefix}:cam1:Acquire`, 1);
    }, 80);
  };

  const handleContinuousAcquire = () => {
    handleSetValueRequest(`${activeCameraPrefix}:cam1:ImageMode`, 2); // Continuous
    setTimeout(() => {
      handleSetValueRequest(`${activeCameraPrefix}:cam1:Acquire`, 1);
    }, 80);
  };

  return (
    <div className="flex flex-col gap-5 p-4 text-slate-900">
      {/* Top Device Selector Bar */}
      <div className="flex flex-wrap items-center justify-between gap-4 rounded-xl border border-slate-200 bg-white/95 px-4 py-3 shadow-sm">
        <div className="flex flex-wrap items-center gap-4">
          {/* Motor Selector */}
          <div className="flex items-center gap-2">
            <ArrowsHorizontal size={20} className="text-indigo-600" />
            <span className="text-xs font-semibold uppercase tracking-wider text-slate-500">
              Motor
            </span>
            {!useCustomMotor ? (
              <select
                value={selectedMotorPv}
                onChange={(e) => setSelectedMotorPv(e.target.value)}
                className="rounded-lg border border-slate-300 bg-slate-50 px-2.5 py-1.5 text-sm font-medium text-slate-800 focus:border-indigo-500 focus:outline-none"
              >
                {catalog.motors.map((m) => (
                  <option key={m.pv} value={m.pv}>
                    {m.label}
                  </option>
                ))}
              </select>
            ) : (
              <input
                type="text"
                value={customMotorPv}
                onChange={(e) => setCustomMotorPv(e.target.value)}
                placeholder="e.g. ALSPSD:KBD28253462:motor1"
                className="w-64 rounded-lg border border-slate-300 bg-slate-50 px-2.5 py-1.5 font-mono text-sm text-slate-800"
              />
            )}
            <button
              type="button"
              onClick={() => setUseCustomMotor((v) => !v)}
              className="rounded-md px-2 py-1 text-xs font-medium text-indigo-600 hover:bg-indigo-50"
            >
              {useCustomMotor ? 'Presets' : 'Custom PV'}
            </button>
          </div>

          <div className="hidden h-6 w-px bg-slate-200 md:block" />

          {/* Camera Selector */}
          <div className="flex items-center gap-2">
            <Camera size={20} className="text-sky-600" />
            <span className="text-xs font-semibold uppercase tracking-wider text-slate-500">
              Camera
            </span>
            {!useCustomCamera ? (
              <select
                value={selectedCameraPrefix}
                onChange={(e) => setSelectedCameraPrefix(e.target.value)}
                className="rounded-lg border border-slate-300 bg-slate-50 px-2.5 py-1.5 text-sm font-medium text-slate-800 focus:border-sky-500 focus:outline-none"
              >
                {catalog.cameras.map((c) => (
                  <option key={c.prefix} value={c.prefix}>
                    {c.label}
                  </option>
                ))}
              </select>
            ) : (
              <input
                type="text"
                value={customCameraPrefix}
                onChange={(e) => setCustomCameraPrefix(e.target.value)}
                placeholder="e.g. ALSPSD:USB_CAM1"
                className="w-60 rounded-lg border border-slate-300 bg-slate-50 px-2.5 py-1.5 font-mono text-sm text-slate-800"
              />
            )}
            <button
              type="button"
              onClick={() => setUseCustomCamera((v) => !v)}
              className="rounded-md px-2 py-1 text-xs font-medium text-sky-600 hover:bg-sky-50"
            >
              {useCustomCamera ? 'Presets' : 'Custom Prefix'}
            </button>
          </div>
        </div>

        <button
          type="button"
          onClick={() => setShowCameraSettings((v) => !v)}
          className="flex items-center gap-1.5 rounded-lg border border-slate-200 bg-slate-100 px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-200"
        >
          <Sliders size={16} />
          {showCameraSettings ? 'Hide Camera Settings' : 'Show Camera Settings'}
        </button>
      </div>

      {/* Main Finch Bento Grid */}
      <Bento>
        {/* Left Column: Finch DeviceControllerBox + Fast Step Jog / Stop */}
        <div className="flex flex-col gap-4 flex-shrink-0">
          {motorDevice && (
            <DeviceControllerBox
              device={motorDevice}
              deviceRBV={motorRbvDevice}
              handleSetValueRequest={handleSetValueRequest}
              handleLockClick={toggleDeviceLock}
              title={motorDesc}
              className="shadow-md"
            />
          )}

          {/* Quick Step-Size Jog + Emergency Stop Card */}
          <div className="w-96 rounded-xl border border-slate-300 bg-white p-4 shadow-md">
            <div className="mb-3 flex items-center justify-between">
              <div className="flex items-center gap-2">
                <span
                  className={`inline-block h-2.5 w-2.5 rounded-full ${
                    !motorDevice?.connected
                      ? 'bg-red-500'
                      : isMoving
                        ? 'animate-pulse bg-amber-500'
                        : 'bg-emerald-500'
                  }`}
                />
                <span className="text-xs font-semibold uppercase tracking-wider text-slate-600">
                  {!motorDevice?.connected ? 'Disconnected' : isMoving ? 'Moving...' : 'Ready'}
                </span>
                {(lls === 1 || hls === 1) && (
                  <span className="rounded bg-red-100 px-1.5 py-0.5 text-[11px] font-bold text-red-700">
                    {lls === 1 ? 'LOW LIMIT' : 'HIGH LIMIT'}
                  </span>
                )}
              </div>
              <span className="font-mono text-xs text-slate-500">{activeMotorPv}</span>
            </div>

            {/* Preset Step Pills */}
            <div className="mb-3">
              <p className="mb-1.5 text-xs font-medium text-slate-500">
                Quick Jog Step ({units})
              </p>
              <div className="grid grid-cols-6 gap-1">
                {STEP_PRESETS.map((step) => (
                  <button
                    key={step}
                    type="button"
                    onClick={() => {
                      setJogStep(step);
                      handleSetValueRequest(`${activeMotorPv}.TWV`, step);
                    }}
                    className={`rounded-md py-1 text-xs font-semibold transition ${
                      jogStep === step
                        ? 'bg-indigo-600 text-white shadow-sm'
                        : 'bg-slate-100 text-slate-700 hover:bg-slate-200'
                    }`}
                  >
                    {step}
                  </button>
                ))}
              </div>
            </div>

            {/* Jog - / Step Input / Jog + / STOP */}
            <div className="flex items-center gap-2">
              <button
                type="button"
                disabled={!motorDevice?.connected || motorDevice?.locked}
                onClick={() => handleQuickJog(-1)}
                className="flex flex-1 items-center justify-center gap-1 rounded-lg bg-indigo-600 px-3 py-2.5 text-sm font-semibold text-white shadow hover:bg-indigo-700 active:scale-95 disabled:opacity-40"
              >
                <CaretLeft size={18} weight="bold" />
                -{jogStep}
              </button>

              <input
                type="number"
                step="any"
                min={0.0005}
                value={jogStep}
                onChange={(e) => {
                  const v = parseFloat(e.target.value);
                  if (!Number.isNaN(v) && v > 0) setJogStep(v);
                }}
                className="w-20 rounded-lg border border-slate-300 bg-slate-50 px-2 py-2 text-center font-mono text-sm font-semibold text-slate-900"
              />

              <button
                type="button"
                disabled={!motorDevice?.connected || motorDevice?.locked}
                onClick={() => handleQuickJog(1)}
                className="flex flex-1 items-center justify-center gap-1 rounded-lg bg-indigo-600 px-3 py-2.5 text-sm font-semibold text-white shadow hover:bg-indigo-700 active:scale-95 disabled:opacity-40"
              >
                +{jogStep}
                <CaretRight size={18} weight="bold" />
              </button>

              <button
                type="button"
                onClick={handleStopMotor}
                title="Stop motor immediately (.STOP = 1)"
                className="flex items-center gap-1 rounded-lg bg-red-600 px-3 py-2.5 text-sm font-bold text-white shadow hover:bg-red-700 active:scale-95"
              >
                <Octagon size={18} weight="fill" />
                STOP
              </button>
            </div>

            <div className="mt-3 flex justify-between border-t border-slate-100 pt-2 text-[11px] text-slate-500">
              <span>
                Velo: <strong>{velo !== undefined && velo !== '' ? `${velo} ${units}/s` : '—'}</strong>
              </span>
              <span>
                Limits:{' '}
                <strong>
                  [{llm !== undefined && llm !== '' ? llm : '—'},{' '}
                  {hlm !== undefined && hlm !== '' ? hlm : '—'}] {units}
                </strong>
              </span>
            </div>
          </div>
        </div>

        {/* Right Column: Finch CameraContainer */}
        <Paper
          title={`Camera — ${activeCameraPrefix}${camModel ? ` (${camModel})` : ''}`}
          size="grow"
        >
          <div className="flex flex-col gap-3">
            {/* Live Camera Telemetry & Quick Trigger Bar */}
            <div className="flex flex-wrap items-center justify-between gap-3 rounded-lg bg-slate-100 px-3 py-2 text-xs text-slate-700">
              <div className="flex flex-wrap items-center gap-4">
                <span>
                  Frames: <strong className="font-mono">{frameCount ?? '—'}</strong>
                </span>
                <span>
                  IOC Rate:{' '}
                  <strong className="font-mono">
                    {typeof frameRate === 'number' ? `${frameRate.toFixed(1)} Hz` : '—'}
                  </strong>
                </span>
                <span>
                  Mean ADU:{' '}
                  <strong className="font-mono">
                    {typeof meanIntensity === 'number' ? meanIntensity.toFixed(1) : '—'}
                  </strong>
                </span>
              </div>
              <div className="flex items-center gap-2">
                <button
                  type="button"
                  onClick={handleSingleShot}
                  className="flex items-center gap-1 rounded-md border border-slate-300 bg-white px-2.5 py-1 font-medium text-slate-800 shadow-sm hover:bg-slate-50"
                >
                  <Aperture size={14} />
                  Single Shot
                </button>
                <button
                  type="button"
                  onClick={handleContinuousAcquire}
                  className="rounded-md bg-sky-600 px-2.5 py-1 font-medium text-white shadow-sm hover:bg-sky-700"
                >
                  Live Continuous
                </button>
              </div>
            </div>

            <CameraContainer
              key={activeCameraPrefix}
              prefix={activeCameraPrefix}
              imageArrayPV={`${activeCameraPrefix}:image1:ArrayData`}
              // eslint-disable-next-line @typescript-eslint/no-explicit-any
              sizePVs={sizePVs as any}
              settings={BASLER_CAMERA_SETTINGS}
              enableControlPanel={true}
              enableSettings={showCameraSettings}
              canvasSize="medium"
              autoStart={true}
            />
          </div>
        </Paper>
      </Bento>
    </div>
  );
}
