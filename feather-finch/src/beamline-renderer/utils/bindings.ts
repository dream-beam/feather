import type { Devices } from '@blueskyproject/finch';
import type { BeamlineLiveState, ElementLiveState, MovementAxis } from '../types';

/** Connects one PV to one motion axis of one element. */
export type BeamlinePVBinding = {
  /** Element index, or its exact name in the file. */
  element: number | string;
  /** Motion axis the PV drives. */
  axis?: MovementAxis;
  /** For a PV that moves nothing: name of the live parameter it sets, e.g. `tangentialRadius`. */
  parameter?: string;
  /** Elements rigidly mounted to it: they follow, pivoting about its centre. */
  attached?: (number | string)[];
  pv: string;
  /** Multiplies the PV to give metres or radians. Default 1. */
  scale?: number;
  /** PV value at the nominal position. Default 0. */
  zero?: number;
  /** Name shown in the details card. Default: the PV name. */
  label?: string;
  /** Units shown in the details card. Default: those reported by the PV. */
  units?: string;
};

/** A PV that turns the beam off, at the source or at one element. */
export type BeamlineShutterBinding = {
  pv: string;
  /** PV value when the beam passes. */
  openValue: number | string;
  /** Element index or name the shutter sits at. Omit for a front-end shutter. */
  element?: number | string;
};

/** Convert a PV in degrees to the radians the renderer expects. */
export const DEGREES = Math.PI / 180;

const isConnected = (devices: Devices, pv: string): boolean => devices[pv]?.connected === true;

/**
 * Turn current PV values into the renderer's live state.
 *
 * A PV that is disconnected or not numeric never moves anything: its axis stays
 * nominal and the element is marked disconnected.
 *
 * @param names - Element names in beamline order, to resolve bindings by name.
 */
export function bindingsToLiveState(
  names: string[],
  bindings: BeamlinePVBinding[],
  shutters: BeamlineShutterBinding[],
  devices: Devices,
): { live: BeamlineLiveState; beamOn: boolean | null } {
  const live: BeamlineLiveState = {};
  const indexOf = (element: number | string): number =>
    typeof element === 'number' ? element : names.indexOf(element);
  const stateOf = (element: number | string): ElementLiveState | null => {
    const index = indexOf(element);
    if (index < 0 || index >= names.length) return null;
    return (live[index] ??= { status: 'ok' });
  };

  const followers = new Map<ElementLiveState, ElementLiveState>();
  for (const binding of bindings) {
    const {
      element,
      axis,
      parameter,
      pv,
      attached = [],
      scale = 1,
      zero = 0,
      label,
      units,
    } = binding;
    const state = stateOf(element);
    if (!state) continue;
    const raw = devices[pv]?.value;
    const value = typeof raw === 'number' || (typeof raw === 'string' && raw) ? Number(raw) : NaN;
    const usable = isConnected(devices, pv) && Number.isFinite(value);
    if (usable) {
      const scaled = (value - zero) * scale;
      if (axis) {
        const moved = (state.movement?.[axis] ?? 0) + scaled;
        state.movement = { ...state.movement, [axis]: moved };
      }
      if (parameter) state.parameters = { ...state.parameters, [parameter]: scaled };
    } else {
      state.status = 'disconnected';
    }
    (state.readouts ??= []).push({
      label: label ?? pv,
      value: usable ? value : null,
      units: units ?? devices[pv]?.units,
      connected: usable,
    });
    for (const other of attached) {
      const follower = stateOf(other);
      if (!follower || follower === state) continue;
      follower.attachedTo = indexOf(element);
      followers.set(follower, state);
    }
  }
  // A follower is only as well known as what carries it, and shows the same readings.
  for (const [follower, base] of followers) {
    if (base.status === 'disconnected') follower.status = 'disconnected';
    follower.readouts = [...(follower.readouts ?? []), ...(base.readouts ?? [])];
  }

  let beamOn: boolean | null = true;
  for (const { pv, openValue, element } of shutters) {
    const connected = isConnected(devices, pv);
    const isClosed = connected && String(devices[pv].value) !== String(openValue);
    if (element === undefined) {
      // One closed shutter is conclusive; an unknown one is not.
      if (isClosed) beamOn = false;
      else if (!connected && beamOn) beamOn = null;
      continue;
    }
    const state = stateOf(element);
    if (!state) continue;
    if (isClosed) state.blocked = true;
    if (!connected) state.status = 'disconnected';
  }
  return { live, beamOn };
}
