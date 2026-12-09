import * as THREE from './vendor/three.module.js';

export const plumeStyles = ['waterfall', 'compact', 'cinematic', 'off'];
const number = (row, key) => row?.[key] === '' || row?.[key] == null ? NaN : Number(row[key]);
const flag = value => /^(true|1)$/i.test(String(value)) ? true : /^(false|0)$/i.test(String(value)) ? false : null;
const clamp = value => THREE.MathUtils.clamp(value, 0, 1);

// Family switches are recorded states. Missing switches are unknown, not an
// excuse to fire every engine. Total thrust cannot identify individual engines.
export function engineState(row = {}) {
  let throttle = number(row, 'throttle_actual');
  const estimatedThrottle = !Number.isFinite(throttle);
  if (estimatedThrottle) throttle = number(row, 'throttle_command');
  throttle = Number.isFinite(throttle) ? clamp(throttle) : 0;
  const thrust = number(row, 'thrust');
  const firing = (!Number.isFinite(thrust) || thrust > .001) && throttle > .001;
  const mode = String(row.rapier_mode || '').replace(/[^a-z]/gi, '').toLowerCase();
  const rapierMode = ['air', 'airbreathing'].includes(mode) ? 'air' : ['closed', 'closedcycle', 'rocket'].includes(mode) ? 'closed' : null;
  const rapiers = flag(row.rapiers_active), nervs = flag(row.nervs_active);
  return { throttle, estimatedThrottle, rapiers, nervs, rapierMode,
    rapierPower: firing && rapiers === true && rapierMode ? throttle : 0,
    nervPower: firing && nervs === true ? throttle : 0 };
}

export function atmosphereFraction(row = {}) {
  const pressure = number(row, 'static_pressure');
  if (Number.isFinite(pressure)) return clamp(pressure / 101.325); // kPa, if supplied
  const heights = { kerbin: 5600, eve: 7000, duna: 3000, laythe: 4000, jool: 10000 };
  const scaleHeight = heights[String(row.body || 'Kerbin').toLowerCase()];
  if (!scaleHeight) return 0;
  const altitude = number(row, 'altitude');
  return Number.isFinite(altitude) ? Math.exp(-Math.max(0, altitude) / scaleHeight) : 1;
}

const vertexShader = `
#include <common>
#include <logdepthbuf_pars_vertex>
varying vec3 vLocal;
void main() {
  vLocal = position;
  gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
  #include <logdepthbuf_vertex>
}`;
// Integrate gas density inside each nozzle's bounding volume. This produces
// soft plumes from the side AND directly behind, without camera-facing cards.
// Original WebGL shader, visually informed by StockWaterfallEffects templates;
// no Unity/Waterfall shader or asset is shipped by this viewer.
const fragmentShader = `
precision highp float;
#include <common>
#include <logdepthbuf_pars_fragment>
varying vec3 vLocal;
uniform vec3 cameraLocal;
uniform vec3 startColor;
uniform vec3 endColor;
uniform float time;
uniform float power;
uniform float expansion;
uniform float diamonds;
uniform float softness;
uniform float gain;
uniform mat4 modelViewMatrix;
uniform mat4 projectionMatrix;
void main() {
  #include <logdepthbuf_fragment>
  vec3 ray = normalize(vLocal - cameraLocal);
  vec3 safeRay = sign(ray) * max(abs(ray), vec3(0.00001));
  safeRay += vec3(0.000001);
  vec3 a = (vec3(-1.0, -1.0, 0.0) - cameraLocal) / safeRay;
  vec3 b = (vec3(1.0, 1.0, 1.0) - cameraLocal) / safeRay;
  vec3 nearPlane = min(a, b), farPlane = max(a, b);
  float entry = max(0.0, max(nearPlane.x, max(nearPlane.y, nearPlane.z)));
  float exit = min(farPlane.x, min(farPlane.y, farPlane.z));
  if (exit <= entry) discard;
  float stepLength = (exit - entry) / 28.0;
  vec3 glow = vec3(0.0);
  vec3 firstGas = vLocal;
  bool foundGas = false;
  for (int i = 0; i < 28; i++) {
    vec3 p = cameraLocal + ray * (entry + (float(i) + 0.5) * stepLength);
    float z = clamp(p.z, 0.0, 1.0);
    float shock = pow(0.5 + 0.5 * cos(z * 47.0 - 0.35 * sin(time * 5.0)), 7.0);
    float taper = mix(1.0 / expansion, 0.87, sqrt(z)) * (1.0 - 0.70 * pow(z, 2.0));
    taper *= 1.0 - diamonds * 0.23 * cos(z * 47.0);
    float radial = length(p.xy) / max(0.025, taper);
    float sheath = exp(-radial * radial * softness);
    float core = exp(-radial * radial * 19.0);
    float turbulence = 0.86 + 0.14 * sin(z * 83.0 - time * 22.0 + p.x * 9.0) * sin(p.y * 13.0 + time * 8.0);
    float fade = (1.0 - smoothstep(0.38, 1.0, z)) * smoothstep(0.0, 0.025, z);
    if (!foundGas && sheath * fade > 0.015) { firstGas = p; foundGas = true; }
    vec3 color = mix(startColor, endColor, smoothstep(0.08, 0.8, z));
    glow += (color * sheath * (0.38 + diamonds * shock * 1.8) + vec3(0.8, 0.87, 1.0) * core * 0.45) * fade * turbulence * stepLength;
  }
  if (!foundGas) discard;
  // Depth belongs to the gas nearest the eye, not the far face of its box.
  // Otherwise an engine bell can incorrectly hide exhaust in front of it.
  #ifdef USE_LOGDEPTHBUF_EXT
    vec4 gasClip = projectionMatrix * modelViewMatrix * vec4(firstGas, 1.0);
    gl_FragDepthEXT = log2(max(0.000001, 1.0 + gasClip.w)) * logDepthBufFC * 0.5;
  #endif
  gl_FragColor = vec4(glow * gain * pow(power, 0.65), 1.0);
  #include <colorspace_fragment>
}`;

