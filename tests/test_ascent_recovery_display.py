"""Execute the real passive recovery GUI, geometry, selectors and observer."""
from copy import deepcopy
from pathlib import Path
import math
import unittest

from tools.pos_sim.gui_tester import GuiWorkbench
from tools.pos_sim.kos_runtime import Runtime
from test_ascent_abort import source_block

ROOT = Path(__file__).resolve().parents[1]
LIB = ROOT / 'Script/Libraries/Poseidon_SSTO'


class RecoveryDisplayMathTest(unittest.TestCase):
    def setUp(self):
        self.kos = Runtime('\n'.join(source_block((LIB/'ascent_recovery_gui.ks').read_text(), 'function '+name) for name in ('ascent_recovery_xy', 'ascent_recovery_map', 'ascent_recovery_candidate_order')))
        self.kos.globals['sin'] = lambda a: math.sin(math.radians(a))
        self.kos.globals['cos'] = lambda a: math.cos(math.radians(a))

    def call(self, name, *args):
        return self.kos.call(name, *args)

    def test_runway_frame_and_scale_use_actual_relative_geometry(self):
        origin = dict(along=0, cross=0, kind='runway')
        north = self.call('ascent_recovery_xy', 10000, 0, 90)
        east = self.call('ascent_recovery_xy', 20000, 90, 90)
        self.assertAlmostEqual(north['along'], 0)
        self.assertAlmostEqual(north['cross'], -10000)
        self.assertAlmostEqual(east['along'], 20000)
        mapped = self.call('ascent_recovery_map', [origin, dict(**north, kind='vehicle'), dict(**east, kind='handoff')])
        runway, aircraft, handoff = mapped['points']
        self.assertLess(aircraft['y'], runway['y'])
        self.assertGreater(handoff['x'], runway['x'])
        self.assertEqual(handoff['kind'], 'handoff')
        for point in mapped['points']:
            self.assertTrue(20 <= point['x'] <= 620)
            self.assertTrue(20 <= point['y'] <= 180)

    def test_candidate_display_sort_does_not_mutate_selection_order(self):
        rows = [dict(score=-1, distance_m=415000, eligible=False, location='far'),
                dict(score=134000, distance_m=35000, eligible=True, location='behind'),
                dict(score=49000, distance_m=42000, eligible=True, location='chosen')]
        before = deepcopy(rows)
        ordered = self.call('ascent_recovery_candidate_order', rows)
        self.assertEqual([r['location'] for r in ordered], ['chosen', 'behind', 'far'])
        self.assertEqual(rows, before)

    def test_catalog_ordering_cost_is_linear_at_standard_ipu(self):
        rows = [dict(score=100000-i*1000, distance_m=100000-i*1000, eligible=True) for i in range(53)]
        ordered, profile = self.kos.call_timed('ascent_recovery_candidate_order', rows, ipu=2000, tick_seconds=.02)
        self.assertEqual(len(ordered), 53)
        self.assertEqual(ordered[0]['score'], 48000)
        self.assertLess(profile.total_opcodes, 12000)


