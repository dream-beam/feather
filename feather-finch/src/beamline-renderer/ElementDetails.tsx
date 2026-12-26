import type { BeamlineElement, ElementLiveState } from './types';
import { formatGrazing, formatLength } from './utils/format';
import type { ElementPose, RayCrossing } from './utils/geometry';
import { KIND_LABELS } from './utils/parseBeamline';

type ElementDetailsProps = {
  element: BeamlineElement;
  pose: ElementPose;
  state?: ElementLiveState;
  /** Null when the beam does not reach the element. */
  crossing: RayCrossing | null;
  /** Rows from an add-on. */
  extraRows?: [string, string][];
  onClose: () => void;
};

/** Card describing the selected element: geometry from the file, live values from PVs. */
export default function ElementDetails({
  element,
  pose,
  state,
  crossing,
  extraRows = [],
  onClose,
}: ElementDetailsProps) {
  const { bounds, kind } = element;
  const isReflective = !['slit', 'stop', 'filter', 'lens', 'screen'].includes(kind);
  const rows: [string, string][] = [['From source', formatLength(pose.distance)]];
  if (isReflective) {
    rows.push(['Grazing angle', formatGrazing(element.angleIn)]);
    if (Math.abs(element.angleOut - element.angleIn) > 1e-9) {
      rows.push(['Exit angle', formatGrazing(element.angleOut)]);
    }
  }
  rows.push([
    kind === 'slit' ? 'Opening' : 'Size',
    bounds
      ? `${formatLength(bounds.xMax - bounds.xMin)} × ${formatLength(bounds.yMax - bounds.yMin)}`
      : 'Not in file',
  ]);
  if (element.surface) rows.push(['Surface', element.surface]);
  if (element.material) rows.push(['Material', element.material]);
  rows.push([
    'Beam offset x, z',
    crossing ? `${formatLength(crossing.x)}, ${formatLength(crossing.z)}` : 'No beam',
  ]);
  rows.push(...extraRows);

  return (
    <section
      aria-label={`${element.name} details`}
      className="absolute bottom-2 left-2 max-h-[calc(100%-1rem)] w-60 overflow-y-auto rounded-md border border-slate-300 bg-white/95 p-3 text-xs text-slate-700 shadow-sm"
    >
      <div className="mb-2 flex items-start justify-between gap-2">
        <div className="min-w-0">
          <h4 className="break-words text-sm font-medium text-sky-900">{element.name}</h4>
          <p>{KIND_LABELS[kind]}</p>
        </div>
        <button
          type="button"
          aria-label="Close details"
          onClick={onClose}
          className="-mr-1 -mt-1 h-8 w-8 shrink-0 rounded text-lg leading-none hover:bg-slate-100"
        >
          ×
        </button>
      </div>
      <dl className="grid grid-cols-[auto_1fr] gap-x-3 gap-y-1">
        {rows.map(([label, value]) => (
          <div key={label} className="contents">
            <dt>{label}</dt>
            <dd className="text-right font-medium tabular-nums text-slate-900">{value}</dd>
          </div>
        ))}
      </dl>
      {state?.readouts && state.readouts.length > 0 && (
        <dl className="mt-2 grid grid-cols-[1fr_auto] gap-x-3 gap-y-1 border-t border-slate-200 pt-2">
          {state.readouts.map(({ label, value, units, connected }) => (
            <div key={label} className="contents">
              <dt className="truncate">{label}</dt>
              <dd className="text-right font-medium tabular-nums text-slate-900">
                {connected
                  ? `${typeof value === 'number' ? Number(value.toPrecision(5)) : value} ${units ?? ''}`
                  : 'Disconnected'}
              </dd>
            </div>
          ))}
        </dl>
      )}
    </section>
  );
}
