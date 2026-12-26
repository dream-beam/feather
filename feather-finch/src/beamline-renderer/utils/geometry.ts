import type {
  AzimuthConvention,
  BeamlineLiveState,
  BeamlineModel,
  ElementBounds,
  ElementMovement,
  Vec3,
} from '../types';
import { add, combine, cross, dot, norm, normalize, scale, sub } from './vec';

/** Frame carried by the beam: `x` sagittal, `y` along the beam, `z` completing it. */
export type BeamFrame = { x: Vec3; y: Vec3; z: Vec3 };

/** Nominal pose of an element in the lab. */
export type ElementPose = {
  center: Vec3;
  /** Element axes: `x` across, `y` along the surface downstream, `z` the surface normal. */
  axes: BeamFrame;
  beamIn: BeamFrame;
  beamOut: BeamFrame;
  /** Path length from the source along the optical axis, m. */
  distance: number;
};

export type BeamlineGeometry = {
  poses: ElementPose[];
  /** Image plane of the last element. */
  end: { center: Vec3; frame: BeamFrame; distance: number };
};

const LAB_FRAME: BeamFrame = { x: [1, 0, 0], y: [0, 1, 0], z: [0, 0, 1] };

/** Re-level a beam frame so its `z` is as close to the lab vertical as possible. */
function levelFrame(frame: BeamFrame): BeamFrame {
  const horizontal = cross(frame.y, LAB_FRAME.z);
  if (norm(horizontal) < 1e-9) return frame;
  const x = normalize(horizontal);
  return { x, y: frame.y, z: cross(x, frame.y) };
}

/**
 * Place every element in the lab by propagating the beam frame from the source.
 *
 * Same formulation as SHADOW's OPTAXIS routine (`S4Beamline.syspositions()`), so
 * any azimuth is allowed and gratings use their separate exit angle. The OASYS2
 * renderer this derives from adds up inclinations instead, which restricts it to
 * 0/90/180/270 degrees and to equal incidence and exit angles.
 *
 * @param model - Parsed beamline.
 * @param convention - Override for the azimuth convention implied by the file.
 */
export function computeGeometry(
  model: BeamlineModel,
  convention: AzimuthConvention = model.azimuthConvention,
): BeamlineGeometry {
  let frame = LAB_FRAME;
  let position: Vec3 = [0, 0, 0];
  let distance = 0;

  const poses = model.elements.map((element): ElementPose => {
    const beamIn = convention === 'absolute' ? levelFrame(frame) : frame;
    const center = add(position, scale(beamIn.y, element.p));
    const toLab = (v: Vec3) => combine(v, beamIn.x, beamIn.y, beamIn.z);

    const [cosA, sinA] = [Math.cos(element.azimuth), Math.sin(element.azimuth)];
    const [cosI, sinI] = [Math.cos(element.angleIn), Math.sin(element.angleIn)];
    const deflection = element.angleIn + element.angleOut;
    const [cosD, sinD] = [Math.cos(deflection), Math.sin(deflection)];

    const x = toLab([cosA, 0, sinA]);
    const axes: BeamFrame = {
      x,
      y: toLab([-cosI * sinA, sinI, cosI * cosA]),
      z: toLab([-sinI * sinA, -cosI, sinI * cosA]),
    };
    const beamOut: BeamFrame = {
      x,
      y: toLab([-sinD * sinA, -cosD, sinD * cosA]),
      z: toLab([cosD * sinA, -sinD, -cosD * cosA]),
    };

    const pose = { center, axes, beamIn, beamOut, distance: distance + element.p };
    distance = pose.distance + element.q;
    position = add(center, scale(beamOut.y, element.q));
    frame = beamOut;
    return pose;
  });

  return { poses, end: { center: position, frame, distance } };
}

const NO_MOVEMENT: ElementMovement = {
  offsetX: 0,
  offsetY: 0,
  offsetZ: 0,
  rotationX: 0,
  rotationY: 0,
  rotationZ: 0,
  height: 0,
};

