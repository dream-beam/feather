import * as THREE from 'three';
import { OrbitControls } from 'three/examples/jsm/controls/OrbitControls.js';
import { KIND_COLORS, PALETTE } from '../palette';
import type {
  BeamlineElement,
  BeamlineLiveState,
  BeamlineModel,
  BeamlineViewPreset,
  Vec3,
} from '../types';
import type { DisplayLayout, DisplayPose } from './displayLayout';
import type { BeamAppearance } from './addOn';
import { amplify, drawnBeam } from './drawnBeam';
import { movedPose, type BeamFrame, type ChiefRay } from './geometry';

/** Thickness of a mirror or crystal substrate and side of a slit body, m (as in OASYS2). */
const SUBSTRATE_THICKNESS = 0.01;
const PLATE_SIZE = 0.1;
/** Drawn when the file gives no outline. */
const DEFAULT_BOUNDS = { width: 0.05, length: 0.1 };

const HALO_OPACITY = 0.4;
const STEPS_PER_DRIFT = 10;
const TUBE_SIDES = 20;

/** Lab (z up, SHADOW) to three.js (y up). */
const toThree = ([x, y, z]: Vec3) => new THREE.Vector3(x, z, -y);
const basis = ({ x, y, z }: BeamFrame) =>
  new THREE.Matrix4().makeBasis(toThree(x), toThree(y), toThree(z));
const clamp = (value: number, limit: number) => Math.max(-limit, Math.min(limit, value));

export type SceneStaticInput = {
  model: BeamlineModel;
  layout: DisplayLayout;
  elementScale: number;
};

export type SceneLiveInput = {
  live: BeamlineLiveState;
  ray: ChiefRay;
  beamOn: boolean;
  motionGain: number;
  selected: number | null;
  appearance?: BeamAppearance;
};

/** Screen position of an element, in CSS pixels. */
export type LabelAnchor = { x: number; y: number };

type ElementView = { outer: THREE.Group; moving: THREE.Group; body: THREE.MeshStandardMaterial };

/** Solid with visible edges. */
function solid(geometry: THREE.BufferGeometry, material: THREE.Material): THREE.Object3D {
  const mesh = new THREE.Mesh(geometry, material);
  const edges = new THREE.LineSegments(
    new THREE.EdgesGeometry(geometry, 25),
    new THREE.LineBasicMaterial({ color: PALETTE.edge, transparent: true, opacity: 0.55 }),
  );
  return new THREE.Group().add(mesh, edges);
}

/**
 * Owns the three.js objects of a beamline view. Framework-free: React only calls
 * the setters. Draws on demand, so an idle view costs nothing.
 */
export class BeamlineScene {
  private readonly renderer: THREE.WebGLRenderer;
  private readonly scene = new THREE.Scene();
  private readonly camera = new THREE.OrthographicCamera(-1, 1, 1, -1, -500, 500);
  private readonly controls: OrbitControls;
  private readonly fixed = new THREE.Group();
  private readonly beam = new THREE.Group();
  private views: ElementView[] = [];
  private layout: DisplayLayout | null = null;
  private model: BeamlineModel | null = null;
  private frameRequest = 0;
  private beamRadius = 0.01;
  private halfHeight = 1;
  /** Optical axis and its trace on the floor: what the camera must frame. */
  private outline: THREE.Vector3[] = [];
  private view: BeamlineViewPreset = 'iso';
  private userMoved = false;
  private size = { width: 1, height: 1 };

  /**
   * @param canvas - Canvas to draw into.
   * @param onDraw - Called after each frame with where every element landed.
   * @throws If WebGL is not available.
   */
  constructor(
    canvas: HTMLCanvasElement,
    private readonly onDraw: (anchors: LabelAnchor[]) => void,
  ) {
    this.renderer = new THREE.WebGLRenderer({ canvas, antialias: true });
    this.renderer.setClearColor(PALETTE.background);
    this.scene.add(new THREE.HemisphereLight('#ffffff', '#b8c4cc', 2.2));
    const key = new THREE.DirectionalLight('#ffffff', 2);
    key.position.set(-3, 6, 4);
    this.scene.add(key, this.fixed, this.beam);

    this.controls = new OrbitControls(this.camera, canvas);
    this.controls.enableDamping = false;
    this.controls.addEventListener('change', this.requestDraw);
    this.controls.addEventListener('start', () => {
      this.userMoved = true;
    });
  }

