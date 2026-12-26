import { useMemo } from 'react';
import { useOphydPVSocket } from '@blueskyproject/finch';
import BeamlineRenderer, { type BeamlineRendererProps } from './BeamlineRenderer';
import {
  bindingsToLiveState,
  type BeamlinePVBinding,
  type BeamlineShutterBinding,
} from './utils/bindings';
import { parseBeamline } from './utils/parseBeamline';

export type BeamlineRendererOphydProps = Omit<BeamlineRendererProps, 'live' | 'beamOn'> & {
  /** Which PV drives which axis of which element. */
  bindings?: BeamlinePVBinding[];
  /** Shutters. While a front-end shutter is disconnected the beam state shows as unknown. */
  shutters?: BeamlineShutterBinding[];
  /** Override for the ophyd-websocket URL. */
  wsUrl?: string;
};

const NO_BINDINGS: BeamlinePVBinding[] = [];
const NO_SHUTTERS: BeamlineShutterBinding[] = [];

/**
 * `BeamlineRenderer` driven by EPICS PVs through Finch's `useOphydPVSocket`.
 *
 * Read-only: it subscribes and never writes. The drawn beam responds to the bound
 * positions, so a mirror pitched too far visibly misses the next aperture.
 */
export default function BeamlineRendererOphyd({
  beamline,
  bindings = NO_BINDINGS,
  shutters = NO_SHUTTERS,
  wsUrl,
  ...props
}: BeamlineRendererOphydProps) {
  const pvs = useMemo(
    () => [...new Set([...bindings, ...shutters].map(({ pv }) => pv))],
    [bindings, shutters],
  );
  const { devices } = useOphydPVSocket(pvs, wsUrl);

  const names = useMemo(() => {
    try {
      return parseBeamline(beamline).elements.map(({ name }) => name);
    } catch {
      return []; // BeamlineRenderer reports the error.
    }
  }, [beamline]);

  const { live, beamOn } = useMemo(
    () => bindingsToLiveState(names, bindings, shutters, devices),
    [names, bindings, shutters, devices],
  );
  return <BeamlineRenderer {...props} beamline={beamline} live={live} beamOn={beamOn} />;
}