/**
 * Axes and origin of an element after a movement, both expressed in its nominal frame.
 *
 * Matches shadow4's `S4Beam.get_UVW`, including its sign: a positive `rotationX`
 * lowers the downstream end of the element.
 */
export function movementFrame(movement: Partial<ElementMovement> = {}): {
  origin: Vec3;
  axes: BeamFrame;
} {
  const m = { ...NO_MOVEMENT, ...movement };
  const [cx, sx] = [Math.cos(m.rotationX), -Math.sin(m.rotationX)];
  const [cy, sy] = [Math.cos(m.rotationY), -Math.sin(m.rotationY)];
  const [cz, sz] = [Math.cos(m.rotationZ), -Math.sin(m.rotationZ)];
  return {
    origin: [m.offsetX, m.offsetY, m.offsetZ],
    axes: {
      x: [cz * cy, sz * cy, -sy],
      y: [cz * sx * sy - sz * cx, sz * sx * sy + cz * cx, cy * sx],
      z: [cz * sy * cx + sz * sx, sz * sy * cx - sx * cz, cy * cx],
    },
  };
}

/** What is needed to move an element, in true or drawn coordinates. */
export type MovablePose = {
  center: Vec3;
  axes: BeamFrame;
  /** z axis of the incoming beam frame, along which `height` acts. */
  beamZ: Vec3;
};

/** Pose of an element after its own movement, ignoring what it is attached to. */
function applyMovement(pose: MovablePose, movement: Partial<ElementMovement> = {}): MovablePose {
  const toLab = (v: Vec3) => combine(v, pose.axes.x, pose.axes.y, pose.axes.z);
  const { origin, axes } = movementFrame(movement);
  return {
    center: add(add(pose.center, toLab(origin)), scale(pose.beamZ, movement.height ?? 0)),
    axes: { x: toLab(axes.x), y: toLab(axes.y), z: toLab(axes.z) },
    beamZ: pose.beamZ,
  };
}

/**
 * Pose of an element once its own movement, and that of the element it is
 * attached to, are applied. Attachment is one level deep.
 *
 * @param poses - Nominal poses of all elements.
 * @param live - Live states, with movements in the same units as `poses`.
 * @param index - Element to place.
 */
export function movedPose(
  poses: MovablePose[],
  live: BeamlineLiveState,
  index: number,
): MovablePose {
  const own = applyMovement(poses[index], live[index]?.movement);
  const base = live[index]?.attachedTo;
  if (base === undefined || base === index || !poses[base]) return own;

  const from = poses[base];
  const to = applyMovement(from, live[base]?.movement);
  const carry = (v: Vec3) =>
    combine(
      [dot(v, from.axes.x), dot(v, from.axes.y), dot(v, from.axes.z)],
      to.axes.x,
      to.axes.y,
      to.axes.z,
    );
  return {
    center: add(to.center, carry(sub(own.center, from.center))),
    axes: { x: carry(own.axes.x), y: carry(own.axes.y), z: carry(own.axes.z) },
    beamZ: own.beamZ,
  };
}

/** Where the chief ray crosses the plane normal to the optical axis at an element. */
export type RayCrossing = {
  /** Offsets from the optical axis along the beam frame's x and z, m. */
  x: number;
  z: number;
};

export type ChiefRay = {
  /** One entry per element reached, in order. */
  crossings: RayCrossing[];
  /**
   * Offsets of the outgoing ray, extended back to the plane through each element's
   * nominal centre. Differs from `crossings` when the element is displaced.
   */
  exits: RayCrossing[];
  /** First crystal hit outside its Bragg range, or null. The ray is still followed. */
  detunedAt: number | null;
  /** Offset at the final image plane; null when the ray never gets there. */
  end: RayCrossing | null;
  /** Element that stopped the ray, or null. */
  stoppedAt: number | null;
  /** Why it stopped. */
  stopReason: 'blocked' | 'missed' | null;
};

