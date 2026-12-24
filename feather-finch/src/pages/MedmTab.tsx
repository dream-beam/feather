import { useEffect, useState } from 'react';
import { ReactEDM } from '@blueskyproject/finch';
import { Browsers, ArrowCounterClockwise } from '@phosphor-icons/react';
import { getOphydApiBaseUrl } from '../config';

interface MedmPreset {
  id: string;
  label: string;
  description: string;
  fileName: string;
  P: string;
  R: string;
  relatedFiles?: string[];
}

const MEDM_PRESETS: MedmPreset[] = [
  {
    id: 'basler162_adbase',
    label: 'Basler 162 — ADBase.adl',
    description: 'AreaDetector base screen (bluesky/finch PR #13) for ALSPSD:BASLER162:cam1:',
    fileName: 'ADBase.adl',
    P: 'ALSPSD:BASLER162:',
    R: 'cam1:',
    relatedFiles: [
      'ADSetup.adl',
      'ADCollect.adl',
      'ADReadout.adl',
      'ADShutter.adl',
      'ADBuffers.adl',
      'commonPlugins.adl',
      'NDStats.adl',
      'NDROI.adl',
      'NDPva.adl',
      'NDStdArrays.adl',
    ],
  },
  {
    id: 'basler162_aravis',
    label: 'Basler 162 — aravisCamera.adl',
    description: 'ADAravis GigE Vision camera status & packet diagnostics',
    fileName: 'aravisCamera.adl',
    P: 'ALSPSD:BASLER162:',
    R: 'cam1:',
    relatedFiles: ['ADBase.adl', 'aravisMore.adl', 'ADGenICam.adl'],
  },
  {
    id: 'basler162_stats',
    label: 'Basler 162 — NDStats.adl',
    description: 'Live centroid, sigma, min/max & statistics plugin screen',
    fileName: 'NDStats.adl',
    P: 'ALSPSD:BASLER162:',
    R: 'Stats1:',
    relatedFiles: ['NDPluginBase.adl'],
  },
  {
    id: 'kbd_motorx',
    label: 'Thorlabs KBD — motorx.adl',
    description: 'Compact EPICS motor record MEDM control panel (ALSPSD:KBD28253462:motor1)',
    fileName: 'motorx.adl',
    P: 'ALSPSD:KBD28253462:',
    R: 'motor1',
    relatedFiles: [
      'motorx_tiny.adl',
      'motorx_help.adl',
      'motorx_more.adl',
      'motorx_setup.adl',
      'motorx_all.adl',
    ],
  },
  {
    id: 'kbd_motorx_all',
    label: 'Thorlabs KBD — motorx_all.adl',
    description: 'Full EPICS motor engineering/calibration MEDM screen',
    fileName: 'motorx_all.adl',
    P: 'ALSPSD:KBD28253462:',
    R: 'motor1',
    relatedFiles: ['motorx.adl', 'motorx_setup.adl'],
  },
];

async function preloadAdlToLocalStorage(files: string[]): Promise<void> {
  const apiBase = getOphydApiBaseUrl();
  await Promise.all(
    files.map(async (name) => {
      const storageKey = `UI_file_${name}`;
      if (localStorage.getItem(storageKey)) return;
      try {
        const res = await fetch(`${apiBase}/adl/${encodeURIComponent(name)}`);
        if (res.ok) {
          const text = await res.text();
          if (text && text.trim().length > 0) {
            localStorage.setItem(storageKey, text);
          }
        }
      } catch {
        // Fallback to ReactEDM's remote fetch if backend is unreachable
      }
    }),
  );
}

