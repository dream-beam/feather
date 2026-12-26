import type { Devices } from '@blueskyproject/finch';
import type { BeamlineLiveState, ElementLiveState, MovementAxis } from '../types';

/** Connects one PV to one motion axis of one element. */
export type BeamlinePVBinding = {
  /** Element index, or its exact name in the file. */
  element: number | string;
  axis: MovementAxis;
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
  const stateOf = (element: number | string): ElementLiveState | null => {
    const index = typeof element === 'number' ? element : names.indexOf(element);
    if (index < 0 || index >= names.length) return null;
    return (live[index] ??= { status: 'ok' });
  };

  for (const { element, axis, pv, scale = 1, zero = 0, label, units } of bindings) {
    const state = stateOf(element);
    if (!state) continue;
    const raw = devices[pv]?.value;
    const value = typeof raw === 'number' || (typeof raw === 'string' && raw) ? Number(raw) : NaN;
    const usable = isConnected(devices, pv) && Number.isFinite(value);
    if (usable) {
      const moved = (state.movement?.[axis] ?? 0) + (value - zero) * scale;
      state.movement = { ...state.movement, [axis]: moved };
    } else {
      state.status = 'disconnected';
    }
    (state.readouts ??= []).push({
      label: label ?? pv,
      value: usable ? value : null,
      units: units ?? devices[pv]?.units,
      connected: usable,
    });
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
