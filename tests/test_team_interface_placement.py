"""Exercise the real KerboScript TEAM lateral placement rule."""

from pathlib import Path
import unittest

from tools.pos_sim.kos_runtime import Runtime


ROOT = Path(__file__).resolve().parents[1]
NAVIGATION = ROOT / "Script/Libraries/lib_navigation.ks"


class TeamInterfacePlacementTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        source = NAVIGATION.read_text(encoding="utf-8-sig")
        start = source.index("function team_interface_lateral_offset {")
        end = source.index("function define_TEAM_interface {", start)
        cls.kos = Runtime(source[start:end])

    def offset(self, approach_bearing, runway_heading):
        return self.kos.call(
            "team_interface_lateral_offset", approach_bearing, runway_heading
        )

    def test_straight_in_arrivals_stay_on_centerline(self):
        for bearing in (70, 90, 110):
            self.assertEqual(self.offset(bearing, 90), 0)

    def test_logged_crossing_arrivals_go_to_incoming_side(self):
        self.assertAlmostEqual(self.offset(91.7, 12.13) / 1000, -83.0, delta=1)
        self.assertAlmostEqual(self.offset(84.5, 195.89) / 1000, 100, delta=0.01)

    def test_angle_wrap_and_cap(self):
        self.assertEqual(self.offset(350, 10), 0)
        self.assertEqual(self.offset(10, 350), 0)
        self.assertEqual(self.offset(120, 10), -100000)
        self.assertEqual(self.offset(260, 10), 100000)


if __name__ == "__main__":
    unittest.main()
