import type { BeamlineElement, BeamlineSource } from '../types';
import { classNameOf, isObject, toNumber, toNumberList, toText } from '../utils/json';
import { TRANSMISSIVE } from '../utils/parseBeamline';

export type CrystalReflection = {
  /** Intrinsic relative bandwidth (Darwin width / tan of the Bragg angle). */
  bandwidth: number;
  /** Å. */
  dSpacing: number;
  /** Relative energy shift due to refraction. */
  refraction: number;
};

/** Focusing power across and along a surface, 1/m. Zero when flat. */
export type Focusing = { sagittal: number; tangential: number };

/** Rms source size (m) and divergence (rad). */
export type SourceBeam = {
  sizeX: number;
  sizeZ: number;
  divergenceX: number;
  divergenceZ: number;
};

export type Emission = {
  /** Photon energy, when the file gives a single one, eV. */
  energy: number | null;
  /** Null when the file does not give sizes and divergences. */
  beam: SourceBeam | null;
};

/** Diamond-structure crystals: lattice parameter (Å) and atomic number. */
const CRYSTALS: Record<string, { lattice: number; z: number }> = {
  Si: { lattice: 5.43102, z: 14 },
  Ge: { lattice: 5.65791, z: 32 },
  Diamond: { lattice: 3.56712, z: 6 },
};

/**
 * Intrinsic relative bandwidths (Darwin width / tan of the Bragg angle), nearly
 * independent of energy. From xraylib structure factors at 8 keV.
 */
const CRYSTAL_BANDWIDTHS: Record<string, number> = {
  'Si 111': 1.35e-4,
  'Si 220': 5.93e-5,
  'Si 311': 2.86e-5,
  'Si 400': 2.57e-5,
  'Si 333': 9.28e-6,
  'Ge 111': 3.14e-4,
  'Ge 220': 1.44e-4,
  'Diamond 111': 5.8e-5,
  'Diamond 220': 2.0e-5,
};
/** Classical electron radius, Å. */
const ELECTRON_RADIUS = 2.81794e-5;

/** Lattice data of a tabulated crystal, or null. */
export function parseCrystal({ raw: oe, kind }: BeamlineElement): CrystalReflection | null {
  const material = toText(oe.material) ?? '';
  const hkl = [oe.miller_index_h, oe.miller_index_k, oe.miller_index_l].map((v) => toNumber(v));
  const bandwidth = CRYSTAL_BANDWIDTHS[`${material} ${hkl.join('')}`];
  if (kind !== 'crystal' || !bandwidth) return null;
  const { lattice, z } = CRYSTALS[material];
  const dSpacing = lattice / Math.hypot(...hkl);
  // delta / sin^2(Bragg angle), which does not depend on the energy.
  const electronDensity = (8 * z) / lattice ** 3;
  const refraction = (2 * ELECTRON_RADIUS * electronDensity * dSpacing ** 2) / Math.PI;
  return { bandwidth, dSpacing, refraction };
}

/** Thin-lens powers of a curved surface at its nominal incidence angle. */
export function parseFocusing({ raw: oe, kind, angleIn }: BeamlineElement): Focusing {
  const flat = { sagittal: 0, tangential: 0 };
  if (kind === 'lens') {
    const power = (f: unknown) => (toNumber(f) !== 0 ? 1 / toNumber(f) : 0);
    return { sagittal: power(oe.focal_x), tangential: power(oe.focal_y) };
  }
  const shape = oe.surface_shape;
  if (!isObject(shape) || TRANSMISSIVE.has(kind)) return flat;
  const grazing = Math.cos(angleIn);
  const alongRadius = (r: number) => (r > 0 ? 2 / (r * grazing) : 0);
  const acrossRadius = (r: number) => (r > 0 ? (2 * grazing) / r : 0);

  let powers = flat;
  const name = classNameOf(shape);
  if (name === 'Toroid') {
    powers = {
      sagittal: acrossRadius(toNumber(shape.min_radius)),
      tangential: alongRadius(toNumber(shape.maj_radius)),
    };
  } else if (/^Spher/.test(name)) {
    const radius = toNumber(shape.radius);
    powers = { sagittal: acrossRadius(radius), tangential: alongRadius(radius) };
  } else if (/^Ellip/.test(name)) {
    const p = toNumber(shape.p_focus);
    const q = toNumber(shape.maj_axis) - p;
    const power = p > 0 && q > 0 ? 1 / p + 1 / q : 0;
    powers = { sagittal: power, tangential: power };
  } else if (/^Parabol/.test(name)) {
    const focus = toNumber(shape.pole_to_focus);
    const power = focus > 0 ? 1 / focus : 0;
    powers = { sagittal: power, tangential: power };
  }
  // syned: 1 (downward) is concave, 0 (upward) is convex. Toroids do not say, and are concave.
  const sign = shape.convexity === 0 ? -1 : 1;
  // Cylinders are curved in one direction only: 0 along the surface, 1 across.
  return {
    sagittal: shape.cylinder_direction === 0 ? 0 : sign * powers.sagittal,
    tangential: shape.cylinder_direction === 1 ? 0 : sign * powers.tangential,
  };
}

/** Energy, size and divergence, as shadow4's geometrical source gives them. */
export function parseEmission({ raw: source }: BeamlineSource): Emission {
  const [energy] = toNumberList(source.ph);
  const isSingleLine = source.energy_distribution === 'Single line';
  const beam = {
    sizeX: toNumber(source.sigmax),
    sizeZ: toNumber(source.sigmaz),
    divergenceX: toNumber(source.sigdix),
    divergenceZ: toNumber(source.sigdiz),
  };
  const isGaussian =
    source.spatial_type === 'Gaussian' && source.angular_distribution === 'Gaussian';
  return {
    energy: isSingleLine && energy > 0 ? energy : null,
    beam: isGaussian ? beam : null,
  };
}

/** Relative change of the groove density along a grating, 1/m. Zero for a constant one. */
export function parseLineSpacing({ raw: oe, kind }: BeamlineElement): number {
  const ruling = toNumber(oe.ruling);
  return kind === 'grating' && ruling !== 0 ? toNumber(oe.ruling_coeff_linear) / ruling : 0;
}
