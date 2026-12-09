"""Execute actual preservation and observer functions with cached flight state."""
from copy import deepcopy
from pathlib import Path
import unittest

from tools.pos_sim.kos_script_runtime import ScriptRuntime
from test_contingency import FixtureHost
from test_navigation_math import source_function

ROOT = Path(__file__).resolve().parents[1]
REENTRY = (ROOT/'Script/Poseidon_SSTO/Poseidon_SSTO_Reentry.ks').read_text()
LOGGER = (ROOT/'Script/Libraries/Poseidon_SSTO/flight_log.ks').read_text()
GUI = (ROOT/'Script/Libraries/Poseidon_SSTO/gui.ks').read_text()


class RecoveryHandoffTest(unittest.TestCase):
    def setUp(self):
        self.runtime = ScriptRuntime(ROOT, FixtureHost())
        self.g = self.runtime.globals
        self.events = []
        self.g.update({'time': {'seconds': 10},
                       'flight_log_event': lambda *a: self.events.append(a)})
        self.runtime.load_source('\n'.join(source_function(REENTRY, name) for name in
            ('reentry_recovery_context', 'reentry_recovery_preserved',
             'reentry_recovery_fallback', 'reentry_ground_complete', 'reentry_apply_handoff', 'reentry_recovery_monitor')), 'handoff')

    def test_lexicon_remove_returns_presence_and_preserves_other_context_keys(self):
        self.g['cached'] = {'orbit_eligible': True, 'lf_reserve': 120}
        self.runtime.load_source('global removed is cached:remove("orbit_eligible"). '
                                 'global absent is cached:remove("not_present").', 'lexicon-remove')
        self.assertTrue(self.g.get_value('removed'))
        self.assertFalse(self.g.get_value('absent'))
        self.assertEqual(self.g.get_value('cached'), {'lf_reserve': 120})

    def test_context_is_same_object_and_ordinary_reentry_remains_supported(self):
        context = {'mission': 'abort', 'abort_mode': 'aed', 'preserve_propulsion': True,
                   'allow_go_around': True, 'initial_phase': 'TEAM',
                   'capture_interface': {'target_altitude': 4000, 'target_speed': 330}}
        context_fn = self.g.get_value('reentry_recovery_context')
        result = context_fn({'context': context})
        self.assertIs(result, context)
        self.assertTrue(self.g.get_value('reentry_recovery_preserved')(result))
        default = context_fn({'force': False})
        self.assertFalse(self.g.get_value('reentry_recovery_preserved')(default))
        self.assertTrue(default['allow_go_around'])

    def test_explicit_handoff_phase_bypasses_deorbit_and_retains_adaptive_interface(self):
        self.g['flight_log_set_entry_target'] = lambda *a: None
        handoff = self.g.get_value('reentry_apply_handoff')
        for phase in ('TEAM', 'reentry_low'):
            self.g['step'] = 'Deorbit'
            self.g['substep'] = 'findStep'
            interface = {'target_altitude': 3500, 'target_speed': 325}
            handoff({'initial_phase': phase, 'capture_interface': interface})
            self.assertEqual(self.g.get_value('step'), phase)
            self.assertEqual(self.g.get_value('substep'), '')
            self.assertIs(self.g.get_value('team_interface'), interface)
            # Normal initialization chooses Deorbit once; supplied phases are
            # installed after stale interfaces are cleared, before the loop.
            self.assertLess(REENTRY.index('if defined Team_interface { unset'),
                            REENTRY.index('reentry_apply_handoff(reentry_context)'))
            self.assertLess(REENTRY.index('reentry_apply_handoff(reentry_context)'),
                            REENTRY.index('until running = false'))

    def test_fallback_preserves_reserves_and_never_retries_rejected_orbit(self):
        state = {'active': True, 'managed': True, 'mode': 'aed', 'phase': 'TEAM',
                 'lf_reserve': 120, 'ox_reserve': 80, 'orbit_attempted': True,
                 'orbit_eligible': True, 'orbit_abandoned': False,
                 'target': {'selected': True}, 'handoff': {'started': True},
                 'engines': {'nerv': {'failed_ids': {'n1': True}}}}
        fallback = self.g.get_value('reentry_recovery_fallback')
        result = fallback(state, 'terminal_rapier_loss')
        self.assertIs(result, state)
        self.assertEqual((state['lf_reserve'], state['ox_reserve']), (120, 80))
        self.assertEqual(state['engines']['nerv']['failed_ids'], {'n1': True})
        self.assertTrue(state['suppress_orbit'])
        self.assertTrue(state['orbit_abandoned'])
        self.assertNotIn('orbit_eligible', state)
        self.assertEqual(state['phase'], 'initialize')
        fallback(state, 'another_tick')
        self.assertEqual(len(self.events), 1)

    def test_team_new_nerv_failure_keeps_mode_but_refreshes_limits_and_dump_inhibit(self):
        actions = []
        state = {'active': True, 'managed': True, 'mode': 'aed', 'phase': 'TEAM',
                 'scenario': {'rapiers_out': 2, 'nervs_out': 0}, 'lf_reserve': 20}
        def refresh(current):
            current['scenario']['nervs_out'] = 1
            return current
        self.g.update({'abort_refresh_state': refresh,
                       'recovery_apply_limits': lambda: actions.append('limits'),
                       'abort_set_fuel_dump': lambda enabled: actions.append(('dump', enabled)),
                       'aves': {'Abort': {'contingency_rapiers_out': 4}},
                       'ship': {'liquidfuel': 100}})
        result = self.g.get_value('reentry_recovery_monitor')(state, True, 'TEAM')
        self.assertIs(result, state)
        self.assertEqual(state['mode'], 'aed')
        self.assertEqual(state['scenario']['nervs_out'], 1)
        self.assertEqual(actions, [('dump', False), 'limits'])
        # Additional RAPIER loss hands off once; EDR/ATO cannot restart here.
        state['scenario']['rapiers_out'] = 4
        state['target'] = {'selected': True}
        state['handoff'] = {'started': True}
        state['ox_reserve'] = 10
        self.g.get_value('reentry_recovery_monitor')(state, True, 'TEAM')
        self.assertEqual(state['mode'], 'contingency_abort')
        self.assertTrue(state['suppress_orbit'])
        self.assertEqual(state['lf_reserve'], 20)
        self.assertEqual(state['ox_reserve'], 10)

    def test_completion_requires_contact_and_stopped_ground_motion(self):
        complete = self.g.get_value('reentry_ground_complete')
        self.assertFalse(complete('FLYING', 0))
        self.assertFalse(complete('LANDED', 10))
        self.assertFalse(complete('SPLASHED', 0))
        self.assertTrue(complete('LANDED', .5))

    def test_team_releases_reserved_fuel_without_discarding_surviving_rapiers(self):
        state={'mode':'aed','phase':'TEAM','scenario':{'rapiers_out':2},
               'lf_reserve':120,'ox_reserve':80,'engines':{'rapier':{'working':2}},
               'target':{'selected':True},'handoff':{'started':True}}
        self.g.update(abort_refresh_state=lambda s:s,recovery_apply_limits=lambda:None,
            abort_set_fuel_dump=lambda *a:None,aves={'Abort':{'contingency_rapiers_out':4}},
            ship={'liquidfuel':100,'oxidizer':50})
        monitor=self.g.get_value('reentry_recovery_monitor')
        monitor(state,True,'TEAM')
        self.assertEqual(state['mode'],'aed')
        self.assertEqual((state['lf_reserve'],state['ox_reserve']),(0,0))
        self.assertTrue(state['target']['selected'])
        monitor(state,True,'TEAM')
        self.assertEqual(len(self.events),1)
        self.assertEqual(self.events[0][0],'recovery_reserve_released')

    def test_real_setup_preserves_family_policy_and_closed_cycle_selection(self):
        self.runtime.load_source(source_function(GUI.replace('function setup_reentry_script{',
            'function setup_reentry_script {'), 'setup_reentry_script'), 'setup')
        resets = []
        self.g.update({'steeringmanager': {'rollcontrolanglerange': 0, 'resetpids': lambda: None},
                       'clearscreen': lambda: None, 'maxthrust': 250, 'nervs': False, 'rapiers': True, 'rapier_mode': 'closed',
                       'dap': {'setup': lambda: None}, 'reentry_mode': 'Auto',
                       'location': 'Test', 'runway_nr': '09',
                       'kerbinrunwayalt': {'Test_runway': 80},
                       'location_constants': {'kerbin': {'Test_runway_09_start': 'start',
                                                         'Test_runway_09_end': 'end'}},
                       'heading_between': lambda *a: 90, 'flight_log_set_runway': lambda *a: None,
                       'create_reentry_display': lambda *a: None,
                       'addons': {'tr': {'available': False}},
                       'reset_sys': lambda: resets.append(True)})
        self.g.get_value('setup_reentry_script')('Test', '09', True)
        self.assertFalse(self.g.get_value('nervs'))
        self.assertTrue(self.g.get_value('rapiers'))
        self.assertEqual(self.g.get_value('rapier_mode'), 'closed')
        self.assertEqual(resets, [True])
        self.g.get_value('setup_reentry_script')('Test', '09', False)
        self.assertTrue(self.g.get_value('nervs'))
        self.assertFalse(self.g.get_value('rapiers'))
        self.assertEqual(self.g.get_value('rapier_mode'), 'air')


