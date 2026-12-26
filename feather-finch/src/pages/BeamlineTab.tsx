import { BeamlineRendererOphyd } from '../beamline-renderer';
import { useBeamPhysics } from '../beamline-renderer/beam-physics/useBeamPhysics';
import als531 from '../beamline-renderer/examples/als531.json';
import { als531Bindings } from '../beamline-renderer/examples/als531Bindings';

/** 3D view of ALS 5.3.1, driven by the shadow4 IOC in dream-beam/nabla when it is running. */
export default function BeamlineTab() {
  const beamPhysics = useBeamPhysics();
  return (
    <BeamlineRendererOphyd
      beamline={als531}
      bindings={als531Bindings}
      motionGain={100}
      addOn={beamPhysics}
      className="h-[calc(100vh-10rem)] min-h-96"
    />
  );
}
