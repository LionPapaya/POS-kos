"""Coverage for the split entry reference-corridor generator."""

import unittest

from support.build_entry_nominal import (
    MAXIMUM_CORRIDOR_HALF_WIDTH_M,
    MINIMUM_CORRIDOR_HALF_WIDTH_M,
    build_profile,
    reference_corridor_half_width,
)


class EntryNominalBuilderTest(unittest.TestCase):
    def test_corridor_tapers_smoothly_without_moving_the_median_centerline(self):
        curves = [
            [(110_000, 10_000 + offset), (285_000, 900_000 + offset)]
            for offset in (-45_000, -10_000, 0, 30_000, 60_000)
        ]
        profile = build_profile(curves)

        self.assertEqual(profile[0][1], 10_000)
        self.assertEqual(profile[-1][1], 900_000)
        self.assertEqual(profile[0][2], MINIMUM_CORRIDOR_HALF_WIDTH_M)
        self.assertEqual(profile[-1][2], MAXIMUM_CORRIDOR_HALF_WIDTH_M)
        widths = [point[2] for point in profile]
        self.assertTrue(all(a <= b for a, b in zip(widths, widths[1:])))
        self.assertGreater(widths[len(widths) // 2], MINIMUM_CORRIDOR_HALF_WIDTH_M)
        self.assertLess(widths[len(widths) // 2], MAXIMUM_CORRIDOR_HALF_WIDTH_M)

    def test_corridor_width_clamps_and_handles_a_flat_profile(self):
        self.assertEqual(reference_corridor_half_width(0, 100, 100), MINIMUM_CORRIDOR_HALF_WIDTH_M)
        self.assertEqual(reference_corridor_half_width(0, 100, 200), MINIMUM_CORRIDOR_HALF_WIDTH_M)
        self.assertEqual(reference_corridor_half_width(300, 100, 200), MAXIMUM_CORRIDOR_HALF_WIDTH_M)



if __name__ == "__main__":
    unittest.main()
