import * as THREE from './vendor/three.module.js';
import { OBJLoader } from './vendor/OBJLoader.js';
import { toCreasedNormals } from './vendor/BufferGeometryUtils.js';
import { createActuatorRig, actuatorTrack, actuatorAt, gearCommand, brakeCommand } from './replay-actuators.js';
import { createEnginePlumes, engineState, plumeStyles } from './replay-engines.js';
import { parseCsv as csv } from './replay-csv.js';
import { replayClock, interpolateRow, sampleAt } from './replay-timing.js';
import { runwayFrame, runwayCoordinates, isGrounded, minimumSupport, cockpitRunwaySurface } from './replay-geometry.js';
import { buildSeries, segments, findMoments, condenseEvents, classifyEvent, parseDetail, assessSituation, bankSign, humanize } from './replay-analysis.js';
import { createChartDock } from './replay-charts.js';
import { findAnomalies } from './replay-anomalies.js';
import { createExtras } from './replay-extras.js';

const $ = id => document.getElementById(id);
const flightFile = $('flight-file'), eventFile = $('event-file'), radiusInput = $('radius'), cameraModeInput = $('camera-mode');
const sceneHost = $('scene'), summary = $('summary'), hud = $('hud'), timeline = $('timeline');
const playButton = $('play'), timeLabel = $('time'), eventList = $('events'), variables = $('variables');
const frameSummary = $('frame-summary'), vacuumGuidance = $('vacuum-guidance');
const vacuumState = $('vacuum-state'), vacuumValues = $('vacuum-values');
let rows = [], events = [], clock = [], active = 0, playing = false, lastAnimation = 0;
let displayedRow = null, smooth = true, lastPanelUpdate = 0, lastRawIndex = -1;
let series = new Map(), phases = [], moments = [], eventLog = [], eventTimes = [], bankConvention = 1;
let anomalies = [], ghosts = [], extras = null;
let momentFilter = 'all', eventFilter = 'key', shownEvents = [], shownMoments = [], lastEventCursor = -1, lastMomentCursor = -1;
const chartDock = createChartDock($('chart-dock'), { onSeek: time => { lastAnimation = 0; showTime(time, true); } });
let scene, camera, renderer, vehicle, craft, pathObject, runwayObject, targetObject, planet, drag = null;
let runway = null, deployedGearPoints = null, craftPoints = new Float32Array(), craftLength = 24.513;
let locator, contactShadow, terrainPatch, resizeObserver, playbackTime = 0, playbackSpeed = 1;
let paintReady = false, paintErrors = [], paintData = null, paintMaterials = [], environmentMap = null, environmentTarget = null, movingParts = null, actuatorRig = null, gearTrack = [], brakeTrack = [], currentGear = null, currentBrake = null;
let modelState = 'procedural model', renderError = '', modelReady = false;
let enginePlumes = null, plumeError = '', plumeStyle = 'waterfall';
try { const saved = localStorage.getItem('pos-replay-plume-style'); if (plumeStyles.includes(saved)) plumeStyle = saved; } catch {}
$('plume-style').value = plumeStyle;
const engineMountsReady = fetch('assets/replay-engine-mounts.json').then(response => {
  if (!response.ok) throw new Error('Engine nozzle mounts unavailable');
  return response.json();
}).catch(error => { plumeError = error.message; return null; });
const renderStatus = $('render-status');
let yaw = .55, pitch = .25, distance = .12, cameraMode = 'chase';
let lastForward = new THREE.Vector3(0, 0, 1), lastUp = new THREE.Vector3(0, 1, 0);
let terrainNormalTexture, cloudObject, terrainHeightTexture, terrainAlbedoTexture, terrainPixels, terrainWidth = 0, terrainHeight = 0;
let poseidonModelPromise = null, poseidonModelTemplate = null;
let facingYawOffset = 0;
const TERRAIN_EXAGGERATION = 1;
// KSP's map view is horizontally mirrored relative to Three.js' usual longitude frame.
// Keep north/south intact and use this sign everywhere a geographic coordinate becomes 3D.
const KERBIN_LONGITUDE_SIGN = -1;
const KITT0PIA = 'https://raw.githubusercontent.com/Kopernicus/kittopia-dumps/master';
const stockBody = (name, radius, minimum, maximum, terrain = true) => ({
  name, radius, minimum, maximum,
  heightUrl: terrain ? (name === 'Kerbin' ? 'assets/kerbin-height.png' : `${KITT0PIA}/HeightMaps/${name}_Height.png`) : null,
  colorUrl: terrain ? (name === 'Kerbin' ? 'assets/kerbin-satellite.jpg' : `${KITT0PIA}/ColorMaps/${name}_Color.png`) : null
});
// Stock KSP radii and the elevation ranges used to decode Kittopia's
// greyscale height maps. Jool is a gas giant, so it intentionally has no
// terrain map.
const STOCK_BODIES = {
  moho: stockBody('Moho', 250000, 0, 6800), eve: stockBody('Eve', 700000, 0, 7540),
  gilly: stockBody('Gilly', 13000, -250, 6400), kerbin: stockBody('Kerbin', 600000, -1500, 5000),
  mun: stockBody('Mun', 200000, 0, 7200), minmus: stockBody('Minmus', 60000, 0, 5750),
  duna: stockBody('Duna', 320000, -800, 8264), ike: stockBody('Ike', 130000, 0, 12750),
  dres: stockBody('Dres', 138000, 0, 5700), jool: stockBody('Jool', 6000000, 0, 0, false),
  laythe: stockBody('Laythe', 500000, -1000, 3700), vall: stockBody('Vall', 300000, 0, 7975),
  tylo: stockBody('Tylo', 600000, 0, 10000), bop: stockBody('Bop', 65000, -250, 22000),
  pol: stockBody('Pol', 44000, -250, 6000), eeloo: stockBody('Eeloo', 210000, 0, 3900)
};
const localTexturesReady = fetch('assets/local-body-textures.json').then(response => response.ok ? response.json() : {}).then(manifest => {
  for (const [key, textures] of Object.entries(manifest)) if (STOCK_BODIES[key]) Object.assign(STOCK_BODIES[key], textures);
}).catch(error => console.warn('Local planet pack unavailable; using fallback maps.', error));
const detailTextureCache = new Map();
function detailTexture(url, normal = false) {
  if (!url) return null;
  if (!detailTextureCache.has(url)) {
    const texture = new THREE.TextureLoader().load(url, render);
    texture.wrapS = texture.wrapT = THREE.RepeatWrapping; texture.anisotropy = Math.min(8, renderer.capabilities.getMaxAnisotropy());
    if (normal) texture.channel = 1;
    detailTextureCache.set(url, texture);
  }
  return detailTextureCache.get(url);
}
let activeBodyKey = 'kerbin', activeBody = STOCK_BODIES.kerbin, terrainLoadGeneration = 0;
const bodyKey = name => String(name || 'Kerbin').trim().toLowerCase().replace(/^the\s+/, '');
function selectReplayBody(name) {
  const key = bodyKey(name);
  const next = STOCK_BODIES[key] || STOCK_BODIES.kerbin;
  if (key === activeBodyKey && next === activeBody) return false;
  activeBodyKey = key; activeBody = next; terrainLoadGeneration += 1;
  terrainHeightTexture?.dispose(); terrainAlbedoTexture?.dispose(); terrainNormalTexture?.dispose();
  terrainHeightTexture = null; terrainAlbedoTexture = null; terrainNormalTexture = null; terrainPixels = null;
  terrainWidth = 0; terrainHeight = 0; runway = null;
  radiusInput.value = activeBody.radius;
  return true;
}

