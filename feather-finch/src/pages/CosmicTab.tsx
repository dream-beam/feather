import { BeamlineRenderer } from '../beamline-renderer';
import alsu701 from '../beamline-renderer/examples/alsu701.json';
import { usePgm } from '../beamline-renderer/pgm/usePgm';

/** ALS-U 7.0.1 (COSMIC) from its shadow4 model, with a tunable monochromator. No PVs. */
export default function CosmicTab() {
  const pgm = usePgm(alsu701);
  return (
    <BeamlineRenderer
      beamline={alsu701}
      {...pgm}
      className="h-[calc(100vh-10rem)] min-h-96"
    />
  );
}
