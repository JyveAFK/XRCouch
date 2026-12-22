// Builds a saved room as a three.js scene, and turns that into a .glb file for Blender.
//
// The furniture's shapes and colours come from shapes.json, which tools/export_shapes.gd
// writes from the app's own scripts. A room is the JSON the app uploads: pieces, lights
// and, if it was included, the headset's scan of the real room.
import * as THREE from 'three';
import { GLTFExporter } from 'three/addons/exporters/GLTFExporter.js';
import { mergeGeometries } from 'three/addons/utils/BufferGeometryUtils.js';

const IMAGES = /\.(png|jpe?g|webp)$/i;

// Blender turns a glTF file's candela and lux into watts by dividing by 683.
const LUMENS_PER_WATT = 683;
const POINT_WATTS = 30;  // At Normal brightness.
const SUN_WATTS = 2;     // Per square metre.

const SCAN_LOOKS = {
  FLOOR: ['Floor', '#8a7358'],
  CEILING: ['Ceiling', '#e0e0de'],
  WALL_FACE: ['Wall', '#bdb8b0'],
  INNER_WALL_FACE: ['Inner wall', '#bdb8b0'],
  INVISIBLE_WALL_FACE: ['Open side', '#bdb8b0'],
  DOOR_FRAME: ['Door', '#8c6e52'],
  WINDOW_FRAME: ['Window', '#b8d9f5'],
};
const OPENINGS = ['DOOR_FRAME', 'WINDOW_FRAME'];
const REAL_COLOR = '#d9a066';

const radians = THREE.MathUtils.degToRad;
const list = value => Array.isArray(value) ? value : [];
const vector = (value, fallback) => Array.isArray(value) && value.length === 3 ? value.map(Number) : fallback;

/** Returns {root, pieces, lights, scanned, notes, watts}. */
export async function buildRoom(data, shapes) {
  const root = new THREE.Group();
  root.name = data.name || 'Room';
  const notes = new Set();
  const watts = new Map();  // Each light's brightness in the file; the preview uses its own.

  const furniture = group(root, 'Furniture');
  const material = materialMaker(shapes, notes);
  const wood = new THREE.MeshStandardMaterial({ name: 'Wood trim', color: '#' + shapes.wood.color, roughness: shapes.wood.roughness });
  for (const piece of list(data.pieces)) {
    const type = shapes.types[piece?.type];
    if (!type) {
      notes.add(`This page doesn't know the furniture type "${piece?.type}", so it's left out.`);
      continue;
    }
    furniture.add(buildPiece(piece, type, await material(piece), wood));
  }

  const lights = group(root, 'Lights');
  for (const item of list(data.lights)) lights.add(buildLight(item, shapes.lights, watts));

  const surfaces = list(data.scan?.surfaces);
  if (surfaces.length) {
    const room = group(root, 'Room scan');
    const real = group(root, 'Real furniture');
    const looks = new Map();
    for (const s of surfaces) {
      const mesh = buildSurface(s, looks);
      if (mesh) (s.box ? real : room).add(mesh);
    }
  }
  return { root, pieces: furniture.children.length, lights: lights.children.length, scanned: surfaces.length > 0, notes: [...notes], watts };
}

/** Returns the room as the bytes of a .glb file. */
export async function exportGlb({ root, watts }) {
  // Walls are one-sided on screen, so you can see into the room, but not in the file.
  const copy = root.clone();
  const doubled = new Map();
  copy.traverse(o => {
    if (o.isMesh && o.parent.name === 'Room scan') {
      if (!doubled.has(o.material)) {
        const both = o.material.clone();
        both.side = THREE.DoubleSide;
        doubled.set(o.material, both);
      }
      o.material = doubled.get(o.material);
    }
  });
  // Lights lose their target when cloned, so use the originals' settings.
  const lights = copy.getObjectByName('Lights');
  lights.clear();
  for (const [light, w] of watts) {
    const out = light.clone(false);
    out.intensity = light.isPointLight ? w * LUMENS_PER_WATT / (4 * Math.PI) : w * LUMENS_PER_WATT;
    if (light.isDirectionalLight) aimForward(out);
    lights.add(out);
  }
  return new GLTFExporter().parseAsync(copy, { binary: true });
}

function group(parent, name) {
  const g = new THREE.Group();
  g.name = name;
  parent.add(g);
  return g;
}

