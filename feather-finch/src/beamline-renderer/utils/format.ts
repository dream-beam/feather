/** Format a length with a unit that keeps the number readable, e.g. `1.2 mm`. */
export function formatLength(metres: number): string {
  const size = Math.abs(metres);
  if (size < 5e-10) return '0';
  const [factor, unit] =
    size >= 1 ? [1, 'm'] : size >= 1e-3 ? [1e3, 'mm'] : size >= 1e-6 ? [1e6, 'µm'] : [1e9, 'nm'];
  return `${Number((metres * factor).toPrecision(5))} ${unit}`;
}

/** Grazing angle: mrad below 100 mrad, degrees above. */
export function formatGrazing(angleFromNormal: number): string {
  const grazing = Math.PI / 2 - angleFromNormal;
  return Math.abs(grazing) < 0.1
    ? `${Number((grazing * 1e3).toPrecision(4))} mrad`
    : `${Number(((grazing * 180) / Math.PI).toPrecision(4))}°`;
}
