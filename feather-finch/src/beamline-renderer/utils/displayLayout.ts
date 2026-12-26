import type { BeamlineLayoutMode, Vec3 } from '../types';
import type { BeamFrame, BeamlineGeometry } from './geometry';
import { add, cross, dot, norm, normalize, scale, sub } from './vec';

export type DisplayPose = {
  center: Vec3;
  axes: BeamFrame;
  /** Transverse axes of the incoming beam, for drawing chief-ray offsets. */
  beamX: Vec3;
  beamZ: Vec3;
  /** Same for the outgoing beam. */
  exitX: Vec3;
  exitZ: Vec3;
  /** Longest element that fits before touching its neighbours, display units. */
  room: number;
};

export type DisplayLayout = {
  source: Vec3;
  poses: DisplayPose[];
  end: { center: Vec3; beamX: Vec3; beamZ: Vec3 };
};

export type DisplayOptions = {
  mode: BeamlineLayoutMode;
  /** `scale` mode only: divide distances along the source axis by this (>= 1). */
  lengthCompression: number;
};

/**
 * Drawn length of a drift in `schematic` mode. Logarithmic, so a 25 mm crystal
 * gap and a 12 m drift are both readable in the same picture.
 */
export const schematicLength = (metres: number): number =>
  metres <= 0 ? 0 : 0.3 + 0.45 * Math.log2(1 + metres);

/**
 * Turn true positions into drawn ones.
 *
 * `schematic` rescales each drift but keeps every angle true. `scale` applies the
 * OASYS2 "length compression": distances along the source axis shrink, transverse
 * ones do not, and element axes are transformed with them so that surfaces still
 * line up with the drawn beam.
 */
export function computeDisplayLayout(
  geometry: BeamlineGeometry,
  { mode, lengthCompression }: DisplayOptions,
): DisplayLayout {
  const { poses, end } = geometry;
  const truePoints: Vec3[] = [[0, 0, 0], ...poses.map((pose) => pose.center), end.center];

  let points: Vec3[];
  let mapFrame: (frame: BeamFrame) => BeamFrame;
  if (mode === 'schematic') {
    points = [truePoints[0]];
    for (let i = 1; i < truePoints.length; i++) {
      const drift = sub(truePoints[i], truePoints[i - 1]);
      const length = schematicLength(norm(drift));
      points.push(add(points[i - 1], scale(normalize(drift), length)));
    }
    mapFrame = (frame) => frame;
  } else {
    const compress = (v: Vec3): Vec3 => [v[0], v[1] / Math.max(1, lengthCompression), v[2]];
    points = truePoints.map(compress);
    mapFrame = (frame) => {
      const y = normalize(compress(frame.y));
      const z = compress(frame.z);
      const normal = normalize(sub(z, scale(y, dot(y, z))));
      return { x: cross(y, normal), y, z: normal };
    };
  }

  const gap = (i: number) => norm(sub(points[i + 1], points[i]));
  return {
    source: points[0],
    poses: poses.map((pose, i) => {
      const beam = mapFrame(pose.beamIn);
      const exit = mapFrame(pose.beamOut);
      // The last drift may be zero; it is then no constraint.
      const neighbours = [gap(i), gap(i + 1)].filter((length) => length > 0);
      return {
        center: points[i + 1],
        axes: mapFrame(pose.axes),
        beamX: beam.x,
        beamZ: beam.z,
        exitX: exit.x,
        exitZ: exit.z,
        room: neighbours.length > 0 ? Math.min(...neighbours) : Infinity,
      };
    }),
    end: {
      center: points[points.length - 1],
      beamX: mapFrame(end.frame).x,
      beamZ: mapFrame(end.frame).z,
    },
  };
}