function isInside(bounds: ElementBounds, x: number, y: number): boolean {
  if (bounds.shape === 'rectangle') {
    return x >= bounds.xMin && x <= bounds.xMax && y >= bounds.yMin && y <= bounds.yMax;
  }
  const [rx, ry] = [(bounds.xMax - bounds.xMin) / 2, (bounds.yMax - bounds.yMin) / 2];
  const [cx, cy] = [(bounds.xMax + bounds.xMin) / 2, (bounds.yMax + bounds.yMin) / 2];
  return ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1;
}

function crossPlane(point: Vec3, direction: Vec3, center: Vec3, frame: BeamFrame): RayCrossing {
  const t = dot(sub(center, point), frame.y) / dot(direction, frame.y);
  const offset = sub(add(point, scale(direction, t)), center);
  return { x: dot(offset, frame.x), z: dot(offset, frame.z) };
}

/**
 * Follow one ray from the source centre through the elements as they are now.
 *
 * Surfaces are treated as flat at the pole, so this gives steering, not focusing.
 * Gratings keep their nominal in-plane momentum transfer, i.e. the photon energy
 * is held fixed while they move.
 */
export function traceChiefRay(
  model: BeamlineModel,
  geometry: BeamlineGeometry,
  live: BeamlineLiveState = {},
): ChiefRay {
  let point: Vec3 = [0, 0, 0];
  let direction: Vec3 = [0, 1, 0];
  const crossings: RayCrossing[] = [];
  const exits: RayCrossing[] = [];
  let detunedAt: number | null = null;
  const nominal = geometry.poses.map(({ center, axes, beamIn }) => ({
    center,
    axes,
    beamZ: beamIn.z,
  }));

  for (const element of model.elements) {
    const pose = geometry.poses[element.index];
    const state = live[element.index];
    const stop = (stopReason: 'blocked' | 'missed'): ChiefRay => ({
      crossings,
      exits,
      detunedAt,
      end: null,
      stoppedAt: element.index,
      stopReason,
    });
    crossings.push(crossPlane(point, direction, pose.center, pose.beamIn));
    if (state?.blocked) return stop('blocked');

    const {
      center,
      axes: { x, y, z },
    } = movedPose(nominal, live, element.index);

    const approach = dot(direction, z);
    const t = dot(sub(center, point), z) / approach;
    if (!Number.isFinite(t)) return stop('missed');
    point = add(point, scale(direction, t));

    if (element.bounds) {
      const hit = sub(point, center);
      const inside = isInside(element.bounds, dot(hit, x), dot(hit, y));
      if (element.kind === 'stop' ? inside : !inside) {
        return stop(element.kind === 'stop' ? 'blocked' : 'missed');
      }
    }

    if (detunedAt === null && model.source.isMonochromatic && element.bandwidth !== null) {
      // Half the Darwin width: bandwidth x tan(Bragg angle) / 2.
      const nominal = Math.PI / 2 - element.angleIn;
      const detuning = Math.asin(Math.min(1, Math.abs(approach))) - nominal;
      if (Math.abs(detuning) > (element.bandwidth * Math.tan(nominal)) / 2) {
        detunedAt = element.index;
      }
    }

    // Tangential momentum changes by a fixed amount: zero for a mirror or a
    // symmetric crystal, the grating vector for a grating.
    const nominalChange = sub(pose.beamOut.y, pose.beamIn.y);
    const tx = dot(direction, x) + dot(nominalChange, pose.axes.x);
    const ty = dot(direction, y) + dot(nominalChange, pose.axes.y);
    const remaining = 1 - tx * tx - ty * ty;
    if (remaining < 0) return stop('missed');
    const side = Math.sign(dot(pose.beamOut.y, pose.axes.z)) || 1;
    direction = combine([tx, ty, side * Math.sqrt(remaining)], x, y, z);
    exits.push(crossPlane(point, direction, pose.center, pose.beamOut));
  }

  const { center, frame } = geometry.end;
  return {
    crossings,
    exits,
    detunedAt,
    end: crossPlane(point, direction, center, frame),
    stoppedAt: null,
    stopReason: null,
  };
}
