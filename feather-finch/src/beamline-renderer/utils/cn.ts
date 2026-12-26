import { twMerge } from 'tailwind-merge';

/** Join class names; later Tailwind classes win over earlier conflicting ones. */
export const cn = (...classes: (string | false | null | undefined)[]): string => twMerge(classes);
