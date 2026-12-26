import type { ReactNode } from 'react';
import type { BeamlineLiveState, BeamlineModel } from '../types';
import type { BeamlineGeometry, ChiefRay } from './geometry';

/** Everything the renderer knows, handed to an add-on whenever it changes. */
export type BeamContext = {
  model: BeamlineModel;
  geometry: BeamlineGeometry;
  live: BeamlineLiveState;
  ray: ChiefRay;
  /** Wavelength relative to the one the file is aligned for. */
  wavelengthRatio: number;
};

export type BeamStage = {
  /** The stage starts at this element; -1 is the source. */
  after: number;
  color?: string;
  opacity?: number;
};

/** What an add-on may change. Everything is optional. */
export type BeamAppearance = {
  /** Beam color and opacity along the beamline, in order. */
  stages?: BeamStage[];
  /**
   * Half-widths of the drawn beam, display units (about metres).
   *
   * @param drift - 0 from the source to the first element, 1 after the first element, ...
   * @param fraction - Position in that drift, 0 to 1.
   */
  sizeAt?: (drift: number, fraction: number) => { x: number; z: number };
  /**
   * Color of the drawn beam at a point of its section, sRGB and opacity from 0
   * to 1. Needs `sizeAt`. `x` and `z` run from -1 to 1 across the section.
   */
  colorAt?: (
    drift: number,
    fraction: number,
    x: number,
    z: number,
  ) => [red: number, green: number, blue: number, opacity: number] | null;
  /** Shown when the beam is on and nothing stops it. */
  status?: string;
  /** Extra rows for the details card of an element. */
  readings?: (index: number) => [label: string, value: string][];
  /** Shown between the toolbar and the view. */
  controls?: ReactNode;
};

/**
 * Hook into how the beam is drawn, without touching geometry or motion.
 *
 * Runs on every PV update, so keep it cheap, and keep its identity stable
 * between renders (`useCallback`).
 */
export type BeamAddOn = (context: BeamContext) => BeamAppearance;