  /** Rebuild everything that depends on the beamline or the drawing options. */
  setBeamline({ model, layout, elementScale }: SceneStaticInput): void {
    this.model = model;
    this.layout = layout;
    disposeChildren(this.fixed);

    const points = [layout.source, ...layout.poses.map((p) => p.center), layout.end.center];
    const box = new THREE.Box3().setFromPoints(points.map(toThree));
    const extent = box.getSize(new THREE.Vector3()).length() || 1;
    this.beamRadius = extent * 0.0016;

    this.views = model.elements.map((element, i) =>
      this.buildElement(element, layout.poses[i], elementScale, extent),
    );
    this.views.forEach(({ outer }) => this.fixed.add(outer));

    const source = solid(
      new THREE.SphereGeometry(extent * 0.009, 20, 14),
      new THREE.MeshStandardMaterial({ color: PALETTE.source, roughness: 0.5 }),
    );
    source.position.copy(toThree(layout.source));
    this.fixed.add(source);
    this.addFloor(points, box.min.y - extent * 0.05);
    if (!this.userMoved) this.fit();
    this.requestDraw();
  }

  /** Apply positions, beam and selection. Cheap: called on every PV update. */
  setLive({ live, ray, beamOn, motionGain, selected, appearance }: SceneLiveInput): void {
    if (!this.model || !this.layout) return;
    const drawn = amplify(this.model, this.layout, live, motionGain);
    this.views.forEach(({ outer, moving, body }, i) => {
      const state = live[i];
      const { center, axes } = movedPose(this.layout!.poses, drawn, i);
      // `moving` is a child of `outer`, which holds the nominal pose.
      outer.updateMatrix();
      outer.matrix
        .clone()
        .invert()
        .multiply(basis(axes).setPosition(toThree(center)))
        .decompose(moving.position, moving.quaternion, moving.scale);
      const kind = this.model!.elements[i].kind;
      body.color.set(state?.status === 'disconnected' ? PALETTE.disconnected : KIND_COLORS[kind]);
      body.emissive.set(i === selected ? PALETTE.selected : '#000000');
      body.emissiveIntensity = i === selected ? 0.55 : 0;
    });
    this.drawBeam(ray, beamOn, drawn, motionGain, appearance);
    this.requestDraw();
  }

  /** Point the camera from a preset direction and frame the whole beamline. */
  setView(view: BeamlineViewPreset): void {
    this.view = view;
    this.userMoved = false;
    this.fit();
    this.requestDraw();
  }

  resize(width: number, height: number): void {
    if (width < 1 || height < 1) return;
    this.size = { width, height };
    this.renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
    this.renderer.setSize(width, height, false);
    if (this.userMoved) this.updateFrustum();
    else this.fit();
    this.requestDraw();
  }

  /** Index of the element under a point given in CSS pixels, or null. */
  pick(x: number, y: number): number | null {
    const pointer = new THREE.Vector2(
      (x / this.size.width) * 2 - 1,
      1 - (y / this.size.height) * 2,
    );
    const raycaster = new THREE.Raycaster();
    raycaster.setFromCamera(pointer, this.camera);
    const hit = raycaster
      .intersectObjects(
        this.views.map((view) => view.moving),
        true,
      )
      .find(({ object }) => object instanceof THREE.Mesh);
    if (!hit) return null;
    const index = this.views.findIndex(({ moving }) => {
      let object: THREE.Object3D | null = hit.object;
      while (object && object !== moving) object = object.parent;
      return object !== null;
    });
    return index < 0 ? null : index;
  }

  dispose(): void {
    cancelAnimationFrame(this.frameRequest);
    this.controls.dispose();
    disposeChildren(this.fixed);
    disposeChildren(this.beam);
    this.renderer.dispose();
  }

  private readonly requestDraw = (): void => {
    if (this.frameRequest) return;
    this.frameRequest = requestAnimationFrame(() => {
      this.frameRequest = 0;
      this.renderer.render(this.scene, this.camera);
      this.onDraw(this.anchors());
    });
  };

  private anchors(): LabelAnchor[] {
    return this.views.map(({ outer }) => {
      const p = outer.position.clone().project(this.camera);
      return {
        x: ((p.x + 1) / 2) * this.size.width,
        y: ((1 - p.y) / 2) * this.size.height,
      };
    });
  }

