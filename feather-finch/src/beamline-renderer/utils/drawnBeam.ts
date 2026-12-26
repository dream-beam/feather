import type { BeamlineLiveState, BeamlineModel, ElementMovement, Vec3 } from '../types';
import type { DisplayLayout } from './displayLayout';
import { movedPose, type ChiefRay, type RayCrossing } from './geometry';
import { add, dot, norm, scale, sub } from './vec';

/** Keeps exaggerated motion on screen, display units and radians. */
const MAX_OFFSET = 0.4;
const MAX_ROTATION = Math.PI / 6;
/** Farthest a bend is drawn from an element's centre, as a fraction of its room. */
const MAX_FOOTPRINT = 0.4;

const clamp = (value: number, limit: number) => Math.max(-limit, Math.min(limit, value));

/**
 * Exaggerate movements for drawing.
 *
 * A mount that carries other elements, such as a channel cut, is held to small
 * motions, so that the drawn beam still goes from one drawn face to the other.
 */
export function amplify(
  model: BeamlineModel,
  layout: DisplayLayout,
  live: BeamlineLiveState,
  gain: number,
): BeamlineLiveState {
  const carriers = new Set(Object.values(live).map(({ attachedTo }) => attachedTo));
  return Object.fromEntries(
    Object.entries(live).map(([key, state]) => {
      const index = Number(key);
      const grazing = Math.PI / 2 - (model.elements[index]?.angleIn ?? 0);
      const isCarrier = carriers.has(index);
      const maxOffset = isCarrier
        ? 0.22 * layout.poses[index].room * Math.tan(grazing)
        : MAX_OFFSET;
      const maxRotation = isCarrier ? 0.2 * grazing : MAX_ROTATION;
      const movement: Partial<ElementMovement> = {};
      for (const [axis, value] of Object.entries(state.movement ?? {})) {
        const limit = axis.startsWith('rotation') ? maxRotation : maxOffset;
        movement[axis as keyof ElementMovement] = clamp(value * gain, limit);
      }
      return [index, { ...state, movement }];
    }),
  );
}

export type DrawnBeam = {
  /** Corners of the beam path. */
  points: Vec3[];
  /** Element at each corner: -1 for the source, the element count for the end. */
  corners: number[];
};

/**
 * Path to draw for a chief ray, with offsets exaggerated by `gain`.
 *
 * The beam only bends at elements that deflect it: it is straight through slits
 * and screens, even where the layout compresses drifts unevenly. Bends lie on the
 * surfaces as drawn, so the two faces of a channel cut stay on the beam.
 *
 * @param drawn - Live state from {@link amplify}.
 */
export function drawnBeam(
  model: BeamlineModel,
  layout: DisplayLayout,
  ray: ChiefRay,
  drawn: BeamlineLiveState,
  gain: number,
): DrawnBeam {
  const place = (center: Vec3, x: Vec3, z: Vec3, crossing: RayCrossing): Vec3 =>
    add(
      center,
      add(
        scale(x, clamp(crossing.x * gain, MAX_OFFSET)),
        scale(z, clamp(crossing.z * gain, MAX_OFFSET)),
      ),
    );
  const arrival = (i: number): Vec3 => {
    const { center, beamX, beamZ } = layout.poses[i];
    return place(center, beamX, beamZ, ray.crossings[i]);
  };

  const reached = ray.crossings.length;
  const isBend = (i: number) =>
    i !== ray.stoppedAt &&
    Math.abs(model.elements[i].angleIn + model.elements[i].angleOut - Math.PI) > 1e-9;
  const { center: endCenter, beamX: endX, beamZ: endZ } = layout.end;
  const last = ray.end ? place(endCenter, endX, endZ, ray.end) : arrival(reached - 1);

  /** Where the line through two points meets the drawn surface, if close to its centre. */
  const meetSurface = (i: number, from: Vec3, to: Vec3): Vec3 | null => {
    const { center, axes } = movedPose(layout.poses, drawn, i);
    const along = sub(to, from);
    const t = dot(sub(center, from), axes.z) / dot(along, axes.z);
    const point = add(from, scale(along, t));
    const reach = norm(sub(point, layout.poses[i].center));
    return reach <= MAX_FOOTPRINT * layout.poses[i].room ? point : null;
  };

  const points: Vec3[] = [layout.source];
  const corners = [-1];
  for (let i = 0; i < reached; i++) {
    if (!isBend(i)) continue;
    corners.push(i);
    if (drawn[i]?.attachedTo === undefined || !ray.exits[i]) {
      const target = arrival(i);
      points.push(meetSurface(i, points[points.length - 1], target) ?? target);
      continue;
    }
    // The beam leaving a carried face is known better than the one arriving: the
    // gap before it is drawn to another scale than its motion.
    const { center, exitX, exitZ } = layout.poses[i];
    const exit = place(center, exitX, exitZ, ray.exits[i]);
    let next = i + 1;
    while (next < reached && !isBend(next) && next !== ray.stoppedAt) next++;
    points.push(meetSurface(i, exit, next < reached ? arrival(next) : last) ?? exit);
  }
  points.push(last);
  corners.push(ray.stoppedAt ?? model.elements.length);
  return { points, corners };
}
