type AngleSliderProps = {
  label: string;
  /** All in rad. */
  value: number;
  min: number;
  max: number;
  onChange: (value: number) => void;
};

/** Slider for a grazing angle, shown in mrad. */
export default function AngleSlider({ label, value, min, max, onChange }: AngleSliderProps) {
  const text = `${(value * 1e3).toFixed(2)} mrad`;
  return (
    <label className="min-w-0 text-xs text-slate-700">
      <span className="flex justify-between gap-2">
        <span>{label}</span>
        <span className="font-medium tabular-nums text-slate-900">{text}</span>
      </span>
      <input
        type="range"
        min={min * 1e3}
        max={max * 1e3}
        step={0.01}
        value={value * 1e3}
        aria-valuetext={text}
        onChange={(event) => onChange(Number(event.target.value) / 1e3)}
        className="h-6 w-full accent-sky-900"
      />
    </label>
  );
}
