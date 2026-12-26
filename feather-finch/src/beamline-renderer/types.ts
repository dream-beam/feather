/** A 3-vector in the SHADOW lab frame: x horizontal, y along the source axis, z up. Metres. */
export type Vec3 = [number, number, number];

/** What an optical element is drawn as. */
export type ElementKind =
  | 'mirror'
  | 'crystal'
  | 'grating'
  | 'multilayer'
  | 'slit'
  | 'stop'
  | 'filter'
  | 'lens'
  | 'screen'
  | 'unknown';

/** Outline of an element, in its own x (width) / y (length) axes. Metres. */
export type ElementBounds = {
  xMin: number;
  xMax: number;
  yMin: number;
  yMax: number;
  shape: 'rectangle' | 'ellipse';
};

/** One optical element, normalized from syned / shadow4 JSON. */
export type BeamlineElement = {
  index: number;
  name: string;
  kind: ElementKind;
  /** Original Python class name, e.g. `S4ToroidMirror`. */
  className: string;
  /** Distance from the previous element's image plane, m. */
  p: number;
  /** Distance to the image plane, m (includes lens thickness, as in shadow4). */
  q: number;
  /** Incidence and exit angles from the surface normal, rad. */
  angleIn: number;
  angleOut: number;
  /** Rotation of the incidence plane about the beam, rad. */
  azimuth: number;
  /** Null when the file does not define one: the element is unbounded. */
  bounds: ElementBounds | null;
  surface: string | null;
  material: string | null;
  /** The optical element as written in the file, for add-ons. */
  raw: Record<string, unknown>;
};

export type BeamlineSource = {
  name: string;
  /** Length of the magnetic structure, m. Zero when not applicable. */
  length: number;
  /** The source as written in the file, for add-ons. */
  raw: Record<string, unknown>;
};

/**
 * How azimuthal angles accumulate.
 *
 * - `relative`: measured from the previous element's frame (SHADOW convention).
 * - `absolute`: measured from the lab vertical (OASYS2 Beamline Renderer convention).
 */
export type AzimuthConvention = 'relative' | 'absolute';

export type BeamlineModel = {
  source: BeamlineSource;
  elements: BeamlineElement[];
  /** Convention implied by the file: `relative` when it contains shadow4 classes. */
  azimuthConvention: AzimuthConvention;
};

/** Displacement of an element from its nominal pose, in its own frame (m, rad). */
export type ElementMovement = {
  offsetX: number;
  offsetY: number;
  offsetZ: number;
  rotationX: number;
  rotationY: number;
  rotationZ: number;
  /** Along the incoming beam frame's z: up, unless the frame has rolled. */
  height: number;
};

export type MovementAxis = keyof ElementMovement;

/** A labelled live value shown when the element is selected. */
export type ElementReadout = {
  label: string;
  value: number | string | boolean | null;
  units?: string;
  connected: boolean;
};

/** Live state of one element. Everything is optional; omitted means nominal. */
export type ElementLiveState = {
  movement?: Partial<ElementMovement>;
  /**
   * Element this one is rigidly mounted to, e.g. the first face of a channel-cut
   * crystal. It follows that element's movement, pivoting about its centre.
   */
  attachedTo?: number;
  /** Live values that do not move the element, e.g. a bending radius, for add-ons. */
  parameters?: Record<string, number>;
  /** True when the element is known to stop the beam (closed shutter, inserted stop). */
  blocked?: boolean;
  status?: 'ok' | 'disconnected';
  readouts?: ElementReadout[];
};

/** Live states keyed by element index. */
export type BeamlineLiveState = Record<number, ElementLiveState>;

/** `schematic` compresses the drifts so everything is legible; `scale` keeps distances linear. */
export type BeamlineLayoutMode = 'schematic' | 'scale';

export type BeamlineViewPreset = 'iso' | 'side' | 'top';
