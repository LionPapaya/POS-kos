"""Frozen-state TEAM decision replay. No counterfactual dynamics/fuel claims.

Usage: python3 -m tools.pos_sim.terminal_energy_replay /path/to/flight_252 ...
Executes the real route update against logged vessel states and phases. Navigation
is spherical Kerbin geometry. The logger is a passive event collector only.
"""
import csv
import json
import math
from pathlib import Path
import re
import sys
from types import SimpleNamespace
from tools.pos_sim.kos_runtime import Runtime
from tools.pos_sim.kos_script_runtime import ScriptRuntime
from tools.pos_sim.math3d import Vec

ROOT = Path(__file__).resolve().parents[2]
LIB = ROOT/'Script/Libraries/Poseidon_SSTO'


def config(name):
    source = (LIB/'craft_Poseidon_SSTO.ks').read_text()
    start = source.index('Poseidon_SSTO:add("'+name+'",lex(')
    start = source.index('lex(',start)
    end = source.index(')).',start)+1
    return Runtime('function fixture_config_value { return '+source[start:end]+'. }').call('fixture_config_value')


def distance(a,b):
    lat1,lat2 = map(math.radians,(a['lat'],b['lat']))
    dl = math.radians(b['lng']-a['lng'])
    hav = math.sin((lat2-lat1)/2)**2+math.cos(lat1)*math.cos(lat2)*math.sin(dl/2)**2
    return 1200000*math.asin(math.sqrt(min(1,max(0,hav))))


def heading(a,b):
    lat1,lat2 = map(math.radians,(a['lat'],b['lat']))
    dl = math.radians(b['lng']-a['lng'])
    return math.degrees(math.atan2(math.sin(dl)*math.cos(lat2),math.cos(lat1)*math.sin(lat2)-math.sin(lat1)*math.cos(lat2)*math.cos(dl)))%360


def destination(a,bearing,length):
    lat,lon,bearing = map(math.radians,(a['lat'],a['lng'],bearing))
    arc = length/600000
    end_lat = math.asin(math.sin(lat)*math.cos(arc)+math.cos(lat)*math.sin(arc)*math.cos(bearing))
    end_lon = lon+math.atan2(math.sin(bearing)*math.sin(arc)*math.cos(lat),math.cos(arc)-math.sin(lat)*math.sin(end_lat))
    return {'lat':math.degrees(end_lat),'lng':math.degrees(end_lon)}