class RecoveryLoggerTest(unittest.TestCase):
    def setUp(self):
        self.runtime = ScriptRuntime(ROOT, FixtureHost())
        self.g = self.runtime.globals
        self.events = []
        self.g.update({'time': {'seconds': 0}, 'pos_log_level': 2,
                       'flight_log_event': lambda *a: self.events.append(a)})
        self.runtime.load_source('\n'.join(source_function(LOGGER, name) for name in
            ('flight_log_recovery_fields', 'flight_log_recovery_sample', 'flight_log_tick')),
            'logger')
        self.state = {'active': True, 'managed': True, 'mode': 'edr', 'phase': 'align',
                      'source_step': 'coast_to_apoapsis', 'lf_reserve': 20, 'ox_reserve': 10,
                      'nominal_cutoff': True, 'alignment': 2,
                      'power': {'thrust_kn': 100, 'mass_flow': .025, 'dv': 400},
                      'engines': {'nerv': {'failed': 1, 'failed_ids': {'n1': True}}},
                      'result': {'success': False, 'reason': 'running'}}
        self.g.update({'abort_state': self.state,
                       'ship': {'body': {'name': 'Kerbin'}, 'liquidfuel': 50, 'oxidizer': 40,
                                'altitude': 80000, 'airspeed': 2000, 'verticalspeed': 0,
                                'apoapsis': 100000, 'periapsis': 65000,
                                'thrust': 100, 'control': {'mainthrottle': .8}},
                       'dapthrottle': .8,
                       'dap': {'dap_mode': 'auto', 'str_mode': 'vector',
                               'aoa': {'target_aoa': 5, 'target_bank': 0},
                               'envelope': {'state': 'normal', 'terrain_state': 'normal',
                                            'terrain_inhibit_reason': 'vacuum'}},
                       'recovery_engines': {'part_2': {'kind': 'nerv', 'failed': False,
                                                      'isolated': False, 'desired': True,
                                                      'original_limit': 100, 'limit': 20, 'side': 1}}})
        for key, value in {'body': 'Kerbin', 'step': 'edr', 'substep': '', 'dap_mode': 'auto',
                           'steering_mode': 'vector', 'envelope_state': 'normal',
                           'gpws_state': 'normal', 'gpws_reason': 'vacuum'}.items():
            self.g['pos_log_last_'+key] = value
        self.g['pos_log_next_sample_time'] = 0
        self.samples = []
        self.g['flight_log_write_sample'] = lambda *a: self.samples.append(a)

    def test_real_tick_keeps_none_low_medium_high_cadence(self):
        tick = self.g.get_value('flight_log_tick')
        for level, times, expected in ((0, [0, .1, 1], 0), (1, [0, .1, 1], 0),
                                       (2, [0, .1, .9, 1, 1.2, 2], 3),
                                       (3, [0, .02, .04, .06], 4)):
            with self.subTest(level=level):
                self.g['pos_log_level'] = level
                self.g['pos_log_next_sample_time'] = 0
                self.samples.clear()
                self.events.clear()
                for instant in times:
                    self.g['time']['seconds'] = instant
                    tick('orbit', 'edr', '')
                self.assertEqual(len(self.samples), expected)
                self.assertEqual(len([e for e in self.events if e[0] == 'recovery_sample']), expected)

    def test_cached_observer_is_passive_and_contains_survivor_limits(self):
        before = deepcopy(self.state)
        engines = deepcopy(self.g.get_value('recovery_engines'))
        self.g.get_value('flight_log_recovery_sample')(self.state)
        self.assertEqual(before, self.state)
        self.assertEqual(engines, self.g.get_value('recovery_engines'))
        detail = self.events[-1][1]
        for evidence in ('source_step=coast_to_apoapsis', 'lf_reserve=20',
                         'failed_nerv_n1=true', 'engine_part_2_limit=20', 'power_mass_flow=0.025'):
            self.assertIn(evidence, detail)
        self.g['pos_log_level'] = 1
        self.g.pop('ship')
        self.g.get_value('flight_log_recovery_sample')(self.state)
        self.assertEqual(len(self.events), 1)

    def test_logger_never_enters_trajectory_sources(self):
        self.assertNotIn('flight_log_recovery_',
                         (ROOT/'Script/Libraries/lib_aerosim.ks').read_text())
        helper = source_function(LOGGER, 'flight_log_recovery_sample')
        for forbidden in ('simulate_', 'terrainheight', 'ADDONS:', 'recovery_available_power('):
            self.assertNotIn(forbidden, helper)

    def test_powered_search_and_provisional_target_samples_are_passive(self):
        self.state.update(aed_powered=True,aed_candidate='Sandy-Island_04',
            aed_search_cycles=2,aed_turn_distance=150000,aed_turn_ready=True,
            aed_search={'index':4,'family':'drag','started':24,'complete':False,'reason':'running'},
            target={'selected':True,'location':'Sandy-Island','runway_num':'04','provisional':True})
        before=deepcopy(self.state)
        self.g.get_value('flight_log_recovery_sample')(self.state)
        self.assertEqual(before,self.state)
        for evidence in ('aed_powered=True','aed_candidate=Sandy-Island_04',
                         'aed_search_index=4','aed_search_family=drag','aed_turn_ready=True',
                         'target_provisional=True'):
            self.assertIn(evidence,self.events[-1][1])


if __name__ == '__main__':
    unittest.main()
