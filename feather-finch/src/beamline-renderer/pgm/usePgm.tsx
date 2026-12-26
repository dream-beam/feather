import { useCallback, useMemo, useState } from 'react';
import type { BeamlineRendererProps } from '../BeamlineRenderer';
import { computeEnvelope } from '../beam-physics/envelope';
import LogSlider from '../beam-physics/LogSlider';
import SpectrumBar from '../beam-physics/SpectrumBar';
import { UNFILTERED_COLOR } from '../beam-physics/spectrum';
import type { BeamAppearance, BeamContext } from '../utils/addOn';
import { computeGeometry } from '../utils/geometry';
import { parseBeamline } from '../utils/parseBeamline';
import AngleSlider from './AngleSlider';
import { computeDispersion, rainbowBeam } from './rainbow';
import { energyAt, findPgm, pgmMovements, viaVlsAngles, type PgmAngles } from './viaVls';

export type PgmOptions = {
  /** Range of the energy slider, eV. */
  energyRange?: { min: number; max: number };
  /** Initial full bandwidth, eV. */
  defaultBandwidth?: number;
  /** Initial magnification of beam sizes and dispersion. */
  defaultBeamScale?: number;
};

const DEFAULT_RANGE = { min: 250, max: 2500 };

/** Props to spread on `BeamlineRenderer`; empty when the file has no such monochromator. */
export type PgmProps = Pick<BeamlineRendererProps, 'live' | 'wavelengthRatio' | 'addOn'>;

/**
 * Add-on for a plane-grating monochromator with a variable included angle and a
 * varied-line-spacing grating (VIA-VLS PGM).
 *
 * Pre-mirror and grating are degrees of freedom. Linked, they follow the VIA-VLS
 * relations: moving the energy or either angle moves the other two, and the focus
 * stays on the exit slits. Unlinked, each moves alone.
 *
 * The beam takes the colors of the band where the grating separates them.
 *
 * @example
 * const pgm = usePgm(beamline);
 * <BeamlineRenderer beamline={beamline} {...pgm} />
 */
export function usePgm(
  beamline: unknown,
  { energyRange = DEFAULT_RANGE, defaultBandwidth = 10, defaultBeamScale = 300 }: PgmOptions = {},
): PgmProps {
  const pgm = useMemo(() => {
    try {
      const model = parseBeamline(beamline);
      return findPgm(model, computeGeometry(model));
    } catch {
      return null; // BeamlineRenderer reports the error.
    }
  }, [beamline]);

  const [chosenEnergy, setEnergy] = useState<number | null>(null);
  const [freeAngles, setFreeAngles] = useState<PgmAngles | null>(null);
  const [bandwidth, setBandwidth] = useState(defaultBandwidth);
  const [beamScale, setBeamScale] = useState(defaultBeamScale);

  const energy = chosenEnergy ?? pgm?.energy ?? energyRange.min;
  const isLinked = freeAngles === null;
  const angles = useMemo(
    () => freeAngles ?? (pgm && (viaVlsAngles(pgm, energy) ?? pgm.nominal)),
    [freeAngles, pgm, energy],
  );
  const live = useMemo(() => (pgm && angles ? pgmMovements(pgm, angles) : {}), [pgm, angles]);

  const { min, max } = energyRange;
  const addOn = useCallback(
    ({ model, geometry, live: state, ray, wavelengthRatio }: BeamContext): BeamAppearance => {
      if (!pgm || !angles) return {};
      const envelope = computeEnvelope(model, geometry, state, ray, wavelengthRatio);
      const dispersion = computeDispersion(model, geometry, state, wavelengthRatio);
      const lengthOf = (drift: number) =>
        (geometry.poses[drift]?.distance ?? geometry.end.distance) -
        (geometry.poses[drift - 1]?.distance ?? 0);
      const relativeBandwidth = bandwidth / energy;
      const beam =
        envelope && beamScale > 0
          ? rainbowBeam(envelope, dispersion, lengthOf, relativeBandwidth, beamScale)
          : null;

      const limits = { low: viaVlsAngles(pgm, max), high: viaVlsAngles(pgm, min) };
      const moveAngle = (which: keyof PgmAngles) => (value: number) => {
        if (isLinked) setEnergy(energyAt(pgm, which, value, { min, max }));
        else setFreeAngles({ ...angles, [which]: value });
      };
      const slider = (which: keyof PgmAngles, label: string) => (
        <AngleSlider
          label={label}
          value={angles[which]}
          min={limits.low?.[which] ?? 0}
          max={limits.high?.[which] ?? 0.1}
          onChange={moveAngle(which)}
        />
      );

      return {
        stages: bandwidth > 0 ? [{ after: -1, color: UNFILTERED_COLOR }] : [],
        sizeAt: beam?.sizeAt,
        colorAt: bandwidth > 0 ? beam?.colorAt : undefined,
        controls: (
          <div className="grid grid-cols-2 gap-x-4 gap-y-1 border-b border-slate-200 px-3 py-2 sm:grid-cols-3">
            <LogSlider
              label="Photon energy"
              value={energy}
              min={min}
              max={max}
              hasZero={false}
              digits={3}
              format={(v) => `${v.toFixed(0)} eV`}
              onChange={setEnergy}
            />
            <LogSlider
              label="Bandwidth"
              value={bandwidth}
              min={0.1}
              max={200}
              format={(v) => (v > 0 ? `${v} eV` : 'Single energy')}
              onChange={setBandwidth}
            />
            {envelope && (
              <LogSlider
                label="Beam size drawn"
                value={beamScale}
                min={1}
                max={1000}
                format={(v) => (v > 0 ? `×${v}` : 'Off')}
                onChange={setBeamScale}
              />
            )}
            {slider('preMirror', 'Pre-mirror')}
            {slider('grating', 'Grating')}
            <div className="flex items-end gap-3 text-xs text-slate-700">
              <label className="flex h-8 items-center gap-2">
                <input
                  type="checkbox"
                  checked={isLinked}
                  onChange={(event) => setFreeAngles(event.target.checked ? null : angles)}
                  className="h-4 w-4 accent-sky-900"
                />
                Link angles (VIA-VLS)
              </label>
            </div>
            {bandwidth > 0 && (
              <div className="col-span-2 sm:col-span-3">
                <SpectrumBar
                  band={{
                    low: energy - bandwidth / 2,
                    high: energy + bandwidth / 2,
                  }}
                />
              </div>
            )}
          </div>
        ),
        readings: (index) => {
          const slope = dispersion(index, 1);
          const perEv = Math.hypot(slope.x, slope.z) / energy;
          return index > pgm.grating ? [['Dispersion', `${(perEv * 1e6).toFixed(1)} µm/eV`]] : [];
        },
      };
    },
    [pgm, angles, isLinked, energy, bandwidth, beamScale, min, max],
  );

  return useMemo(
    () => (pgm ? { live, addOn, wavelengthRatio: pgm.energy / energy } : {}),
    [pgm, live, addOn, energy],
  );
}