export default function MedmTab() {
  const [activePresetId, setActivePresetId] = useState<string>(MEDM_PRESETS[0].id);
  const [fileName, setFileName] = useState<string>(MEDM_PRESETS[0].fileName);
  const [macroP, setMacroP] = useState<string>(MEDM_PRESETS[0].P);
  const [macroR, setMacroR] = useState<string>(MEDM_PRESETS[0].R);
  const [applied, setApplied] = useState({
    fileName: MEDM_PRESETS[0].fileName,
    P: MEDM_PRESETS[0].P,
    R: MEDM_PRESETS[0].R,
    nonce: 0,
  });
  const [ready, setReady] = useState<boolean>(false);

  useEffect(() => {
    let cancelled = false;
    setReady(false);
    const preset = MEDM_PRESETS.find((p) => p.fileName === applied.fileName);
    const filesToWarm = [applied.fileName, ...(preset?.relatedFiles ?? [])];
    preloadAdlToLocalStorage(filesToWarm).finally(() => {
      if (!cancelled) setReady(true);
    });
    return () => {
      cancelled = true;
    };
  }, [applied]);

  const selectPreset = (preset: MedmPreset) => {
    setActivePresetId(preset.id);
    setFileName(preset.fileName);
    setMacroP(preset.P);
    setMacroR(preset.R);
    setApplied((prev) => ({
      fileName: preset.fileName,
      P: preset.P,
      R: preset.R,
      nonce: prev.nonce + 1,
    }));
  };

  const applyCustom = (e: React.FormEvent) => {
    e.preventDefault();
    setActivePresetId('custom');
    setApplied((prev) => ({
      fileName: fileName.trim(),
      P: macroP.trim(),
      R: macroR.trim(),
      nonce: prev.nonce + 1,
    }));
  };

  const resetTabs = () => {
    const keys: string[] = [];
    for (let i = 0; i < localStorage.length; i++) {
      const k = localStorage.key(i);
      if (k && (k.startsWith('edm-tabs-') || k.startsWith('edm-active-tab-'))) {
        keys.push(k);
      }
    }
    keys.forEach((k) => localStorage.removeItem(k));
    setApplied((prev) => ({ ...prev, nonce: prev.nonce + 1 }));
  };

  return (
    <div className="flex flex-col gap-4 p-4 text-slate-900">
      {/* Preset & Macro Selector Card */}
      <div className="rounded-xl border border-slate-200 bg-white/95 p-4 shadow-sm">
        <div className="mb-3 flex flex-wrap items-center justify-between gap-2">
          <div className="flex items-center gap-2">
            <Browsers size={22} className="text-indigo-600" />
            <div>
              <h2 className="text-base font-bold text-slate-900">
                Web MEDM / Phoebus Screen Viewer (Finch ReactEDM)
              </h2>
              <p className="text-xs text-slate-500">
                Scroll over the screen to zoom; click Related Display menus inside the MEDM canvas to open sub-screens in tabs.
              </p>
            </div>
          </div>

          <button
            type="button"
            onClick={resetTabs}
            className="flex items-center gap-1.5 rounded-lg border border-slate-200 bg-slate-100 px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-200"
          >
            <ArrowCounterClockwise size={15} />
            Reset Sub-Tabs
          </button>
        </div>

        {/* 1-Click Presets */}
        <div className="mb-3 flex flex-wrap gap-2">
          {MEDM_PRESETS.map((preset) => (
            <button
              key={preset.id}
              type="button"
              onClick={() => selectPreset(preset)}
              title={preset.description}
              className={`rounded-lg px-3 py-1.5 text-xs font-semibold transition ${
                activePresetId === preset.id
                  ? 'bg-indigo-600 text-white shadow-sm'
                  : 'border border-slate-200 bg-slate-50 text-slate-700 hover:bg-slate-100'
              }`}
            >
              {preset.label}
            </button>
          ))}
        </div>

        {/* Custom ADL / Macro Form */}
        <form onSubmit={applyCustom} className="flex flex-wrap items-end gap-3 border-t border-slate-100 pt-3">
          <label className="flex flex-col gap-1 text-xs font-medium text-slate-600">
            Screen File (.adl / .bob)
            <input
              type="text"
              value={fileName}
              onChange={(e) => setFileName(e.target.value)}
              placeholder="ADBase.adl"
              className="w-48 rounded-lg border border-slate-300 bg-slate-50 px-2.5 py-1.5 font-mono text-xs text-slate-900"
            />
          </label>
          <label className="flex flex-col gap-1 text-xs font-medium text-slate-600">
            Macro P
            <input
              type="text"
              value={macroP}
              onChange={(e) => setMacroP(e.target.value)}
              placeholder="ALSPSD:BASLER162:"
              className="w-52 rounded-lg border border-slate-300 bg-slate-50 px-2.5 py-1.5 font-mono text-xs text-slate-900"
            />
          </label>
          <label className="flex flex-col gap-1 text-xs font-medium text-slate-600">
            Macro R / M
            <input
              type="text"
              value={macroR}
              onChange={(e) => setMacroR(e.target.value)}
              placeholder="cam1:"
              className="w-36 rounded-lg border border-slate-300 bg-slate-50 px-2.5 py-1.5 font-mono text-xs text-slate-900"
            />
          </label>
          <button
            type="submit"
            className="rounded-lg bg-slate-900 px-4 py-1.5 text-xs font-semibold text-white hover:bg-slate-800"
          >
            Load Screen
          </button>
        </form>
      </div>

      {/* Finch ReactEDM Canvas */}
      <div className="min-h-[34rem] overflow-auto rounded-xl border border-slate-200 bg-white/90 p-4 shadow-sm">
        {ready ? (
          <ReactEDM
            key={`${applied.fileName}-${applied.P}-${applied.R}-${applied.nonce}`}
            fileName={applied.fileName}
            P={applied.P}
            R={applied.R}
          />
        ) : (
          <div className="flex h-64 items-center justify-center text-sm text-slate-500">
            Loading MEDM screen {applied.fileName}...
          </div>
        )}
      </div>
    </div>
  );
}
