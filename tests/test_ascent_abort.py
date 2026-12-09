"""Execute real ascent abort routing, RTLS entry, and its passive observer."""
from pathlib import Path
import unittest

from tools.pos_sim.kos_runtime import Runtime
from tools.pos_sim.kos_script_runtime import ScriptRuntime
from test_contingency import FixtureHost

ROOT = Path(__file__).resolve().parents[1]
CRAFT = (ROOT/'Script/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks').read_text()
MAIN = (ROOT/'Script/Poseidon_SSTO/Poseidon_SSTO_Orbit_Main.ks').read_text()
LOGGER = (ROOT/'Script/Libraries/Poseidon_SSTO/flight_log.ks').read_text()


def source_block(source, marker):
    start = source.index(marker)
    brace = source.index('{', start)
    depth, end = 1, brace+1
    while depth:
        depth += (source[end] == '{')-(source[end] == '}')
        end += 1
    return source[start:end]


class AscentAbortTest(unittest.TestCase):
    def setUp(self):
        self.kos = ScriptRuntime(ROOT, FixtureHost())
        self.events = []
        self.g = self.kos.globals
        self.rt = {'turn_bank':55, 'airborne_pitch_margin':3,
                   'low_alt_pitch_margin':5, 'minimum_turn_speed':200,
                   'gear_retract_distance':1000, 'turnback_climb_aoa':10,
                   'target_aoa_min':5, 'turnback_max_prograde_pitch':20,
                   'handoff_minimum_altitude':1000, 'reciprocal_heading_tolerance':5}
        for failures in (1,2,3):
            self.rt[f'{failures}RO'] = {'use_nervs':failures >= 2,
                'fuel_dump':failures >= 2, 'target_mass':70-failures*10}
        self.g.update({'aves':{'Abort':{'contingency_rapiers_out':4,'RTLS':self.rt}},
            'time':{'seconds':10}, 'nervs':False,
            'ship':{'mass':65,'altitude':500,'airspeed':300,'verticalspeed':5,
                'latitude':0,'geoposition':'craft','resources':[{'name':'Oxidizer','amount':100}],
                'liquidfuel':200, 'oxidizer':100,'control':{'mainthrottle':.1}},
            'dap':{'aoa':{},'aerostr':{}}, 'dapthrottle':.1,
            'ascent':{'runway_alignment_bank':45,'inclination_heading_fallback':90,
                'runway_alignment_target_aoa':5,'runway_alignment_speed_limit':300,
                'runway_alignment_throttle_ramp_start':200,
                'runway_alignment_completion_tolerance':5},
            'targetinclination':0, 'liftoff_altitude':80,'rotate_altitude':200,
            'inclination_command':{'valid':True,'heading':90,'mode':'direct',
                'northbound':True,'latitude_error':0},
            'runway_heading':90,'runway_altitude':70,'pos_log_level':1,
            'step':'ascent_alignment','flight_log_event':lambda *a:self.events.append(a),
            'update_team_dap_gui':lambda:None,'calculate_heading':lambda *a:90,
            'compass_for_prograde':lambda:90,'calcdistance_m':lambda *a:1500,
            'heading_to_target':lambda *a:270,'calc_aoa':lambda:5,
            'pitch_for_prograde':lambda:10,
            'normalized_heading_error':lambda a,b:(a-b+180)%360-180,
            'abort_refresh_state':lambda s:s})
        for name in ('rapierson','nervson','nervsoff','togglerapiermode','abort_set_fuel_dump'):
            self.g[name] = lambda *args:None
        self.g['active_runway']={'location':'KSC','runway_num':'09','start':'start',
                               'end':'end','heading':90,'altitude':70}
        from test_terrain_navigation import SOURCE, production_config
        self.kos.load_source(SOURCE,'terrain-navigation')
        self.g['ascent'] = production_config()['Ascent']
        self.g['departure_config'] = production_config()['Envelope']['Terrain']['Navigation']
        self.g['departure_route'] = {'valid':False,'index':0,'waypoints':[],'first_course':90}
        self.g['pitch_for'] = lambda: 10
        self.kos.load_source('\n'.join((source_block(CRAFT,'function ask_abort_modes'),
            source_block(CRAFT,'function create_abort_state'),
            source_block(LOGGER,'function flight_log_rtls_observe'))),'abort-functions')

    def failure(self,rapiers_out):
        scenario={'rapiers_out':rapiers_out,'nervs_out':0}
        return {'abort':True,'mode':self.g.get_value('ask_abort_modes')(scenario,'ascent_alignment'),
                'scenario':scenario,'engines':{}}

    def execute_alignment(self, failures=1):
        self.g['check_abort']=lambda phase:self.failure(failures)
        rtls = source_block(MAIN,'if step = "rtls"{')
        # The hosted parser implements RUNPATH but not legacy RUN syntax.
        # Normalize only the equivalent handoff call; all tested control code
        # remains the actual source, and no test reaches this handoff call.
        rtls = rtls.replace('RUN "0:/Poseidon_SSTO/Poseidon_SSTO_Reentry.ks"(lex(',
            'RUNPATH("0:/Poseidon_SSTO/Poseidon_SSTO_Reentry.ks",lex(')
        self.kos.load_source(source_block(MAIN,'if step = "ascent_alignment"{')+'\n'+
                             rtls,'alignment-to-rtls')

    def test_alignment_routes_rapier_failures_to_rtls_and_preserves_contingency(self):
        for failures in (1,2,3):
            self.assertEqual(self.failure(failures)['mode'],'rtls')
        self.assertEqual(self.failure(4)['mode'],'contingency_abort')
        route = self.g.get_value('ask_abort_modes')
        for phase, expected in (('launch','runway_abort'),('rotate','rtls'),
                                ('speed_build','atr'),('nerv_assist','ato')):
            self.assertEqual(route({'rapiers_out':1,'nervs_out':0},phase),expected)

    def test_idle_alignment_throttle_is_restored_and_nominal_completion_cannot_win(self):
        self.execute_alignment()
        self.assertEqual(self.g.get_value('step'),'rtls')
        self.assertEqual(self.g.get_value('dapthrottle'),1)
        state=self.g.get_value('abort_state')
        self.assertEqual(state['source_step'],'ascent_alignment')
        self.assertEqual(state['phase'],'turnback')
        self.assertEqual(self.g.get_value('dap')['aoa']['target_bank'],55)
        self.assertTrue(any(e[0]=='rtls_phase' and '|source_step=ascent_alignment' in e[1]
                            for e in self.events))

    def test_slow_alignment_enters_rtls_without_inheriting_nominal_bank_control(self):
        self.g['ship']['airspeed']=180
        self.execute_alignment(2)
        self.assertEqual(self.g.get_value('step'),'rtls')
        self.assertEqual(self.g.get_value('dap')['str_mode'],'aerostr')
        self.assertEqual(self.g.get_value('dapthrottle'),1)
        self.assertTrue(self.g.get_value('abort_state')['policy']['use_nervs'])

    def test_low_logs_transitions_and_medium_high_obey_cadence(self):
        self.execute_alignment()
        state=self.g.get_value('abort_state')
        observer=self.g.get_value('flight_log_rtls_observe')
        for level, advance, expected in ((1,1,0),(2,.02,1),(2,1,2),(3,.02,2)):
            with self.subTest(level=level,advance=advance):
                self.events.clear(); self.g['pos_log_level']=level
                self.g['time']['seconds']=10
                evidence={'phase':'','active':True,'next_sample':0}
                observer(state,evidence)
                self.g['time']['seconds']+=advance
                observer(state,evidence)
                self.assertEqual(sum(e[0]=='rtls_sample' for e in self.events),expected)
                self.assertEqual(sum(e[0]=='rtls_phase' for e in self.events),1)
        self.events.clear(); state['active']=False; state['phase']='complete'
        observer(state,evidence)
        self.assertEqual([e[0] for e in self.events],['rtls_phase'])

    def test_disabled_and_low_observer_do_not_read_vessel(self):
        self.g['ship']=None
        observer=self.g.get_value('flight_log_rtls_observe')
        self.g['pos_log_level']=0
        observer({}, {})
        self.assertFalse(self.events)
        self.g['pos_log_level']=1
        state={'phase':'turnback','active':True,'source_step':'ascent_alignment','submode':'1RO',
               'result':{'success':False,'reason':''}}
        observer(state,{'phase':'','active':True,'next_sample':0})
        self.assertEqual(self.events[0][0],'rtls_phase')


if __name__ == '__main__': unittest.main()
