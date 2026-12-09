"""Reduce historical takeoffs to evidence for the onboard empirical estimate.

No log text is executed. Reports belong in results/, not in source control.
Distances use Kerbin's independent 600 km radius and logged coordinates.
"""
import argparse
import csv
import json
import math
from pathlib import Path

# User's dedicated accelerate/stop measurements, confirmed at takeoff weight.
# Exact mass/configuration were not recorded; use the logged 69.5 t takeoff
# reference, with mass scaling explicitly labelled as extrapolation.
ABORT_RUNS = [
    (17.7, 19.1, 13), (604.6, 331.9, 78.3), (1254.1, 682.6, 113.6),
    (332.6, 193.2, 58), (1252.3, 688.9, 113.6), (1156.8, 634.2, 109.1),
    (799.1, 428.5, 90.1), (204.2, 131.5, 45.7), (468, 271.2, 69.3),
    (693.7, 354.2, 83.9), (799.9, 423.9, 90.6), (1031.1, 548.2, 103.9),
]


def distance(a, b):
    lat1, lat2 = map(math.radians, (float(a['latitude']), float(b['latitude'])))
    dl = math.radians(float(b['longitude']) - float(a['longitude']))
    h = math.sin((lat2-lat1)/2)**2 + math.cos(lat1)*math.cos(lat2)*math.sin(dl/2)**2
    return 1_200_000 * math.asin(min(1, math.sqrt(h)))


def reduce_logs(root):
    flights, excluded = [], []
    for path in sorted(Path(root).glob('flight_*/flight.csv')):
        with path.open() as handle:
            rows = list(csv.DictReader(handle))
        launch = [r for r in rows if r.get('program') == 'ascent' and r.get('step') == 'launch']
        rotate = [r for r in rows if r.get('program') == 'ascent' and r.get('step') == 'rotate']
        if not launch:
            excluded.append({'flight': path.parent.name, 'reason': 'no_launch_samples'})
            continue
        if not rotate or float(launch[0]['surface_speed']) > 1:
            excluded.append({'flight': path.parent.name, 'reason': 'incomplete_takeoff'})
            continue
        origin = launch[0]
        moving = next((r for r in launch if float(r['surface_speed']) > 1), origin)
        base = float(moving['altitude'])
        lift = next((r for r in rotate if r['vessel_status'] == 'FLYING'
                     and float(r['vertical_speed']) > .3), None)
        screen = next((r for r in rows if r.get('program') == 'ascent'
                       and float(r['ut']) > float(rotate[0]['ut'])
                       and float(r['altitude'])-base >= 35
                       and float(r['vertical_speed']) > 0), None)
        if lift is None:
            excluded.append({'flight': path.parent.name, 'reason': 'no_confirmed_liftoff'})
            continue
        mass = float(origin['mass'])
        ground = [r for r in launch+rotate if float(r['ut']) <= float(lift['ut'])
                  and float(r['surface_speed']) >= 30]
        flights.append({
            'flight': path.parent.name, 'mass_t': mass, 'altitude_m': base,
            'rotation_speed_mps': float(rotate[0]['surface_speed']),
            'rotation_pitch_deg': float(rotate[0]['aerostr_target_pitch']),
            'liftoff_speed_mps': float(lift['surface_speed']),
            'liftoff_distance_m': distance(origin, lift),
            'rotation_delay_s': float(lift['ut'])-float(rotate[0]['ut']),
            'screen_distance_m': distance(origin, screen) if screen else None,
            'climb_distance_m': distance(origin, screen)-distance(origin, lift) if screen else None,
            'roll_coefficient': max(distance(origin, r)/float(r['surface_speed'])**2
                                    / (mass/69.5) for r in ground),
            'liftoff_normalized_speed': float(lift['surface_speed'])/math.sqrt(mass/69.5),
        })
    return {'reference_mass_t': 69.5, 'screen_height_m': 35,
            'flights': flights, 'excluded': excluded,
            'abort_runs': ABORT_RUNS,
            'limitations': ['Narrow mass coverage; extrapolation is not validated.',
                            'Abort runs are at takeoff weight; exact mass/configuration were not recorded.',
                            'FLYING/vertical-speed confirmation is delayed by sampling.',
                            'No terrain, wheel, aerodynamic moment or engine-failure certification.']}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('logs', type=Path)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    report = reduce_logs(args.logs)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2)+'\n')
    flights = report['flights']
    for key in ('mass_t', 'altitude_m', 'roll_coefficient', 'liftoff_normalized_speed',
                'rotation_delay_s', 'climb_distance_m'):
        values = [f[key] for f in flights if f[key] is not None]
        print(key, min(values), max(values))
    print('confirmed liftoffs:', len(flights), 'complete climbs:', sum(f['screen_distance_m'] is not None for f in flights))


if __name__ == '__main__':
    main()