  private buildElement(
    element: BeamlineElement,
    pose: DisplayPose,
    elementScale: number,
    extent: number,
  ): ElementView {
    const body = new THREE.MeshStandardMaterial({
      color: KIND_COLORS[element.kind],
      roughness: 0.45,
      metalness: 0.1,
      side: THREE.DoubleSide,
      // An outline the file did not specify is drawn see-through.
      transparent: element.bounds === null && element.kind !== 'screen',
      opacity: element.bounds === null && element.kind !== 'screen' ? 0.6 : 1,
    });
    const outer = new THREE.Group();
    outer.position.copy(toThree(pose.center));
    outer.quaternion.setFromRotationMatrix(basis(pose.axes));
    const moving = new THREE.Group();
    outer.add(moving);

    const smallest = extent * 0.012;
    switch (element.kind) {
      case 'slit':
        moving.add(buildSlit(element, body, elementScale, smallest));
        break;
      case 'stop':
      case 'screen':
      case 'filter':
      case 'lens': {
        const side = Math.max(PLATE_SIZE * elementScale, smallest * 2);
        const depth = side * (element.kind === 'stop' ? 0.5 : 0.08);
        const geometry =
          element.kind === 'lens'
            ? new THREE.SphereGeometry(side / 2, 32, 20).scale(1, 1, 0.25)
            : new THREE.BoxGeometry(side, side, depth);
        if (element.kind === 'filter' || element.kind === 'lens') {
          body.transparent = true;
          body.opacity = 0.55;
        }
        // The beam arrives on the +z face; put the solid behind it.
        if (element.kind !== 'lens') geometry.translate(0, 0, -depth / 2);
        moving.add(solid(geometry, body));
        break;
      }
      default: {
        const { bounds } = element;
        const width = bounds ? bounds.xMax - bounds.xMin : DEFAULT_BOUNDS.width;
        const length = bounds ? bounds.yMax - bounds.yMin : DEFAULT_BOUNDS.length;
        const drawnLength = Math.min(
          Math.max(length * elementScale, smallest * 2),
          pose.room * 0.9,
        );
        const drawnWidth = Math.min(Math.max(width * elementScale, smallest), pose.room * 0.9);
        const depth = Math.max(SUBSTRATE_THICKNESS * elementScale, smallest * 0.5);
        const geometry = new THREE.BoxGeometry(drawnWidth, drawnLength, depth);
        geometry.translate(0, 0, -depth / 2);
        moving.add(solid(geometry, body));
        if (element.kind === 'grating') {
          moving.add(buildGrooves(drawnWidth, drawnLength, depth * 0.02));
        }
      }
    }
    return { outer, moving, body };
  }

  private addFloor(points: Vec3[], level: number): void {
    const track = points.map((p) => toThree(p).setY(level));
    this.outline = [...points.map(toThree), ...track];
    const material = new THREE.LineBasicMaterial({ color: PALETTE.floor });
    this.fixed.add(new THREE.Line(new THREE.BufferGeometry().setFromPoints(track), material));
    const drops = points.slice(0, -1).flatMap((p) => [toThree(p), toThree(p).setY(level)]);
    this.fixed.add(
      new THREE.LineSegments(new THREE.BufferGeometry().setFromPoints(drops), material),
    );
  }

  private drawBeam(
    ray: ChiefRay,
    beamOn: boolean,
    drawn: BeamlineLiveState,
    gain: number,
    { stages = [], sizeAt, colorAt }: BeamAppearance = {},
  ): void {
    disposeChildren(this.beam);
    const { poses, source, end } = this.layout!;
    const axis = new THREE.Line(
      new THREE.BufferGeometry().setFromPoints(
        [source, ...poses.map((p) => p.center), end.center].map(toThree),
      ),
      new THREE.LineDashedMaterial({
        color: PALETTE.axis,
        dashSize: this.beamRadius * 10,
        gapSize: this.beamRadius * 7,
      }),
    );
    axis.computeLineDistances();
    this.beam.add(axis);
    if (!beamOn) return;

    const { points, corners } = drawnBeam(this.model!, this.layout!, ray, drawn, gain);
    for (let i = 1; i < points.length; i++) {
      const [from, to] = [toThree(points[i - 1]), toThree(points[i])];
      const drift = to.clone().sub(from);
      if (drift.length() < 1e-9) continue;
      const stage = stages.filter(({ after }) => after <= corners[i - 1]).pop();
      const opacity = stage?.opacity ?? 1;
      const material = new THREE.MeshBasicMaterial({
        color: stage?.color ?? PALETTE.beam,
        transparent: opacity < 1,
        depthWrite: opacity === 1,
        opacity,
      });
      const rod = new THREE.Mesh(
        new THREE.CylinderGeometry(this.beamRadius, this.beamRadius, drift.length(), 8),
        material,
      );
      rod.position.copy(from).add(to).multiplyScalar(0.5);
      rod.quaternion.setFromUnitVectors(new THREE.Vector3(0, 1, 0), drift.normalize());
      this.beam.add(rod);
      if (!sizeAt) continue;
      const tube = this.buildEnvelope(from, to, corners[i - 1], corners[i], sizeAt, colorAt);
      const isColored = tube.hasAttribute('color');
      const halo = material.clone();
      halo.transparent = true;
      halo.depthWrite = true; // only the near side of the tube shows
      halo.opacity = opacity * (isColored ? 1 : HALO_OPACITY);
      if (isColored) {
        halo.vertexColors = true;
        halo.color.set('#ffffff');
      }
      const envelope = new THREE.Mesh(tube, halo);
      // Last, or it would hide elements that are see-through themselves.
      envelope.renderOrder = 1;
      this.beam.add(envelope);
    }
  }

