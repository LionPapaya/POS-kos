"""Extract engine effect mounts from the supplied craft and installed KSP .mu files.

Authoring only: numpy and taniwha/io_object_mu's standalone mu.py are required.
Coordinates match the replay's cockpit origin, with +Z pointing aft.
"""
import argparse
import json
from pathlib import Path
import re
import sys
import numpy as np


def matrix(position, quaternion, scale=(1, 1, 1)):
    x, y, z, w = quaternion
    result = np.eye(4)
    result[:3, :3] = np.array([
        [1-2*(y*y+z*z), 2*(x*y-z*w), 2*(x*z+y*w)],
        [2*(x*y+z*w), 1-2*(x*x+z*z), 2*(y*z-x*w)],
        [2*(x*z-y*w), 2*(y*z+x*w), 1-2*(x*x+y*y)]]) @ np.diag(scale)
    result[:3, 3] = position
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--craft', required=True, type=Path)
    parser.add_argument('--mu-reader-dir', required=True, type=Path)
    parser.add_argument('--game-data', type=Path, default=Path.home()/'Library/Application Support/Steam/steamapps/common/Kerbal Space Program/GameData')
    args = parser.parse_args()
    sys.path.insert(0, str(args.mu_reader_dir))
    from mu import Mu
    engines = []
    conversion = np.array([[-1, 0, 0], [0, 0, 1], [0, -1, 0]])
    for block in re.split(r'\nPART\s*\n\{', args.craft.read_text())[1:]:
        def field(name):
            return re.search(r'^\s*'+name+r'\s*=\s*(.*)$', block, re.M)[1].strip()
        part = field('part')
        family = 'rapier' if part.startswith('RAPIER_') else 'nerv' if part.startswith('nuclearEngine_') else None
        if not family:
            continue
        px, py, pz = map(float, field('pos').split(','))
        qx, qy, qz, qw = map(float, field('rot').split(','))
        part_matrix = matrix([px, pz, py], [-qx, -qz, -qy, qw])
        relative = 'rapierEngine/rapier.mu' if family == 'rapier' else 'liquidEngineLV-N/model.mu'
        mu = Mu()
        mu.read(str(args.game_data/'Squad/Parts/Engine'/relative))
        nozzles = []
        def visit(obj, parent, first=False):
            t = obj.transform
            transform = parent @ matrix([0, 0, 0] if first else t.localPosition, [*t.localRotation[1:], t.localRotation[0]], t.localScale)
            if t.name == 'thrustTransform':
                # io_object_mu converts Unity +Z (exhaust) into Blender +Y.
                axis = transform[:3, 1]
                axis /= np.linalg.norm(axis)
                # Stock bottom-stack coordinates locate the bell exit. Effect
                # transforms sit inside it; place visible gas at the exit.
                exit_offset = .17004 if family == 'rapier' else .85405
                point = conversion @ (transform[:3, 3] + axis * exit_offset) + [0, -10, 0]
                nozzles.append({'position': point.round(7).tolist(), 'direction': (conversion @ axis).round(7).tolist(), 'radius': .155 if family == 'rapier' else .32})
            for child in obj.children:
                visit(child, transform)
        visit(mu.obj, part_matrix, True)
        engines.append({'part': part, 'family': family, 'nozzles': nozzles})
    assert sum(len(engine['nozzles']) for engine in engines) == 18
    output = Path(__file__).parent/'assets/replay-engine-mounts.json'
    output.write_text(json.dumps({'schema': 1, 'origin': 'cockpit', 'source': args.craft.name, 'engines': engines}, indent=2)+'\n')
    print(f'{len(engines)} engines, 18 nozzle mounts: {output}')


if __name__ == '__main__':
    main()
