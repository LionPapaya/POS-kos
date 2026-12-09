"""Exercise real observer functions without inserting logging into predictions."""
from pathlib import Path
import unittest
from tools.pos_sim.gui_tester import GuiWorkbench

ROOT = Path(__file__).resolve().parents[1]

class EntryRecoveryLoggingTest(unittest.TestCase):
    def setUp(self):
        self.runtime = GuiWorkbench().runtime
        self.runtime.load_source(
            (ROOT/'Script/Libraries/Poseidon_SSTO/flight_log.ks').read_text(),
            'real-flight-logger',
        )
        self.events = []
        self.runtime.globals['flight_log_event'] = lambda *args: self.events.append(args)
        self.runtime.globals['time'] = {'seconds': 4}

    def test_appended_header_matches_real_values_and_non_entry_is_inactive(self):
        header = self.runtime.globals.get_value('flight_log_entry_recovery_header')().split(',')[1:]
        values = self.runtime.globals.get_value('flight_log_entry_recovery_columns')().split(',')[1:]
        self.assertEqual(len(header), 7)
        self.assertEqual(len(header), len(values))
        self.assertEqual(values[0], 'inactive')
        g=self.runtime.globals
        g.update({'pos_log_program':'reentry', 'basice_reentry_guidance':True,
                  'val_tgt':False,'entry_solver_next_retry_time':10,
                  'entry_basic_next_update':5,'entry_rejected_runways':{'Alpha_09':True},
                  'pos_log_entry_basic_ut':2,'pos_log_entry_solver_duration':3})
        values = g.get_value('flight_log_entry_recovery_columns')().split(',')[1:]
        self.assertEqual(dict(zip(header,values)), {
            'entry_recovery_mode':'basic','entry_target_converged':'False',
            'entry_solver_retry_ut':'10','entry_basic_update_ut':'5',
            'entry_solver_duration':'3','entry_basic_update_age':'2','entry_rejected_candidates':'1'})

    def test_disabled_observer_returns_before_reading_flight_state(self):
        self.runtime.globals['pos_log_level']=0
        self.runtime.globals.pop('location',None)
        self.runtime.globals.pop('dap',None)
        self.runtime.globals.get_value('flight_log_entry_recovery')('basic_update',0)
        self.assertEqual(self.events,[])
        self.assertEqual(self.runtime.globals.get_value('pos_log_entry_basic_ut'),-1)

    def test_low_level_records_completed_decisions_and_timing(self):
        g=self.runtime.globals
        g.update({'pos_log_level':1,'location':'KSC','runway_nr':'09'})
        g.get_value('flight_log_entry_recovery')('basic_update',0)
        g.get_value('flight_log_entry_recovery')('solver_complete',1.25)
        self.assertEqual(g.get_value('pos_log_entry_basic_ut'),4)
        self.assertEqual(g.get_value('pos_log_entry_solver_duration'),1.25)
        self.assertEqual(len(self.events),2)
        self.assertIn('runway=KSC_09',self.events[0][1])
        self.assertIn('solver_duration=1.25',self.events[1][1])

    def test_trajectory_sources_do_not_call_recovery_observer(self):
        entry_source = (ROOT/'Script/Libraries/Poseidon_SSTO/entry_guid.ks').read_text()
        trajectory_source = entry_source.split(
            '// Recovery orchestration only. Live control and logging never enter predictors.', 1
        )[0]
        self.assertNotIn('flight_log_', trajectory_source)
        self.assertNotIn('flight_log_', (ROOT/'Script/Libraries/lib_aerosim.ks').read_text())

if __name__=='__main__': unittest.main()
