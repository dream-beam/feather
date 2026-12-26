import type {
  BeamlineElement,
  BeamlineModel,
  BeamlineSource,
  ElementBounds,
  ElementKind,
} from '../types';

type Json = Record<string, unknown>;

const isObject = (value: unknown): value is Json =>
  typeof value === 'object' && value !== null && !Array.isArray(value);

const toNumber = (value: unknown, fallback = 0): number =>
  typeof value === 'number' && Number.isFinite(value) ? value : fallback;

const toText = (value: unknown): string | null =>
  typeof value === 'string' && value.trim() !== '' ? value.trim() : null;

const classNameOf = (value: unknown): string => (isObject(value) && toText(value.CLASS_NAME)) || '';

/** Order matters: `S4PhasePlateCrystal` is a crystal, `BeamStopper` is not a `Slit`. */
const KIND_PATTERNS: [RegExp, ElementKind][] = [
  [/Multilayer/, 'multilayer'],
  [/Crystal/, 'crystal'],
  [/Grating/, 'grating'],
  [/Mirror/, 'mirror'],
  [/BeamStopper/, 'stop'],
  [/Slit/, 'slit'],
  [/Filter/, 'filter'],
  [/Lens|CRL|Transfocator|FZP/, 'lens'],
  [/Screen|Empty/, 'screen'],
];

export const KIND_LABELS: Record<ElementKind, string> = {
  mirror: 'Mirror',
  crystal: 'Crystal',
  grating: 'Grating',
  multilayer: 'Multilayer',
  slit: 'Slits',
  stop: 'Beam stop',
  filter: 'Filter',
  lens: 'Lens',
  screen: 'Screen',
  unknown: 'Element',
};

const TRANSMISSIVE: ReadonlySet<ElementKind> = new Set([
  'slit',
  'stop',
  'filter',
  'lens',
  'screen',
]);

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

function parseBandwidth(oe: Json, kind: ElementKind): number | null {
  if (kind !== 'crystal') return null;
  const hkl = [oe.miller_index_h, oe.miller_index_k, oe.miller_index_l].join('');
  return CRYSTAL_BANDWIDTHS[`${toText(oe.material)} ${hkl}`] ?? null;
}

function boundingBox(boxes: ElementBounds[]): ElementBounds | null {
  if (boxes.length === 0) return null;
  return {
    xMin: Math.min(...boxes.map((b) => b.xMin)),
    xMax: Math.max(...boxes.map((b) => b.xMax)),
    yMin: Math.min(...boxes.map((b) => b.yMin)),
    yMax: Math.max(...boxes.map((b) => b.yMax)),
    shape: boxes.length === 1 ? boxes[0].shape : 'rectangle',
  };
}

/** numpy arrays are serialized either as plain lists or as `{ __ndarray__: [...] }`. */
function toNumberList(value: unknown): number[] {
  const list = isObject(value) ? value.__ndarray__ : value;
  return Array.isArray(list) ? list.filter((v): v is number => typeof v === 'number') : [];
}

function parseBounds(shape: unknown): ElementBounds | null {
  if (!isObject(shape)) return null;
  if ('x_left' in shape) {
    return {
      xMin: toNumber(shape.x_left),
      xMax: toNumber(shape.x_right),
      yMin: toNumber(shape.y_bottom),
      yMax: toNumber(shape.y_top),
      shape: 'rectangle',
    };
  }
  if ('a_axis_min' in shape) {
    return {
      xMin: toNumber(shape.a_axis_min),
      xMax: toNumber(shape.a_axis_max),
      yMin: toNumber(shape.b_axis_min),
      yMax: toNumber(shape.b_axis_max),
      shape: 'ellipse',
    };
  }
  if ('radius' in shape) {
    const [r, x, y] = [shape.radius, shape.x_center, shape.y_center].map((v) => toNumber(v));
    return { xMin: x - r, xMax: x + r, yMin: y - r, yMax: y + r, shape: 'ellipse' };
  }
  if ('a1_axis_min' in shape) {
    const pick = (key: string) => toNumber(shape[key]);
    return boundingBox([
      {
        xMin: pick('a1_axis_min'),
        xMax: pick('a1_axis_max'),
        yMin: pick('b1_axis_min'),
        yMax: pick('b1_axis_max'),
        shape: 'ellipse',
      },
      {
        xMin: pick('a2_axis_min'),
        xMax: pick('a2_axis_max'),
        yMin: pick('b2_axis_min'),
        yMax: pick('b2_axis_max'),
        shape: 'ellipse',
      },
    ]);
  }
  if (Array.isArray(shape.patch_list)) {
    return boundingBox(
      shape.patch_list.map(parseBounds).filter((b): b is ElementBounds => b !== null),
    );
  }
  const xs = toNumberList(shape.x);
  const ys = toNumberList(shape.y);
  if (xs.length > 0 && ys.length > 0) {
    return {
      xMin: Math.min(...xs),
      xMax: Math.max(...xs),
      yMin: Math.min(...ys),
      yMax: Math.max(...ys),
      shape: 'rectangle',
    };
  }
  return null;
}

