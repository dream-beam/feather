import { useEffect, useMemo, useRef, useState, type PointerEvent } from 'react';
import ElementDetails from './ElementDetails';
import { KIND_COLORS } from './palette';
import type {
  AzimuthConvention,
  BeamlineLayoutMode,
  BeamlineLiveState,
  BeamlineModel,
  BeamlineViewPreset,
} from './types';
import type { BeamAddOn } from './utils/addOn';
import { BeamlineScene, type LabelAnchor } from './utils/BeamlineScene';
import { computeDisplayLayout } from './utils/displayLayout';
import { cn } from './utils/cn';
import { formatLength } from './utils/format';
import { computeGeometry, traceChiefRay } from './utils/geometry';
import { parseBeamline } from './utils/parseBeamline';

export type BeamlineRendererProps = {
  /** syned or shadow4 beamline: the output of `beamline.to_json()`, as text or object. Keep the reference stable between renders. */
  beamline: unknown;
  /** Live positions and states, keyed by element index. */
  live?: BeamlineLiveState;
  /** False when the beam is off at the source, null when that is not known. */
  beamOn?: boolean | null;
  /** Initial layout: `schematic` compresses drifts, `scale` keeps distances linear. */
  defaultLayout?: BeamlineLayoutMode;
  /** Enlarges the drawn elements. */
  elementScale?: number;
  /** `scale` layout only: divides distances along the source axis. */
  lengthCompression?: number;
  /**
   * Photon wavelength relative to the one the file is aligned for. Changes where
   * gratings send the beam.
   */
  wavelengthRatio?: number;
  /** Exaggerates movements and beam offsets in the drawing. Readouts stay true. */
  motionGain?: number;
  /** Overrides the convention implied by the file. */
  azimuthConvention?: AzimuthConvention;
  /** Show element names in the view. */
  showLabels?: boolean;
  /** Selected element. Omit to let the component manage selection. */
  selectedElement?: number | null;
  /** Called when the user selects an element, or null when they deselect. */
  onSelectElement?: (index: number | null) => void;
  /** Optional layer that changes how the beam is drawn, e.g. from `useBeamPhysics`. */
  addOn?: BeamAddOn;
  className?: string;
};

const LAYOUTS: { value: BeamlineLayoutMode; label: string }[] = [
  { value: 'schematic', label: 'Schematic' },
  { value: 'scale', label: 'To scale' },
];
const VIEWS: { value: BeamlineViewPreset; label: string }[] = [
  { value: 'iso', label: '3D' },
  { value: 'side', label: 'Side' },
  { value: 'top', label: 'Top' },
];
const NO_LIVE_STATE: BeamlineLiveState = {};
const LABEL_HEIGHT = 22;

const buttonClass = (active: boolean) =>
  cn(
    'h-9 px-3 text-xs font-medium',
    active ? 'bg-sky-900 text-white' : 'bg-white text-sky-900 hover:bg-slate-100',
  );

/** Stack labels above their elements so that none overlap. */
function placeLabels(labels: (HTMLElement | null)[], anchors: LabelAnchor[], width: number): void {
  const placed: { left: number; right: number; top: number }[] = [];
  anchors
    .map((anchor, index) => ({ ...anchor, node: labels[index] }))
    .sort((a, b) => a.x - b.x)
    .forEach(({ x, y, node }) => {
      if (!node) return;
      const chip = node.firstElementChild as HTMLElement;
      const half = chip.offsetWidth / 2;
      const center = Math.min(Math.max(x, half + 4), width - half - 4);
      const [left, right] = [center - half - 3, center + half + 3];
      let top = y - 34 - LABEL_HEIGHT;
      const collides = () =>
        placed.find(
          (p) => left < p.right && right > p.left && Math.abs(top - p.top) < LABEL_HEIGHT,
        );
      for (let hit = collides(); hit; hit = collides()) top = hit.top - LABEL_HEIGHT;
      placed.push({ left, right, top });
      chip.style.transform = `translate(${center - half}px, ${top}px)`;
      const leader = node.lastElementChild as HTMLElement;
      leader.style.transform = `translate(${x}px, ${top + LABEL_HEIGHT - 2}px)`;
      leader.style.height = `${Math.max(0, y - top - LABEL_HEIGHT - 4)}px`;
      node.style.visibility = x < 0 || x > width ? 'hidden' : 'visible';
    });
}

/**
 * Interactive 3D view of a beamline described by a syned or shadow4 file.
 *
 * A WebGL counterpart of the OASYS2 Beamline Renderer that can also move with the
 * real instrument: feed `live` yourself, or use `BeamlineRendererOphyd` to bind it
 * to PVs. Drag to orbit, scroll or pinch to zoom, select an element for details.
 */
