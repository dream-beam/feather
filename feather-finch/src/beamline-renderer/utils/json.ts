/** Tolerant readers for the JSON that Python libraries write. */

export type Json = Record<string, unknown>;

export const isObject = (value: unknown): value is Json =>
  typeof value === 'object' && value !== null && !Array.isArray(value);

export const toNumber = (value: unknown, fallback = 0): number =>
  typeof value === 'number' && Number.isFinite(value) ? value : fallback;

export const toText = (value: unknown): string | null =>
  typeof value === 'string' && value.trim() !== '' ? value.trim() : null;

export const classNameOf = (value: unknown): string =>
  (isObject(value) && toText(value.CLASS_NAME)) || '';

/** numpy arrays are serialized either as plain lists or as `{ __ndarray__: [...] }`. */
export function toNumberList(value: unknown): number[] {
  const list = isObject(value) ? value.__ndarray__ : value;
  return Array.isArray(list) ? list.filter((v): v is number => typeof v === 'number') : [];
}