const num = (row, key, fallback = 0) => {
  const value = row?.[key] === '' || row?.[key] == null ? NaN : Number(row[key]);
  return Number.isFinite(value) ? value : fallback;
};
const readable = key => key.replaceAll('_', ' ').replace(/\b\w/g, letter => letter.toUpperCase());
const format = value => value == null || value === '' ? '—' : Number.isFinite(Number(value)) ? Number(value).toLocaleString(undefined, { maximumFractionDigits: 3 }) : value;
const hasValue = (row, key) => row && row[key] !== undefined && row[key] !== '';
const bool = value => String(value).toLowerCase() === 'true' || String(value) === '1';
const toClock = seconds => {
  seconds = Math.max(0, Math.floor(Number(seconds) || 0));
  return `${String(Math.floor(seconds / 3600)).padStart(2, '0')}:${String(Math.floor(seconds / 60) % 60).padStart(2, '0')}:${String(seconds % 60).padStart(2, '0')}`;
};
function geographicUv(latitude, longitude, heightMap = false) {
  // The bundled satellite map is a conventional equirectangular map.
  // Kittopia's height maps and remote color maps have a reflected, shifted U.
  // Decode those separately rather than putting the space centre in the sea.
  const longitudeU = ((Number(longitude) + 180) % 360 + 360) % 360 / 360;
  return {
    u: activeBodyKey === 'kerbin' && activeBody.colorConvention !== 'kittopia' && !heightMap ? longitudeU : (1.75 - longitudeU) % 1,
    v: THREE.MathUtils.clamp((90 - Number(latitude)) / 180, 0, 1)
  };
}
function positionAt(latitude, longitude, altitude = 0) {
  const bodyRadius = Math.max(1, Number(radiusInput.value) || activeBody.radius);
  const scale = 60 / bodyRadius;
  const lat = Number(latitude) * Math.PI / 180;
  const lng = Number(longitude) * Math.PI / 180;
  const radius = (bodyRadius + Number(altitude)) * scale;
  return new THREE.Vector3(
    radius * Math.cos(lat) * Math.cos(lng),
    radius * Math.sin(lat),
    KERBIN_LONGITUDE_SIGN * radius * Math.cos(lat) * Math.sin(lng)
  );
}
function longitudeFromDirection(direction) {
  return Math.atan2(KERBIN_LONGITUDE_SIGN * direction.z, direction.x) * 180 / Math.PI;
}
function scaledPosition(row) { return positionAt(num(row, 'latitude'), num(row, 'longitude'), num(row, 'altitude')); }
function terrainScale() {
  return 60 / Math.max(1, Number(radiusInput.value) || activeBody.radius);
}
function terrainRawElevation(latitude, longitude) {
  if (!terrainPixels) return 0;
  const { u, v } = geographicUv(latitude, longitude, true);
  const x = Math.round(u * (terrainWidth - 1));
  const y = Math.round(v * (terrainHeight - 1));
  const elevation = activeBody.minimum + (activeBody.maximum - activeBody.minimum) * terrainPixels[(y * terrainWidth + x) * 4] / 255;
  return ['kerbin', 'eve', 'laythe'].includes(activeBodyKey) ? Math.max(0, elevation) : elevation;
}
function terrainElevation(latitude, longitude) {
  const baseElevation = terrainRawElevation(latitude, longitude) * TERRAIN_EXAGGERATION;
  if (!runway) return baseElevation;
  const point = positionAt(latitude, longitude, runway.altitude);
  const local = runwayCoordinates(point, runway);
  const outside = Math.hypot(Math.max(0, Math.abs(local.along) - runway.length / 2), local.across);
  const influence = 1 - THREE.MathUtils.smoothstep(outside / terrainScale(), 100, 1400);
  const planeAltitude = runway.altitude - local.height / terrainScale() - .25;
  return THREE.MathUtils.lerp(baseElevation, planeAltitude, influence);
}
function readTerrainData(image) {
  const canvas = document.createElement('canvas');
  canvas.width = image.naturalWidth || image.width; canvas.height = image.naturalHeight || image.height;
  const context = canvas.getContext('2d', { willReadFrequently: true });
  context.drawImage(image, 0, 0, canvas.width, canvas.height);
  const imageData = context.getImageData(0, 0, canvas.width, canvas.height);
  terrainPixels = imageData.data; terrainWidth = canvas.width; terrainHeight = canvas.height;
}
function deployedGearContactPoints() {
  if (!deployedGearPoints) {
    const parent = new THREE.Group(), rig = createActuatorRig();
    parent.add(rig.root); rig.update(1,0); parent.updateMatrixWorld(true);
    deployedGearPoints = rig.supportPoints(); disposeCraftPart(rig.root);
  }
  return deployedGearPoints;
}
function cockpitClearance(row, frame) {
  const { rotation } = vehicleAttitude(row, 0);
  rotation.multiply(new THREE.Quaternion().setFromAxisAngle(new THREE.Vector3(0,0,1), -THREE.MathUtils.degToRad(num(row,'roll'))));
  return Math.max(minimumSupport(craftPoints, rotation, frame.normal, terrainScale()),
    minimumSupport(deployedGearContactPoints(), rotation, frame.normal, terrainScale())) / terrainScale();
}
function calibrateRunwayTerrain() {
  runway = null;
  const keys = ['runway_start_latitude', 'runway_start_longitude', 'runway_end_latitude', 'runway_end_longitude', 'runway_altitude'];
  const row = rows.find(row => bodyKey(row.body) === activeBodyKey && keys.every(key => hasValue(row, key) && Number.isFinite(Number(row[key]))) &&
    (num(row, keys[0]) !== num(row, keys[2]) || num(row, keys[1]) !== num(row, keys[3])));
  if (!row) return;
  const altitude = num(row, 'runway_altitude');
  const start = positionAt(row.runway_start_latitude, row.runway_start_longitude, altitude);
  const end = positionAt(row.runway_end_latitude, row.runway_end_longitude, altitude);
  const reference = runwayFrame(start, end, activeBody.radius, altitude, terrainScale());
  const normal = reference.normal;
  const level = { latitude: Math.asin(normal.y)*180/Math.PI, longitude: longitudeFromDirection(normal), heading: num(row,'runway_heading',90), pitch:0, roll:0 };
  const clearance = cockpitClearance(level, reference);
  const grounded = rows.filter(sample => {
    if (bodyKey(sample.body) !== activeBodyKey || !isGrounded(sample) || gearCommand(sample) === 0 || Math.abs(num(sample,'pitch')) > 10 || Math.abs(num(sample,'roll')) > 10) return false;
    const local = runwayCoordinates(scaledPosition(sample),reference);
    return Math.abs(local.along) < reference.length/2 && Math.abs(local.across) < reference.width/2;
  });
  // A bounded spread of stable contact samples keeps calibration inexpensive on
  // high-rate logs while retaining the takeoff/landing ends of the runway.
  const groundSamples = [];
  const count = Math.min(21, grounded.length);
  for (let i=0;i<count;i++) {
    const sample = grounded[Math.round(i*(grounded.length-1)/Math.max(1,count-1))];
    groundSamples.push({point:scaledPosition(sample),clearanceMetres:cockpitClearance(sample,reference)});
  }
  runway = cockpitRunwaySurface(reference, terrainScale(), clearance, groundSamples);
  runway.heading = num(row,'runway_heading',90);
}
function loadTerrainHeight() {
  if (terrainHeightTexture) return terrainHeightTexture;
  const generation = terrainLoadGeneration;
  const source = activeBody.heightUrl || null;
  if (!source) return null;
  terrainHeightTexture = new THREE.TextureLoader().setCrossOrigin('anonymous').load(
    source,
    texture => {
      if (generation !== terrainLoadGeneration) return;
      texture.colorSpace = THREE.NoColorSpace; texture.flipY = false; texture.needsUpdate = true;
      try {
        readTerrainData(texture.image); calibrateRunwayTerrain(); makePlanet();
        if (rows.length) { buildPath(); showTime(playbackTime, true); }
      } catch (error) { updateRenderStatus('Height map pixels unavailable; using an approximate surface.'); console.warn(error); }
      render();
    },
    undefined,
    () => { if (generation === terrainLoadGeneration) { terrainHeightTexture = null; updateRenderStatus('Height map unavailable; runway still uses the cockpit datum and deployed-gear clearance.'); } }
  );
  return terrainHeightTexture;
}
function makeJoolTexture() {
  const canvas = document.createElement('canvas'); canvas.width = 1024; canvas.height = 512;
  const context = canvas.getContext('2d');
  const bands = ['#d6b96c', '#b99353', '#d8c97a', '#9d7a43', '#cfb260', '#7b613d', '#cda65a', '#e0cf84'];
  bands.forEach((color, index) => { context.fillStyle = color; context.fillRect(0, index * 64, canvas.width, 66); });
  context.globalAlpha = .16;
  for (let y = 0; y < canvas.height; y += 19) { context.fillStyle = y % 38 ? '#ffffff' : '#312618'; context.fillRect(0, y, canvas.width, 5); }
  const texture = new THREE.CanvasTexture(canvas); texture.colorSpace = THREE.SRGBColorSpace; texture.flipY = false;
  return texture;
}
function loadTerrainAlbedo() {
  if (terrainAlbedoTexture) return terrainAlbedoTexture;
  const generation = terrainLoadGeneration;
  const source = activeBody.colorUrl || null;
  if (!source) { terrainAlbedoTexture = activeBody.name === 'Jool' ? makeJoolTexture() : null; return terrainAlbedoTexture; }
  terrainAlbedoTexture = new THREE.TextureLoader().setCrossOrigin('anonymous').load(
    source,
    texture => {
      if (generation !== terrainLoadGeneration) return;
      texture.colorSpace = THREE.SRGBColorSpace;
      texture.flipY = false;
      texture.wrapS = THREE.RepeatWrapping;
      texture.anisotropy = renderer?.capabilities?.getMaxAnisotropy?.() || 1;
      texture.needsUpdate = true;
      if (planet?.material) { planet.material.map = texture; planet.material.needsUpdate = true; }
      if (terrainPatch?.material) { terrainPatch.material.map = texture; terrainPatch.material.needsUpdate = true; }
      render();
    },
    undefined,
    () => { if (generation === terrainLoadGeneration) { terrainAlbedoTexture = null; updateRenderStatus('Color map unavailable; using shaded terrain.'); } }
  );
  return terrainAlbedoTexture;
}
function loadTerrainNormal() {
  if (terrainNormalTexture || !activeBody.normalUrl) return terrainNormalTexture;
  const generation = terrainLoadGeneration;
  terrainNormalTexture = new THREE.TextureLoader().load(activeBody.normalUrl, texture => {
    if (generation !== terrainLoadGeneration) return;
    texture.flipY = false; texture.needsUpdate = true;
    if (planet) { planet.material.normalMap = texture; planet.material.needsUpdate = true; }
    render();
  });
  terrainNormalTexture.flipY = false;
  return terrainNormalTexture;
}
function makeClouds() {
  if (cloudObject) { cloudObject.material.map?.dispose(); remove(cloudObject); cloudObject = null; }
  if (!activeBody.cloudUrl) return;
  const generation = terrainLoadGeneration;
  const map = new THREE.TextureLoader().load(activeBody.cloudUrl, texture => { if (generation === terrainLoadGeneration) { texture.flipY = false; texture.needsUpdate = true; render(); } });
  map.flipY = false; map.colorSpace = THREE.SRGBColorSpace;
  const geometry = new THREE.SphereGeometry(60 + 4600 * terrainScale(), 128, 64);
  const points = geometry.getAttribute('position'), uvs = geometry.getAttribute('uv'), point = new THREE.Vector3();
  for (let i=0;i<points.count;i++) {
    point.fromBufferAttribute(points,i).normalize(); const latitude=Math.asin(point.y)*180/Math.PI, longitude=longitudeFromDirection(point);
    const {u,v}=geographicUv(latitude,longitude); uvs.setXY(i,(u+30/360)%1,v);
  }
  cloudObject = new THREE.Mesh(geometry,new THREE.MeshPhongMaterial({map, transparent:true, opacity:.59, depthWrite:false, side:THREE.FrontSide}));
  scene.add(cloudObject);
}
function makePlanet() {
  if (planet) remove(planet);
  const terrainHeight = loadTerrainHeight();
  const terrainAlbedo = loadTerrainAlbedo();
  const normalMap = loadTerrainNormal();
    const geometry = new THREE.SphereGeometry(60, 512, 256);
  const positions = geometry.getAttribute('position');
  const uvs = geometry.getAttribute('uv');
  const point = new THREE.Vector3();
  for (let i = 0; i < positions.count; i += 1) {
    point.fromBufferAttribute(positions, i).normalize();
    const latitude = Math.asin(point.y) * 180 / Math.PI;
    const longitude = longitudeFromDirection(point);
    if (terrainPixels) {
      let elevation = terrainElevation(latitude, longitude);
      if (runway) {
        const local = runwayCoordinates(positionAt(latitude, longitude, runway.altitude), runway);
        const near = Math.hypot(local.across, Math.max(0, Math.abs(local.along) - runway.length / 2)) / terrainScale();
        const blend = 1 - THREE.MathUtils.smoothstep(near, 6000, 13000);
        elevation = THREE.MathUtils.lerp(elevation, Math.min(elevation, runway.altitude - 30), blend);
      }
      point.multiplyScalar(60 + elevation * terrainScale());
      positions.setXYZ(i, point.x, point.y, point.z);
    }
    const { u, v } = geographicUv(latitude, longitude);
    uvs.setXY(i, u, v);
  }
  if (terrainPixels) {
    positions.needsUpdate = true;
    geometry.computeVertexNormals();
  }
  uvs.needsUpdate = true;
  planet = new THREE.Mesh(
    geometry,
    new THREE.MeshStandardMaterial({
      color: 0xffffff, roughness: .88, metalness: 0,
      normalMap, normalScale: new THREE.Vector2(.65,-.65),
      map: terrainAlbedo || terrainHeight,
      displacementMap: null,
      transparent: false
    })
  );
  scene.add(planet);
  buildTerrainPatch(); makeClouds();
}
function material(color, options = {}) { return new THREE.MeshPhongMaterial({ color, flatShading: false, ...options }); }
function makeWing(points, color) {
  const shape = new THREE.Shape();
  shape.moveTo(points[0][0], points[0][1]);
  points.slice(1).forEach(([x, z]) => shape.lineTo(x, z));
  shape.closePath();
  const geometry = new THREE.ExtrudeGeometry(shape, { depth: .14, bevelEnabled: false });
  geometry.rotateX(Math.PI / 2);
  const wing = new THREE.Mesh(geometry, material(color, { side: THREE.DoubleSide }));
  wing.position.y = -.03;
  return wing;
}
async function loadPaintData() {
  try {
    const [metadataResponse, binaryResponse] = await Promise.all([fetch('assets/replay-surfaces.json'), fetch('assets/replay-surfaces.bin')]);
    if (!metadataResponse.ok || !binaryResponse.ok) return null;
    const metadata = await metadataResponse.json(), buffer = await binaryResponse.arrayBuffer();
    if (metadata.schema !== 1 || metadata.coverage < .5 || metadata.uvBytes !== metadata.sourceTriangles * 24 || buffer.byteLength !== metadata.uvBytes + metadata.sourceTriangles * 2) return null;
    return { ...metadata, uv: new Float32Array(buffer, 0, metadata.sourceTriangles * 6), materialIds: new Uint16Array(buffer, metadata.uvBytes) };
  } catch (error) { console.warn('Craft paint data unavailable.', error); return null; }
}
function makePaintMaterials(data) {
  if (!data) { paintReady = true; return [new THREE.MeshStandardMaterial({ color: 0xcbd4d6, roughness: .48, metalness: .22, side: THREE.DoubleSide })]; }
  const manager = new THREE.LoadingManager(() => { paintReady = true; updateRenderStatus(); render(); });
  manager.onError = url => { paintErrors.push(url); updateRenderStatus('Some aircraft textures could not load.'); };
  const loader = new THREE.TextureLoader(manager);
  return data.materials.map(item => {
    const options = { color: item.color ? new THREE.Color(...item.color) : 0xffffff, roughness: item.roughness, metalness: item.metalness, side: THREE.DoubleSide };
    if (item.map) { options.map = loader.load(item.map, render); options.map.colorSpace = THREE.SRGBColorSpace; options.map.flipY = false; options.map.anisotropy = Math.min(8, renderer.capabilities.getMaxAnisotropy()); }
    if (item.surfaceMap) { const surface = loader.load(item.surfaceMap, render); surface.flipY = false; options.roughnessMap = surface; options.metalnessMap = surface; }
    return new THREE.MeshStandardMaterial(options);
  });
}
function loadPoseidonModel() {
  if (poseidonModelPromise) return poseidonModelPromise;
  modelState = 'loading detailed airframe…'; updateRenderStatus();
  poseidonModelPromise = Promise.all([
    new Promise((resolve, reject) => { new OBJLoader().load('assets/Poseidon_SSTO_Block_2.5_printable.obj', resolve, undefined, reject); }),
    fetch('assets/replay-moving-parts.json').then(response => { if (!response.ok) throw new Error('Moving-parts asset unavailable'); return response.json(); }).catch(error => { console.warn(error); return null; }),
    loadPaintData()
  ]).then(([model, parts, paint]) => {
    const meshes = []; model.traverse(part => { if (part.isMesh) meshes.push(part); });
    movingParts = parts?.schema === 1 && meshes.length === 1 && meshes[0].geometry.getAttribute('position').count / 3 === parts.sourceTriangles ? parts : null;
    model.rotation.set(Math.PI / 2, Math.PI, 0);
    model.scale.setScalar(.001); // printable OBJ millimetres -> metres
    model.updateMatrixWorld(true);
    // The OBJ already uses the craft root/cockpit as origin. Preserve it so
    // logged positions and the model's cockpit occupy the same point.
    const normalized = new THREE.Group();
    const excluded = new Set(movingParts?.excludedTriangles || []);
    paintData = paint?.sourceTriangles === meshes[0]?.geometry.getAttribute('position').count / 3 ? paint : null;
    paintMaterials = makePaintMaterials(paintData);
    model.traverse(part => {
      if (!part.isMesh) return;
      const geometry = new THREE.BufferGeometry();
      const source = part.geometry.getAttribute('position'), points = [], uvs = [];
      let groupStart = 0, groupMaterial = null;
      for (let triangle = 0; triangle < source.count / 3; triangle++) {
        if (excluded.has(triangle)) continue;
        const materialId = paintData ? paintData.materialIds[triangle] : 0;
        if (materialId !== groupMaterial) {
          if (groupMaterial !== null) geometry.addGroup(groupStart, points.length / 3 - groupStart, groupMaterial);
          groupStart = points.length / 3; groupMaterial = materialId;
        }
        for (let n = 0; n < 3; n++) {
          const i = triangle * 3 + n;
          points.push(source.getX(i), source.getY(i), source.getZ(i));
          uvs.push(paintData?.uv[i * 2] || 0, paintData?.uv[i * 2 + 1] || 0);
        }
      }
      if (groupMaterial !== null) geometry.addGroup(groupStart, points.length / 3 - groupStart, groupMaterial);
      geometry.setAttribute('position', new THREE.Float32BufferAttribute(points, 3));
      geometry.setAttribute('uv', new THREE.Float32BufferAttribute(uvs, 2));
      geometry.applyMatrix4(part.matrixWorld);
      const mesh = new THREE.Mesh(toCreasedNormals(geometry, Math.PI / 5), paintMaterials);
      geometry.dispose(); normalized.add(mesh);
    });
    poseidonModelTemplate = normalized;
    return normalized;
  })
    .catch(error => {
      console.warn('Block 2 OBJ unavailable; using procedural Poseidon fallback.', error);
      modelState = 'procedural airframe · detailed OBJ unavailable'; updateRenderStatus();
      return null;
    });
  return poseidonModelPromise;
}
function disposeCraftPart(part) {
  part.traverse(child => {
    child.geometry?.dispose();
    const materials = Array.isArray(child.material) ? child.material : [child.material];
    materials.filter(Boolean).forEach(item => item.dispose());
  });
}
function attachPoseidonModel(targetCraft) {
  loadPoseidonModel().then(template => {
    if (!template || targetCraft !== craft) return;
    [...targetCraft.children].filter(child => !child.userData.animated).forEach(child => { targetCraft.remove(child); disposeCraftPart(child); });
    // Clone resources too: unloading a replay must not dispose the cached template.
    const instance = template.clone(true);
    instance.traverse(part => { if (part.isMesh) { part.geometry = part.geometry.clone(); part.material = Array.isArray(part.material) ? part.material.map(material => material.clone()) : part.material.clone(); } });
    targetCraft.add(instance);
    if (movingParts) {
      if (actuatorRig) { targetCraft.remove(actuatorRig.root); disposeCraftPart(actuatorRig.root); }
      actuatorRig = createActuatorRig(movingParts, paintData, paintMaterials); targetCraft.add(actuatorRig.root);
    }
    captureCraftPoints(); modelReady = true; modelState = `Poseidon Block 2.5 · ${movingParts ? 'articulated' : 'static'} model${paintData ? ' · craft paint' : ''}`;
    calibrateRunwayTerrain(); makePlanet(); buildPath(); showTime(playbackTime,true);
    updateRenderStatus(); render();
  });
}
function makePoseidon() {
  vehicle = new THREE.Group();
  craft = new THREE.Group();
  vehicle.add(craft);
  enginePlumes = null;
  const plumeCraft = craft;
  engineMountsReady.then(mounts => {
    if (!mounts || craft !== plumeCraft) return;
    try { enginePlumes = createEnginePlumes(mounts); plumeCraft.add(enginePlumes.root); if (rows.length) showTime(playbackTime, true); }
    catch (error) { plumeError = error.message; }
  });
  const white = 0xd6d9d4, yellow = 0xc7b915, yellowDark = 0x6f6810, wingColor = 0x3b4245, dark = 0x101923, metal = 0x778087;
  const add = mesh => { craft.add(mesh); return mesh; };
  const addWing = (points, color, y = 0) => {
    const wing = makeWing(points, color);
    wing.position.y = y;
    return add(wing);
  };
  const body = add(new THREE.Mesh(new THREE.CylinderGeometry(.8, .42, 7.1, 14), material(white, { shininess: 30, specular: 0xaeb9bf })));
  body.rotation.x = Math.PI / 2;
  body.position.set(0, .02, -.35);
  const lowerHull = add(new THREE.Mesh(new THREE.CylinderGeometry(.58, .34, 5.9, 12), material(yellowDark, { shininess: 18 })));
  lowerHull.rotation.x = Math.PI / 2;
  lowerHull.position.set(0, -.22, -.38);
  const nose = add(new THREE.Mesh(new THREE.ConeGeometry(.43, 2.05, 14), material(yellow, { shininess: 45, specular: 0xffef8a })));
  nose.rotation.x = -Math.PI / 2;
  nose.position.set(0, .03, -4.72);
  const noseCap = add(new THREE.Mesh(new THREE.ConeGeometry(.17, .78, 12), material(metal, { shininess: 70 })));
  noseCap.rotation.x = -Math.PI / 2;
  noseCap.position.set(0, .03, -5.82);
  const cockpit = add(new THREE.Mesh(new THREE.SphereGeometry(.67, 16, 10), material(dark, { shininess: 100, specular: 0xb5ecff })));
  cockpit.scale.set(.78, .36, 1.55);
  cockpit.position.set(0, .4, -2.55);
  [-.42, .42].forEach(x => {
    const canopyFrame = add(new THREE.Mesh(new THREE.BoxGeometry(.055, .055, 1.75), material(yellow, { emissive: 0x332c00 })));
    canopyFrame.position.set(x, .56, -2.55);
    canopyFrame.rotation.x = -.15;
  });
  const dorsal = add(new THREE.Mesh(new THREE.BoxGeometry(.78, .14, 3.25), material(white, { shininess: 28 })));
  dorsal.position.set(0, .61, .15);
  addWing([[0, -1.75], [-5.65, 1.28], [-1.75, 3.35], [0, 2.68]], wingColor, -.01);
  addWing([[0, -1.75], [5.65, 1.28], [1.75, 3.35], [0, 2.68]], wingColor, -.01);
  addWing([[0, -1.8], [-5.7, 1.2], [-5.2, 1.52], [0, -1.48]], yellow, .12);
  addWing([[0, -1.8], [5.7, 1.2], [5.2, 1.52], [0, -1.48]], yellow, .12);
  addWing([[0, -.65], [-2.35, .35], [-1.48, 1.02], [0, .58]], yellowDark, .08);
  addWing([[0, -.65], [2.35, .35], [1.48, 1.02], [0, .58]], yellowDark, .08);
  addWing([[0, -3.92], [-1.65, -3.28], [-.38, -2.86], [0, -3.1]], yellow, .08);
  addWing([[0, -3.92], [1.65, -3.28], [.38, -2.86], [0, -3.1]], yellow, .08);
  const finShape = new THREE.Shape();
  finShape.moveTo(0, 0); finShape.lineTo(.12, 2.05); finShape.lineTo(1.06, .18); finShape.lineTo(.74, 0); finShape.closePath();
  [-1, 1].forEach(side => {
    const fin = add(new THREE.Mesh(new THREE.ShapeGeometry(finShape), material(yellow, { side: THREE.DoubleSide, shininess: 35 })));
    fin.position.set(side * .72, .35, 2.36);
    fin.scale.x = side;
    fin.rotation.y = side * .38;
    const finInset = add(new THREE.Mesh(new THREE.ShapeGeometry(finShape), material(wingColor, { side: THREE.DoubleSide })));
    finInset.position.set(side * .72, .39, 2.34);
    finInset.scale.set(side * .72, .72, .72);
    finInset.rotation.y = side * .38;
  });
  [-1.04, 1.04].forEach(x => {
    const nacelle = add(new THREE.Mesh(new THREE.CylinderGeometry(.5, .38, 2.6, 12), material(yellowDark, { shininess: 35, specular: 0xe3d347 })));
    nacelle.rotation.x = Math.PI / 2;
    nacelle.position.set(x, .24, 2.14);
    const intake = add(new THREE.Mesh(new THREE.CircleGeometry(.36, 12), material(dark, { side: THREE.DoubleSide, emissive: 0x020508 })));
    intake.rotation.y = Math.PI;
    intake.position.set(x, .24, .82);
    const intakeRing = add(new THREE.Mesh(new THREE.TorusGeometry(.39, .06, 6, 12), material(metal, { shininess: 65 })));
    intakeRing.position.set(x, .24, .81);
    const exhaust = add(new THREE.Mesh(new THREE.CircleGeometry(.34, 12), material(0xffd27a, { side: THREE.DoubleSide, emissive: 0xa54d0e })));
    exhaust.position.set(x, .24, 3.48);
  });
  [-.5, .5].forEach(x => {
    const rearEngine = add(new THREE.Mesh(new THREE.CylinderGeometry(.3, .25, 1.2, 10), material(metal, { shininess: 45 })));
    rearEngine.rotation.x = Math.PI / 2;
    rearEngine.position.set(x, -.14, 3.18);
    const glow = add(new THREE.Mesh(new THREE.CircleGeometry(.2, 10), material(0xffcb75, { side: THREE.DoubleSide, emissive: 0xd66212 })));
    glow.position.set(x, -.14, 3.82);
  });
  [-5.6, 5.6].forEach(x => {
    const tipLight = add(new THREE.Mesh(new THREE.SphereGeometry(.12, 8, 6), material(yellow, { emissive: 0x805f00 })));
    tipLight.position.set(x, .04, 1.34);
  });
  // The procedural shape is 12.4 units long; match the actual OBJ's metre scale.
  const fallbackScale = craftLength / 12.4;
  craft.children.forEach(part => { part.position.sub(new THREE.Vector3(0,.4,-2.55)).multiplyScalar(fallbackScale); part.scale.multiplyScalar(fallbackScale); });
  captureCraftPoints();
  actuatorRig = createActuatorRig(); craft.add(actuatorRig.root);
  scene.add(vehicle);
  locator = new THREE.Mesh(new THREE.OctahedronGeometry(1), new THREE.MeshBasicMaterial({ color: 0xffca5c }));
  scene.add(locator);
  const shadowCanvas = document.createElement('canvas'); shadowCanvas.width = shadowCanvas.height = 128;
  const shadowContext = shadowCanvas.getContext('2d');
  const gradient = shadowContext.createRadialGradient(64, 64, 4, 64, 64, 64);
  gradient.addColorStop(0, '#00000099'); gradient.addColorStop(1, '#00000000');
  shadowContext.fillStyle = gradient; shadowContext.fillRect(0, 0, 128, 128);
  contactShadow = new THREE.Mesh(new THREE.PlaneGeometry(1, 1), new THREE.MeshBasicMaterial({
    map: new THREE.CanvasTexture(shadowCanvas), transparent: true, depthWrite: false, polygonOffset: true, polygonOffsetFactor: -2
  }));
  scene.add(contactShadow);
  attachPoseidonModel(craft);
}
function captureCraftPoints() {
  craft.scale.setScalar(1); craft.rotation.set(0, 0, 0); craft.updateMatrixWorld(true);
  const inverse = craft.matrixWorld.clone().invert(), points = [];
  craft.traverse(part => {
    if (!part.isMesh) return;
    for (let parent = part; parent && parent !== craft; parent = parent.parent) { if (parent.userData.animated) return; }
    const matrix = inverse.clone().multiply(part.matrixWorld), vertex = new THREE.Vector3();
    const positions = part.geometry.getAttribute('position');
    for (let i = 0; i < positions.count; i++) { vertex.fromBufferAttribute(positions, i).applyMatrix4(matrix); points.push(vertex.x, vertex.y, vertex.z); }
  });
  craftPoints = new Float32Array(points);
  craft.scale.setScalar(terrainScale());
  if (rows.length) orientVehicle(rows[active], active);
}
function updateRenderStatus(note = '') {
  $('clouds-visible').disabled = !activeBody.cloudUrl;
  renderStatus.textContent = renderError || note || `${modelState} · ${renderer?.capabilities.isWebGL2 ? 'WebGL 2' : 'WebGL'} · ${cameraMode === 'global' ? 'enlarged locator' : 'physical scale'}${runway ? ' · cockpit datum → pavement' : ''}${activeBody.sourceLabel ? ' · '+activeBody.sourceLabel : ''}`;
  renderStatus.classList.toggle('error', Boolean(renderError || note));
}
function setupScene() {
  resizeObserver?.disconnect();
  if (scene) { [...scene.children].forEach(remove); renderer?.renderLists.dispose(); }
  sceneHost.innerHTML = ''; renderError = ''; playing = false;
  scene = new THREE.Scene();
  scene.background = new THREE.Color(0x091827);
  camera = new THREE.PerspectiveCamera(45, 1, .00002, 5000);
  // Safari limits the number of WebGL contexts in a page. Reuse the canvas and
  // context for every imported log; only scene geometry/materials are rebuilt.
  const firstContext = !renderer;
  if (firstContext) renderer = new THREE.WebGLRenderer({ antialias: true, powerPreference: 'high-performance', logarithmicDepthBuffer: true });
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  renderer.toneMapping = THREE.ACESFilmicToneMapping;
  renderer.toneMappingExposure = 1.25;
  sceneHost.appendChild(renderer.domElement);
  if (!environmentMap) {
    const sky = document.createElement('canvas'); sky.width = 512; sky.height = 256;
    const context = sky.getContext('2d'), gradient = context.createLinearGradient(0,0,0,256);
    gradient.addColorStop(0,'#658bab'); gradient.addColorStop(.42,'#bcd4df'); gradient.addColorStop(.5,'#e2e8e6'); gradient.addColorStop(.55,'#687164'); gradient.addColorStop(1,'#3d423e');
    context.fillStyle = gradient; context.fillRect(0,0,512,256);
    const texture = new THREE.CanvasTexture(sky); texture.colorSpace = THREE.SRGBColorSpace; texture.mapping = THREE.EquirectangularReflectionMapping;
    const pmrem = new THREE.PMREMGenerator(renderer); environmentTarget = pmrem.fromEquirectangular(texture); environmentMap = environmentTarget.texture; pmrem.dispose(); texture.dispose();
  }
  scene.environment = environmentMap;
  if (firstContext) {
  const contextOwner = renderer;
  renderer.domElement.addEventListener('webglcontextlost', event => {
    if (renderer !== contextOwner) return;
    event.preventDefault(); playing = false; playButton.textContent = 'Play';
    renderError = 'Graphics context lost. Waiting for the browser to restore it…'; updateRenderStatus();
  });
  renderer.domElement.addEventListener('webglcontextrestored', () => {
    if (renderer !== contextOwner) return;
    environmentTarget?.dispose(); environmentTarget = null; environmentMap = null; renderError = '';
    setupScene(); buildPath(); showTime(playbackTime,true); updateRenderStatus();
  });
  }
  scene.add(new THREE.AmbientLight(0xa8c5df, 1.15));
  const sun = new THREE.DirectionalLight(0xfff0d7, 2.8); sun.position.set(100, 150, 100); scene.add(sun);
  const fill = new THREE.DirectionalLight(0xb1d9ff, 1.4); fill.position.set(-100, 30, -100); scene.add(fill);
  makePoseidon(); calibrateRunwayTerrain(); makePlanet();
  const resize = () => { const box = sceneHost.getBoundingClientRect(); if (!box.width || !box.height) return; camera.aspect = box.width / box.height; camera.updateProjectionMatrix(); renderer.setSize(box.width, box.height); render(); };
  resizeObserver = new ResizeObserver(resize); resizeObserver.observe(sceneHost); resize();
  sceneHost.onpointerdown = event => { if (cameraMode !== 'chase') { drag = { x: event.clientX, y: event.clientY, yaw, pitch }; sceneHost.setPointerCapture(event.pointerId); } };
  sceneHost.onpointermove = event => { if (!drag) return; yaw = drag.yaw + (event.clientX - drag.x) * .009; pitch = Math.max(-1.2, Math.min(1.52, drag.pitch + (event.clientY - drag.y) * .009)); render(); };
  sceneHost.onpointerup = sceneHost.onpointercancel = () => { drag = null; };
  sceneHost.onwheel = event => { event.preventDefault(); const limits = cameraMode === 'global' ? [70, 560] : [craftLength * terrainScale() * 1.3, 20]; distance = THREE.MathUtils.clamp(distance * Math.exp(event.deltaY * .001), ...limits); render(); };
}
function updateCamera() {
  if (cloudObject) cloudObject.visible = $('clouds-visible').checked && cameraMode === 'global';
  const atmosphere = ['kerbin', 'eve', 'laythe', 'duna'].includes(activeBodyKey) && cameraMode !== 'global'
    ? 1 - THREE.MathUtils.smoothstep(num(displayedRow, 'altitude'), 10000, activeBodyKey === 'duna' ? 50000 : 70000) : 0;
  scene.background.copy(new THREE.Color(0x091321).lerp(new THREE.Color(0x567f9f), atmosphere));
  scene.fog = atmosphere > 0 ? new THREE.FogExp2(0x8fadb9, .15 * atmosphere) : null;
  if (cameraMode === 'global') {
    camera.up.set(0, 1, 0);
    camera.position.set(distance * Math.cos(pitch) * Math.cos(yaw), distance * Math.sin(pitch), distance * Math.cos(pitch) * Math.sin(yaw));
    camera.lookAt(0, 0, 0);
    updateVehicleVisualScale();
    return;
  }
  // Frame the airframe centre while keeping its cockpit on the recorded path.
  const point = vehicle ? vehicle.position.clone().add(new THREE.Vector3(0,1.08831543,8.97470531).applyQuaternion(vehicle.quaternion.clone().multiply(craft.quaternion)).multiplyScalar(terrainScale())) : new THREE.Vector3();
  if (cameraMode === 'chase') {
    const fallbackForward = rows.length ? flightDirection(active) : new THREE.Vector3(0, 0, 1);
    const forward = Number.isFinite(lastForward.x) && Number.isFinite(lastForward.y) && Number.isFinite(lastForward.z)
      ? lastForward
      : fallbackForward;
    const fallbackUp = point.lengthSq() > .0000001 ? point.clone().normalize() : new THREE.Vector3(0, 1, 0);
    const up = Number.isFinite(lastUp.x) && Number.isFinite(lastUp.y) && Number.isFinite(lastUp.z)
      ? lastUp
      : fallbackUp;
    const chaseDistance = Math.max(distance, craftLength * terrainScale() * 2);
    camera.up.copy(up);
    camera.position.copy(point).addScaledVector(forward, -chaseDistance * .82).addScaledVector(up, chaseDistance * .32);
    camera.lookAt(point);
    updateVehicleVisualScale();
    return;
  }
  // Orbit in the current airframe frame rather than world axes. This keeps the
  // controls continuous even when the craft is pitched or banked on Kerbin.
  const forward = lastForward.clone().normalize();
  const up = lastUp.clone().normalize();
  const right = new THREE.Vector3().crossVectors(forward, up).normalize();
  const horizontal = Math.cos(pitch) * distance;
  camera.position.copy(point)
    .addScaledVector(forward, -horizontal * Math.cos(yaw))
    .addScaledVector(right, horizontal * Math.sin(yaw))
    .addScaledVector(up, Math.sin(pitch) * distance);
  camera.up.copy(up);
  camera.lookAt(point);
  updateVehicleVisualScale();
}
function updateVehicleVisualScale() {
  if (!vehicle || !craft) return;
  craft.scale.setScalar(terrainScale());
  locator.position.copy(vehicle.position);
  locator.visible = cameraMode === 'global';
  locator.scale.setScalar(THREE.MathUtils.clamp(camera.position.distanceTo(vehicle.position) * .006, .08, .8));
  craft.visible = cameraMode !== 'global';
}
function updateVehiclePosition(row) {
  vehicle.position.copy(scaledPosition(row));
  if (!runway) { if (contactShadow) contactShadow.visible = false; return; }
  const local = runwayCoordinates(vehicle.position, runway);
  const nearPavement = Math.abs(local.along) <= runway.length / 2 && Math.abs(local.across) <= runway.width / 2;
  const rotation = vehicle.quaternion.clone().multiply(craft.quaternion);
  const support = Math.max(minimumSupport(craftPoints, rotation, runway.normal, terrainScale()),
    minimumSupport(actuatorRig?.supportPoints() || [], rotation, runway.normal, terrainScale()));
  if (contactShadow) {
    const height = runwayCoordinates(vehicle.position, runway).height - support;
    contactShadow.visible = nearPavement && height < 40 * terrainScale() && cameraMode !== 'global';
    contactShadow.quaternion.copy(runwayObject?.quaternion || new THREE.Quaternion());
    const shadowCenter = vehicle.position.clone().addScaledVector(lastForward,-8.97470531*terrainScale());
    contactShadow.position.copy(shadowCenter).addScaledVector(runway.normal, -runwayCoordinates(shadowCenter, runway).height + .02 * terrainScale());
    contactShadow.scale.set(16 * terrainScale(), craftLength * terrainScale(), 1);
    contactShadow.material.opacity = THREE.MathUtils.clamp(1 - height / (40 * terrainScale()), 0, 1);
  }
}
function remove(object) {
  if (!object) return;
  scene.remove(object);
  object.traverse(child => {
    child.geometry?.dispose();
    const materials = Array.isArray(child.material) ? child.material : [child.material];
    materials.filter(Boolean).forEach(item => item.dispose());
  });
}
function stepColor(step) {
  const colors = {
    launch: 0x73c8ff, rotate: 0x70d6b0, speed_build: 0x5ed4ff, high_altitude_climb: 0x6f8cff,
    reentry_low: 0xfa846b, reentry_mid: 0xffaa58, reentry_high: 0xff5a7c, TEAM: 0xdb77ff,
    landing: 0x77e5a6, end: 0x8b9bac, vacuum_plan: 0x6f8cff, vacuum_plane_plan: 0x8d95ff,
    vacuum_deorbit_plan: 0x8d95ff, vacuum_node_review: 0xffca5c, vacuum_node_coast: 0x9fcae1,
    vacuum_node_burn: 0xff9d5c, vacuum_coast: 0x75b8d9, vacuum_pdi: 0xeb75ca,
    vacuum_translate: 0x75e5b3, vacuum_pitch_over: 0xa6da79, vacuum_emergency_brake: 0xff5964
  };
  return colors[step] || 0x5ed4ff;
}
function buildTerrainPatch() {
  remove(terrainPatch); terrainPatch = null;
  if (!runway) return;
  const scale = terrainScale(), size = 36000 * scale;
  const geometry = new THREE.PlaneGeometry(size, size, 160, 160);
  const points = geometry.getAttribute('position'), uvs = geometry.getAttribute('uv'), colors = [], detailUvs = [];
  const orientation = new THREE.Matrix4().makeBasis(runway.side, runway.along, runway.normal);
  for (let i = 0; i < points.count; i++) {
    const x = points.getX(i), y = points.getY(i);
    detailUvs.push(x / scale / 14, y / scale / 14);
    const world = new THREE.Vector3(x, y, 0).applyMatrix4(orientation).add(runway.origin);
    const latitude = Math.asin(world.clone().normalize().y) * 180 / Math.PI;
    const longitude = longitudeFromDirection(world);
    const {u,v} = geographicUv(latitude,longitude); uvs.setXY(i,u,v);
    const surface = positionAt(latitude, longitude, terrainElevation(latitude, longitude));
    const height = runwayCoordinates(surface, runway).height;
    points.setZ(i, height);
    const shade = .94 + .035 * Math.sin(x * 8700) * Math.cos(y * 6100);
    const color = new THREE.Color(0xffffff).multiplyScalar(shade);
    colors.push(color.r, color.g, color.b);
  }
  geometry.setAttribute('color', new THREE.Float32BufferAttribute(colors, 3));
  geometry.setAttribute('uv1', new THREE.Float32BufferAttribute(detailUvs,2));
  geometry.setAttribute('groundUv', new THREE.Float32BufferAttribute(detailUvs,2));
  geometry.computeVertexNormals();
  const detail = detailTexture(activeBody.detailUrl || 'assets/kerbin-game/terrain_rock00-9-776.png');
  const groundNormal = detailTexture(activeBody.detailNormalUrl || 'assets/kerbin-game/Cliff_Layered_Rock_NRM-2-63-normal-rgb.png',true);
  const patchMaterial = new THREE.MeshStandardMaterial({ map: terrainAlbedoTexture, normalMap: groundNormal, normalScale: new THREE.Vector2(.28,.28), vertexColors: true, roughness: 1, side: THREE.DoubleSide });
  patchMaterial.onBeforeCompile = shader => {
    shader.uniforms.groundDetail = {value:detail};
    shader.vertexShader = 'attribute vec2 groundUv; varying vec2 vGroundUv;\n' + shader.vertexShader.replace('#include <uv_vertex>', '#include <uv_vertex>\nvGroundUv = groundUv;');
    shader.fragmentShader = 'uniform sampler2D groundDetail; varying vec2 vGroundUv;\n' + shader.fragmentShader.replace('#include <map_fragment>', '#include <map_fragment>\nfloat grain = texture2D(groundDetail,vGroundUv).r; float broadGrain = texture2D(groundDetail,vGroundUv * .073).r; diffuseColor.rgb *= .8 + .28 * grain + .12 * broadGrain;');
  };
  patchMaterial.customProgramCacheKey = () => 'pos-local-ground-v1';
  terrainPatch = new THREE.Mesh(geometry, patchMaterial);
  terrainPatch.position.copy(runway.origin);
  terrainPatch.quaternion.setFromRotationMatrix(orientation);
  scene.add(terrainPatch);
}
function runwayTexture() {
  const canvas = document.createElement('canvas'); canvas.width = 512; canvas.height = 4096;
  const ctx = canvas.getContext('2d');
  ctx.fillStyle = '#3d4449'; ctx.fillRect(0, 0, 512, 4096);
  // Deterministic fine asphalt grain; no flickering random texture on rebuild.
  let seed = 2718;
  for (let i = 0; i < 55000; i++) {
    seed = (seed * 1664525 + 1013904223) >>> 0; const x = (seed >>> 16) % 512;
    seed = (seed * 1664525 + 1013904223) >>> 0; const y = (seed >>> 12) % 4096;
    ctx.fillStyle = i % 2 ? '#ffffff08' : '#0000000b'; ctx.fillRect(x, y, 1, 1);
  }
  ctx.strokeStyle = '#20272b'; ctx.lineWidth = 2;
  for (let y = 0; y < 4096; y += 256) { ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(512, y); ctx.stroke(); }
  ctx.fillStyle = '#e7e8db';
  ctx.fillRect(18, 16, 5, 4064); ctx.fillRect(489, 16, 5, 4064);
  for (let y = 260; y < 3800; y += 180) ctx.fillRect(251, y, 10, 88);
  for (let end = 0; end < 2; end++) {
    ctx.save(); if (end) { ctx.translate(512, 4096); ctx.rotate(Math.PI); }
    ctx.fillRect(18, 40, 476, 9);
    for (let n = 0; n < 6; n++) {
      ctx.fillRect(64 + n * 23, 75, 13, 120); ctx.fillRect(320 + n * 23, 75, 13, 120);
    }
    ctx.font = 'bold 104px sans-serif'; ctx.textAlign = 'center';
    const heading = ((Math.round((runway.heading + (end ? 180 : 0)) / 10) % 36) + 36) % 36 || 36;
    ctx.save(); ctx.translate(256,320); ctx.scale(1,-1); ctx.fillText(String(heading).padStart(2, '0'),0,0); ctx.restore();
    ctx.fillRect(110, 520, 45, 155); ctx.fillRect(357, 520, 45, 155);
    // Rubber deposits in each touchdown zone.
    ctx.fillStyle = '#14191c38';
    for (let n = 0; n < 8; n++) ctx.fillRect(190 + n * 16, 380 + (n % 3) * 70, 6, 650);
    ctx.restore(); ctx.fillStyle = '#e7e8db';
  }
  const texture = new THREE.CanvasTexture(canvas); texture.colorSpace = THREE.SRGBColorSpace; texture.flipY = false;
  texture.anisotropy = Math.min(8, renderer.capabilities.getMaxAnisotropy());
  return texture;
}
function buildRunway() {
  if (!runway) return;
  runwayObject = new THREE.Group();
  runwayObject.position.copy(runway.origin);
  runwayObject.quaternion.setFromRotationMatrix(new THREE.Matrix4().makeBasis(runway.side, runway.along, runway.normal));
  const scale = terrainScale();
  const shoulder = new THREE.Mesh(new THREE.PlaneGeometry(runway.width + 12 * scale, runway.length + 20 * scale), new THREE.MeshStandardMaterial({ color: 0x797d74, roughness: 1 }));
  shoulder.position.z = -.08 * scale; runwayObject.add(shoulder);
  const surface = new THREE.Mesh(new THREE.PlaneGeometry(runway.width, runway.length), new THREE.MeshStandardMaterial({ map: runwayTexture(), roughness: .94, metalness: .02 }));
  runwayObject.add(surface);
  const lights = new THREE.InstancedMesh(new THREE.SphereGeometry(.2 * scale, 6, 4), new THREE.MeshBasicMaterial({ color: 0xfff2ce }), 84);
  const matrix = new THREE.Matrix4();
  for (let i = 0; i < 42; i++) for (let side = 0; side < 2; side++) {
    matrix.makeTranslation((side ? 1 : -1) * (runway.width / 2 + 1 * scale), -runway.length / 2 + i * runway.length / 41, .25 * scale);
    lights.setMatrixAt(i * 2 + side, matrix);
  }
  runwayObject.add(lights); scene.add(runwayObject);
}

