# BeamlineRenderer

A 3D view of a beamline described by a syned or shadow4 file, optionally driven by live PVs.
Built on three.js, with PVs read through Finch's `useOphydPVSocket`.

## Use

Export the beamline from Python. OASYS2 "Syned Data" and shadow4 beamlines both have `to_json`:

```python
beamline.to_json("beamline.json")
```

```tsx
import {
    BeamlineRenderer,
    BeamlineRendererOphyd,
    type BeamlinePVBinding,
} from './beamline-renderer';
import beamline from './beamline.json';

// Static
<BeamlineRenderer beamline={beamline} />

// Live. Define bindings outside the component so the subscription stays stable.
const bindings: BeamlinePVBinding[] = [
    { element: 'M1', axis: 'rotationX', pv: 'BL:M1:PITCH.RBV', scale: 1e-3, units: 'mrad' },
];
const shutters = [{ pv: 'BL:SHUTTER', openValue: 0 }];

<BeamlineRendererOphyd
    beamline={beamline}
    bindings={bindings}
    shutters={shutters}
    motionGain={100}
/>
```

`scale` converts the PV to metres or radians. `height` moves an element
perpendicular to its incoming beam. The other axes are those of shadow4's
`S4BeamlineElementMovements`: x across the element, y along it, z along its normal. A positive
`rotationX` lowers the downstream end. The component only reads PVs.

Use `attached` for elements on the same mount: they follow the bound element as a rigid body,
pivoting about its centre. For a channel-cut crystal, bind the first face and attach the second:

```tsx
{ element: 'DCM1', attached: ['DCM2'], axis: 'rotationX', pv: 'BL:MONO:PITCH.RBV', scale: 1e-3 }
```

`examples/als531Bindings.ts` binds the ALS 5.3.1 shadow4 IOC (`als531_shadow4_ioc.py` in
dream-beam/nabla).

## What the beam shows

The solid line is a chief ray traced through the elements at their current positions. It stops at
an aperture it misses. Surfaces are treated as flat at the pole: it shows steering, not focusing
or flux. The dashed line is the nominal optical axis.

`motionGain` exaggerates motion in the drawing only. Elements that carry others, like a channel
cut, are held to smaller motions, so that the beam still meets both faces. Read exact offsets in the
details card.

The file is read, not executed: positions, one ray and nothing else are computed in the browser, on
each PV update. shadow4 does not run. The cost grows linearly, under 2 ms for 100 elements.

## Add-ons

The renderer knows geometry and motion only. Anything else about the beam goes in an add-on, a
function from the current state to colors, sizes, status and controls (`utils/addOn.ts`):

```tsx
const beamPhysics = useBeamPhysics({ defaultBandwidth: 10 });
<BeamlineRenderer beamline={beamline} addOn={beamPhysics} />;
```

`beam-physics/` is one. Nothing in the renderer imports it, so it can be left out or deleted.

- **Spectrum.** With a bandwidth, the beam is yellow up to the first crystal, then colored by the
  part of the spectrum that the crystal selects, red to blue across the band. The incoming spectrum
  is flat, around the energy of the file. At zero bandwidth, the beam keeps its color and is drawn
  at 50% opacity when the crystal is off by more than half its Darwin width.
- **Mono energy.** From the angle between the ray and the crystal planes, with refraction. Common
  reflections of Si, Ge and diamond are tabulated; other crystals show no spectrum.
- **Beam size.** Rms size from linear optics, magnified: curved mirrors, VLS gratings, ideal lenses
  and apertures. No aberrations or diffraction. It needs a Gaussian source in the file. A binding with
  `parameter: 'tangentialRadius'` makes it follow a bender.

Checked against ombre (ALS 5.3.1: sizes within 4%, energies within 0.05 eV for the same lattice
parameter) and shadow4 (ALS-U 7.0.1: sizes within 3%).

### Plane-grating monochromator

`pgm/` is an add-on for a flat pre-mirror and a VLS plane grating with a variable included angle
(VIA-VLS). It drives the elements, so it is spread on the renderer:

```tsx
const pgm = usePgm(beamline, { energyRange: { min: 250, max: 2500 } });
<BeamlineRenderer beamline={beamline} {...pgm} />;
```

Pre-mirror and grating are degrees of freedom. Linked, they follow the small-angle relations, with
grazing angles `a` in and `b` out, groove density `n0` and its linear variation `n1`:

|                         |                            |
| ----------------------- | -------------------------- |
| Diffraction             | `b² - a² = 2 λ n0`         |
| Focus on the exit slits | `a² / r1 + b² / r2 = λ n1` |
| Fixed exit direction    | `2 θ = a + b`              |

Everything comes from the file: `n0`, `n1`, the distances and the energy. The two angles scale as
the square root of the wavelength, so moving the energy or either angle sets the others. Unlinked,
each moves alone and the beam leaves the slits.

The beam is colored by the energies present at each point: yellow where they overlap, a rainbow
where the grating separates them. shadow4 gives the same dispersion at the exit slits, and a focus
of 1 µm rms or less, from 250 to 2000 eV. The lengths of the optics are not checked against the
footprint of the beam unless the file gives them.

## Differences from the OASYS2 renderer

- **Azimuths.** shadow4 measures each azimuth from the previous element's frame; OASYS2 draws them
  from the lab vertical. Files with shadow4 classes use the first, others the second. Override with
  `azimuthConvention`.
- Any azimuth is accepted, not only 0/90/180/270 degrees.
- Gratings and asymmetric crystals use their separate exit angle.
- Elements without a boundary are drawn translucent at a default size.
- The schematic layout compresses long drifts and keeps angles true.

Positions were checked against `S4Beamline.syspositions()` and the chief ray against a ray traced
by shadow4. Those tests are in the version of this component prepared for bluesky/finch.

## Attribution

Element types, colors, default sizes and the expansion and compression controls derive from the
OASYS2 Beamline Renderer (`ow_beamline_renderer.py`, `ow_abstract_beamline_renderer.py`) by Luca
Rebuffi. This is a modified, independent version, not the one distributed by ANL.

> Copyright (c) 2021, UChicago Argonne, LLC. All rights reserved.
>
> Redistribution and use in source and binary forms, with or without modification, are permitted
> provided that the following conditions are met: (1) Redistributions of source code must retain
> the above copyright notice, this list of conditions and the following disclaimer. (2)
> Redistributions in binary form must reproduce the above copyright notice, this list of conditions
> and the following disclaimer in the documentation and/or other materials provided with the
> distribution. (3) Neither the name of UChicago Argonne, LLC, Argonne National Laboratory, ANL,
> the U.S. Government, nor the names of its contributors may be used to endorse or promote products
> derived from this software without specific prior written permission.
>
> THIS SOFTWARE IS PROVIDED BY UChicago Argonne, LLC AND CONTRIBUTORS "AS IS" AND ANY EXPRESS OR
> IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND
> FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL UChicago Argonne, LLC OR
> CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
> DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
> DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER
> IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT
> OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
