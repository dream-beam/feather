import { bandColor, type Band } from './spectrum';

type SpectrumBarProps = {
  /** Null for a monochromatic beam. */
  band: Band | null;
  /** Energy a crystal selects, eV, to mark in the band. */
  energy?: number;
};

const GRADIENT = `linear-gradient(to right, ${[0, 0.25, 0.5, 0.75, 1]
  .map((position) => bandColor(position))
  .join(', ')})`;

/** Digits that keep the ends of a narrow band distinct. */
const formatEnergy = (energy: number, width: number): string => energy.toFixed(width < 20 ? 1 : 0);

/** Selected energy, and where it falls in the incoming band. */
export default function SpectrumBar({ band, energy }: SpectrumBarProps) {
  const position = band && energy ? (energy - band.low) / (band.high - band.low) : -1;
  return (
    <div className="min-w-0 text-xs text-slate-700">
      {energy && (
        <p className="flex justify-between gap-2">
          <span>Mono energy</span>
          <output className="font-medium tabular-nums text-slate-900">
            {energy.toFixed(1)} eV
          </output>
        </p>
      )}
      {band && (
        <div className="flex h-6 items-center gap-2 tabular-nums">
          <span>{formatEnergy(band.low, band.high - band.low)}</span>
          <div className="relative h-2 flex-1 rounded" style={{ background: GRADIENT }}>
            {position >= 0 && position <= 1 && (
              <span
                className="absolute -top-1 h-4 w-0.5 -translate-x-1/2 bg-slate-900"
                style={{ left: `${100 * position}%` }}
              />
            )}
          </div>
          <span>{formatEnergy(band.high, band.high - band.low)}</span>
        </div>
      )}
    </div>
  );
}