/** One object per piece, with its fabric and its wood as two materials. */
function buildPiece(piece, type, fabric, wood) {
  const main = [], trim = [];
  for (const part of type.parts) {
    const [w, h, d] = part.size;
    const geometry = part.shape === 'cyl' ? new THREE.CylinderGeometry(w / 2, w / 2, h, 24) : new THREE.BoxGeometry(w, h, d);
    wrapTexture(geometry, part, part.main ? fabric.textureScale : [1, 1, 1]);
    geometry.translate(...part.at);
    (part.main ? main : trim).push(geometry);
  }
  const sets = [[main, fabric.material], [trim, wood]].filter(([parts]) => parts.length);
  const mesh = new THREE.Mesh(mergeGeometries(sets.map(([parts]) => mergeGeometries(parts)), true), sets.map(([, m]) => m));
  mesh.name = type.label;
  mesh.position.set(...vector(piece.position, [0, 0, -1.5]));
  mesh.rotation.y = radians(Number(piece.rotation_y_degrees) || 0);
  return mesh;
}

/** The app projects textures from three sides, in metres. A .glb can't, so do it in the UVs. */
function wrapTexture(geometry, { shape, size }, [sx, sy, sz]) {
  const { position: p, normal: n, uv } = geometry.attributes;
  for (let i = 0; i < p.count; i++) {
    const x = p.getX(i) * sx, y = p.getY(i) * sy, z = p.getZ(i) * sz;
    if (Math.abs(n.getY(i)) > 0.5) uv.setXY(i, x, -z);
    else if (shape === 'cyl') uv.setXY(i, uv.getX(i) * Math.PI * size[0] * sx, y);  // Rolled round the side.
    else if (Math.abs(n.getX(i)) > 0.5) uv.setXY(i, z, y);
    else uv.setXY(i, x, y);
  }
}

function buildLight(item, looks, watts) {
  const color = '#' + (looks.colors[item?.color] ?? looks.colors['Warm white']);
  const level = looks.brightness[item?.brightness] ?? 1;
  const sun = item?.kind === 'sun';
  const light = sun ? new THREE.DirectionalLight(color, 1.5 * level) : new THREE.PointLight(color, 6 * level);
  light.name = sun ? 'Sun' : 'Light';
  light.position.set(...vector(item?.position, [0, 2, -1.5]));
  if (sun) {
    light.rotation.set(radians(looks.sun_pitch_degrees), radians(Number(item.rotation_y_degrees) || 0), 0, 'YXZ');
    aimForward(light);
  }
  watts.set(light, (sun ? SUN_WATTS : POINT_WATTS) * level);
  return light;
}

/** three.js aims a sun at its target; glTF, like the app, shines it along its own -Z. */
function aimForward(light) {
  light.target = new THREE.Object3D();
  light.target.position.set(0, 0, -1);
  light.add(light.target);
}

/** One part of the room scan, lying in its own X/Y plane and facing into the room. */
function buildSurface(s, looks) {
  const at = vector(s?.position), basis = list(s?.basis).map(Number);
  if (!at || basis.length !== 9) return null;
  const [name, color] = s.box ? ['Real ' + String(s.label || 'object').toLowerCase().replaceAll('_', ' '), REAL_COLOR]
    : SCAN_LOOKS[s.label] ?? [String(s.label), '#bdb8b0'];
  let geometry;
  if (s.box) {
    const [x, y, z, w, h, d] = s.box.map(Number);
    geometry = new THREE.BoxGeometry(w, h, d).translate(x + w / 2, y + h / 2, z + d / 2);
  } else {
    const points = list(s.outline).map(([x, y]) => new THREE.Vector2(x, y));
    if (points.length < 3) return null;
    if (OPENINGS.includes(s.label)) {
      // A thin panel, so it stands out from the wall it's in.
      const box = new THREE.Box2().setFromPoints(points);
      const size = box.getSize(new THREE.Vector2()), middle = box.getCenter(new THREE.Vector2());
      geometry = new THREE.BoxGeometry(size.x, size.y, 0.04).translate(middle.x, middle.y, 0);
    } else {
      geometry = new THREE.ShapeGeometry(new THREE.Shape(points));
    }
  }
  const key = s.box ? 'real' : name;
  if (!looks.has(key)) looks.set(key, new THREE.MeshStandardMaterial({ name: s.box ? 'Real furniture' : name, color, roughness: 0.95 }));
  const mesh = new THREE.Mesh(geometry, looks.get(key));
  mesh.name = name;
  const axis = i => new THREE.Vector3(...basis.slice(i * 3, i * 3 + 3));
  mesh.quaternion.setFromRotationMatrix(new THREE.Matrix4().makeBasis(axis(0), axis(1), axis(2)));
  mesh.position.set(...at);
  return mesh;
}

// ---------------------------------------------------------------- materials

