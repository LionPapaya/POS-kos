"""Run inside Blender via MCP to isolate printable-model moving parts.

Writes only a companion JSON; preserves the original OBJ and all user objects.
The mesh has no part names, so select disconnected components conservatively
by the bounding volumes identified against the included craft's attachments.
"""
import bpy
import bmesh
import json
from pathlib import Path

ROOT = Path('/Users/leonlackas/Documents/GitHub/POS-kos/tools/flight-replay')
source = bpy.data.objects.get('POS_Replay_Reference')
if source is None:
    raise RuntimeError('Import the printable OBJ as POS_Replay_Reference first.')
bm = bmesh.new()
bm.from_mesh(source.data)
source_face = bm.faces.layers.int.new('source_triangle')
for index, face in enumerate(bm.faces):
    face[source_face] = index
bmesh.ops.remove_doubles(bm, verts=list(bm.verts), dist=.00002)
seen = set()
excluded, flaps = set(), []
for vertex in bm.verts:
    if vertex in seen:
        continue
    todo, group = [vertex], []
    seen.add(vertex)
    while todo:
        current = todo.pop()
        group.append(current)
        for edge in current.link_edges:
            other = edge.other_vert(current)
            if other not in seen:
                seen.add(other)
                todo.append(other)
    lo = [min(v.co[i] for v in group) for i in range(3)]
    hi = [max(v.co[i] for v in group) for i in range(3)]
    span = [hi[i] - lo[i] for i in range(3)]
    cx = (lo[0] + hi[0]) / 2
    faces = {face for v in group for face in v.link_faces}
    leaf = 1.6 < abs(cx) < 2.2 and span[0] < .7 and 2.0 < span[1] < 2.6 and .4 < span[2] < .9
    front_gear = lo[0] > -.46 and hi[0] < .46 and lo[1] > 3.17 and hi[1] < 5.81 and lo[2] > -1.11 and hi[2] < -.28
    main_gear = 1.1 < abs(cx) < 1.7 and span[0] < .6 and lo[1] > 11.74 and hi[1] < 15.02 and lo[2] > -1.63 and hi[2] < -1.04
    # Keep the folded gear housing; replace only internal mechanisms and wheels.
    movable_gear = front_gear and not (span[1] > 2.5) or main_gear and not (span[1] > 1.7 and span[0] > .5)
    if leaf or movable_gear:
        excluded.update(face[source_face] for face in faces)
    if leaf:
        points, source_vertices = [], []
        for face in sorted(faces, key=lambda f: f[source_face]):
            original=source.data.polygons[face[source_face]]
            for v in face.verts:
                corner=min(range(3),key=lambda i:(source.data.vertices[original.vertices[i]].co-v.co).length_squared)
                source_vertices.append(face[source_face]*3+corner)
                points.extend([round(-v.co.x, 7), round(v.co.z, 7), round(v.co.y, 7)])
        flaps.append({'sourceCentre': [(lo[i]+hi[i])/2 for i in range(3)], 'vertices': points, 'sourceVertices': source_vertices})
bm.free()
if len(flaps) != 4:
    raise RuntimeError(f'Expected 4 isolated airbrake leaves, found {len(flaps)}. No asset written.')
result = {'schema':1, 'origin':'cockpit', 'source':'Poseidon_SSTO_Block_2.5_printable.obj', 'sourceTriangles':len(source.data.polygons),
          'excludedTriangles':sorted(excluded), 'flaps':flaps,
          'notes':'Blender-isolated airbrake leaves and stowed gear mechanisms. Procedural gear travel uses Block 2 craft mounts and stock wheel dimensions; linkage motion is approximate.'}
(ROOT/'assets/replay-moving-parts.json').write_text(json.dumps(result, separators=(',',':'))+'\n')
print(json.dumps({'airbrakeLeaves':len(flaps),'excludedTriangles':len(excluded),'output':str(ROOT/'assets/replay-moving-parts.json')}))
