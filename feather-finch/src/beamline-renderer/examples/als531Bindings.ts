import { DEGREES, type BeamlinePVBinding } from '../utils/bindings';

const PREFIX = 'ALS531S4:DOF:';
const M1 = 'M1 Toroidal mirror V-deflecting';

/**
 * PVs of the ALS 5.3.1 shadow4 IOC (`als531_shadow4_ioc.py` in dream-beam/nabla).
 *
 * Rotations are taken in degrees, as the IOC documents them. `M1_BENDING_M` is
 * left out: bending changes focusing, which the chief ray does not show.
 */
export const als531Bindings: BeamlinePVBinding[] = [
  {
    element: M1,
    axis: 'rotationX',
    pv: `${PREFIX}M1_REL_PITCH_DEG`,
    scale: DEGREES,
    label: 'Pitch',
    units: 'deg',
  },
  { element: 'DCM1', axis: 'offsetZ', pv: `${PREFIX}MONO_HEIGHT_M`, label: 'Height', units: 'm' },
  {
    element: 'DCM1',
    axis: 'rotationX',
    pv: `${PREFIX}MONO_ANGLE_REL_ANGLE_DEG`,
    scale: DEGREES,
    label: 'Angle',
    units: 'deg',
  },
  { element: 'hexapod', axis: 'offsetX', pv: `${PREFIX}HEXAPOD_REL_X_M`, label: 'X', units: 'm' },
  { element: 'hexapod', axis: 'offsetY', pv: `${PREFIX}HEXAPOD_REL_Y_M`, label: 'Y', units: 'm' },
  { element: 'hexapod', axis: 'offsetZ', pv: `${PREFIX}HEXAPOD_REL_Z_M`, label: 'Z', units: 'm' },
  {
    element: 'hexapod',
    axis: 'rotationX',
    pv: `${PREFIX}HEXAPOD_REL_RX_DEG`,
    scale: DEGREES,
    label: 'Rx',
    units: 'deg',
  },
  {
    element: 'hexapod',
    axis: 'rotationY',
    pv: `${PREFIX}HEXAPOD_REL_RY_DEG`,
    scale: DEGREES,
    label: 'Ry',
    units: 'deg',
  },
  {
    element: 'hexapod',
    axis: 'rotationZ',
    pv: `${PREFIX}HEXAPOD_REL_RZ_DEG`,
    scale: DEGREES,
    label: 'Rz',
    units: 'deg',
  },
];
