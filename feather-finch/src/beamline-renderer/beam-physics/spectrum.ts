import type { CrystalReflection } from './parse';

/** hc, eV·Å. */
const HC = 12398.4198;
/** Photon energies the display can span, eV. */
export const ENERGY_RANGE = { min: 2400, max: 12000 } as const;
/** Widest band, eV. */
export const MAX_BANDWIDTH = ENERGY_RANGE.max - ENERGY_RANGE.min;

/** sRGB, 0-255. */
type Rgb = [number, number, number];
/** Beam before the monochromator: every energy at once. */
const UNFILTERED: Rgb = [240, 180, 0];

export type Band = { low: number; high: number };

/**
 * Photon energy a crystal selects at a glancing angle, with the refraction correction.
 *
 * @param glancing - Angle between ray and lattice planes, rad.
 * @returns Energy in eV.
 */
export const braggEnergy = (
  { dSpacing, refraction }: CrystalReflection,
  glancing: number,
): number => (HC / (2 * dSpacing * Math.sin(glancing))) * (1 + refraction);

/** Band of a given full width around an energy, shifted if needed to stay in range. */
export function bandAround(energy: number, bandwidth: number): Band {
  const width = Math.min(bandwidth, MAX_BANDWIDTH);
  const low = Math.max(ENERGY_RANGE.min, Math.min(energy - width / 2, ENERGY_RANGE.max - width));
  return { low, high: low + width };
}

/** Rms width of the selected line, eV: Darwin width and beam divergence. */
export const lineWidth = (
  { bandwidth }: CrystalReflection,
  energy: number,
  glancing: number,
  divergence: number,
): number => energy * Math.hypot(bandwidth / Math.sqrt(12), divergence / Math.tan(glancing));

/** Red, green and blue sensitivities across the band; 0 is its low-energy end. */
const sensitivities = (position: number): Rgb =>
  [0.1, 0.5, 0.9].map((peak) => Math.exp(-(((position - peak) / 0.2) ** 2) / 2)) as Rgb;

const toCss = (rgb: Rgb): string => `rgb(${rgb.map((v) => Math.round(v)).join(', ')})`;

function display(weights: Rgb): Rgb {
  const top = Math.max(...weights) || 1;
  return weights.map((v) => 20 + 205 * (v / top)) as Rgb;
}

/** Same as numbers from 0 to 1, for drawing. */
export const bandRgb = (position: number): Rgb =>
  display(sensitivities(position)).map((v) => v / 255) as Rgb;

/** Color of one energy, given as a position (0 to 1) in the band. */
export const bandColor = (position: number): string => toCss(display(sensitivities(position)));

export const UNFILTERED_RGB = UNFILTERED.map((v) => v / 255) as Rgb;
export const UNFILTERED_COLOR = toCss(UNFILTERED);

export type ExitBeam = {
  color: string;
  /** True when the selected energy is not in the band. */
  isOutside: boolean;
  mean: number;
  rms: number;
};

/**
 * Spectrum and color of the beam after the monochromator.
 *
 * The incoming spectrum is flat over `band`. The color weighs red, green and blue
 * by the outgoing spectrum, and fades to the unfiltered color as the
 * monochromator lets more of the band through.
 *
 * @param energy - Energy the monochromator selects, eV.
 * @param width - Rms width of the selected line, eV.
 */
export function exitBeam(band: Band, energy: number, width: number): ExitBeam {
  const STEPS = 200;
  const bandwidth = band.high - band.low;
  const from = Math.max(band.low, energy - 5 * width);
  const to = Math.min(band.high, energy + 5 * width);
  let [flux, first, second] = [0, 0, 0];
  const weights: Rgb = [0, 0, 0];
  const step = Math.max(0, to - from) / STEPS;
  for (let i = 0; i < STEPS && step > 0; i++) {
    const e = from + (i + 0.5) * step;
    const passed = Math.exp(-(((e - energy) / width) ** 2) / 2) * step;
    flux += passed;
    first += passed * e;
    second += passed * (e - energy) ** 2;
    sensitivities((e - band.low) / bandwidth).forEach((v, c) => {
      weights[c] += v * passed;
    });
  }
  const mean = flux > 0 ? first / flux : energy;
  const rms = flux > 0 ? Math.sqrt(Math.max(0, second / flux - (mean - energy) ** 2)) : 0;
  const isOutside = energy < band.low || energy > band.high;
  const nearest = Math.max(0, Math.min(1, (energy - band.low) / bandwidth));
  const pure = display(flux > 0 ? weights : sensitivities(nearest));
  const unfiltered = flux / bandwidth;
  return {
    color: toCss(pure.map((v, c) => v + (UNFILTERED[c] - v) * unfiltered) as Rgb),
    isOutside,
    mean,
    rms,
  };
}
