import * as THREE from './vendor/three.module.js';

export const isGrounded = row => /^(landed|prelaunch)$/i.test(String(row?.vessel_status || ''));

// Build a flat tangent plane at an explicit MSL altitude. A chord between
// surface endpoints lies below that altitude at its centre. The cockpit datum
// is lowered to the pavement separately by cockpitRunwaySurface.
export function runwayFrame(start, end, radius, altitude, metresToWorld, widthMetres = 70) {
  const normal = start.clone().add(end).normalize();
  const origin = normal.clone().multiplyScalar((radius + altitude) * metresToWorld);
  const along = end.clone().sub(start).normalize();
  const side = new THREE.Vector3().crossVectors(along, normal).normalize();
  along.crossVectors(normal, side).normalize();
  return { origin, normal, along, side, length: start.distanceTo(end), width: widthMetres * metresToWorld, altitude };
}

export function runwayCoordinates(point, frame) {
  const relative = point.clone().sub(frame.origin);
  return { along: relative.dot(frame.along), across: relative.dot(frame.side), height: relative.dot(frame.normal) };
}

// Return the exact lowest rendered vertex along the support plane normal.
// Rotating that normal into model space avoids transforming 200k OBJ vertices
// every frame. This includes bank and pitch, rather than assuming level wings.
export function minimumSupport(points, quaternion, normal, scale) {
  const localNormal = normal.clone().applyQuaternion(quaternion.clone().invert());
  let lowest = Infinity;
  for (let i = 0; i < points.length; i += 3) {
    lowest = Math.min(lowest, points[i] * localNormal.x + points[i + 1] * localNormal.y + points[i + 2] * localNormal.z);
  }
  return Number.isFinite(lowest) ? -lowest * scale : 0;
}

// The logged runway altitude is the cockpit's MSL datum, not the pavement.
// Lower the surface beneath that datum; never translate the replayed aircraft.
// Grounded samples refine the flat plane using their original logged positions.
export function cockpitRunwaySurface(reference, metresToWorld, clearanceMetres, groundSamples = []) {
  const offsets = groundSamples.map(sample =>
    runwayCoordinates(sample.point, reference).height - sample.clearanceMetres * metresToWorld
  ).filter(Number.isFinite).sort((a, b) => a - b);
  const offset = offsets.length ? (offsets[Math.floor((offsets.length-1)/2)] + offsets[Math.floor(offsets.length/2)]) / 2 : -clearanceMetres * metresToWorld;
  return { ...reference, origin: reference.origin.clone().addScaledVector(reference.normal, offset),
    altitude: reference.altitude + offset / metresToWorld, cockpitAltitude: reference.altitude,
    clearanceMetres, groundedSamples: offsets.length };
}