  /** Tube of varying elliptical section along one straight leg of the beam. */
  private buildEnvelope(
    from: THREE.Vector3,
    to: THREE.Vector3,
    first: number,
    last: number,
    sizeAt: NonNullable<BeamAppearance['sizeAt']>,
    colorAt?: BeamAppearance['colorAt'],
  ): THREE.BufferGeometry {
    const { poses, source, end } = this.layout!;
    const centers = [source, ...poses.map((p) => p.center), end.center].map(toThree);
    // Drift k goes from element k - 1 to element k.
    const drifts = Array.from({ length: last - first }, (_, k) => first + 1 + k);
    const lengths = drifts.map((k) => centers[k].distanceTo(centers[k + 1]));
    const total = lengths.reduce((sum, length) => sum + length, 0);
    const positions: number[] = [];
    const indices: number[] = [];
    const colors: number[] = [];
    const swatch = new THREE.Color();
    let travelled = 0;
    let rings = 0;
    drifts.forEach((k, n) => {
      const x = toThree(k === 0 ? [1, 0, 0] : poses[k - 1].exitX);
      const z = toThree(k === 0 ? [0, 0, 1] : poses[k - 1].exitZ);
      for (let step = 0; step <= STEPS_PER_DRIFT; step++) {
        const fraction = step / STEPS_PER_DRIFT;
        const size = sizeAt(k, fraction);
        const center = from
          .clone()
          .lerp(to, total > 0 ? (travelled + fraction * lengths[n]) / total : 0);
        for (let side = 0; side < TUBE_SIDES; side++) {
          const angle = (2 * Math.PI * side) / TUBE_SIDES;
          const point = center
            .clone()
            .addScaledVector(x, size.x * Math.cos(angle))
            .addScaledVector(z, size.z * Math.sin(angle));
          positions.push(point.x, point.y, point.z);
          const rgba = colorAt?.(k, fraction, Math.cos(angle), Math.sin(angle));
          if (rgba) {
            swatch.setRGB(rgba[0], rgba[1], rgba[2], THREE.SRGBColorSpace);
            colors.push(swatch.r, swatch.g, swatch.b, rgba[3]);
          }
          if (rings === 0) continue;
          const [a, b] = [side, (side + 1) % TUBE_SIDES];
          const [low, high] = [(rings - 1) * TUBE_SIDES, rings * TUBE_SIDES];
          indices.push(low + a, high + a, low + b, high + a, high + b, low + b);
        }
        rings++;
      }
      travelled += lengths[n];
    });
    const geometry = new THREE.BufferGeometry();
    geometry.setAttribute('position', new THREE.Float32BufferAttribute(positions, 3));
    geometry.setIndex(indices);
    // A leg is colored as a whole or not at all.
    if (colors.length / 4 === positions.length / 3) {
      geometry.setAttribute('color', new THREE.Float32BufferAttribute(colors, 4));
    }
    return geometry;
  }

