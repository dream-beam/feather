import type { BeamlineElement, BeamlineLiveState, BeamlineModel } from '../types';
import type { BeamlineGeometry, ChiefRay } from '../utils/geometry';
import { dot } from '../utils/vec';
import { parseEmission, parseFocusing, parseLineSpacing, type SourceBeam } from './parse';

/** Second moments of (x, x', z, z'), row-major 4 x 4. Metres and radians. */
type Moments = number[][];

/** Rms beam size at one place, m. */
export type BeamSize = { x: number; z: number };

export type Envelope = {
  /**
   * Rms size in a drift.
   *
   * @param drift - 0 from the source to the first element, 1 after the first element, ...
   * @param distance - Distance from the start of the drift, m.
   */
  sizeAt: (drift: number, distance: number) => BeamSize;
  /** Rms divergence in the plane of incidence on arrival at each element, rad. */
  incidentDivergence: number[];
};

const transform = (m: number[][], s: Moments): Moments => {
  const left = m.map((row) => s[0].map((_, j) => row.reduce((t, v, k) => t + v * s[k][j], 0)));
  return left.map((row) => m.map((mRow) => row.reduce((t, v, k) => t + v * mRow[k], 0)));
};

const drift = (d: number): number[][] => [
  [1, d, 0, 0],
  [0, 1, 0, 0],
  [0, 0, 1, d],
  [0, 0, 0, 1],
];

/** Error function, Abramowitz & Stegun 7.1.26 (1.5e-7). */
function erf(x: number): number {
  const t = 1 / (1 + 0.3275911 * Math.abs(x));
  const poly =
    t *
    (0.254829592 + t * (-0.284496736 + t * (1.421413741 + t * (-1.453152027 + t * 1.061405429))));
  return Math.sign(x) * (1 - poly * Math.exp(-x * x));
}

/** Moments of a Gaussian beam after a centred aperture cuts coordinate `i` at +/- half. */
function cut(s: Moments, i: number, half: number): Moments {
  const variance = s[i][i];
  if (!(half > 0) || variance <= 0) return s;
  const a = half / Math.sqrt(variance);
  if (a > 5) return s;
  const inside = erf(a / Math.SQRT2);
  // Below this the beam fills the aperture uniformly and the formula loses precision.
  const kept =
    a < 0.05 ? (a * a) / 3 : 1 - (2 * a * Math.exp((-a * a) / 2)) / Math.sqrt(2 * Math.PI) / inside;
  const loss = (1 - kept) / variance;
  return s.map((row, j) => row.map((v, k) => v - s[j][i] * s[i][k] * loss));
}

/** Focusing power of an element in 1/m, across and along its surface. */
function powers(element: BeamlineElement, tangentialRadius?: number): [number, number] {
  const { sagittal, tangential } = parseFocusing(element);
  if (tangentialRadius && tangentialRadius > 0) {
    return [sagittal, 2 / (tangentialRadius * Math.cos(element.angleIn))];
  }
  return [sagittal, tangential];
}

function initialMoments({ sizeX, sizeZ, divergenceX, divergenceZ }: SourceBeam): Moments {
  const sigmas = [sizeX, divergenceX, sizeZ, divergenceZ];
  return sigmas.map((v, i) => sigmas.map((_, j) => (i === j ? v * v : 0)));
}

/**
 * Follow the rms beam size through the beamline.
 *
 * Linear optics with Gaussian moments: drifts, thin-lens focusing by curved mirrors
 * ideal lenses and variable-line-spacing gratings, and apertures. Aberrations, diffraction and the angular
 * acceptance of crystals are left out.
 *
 * @param ray - Chief ray, for the angles at the current positions. Nominal ones otherwise.
 * @param wavelengthRatio - As for `traceChiefRay`.
 * @returns Null when the file does not give the source size and divergence.
 */
export function computeEnvelope(
  model: BeamlineModel,
  geometry: BeamlineGeometry,
  live: BeamlineLiveState = {},
  ray?: ChiefRay,
  wavelengthRatio = 1,
): Envelope | null {
  const { beam } = parseEmission(model.source);
  if (!beam) return null;
  /** Moments at the start of each drift, in the outgoing beam frame. */
  const starts: Moments[] = [initialMoments(beam)];
  const incidentDivergence: number[] = [];
  let frame = { x: geometry.poses[0]?.beamIn.x, z: geometry.poses[0]?.beamIn.z };
  let previousImage = 0;

  for (const element of model.elements) {
    const { axes, beamOut } = geometry.poses[element.index];
    let s = transform(drift(previousImage + element.p), starts[starts.length - 1]);

    // Into the frame of the element, whose x axis may be rolled about the beam.
    const [c, r] = [dot(axes.x, frame.x), dot(axes.x, frame.z)];
    s = transform(
      [
        [c, 0, r, 0],
        [0, c, 0, r],
        [-r, 0, c, 0],
        [0, -r, 0, c],
      ],
      s,
    );
    incidentDivergence.push(Math.sqrt(Math.max(0, s[3][3])));

    const { bounds } = element;
    if (bounds && element.kind !== 'stop') {
      s = cut(s, 0, (bounds.xMax - bounds.xMin) / 2);
      // A surface of length L is seen from the beam as L times the grazing angle.
      s = cut(s, 2, ((bounds.yMax - bounds.yMin) / 2) * Math.cos(element.angleIn));
    }

    const [px, pz] = powers(element, live[element.index]?.parameters?.tangentialRadius);
    const isStraight = Math.abs(element.angleIn + element.angleOut - Math.PI) < 1e-9;
    const flip = isStraight ? 1 : -1; // a reflection turns the beam over
    // Unequal angles stretch the beam; one for mirrors and symmetric crystals.
    const { index } = element;
    const grazingIn = Math.sin(ray?.glancing[index] ?? Math.PI / 2 - element.angleIn);
    const grazingOut = Math.sin(ray?.exitGlancing[index] ?? Math.PI / 2 - element.angleOut);
    const stretch = isStraight ? 1 : Math.abs(grazingOut / grazingIn);
    // A varying line spacing deflects more or less along the surface, like a lens.
    // The groove vector follows from the nominal angles, so the energy is not needed.
    const groove = (Math.sin(element.angleOut) - Math.sin(element.angleIn)) * wavelengthRatio;
    const spacing = isStraight
      ? 0
      : (groove * parseLineSpacing(element)) / (grazingIn * grazingOut);
    s = transform(
      [
        [1, 0, 0, 0],
        [-px, 1, 0, 0],
        [0, 0, flip * stretch, 0],
        [0, 0, flip * (spacing - pz), flip / stretch],
      ],
      s,
    );
    starts.push(s);
    frame = { x: beamOut.x, z: beamOut.z };
    previousImage = element.q;
  }

  return {
    incidentDivergence,
    sizeAt: (index, distance) => {
      const s = transform(drift(distance), starts[index]);
      return { x: Math.sqrt(Math.max(0, s[0][0])), z: Math.sqrt(Math.max(0, s[2][2])) };
    },
  };
}
