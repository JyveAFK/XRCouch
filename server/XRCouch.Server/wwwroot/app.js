// The page: find rooms by share code, look at one in 3D, download it as a .glb.
import * as THREE from 'three';
import { OrbitControls } from 'three/addons/controls/OrbitControls.js';
import { buildRoom, exportGlb } from './room.js';

const $ = id => document.getElementById(id);
const shapes = fetch('shapes.json').then(r => r.json());
let view = null;     // The 3D view, made when the first room is opened.
let current = null;  // The open room, from buildRoom().
let opening = 0;     // Goes up with every room or code opened, so a slow answer can't replace a newer one.

async function api(path) {
  const res = await fetch('api/' + path);
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.error ?? `The server said ${res.status}.`);
  return data;
}

function count(n, one, many = one + 's') {
  return `${n} ${n === 1 ? one : many}`;
}

async function showRooms(code) {
  const turn = ++opening;
  closeRoom();
  $('rooms').replaceChildren();
  $('status').textContent = 'Loading...';
  try {
    const { rooms } = await api(`shared/${encodeURIComponent(code)}/rooms`);
    if (turn !== opening) return;
    history.replaceState(null, '', '#' + code);
    $('status').textContent = rooms.length ? '' : `${code} hasn't uploaded any rooms. In the app, use Online rooms, then Save and upload this room.`;
    for (const room of rooms) {
      const button = document.createElement('button');
      const detail = document.createElement('small');
      // The server's times are UTC, with or without the Z.
      const when = new Date(/Z$|[+-]\d\d:\d\d$/.test(room.updatedAt) ? room.updatedAt : room.updatedAt + 'Z');
      detail.textContent = `${count(room.pieces, 'piece')}, ${when.toLocaleString([], { dateStyle: 'medium', timeStyle: 'short' })}`;
      button.append(room.name || room.id, detail);
      button.setAttribute('aria-pressed', 'false');
      button.onclick = () => openRoom(code, room, button);
      const item = document.createElement('li');
      item.append(button);
      $('rooms').append(item);
    }
  } catch (e) {
    if (turn === opening) $('status').textContent = e.message;
  }
}

async function openRoom(code, info, button) {
  const turn = ++opening;
  for (const b of $('rooms').querySelectorAll('button')) b.setAttribute('aria-pressed', String(b === button));
  $('status').textContent = 'Loading the room...';
  try {
    const data = await api(`shared/${encodeURIComponent(code)}/rooms/${encodeURIComponent(info.id)}`);
    const built = await buildRoom(data, await shapes);
    if (turn !== opening) return;
    closeRoom();
    current = built;
    $('status').textContent = '';
    $('empty').hidden = true;
    $('view').hidden = $('bar').hidden = false;
    $('room-name').textContent = info.name || info.id;
    $('contents').textContent = [
      count(built.pieces, 'piece') + ' of furniture',
      count(built.lights, 'light'),
      built.scanned ? 'room scan included' : 'no room scan',
    ].join(', ');
    $('notes').textContent = built.notes.join(' ');
    view ??= makeView();
    view.show(built.root);
  } catch (e) {
    if (turn === opening) $('status').textContent = e.message;
  }
}

function closeRoom() {
  if (!current) return;
  view?.clear();
  current = null;
  $('view').hidden = $('bar').hidden = true;
  $('empty').hidden = false;
}

function makeView() {
  const renderer = new THREE.WebGLRenderer({ antialias: true });
  renderer.setPixelRatio(Math.min(devicePixelRatio, 2));
  $('view').append(renderer.domElement);
  const scene = new THREE.Scene();
  scene.background = new THREE.Color('#2a2e35');
  scene.add(new THREE.HemisphereLight('#ffffff', '#8a8378', 1.6));  // Only for looking; not downloaded.
  const camera = new THREE.PerspectiveCamera(45, 1, 0.05, 200);
  const controls = new OrbitControls(camera, renderer.domElement);
  const draw = () => renderer.render(scene, camera);
  controls.addEventListener('change', draw);
  let shown = null;

  new ResizeObserver(() => {
    const { clientWidth: w, clientHeight: h } = $('view');
    if (!w || !h) return;
    renderer.setSize(w, h);
    camera.aspect = w / h;
    camera.updateProjectionMatrix();
    draw();
  }).observe($('view'));

  return {
    show(root) {
      shown = root;
      scene.add(root);
      const box = new THREE.Box3();
      root.traverse(o => { if (o.isMesh) box.expandByObject(o); });
      if (box.isEmpty()) box.set(new THREE.Vector3(-1, 0, -1), new THREE.Vector3(1, 1, 1));
      const ball = box.getBoundingSphere(new THREE.Sphere());
      controls.target.copy(ball.center);
      camera.position.copy(ball.center).addScaledVector(new THREE.Vector3(0.5, 0.75, 1).normalize(), ball.radius * 2.6);
      controls.update();
      draw();
    },
    clear() {
      if (!shown) return;
      scene.remove(shown);
      shown.traverse(o => {
        o.geometry?.dispose();
        for (const m of [o.material ?? []].flat()) {
          for (const v of Object.values(m)) if (v?.isTexture) v.dispose();
          m.dispose();
        }
      });
      shown = null;
    },
  };
}

$('code-form').onsubmit = event => {
  event.preventDefault();
  showRooms($('code').value.trim().toUpperCase());
};

$('download').onclick = async () => {
  const room = current;
  $('download').disabled = true;
  try {
    const link = document.createElement('a');
    link.href = URL.createObjectURL(new Blob([await exportGlb(room)], { type: 'model/gltf-binary' }));
    link.download = ($('room-name').textContent.replace(/[^\p{L}\p{N} _-]+/gu, '').trim() || 'room') + '.glb';
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 60000);
    $('status').textContent = 'Downloaded. In Blender: File > Import > glTF 2.0.';
  } catch (e) {
    $('status').textContent = `Couldn't make the file. ${e.message}`;
  } finally {
    $('download').disabled = false;
  }
};

const fromLink = location.hash.slice(1).toUpperCase();
if (/^[A-Z2-9]{5}$/.test(fromLink)) {
  $('code').value = fromLink;
  showRooms(fromLink);
}
