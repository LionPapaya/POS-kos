"""Orbit Main ATO/EDR source against independent vacuum vehicle physics.

The onboard finite predictor is not used to propagate the physical fixture.
The inherited vehicle uses velocity-Verlet central gravity and a slew-limited
attitude actuator. Logging is a passive observer. Atmospheric/FAR capture,
engine torque and runway landing require KSP validation.
"""
import csv
import json
import math
from pathlib import Path
from .contingency_scenarios import NervOrbitFixture
from .math3d import Vec
from .source_steps import SourceStep

ROOT=Path(__file__).resolve().parents[2]


def source_function(source,name):
    start=source.index('function '+name)
    brace=source.index('{',start);depth=1;end=brace+1
    while depth:
        depth+=(source[end]=='{')-(source[end]=='}');end+=1
    return source[start:end]


class RecoveryEngine(dict):
    def get_suffix(self,name):
        if name in ('activate','shutdown'):
            self['ignition']=name=='activate'
            return None
        if name=='togglemode':
            return lambda:self.__setitem__('mode','AirBreathing' if self['mode']=='ClosedCycle' else 'ClosedCycle')
        if name in ('possiblethrust','availablethrust'):
            capacity=self['installed_thrust']*self['thrustlimit']/100
            return capacity if name=='possiblethrust' or self['ignition'] else 0
        if name=='possiblethrustat':return lambda pressure:self['installed_thrust']*self['thrustlimit']/100
        return self[name]


class RecoveryOrbitFixture(NervOrbitFixture):
    def __init__(self,*,mode='ato',nerv_failure_at=None,**kwargs):
        self.inject_failure_at=nerv_failure_at
        self.failure_injected=False
        self.registry_ready=False
        super().__init__(**kwargs)
        self.nerv_parts=[]
        for i,old in enumerate(self.engines):
            self.nerv_parts.append(RecoveryEngine(dict(old,uid=i+5,installed_thrust=self.thrust/2,
                thrustlimit=100,position=Vec((-1 if i==0 else 1),0,0),thrust=0,
                possiblethrustat=lambda p:self.thrust/2,
                consumedresources={'LiquidFuel':{'name':'LiquidFuel','ratio':1,'density':.005,'amount':self.fuel}})))
        self.rapier_parts=[RecoveryEngine(dict(uid=i+1,installed_thrust=0,availablethrust=0,
            thrustlimit=100,position=Vec(side,0,0),ignition=False,flameout=False,thrust=0,
            isp=305,vacuumisp=305,mode='ClosedCycle',consumedresources={})) for i,side in enumerate((-4,-2,2,4))]
        self.engines=self.nerv_parts
        self.ship['partstitledpattern']=lambda pattern:self.nerv_parts if pattern=='LV-N' else self.rapier_parts if pattern=='R.A.P.I.E.R' else []
        g=self.runtime.globals
        self.runtime.load_source((ROOT/'Script/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks').read_text(),'craft-policy.ks')
        control=(ROOT/'Script/Libraries/Poseidon_SSTO/control.ks').read_text()
        self.runtime.load_source('\n'.join(source_function(control,n) for n in
            ('engine_blocked_by_abort','rapierson','rapiersoff','nervson','nervsoff','togglerapiermode')),'engine-actuators.ks')
        self.runtime.load_source((ROOT/'Script/Libraries/Poseidon_SSTO/recovery_orbit.ks').read_text(),'recovery-orbit.ks')
        main=(ROOT/'Script/Poseidon_SSTO/Poseidon_SSTO_Orbit_Main.ks').read_text()
        self.abort_tick=SourceStep(self.runtime,main,'MANAGED ABORT TICK',stop_before='ABORT HANDOFF')
        g['step']=mode
        g['rapiers']=True
        g['addons']={'tr':{'available':False,'hasimpact':False}}
        g['get_geoposition_along_heading']=lambda p,h,d:dict(lat=0,lng=p['lng']+d,terrainheight=0)
        g['calcdistance_m']=lambda a,b:abs(a['lng']-b['lng'])
        g['heading_between']=lambda a,b:90
        g['pitch_for']=self.flight_pitch
        g['cur_aeroaccel_ld']=lambda:{'load':Vec(0,0,0)}
        self.ship['position']=Vec(0,0,0)
        self.ship['facing']['starvector']=Vec(1,0,0)
        g.get_value('recovery_register_engines')()
        registry=g.get_value('recovery_engines')
        for i in range(1,5):
            registry[f'part_{i}']['failed']=True
            registry[f'part_{i}']['failure_reason']='injected_rapier_failure'
        snapshot=g.get_value('abort_engine_snapshot')()
        info={'abort':True,'mode':mode,'scenario':{'rapiers_out':4,'nervs_out':0},'engines':snapshot}
        self.state=g.get_value('create_abort_state')(info,'closed_cycle_climb',{})
        g['abort_state']=self.state
        self.registry_ready=True
        self.refresh_sensors()

    def refresh_sensors(self):
        super().refresh_sensors()
        self.ship['facing']['starvector']=Vec(1,0,0)
        self.ship['velocity']['surface']=self.v
        self.ship['body']['angularvel']=Vec(0,0,0)
        # Equatorial map coordinates are metres of central angle, independent
        # of the onboard return predictor. This fixture has no planetary spin.
        self.ship['geoposition']['lng']=math.atan2(self.r.y,self.r.x)*self.radius
        self.ship['control']['pilotmainthrottle']=0
        if self.registry_ready:
            for engine in self.nerv_parts:
                engine['availablethrust']=engine['installed_thrust']*engine['thrustlimit']/100 if engine['ignition'] and self.fuel>0 else 0
                engine['thrust']=engine['availablethrust']*self.ship['control']['mainthrottle']
                engine['consumedresources']['LiquidFuel']['amount']=self.fuel
            if self.inject_failure_at is not None and not self.failure_injected and self.runtime.globals.get_value('time')['seconds']>=self.inject_failure_at:
                self.nerv_parts[0]['ignition']=False
                self.failure_injected=True

    def run(self,*,trace_path=None,events_path=None,stop_at_transfer=False,maximum_seconds=900):
        g=self.runtime.globals
        while self.state['active'] and g.get_value('time')['seconds']<maximum_seconds:
            self.abort_tick.execute()
            if self.state['mode'] not in ('ato','edr') or self.state.get('handoff_ready') or (stop_at_transfer and self.state['mode']!='ato'):break
            self.runtime.scheduler.wait(0)
        result=dict(success=self.state['result'].get('success',False),
            reason=self.state['result'].get('reason') or self.state['phase'],mode=self.state['mode'],
            phase=self.state['phase'],apoapsis=self.ship['apoapsis'],periapsis=self.ship['periapsis'],
            fuel=self.fuel,lf_reserve=self.state['lf_reserve'],elapsed=g.get_value('time')['seconds'],
            phases=[x['detail'] for x in self.events if x['name']=='recovery_phase'],
            ipu=2000,physics_tick=.02,physics='independent_central_gravity_slew_limited_actuator',
            logger='passive_observer',model_gaps=['atmospheric_FAR','gimbal_torque','landing'])
        if trace_path:
            path=Path(trace_path);path.parent.mkdir(parents=True,exist_ok=True)
            with path.open('w',newline='') as out:
                writer=csv.DictWriter(out,fieldnames=list(self.trace[0]) if self.trace else ['ut'])
                writer.writeheader();writer.writerows(self.trace)
        if events_path:
            path=Path(events_path);path.parent.mkdir(parents=True,exist_ok=True)
            path.write_text(json.dumps({'result':result,'events':self.events},indent=2)+'\n')
        return result