/** Returns a function that gives a piece's {material, textureScale}. Pieces that look the same share one. */
function materialMaker(shapes, notes) {
  const made = new Map();
  return piece => {
    const web = piece.web_material?.path ? piece.web_material : null;
    const key = JSON.stringify([web?.server, web?.path, web ? '' : piece.fabric, piece.color]);
    if (!made.has(key)) made.set(key, make(piece, web));
    return made.get(key);
  };

  async function make(piece, web) {
    const color = '#' + (shapes.colors[piece.color] ?? shapes.colors.Stone);
    if (web) {
      const name = web.name || web.path;
      try {
        const got = await loadWebMaterial(web);
        got.material.name = name;
        got.material.color.set(color);
        return got;
      } catch (e) {
        notes.add(`Couldn't get the material "${name}", so it's a plain colour. ${e.message}`);
        return { material: new THREE.MeshStandardMaterial({ name, color, roughness: 0.8 }), textureScale: [1, 1, 1] };
      }
    }
    const fabric = piece.fabric in shapes.roughness ? piece.fabric : 'cotton';
    const material = new THREE.MeshStandardMaterial({ name: `${piece.color} ${fabric}`, color, roughness: shapes.roughness[fabric] });
    return { material, textureScale: [1, 1, 1] };
  }
}

/** Material files come through the room server, since browsers can't read them from another site. */
async function fetchFile(url) {
  const res = await fetch('api/material-file?url=' + encodeURIComponent(url));
  if (!res.ok) throw new Error((await res.json().catch(() => ({}))).error ?? `The server said ${res.status}.`);
  return res;
}

async function loadTexture(url, isColor) {
  if (!IMAGES.test(new URL(url).pathname)) throw new Error('Only PNG, JPG and WebP textures work here.');
  const blob = URL.createObjectURL(await (await fetchFile(url)).blob());
  try {
    const texture = await new THREE.TextureLoader().loadAsync(blob);
    texture.wrapS = texture.wrapT = THREE.RepeatWrapping;
    if (isColor) texture.colorSpace = THREE.SRGBColorSpace;
    return texture;
  } catch {
    throw new Error("Couldn't read one of its images.");
  } finally {
    URL.revokeObjectURL(blob);
  }
}

/** Reads the same files as the app's web_materials.gd: a single image, or a Godot .tres. */
async function loadWebMaterial({ server = '', path }) {
  const url = path.includes('://') ? path : server.replace(/\/$/, '') + '/' + path.replace(/^\//, '');
  if (!URL.canParse(url)) throw new Error("Its address isn't saved with the room.");
  if (IMAGES.test(new URL(url).pathname)) {
    return { material: new THREE.MeshStandardMaterial({ map: await loadTexture(url, true), roughness: 0.8 }), textureScale: [1, 1, 1] };
  }

  const text = await (await fetchFile(url)).text();
  if (!/^\[gd_resource[^\]]*type="(StandardMaterial3D|ORMMaterial3D)"/m.test(text)) throw new Error('Shader materials only work in the app.');
  const files = {};
  for (const [, attributes] of text.matchAll(/^\[ext_resource\s+([^\]]*)\]/gm)) {
    const { path: file, id } = Object.fromEntries([...attributes.matchAll(/(\w+)="([^"]*)"/g)].map(m => [m[1], m[2]]));
    if (file && id) files[id] = new URL(file.startsWith('res://') ? file.split('/').pop() : file, url).href;
  }
  const properties = Object.fromEntries([...text.matchAll(/^(\w+)\s*=\s*(.+?)\s*$/gm)].map(m => [m[1], m[2]]));
  const number = (name, fallback) => name in properties ? Number(properties[name]) : fallback;
  const texture = (name, isColor = false) => {
    const file = files[properties[name]?.match(/^ExtResource\(\s*"([^"]+)"\s*\)$/)?.[1]];
    return file ? loadTexture(file, isColor) : null;
  };
  const [map, normalMap, orm, rough, metal] = await Promise.all([
    texture('albedo_texture', true),
    properties.normal_enabled === 'true' ? texture('normal_texture') : null,
    texture('orm_texture'), texture('roughness_texture'), texture('metallic_texture'),
  ]);
  const material = new THREE.MeshStandardMaterial({
    map, normalMap,
    roughnessMap: orm ?? rough, metalnessMap: orm ?? metal,
    roughness: orm ? 1 : number('roughness', 1), metalness: orm ? 1 : number('metallic', 0),
  });
  material.normalScale.setScalar(number('normal_scale', 1));
  const scale = properties.uv1_scale?.match(/^Vector3\(([^)]*)\)$/)?.[1].split(',').map(Number);
  return { material, textureScale: scale?.length === 3 && scale.every(Number.isFinite) ? scale : [1, 1, 1] };
}
