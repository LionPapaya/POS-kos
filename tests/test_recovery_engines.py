"""Real KerboScript recovery health, masks, dispatch and coupled fuel policy."""
from pathlib import Path
import unittest

from tools.pos_sim.kos_script_runtime import ScriptRuntime
from tools.pos_sim.math3d import Vec, dot
from test_contingency import FixtureHost
from test_ascent_abort import source_block

ROOT = Path(__file__).resolve().parents[1]
CRAFT = (ROOT/'Script/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks').read_text()
CONTROL = (ROOT/'Script/Libraries/Poseidon_SSTO/control.ks').read_text()


class Engine(dict):
    def get_suffix(self,name):
        if name in ('activate','shutdown'):
            self[name]()
            return None
        if name=='possiblethrust': return self['possiblethrustat'](0)
        if name=='availablethrust': return self['possiblethrustat'](0) if self['ignition'] else 0
        return self[name]


class RecoveryEngineTest(unittest.TestCase):
    def setUp(self):
        self.host = FixtureHost()
        self.kos = ScriptRuntime(ROOT,self.host)
        self.g = self.kos.globals
        self.events=[]
        self.parts = [self.engine(i,'rapier',side) for i,side in enumerate((-4,-2,2,4),1)]
        self.parts += [self.engine(5,'nerv',-1),self.engine(6,'nerv',1)]
        self.ship={'position':Vec(0,0,0),'facing':{'starvector':Vec(1,0,0)},
            'partstitledpattern':lambda p:[e for e in self.parts if e['kind']==('nerv' if p=='LV-N' else 'rapier')],
            'liquidfuel':1000,'oxidizer':1200,'mass':40,'altitude':22000,'control':{'mainthrottle':1}}
        self.g.update({'ship':self.ship,'time':{'seconds':0},'rapiers':True,'nervs':True,
            'constant':{'g0':9.80665},'vdot':dot,
            'aves':{'Abort':{'contingency_rapiers_out':4}},'dap':{'envelope':{'min_throttle':1}},
            'dapthrottle':1,'flight_log_event':lambda *args:self.events.append(args)})
        self.kos.load_source(CRAFT,'craft-recovery-policy')
        self.kos.load_source('\n'.join(source_block(CONTROL,'function '+n) for n in
            ('engine_blocked_by_abort','rapierson','rapiersoff','nervson','nervsoff','togglerapiermode')),
            'engine-commands')
        self.call('recovery_register_engines')

    def engine(self,uid,kind,side):
        resources={'LiquidFuel':{'name':'LiquidFuel','ratio':.45 if kind=='rapier' else 1,
                                'density':.005,'amount':1000}}
        if kind=='rapier':
            resources['Oxidizer']={'name':'Oxidizer','ratio':.55,'density':.005,'amount':1200}
        e=Engine({'uid':uid,'kind':kind,'position':Vec(side,0,0),'ignition':True,'thrustlimit':100,
           'flameout':False,'thrust':60,'isp':305 if kind=='rapier' else 800,
           'vacuumisp':305 if kind=='rapier' else 800,'mode':'ClosedCycle','consumedresources':resources})
        e['possiblethrustat']=lambda p:180*e['thrustlimit']/100 if kind=='rapier' else 60*e['thrustlimit']/100
        e['activate']=lambda:e.__setitem__('ignition',True)
        e['shutdown']=lambda:e.__setitem__('ignition',False)
        e['togglemode']=lambda:e.__setitem__('mode','AirBreathing' if e['mode']=='ClosedCycle' else 'ClosedCycle')
        # These are refreshed in call to model documented limiter-aware suffixes.
        return e

    def call(self,name,*args):
        for e in self.parts:
            e['possiblethrust']=e['possiblethrustat'](0)
            e['availablethrust']=e['possiblethrust'] if e['ignition'] else 0
        return self.g.get_value(name)(*args)

    def state(self,mode='ato',phase='closed_cycle_climb'):
        engines=self.call('abort_engine_snapshot')
        info={'abort':True,'mode':mode,'scenario':{'rapiers_out':engines['rapier']['failed'],
            'nervs_out':engines['nerv']['failed']},'engines':engines}
        state=self.call('create_abort_state',info,phase,{})
        self.g['abort_state']=state
        return state

    def test_intentional_isolation_cutoff_and_missing_id_are_distinct(self):
        self.call('recovery_set_isolated','rapier',True)
        self.assertEqual(self.call('abort_engine_snapshot')['rapier']['failed'],0)
        self.call('rapierson')
        self.assertFalse(any(e['ignition'] for e in self.parts[:4]))
        self.parts.pop(0)
        snapshot=self.call('abort_engine_snapshot')
        self.assertEqual(snapshot['rapier']['installed'],4)
        self.assertEqual(snapshot['rapier']['failed'],1)
        self.assertIn('part_1',snapshot['rapier']['failed_ids'])
        self.call('recovery_set_isolated','rapier',False)
        self.call('rapierson')
        self.assertTrue(all(e['ignition'] for e in self.parts[:3]))

    def test_individual_masks_allow_one_survivor_without_false_ro(self):
        registry=self.g.get_value('recovery_engines')
        registry['part_1']['isolated']=True
        self.call('recovery_set_command',self.parts[0],False)
        self.parts[0]['shutdown']()
        self.call('rapierson')
        self.assertFalse(self.parts[0]['ignition'])
        self.assertTrue(self.parts[1]['ignition'])
        self.assertEqual(self.call('abort_engine_snapshot')['rapier']['failed'],0)

    def test_external_shutdown_is_immediate_sticky_and_rebuild_clears_history(self):
        self.parts[0]['ignition']=False
        self.assertEqual(self.call('abort_engine_snapshot')['rapier']['failed'],1)
        self.parts[0]['ignition']=True
        self.assertEqual(self.call('abort_engine_snapshot')['rapier']['failed'],1)
        self.assertEqual(len(self.events),1)
        self.assertEqual(self.events[0][0],'recovery_engine_failure')
        self.assertIn('id=part_1',self.events[0][1])
        self.call('recovery_register_engines')
        self.assertEqual(self.call('abort_engine_snapshot')['rapier']['failed'],0)

    def test_flameout_and_no_delivered_thrust_use_bounded_grace(self):
        self.parts[0]['flameout']=True
        self.parts[1]['thrust']=0
        self.g['time']['seconds']=1
        self.assertEqual(self.call('abort_engine_snapshot')['rapier']['failed'],0)
        self.g['time']['seconds']=2
        self.assertEqual(self.call('abort_engine_snapshot')['rapier']['failed'],0)
        self.g['time']['seconds']=3.9
        self.assertEqual(self.call('abort_engine_snapshot')['rapier']['failed'],0)
        self.g['time']['seconds']=4
        self.assertEqual(self.call('abort_engine_snapshot')['rapier']['failed'],2)

    def test_zero_throttle_never_latches_delivery_fault(self):
        self.ship['control']['mainthrottle']=0
        self.parts[0]['thrust']=0
        self.parts[0]['flameout']=True
        for t in (3,10,30):
            self.g['time']['seconds']=t
            self.assertEqual(self.call('abort_engine_snapshot')['rapier']['failed'],0)

    def test_layout_same_opposite_and_unknown(self):
        self.parts[0]['ignition']=False;self.parts[3]['ignition']=False
        self.call('abort_engine_snapshot')
        self.assertTrue(self.call('recovery_rapier_layout')['opposite_pair'])
        self.g.get_value('recovery_engines')['part_3']['side']=-1
        self.assertFalse(self.call('recovery_rapier_layout')['opposite_pair'])
        self.g.get_value('recovery_engines')['part_3']['side']=0
        self.assertTrue(self.call('recovery_rapier_layout')['unknown'])

    def test_lone_nerv_cap_retains_lower_limiter_and_does_not_cap_rapiers(self):
        self.parts[4]['ignition']=False
        self.parts[5]['thrustlimit']=12
        self.call('abort_engine_snapshot')
        self.call('nervson')
        self.assertEqual(self.parts[5]['thrustlimit'],12)
        self.assertFalse(self.parts[4]['ignition'])
        self.assertEqual(self.parts[0]['thrustlimit'],100)
        self.parts[5]['ignition']=False
        self.call('abort_engine_snapshot')
        self.call('nervson')
        self.assertFalse(self.parts[5]['ignition'])

    def test_shared_fuel_budget_is_limited_by_oxidizer_and_never_double_spends_lf(self):
        state=self.state()
        self.ship['oxidizer']=state['ox_reserve']+1
        self.parts[0]['consumedresources']['Oxidizer']['amount']=self.ship['oxidizer']
        power=self.call('recovery_power',state,True,True)
        self.assertGreater(power['thrust_kn'],0)
        self.assertAlmostEqual(power['burn_time']*power['ox_flow'],1)
        self.assertLess(power['burn_time']*power['lf_flow'],900)
        self.assertAlmostEqual(power['fuel_t'],power['burn_time']*power['mass_flow'])
        self.assertGreater(power['dv'],0)

    def test_managed_floor_and_setup_cannot_burn_coast_or_restore_engines(self):
        self.state()
        self.call('recovery_set_isolated','rapier',True)
        self.assertEqual(self.call('recovery_throttle',0,1),0)
        self.assertEqual(self.call('recovery_throttle',.4,1),.4)
        self.call('reset_sys')
        self.assertFalse(any(e['ignition'] for e in self.parts[:4]))
        self.assertEqual(self.g.get_value('dapthrottle'),0)
        self.ship['liquidfuel']=100
        self.assertEqual(self.call('recovery_throttle',1,1),0)

    def test_managed_terminal_and_terrain_escape_obey_protective_floor(self):
        self.state('aed')
        self.g['step']='TEAM'
        self.assertEqual(self.call('recovery_throttle',0,1),1)
        self.assertEqual(self.call('recovery_throttle',.4,.7),.7)
        self.g['step']='landing'
        self.assertEqual(self.call('recovery_throttle',0,1),1)
        self.g['step']='ato'
        self.g.get_value('dap')['envelope']['terrain_state']='pullup'
        self.assertEqual(self.call('recovery_throttle',0,1),1)
        self.ship['liquidfuel']=100
        self.assertEqual(self.call('recovery_throttle',0,1),0)

    def test_rejected_orbit_and_return_commitment_survive_new_failures(self):
        state=self.state('aed')
        state['orbit_abandoned']=True
        state['scenario']['rapiers_out']=2
        self.assertEqual(self.call('recovery_select_mode',state,'closed_cycle_climb'),'aed')
        state['scenario']['rapiers_out']=4
        self.assertEqual(self.call('recovery_select_mode',state,'closed_cycle_climb'),'edr')
        state['mode']='edr';state['scenario']['rapiers_out']=1
        self.assertEqual(self.call('recovery_select_mode',state,'closed_cycle_climb'),'edr')
        state['mode']='ato';state['orbit_abandoned']=False;state['nominal_cutoff']=True
        state['scenario']['nervs_out']=1
        self.assertEqual(self.call('recovery_select_mode',state,'circ'),'edr')

    def test_abort_keeps_closed_cycle_available_until_oxidizer_is_depleted(self):
        state=self.state()
        self.assertEqual(state['ox_reserve'],0)
        self.ship['oxidizer']=1
        self.call('recovery_apply_limits')
        self.assertTrue(all(e['ignition'] for e in self.parts[:4]))
        self.assertTrue(all(e['ignition'] for e in self.parts[4:]))
        self.assertEqual(self.call('abort_engine_snapshot')['rapier']['failed'],0)
        self.ship['oxidizer']=state['ox_reserve']
        self.call('recovery_apply_limits')
        self.assertFalse(any(e['ignition'] for e in self.parts[:4]))
        self.assertTrue(all(e['ignition'] for e in self.parts[4:]))
        self.assertEqual(self.call('abort_engine_snapshot')['rapier']['failed'],0)
        self.call('togglerapiermode','AIR')
        self.call('rapierson')
        self.assertTrue(all(e['ignition'] for e in self.parts[:4]))

    def test_no_priority_and_late_four_ro_is_only_candidate(self):
        route=lambda ro,no,p:self.call('ask_abort_modes',{'rapiers_out':ro,'nervs_out':no},p)
        self.assertEqual(route(1,0,'nerv_assist'),'ato')
        self.assertEqual(route(2,0,'nerv_assist'),'aed')
        self.assertEqual(route(3,1,'closed_cycle_climb'),'aed')
        self.assertEqual(route(4,0,'closed_cycle_climb'),'ato')
        self.assertEqual(route(4,1,'closed_cycle_climb'),'edr')
        self.g['recovery_nominal_cutoff']=True
        self.assertEqual(route(0,1,'coast'),'edr')
        state=self.state();state['nominal_cutoff']=True
        self.assertEqual(state['lf_reserve'],100)
        self.assertEqual(state['ox_reserve'],0)
        for e in self.parts[:4]:e['ignition']=False
        self.call('abort_refresh_state',state)
        self.assertEqual(state['mode'],'ato')
        self.assertEqual(state['scenario']['rapiers_out'],4)

class SimulatorLimiterTest(unittest.TestCase):
    def test_individual_limiter_capacity_matches_observed_and_physics_thrust(self):
        from tools.pos_sim.pos5_host import Pos5Host
        from tools.pos_sim.kos_script_runtime import ScriptRuntime
        host=Pos5Host(ROOT)
        host.runtime=ScriptRuntime(ROOT,host)
        host.runtime.globals['dapthrottle']=1
        host.nervs_on()
        full_force=host.vehicle.thrust_kn
        self.assertEqual(host.ship.availablethrust,full_force)
        host.nerv_engines[0].get_suffix('shutdown')
        host.nerv_engines[1].thrustlimit=20
        self.assertEqual(host.ship.availablethrust,full_force*.1)
        self.assertEqual(host.nerv_engines[0].possiblethrust,full_force*.5)
        host.physics_tick(.02)
        self.assertAlmostEqual(host.state.throttle,.1)
        host.nerv_engines[1].thrustlimit=150
        self.assertEqual(host.nerv_engines[1].thrustlimit,100)

if __name__=='__main__':unittest.main()