class EnergyReplay:
    maximum_loop_iterations = 1000
    def __init__(self):
        self.row = {}
        self.events = []
        self.fuel_dump_commands = []
        self.far_calls = 0
        self.far_samples = []
        self.kos = ScriptRuntime(ROOT,self)
        self.kos.load_source((LIB/'terminal_route.ks').read_text(),'terminal_route.ks')
        aero = (ROOT/'Script/Libraries/lib_aerostr.ks').read_text()
        a = aero.index('function calculate_glideslope_profile {')
        b = aero.index('function calculate_glideslope_alt {',a)
        self.kos.load_source(aero[a:b],'glideslope_profile')
        self.kos.globals['aves'] = {'TerminalRoute':config('TerminalRoute'),'glideslope':config('Glideslope'),'Landing':config('Landing')}

    def resolve_name(self,name):
        raise NameError(name)

    def builtins(self):
        return {'calcdistance_m':distance,'heading_between':heading,
            'get_geoposition_along_heading':destination,
            'normalized_heading_error':lambda a,b:(a-b+180)%360-180,
            'compass_for_prograde':lambda:float(self.row['runway_heading'])-float(self.row['terminal_runway_heading_error']),
            'heading_to_target':lambda target:heading(self.kos.globals.get_value('ship')['geoposition'],target),
            'pitch_for':lambda:float(self.row.get('pitch',0)),
            'roll_for':lambda:float(self.row['roll']), 'calc_aoa':lambda:float(self.row['aoa_actual']),
            'pidloop':lambda *args:{'minoutput':0,'maxoutput':0},
            'flight_log_event':lambda name,detail='':self.events.append((name,detail)),
            'flight_log_approach_brake':lambda *args:self.events.append(('approach_brake',args)),
            'flight_log_landing_speed':lambda *args:self.events.append(('landing_speed_assist',args)),
            'flight_log_landing_contact':lambda *args:None,
            'flight_log_landing_runway':lambda *args:None,
            'abort_set_fuel_dump':lambda enabled:self.fuel_dump_commands.append(bool(enabled))}

    def far_force(self, sample_altitude, sample_velocity):
        # Independent analytic force stub. KSP/FAR remains the authority for
        # the actual vessel; this exercises source timing and state handling.
        self.far_calls += 1
        self.far_samples.append((sample_altitude,sample_velocity))
        magnitude = .02*sample_velocity.mag**2*math.exp(-sample_altitude/7000)
        return Vec(-magnitude,-1.5*magnitude,-magnitude)

    def call(self,name,*args):
        return self.kos.globals.get_value(name)(*args)

    def set_row(self,row):
        self.row = row
        g = self.kos.globals
        g['ship'] = {'geoposition':{'lat':float(row['latitude']),'lng':float(row['longitude']),
                'terrainheight':float(row.get('terrain_height',0))},
            'altitude':float(row['altitude']),'airspeed':float(row['airspeed']),
            'status':row.get('status','FLYING'),
            'mass':float(row.get('mass',37)),
            'liquidfuel':float(row.get('liquidfuel',0)), 'oxidizer':float(row.get('oxidizer',0)),
            'verticalspeed':float(row['vertical_speed']),'thrust':float(row['thrust']),
            'velocity':{'surface':Vec(math.sqrt(max(0,float(row.get('surface_speed',row['airspeed']))**2-
                float(row['vertical_speed'])**2)),float(row['vertical_speed']),0)},
            'body':{'name':'Kerbin','mu':3.5316e12,'radius':600000,
                    'atm':{'exists':True,'height':70000}},
            'facing':{'forevector':Vec(0,0,1),'topvector':Vec(0,1,0)}}
        g['addons'] = {'available':lambda name:name.lower()=='far',
            'far':{'hassuffix':lambda name:name.lower()=='aeroforceat',
                   'aeroforceat':self.far_force}}
        g['time'] = {'seconds':float(row['ut'])}
        g['throttle'] = float(row['throttle_actual'])
        if 'step' in row:
            g['step'] = row['step']
        g['brakes'] = row['terminal_airbrake']=='True'
        g['gear'] = row['terminal_gear']=='True'
        g['runway_start'] = {'lat':float(row['runway_start_latitude']),'lng':float(row['runway_start_longitude'])}
        g['runway_end'] = ({'lat':float(row['runway_end_latitude']),
                            'lng':float(row['runway_end_longitude'])}
            if 'runway_end_latitude' in row else destination(g['runway_start'],float(row['runway_heading']),2500))
        g['runway_heading'] = float(row['runway_heading'])
        g['runway_altitude'] = float(row['runway_altitude'])

    def run(self,folder,output):
        rows = [r for r in csv.DictReader(open(folder/'flight.csv')) if r['step']=='TEAM']
        self.set_row(rows[0])
        route = self.call('terminal_route_init')
        data = []
        phase = None
        for row in rows:
            self.set_row(row)
            if phase != row['terminal_phase']:
                route['last_phase_change_time'] = float(row['ut'])
                route['closest_target_distance'] = 999999999
            phase = row['terminal_phase']
            route['phase'] = phase  # recorded geometry, not a simulated new trajectory
            self.call('terminal_route_update',route)
            assist = self.call('terminal_energy_throttle',route['energy_margin'],float(row['airspeed']),config_cache)
            debug = self.kos.globals.get_value('terminal_route_debug')
            data.append(dict(ut=float(row['ut']),phase=phase,new_phase=route['phase'],
                speed=float(row['airspeed']),old_margin=float(row['terminal_energy_margin']),
                new_margin=route['energy_margin'],brake_margin=route['brake_energy_margin'],
                old_brake=row['terminal_airbrake']=='True',new_brake=route['airbrake'],
                old_throttle=float(row['throttle_command']),new_throttle=assist['command'],
                clean_loss=route['clean_energy_loss'],required=debug['target_energy'],
                drag_work=debug['energy_drag_work'],turn_work=debug['energy_turn_work'],
                reserve=debug['energy_reserve'],margin_rate=route['margin_rate'],
                turn_extra_distance=debug['energy_turn_extra_distance'],
                turn_reserve=debug['energy_turn_reserve']))
        with open(output,'w') as f:
            writer=csv.DictWriter(f,fieldnames=data[0]);writer.writeheader();writer.writerows(data)
        old_power = [r for r in data if r['old_throttle']>.01]
        new_power = [r for r in data if r['new_throttle']>.01]
        return dict(flight=folder.name,samples=len(data),
            old_power_samples=len(old_power),new_power_samples=len(new_power),
            old_brake_samples=sum(r['old_brake'] for r in data),new_brake_samples=sum(r['new_brake'] for r in data),
            first_old_power=old_power[0] if old_power else None,
            first_new_power=new_power[0] if new_power else None,
            final_clean_loss=data[-1]['clean_loss'],
            limitation='Frozen logged states/phases; these counts are decisions, not a predicted fuel saving or flight outcome.')


config_cache = config('TerminalRoute')
if __name__ == '__main__':
    out = ROOT/'tools/pos_sim/results';out.mkdir(exist_ok=True)
    summaries = []
    for name in sys.argv[1:]:
        folder=Path(name)
        summaries.append(EnergyReplay().run(folder,out/(folder.name+'_energy_replay.csv')))
    (out/'terminal_energy_replay.json').write_text(json.dumps(summaries,indent=2))
    print(json.dumps(summaries,indent=2))