class RecoveryDisplayIntegrationTest(unittest.TestCase):
    def build(self, mode, phase='initialize'):
        self.w = GuiWorkbench()
        self.w.select('ascent', {'recovery_mode': mode, 'phase': phase})
        self.assertEqual(self.w.error, '')
        self.g = self.w.runtime.globals
        return self.g.get_value('ascent_display_data')

    def call(self, name, *args):
        return self.g.get_value(name)(*args)

    def render(self, sample):
        self.call('update_assent_gui', sample)

    def test_every_abort_phase_uses_recovery_widgets_not_nominal_ascent_targets(self):
        phases = {
            'runway_abort': ('initialize', 'complete'),
            'rtls': ('initialize', 'takeoff_escape', 'turnback', 'handoff', 'complete'),
            'atr': ('initialize', 'runway_selected', 'handoff', 'complete'),
            'ato': ('initialize', 'nominal_continue', 'nerv_only_escape', 'apoapsis_build', 'coast_align', 'insert', 'orbital_hold', 'complete'),
            'aed': ('initialize', 'select_runway', 'energy_transit', 'powered_replan', 'capture', 'TEAM', 'complete'),
            'edr': ('initialize', 'passive_return', 'align_return', 'return_burn', 'verify_return', 'entry_handoff', 'complete'),
            'contingency_abort': ('initialize', 'energy_assessment', 'orbit_raise', 'orbit_coast', 'orbit_insert', 'entry_coast', 'powered_entry', 'site_search', 'glide', 'emergency_glide', 'final', 'emergency_final', 'ocean_approach', 'ocean_ditch', 'ground_stop', 'complete'),
        }
        for mode, names in phases.items():
            for phase in names:
                with self.subTest(mode=mode, phase=phase):
                    sample = self.build(mode, phase)
                    self.assertEqual(sample['abort_display']['mode'], mode)
                    self.assertTrue(self.g.get_value('ascent_recovery_panel').visible)
                    self.assertFalse(self.g.get_value('ascent_display_chart').visible)
                    self.assertFalse(self.g.get_value('ascent_display_hero').visible)
                    self.assertTrue(self.g.get_value('ascent_display_next').text)
                    if mode == 'ato':
                        self.assertFalse(self.g.get_value('ascent_recovery_map_box').visible)

    def test_rtls_handoff_marker_requires_recorded_event_not_a_predicted_waypoint(self):
        sample = self.build('rtls', 'turnback')
        self.assertNotIn('display_handoff_position', sample['abort_snapshot']['state'])
        images = [m.image for m in self.g.get_value('ascent_recovery_markers') if m.visible]
        self.assertTrue(any('ascent_runway.png' in str(i) for i in images))
        self.assertFalse(any('ascent_handoff.png' in str(i) for i in images))
        sample = self.build('rtls', 'handoff')
        images = [m.image for m in self.g.get_value('ascent_recovery_markers') if m.visible]
        self.assertTrue(any('ascent_handoff.png' in str(i) for i in images))
        self.assertIn('not a runway', self.g.get_value('ascent_recovery_detail').text)
        # The same live sample may be displayed repeatedly without growing history.
        for instant in range(0, 60, 2):
            self.g['time'] = {'seconds': instant}
            self.render(sample)
        self.assertEqual(len(self.g.get_value('ascent_display_state')['recovery_track']), 24)

    def test_atr_views_and_pagination_read_cached_rows_without_search(self):
        sample = self.build('atr', 'runway_selected')
        self.g['abort_select_runway'] = lambda: self.fail('GUI reran selection')
        self.assertTrue(self.g.get_value('ascent_recovery_table').visible)
        self.assertFalse(self.g.get_value('ascent_recovery_map_box').visible)
        rows = self.g.get_value('ascent_recovery_table_rows')
        self.assertIn('SELECTED', rows[0]['goal'].text)
        self.assertIn('higher score', rows[1]['goal'].text)
        self.assertIn('outside range', rows[2]['goal'].text)
        self.w.interact(self.g.get_value('ascent_recovery_view_button').id)
        self.assertFalse(self.g.get_value('ascent_recovery_table').visible)
        self.assertTrue(self.g.get_value('ascent_recovery_map_box').visible)
        self.g.get_value('ascent_recovery_view_button').activate()
        target = sample['abort_snapshot']['state']['target']
        target['candidates'] += [dict(location=f'Site {i}', runway_num='09', distance_m=i*100000, score=i*100000, eligible=True, heading_error=0, penalty_m=0) for i in range(1, 9)]
        target['assessment_ut'] += 1
        self.render(sample)
        self.g.get_value('ascent_recovery_table_next').activate()
        self.render(sample)
        self.assertIn('(2/2)', self.g.get_value('ascent_recovery_table_heading').text)

    def test_edr_does_not_rank_unsearched_candidates_or_hide_snapshot_age(self):
        sample = self.build('edr', 'verify_return')
        sample['abort_snapshot']['state']['target']['search_complete'] = False
        self.render(sample)
        heading = self.g.get_value('ascent_recovery_table_heading').text
        self.assertIn('FOOTPRINT OFFSET', heading)
        self.assertIn('UT 0', heading)
        self.assertIn('unsearched runways are not ranked', heading)
        self.assertEqual(sample['abort_display']['value'], 'VERIFYING')

    def test_stale_insertion_does_not_show_a_ready_burn_or_progress_bar(self):
        sample = self.build('ato', 'coast_align')
        snapshot = sample['abort_snapshot']
        snapshot['insertion_valid'] = False
        sample['abort_display'] = self.call('ascent_recovery_model', snapshot)
        self.render(sample)
        self.assertIn('UNAVAILABLE', self.g.get_value('ascent_recovery_hero').text)
        self.assertFalse(self.g.get_value('ascent_recovery_bar').visible)

    def test_recovery_close_hides_only_and_handoff_tracks_receiving_phase(self):
        sample = self.build('rtls', 'turnback')
        self.g.get_value('assent_quitb').activate()
        self.assertEqual(self.g.get_value('step'), 'rtls')
        self.assertFalse(self.g.get_value('assent_gui').visible)
        state = sample['abort_snapshot']['state']
        state['handoff']['started'] = True
        self.g['step'] = 'TEAM'
        self.g['terminal_route'] = {'phase': 'go_around'}
        self.call('ascent_recovery_collect', sample, state)
        self.assertEqual(sample['abort_display']['owner'], 'LANDING / ENTRY')
        self.assertIn('go_around', sample['abort_display']['next'])
        self.g.get_value('ascent_display_state')['next_update'] = 1e30
        self.call('ascent_recovery_handoff_tick')
        self.assertFalse(self.g.get_value('assent_gui').visible)

    def test_final_approach_closes_recovery_display_and_latches_through_go_around(self):
        sample = self.build('atr', 'handoff')
        state = sample['abort_snapshot']['state']
        state['active'] = True
        state['handoff']['started'] = True
        state['handoff']['complete'] = False
        self.g['step'] = 'TEAM'
        self.g['terminal_route'] = {'phase': 'final'}
        old_landing_gui = self.w.host.gui(800)
        old_landing_gui.show()
        self.g['reentry_gui'] = old_landing_gui

        self.w.runtime.load_source((LIB/'flight_log.ks').read_text(), 'logger')
        events = []
        self.g['flight_log_event'] = lambda *args: events.append(args)
        self.g['pos_log_level'] = 1

        def unexpected_display_refresh(*_args):
            self.fail('final approach should stop ascent/recovery display collection')

        self.g['ascent_display_collect'] = unexpected_display_refresh
        self.call('ascent_recovery_handoff_tick')

        self.assertTrue(self.g.get_value('ascent_display_state')['recovery_display_closed'])
        self.assertFalse(self.g.get_value('assent_gui').visible)
        self.assertTrue(old_landing_gui.visible)
        self.assertTrue(state['active'])
        self.assertFalse(state['handoff']['complete'])
        transition_events = [event for event in events if event[0] == 'ascent_display_transition']
        self.assertEqual(len(transition_events), 1)
        self.assertIn('phase=final', transition_events[0][1])
        self.assertIn('owner=landing_reentry', transition_events[0][1])

        # Both periodic handoff refreshes and direct ascent UI refreshes stay
        # inert after the latch, including the landing, go-around and contingency.
        for step, route_phase in (('TEAM', 'go_around'), ('landing', 'go_around'),
                                  ('contingency_abort', 'go_around')):
            with self.subTest(step=step, route_phase=route_phase):
                self.g['step'] = step
                self.g['terminal_route'] = {'phase': route_phase}
                self.call('ascent_recovery_handoff_tick')
                self.call('update_assent_gui')
                self.assertFalse(self.g.get_value('assent_gui').visible)
                self.assertTrue(old_landing_gui.visible)
        self.assertEqual(len([event for event in events if event[0] == 'ascent_display_transition']), 1)
        self.assertTrue(state['active'])


    def test_nominal_insertion_close_keeps_original_cancel_behavior(self):
        self.build('ato', 'coast_align')
        self.g.get_value('abort_state')['nominal_insertion'] = True
        self.g.get_value('assent_quitb').activate()
        self.assertEqual(self.g.get_value('step'), 'end')

    def test_runway_overrun_does_not_increase_remaining_runway(self):
        sample = self.build('runway_abort')
        self.g['calcdistance_m'] = lambda *a: 500
        self.g['heading_between'] = lambda *a: 270
        self.call('ascent_recovery_collect', sample, sample['abort_snapshot']['state'])
        self.assertEqual(sample['abort_display']['value'], '-500 m')
        self.assertEqual(sample['abort_display']['fraction'], 0)

    def test_candidate_logger_disabled_is_noop_and_low_records_selection_once(self):
        sample = self.build('atr', 'runway_selected')
        self.w.runtime.load_source((LIB/'flight_log.ks').read_text(), 'logger')
        events = []
        self.g['flight_log_event'] = lambda *a: events.append(a)
        self.g['pos_log_level'] = 0
        self.call('flight_log_runway_candidates', {}, 'atr')
        self.assertEqual(events, [])
        self.g['pos_log_level'] = 1
        self.call('flight_log_runway_candidates', sample['abort_snapshot']['state']['target'], 'atr')
        self.assertEqual(sum(e[0] == 'recovery_runway_screen' for e in events), 1)
        self.assertEqual(sum(e[0] == 'recovery_runway_candidate' for e in events), 3)

    def test_display_logger_records_owner_transfer_at_same_ut_without_new_sampling_cadence(self):
        sample = self.build('rtls', 'handoff')
        self.w.runtime.load_source((LIB/'flight_log.ks').read_text(), 'logger')
        events = []
        self.g['flight_log_event'] = lambda *a: events.append(a)
        self.g['pos_log_level'] = 1
        evidence = dict(page='', phase='', health='', next_sample=0, last_ut=-1)
        self.call('flight_log_ascent_display_observe', sample, evidence)
        sample['abort_display']['owner'] = 'LANDING / ENTRY'
        sample['abort_snapshot']['receiver_phase'] = 'TEAM'
        self.call('flight_log_ascent_display_observe', sample, evidence)
        self.assertEqual(sum(e[0] == 'ascent_display_state' for e in events), 2)
        self.assertFalse(any(e[0] == 'ascent_display_sample' for e in events))
        self.assertIn('handoff_lat=', events[-1][1])

    def test_real_selectors_keep_winner_and_capture_excluded_and_evaluated_rows(self):
        self.build('atr', 'initialize')
        craft = (LIB/'craft_Poseidon_SSTO.ks').read_text()
        self.w.runtime.load_source(source_block(craft, 'function abort_select_runway'), 'atr-selector')
        self.w.runtime.load_source((LIB/'recovery_orbit.ks').read_text(), 'edr-selector')
        self.g['ship'] = {'geoposition': 0}
        self.g['location_constants'] = {'kerbin': {f'{site}_runway_09_{end}': value for site, distance in [('A', 42000), ('B', 35000), ('C', 415000)] for end, value in [('start', distance), ('end', distance+100)]}}
        self.g['kerbinrunwayalt'] = {'A_runway': 0, 'B_runway': 0, 'C_runway': 0}
        self.g['calcdistance_m'] = lambda a, b: abs(b-a)
        self.g['heading_to_target'] = lambda p: {42000: 20, 35000: 140}[p]
        self.g['compass_for_prograde'] = lambda: 0
        self.g['heading_between'] = lambda *a: 90
        self.g['flight_log_event'] = lambda *a: None
        target = self.call('abort_select_runway', dict(maximum_distance=400000, heading_weight=350, ahead_angle=100, behind_penalty=50000))
        self.assertEqual(target['location'], 'A')
        self.assertEqual(target['score'], 49000)
        self.assertEqual(len(target['candidates']), 3)
        self.assertFalse(target['candidates'][2]['eligible'])
        self.g.get_value('dap')['update'] = lambda: None
        target = self.call('recovery_edr_select_target', 0, {})
        self.assertEqual(target['location'], 'B')
        self.assertEqual(target['score'], 35000)
        self.assertEqual(target['selection_rule'], 'footprint_distance')
        self.assertEqual(len(target['candidates']), 3)


if __name__ == '__main__':
    unittest.main()
