type LogSliderProps = {
  label: string;
  value: number;
  /** Smallest non-zero value; the left end of the slider is zero. */
  min: number;
  max: number;
  format: (value: number) => string;
  onChange: (value: number) => void;
};

const STEPS = 100;

/** Logarithmic slider whose left end is exactly zero. */
export default function LogSlider({ label, value, min, max, format, onChange }: LogSliderProps) {
  const position = value <= 0 ? 0 : 1 + ((STEPS - 1) * Math.log(value / min)) / Math.log(max / min);
  const valueAt = (step: number) => {
    if (step <= 0) return 0;
    if (step >= STEPS) return max;
    return Number((min * (max / min) ** ((step - 1) / (STEPS - 1))).toPrecision(2));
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
