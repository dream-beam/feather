import type { ElementKind } from './types';

/**
 * Colors handed to WebGL, which cannot read Tailwind classes. Hues per element
 * type follow the OASYS2 renderer: blue mirrors, green crystals, red gratings,
 * brown slits, purple lenses.
 */
export const PALETTE = {
  background: '#f4f7f9',
  floor: '#c9d5de',
  edge: '#24404f',
  beam: '#e8590c',
  axis: '#7b8d9b',
  selected: '#0886ca',
  disconnected: '#a3adb5',
  source: '#073048',
} as const;

export const KIND_COLORS: Record<ElementKind, string> = {
  mirror: '#3f7fd6',
  crystal: '#2f9e63',
  grating: '#d04545',
  multilayer: '#1c93a3',
  slit: '#9a5a34',
  stop: '#5c4436',
  filter: '#b58a2a',
  lens: '#8a4fb0',
  screen: '#475c6b',
  unknown: '#7b8d9b',
};
