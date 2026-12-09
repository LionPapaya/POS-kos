import * as THREE from './vendor/three.module.js';
import { isGrounded } from './replay-geometry.js';
const boolValue = value => /^(true|1)$/i.test(String(value)) ? 1 : /^(false|0)$/i.test(String(value)) ? 0 : null;
export function gearCommand(row) {
  for (const key of ['gear_actual', 'gear_deployed']) { const v = boolValue(row[key]); if (v !== null) return v; }
  if (isGrounded(row)) return 1;
  return boolValue(row.terminal_gear);
}
export function brakeCommand(row) {
  const actual = boolValue(row.airbrake_actual);
  if (actual !== null) return actual;
  // This craft assigns its four AIRBRAKES to the Brakes action group.
  const brakes = boolValue(row.wheel_brakes), terminal = boolValue(row.terminal_airbrake);
  return brakes === 1 || terminal === 1 ? 1 : brakes === 0 || terminal === 0 ? 0 : null;
}
export function actuatorTrack(rows, clock, command, duration) {
  const track = [];
  let prior = null;
  rows.forEach((row, index) => {
    const target = command(row);
    if (target === null || target === prior) return;
    const from = track.length ? actuatorAt(track, clock[index]) : target;
    track.push({ time: clock[index], from, target, duration }); prior = target;
  });
  return track;
}
export function actuatorAt(track, time, smooth = true) {
  let lo = 0, hi = track.length;
  while (lo < hi) { const mid = (lo + hi) >>> 1; if (track[mid].time <= time) lo = mid + 1; else hi = mid; }
  if (!lo) return null;
  const segment = track[lo - 1];
  const t = smooth ? THREE.MathUtils.clamp((time - segment.time) / segment.duration, 0, 1) : 1;
  return THREE.MathUtils.lerp(segment.from, segment.target, t);
}
// Attachment positions/rotations are from Poseidon SSTO Block 2.craft. The
// printable Block 2.5 OBJ has no part names or animation channels. These are
// approximate mechanical replacements, not extracted KSP animation geometry.
// Stock configs: GearMedium = LY-60 (r=.30, groundHeightOffset=2.38),
// GearSmall = LY-35 (r=.25, offset=1.72), AIRBRAKES = 70deg at 20deg/sec.
const gearParts = [
  { pos: [0,9.26535416,-4.61871481], radius:.30, leg:2.08, tandem:true, fold:1 },
  { pos: [-1.40001571,8.69999218,-14.1378183], radius:.25, leg:1.47, fold:-1 },
  { pos: [-1.40001571,8.69998741,-12.6252737], radius:.25, leg:1.47, fold:1 },
  { pos: [1.40001678,8.69998932,-14.1378279], radius:.25, leg:1.47, fold:-1 },
  { pos: [1.40001678,8.69998837,-12.6252642], radius:.25, leg:1.47, fold:1 }
];
const brakes = [
  { pos:[-1.93882775,10.6325436,-13.7953768], rot:[-.352291077,.613099277,.613099754,-.352291197] },
  { pos:[-1.90330887,9.30649662,-13.7617064], rot:[.613099575,-.352290869,-.352291107,.613099694] },
  { pos:[1.93882775,10.6325436,-13.7953863], rot:[.352290988,.613099396,.613099873,.352291048] },
  { pos:[1.90330958,9.30649471,-13.7617102], rot:[.613099635,.352290839,.352291077,.613099754] }
];
export function createActuatorRig(partsData = null, paintData = null, paintMaterials = []) {
  const root = new THREE.Group(); root.name = 'Craft-reference animation rig'; root.userData.animated = true;
  // Craft root is the cockpit reference used by the recorded trajectory.
  const centerLong = 0, centerHeight = 0;
  const position = source => new THREE.Vector3(-source[0], source[1] - 10 - centerHeight, -source[2] - centerLong);
  const metal = new THREE.MeshStandardMaterial({color:0xb3bfc5, metalness:.65, roughness:.33});
  const rubber = new THREE.MeshStandardMaterial({color:0x14191d, roughness:.95});
  const panelMaterial = new THREE.MeshStandardMaterial({color:0x9eabb1, metalness:.32, roughness:.48, side:THREE.DoubleSide});
  const gears = [], flaps = [];
  for (const part of gearParts) {
    const mount = new THREE.Group(); mount.position.copy(position(part.pos)); root.add(mount);
    const moving = new THREE.Group(); mount.add(moving);
    const leg = new THREE.Mesh(new THREE.CylinderGeometry(.065,.085,part.leg,10),metal);
    leg.position.y = -part.leg / 2; moving.add(leg);
    const piston = new THREE.Mesh(new THREE.CylinderGeometry(.04,.04,part.leg*.55,10),metal);
    piston.position.set(0,-part.leg*.45,.1); piston.rotation.x = -.12 * part.fold; moving.add(piston);
    const wheels = [];
    for (const x of [-.18,.18]) for (const z of part.tandem ? [-.33,.33] : [0]) {
      const wheel = new THREE.Mesh(new THREE.CylinderGeometry(part.radius,part.radius,.15,20),rubber);
      wheel.rotation.z = Math.PI/2; wheel.position.set(x,-part.leg,z); moving.add(wheel); wheels.push(wheel);
      const hub = new THREE.Mesh(new THREE.CylinderGeometry(part.radius*.48,part.radius*.48,.156,12),metal);
      hub.rotation.z = Math.PI/2; hub.position.copy(wheel.position); moving.add(hub);
    }
    gears.push({moving,fold:part.fold,wheels});
  }
  for (const part of brakes) {
    const mount = new THREE.Group(); mount.position.copy(position(part.pos));
    mount.quaternion.setFromAxisAngle(new THREE.Vector3(0,1,0),Math.PI).multiply(new THREE.Quaternion(...part.rot).normalize()); root.add(mount);
    const moving = new THREE.Group(); mount.add(moving);
    const shape = new THREE.Shape(); shape.moveTo(-.28,0); shape.lineTo(.28,0); shape.lineTo(.38,1.55); shape.lineTo(0,2.1); shape.lineTo(-.38,1.55); shape.closePath();
    let geometry, flapMaterial = panelMaterial;
    if (partsData?.flaps) {
      const sourcePosition = new THREE.Vector3(part.pos[0], -part.pos[2], part.pos[1] - 10);
      const leaf = partsData.flaps.slice().sort((a,b) => new THREE.Vector3(...a.sourceCentre).distanceToSquared(sourcePosition) - new THREE.Vector3(...b.sourceCentre).distanceToSquared(sourcePosition))[0];
      mount.updateMatrixWorld(true);
      geometry = new THREE.BufferGeometry();
      geometry.setAttribute('position',new THREE.Float32BufferAttribute(leaf.vertices,3));
      geometry.applyMatrix4(mount.matrixWorld.clone().invert()); geometry.computeVertexNormals();
      if (paintData && leaf.sourceVertices) {
        const uv = [];
        for (const i of leaf.sourceVertices) uv.push(paintData.uv[i*2],paintData.uv[i*2+1]);
        geometry.setAttribute('uv',new THREE.Float32BufferAttribute(uv,2));
        flapMaterial = paintMaterials[paintData.materialIds[Math.floor(leaf.sourceVertices[0]/3)]]?.clone() || panelMaterial;
      }
    } else {
      geometry = new THREE.ExtrudeGeometry(shape,{depth:.045,bevelEnabled:false});
      const rib = new THREE.Mesh(new THREE.BoxGeometry(.06,1.35,.08),metal); rib.position.set(0,.85,.08); moving.add(rib);
    }
    moving.add(new THREE.Mesh(geometry,flapMaterial));
    flaps.push(moving);
  }
  function update(gear, brake, wheelTravel = 0) {
    for (const part of gears) {
      part.moving.visible = gear !== null && gear > .005;
      part.moving.rotation.x = part.fold * (1-(gear ?? 0)) * Math.PI/2;
      for (const wheel of part.wheels) wheel.rotation.x = wheelTravel;
    }
    for (const flap of flaps) { flap.visible = true; flap.rotation.x = -(brake ?? 0) * THREE.MathUtils.degToRad(70); }
  }
  function supportPoints() {
    root.updateMatrixWorld(true);
    const inverse = root.parent.matrixWorld.clone().invert();
    const points = [], v = new THREE.Vector3();
    root.traverse(part => {
      if (!part.isMesh || !part.parent.visible || !part.parent.parent.visible) return;
      const matrix = inverse.clone().multiply(part.matrixWorld), positions = part.geometry.getAttribute('position');
      for (let i=0; i<positions.count; i++) { v.fromBufferAttribute(positions,i).applyMatrix4(matrix); points.push(v.x,v.y,v.z); }
    });
    return points;
  }
  return {root, update, supportPoints, gearCount:gears.length, airbrakeCount:flaps.length};
}