export default function BeamlineRenderer({ beamline, className, ...props }: BeamlineRendererProps) {
  const parsed = useMemo(() => {
    try {
      return { model: parseBeamline(beamline), error: null };
    } catch (error) {
      return { model: null, error: (error as Error).message };
    }
  }, [beamline]);

  if (!parsed.model) {
    return (
      <div
        role="alert"
        className={cn('rounded-md border border-red-300 p-4 text-sm text-red-800', className)}
      >
        Could not load this beamline. {parsed.error}
      </div>
    );
  }
  return <BeamlineView model={parsed.model} className={className} {...props} />;
}

type BeamlineViewProps = Omit<BeamlineRendererProps, 'beamline'> & { model: BeamlineModel };

function BeamlineView({
  model,
  live = NO_LIVE_STATE,
  beamOn = true,
  defaultLayout = 'schematic',
  elementScale = 1.5,
  lengthCompression = 1,
  motionGain = 1,
  wavelengthRatio = 1,
  azimuthConvention,
  showLabels = true,
  selectedElement,
  onSelectElement,
  addOn,
  className,
}: BeamlineViewProps) {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const viewportRef = useRef<HTMLDivElement>(null);
  const sceneRef = useRef<BeamlineScene | null>(null);
  const labelRefs = useRef<(HTMLElement | null)[]>([]);
  const pressRef = useRef<{ x: number; y: number } | null>(null);
  const [hasWebGL, setHasWebGL] = useState(true);
  const [mode, setMode] = useState(defaultLayout);
  const [view, setView] = useState<BeamlineViewPreset>('iso');
  const [ownSelection, setOwnSelection] = useState<number | null>(null);

  const requested = selectedElement === undefined ? ownSelection : selectedElement;
  const selected = requested !== null && model.elements[requested] ? requested : null;
  const select = (index: number | null) => {
    setOwnSelection(index);
    onSelectElement?.(index);
  };

  const geometry = useMemo(
    () => computeGeometry(model, azimuthConvention),
    [model, azimuthConvention],
  );
  const layout = useMemo(
    () => computeDisplayLayout(geometry, { mode, lengthCompression }),
    [geometry, mode, lengthCompression],
  );
  const ray = useMemo(
    () => traceChiefRay(model, geometry, live, wavelengthRatio),
    [model, geometry, live, wavelengthRatio],
  );
  const appearance = useMemo(
    () => addOn?.({ model, geometry, live, ray, wavelengthRatio }),
    [addOn, model, geometry, live, ray, wavelengthRatio],
  );

  useEffect(() => {
    const canvas = canvasRef.current;
    const viewport = viewportRef.current;
    if (!canvas || !viewport) return;
    let scene: BeamlineScene;
    try {
      scene = new BeamlineScene(canvas, (anchors) =>
        placeLabels(labelRefs.current, anchors, viewport.clientWidth),
      );
    } catch {
      setHasWebGL(false);
      return;
    }
    sceneRef.current = scene;
    const resize = () => scene.resize(viewport.clientWidth, viewport.clientHeight);
    resize();
    const observer = new ResizeObserver(resize);
    observer.observe(viewport);
    return () => {
      observer.disconnect();
      scene.dispose();
      sceneRef.current = null;
    };
  }, []);

  useEffect(() => {
    sceneRef.current?.setBeamline({ model, layout, elementScale });
  }, [model, layout, elementScale]);

  useEffect(() => {
    sceneRef.current?.setLive({
      live,
      ray,
      beamOn: beamOn === true,
      motionGain,
      selected,
      appearance,
    });
    // Rebuilding the beamline resets poses, so its inputs belong here too.
  }, [
    live,
    ray,
    beamOn,
    motionGain,
    selected,
    appearance,
    model,
    layout,
    elementScale,
    showLabels,
  ]);

  const handlePointerUp = (event: PointerEvent<HTMLCanvasElement>) => {
    const press = pressRef.current;
    pressRef.current = null;
    if (!press || Math.hypot(event.clientX - press.x, event.clientY - press.y) > 5) return;
    const rect = event.currentTarget.getBoundingClientRect();
    select(sceneRef.current?.pick(event.clientX - rect.left, event.clientY - rect.top) ?? null);
  };

  const stopped = ray.stoppedAt === null ? null : model.elements[ray.stoppedAt];
  const isPartial = Object.values(live).some(({ status }) => status === 'disconnected');
  const beamPath = stopped
    ? `Beam ${ray.stopReason === 'missed' ? 'lost' : 'stopped'} at ${stopped.name}`
    : (appearance?.status ?? 'Beam reaches the end');
  const beamStatus =
    beamOn === null
      ? 'Beam state unknown'
      : !beamOn
        ? 'Beam off'
        : isPartial
          ? `${beamPath} (some PVs disconnected)`
          : beamPath;

  return (
    <div
      className={cn(
        'flex h-[32rem] w-full min-w-72 flex-col overflow-hidden rounded-md border border-slate-300 bg-white',
        className,
      )}
    >
      <div className="flex flex-wrap items-center gap-2 border-b border-slate-200 p-2">
        <div
          role="group"
          aria-label="Layout"
          className="flex overflow-hidden rounded border border-sky-900"
        >
          {LAYOUTS.map(({ value, label }) => (
            <button
              key={value}
              type="button"
              aria-pressed={mode === value}
              className={buttonClass(mode === value)}
              onClick={() => setMode(value)}
            >
              {label}
            </button>
          ))}
        </div>
        <div
          role="group"
          aria-label="View"
          className="flex overflow-hidden rounded border border-sky-900"
        >
          {VIEWS.map(({ value, label }) => (
            <button
              key={value}
              type="button"
              aria-pressed={view === value}
              className={buttonClass(view === value)}
              onClick={() => {
                setView(value);
                sceneRef.current?.setView(value);
              }}
            >
              {label}
            </button>
          ))}
        </div>
        <p role="status" className="ml-auto text-xs text-slate-700">
          {beamStatus}
        </p>
      </div>

      {appearance?.controls}

      <div ref={viewportRef} className="relative min-h-0 flex-1 overflow-hidden bg-slate-50">
        <canvas
          ref={canvasRef}
          aria-label={`3D view of the beamline, ${model.elements.length} elements`}
          className={cn('block h-full w-full touch-none', !hasWebGL && 'hidden')}
          onPointerDown={(event) => {
            pressRef.current = { x: event.clientX, y: event.clientY };
          }}
          onPointerUp={handlePointerUp}
        />
        {!hasWebGL && (
          <p className="p-4 text-sm text-slate-700">
            The 3D view needs WebGL, which this browser does not provide. The element list below
            still works.
          </p>
        )}
        {hasWebGL && showLabels && (
          <div aria-hidden className="pointer-events-none absolute inset-0">
            {model.elements.map((element, i) => (
              <div
                key={element.index}
                ref={(node) => {
                  labelRefs.current[i] = node;
                }}
                style={{ visibility: 'hidden' }}
              >
                <span
                  className={cn(
                    'absolute left-0 top-0 max-w-28 truncate rounded px-1.5 text-xs leading-5',
                    i === selected ? 'bg-sky-900 text-white' : 'bg-white/90 text-slate-800',
                  )}
                >
                  {element.name}
                </span>
                <span className="absolute left-0 top-0 w-px bg-slate-400" />
              </div>
            ))}
          </div>
        )}
        {motionGain !== 1 && (
          <p className="pointer-events-none absolute bottom-1 right-2 text-xs text-slate-600">
            Motion drawn up to ×{motionGain}
          </p>
        )}
        {selected !== null && (
          <ElementDetails
            element={model.elements[selected]}
            pose={geometry.poses[selected]}
            state={live[selected]}
            crossing={beamOn ? (ray.crossings[selected] ?? null) : null}
            extraRows={appearance?.readings?.(selected)}
            onClose={() => select(null)}
          />
        )}
      </div>

      <ol
        aria-label="Beamline elements"
        className="flex shrink-0 gap-1 overflow-x-auto border-t border-slate-200 p-2"
      >
        {model.elements.map((element, i) => (
          <li key={element.index} className="shrink-0">
            <button
              type="button"
              aria-pressed={i === selected}
              title={element.name}
              onClick={() => select(i === selected ? null : i)}
              className={cn(
                'flex h-11 w-32 flex-col justify-center rounded border-b-2 px-2 text-left text-xs',
                i === selected
                  ? 'bg-sky-900 text-white'
                  : 'bg-slate-50 text-slate-800 hover:bg-slate-100',
              )}
              style={{ borderBottomColor: KIND_COLORS[element.kind] }}
            >
              <span className="w-full truncate font-medium">{element.name}</span>
              <span className="w-full truncate tabular-nums">
                {live[i]?.status === 'disconnected'
                  ? 'Disconnected'
                  : formatLength(geometry.poses[i].distance)}
              </span>
            </button>
          </li>
        ))}
      </ol>
    </div>
  );
}
