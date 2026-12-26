import { useCallback, useState } from 'react';
import type { BeamlineModel } from '../types';
import type { BeamAddOn, BeamAppearance, BeamContext, BeamStage } from '../utils/addOn';
import { formatLength } from '../utils/format';
import { computeEnvelope } from './envelope';
import LogSlider from './LogSlider';
import { parseCrystal, parseEmission, type CrystalReflection } from './parse';
import SpectrumBar from './SpectrumBar';
import {
  MAX_BANDWIDTH,
  UNFILTERED_COLOR,
  bandAround,
  braggEnergy,
  exitBeam,
  lineWidth,
} from './spectrum';

export type BeamPhysicsOptions = {
  /** Initial full bandwidth of the source, eV. Zero for a monochromatic beam. */
  defaultBandwidth?: number;
  /** Initial magnification of the rms beam size in the drawing. Zero hides it. */
  defaultBeamScale?: number;
};

/** Opacity of the beam past a monochromator that does not transmit it. */
const DIMMED_OPACITY = 0.5;

/** First tabulated crystal: what selects the energy. */
function findMono(model: BeamlineModel): { index: number; crystal: CrystalReflection } | null {
  for (const element of model.elements) {
    const crystal = parseCrystal(element);
    if (crystal) return { index: element.index, crystal };
  }
  return null;
}

/**
 * Add-on for `BeamlineRenderer`: spectrum, monochromator energy and beam size.
 *
 * - With a bandwidth, the beam is yellow up to the first crystal, then takes the
 *   color of the part of the spectrum that the crystal selects.
 * - Without one, the beam keeps its color and is dimmed when the crystal is off its
 *   Bragg angle by more than half its Darwin width.
 * - The rms beam size is drawn around the beam, magnified, so focusing shows.
 *
 * Each part appears only if the file has what it needs: a tabulated crystal, and
 * the source size and divergence.
 *
 * @example
 * const beamPhysics = useBeamPhysics();
 * <BeamlineRenderer beamline={beamline} addOn={beamPhysics} />
 */
export function useBeamPhysics({
  defaultBandwidth = 10,
  defaultBeamScale = 300,
}: BeamPhysicsOptions = {}): BeamAddOn {
  const [bandwidth, setBandwidth] = useState(defaultBandwidth);
  const [beamScale, setBeamScale] = useState(defaultBeamScale);

  return useCallback(
    ({ model, geometry, live, ray, wavelengthRatio }: BeamContext): BeamAppearance => {
      const envelope = computeEnvelope(model, geometry, live, ray, wavelengthRatio);
      const mono = findMono(model);

      const stages: BeamStage[] = [];
      let status: string | undefined;
      let spectrum = null;
      let exitReading: [string, string] | null = null;
      if (mono) {
        const nominal = Math.PI / 2 - model.elements[mono.index].angleIn;
        // A beam lost before the crystal leaves it at its nominal energy.
        const glancing = ray.glancing[mono.index] ?? nominal;
        const energy = braggEnergy(mono.crystal, glancing);
        const center = parseEmission(model.source).energy ?? braggEnergy(mono.crystal, nominal);
        const band = bandwidth > 0 ? bandAround(center, bandwidth) : null;
        spectrum = <SpectrumBar band={band} energy={energy} />;
        if (band) {
          const divergence = envelope?.incidentDivergence[mono.index] ?? 0;
          const width = lineWidth(mono.crystal, energy, glancing, divergence);
          const exit = exitBeam(band, energy, width);
          stages.push(
            { after: -1, color: UNFILTERED_COLOR },
            {
              after: mono.index,
              color: exit.color,
              opacity: exit.isOutside ? DIMMED_OPACITY : 1,
            },
          );
          if (exit.isOutside) status = 'Mono outside the source bandwidth';
          exitReading = ['Exit bandwidth (rms)', `${exit.rms.toFixed(2)} eV`];
        } else {
          const halfWidth = (mono.crystal.bandwidth * Math.tan(nominal)) / 2;
          if (Math.abs(glancing - nominal) > halfWidth) {
            stages.push({ after: mono.index, opacity: DIMMED_OPACITY });
            status = `Beam off the Bragg angle at ${model.elements[mono.index].name}`;
          }
        }
      }

      /** Length of a drift, m. */
      const lengthOf = (drift: number) =>
        (geometry.poses[drift]?.distance ?? geometry.end.distance) -
        (geometry.poses[drift - 1]?.distance ?? 0);
      const sizeAt =
        envelope && beamScale > 0
          ? (drift: number, fraction: number) => {
              const size = envelope.sizeAt(drift, fraction * lengthOf(drift));
              return { x: size.x * beamScale, z: size.z * beamScale };
            }
          : undefined;

      const controls = (mono || envelope) && (
        <div className="grid grid-cols-2 gap-x-4 gap-y-1 border-b border-slate-200 px-3 py-2 sm:grid-cols-3">
          {mono && (
            <LogSlider
              label="Bandwidth"
              value={bandwidth}
              min={1}
              max={MAX_BANDWIDTH}
              format={(v) => (v > 0 ? `${v} eV` : 'Single energy')}
              onChange={setBandwidth}
            />
          )}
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
          {spectrum && <div className="col-span-2 sm:col-span-1">{spectrum}</div>}
        </div>
      );

      return {
        stages,
        sizeAt,
        status,
        controls,
        readings: (index) => {
          const rows: [string, string][] = [];
          if (envelope) {
            const { x, z } = envelope.sizeAt(index, lengthOf(index));
            rows.push([
              'Beam size (rms) x, z',
              `${formatLength(Number(x.toPrecision(3)))}, ${formatLength(Number(z.toPrecision(3)))}`,
            ]);
          }
          if (index === mono?.index && exitReading) rows.push(exitReading);
          return rows;
        },
      };
    },
    [bandwidth, beamScale],
  );
}
