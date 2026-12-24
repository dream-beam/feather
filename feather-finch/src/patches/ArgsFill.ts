/**
 * Enhanced MEDM / Phoebus macro substitution for `@blueskyproject/finch` ReactEDM.
 *
 * Fixes two upstream limitations in `ArgsFill.js`:
 *  1. Preserves internal colons in multi-segment EPICS prefixes like `ALSPSD:BASLER162:` and `ALSPSD:KBD28253462:`.
 *  2. Supports `.FIELD` suffixes (`$(P)$(M).RBV` -> `ALSPSD:KBD28253462:motor1.RBV`, without inserting `:` before `.`)
 *     and falls back `$(M)` / `$(Q)` to `args.R` when opening motor `.adl` screens via `<ReactEDM P="..." R="motor1" />`.
 */
export function replaceArgs(templateString: string, args: Record<string, unknown>): string {
  if (!templateString) return '';

  const effectiveArgs: Record<string, unknown> = { ...args };
  if (effectiveArgs.M === undefined && effectiveArgs.R !== undefined) {
    effectiveArgs.M = effectiveArgs.R;
  }
  if (effectiveArgs.Q === undefined && effectiveArgs.R !== undefined) {
    effectiveArgs.Q = effectiveArgs.R;
  }

  interface Token {
    text: string;
    isMacro: boolean;
  }

  const tokens: Token[] = [];
  let lastIndex = 0;

  templateString.replace(/\$\(([^)]+)\)/g, (match: string, key: string, offset: number) => {
    if (offset > lastIndex) {
      tokens.push({ text: templateString.slice(lastIndex, offset), isMacro: false });
    }
    const rawVal = effectiveArgs[key];
    if (rawVal !== undefined && rawVal !== null) {
      tokens.push({ text: String(rawVal), isMacro: true });
    } else {
      tokens.push({ text: match, isMacro: false });
    }
    lastIndex = offset + match.length;
    return match;
  });

  if (lastIndex < templateString.length) {
    tokens.push({ text: templateString.slice(lastIndex), isMacro: false });
  }

  let out = '';
  for (let i = 0; i < tokens.length; i++) {
    const cur = tokens[i];
    if (!cur.text) continue;

    if (out.length > 0) {
      const prev = tokens[i - 1];
      const prevEndsSeparator = /[:._=\s(/,-]$/.test(out);
      const curStartsSeparator = /^[:._=\s)/,-]/.test(cur.text);
      // If a macro value was supplied without a trailing colon (e.g. P="13SIM1", R="cam1"),
      // insert ':' before an alphanumeric continuation, while never inserting ':' before '.RBV' or '_RBV'.
      if (prev?.isMacro && !prevEndsSeparator && !curStartsSeparator && /^[A-Za-z0-9$]/.test(cur.text)) {
        out += ':';
      }
    }
    out += cur.text;
  }

  // Collapse any accidental double colons
  return out.replace(/:{2,}/g, ':');
}
