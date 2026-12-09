"""Exercise the live KerboScript entry-display interpolation helpers."""

from pathlib import Path
import re
import unittest

from tools.pos_sim.kos_runtime import Runtime


ROOT = Path(__file__).resolve().parents[1]
GUIDANCE = ROOT / "Script/Libraries/Poseidon_SSTO/entry_guid.ks"


def source_function(source, name):
    start = re.search(r"^function " + name + r"\s*\{", source, re.M).start()
    brace = source.index("{", start)
    depth = 1
    index = brace + 1
    while depth:
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
        index += 1
    return source[start:index]


def samples(*energy_ranges):
    return [{"energy": energy, "range": remaining} for energy, remaining in energy_ranges]


class EntryDisplayPathTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        source = GUIDANCE.read_text(encoding="utf-8-sig")
        functions = (
            "entry_display_samples_monotonic",
            "entry_display_range_at_energy",
            "entry_display_range_at_energy_cursor",
            "entry_display_blend_path",
        )
        cls.runtime = Runtime("\n".join(source_function(source, name) for name in functions))

    def blend(self, low, high, lower=20, upper=50, selected=35, count=4):
        return self.runtime.call("entry_display_blend_path", low, high, lower, upper, selected, count)

    def test_blends_independent_samples_at_common_energy_heights(self):
        low = samples((100_000, 1_000_000), (80_000, 800_000),
                      (60_000, 600_000), (40_000, 400_000))
        high = samples((100_000, 1_200_000), (90_000, 1_100_000),
                       (70_000, 900_000), (50_000, 700_000), (40_000, 600_000))

        result = self.blend(low, high)

        self.assertTrue(result["valid"])
        self.assertEqual(result["weight"], 0.5)
        self.assertEqual([point["energy"] for point in result["points"]],
                         [100_000, 80_000, 60_000, 40_000])
        self.assertEqual([point["range"] for point in result["points"]],
                         [1_100_000, 900_000, 700_000, 500_000])

    def test_uses_selected_bank_fraction_and_clamps_it_to_the_bracket(self):
        low = samples((100, 1_000), (40, 400))
        high = samples((100, 1_200), (40, 600))

        result = self.blend(low, high, lower=20, upper=50, selected=41, count=3)
        outside = self.blend(low, high, lower=20, upper=50, selected=60, count=3)

        self.assertAlmostEqual(result["weight"], 0.7)
        self.assertEqual(result["points"][1]["range"], 840)
        self.assertEqual(outside["weight"], 1)
        self.assertEqual(outside["points"][1]["range"], 900)

    def test_zero_bank_span_uses_lower_prediction_without_dividing(self):
        low = samples((100, 1_000), (40, 400))
        high = samples((100, 9_000), (40, 6_000))

        result = self.blend(low, high, lower=30, upper=30, selected=30, count=3)

        self.assertTrue(result["valid"])
        self.assertEqual(result["weight"], 0)
        self.assertEqual([point["range"] for point in result["points"]], [1_000, 700, 400])

    def test_short_and_disjoint_traces_are_hidden(self):
        short = self.blend(samples((100, 1_000)), samples((100, 1_100), (40, 600)))
        disjoint = self.blend(samples((100, 1_000), (80, 800)),
                              samples((50, 700), (30, 500)))

        self.assertFalse(short["valid"])
        self.assertEqual(short["reason"], "short_path")
        self.assertFalse(disjoint["valid"])
        self.assertEqual(disjoint["reason"], "no_shared_energy")

    def test_nonmonotonic_energy_is_rejected(self):
        nonmonotonic = samples((100, 1_000), (60, 700), (80, 600), (40, 400))
        regular = samples((100, 1_100), (70, 800), (40, 500))

        result = self.blend(nonmonotonic, regular)

        self.assertFalse(result["valid"])
        self.assertEqual(result["reason"], "nonmonotonic_energy")

    def test_ascending_traces_and_point_limit_are_supported(self):
        low = samples((40, 400), (60, 600), (80, 800), (100, 1_000))
        high = samples((40, 600), (70, 900), (90, 1_100), (100, 1_200))

        result = self.blend(low, high, count=30)

        self.assertTrue(result["valid"])
        self.assertEqual(len(result["points"]), 20)
        self.assertAlmostEqual(result["points"][0]["range"], 1_100)
        self.assertAlmostEqual(result["points"][-1]["range"], 500)


if __name__ == "__main__":
    unittest.main()