function buildPath() {
  remove(pathObject); remove(runwayObject); remove(targetObject);
  if (!rows.length) return;
  const vertices = [], colors = [];
  // Path resampling needs only spatial fields, not hundreds of telemetry columns.
  const pathRows = rows.map(row => ({latitude: row.latitude, longitude: row.longitude, altitude: row.altitude, body: row.body}));
  for (let i = 1; i < rows.length; i++) {
    if (bodyKey(rows[i - 1].body) !== activeBodyKey || bodyKey(rows[i].body) !== activeBodyKey) continue;
    const color = new THREE.Color(stepColor(rows[i].step));
    const divisions = smooth ? 8 : 1;
    let a = scaledPosition(rows[i - 1]);
    for (let part = 1; part <= divisions; part++) {
      const b = scaledPosition(smooth ? interpolateRow(pathRows, clock, i - 1, part / divisions) : rows[i]);
      vertices.push(a.x, a.y, a.z, b.x, b.y, b.z); colors.push(color.r, color.g, color.b, color.r, color.g, color.b);
      a = b;
    }
  }
  const geometry = new THREE.BufferGeometry(); geometry.setAttribute('position', new THREE.Float32BufferAttribute(vertices, 3)); geometry.setAttribute('color', new THREE.Float32BufferAttribute(colors, 3));
  pathObject = new THREE.LineSegments(geometry, new THREE.LineBasicMaterial({ vertexColors: true, transparent: true, opacity: .8 })); pathObject.visible = $('path-visible').checked; scene.add(pathObject);
  buildRunway();
  const target = rows.find(row => bodyKey(row.body) === activeBodyKey && hasValue(row, 'target_latitude') && hasValue(row, 'target_longitude') && (
    row.program === 'vacuum_landing' || num(row, 'target_latitude') !== 0 || num(row, 'target_longitude') !== 0 || num(row, 'target_altitude') !== 0
  ));
  if (target) {
    targetObject = new THREE.Mesh(new THREE.SphereGeometry(.02, 12, 12), new THREE.MeshPhongMaterial({ color: 0x77e5a6, emissive: 0x143526 }));
    targetObject.position.copy(scaledPosition({ ...target, latitude: target.target_latitude, longitude: target.target_longitude, altitude: target.target_altitude })); scene.add(targetObject);
  }
}
function flightDirection(index) {
  const before = scaledPosition(rows[Math.max(0, index - 1)]);
  const after = scaledPosition(rows[Math.min(rows.length - 1, index + 1)]);
  const direction = after.sub(before);
  return direction.lengthSq() > .0000001 ? direction.normalize() : lastForward.clone();
}
function navigationForward(row) {
  const latitude = num(row, 'latitude') * Math.PI / 180;
  const longitude = num(row, 'longitude') * Math.PI / 180;
  const radial = positionAt(num(row, 'latitude'), num(row, 'longitude')).normalize();
  const north = new THREE.Vector3(-Math.sin(latitude) * Math.cos(longitude), Math.cos(latitude), -KERBIN_LONGITUDE_SIGN * Math.sin(latitude) * Math.sin(longitude));
  const east = new THREE.Vector3(-Math.sin(longitude), 0, KERBIN_LONGITUDE_SIGN * Math.cos(longitude));
  const heading = THREE.MathUtils.degToRad(num(row, 'heading'));
  const attitudePitch = THREE.MathUtils.degToRad(num(row, 'pitch'));
  return north.multiplyScalar(Math.cos(heading)).add(east.multiplyScalar(Math.sin(heading))).normalize()
    .multiplyScalar(Math.cos(attitudePitch)).add(radial.multiplyScalar(Math.sin(attitudePitch))).normalize();
}
function recordedFacing(row) {
  const hasFacing = ['facing_x', 'facing_y', 'facing_z'].every(key => row[key] !== '' && Number.isFinite(Number(row[key])));
  if (!hasFacing) return null;
  const facing = new THREE.Vector3(num(row, 'facing_x'), num(row, 'facing_y'), KERBIN_LONGITUDE_SIGN * num(row, 'facing_z'));
  return facing.lengthSq() > .0000001 ? facing.normalize() : null;
}
function calibrateFacingFrame() {
  const sine = [], cosine = [];
  rows.forEach(row => {
    if (row.heading === '' || row.pitch === '') return;
    const facing = recordedFacing(row), expected = navigationForward(row);
    if (!facing || facing.x * facing.x + facing.z * facing.z < .0001 || expected.x * expected.x + expected.z * expected.z < .0001) return;
    sine.push(facing.z * expected.x - facing.x * expected.z);
    cosine.push(facing.x * expected.x + facing.z * expected.z);
  });
  facingYawOffset = sine.length ? Math.atan2(sine.reduce((sum, value) => sum + value, 0), cosine.reduce((sum, value) => sum + value, 0)) : 0;
}
function vehicleAttitude(row, index) {
  const radial = scaledPosition(row).normalize();
  const hasRecordedAttitude = row.heading !== '' && row.pitch !== '' && Number.isFinite(Number(row.heading)) && Number.isFinite(Number(row.pitch));
  const facing = recordedFacing(row);
  const forward = hasRecordedAttitude ? navigationForward(row) : facing
    ? facing.applyAxisAngle(new THREE.Vector3(0, 1, 0), facingYawOffset).normalize()
    : flightDirection(index);
  const up = radial.sub(forward.clone().multiplyScalar(radial.dot(forward)));
  if (up.lengthSq() > .0000001) up.normalize(); else up.copy(lastUp);
  const right = new THREE.Vector3().crossVectors(forward, up).normalize();
  return { rotation: new THREE.Quaternion().setFromRotationMatrix(new THREE.Matrix4().makeBasis(right, up, forward.clone().negate())), forward, up };
}
function orientVehicle(row, index) {
  const {rotation,forward,up} = vehicleAttitude(row,index);
  vehicle.quaternion.copy(rotation);
  craft.rotation.z = -THREE.MathUtils.degToRad(num(row, 'roll'));
  lastForward.copy(forward); lastUp.copy(up);
}
function guidanceRow(label, value) {
  return `<tr><td>${label}</td><td>${value}</td></tr>`;
}
function updateVacuumGuidance(row) {
  const schemaHasPdi = hasValue(row, 'pdi_valid');
  const phase = row.vacuum_phase || '';
  const activeVacuumFlight = schemaHasPdi && (phase !== '' && phase !== 'inactive' || row.program === 'vacuum_landing');
  vacuumGuidance.classList.toggle('active', activeVacuumFlight);
  if (!activeVacuumFlight) return;
  const valid = bool(row.pdi_valid), converged = bool(row.pdi_converged);
  const saturated = bool(row.pdi_saturated), flipCommitted = bool(row.pdi_flip_committed);
  const statusClass = flipCommitted ? 'good' : valid && converged && !saturated ? 'good' : valid ? 'warning' : 'danger';
  const status = flipCommitted ? 'ENGINE CUTOFF LATCHED — pitch-over in progress' :
    valid && converged ? (saturated ? 'solution valid, thrust constrained' : 'solution valid and converged') : 'guidance invalid or not converged';
  vacuumState.innerHTML = `<strong>${escapeHtml(readable(phase || row.step || 'vacuum landing'))}</strong><br><span class="${statusClass}">${status}</span>`;
  const value = (key, suffix = '') => hasValue(row, key) ? `${escapeHtml(format(row[key]))}${suffix}` : '—';
  vacuumValues.innerHTML = [
    guidanceRow('Target range', value('vacuum_target_distance', ' m')),
    guidanceRow('Terrain clearance', value('vacuum_surface_clearance', ' m')),
    guidanceRow('Surface / horizontal speed', `${value('vacuum_surface_speed', ' m/s')} / ${value('pdi_horizontal_speed', ' m/s')}`),
    guidanceRow('Vertical speed target', value('vacuum_target_vertical_speed', ' m/s')),
    guidanceRow('PDI time-to-go / age', `${value('pdi_tgo', ' s')} / ${value('pdi_solution_age', ' s')}`),
    guidanceRow('Position / velocity error', `${value('pdi_position_error', ' m')} / ${value('pdi_velocity_error', ' m/s')}`),
    guidanceRow('Predicted clearance', value('pdi_predicted_clearance', ' m')),
    guidanceRow('Vertical thrust margin', value('pdi_vertical_margin', ' m/s²')),
    guidanceRow('Throttle / stopping distance', `${value('vacuum_throttle')} / ${value('vacuum_stopping_distance', ' m')}`),
    guidanceRow('Iterations / final mass', `${value('pdi_iterations')} / ${value('pdi_predicted_final_mass', ' t')}`),
    guidanceRow('Saturation / flip gate', `${saturated ? 'YES' : 'no'} / ${bool(row.pdi_flip_ready) ? 'ready' : flipCommitted ? 'committed' : 'waiting'}`)
  ].join('');
}
const escapeHtml = value => String(value ?? '').replace(/[&<>"']/g, character => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[character]));
function updatePanels(row, sample) {
  const reading = (key, unit = '', digits = 1) => hasValue(row, key) && Number.isFinite(Number(row[key])) ? `${Number(row[key]).toLocaleString(undefined, { maximumFractionDigits: digits })}<small>${unit}</small>` : '—';
  $('metric-speed').innerHTML = reading('airspeed', 'm/s');
  $('metric-altitude').innerHTML = reading('altitude', 'm MSL');
  $('metric-radar').innerHTML = reading('radar_altitude', 'm AGL');
  $('metric-vs').innerHTML = reading('vertical_speed', 'm/s');
  $('metric-heading').innerHTML = reading('heading', '°', 0);
  $('metric-throttle').innerHTML = hasValue(row, 'throttle_actual') ? `${Math.round(num(row, 'throttle_actual') * 100)}<small>%</small>` : '—';
  $('phase-label').textContent = readable(row.step || 'flight');
  $('phase-detail').textContent = [row.program, row.substep, row.vessel_status].filter(Boolean).join(' · ');
  $('attitude-info').textContent = `Pitch ${hasValue(row, 'pitch') ? Number(row.pitch).toFixed(1) + '°' : '—'} · bank ${hasValue(row, 'roll') ? Number(row.roll).toFixed(1) + '°' : '—'}`;
  $('control-info').textContent = `DAP ${row.dap_mode || '—'} · ${row.steering_mode || '—'}`;
  $('aero-info').textContent = `Mach ${hasValue(row,'mach') ? Number(row.mach).toFixed(2) : '—'} · AoA ${hasValue(row,'aoa_actual') ? Number(row.aoa_actual).toFixed(1)+'°' : '—'} · q ${hasValue(row,'dynamic_pressure') ? (Number(row.dynamic_pressure)*101.325).toFixed(2)+' kPa' : '—'}`;
  const near = runway ? runwayCoordinates(scaledPosition(row), runway) : null;
  $('runway-info').textContent = near ? `Centreline ${Math.abs(near.across / terrainScale()).toFixed(1)} m · remaining ${Math.max(0, (runway.length / 2 - near.along) / terrainScale()).toFixed(0)} m · pavement ${runway.altitude.toFixed(1)} m MSL · cockpit datum ${runway.cockpitAltitude.toFixed(1)} m` : 'No runway coordinates in this log.';
  const deployment = value => value === null ? 'unknown' : value > .995 ? 'extended' : value < .005 ? 'retracted' : `${Math.round(value * 100)}%`;
  $('gear-info').textContent = `Gear ${deployment(currentGear)} · airbrakes ${deployment(currentBrake)}`;
  const engines = engineState(row);
  const familyState = (active, power) => active === null ? 'unknown' : power > 0 ? `${Math.round(power * 100)}% plume` : active ? 'idle' : 'off';
  $('engine-info').textContent = `RAPIER ${engines.rapierMode === 'air' ? 'air-breathing' : engines.rapierMode === 'closed' ? 'closed-cycle' : 'mode unknown'} · ${familyState(engines.rapiers, engines.rapierPower)} | NERV · ${familyState(engines.nervs, engines.nervPower)}`;
  $('plume-info').textContent = plumeError || `${plumeStyle === 'off' ? 'Plumes hidden' : 'Waterfall-inspired exhaust'} · ${engines.estimatedThrottle ? 'commanded throttle estimate' : 'recorded throttle'}. Family switches are logged; individual flameouts and atmospheric expansion are approximated.`;
  $('rig-info').textContent = `${movingParts ? 'Original airbrake panels · reconstructed gear' : 'Craft-reference rig'}. Extension is estimated from commands; missing state is unknown.`;
  $('sample-info').textContent = sample.gap ? `${smooth ? 'Interpolated' : 'Recorded steps'} · ${sample.gap.toFixed(2)} s sample interval` : 'Final recorded sample';
  $('sample-info').classList.toggle('warning', sample.gap > 10);
  frameSummary.textContent = `Recorded sample ${active + 1} / ${rows.length} · UT ${format(rows[active].ut)}. Raw values below are not interpolated.`;
  updateVacuumGuidance(row);
  if (active !== lastRawIndex) {
    lastRawIndex = active;
    variables.innerHTML = Object.entries(rows[active]).map(([key, value]) => `<tr><td>${escapeHtml(readable(key))}</td><td>${escapeHtml(format(value))}</td><td class="graph"><button type="button" data-graph="${escapeHtml(key)}" title="Graph ${escapeHtml(key)}" aria-label="Graph ${escapeHtml(key)}" ${chartDock.has(key) ? '' : 'disabled'}>↗</button></td></tr>`).join('');
    filterVariables();
  }
  updateSituation(row);
  updateMomentCursor(); updateEventCursor();
  extras?.update(playbackTime, row);
}
function renderAnomalies() {
  $('anomalies').innerHTML = anomalies.length ? anomalies.map((a, i) => `<button type="button" class="moment ${a.level}" data-index="${i}"><time>${toClock(a.start)}</time><strong>${escapeHtml(a.label)}</strong><br>${escapeHtml(a.detail)}</button>`).join('') : '<span class="hint">Nothing flagged. These are review aids, not proof the flight was clean.</span>';
  $('anomaly-count').textContent = anomalies.length ? ` (${anomalies.length})` : '';
}
// ------------------------------------------------- readouts & lists -------
const eventClock = event => {
  const first = rows[0];
  if (clockKey === 'ut' && hasValue(event, 'ut')) return num(event, 'ut') - num(first, 'ut');
  return num(event, 'mission_time', NaN) - num(first, 'mission_time');
};
let clockKey = 'ut';
const levelIcon = { warning: '▲', caution: '●', good: '✓', info: '·' };
function updateSituation(row) {
  const near = runway ? runwayCoordinates(scaledPosition(row), runway) : null;
  const context = { bankSign: bankConvention,
    runwayRemaining: near && Math.abs(near.across / terrainScale()) < 200 ? Math.max(0, (runway.length / 2 - near.along) / terrainScale()) : null,
    runwayOffset: near ? Math.abs(near.across / terrainScale()) : null };
  const { headline, items } = assessSituation(rows, clock, active, row, context);
  const lastMoment = moments.filter(m => m.time <= playbackTime && playbackTime - m.time < 8 && m.kind !== 'extreme').at(-1);
  $('situation-headline').textContent = headline;
  $('situation').innerHTML = (lastMoment ? [{ level: lastMoment.level === 'info' ? 'info' : lastMoment.level, label: `${(playbackTime - lastMoment.time).toFixed(0)} s ago`, text: `${lastMoment.label}${lastMoment.detail ? ' — ' + lastMoment.detail : ''}` }] : []).concat(items)
    .map(item => `<li class="${item.level}"><span class="icon" aria-label="${item.level}">${levelIcon[item.level]}</span><span><strong>${escapeHtml(item.label)}</strong>${escapeHtml(item.text)}</span></li>`).join('');
}
const momentPasses = moment => momentFilter === 'all' || (momentFilter === 'alerts' ? /warning|caution/.test(moment.level) || moment.kind === 'go-around'
  : momentFilter === 'phases' ? /phase|liftoff|touchdown|stop/.test(moment.kind) : moment.kind === 'extreme');
function renderMoments() {
  shownMoments = moments.filter(momentPasses);
  const list = $('moments');
  list.innerHTML = shownMoments.length ? shownMoments.map((m, i) => `<button type="button" class="moment ${m.level}" data-index="${i}"><time>${toClock(m.time)}</time><strong>${escapeHtml(m.label)}</strong>${m.detail ? `<br>${escapeHtml(m.detail)}` : ''}</button>`).join('') : '<span class="hint">Nothing in this category.</span>';
  lastMomentCursor = -2; updateMomentCursor();
}
const eventPasses = item => eventFilter === 'all' || item.category === 'warning' || item.category === 'decision' || (eventFilter === 'mode' && item.category === 'mode');
function renderEvents() {
  shownEvents = eventLog.filter(eventPasses);
  const list = $('events');
  if (!events.length) { list.innerHTML = '<span class="hint">Optional events.csv adds decisions and contact markers.</span>'; lastEventCursor = -2; return; }
  const counts = eventLog.reduce((total, item) => total + (eventPasses(item) ? 0 : item.count), 0);
  list.innerHTML = (shownEvents.length ? shownEvents.map((item, i) => {
    const details = parseDetail(item.last.detail).slice(0, 8).map(part => part.key ? `<span class="kv"><span>${escapeHtml(humanize(part.key))}</span> ${escapeHtml(part.value)}</span>` : escapeHtml(part.value)).join(' ');
    const repeat = item.count > 1 ? ` <span class="count">×${item.count} over ${(item.end - item.time).toFixed(0)} s (latest shown)</span>` : '';
    return `<button type="button" class="event ${item.category}" data-index="${i}"><time>${toClock(item.time)}</time><strong>${escapeHtml(humanize(item.event.event))}</strong>${repeat}<br>${details}</button>`;
  }).join('') : '<span class="hint">No events in this category.</span>') + (counts ? `<p class="hint">${counts.toLocaleString()} routine trace/mode lines hidden.</p>` : '');
  lastEventCursor = -2; updateEventCursor();
}
function lastAtOrBefore(items, time) {
  let lo = 0, hi = items.length;
  while (lo < hi) { const mid = (lo + hi) >>> 1; if (items[mid].time <= time + 1e-6) lo = mid + 1; else hi = mid; }
  return lo - 1;
}
function moveCursor(container, selector, items, previous, current) {
  const nodes = container.querySelectorAll(selector);
  if (previous < -1) nodes.forEach((node, i) => { node.classList.toggle('past', i < current); node.classList.toggle('current', i === current); });
  else {
    const [a, b] = [Math.min(previous, current), Math.max(previous, current)];
    for (let i = Math.max(0, a); i <= Math.min(nodes.length - 1, b); i++) { nodes[i].classList.toggle('past', i < current); nodes[i].classList.toggle('current', i === current); }
  }
  const node = nodes[Math.max(0, current)];
  if (node && playing && !container.matches(':hover')) container.scrollTop = node.offsetTop - container.offsetTop - container.clientHeight / 3;
}
function updateMomentCursor() {
  const current = lastAtOrBefore(shownMoments, playbackTime);
  if (current !== lastMomentCursor) { moveCursor($('moments'), '.moment', shownMoments, lastMomentCursor, current); lastMomentCursor = current; }
}
function updateEventCursor() {
  const current = lastAtOrBefore(shownEvents, playbackTime);
  if (current !== lastEventCursor) { moveCursor(eventList, '.event', shownEvents, lastEventCursor, current); lastEventCursor = current; }
  const upcoming = shownEvents[current + 1];
  $('next-event').textContent = !events.length ? 'No events loaded' : upcoming ? `Next: ${humanize(upcoming.event.event)} in ${Math.max(0, upcoming.time - playbackTime).toFixed(1)} s` : 'No upcoming event';
}
// Phase strip above the timeline: coloured flight phases plus alert ticks.
const stripCanvas = $('flight-strip');
const PHASE_COLORS = ['#2b5f8a', '#1f6b5c', '#6d5a1c', '#4f4588', '#7a4a2a', '#2d6a35', '#6e3a58', '#3d5566'];
function drawStrip() {
  const box = stripCanvas.getBoundingClientRect(), ratio = Math.min(2, devicePixelRatio || 1);
  if (!box.width) return;
  if (stripCanvas.width !== Math.round(box.width * ratio)) { stripCanvas.width = Math.round(box.width * ratio); stripCanvas.height = Math.round(box.height * ratio); }
  const ctx = stripCanvas.getContext('2d'); ctx.setTransform(ratio, 0, 0, ratio, 0, 0); ctx.clearRect(0, 0, box.width, box.height);
  const total = clock.at(-1) || 1, x = t => t / total * box.width;
  const names = [...new Set(phases.map(phase => phase.label))];
  for (const phase of phases) {
    ctx.fillStyle = PHASE_COLORS[names.indexOf(phase.label) % PHASE_COLORS.length];
    ctx.fillRect(x(phase.start), 3, Math.max(1, x(phase.end) - x(phase.start) - 1), box.height - 6);
  }
  for (const moment of moments) {
    if (!['warning', 'caution'].includes(moment.level) && !['touchdown', 'liftoff'].includes(moment.kind)) continue;
    ctx.fillStyle = { warning: '#ff6b6b', caution: '#fbb315', good: '#3ddc5a', info: '#cfe3ea' }[moment.level];
    ctx.fillRect(Math.round(x(moment.time)) - 1, 0, 2, box.height);
  }
  for (const anomaly of anomalies) {
    ctx.fillStyle = anomaly.level === 'warning' ? '#ff6b6b' : '#fbb315';
    ctx.fillRect(x(anomaly.start), box.height - 3, Math.max(2, x(anomaly.end) - x(anomaly.start)), 3);
  }
  ctx.fillStyle = '#ffca5c'; ctx.fillRect(Math.round(x(playbackTime)) - 1, 0, 3, box.height);
}
function stripTitle(event) {
  if (!rows.length) return '';
  const box = stripCanvas.getBoundingClientRect(), time = (event.clientX - box.left) / box.width * clock.at(-1);
  const phase = phases.find(p => time >= p.start && time <= p.end);
  const near = moments.filter(m => Math.abs(m.time - time) < clock.at(-1) * .006).map(m => m.label);
  return `${toClock(time)} · ${humanize(phase?.label || '')}${near.length ? ' · ' + near.join(', ') : ''}`;
}
stripCanvas.onpointermove = event => { stripCanvas.title = stripTitle(event); };
stripCanvas.onclick = event => { if (!rows.length) return; const box = stripCanvas.getBoundingClientRect(); lastAnimation = 0; showTime((event.clientX - box.left) / box.width * clock.at(-1), true); };
new ResizeObserver(drawStrip).observe(stripCanvas);
function showTime(time, forcePanels = false) {
  if (!rows.length) return;
  playbackTime = THREE.MathUtils.clamp(Number(time) || 0, 0, clock.at(-1));
  const sample = sampleAt(rows, clock, playbackTime, smooth);
  active = sample.index; displayedRow = sample.row;
  currentGear = actuatorAt(gearTrack, playbackTime, smooth); currentBrake = actuatorAt(brakeTrack, playbackTime, smooth);
  timeline.value = playbackTime;
  if (selectReplayBody(displayedRow.body)) { calibrateRunwayTerrain(); makePlanet(); buildPath(); updateRenderStatus(); }
  timeLabel.textContent = `${toClock(playbackTime)} / ${toClock(clock.at(-1))}`;
  hud.textContent = `${activeBody.name} · MET ${toClock(displayedRow.mission_time)} · ${extras?.following ? 'LIVE' : playing ? playbackSpeed + '×' : 'Paused'}`;
  const now = performance.now();
  const panels = forcePanels || now - lastPanelUpdate > 100;
  if (panels) { updatePanels(displayedRow, sample); lastPanelUpdate = now; }
  chartDock.setTime(playbackTime, panels); drawStrip();
  render();
}
function render() {
  if (!renderer || renderError) return;
  if (displayedRow && vehicle) {
    vehicle.position.copy(scaledPosition(displayedRow)); orientVehicle(displayedRow, active);
    actuatorRig?.update(currentGear, currentBrake, playbackTime * num(displayedRow, 'surface_speed') / .28);
    enginePlumes?.update(displayedRow, playbackTime, plumeStyle);
    vehicle.updateMatrixWorld(true); updateVehiclePosition(displayedRow);
  }
  updateGhosts(); updateCamera(); renderer.render(scene, camera);
}
// ------------------------------------------------- compared flights -------
function disposeGhosts() {
  for (const ghost of ghosts) {
    if (ghost.group) { scene?.remove(ghost.group); ghost.material.dispose(); ghost.group = null; }
    if (ghost.path) { remove(ghost.path); ghost.path = null; }
  }
}
// A see-through copy of the airframe per compared flight, rebuilt when the
// detailed model arrives. Geometry is shared with the main aircraft.
function buildGhost(ghost) {
  if (ghost.group) { scene.remove(ghost.group); ghost.material.dispose(); }
  ghost.material = new THREE.MeshBasicMaterial({ color: ghost.color, transparent: true, opacity: .38, depthWrite: false, side: THREE.DoubleSide });
  const body = craft.clone(true);
  body.traverse(part => { if (part.isMesh) part.material = ghost.material; });
  body.children.filter(child => child.name === 'Poseidon engine plumes').forEach(child => body.remove(child));
  ghost.group = new THREE.Group(); ghost.group.add(body); ghost.body = body;
  ghost.marker = new THREE.Mesh(new THREE.OctahedronGeometry(1), new THREE.MeshBasicMaterial({ color: ghost.color }));
  ghost.group.add(ghost.marker);
  ghost.builtFrom = modelState; ghost.scene = scene;
  scene.add(ghost.group);
}
function ghostPath(ghost) {
  const points = [];
  const step = Math.max(1, Math.floor(ghost.rows.length / 4000));
  for (let i = 0; i < ghost.rows.length; i += step) if (bodyKey(ghost.rows[i].body) === activeBodyKey) points.push(scaledPosition(ghost.rows[i]));
  ghost.path = new THREE.Line(new THREE.BufferGeometry().setFromPoints(points), new THREE.LineBasicMaterial({ color: ghost.color, transparent: true, opacity: .55 }));
  ghost.pathBody = activeBodyKey; ghost.pathScene = scene; scene.add(ghost.path);
}
function updateGhosts() {
  if (!scene || !craft || !displayedRow) return;
  for (const ghost of ghosts) {
    if (!ghost.group || ghost.builtFrom !== modelState || ghost.scene !== scene) buildGhost(ghost);
    if (!ghost.path || ghost.pathBody !== activeBodyKey || ghost.pathScene !== scene) { if (ghost.path && ghost.pathScene === scene) remove(ghost.path); ghostPath(ghost); }
    ghost.path.visible = $('path-visible').checked;
    const time = ghost.map(playbackTime);
    const sample = Number.isFinite(time) ? sampleAt(ghost.rows, ghost.clock, time, smooth).row : null;
    ghost.group.visible = Boolean(sample) && bodyKey(sample.body) === activeBodyKey;
    if (!ghost.group.visible) continue;
    const forward = lastForward.clone(), up = lastUp.clone();
    ghost.group.position.copy(scaledPosition(sample));
    ghost.group.quaternion.copy(vehicleAttitude(sample, active).rotation);
    lastForward.copy(forward); lastUp.copy(up);
    ghost.body.rotation.z = -THREE.MathUtils.degToRad(num(sample, 'roll'));
    ghost.body.scale.setScalar(terrainScale()); ghost.body.visible = cameraMode !== 'global';
    ghost.marker.visible = cameraMode === 'global';
    ghost.marker.scale.setScalar(THREE.MathUtils.clamp(camera.position.distanceTo(ghost.group.position) * .005, .06, .7));
  }
}
function animate(timestamp) {
  requestAnimationFrame(animate);
  const elapsed = lastAnimation ? (timestamp - lastAnimation) / 1000 : 0;
  lastAnimation = timestamp;
  if (!rows.length || document.hidden) return;
  if (extras?.following) {
    // Trail the newest sample by about a second so motion stays smooth.
    const behind = clock.at(-1) - playbackTime;
    const next = behind > 4 ? clock.at(-1) - 1 : playbackTime + elapsed * Math.min(2, Math.max(0, behind - .2));
    if (next > playbackTime) showTime(next);
    return;
  }
  if (!playing) return;
  showTime(playbackTime + elapsed * playbackSpeed);
  if (playbackTime >= clock.at(-1)) { playing = false; playButton.textContent = 'Play'; showTime(playbackTime, true); }
}
function openReplay(flightRows, flightEvents = [], label = '') {
  const valid = flightRows.filter(row => ['latitude', 'longitude', 'altitude'].every(key => hasValue(row, key) && Number.isFinite(Number(row[key]))));
  if (!valid.length) throw new Error('No valid positions found. Choose a medium or high flight CSV.');
  const newClock = replayClock(valid);
  extras?.opened(); disposeGhosts(); ghosts = []; chartDock.setGhosts([]);
  playing = false; playButton.textContent = 'Play'; lastAnimation = 0; displayedRow = null;
  rows = valid; events = flightEvents.slice(); clock = newClock; active = 0; lastRawIndex = -1; playbackTime = 0;
  gearTrack = actuatorTrack(rows, clock, gearCommand, 2.5); brakeTrack = actuatorTrack(rows, clock, brakeCommand, 3.5);
  modelReady = false;
  selectReplayBody(rows[0].body || 'Kerbin');
  calibrateFacingFrame(); calibrateRunwayTerrain();
  cameraMode = 'chase'; cameraModeInput.value = cameraMode; distance = craftLength * terrainScale() * 3;
  setupScene(); buildPath();
  timeline.max = clock.at(-1); timeline.step = '.001'; timeline.disabled = false; playButton.disabled = false;
  clockKey = valid.every(row => Number.isFinite(Number(row.ut)) && row.ut !== '') ? 'ut' : 'mission_time';
  events = events.filter(event => Number.isFinite(eventClock(event))).sort((a, b) => eventClock(a) - eventClock(b));
  series = buildSeries(rows); phases = segments(rows, clock); bankConvention = bankSign(rows);
  moments = findMoments(rows, clock, events, eventClock);
  eventLog = condenseEvents(events, eventClock);
  anomalies = findAnomalies(rows, clock); renderAnomalies();
  chartDock.load(clock.slice(), series, { phases, moments, program: rows[0].program, key: rows[0].session });
  renderMoments(); renderEvents();
  const alerts = moments.filter(m => m.level === 'warning').length;
  summary.textContent = `${label || rows[0].session || 'Flight'} · ${rows.length.toLocaleString()} samples · ${events.length.toLocaleString()} events · ${series.size} graphable variables${alerts ? ` · ${alerts} alert${alerts > 1 ? 's' : ''}` : ''}`;
  updateRenderStatus(); showTime(0, true);
}
// ------------------------------------------------- live log ---------------
let analysedAt = 0, pathBuiltAt = 0;
function appendReplay(flightRows, flightEvents = []) {
  const first = num(rows[0], clockKey);
  for (const row of flightRows) {
    if (!['latitude', 'longitude', 'altitude'].every(key => hasValue(row, key) && Number.isFinite(Number(row[key])))) continue;
    const time = num(row, clockKey, NaN) - first;
    if (time >= clock.at(-1)) { rows.push(row); clock.push(time); }
  }
  events.push(...flightEvents.filter(event => Number.isFinite(eventClock(event))));
  timeline.max = clock.at(-1);
  gearTrack = actuatorTrack(rows, clock, gearCommand, 2.5); brakeTrack = actuatorTrack(rows, clock, brakeCommand, 3.5);
}
// The costly passes over the whole log run less often as it grows.
function refreshReplay(force = false) {
  const now = performance.now();
  if (!runway && now - pathBuiltAt > 4000) { calibrateRunwayTerrain(); if (runway) { makePlanet(); buildPath(); pathBuiltAt = now; } }
  if (force || now - pathBuiltAt > Math.max(2000, rows.length / 4)) { pathBuiltAt = now; buildPath(); }
  if (!force && now - analysedAt < Math.max(5000, rows.length)) return;
  analysedAt = now;
  phases = segments(rows, clock); bankConvention = bankSign(rows);
  moments = findMoments(rows, clock, events, eventClock); eventLog = condenseEvents(events, eventClock);
  anomalies = findAnomalies(rows, clock);
  if ($('graphs-visible').checked && !document.body.classList.contains('embed')) { series = buildSeries(rows); chartDock.extend(clock.slice(), series, { phases, moments }); }
  renderMoments(); renderEvents(); renderAnomalies(); lastRawIndex = -1;
  summary.textContent = `${rows[0].session || 'Flight'} · live · ${rows.length.toLocaleString()} samples · ${events.length.toLocaleString()} events`;
}
async function loadReplay() {
  await localTexturesReady;
  if (!flightFile.files[0]) { summary.textContent = 'Choose a flight CSV first, or try the runway demo.'; return; }
  try {
    openReplay(csv(await flightFile.files[0].text()), eventFile.files[0] ? csv(await eventFile.files[0].text()) : []);
  } catch (error) { summary.textContent = error.message; renderError = error.message; updateRenderStatus(); }
}
function demoReplay() {
  // Synthetic, deliberately sparse two-second samples. No historical flight logs
  // are loaded or archived by this UI smoke example.
  const demo = [];
  for (let seconds = 0; seconds <= 40; seconds += 2) {
    const air = seconds < 18, fraction = seconds / 40;
    const longitude = -74.73 + fraction*.13;
    const groundAltitude = (600000+72)/Math.cos((longitude-(-74.6025))*Math.PI/180)-600000;
    demo.push({ schema: 'demo', session: 'Synthetic runway approach', body: 'Kerbin', ut: 1000 + seconds, mission_time: seconds,
      latitude: -.0486, longitude, altitude: groundAltitude + (air ? (18 - seconds) ** 2 * .14 : 0),
      radar_altitude: 3.11464584 + (air ? (18 - seconds) ** 2 * .14 : 0), airspeed: 65 - fraction * 40, surface_speed: 65 - fraction * 40,
      vertical_speed: air ? -(18 - seconds) * .28 : 0, heading: 90, pitch: air ? 3 : 0, roll: 0,
      vessel_status: air ? 'FLYING' : 'LANDED', program: 'reentry', step: air ? 'landing' : 'rollout',
      terminal_gear: seconds >= 8, terminal_airbrake: seconds >= 14, wheel_brakes: !air, throttle_actual: 0, runway_start_latitude: -.0486, runway_start_longitude: -74.725,
      runway_end_latitude: -.0486, runway_end_longitude: -74.48, runway_heading: 90, runway_altitude: 72 });
  }
  openReplay(demo, [{ mission_time: 18, event: 'touchdown', detail: 'Synthetic contact marker; not flight evidence.' }], 'DEMO · sparse 2 s samples');
}
function engineDemoReplay() {
  const demo = [];
  for (let time = 0; time <= 40; time += 2) {
    const rapiers = time < 20, nervs = time >= 10 && time < 32;
    const throttle = time === 0 || time >= 32 ? 0 : time < 6 ? time / 6 : time < 26 ? 1 : (32 - time) / 6;
    demo.push({ schema:'engine-demo', body:'Kerbin', ut:2000+time, mission_time:time,
      latitude:0, longitude:-74.5 + time*.003, altitude:3000+time*1800, radar_altitude:3000+time*1800,
      heading:90, pitch:5, roll:0, vessel_status:'FLYING', program:'Engine comparison',
      step:time < 10 ? 'RAPIER air-breathing' : time < 20 ? 'RAPIER closed-cycle + NERV' : time < 32 ? 'NERV only' : 'Coast',
      rapier_mode:time < 10 ? 'AirBreathing' : 'ClosedCycle', rapiers_active:rapiers, nervs_active:nervs,
      throttle_actual:throttle, thrust:throttle*(rapiers ? 600 : nervs ? 120 : 0),
      surface_speed:500+time*35, airspeed:500+time*35, vertical_speed:1800, gear_actual:0, airbrake_actual:0 });
  }
  openReplay(demo, [
    {mission_time:10,event:'Closed-cycle + NERV',detail:'Synthetic engine comparison; not flight evidence.'},
    {mission_time:20,event:'NERV only',detail:'RAPIERs shut down.'},
    {mission_time:32,event:'Coast',detail:'All engines off.'}
  ], 'ENGINE DEMO · compare plume styles');
  showTime(6, true);
}
$('load').onclick = loadReplay;
$('demo').onclick = async () => { await localTexturesReady; try { demoReplay(); } catch (error) { renderError = error.message; updateRenderStatus(); } };
$('engine-demo').onclick = async () => { await localTexturesReady; try { engineDemoReplay(); } catch (error) { renderError = error.message; updateRenderStatus(); } };
$('plume-style').onchange = event => {
  plumeStyle = event.target.value;
  try { localStorage.setItem('pos-replay-plume-style', plumeStyle); } catch {}
  if (rows.length) showTime(playbackTime, true);
};
timeline.oninput = () => { extras?.detach(); lastAnimation = 0; showTime(timeline.value, true); };
playButton.onclick = () => {
  extras?.detach();
  if (playbackTime >= clock.at(-1)) showTime(0, true);
  playing = !playing; lastAnimation = 0; playButton.textContent = playing ? 'Pause' : 'Play'; showTime(playbackTime, true);
};
$('speed').onchange = event => { playbackSpeed = Number(event.target.value); lastAnimation = 0; };
$('smoothing').onchange = event => { smooth = event.target.checked; if (rows.length) { buildPath(); showTime(playbackTime, true); } };
$('clouds-visible').onchange = render;
$('path-visible').onchange = event => { if (pathObject) pathObject.visible = event.target.checked; };
function filterVariables() {
  const query = $('variable-filter').value.toLowerCase();
  for (const row of variables.rows) row.hidden = !row.textContent.toLowerCase().includes(query);
}
$('variable-filter').oninput = filterVariables;
variables.onclick = event => { const key = event.target.closest('[data-graph]')?.dataset.graph; if (key) { setGraphsVisible(true); chartDock.addVariable(key); } };
const seekList = (container, items) => container.onclick = event => {
  const index = event.target.closest('[data-index]')?.dataset.index; if (index == null) return;
  lastAnimation = 0; showTime(items()[Number(index)].time, true);
};
seekList($('moments'), () => shownMoments); seekList(eventList, () => shownEvents);
$('anomalies').onclick = event => { const index = event.target.closest('[data-index]')?.dataset.index; if (index == null) return; extras?.detach(); lastAnimation = 0; showTime(anomalies[Number(index)].start, true); };
const bindFilter = (id, apply) => $(id).onclick = event => {
  const button = event.target.closest('[data-filter]'); if (!button) return;
  for (const other of $(id).querySelectorAll('button')) other.setAttribute('aria-pressed', String(other === button));
  apply(button.dataset.filter);
};
bindFilter('moment-filter', value => { momentFilter = value; renderMoments(); });
bindFilter('event-filter', value => { eventFilter = value; renderEvents(); });
function setGraphsVisible(visible) {
  $('graphs-visible').checked = visible; document.body.classList.toggle('graphs-hidden', !visible);
  try { localStorage.setItem('pos-replay-graphs', visible ? '1' : '0'); } catch {}
  if (visible) requestAnimationFrame(() => chartDock.redraw());
}
$('graphs-visible').onchange = event => setGraphsVisible(event.target.checked);
try { if (localStorage.getItem('pos-replay-graphs') === '0') setGraphsVisible(false); const h = localStorage.getItem('pos-replay-dock-height'); if (h) document.body.style.setProperty('--dock-height', h); } catch {}
// Drag the splitter to trade 3D view height for graph height.
$('chart-splitter').onpointerdown = event => {
  const splitter = $('chart-splitter'), stage = $('stage').getBoundingClientRect();
  splitter.setPointerCapture(event.pointerId); splitter.classList.add('dragging');
  splitter.onpointermove = move => {
    const height = Math.max(120, Math.min(stage.height - 180, stage.bottom - move.clientY));
    document.body.style.setProperty('--dock-height', `${height}px`);
  };
  splitter.onpointerup = splitter.onpointercancel = () => {
    splitter.onpointermove = null; splitter.classList.remove('dragging'); chartDock.redraw();
    try { localStorage.setItem('pos-replay-dock-height', document.body.style.getPropertyValue('--dock-height')); } catch {}
  };
};
// Keyboard: space play/pause, ←/→ 1 s (shift 10 s), [ / ] previous/next key moment.
document.addEventListener('keydown', event => {
  if (!rows.length || event.metaKey || event.ctrlKey || event.altKey || event.target.closest('input, select, textarea, button, summary')) return;
  const step = event.shiftKey ? 10 : 1;
  if (event.key === ' ') { event.preventDefault(); playButton.click(); }
  else if (event.key === 'ArrowRight') { event.preventDefault(); showTime(playbackTime + step, true); }
  else if (event.key === 'ArrowLeft') { event.preventDefault(); showTime(playbackTime - step, true); }
  else if (event.key === ']' || event.key === '[') {
    const list = shownMoments.length ? shownMoments : moments;
    const target = event.key === ']' ? list.find(m => m.time > playbackTime + .05) : list.filter(m => m.time < playbackTime - .05).at(-1);
    if (target) showTime(target.time, true);
  }
});
document.addEventListener('visibilitychange', () => { lastAnimation = 0; });
cameraModeInput.onchange = () => {
  cameraMode = cameraModeInput.value;
  distance = cameraMode === 'global' ? 190 : craftLength * terrainScale() * (cameraMode === 'orbit' ? 2.2 : 3);
  if (cameraMode === 'global' && vehicle) { yaw = Math.atan2(vehicle.position.z,vehicle.position.x); pitch = Math.asin(vehicle.position.y/vehicle.position.length())+.15; } else pitch = .25;
  updateRenderStatus(); render();
};
if (location.protocol === 'file:') { renderError = 'Open over local HTTP: python3 tools/flight-replay/serve.py'; updateRenderStatus(); }
else updateRenderStatus('Ready · local aircraft and Kerbin maps · WebGL required');
requestAnimationFrame(animate);
extras = createExtras({
  ready: () => localTexturesReady, open: openReplay, append: appendReplay, refresh: refreshReplay,
  seek: time => { lastAnimation = 0; showTime(time, true); },
  pause: () => { playing = false; playButton.textContent = 'Play'; },
  chartDock,
  setGhosts: next => { disposeGhosts(); ghosts = next; chartDock.setGhosts(next); if (rows.length) showTime(playbackTime, true); },
  get rows() { return rows; }, get clock() { return clock; }, get time() { return playbackTime; },
  fail: message => { summary.textContent = message; },
});

export function getReplayDiagnostics() {
  const height = runway && vehicle ? runwayCoordinates(vehicle.position, runway).height : null;
  const rotation = vehicle?.quaternion.clone().multiply(craft?.quaternion || new THREE.Quaternion());
  const support = runway && craft ? Math.max(minimumSupport(craftPoints, rotation, runway.normal, terrainScale()), minimumSupport(actuatorRig?.supportPoints() || [], rotation, runway.normal, terrainScale())) : null;
  return { modelReady, modelState, paintCoverage: paintData?.coverage, renderError, active, playbackTime, duration: clock.at(-1), sampleCount: rows.length, playing, smooth, cameraMode,
    paintReady, paintErrors: paintErrors.slice(), aircraftScale: craft?.scale.x, groundClearanceMetres: height == null ? null : (height - support) / terrainScale(),
    runwayAltitude: runway?.altitude, cockpitRunwayAltitude: runway?.cockpitAltitude, runwayContactSamples: runway?.groundedSamples,
    recordedPosition: displayedRow ? scaledPosition(displayedRow).toArray() : null, positionOffsetMetres: displayedRow && vehicle ? vehicle.position.distanceTo(scaledPosition(displayedRow))/terrainScale() : null, body: activeBody.name, planetTexture: activeBody.colorUrl, renderer: renderer?.capabilities.isWebGL2 ? 'WebGL2' : 'WebGL',
    gearExtension: currentGear, airbrakeExtension: currentBrake, gearAssemblies: actuatorRig?.gearCount, airbrakePanels: actuatorRig?.airbrakeCount,
    enginePlumes: enginePlumes?.diagnostics(), plumeError,
    anomalies: anomalies.length, ghosts: ghosts.map(g => ({ label: g.label, visible: g.group?.visible ?? false })), live: extras?.following ?? false,
    position: vehicle?.position.toArray(), pathVertices: pathObject?.geometry.getAttribute('position').count };
}