function parseSource(source: unknown): BeamlineSource {
  const magnet = isObject(source) ? source.magnetic_structure : undefined;
  const names = `${classNameOf(magnet)} ${classNameOf(source)}`;
  const length = isObject(magnet)
    ? toNumber(magnet.period_length) * toNumber(magnet.number_of_periods)
    : 0;
  const known: [RegExp, string][] = [
    [/Undulator/, 'Undulator'],
    [/Wiggler/, 'Wiggler'],
    [/Bending|BM/, 'Bending magnet'],
  ];
  // shadow4 names it "Single line"; other files do not say, and are taken as broadband.
  const isMonochromatic = isObject(source) && source.energy_distribution === 'Single line';
  return {
    isMonochromatic,
    name: known.find(([pattern]) => pattern.test(names))?.[1] ?? 'Source',
    length,
  };
}

/**
 * Normalize a syned or shadow4 beamline into the model the renderer draws.
 *
 * Accepts what `Beamline.to_json()` / `S4Beamline.to_json()` writes, either as
 * text or already parsed.
 *
 * @param input - JSON text or object.
 * @throws If the input is not a beamline, with a message saying what is missing.
 */
export function parseBeamline(input: unknown): BeamlineModel {
  let root = input;
  if (typeof input === 'string') {
    try {
      root = JSON.parse(input);
    } catch (error) {
      throw new Error(`Beamline is not valid JSON: ${(error as Error).message}`);
    }
  }
  if (!isObject(root) || !Array.isArray(root.beamline_elements_list)) {
    throw new Error('Not a syned beamline: "beamline_elements_list" is missing.');
  }

  let hasShadow4 = false;
  const kindCounts = new Map<ElementKind, number>();
  const elements = root.beamline_elements_list.map((entry, index): BeamlineElement => {
    if (!isObject(entry) || !isObject(entry.optical_element) || !isObject(entry.coordinates)) {
      throw new Error(`Element ${index + 1} has no optical element or coordinates.`);
    }
    const { optical_element: oe, coordinates } = entry;
    const className = classNameOf(oe);
    if (/^S4/.test(className)) hasShadow4 = true;

    const bounds = parseBounds(oe.boundary_shape);
    let kind = KIND_PATTERNS.find(([pattern]) => pattern.test(className))?.[1] ?? 'unknown';
    // shadow4 has a single class for screens, slits and stops; an outline makes it a slit.
    if (className === 'S4Screen' && bounds) kind = 'slit';

    const count = (kindCounts.get(kind) ?? 0) + 1;
    kindCounts.set(kind, count);
    const name = toText(oe.name);

    const angleIn = toNumber(coordinates.angle_radial);
    const angleOut =
      typeof coordinates.angle_radial_out === 'number' ? coordinates.angle_radial_out : angleIn;
    const isStraight = TRANSMISSIVE.has(kind) || (kind === 'unknown' && angleIn === 0);

    // Lenses push the next element downstream by their thickness (shadow4 `interthickness`).
    const thickness = /S4CRL/.test(className)
      ? toNumber(oe.piling_thickness) * toNumber(oe.n_lens)
      : /S4Lens/.test(className)
        ? toNumber(oe.thickness)
        : 0;

    return {
      index,
      name: name && name !== 'Undefined' ? name : `${KIND_LABELS[kind]} ${count}`,
      kind,
      className,
      p: toNumber(coordinates.p),
      q: toNumber(coordinates.q) + thickness,
      angleIn,
      angleOut: isStraight ? Math.PI - angleIn : angleOut,
      azimuth: toNumber(coordinates.angle_azimuthal),
      bounds,
      surface: classNameOf(oe.surface_shape) || null,
      material: toText(oe.coating) ?? toText(oe.material),
      bandwidth: parseBandwidth(oe, kind),
    };
  });

  return {
    source: parseSource(root.light_source),
    elements,
    azimuthConvention: hasShadow4 ? 'relative' : 'absolute',
  };
}
