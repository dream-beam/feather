type LogSliderProps = {
  label: string;
  value: number;
  /** Smallest non-zero value. */
  min: number;
  max: number;
  /** The left end of the slider is zero instead of `min`. */
  hasZero?: boolean;
  /** Significant digits kept. */
  digits?: number;
  format: (value: number) => string;
  onChange: (value: number) => void;
};

const STEPS = 200;

/** Logarithmic slider, with zero at its left end if wanted. */
export default function LogSlider({
  label,
  value,
  min,
  max,
  hasZero = true,
  digits = 2,
  format,
  onChange,
}: LogSliderProps) {
  const first = hasZero ? 1 : 0;
  const position =
    value <= 0 ? 0 : first + ((STEPS - first) * Math.log(value / min)) / Math.log(max / min);
  const valueAt = (step: number) => {
    if (step <= 0) return hasZero ? 0 : min;
    if (step >= STEPS) return max;
    return Number((min * (max / min) ** ((step - first) / (STEPS - first))).toPrecision(digits));
  };
  return (
    <label className="min-w-0 text-xs text-slate-700">
      <span className="flex justify-between gap-2">
        <span>{label}</span>
        <span className="font-medium tabular-nums text-slate-900">{format(value)}</span>
      </span>
      <input
        type="range"
        min={0}
        max={STEPS}
        step={1}
        value={Math.round(position)}
        aria-valuetext={format(value)}
        onChange={(event) => onChange(valueAt(Number(event.target.value)))}
        className="h-6 w-full accent-sky-900"
      />
    </label>
  );
}
