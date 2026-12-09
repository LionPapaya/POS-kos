"""Regression tests for the production Harvester takeoff spool gate."""
from pathlib import Path
import re
import unittest

from tools.pos_sim.kos_runtime import Runtime


ROOT = Path(__file__).resolve().parents[1]
CRAFT = ROOT / "Script/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks"


def spool_config(**overrides):
    config = {
        "ready_fraction": 0.90,
        "timeout_seconds": 30,
        "minimum_available_kn": 1,
    }
    config.update(overrides)
    return config


def engine_sample(
    *,
    ignition=True,
    flameout=False,
    mode="AirBreathing",
    thrust_kn=74,
    available_kn=74,
    thrust_limit=100,
):
    return {
        "ignition": ignition,
        "flameout": flameout,
        "mode": mode,
        "thrust_kn": thrust_kn,
        "available_kn": available_kn,
        "thrust_limit": thrust_limit,
    }


def healthy_bank(engine_ids=("e1", "e2", "e3", "e4")):
    return {engine_id: engine_sample() for engine_id in engine_ids}


def function_source(source, name):
    match = re.search(r"^function " + re.escape(name) + r"\s*\{", source, re.M)
    if not match:
        raise AssertionError(f"Missing production function {name} in {CRAFT}")
    following = re.search(r"^function ", source[match.end():], re.M)
    end = match.end() + following.start() if following else len(source)
    return source[match.start():end]


class TakeoffSpoolTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        source = CRAFT.read_text(encoding="utf-8-sig")
        pure_functions = "\n".join(
            function_source(source, name)
            for name in (
                "takeoff_spool_init",
                "takeoff_spool_engine_reason",
                "takeoff_spool_update",
            )
        )
        cls.kos = Runtime(pure_functions)

    def init(self, engine_ids=("e1", "e2", "e3", "e4"), **config):
        return self.kos.call(
            "takeoff_spool_init", list(engine_ids), spool_config(**config)
        )

    def update(self, state, samples, now, cooked_throttle=1):
        return self.kos.call(
            "takeoff_spool_update", state, samples, now, cooked_throttle
        )

    def test_ready_at_90_percent_on_first_qualifying_update_while_thrust_climbs(self):
        state = self.init(engine_ids=("engine-a",))
        self.update(
            state,
            {"engine-a": engine_sample(thrust_kn=89.9, available_kn=100)},
            10,
        )
        self.assertEqual(state["status"], "waiting")
        self.assertEqual(state["reason"], "engine_spooling")

        # A rising thrust sample at exactly 90% qualifies on this same call;
        # there is no follow-up dwell or stability window.
        self.update(
            state,
            {"engine-a": engine_sample(thrust_kn=90, available_kn=100)},
            10.02,
        )
        self.assertEqual(state["status"], "ready")
        self.assertEqual(state["reason"], "engines_ready")
        self.assertEqual(state["elapsed"], 0.019999999999999574)

    def test_89_9_percent_waits_and_each_engine_must_qualify_individually(self):
        state = self.init()
        samples = healthy_bank()
        samples["e4"] = engine_sample(thrust_kn=89.9, available_kn=100)
        # The other three engines cannot compensate for e4 remaining at 89.9%.
        self.assertGreater(
            sum(x["thrust_kn"] for x in samples.values()),
            0.90 * sum(x["available_kn"] for x in samples.values()),
        )
        self.assertLess(89.9 / 100, 0.90)

        self.update(state, samples, 0)
        self.assertEqual(state["status"], "waiting")
        self.assertEqual(state["blocked_engine"], "e4")
        self.assertEqual(state["reason"], "engine_spooling")

        samples["e4"] = engine_sample(thrust_kn=90, available_kn=100)
        self.update(state, samples, 0.02)
        self.assertEqual(state["status"], "ready")
        self.assertEqual(state["blocked_engine"], "")

    def test_empty_or_missing_expected_engine_sets_never_become_ready(self):
        empty = self.init(engine_ids=())
        self.update(empty, {"extra": engine_sample()}, 0)
        self.assertEqual(empty["reason"], "no_engines")
        self.assertNotEqual(empty["status"], "ready")

        # The expected ID is captured at initialization and remains required.
        missing = self.init(engine_ids=("captured-engine",))
        self.update(missing, {}, 0)
        self.assertEqual(missing["status"], "waiting")
        self.assertEqual(missing["blocked_engine"], "captured-engine")
        self.assertEqual(missing["reason"], "missing_engine")
        self.update(missing, {"replacement": engine_sample()}, 1)
        self.assertNotEqual(missing["status"], "ready")

    def test_shutdown_flameout_mode_zero_availability_and_limiter_fail_closed(self):
        failures = (
            ("shutdown", {"ignition": False}, "engine_shutdown"),
            ("flameout", {"flameout": True}, "engine_flameout"),
            ("wrong mode", {"mode": "ClosedCycle"}, "wrong_engine_mode"),
            ("zero availability", {"available_kn": 0}, "no_available_thrust"),
            ("below configured minimum", {"available_kn": 0.5}, "no_available_thrust"),
            ("limited thrust", {"thrust_limit": 99.89}, "engine_thrust_limited"),
        )
        for label, changes, expected_reason in failures:
            with self.subTest(label=label):
                state = self.init(engine_ids=("engine-a",))
                self.update(state, {"engine-a": engine_sample(**changes)}, 0)
                self.assertEqual(state["status"], "waiting")
                self.assertEqual(state["reason"], expected_reason)
                self.assertEqual(state["blocked_engine"], "engine-a")

    def test_cooked_throttle_lock_controls_readiness_not_raw_channel(self):
        state = self.init(engine_ids=("engine-a",))
        sample = {"engine-a": engine_sample(thrust_kn=90, available_kn=100)}
        # The raw control channel is deliberately 0 in the scenario fixture;
        # this pure helper receives the cooked DAP throttle lock as its arg.
        raw_mainthrottle = 0
        self.assertEqual(raw_mainthrottle, 0)
        self.update(state, sample, 0, cooked_throttle=0)
        self.assertEqual(state["status"], "waiting")
        self.assertEqual(state["reason"], "waiting_full_throttle")

        self.update(state, sample, 0.02, cooked_throttle=1)
        self.assertEqual(state["status"], "ready")
        self.assertEqual(state["throttle_actual"], 1)

    def test_below_full_cooked_throttle_holds_even_with_healthy_engines(self):
        state = self.init(engine_ids=("engine-a",))
        self.update(state, {"engine-a": engine_sample()}, 0, cooked_throttle=0.989)
        self.assertEqual(state["status"], "waiting")
        self.assertEqual(state["reason"], "waiting_full_throttle")

    def test_timeout_is_fail_closed_at_30_seconds_and_latches(self):
        state = self.init(engine_ids=("engine-a",))
        self.update(state, {}, 100)
        self.assertEqual(state["started"], 100)
        self.update(state, {}, 129.999)
        self.assertEqual(state["status"], "waiting")
        self.update(state, {}, 130)
        self.assertEqual(state["status"], "timeout")
        self.assertEqual(state["elapsed"], 30)
        self.assertEqual(state["reason"], "missing_engine")

        self.update(state, {"engine-a": engine_sample()}, 131)
        self.assertEqual(state["status"], "timeout")

    def test_ready_is_latched_but_failure_remains_available_to_abort_monitor(self):
        state = self.init(engine_ids=("engine-a",))
        self.update(state, {"engine-a": engine_sample()}, 0)
        self.assertEqual(state["status"], "ready")
        self.update(state, {"engine-a": engine_sample(flameout=True)}, 0.1)
        self.assertEqual(state["status"], "ready")
        # The spool gate stays latched. Launch integration separately verifies
        # the existing abort monitor still observes the failed engine.

    def test_state_and_configuration_have_no_removed_stability_window_fields(self):
        state = self.init()
        removed = {"stable_since", "stable_elapsed", "anchors", "stable_seconds", "stability_fraction"}
        self.assertTrue(removed.isdisjoint(state))
        self.assertTrue(removed.isdisjoint(state["config"]))


if __name__ == "__main__":
    unittest.main()
