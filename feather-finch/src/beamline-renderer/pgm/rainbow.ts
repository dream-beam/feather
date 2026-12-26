import type { Envelope } from '../beam-physics/envelope';
import { UNFILTERED_RGB, bandRgb } from '../beam-physics/spectrum';
import type { BeamlineLiveState, BeamlineModel } from '../types';
import { traceChiefRay, type BeamlineGeometry, type RayCrossing } from '../utils/geometry';

/** Relative wavelength step for the derivative. */
const STEP = 1e-5;
/** Opacity where all energies overlap, so the optics show through, and where they are apart. */
const OPACITY = { mixed: 0.35, separated: 0.85 };
/** Energies mixed to color one point. */
const SAMPLES = 15;

/**
 * Offset per relative change of energy, m, along each drift.
 *
 * Apertures are ignored: this says where an energy goes, not whether it passes.
 */
export function computeDispersion(
  model: BeamlineModel,
  geometry: BeamlineGeometry,
  live: BeamlineLiveState,
  wavelengthRatio: number,
): (drift: number, fraction: number) => RayCrossing {
  const open = { ...model, elements: model.elements.map((e) => ({ ...e, bounds: null })) };
  // More energy is less wavelength.
  const [more, less] = [1 - STEP, 1 + STEP].map((change) =>
    traceChiefRay(open, geometry, live, wavelengthRatio * change),
  );
  const slope = (a?: RayCrossing | null, b?: RayCrossing | null): RayCrossing =>
    a && b ? { x: (a.x - b.x) / (2 * STEP), z: (a.z - b.z) / (2 * STEP) } : { x: 0, z: 0 };
  return (drift, fraction) => {
    const from = slope(more.exits[drift - 1], less.exits[drift - 1]);
    const isLast = drift === model.elements.length;
    const to = isLast
      ? slope(more.end, less.end)
      : slope(more.crossings[drift], less.crossings[drift]);
    return {
      x: from.x + (to.x - from.x) * fraction,
      z: from.z + (to.z - from.z) * fraction,
    };
  };
}

type Rgba = [red: number, green: number, blue: number, opacity: number];

/**
 * Color at a point of the beam section, for a flat band.
 *
 * Every energy has its own spot. Where the spots overlap the colors add up to the
 * unfiltered yellow; where dispersion separates them, the rainbow appears.
 *
 * @param point - Position in the section, m.
 * @param spot - Rms size of one energy, m.
 * @param spread - Offset of the high-energy end of the band from its center, m.
 */
export function rainbowColor(point: RayCrossing, spot: RayCrossing, spread: RayCrossing): Rgba {
  // A spot smaller than the sampling would fall between two energies.
  const width = (rms: number, half: number) => Math.max(rms, (2 * Math.abs(half)) / SAMPLES, 1e-12);
  const [wx, wz] = [width(spot.x, spread.x), width(spot.z, spread.z)];
  const logs = Array.from({ length: SAMPLES }, (_, i) => {
    const u = (2 * i) / (SAMPLES - 1) - 1;
    return -(((point.x - u * spread.x) / wx) ** 2 + ((point.z - u * spread.z) / wz) ** 2) / 2;
  });
  const top = Math.max(...logs);
  const weights = logs.map((v) => Math.exp(v - top));
  const total = weights.reduce((sum, v) => sum + v, 0);
  const pure = [0, 0, 0];
  weights.forEach((v, i) =>
    bandRgb(i / (SAMPLES - 1)).forEach((c, k) => {
      pure[k] += (v * c) / total;
    }),
  );
  const brightest = Math.max(...pure);
  // Share of the band present at this point: 1 when all energies overlap.
  const overlap = Math.min(1, total / SAMPLES) ** 1.5;
  const [red, green, blue] = pure.map((c, k) => {
    const vivid = (0.88 * c) / brightest;
    return vivid + (UNFILTERED_RGB[k] - vivid) * overlap;
  });
  return [red, green, blue, OPACITY.separated + (OPACITY.mixed - OPACITY.separated) * overlap];
}

export type RainbowBeam = {
  sizeAt: (drift: number, fraction: number) => { x: number; z: number };
  colorAt: (drift: number, fraction: number, x: number, z: number) => Rgba | null;
};

/**
 * Drawn size and color of a dispersed beam.
 *
 * @param relativeBandwidth - Full bandwidth over energy.
 * @param beamScale - Magnification of sizes and offsets.
 */
export function rainbowBeam(
  envelope: Envelope,
  dispersion: (drift: number, fraction: number) => RayCrossing,
  lengthOf: (drift: number) => number,
  relativeBandwidth: number,
  beamScale: number,
): RainbowBeam {
  const at = (drift: number, fraction: number) => {
    const spot = envelope.sizeAt(drift, fraction * lengthOf(drift));
    const slope = dispersion(drift, fraction);
    const half = relativeBandwidth / 2;
    const spread = { x: slope.x * half, z: slope.z * half };
    const extent = { x: spot.x + Math.abs(spread.x), z: spot.z + Math.abs(spread.z) };
    return { spot, spread, extent };
  };
  return {
    sizeAt: (drift, fraction) => {
      const { extent } = at(drift, fraction);
      return { x: extent.x * beamScale, z: extent.z * beamScale };
    },
    colorAt: (drift, fraction, x, z) => {
      if (relativeBandwidth <= 0) return null;
      const { spot, spread, extent } = at(drift, fraction);
      return rainbowColor({ x: x * extent.x, z: z * extent.z }, spot, spread);
    },
  };
}