  private fit(): void {
    if (this.outline.length === 0) return;
    // In a tall window, look more along the beam so the picture fills it.
    const isTall = this.size.height > this.size.width;
    const directions: Record<BeamlineViewPreset, THREE.Vector3> = {
      iso: isTall ? new THREE.Vector3(1, 0.75, 0.75) : new THREE.Vector3(1, 0.55, 0.45),
      side: new THREE.Vector3(1, 0, 0),
      top: new THREE.Vector3(1e-4, 1, 0),
    };
    const direction = directions[this.view].normalize();
    const box = new THREE.Box3().setFromPoints(this.outline);
    const radius = box.getSize(new THREE.Vector3()).length() || 1;
    const target = box.getCenter(new THREE.Vector3());
    this.camera.near = -radius * 4;
    this.camera.far = radius * 8;
    this.camera.zoom = 1;
    const aim = () => {
      this.camera.position.copy(target).addScaledVector(direction, radius * 2);
      this.camera.lookAt(target);
      this.camera.updateMatrixWorld();
    };
    aim();

    const seen = new THREE.Box3().setFromPoints(
      this.outline.map((p) => p.clone().applyMatrix4(this.camera.matrixWorldInverse)),
    );
    const { x: width, y: height } = seen.getSize(new THREE.Vector3());
    const aspect = this.size.width / this.size.height;
    // Margins leave room for element bodies and, above, for the labels.
    this.halfHeight = Math.max((height * 1.7) / 2, (width * 1.2) / 2 / aspect, 1e-3);
    const middle = seen.getCenter(new THREE.Vector3());
    middle.y += height * 0.12;
    const { elements } = this.camera.matrixWorld;
    target
      .addScaledVector(new THREE.Vector3(elements[0], elements[1], elements[2]), middle.x)
      .addScaledVector(new THREE.Vector3(elements[4], elements[5], elements[6]), middle.y);
    aim();
    this.controls.target.copy(target);
    this.updateFrustum();
    this.controls.update();
  }

  private updateFrustum(): void {
    const halfWidth = (this.halfHeight * this.size.width) / this.size.height;
    this.camera.left = -halfWidth;
    this.camera.right = halfWidth;
    this.camera.top = this.halfHeight;
    this.camera.bottom = -this.halfHeight;
    this.camera.updateProjectionMatrix();
  }
}

/** Four blades around the opening. Openings wider than the body show as two blades. */
function buildSlit(
  { bounds }: BeamlineElement,
  material: THREE.Material,
  elementScale: number,
  smallest: number,
): THREE.Object3D {
  const side = Math.max(PLATE_SIZE * elementScale, smallest * 2);
  const depth = side * 0.08;
  const half = side / 2;
  const [xMin, xMax, yMin, yMax] = bounds
    ? [bounds.xMin, bounds.xMax, bounds.yMin, bounds.yMax].map((v) => clamp(v * elementScale, half))
    : [-half, half, -half, half].map((v) => v / 4);
  const group = new THREE.Group();
  const addBlade = (x0: number, x1: number, y0: number, y1: number) => {
    if (x1 - x0 < side * 1e-3 || y1 - y0 < side * 1e-3) return;
    const blade = new THREE.BoxGeometry(x1 - x0, y1 - y0, depth);
    blade.translate((x0 + x1) / 2, (y0 + y1) / 2, 0);
    group.add(solid(blade, material));
  };
  addBlade(-half, half, yMax, half);
  addBlade(-half, half, -half, yMin);
  addBlade(-half, xMin, yMin, yMax);
  addBlade(xMax, half, yMin, yMax);
  if (group.children.length === 0) {
    // Fully open: show the body as an outline only.
    group.add(
      new THREE.LineSegments(
        new THREE.EdgesGeometry(new THREE.BoxGeometry(side, side, depth)),
        new THREE.LineBasicMaterial({ color: KIND_COLORS.slit }),
      ),
    );
  }
  return group;
}

function buildGrooves(width: number, length: number, lift: number): THREE.Object3D {
  const points: THREE.Vector3[] = [];
  const count = 24;
  for (let i = 1; i < count; i++) {
    const y = -length / 2 + (length * i) / count;
    points.push(new THREE.Vector3(-width / 2, y, lift), new THREE.Vector3(width / 2, y, lift));
  }
  return new THREE.LineSegments(
    new THREE.BufferGeometry().setFromPoints(points),
    new THREE.LineBasicMaterial({ color: '#ffffff', transparent: true, opacity: 0.7 }),
  );
}

function disposeChildren(group: THREE.Group): void {
  group.traverse((object) => {
    if (object instanceof THREE.Mesh || object instanceof THREE.Line) {
      object.geometry.dispose();
      const materials: THREE.Material[] = [object.material].flat();
      materials.forEach((material) => material.dispose());
    }
  });
  group.clear();
}