export function createEnginePlumes(mounts) {
  if (mounts?.schema !== 1 || !Array.isArray(mounts.engines)) throw new Error('Invalid engine mounts');
  const root = new THREE.Group();
  root.name = 'Poseidon engine plumes'; root.userData.animated = true;
  const geometry = new THREE.BoxGeometry(2, 2, 1); geometry.translate(0, 0, .5);
  const materials = {};
  for (const family of ['rapier', 'nerv']) {
    materials[family] = new THREE.ShaderMaterial({
      vertexShader, fragmentShader, transparent: true, depthWrite: false,
      depthTest: true, side: THREE.BackSide, blending: THREE.AdditiveBlending, toneMapped: false,
      uniforms: { cameraLocal: { value: new THREE.Vector3() }, startColor: { value: new THREE.Color() }, endColor: { value: new THREE.Color() },
        time: { value: 0 }, power: { value: 0 }, expansion: { value: 1 }, diamonds: { value: 0 }, softness: { value: 4 }, gain: { value: 1 } }
    });
  }
  const nozzles = [];
  for (const engine of mounts.engines) for (const nozzle of engine.nozzles) {
    const mesh = new THREE.Mesh(geometry, materials[engine.family]);
    mesh.name = `${engine.part} exhaust`;
    mesh.position.fromArray(nozzle.position);
    mesh.quaternion.setFromUnitVectors(new THREE.Vector3(0, 0, 1), new THREE.Vector3().fromArray(nozzle.direction).normalize());
    const inverse = new THREE.Matrix4();
    mesh.onBeforeRender = (_renderer, _scene, camera) => {
      mesh.material.uniforms.cameraLocal.value.copy(camera.position).applyMatrix4(inverse.copy(mesh.matrixWorld).invert());
      mesh.material.uniformsNeedUpdate = true;
    };
    mesh.frustumCulled = false; mesh.visible = false;
    root.add(mesh); nozzles.push({ mesh, ...nozzle, family: engine.family });
  }
  let state = engineState(), style = 'waterfall';
  return { root,
    update(row, replayTime, selectedStyle = 'waterfall') {
      state = engineState(row); style = plumeStyles.includes(selectedStyle) ? selectedStyle : 'waterfall';
      const atmosphere = atmosphereFraction(row), vacuum = 1 - atmosphere;
      const cinematic = style === 'cinematic', compact = style === 'compact';
      for (const family of ['rapier', 'nerv']) {
        const u = materials[family].uniforms, nuclear = family === 'nerv', jet = !nuclear && state.rapierMode === 'air';
        u.time.value = Number.isFinite(replayTime) ? replayTime : 0;
        u.power.value = nuclear ? state.nervPower : state.rapierPower;
        u.expansion.value = (jet ? 1.5 : 1.4 + vacuum * 3.2) * (cinematic ? 1.25 : 1);
        u.diamonds.value = compact ? .16 : nuclear ? atmosphere * .3 : jet ? .85 : .75 * atmosphere + .15;
        u.softness.value = compact ? 7 : 4.5;
        u.gain.value = cinematic ? 2.2 : compact ? 1.1 : 1.65;
        // SWE methane jet / methalox RAPIER: blue core, violet fringe.
        // SWE nuclear upper: pale blue core, warm orange/pink outer exhaust.
        u.startColor.value.set(nuclear ? 0x98beff : jet ? 0x8292ff : 0x687fff);
        u.endColor.value.set(nuclear ? 0xff7953 : jet ? 0xc451ff : 0xe78aff);
      }
      for (const nozzle of nozzles) {
        const power = nozzle.family === 'nerv' ? state.nervPower : state.rapierPower;
        const jet = nozzle.family === 'rapier' && state.rapierMode === 'air';
        const length = (nozzle.family === 'nerv' ? 5.2 : jet ? 5.8 : 4.6) * (.18 + .82 * Math.sqrt(power)) * (compact ? .65 : cinematic ? 1.45 : 1);
        const width = nozzle.radius * materials[nozzle.family].uniforms.expansion.value;
        nozzle.mesh.scale.set(width, width, length);
        nozzle.mesh.visible = style !== 'off' && power > .001;
      }
      return state;
    },
    diagnostics() { return { ...state, style, nozzleCount: nozzles.length, visibleNozzles: nozzles.filter(n => n.mesh.visible).length,
      time: materials.nerv.uniforms.time.value, mounts: nozzles.map(n => ({family:n.family, position:n.position, direction:n.direction})) }; }
  };
}
