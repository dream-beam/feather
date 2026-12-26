import { parseEmission } from '../beam-physics/parse';
import { toNumber } from '../utils/json';
import type { BeamlineLiveState, BeamlineModel } from '../types';
import type { BeamlineGeometry } from '../utils/geometry';

/** hc, eV·m. */
const HC = 12398.4198e-10;

/** A flat pre-mirror followed by a plane VLS grating with a variable included angle. */
export type Pgm = {
  preMirror: number;
  grating: number;
  /** Energy the file is aligned for, eV. */
  energy: number;
  /** Groove density, 1/m, and its linear variation, 1/m². */
  n0: number;
  n1: number;
  /** Distances from the source and to the exit slits, m. */
  r1: number;
  r2: number;
  /** Distance between the pole of the pre-mirror and the pole of the grating, m. */
  gap: number;
  /** Nominal grazing angles, rad. */
  nominal: PgmAngles;
};

/** Grazing angles, rad. */
export type PgmAngles = {
  /** On the pre-mirror. */
  preMirror: number;
  /** Tilt of the grating surface from the beam arriving at the pre-mirror. */
  grating: number;
};

/**
 * Find a VIA-VLS monochromator in a beamline.
 *
 * It needs a mirror directly before a plane VLS grating, deflecting the other way in
 * the same plane, a single photon energy, and a slit or screen after the grating to
 * focus on.
 */
export function findPgm(model: BeamlineModel, geometry: BeamlineGeometry): Pgm | null {
  const grating = model.elements.find(({ kind }) => kind === 'grating');
  const preMirror = grating && model.elements[grating.index - 1];
  const { energy } = parseEmission(model.source);
  if (!grating || preMirror?.kind !== 'mirror' || !energy) return null;
  if (Math.cos(grating.azimuth) > -0.999) return null;

  const n0 = toNumber(grating.raw.ruling);
  const n1 = toNumber(grating.raw.ruling_coeff_linear);
  const slit = model.elements.find(
    ({ index, kind }) => index > grating.index && (kind === 'slit' || kind === 'screen'),
  );
  if (!n0 || !n1 || !slit) return null;

  const distance = (index: number) => geometry.poses[index].distance;
  return {
    preMirror: preMirror.index,
    grating: grating.index,
    energy,
    n0,
    n1,
    r1: distance(grating.index),
    r2: distance(slit.index) - distance(grating.index),
    gap: distance(grating.index) - distance(preMirror.index),
    nominal: {
      preMirror: Math.PI / 2 - preMirror.angleIn,
      grating: Math.PI - 2 * preMirror.angleIn - (Math.PI / 2 - grating.angleIn),
    },
  };
}

/**
 * Angles that keep the beam focused on the exit slits at a photon energy.
 *
 * Small-angle VIA-VLS relations, with grazing angles a (in) and b (out):
 *
 *     diffraction   b² - a² = 2 λ n0
 *     focus         a² / r1 + b² / r2 = λ n1
 *     fixed exit    2 θ = a + b
 *
 * The first two are linear in a² and b², so both angles scale as the square root of
 * the wavelength and b / a is constant. `b` is then refined with the exact grating
 * equation, to keep the exit direction.
 *
 * @returns Null when no real angle satisfies them.
 */
export function viaVlsAngles({ n0, n1, r1, r2 }: Pgm, energy: number): PgmAngles | null {
  const wavelength = HC / energy;
  const a2 = (wavelength * (n1 - (2 * n0) / r2)) / (1 / r1 + 1 / r2);
  if (!(a2 > 0)) return null;
  const a = Math.sqrt(a2);
  const cosB = Math.cos(a) - wavelength * n0;
  if (Math.abs(cosB) > 1) return null;
  const b = Math.acos(cosB);
  // With a fixed exit, the grating surface is tilted by b from the incoming beam.
  return { preMirror: (a + b) / 2, grating: b };
}

/** Energy at which one of the angles has a given value: they fall as energy rises. */
export function energyAt(
  pgm: Pgm,
  which: keyof PgmAngles,
  angle: number,
  range: { min: number; max: number },
): number {
  let [low, high] = [range.min, range.max];
  for (let i = 0; i < 50; i++) {
    const middle = Math.sqrt(low * high);
    if ((viaVlsAngles(pgm, middle)?.[which] ?? 0) > angle) low = middle;
    else high = middle;
  }
  return Math.sqrt(low * high);
}

/**
 * Movements that bring the monochromator to given angles.
 *
 * The grating turns about its pole. The pre-mirror turns about a point of its
 * extended surface next to the grating, halfway up the beam offset, as in SX-700
 * designs: the beam then stays on the grating pole within tens of micrometres.
 */
export function pgmMovements(pgm: Pgm, angles: PgmAngles): BeamlineLiveState {
  const { nominal, gap } = pgm;
  const arm = (gap * Math.cos(2 * nominal.preMirror)) / Math.cos(nominal.preMirror);
  // shadow4: a positive rotation about x lowers the downstream end.
  const turn = nominal.preMirror - angles.preMirror;
  return {
    [pgm.preMirror]: {
      movement: {
        rotationX: turn,
        offsetY: arm * (1 - Math.cos(turn)),
        offsetZ: arm * Math.sin(turn),
      },
    },
    // The grating faces down, so raising its downstream end is positive.
    [pgm.grating]: { movement: { rotationX: angles.grating - nominal.grating } },
  };
}
