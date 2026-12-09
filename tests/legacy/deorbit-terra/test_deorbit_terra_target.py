"""The selected site survives both failed and successful entry retries."""
import unittest
from test_entry_recovery import EntryRecoveryStateTest

class SelectedSiteTest(unittest.TestCase):
    def test_retry_keeps_target_and_applies_converged_bank(self):
        fixture = EntryRecoveryStateTest()
        fixture.setUp()
        globals_ = fixture.runtime.globals
        globals_["terra_hold_selected_site"] = True
        globals_["entry_select_runway"] = lambda *_args: self.fail("must retain selected site")
        fixture.update(0)
        self.assertEqual(globals_.get_value("location"), "Alpha")
        self.assertTrue(globals_.get_value("basice_reentry_guidance"))
        self.assertEqual(len(fixture.solver_calls), 1)
        globals_["calc_entry_traj"] = lambda *_args: {"converged": True, "bank": 35}
        fixture.update(10)
        self.assertEqual(globals_.get_value("location"), "Alpha")
        self.assertFalse(globals_.get_value("basice_reentry_guidance"))
        self.assertEqual(globals_.get_value("dap")["aoa"]["target_bank"], -35)

if __name__ == '__main__': unittest.main()
