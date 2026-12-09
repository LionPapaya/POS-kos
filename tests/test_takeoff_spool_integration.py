"""Execute the real Orbit Main takeoff spool gate and passive flight logger."""
from copy import deepcopy
import json
from pathlib import Path
import re
import unittest

from tools.pos_sim.kos_script_runtime import ScriptRuntime
from tools.pos_sim.math3d import Vec
from test_contingency import FixtureHost as BaseFixtureHost


ROOT = Path(__file__).resolve().parents[1]
MAIN = ROOT / "Script/Poseidon_SSTO/Poseidon_SSTO_Orbit_Main.ks"
FLIGHT_LOG = ROOT / "Script/Libraries/Poseidon_SSTO/flight_log.ks"
CRAFT = ROOT / "Script/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks"
FLIGHT431 = ROOT / "tests/fixtures/harvester-flight431-spool.json"


def kos_function(source, name):
    match = re.search(r"^function " + re.escape(name) + r"\s*\{", source, re.M)
    if not match:
        raise AssertionError(f"Missing production function {name}")
    following = re.search(r"^function ", source[match.end() :], re.M)
    end = match.end() + following.start() if following else len(source)
    return source[match.start() : end]


def takeoff_spool_functions_source():
    source = CRAFT.read_text(encoding="utf-8-sig")
    return "\n".join(
        kos_function(source, name)
        for name in (
            "takeoff_spool_init",
            "takeoff_spool_engine_reason",
            "takeoff_spool_update",
            "takeoff_spool_samples",
        )
    )


def kos_if_block(source, marker):
    """Return one complete production IF block, balancing code braces only."""
    start = source.index(marker)
    open_brace = source.index("{", start)
    depth = 0
    in_string = False
    escaped = False
    in_comment = False
    for index in range(open_brace, len(source)):
        char = source[index]
        if in_comment:
            if char == "\n":
                in_comment = False
            continue
        if in_string:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                in_string = False
            continue
        if char == "/" and index + 1 < len(source) and source[index + 1] == "/":
            in_comment = True
            continue
        if char == '"':
            in_string = True
        elif char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0:
                return source[start : index + 1]
    raise AssertionError(f"Unclosed production block starting at {marker!r}")


MAIN_SOURCE = MAIN.read_text(encoding="utf-8-sig")
LAUNCH_SPOOL_SOURCE = "\n".join(
    kos_if_block(MAIN_SOURCE, marker)
    for marker in (
        "if ship:altitude < liftoff_altitude{",
        "if t0 = -1 {",
        "if t0 <> -1 {",
    )
)
RENDEZVOUS_WINDOW_SOURCE = kos_if_block(
    MAIN_SOURCE, 'if step = "rendezvous_window" {'
)
preflight_start = MAIN_SOURCE.index("// Check the departure before any engine spool/brake release.")
preflight_end = MAIN_SOURCE.index("set dapthrottle to 0.", preflight_start)
PREFLIGHT_BRAKES_SOURCE = MAIN_SOURCE[preflight_start:preflight_end]


class FixtureHost(BaseFixtureHost):
    def __init__(self):
        super().__init__()
        self.actions = []

    def action(self, name, value):
        self.actions.append((name, value))
        super().action(name, value)


def spool_config(**overrides):
    config = {
        "ready_fraction": 0.90,
        "timeout_seconds": 30,
        "minimum_available_kn": 1,
    }
    config.update(overrides)
    return config


def engine_sample(**overrides):
    sample = {
        "ignition": True,
        "flameout": False,
        "mode": "AirBreathing",
        "thrust_kn": 74,
        "available_kn": 74,
        "thrust_limit": 100,
    }
    sample.update(overrides)
    return sample


def healthy_bank():
    return {engine_id: engine_sample() for engine_id in ("e1", "e2", "e3", "e4")}


class TakeoffSpoolOrbitIntegrationTest(unittest.TestCase):
    def make_launch_runtime(
        self,
        *,
        altitude=100,
        samples=None,
        expected_ids=None,
        ready_fraction=0.90,
        raw_mainthrottle=0,
        cooked_throttle=1,
    ):
        host = FixtureHost()
        runtime = ScriptRuntime(ROOT, host)
        runtime.load_source(
            takeoff_spool_functions_source(), "craft_Poseidon_SSTO_spool_functions.ks"
        )
        globals_ = runtime.globals
        if samples is None:
            samples = healthy_bank()
        if expected_ids is None:
            expected_ids = list(samples)
        active_samples = {"bank": samples, "calls": 0}

        def sample_engines():
            active_samples["calls"] += 1
            return deepcopy(active_samples["bank"])

        estimate_calls = []
        abort_checks = []
        spool_state = globals_.get_value("takeoff_spool_init")(
            expected_ids, spool_config(ready_fraction=ready_fraction)
        )
        ship = {
            "altitude": altitude,
            "airspeed": 0,
            "geoposition": {"lat": -56.3, "lng": -11.1},
            "control": {"mainthrottle": raw_mainthrottle},
        }
        globals_.update(
            {
                "ship": ship,
                "time": {"seconds": 0},
                "step": "launch",
                "t0": -1,
                "liftoff_altitude": altitude + 80,
                "runway_heading": 90,
                "dap": {"aerostr": {}},
                "dapthrottle": 0,
                # This represents the cooked DAP throttle lock read by
                # production THROTTLE. It is intentionally independent of
                # ship:control:mainthrottle above.
                "throttle": cooked_throttle,
                "takeoff_spool": spool_state,
                "takeoff_spool_log": {
                    "status": "",
                    "reason": "",
                    "blocked_engine": "",
                    "next_sample": 0,
                },
                "takeoff_start_position": {"lat": 0, "lng": 0},
                "takeoff_estimate": {"reason": "preflight"},
                "active_runway": {"end": {"lat": 0, "lng": 1}},
                "ascent_display_state": {},
                "takeoff_evidence": {"base_altitude_m": -1},
                "v1_announced": True,
                "aves": {"Speed": {"Rotate": 1000}},
                "takeoff_spool_samples": sample_engines,
                "flight_log_takeoff_spool_observe": lambda *args: None,
                "assess_takeoff_runway": lambda runway: (
                    estimate_calls.append(runway)
                    or {"reason": "release estimate", "required_runway_m": 123}
                ),
                "flight_log_takeoff_prediction": lambda *args: None,
                "check_abort": lambda phase: (
                    abort_checks.append(phase) or {"abort": False, "mode": ""}
                ),
                "create_abort_state": lambda *args: {"mode": "rtls"},
            }
        )
        return runtime, active_samples, estimate_calls, abort_checks

    @staticmethod
    def run_launch_tick(runtime, now):
        runtime.globals.get_value("time")["seconds"] = now
        runtime.load_source(LAUNCH_SPOOL_SOURCE, "orbit-main-launch-spool")

    def replay_recorded_launch(self, ready_fraction):
        fixture = json.loads(FLIGHT431.read_text(encoding="utf-8"))
        frames = fixture["frames"]
        expected_ids = list(frames[0]["engines"])
        initial = {engine_id: engine_sample(thrust_kn=0) for engine_id in expected_ids}
        runtime, active_samples, _, _ = self.make_launch_runtime(
            samples=initial,
            expected_ids=expected_ids,
            ready_fraction=ready_fraction,
            raw_mainthrottle=0,
            cooked_throttle=1,
        )
        globals_ = runtime.globals
        ship = globals_.get_value("ship")
        previous = None
        for frame in frames:
            active_samples["bank"] = deepcopy(frame["engines"])
            ship["control"]["mainthrottle"] = frame[
                "raw_mainthrottle_from_original_spool_log"
            ]
            globals_.update({"throttle": frame["flight_throttle_actual"]})
            self.run_launch_tick(runtime, frame["elapsed_seconds"])
            spool = globals_.get_value("takeoff_spool")
            if spool["status"] == "ready":
                return {
                    "release_frame": frame,
                    "previous_frame": previous,
                    "globals": globals_,
                    "runtime": runtime,
                    "fixture": fixture,
                }
            self.assertNotEqual(spool["status"], "timeout")
            previous = frame
        self.fail(f"recorded launch did not release at {ready_fraction:.0%}")

    def test_launch_releases_on_first_90_percent_update_and_keeps_abort_monitoring(self):
        runtime, active_samples, estimate_calls, abort_checks = self.make_launch_runtime()
        host = runtime.host
        globals_ = runtime.globals
        ship = globals_.get_value("ship")
        start_position = {"lat": -56.3, "lng": -11.1}
        ship["geoposition"] = start_position
        self.assertEqual(sum(sample["thrust_kn"] for sample in active_samples["bank"].values()), 296)

        self.assertEqual(ship["control"]["mainthrottle"], 0)
        self.assertEqual(globals_.get_value("throttle"), 1)
        self.run_launch_tick(runtime, 10)
        self.assertEqual(globals_.get_value("takeoff_spool")["status"], "ready")
        self.assertEqual(globals_.get_value("t0"), 10)
        self.assertEqual(globals_.get_value("takeoff_start_position"), start_position)
        self.assertEqual(globals_.get_value("takeoff_estimate")["reason"], "release estimate")
        self.assertEqual(len(estimate_calls), 1)
        self.assertEqual([value for name, value in host.actions if name == "brakes"].count(False), 1)
        self.assertEqual(abort_checks, ["launch"])

        # A later engine loss is handled through the existing launch abort
        # monitor; the latched spool branch no longer runs.
        calls_at_release = active_samples["calls"]
        active_samples["bank"] = healthy_bank()
        active_samples["bank"]["e2"] = engine_sample(flameout=True, thrust_kn=0)

        def abort_on_engine_loss(phase):
            abort_checks.append(phase)
            failed = any(sample["flameout"] for sample in active_samples["bank"].values())
            return {"abort": failed, "mode": "rtls" if failed else ""}

        globals_["check_abort"] = abort_on_engine_loss
        brakes_before_failure = len([1 for name, _ in host.actions if name == "brakes"])
        self.run_launch_tick(runtime, 11.2)

        self.assertEqual(globals_.get_value("step"), "rtls")
        self.assertEqual(globals_.get_value("t0"), 10)
        self.assertEqual(active_samples["calls"], calls_at_release)
        self.assertEqual(len([1 for name, _ in host.actions if name == "brakes"]), brakes_before_failure)
        self.assertEqual(abort_checks, ["launch", "launch"])

    def test_timeout_at_harvester_elevation_ends_idle_with_brakes_on_after_reset_sys(self):
        runway_altitude = 3956  # Harvester runway altitude in lib_location_constants.ks.
        runtime, _, _, _ = self.make_launch_runtime(
            altitude=runway_altitude, samples={}, expected_ids=["harvester-rapier"]
        )
        host = runtime.host
        globals_ = runtime.globals
        craft_source = CRAFT.read_text(encoding="utf-8-sig")
        runtime.load_source(kos_function(craft_source, "reset_sys"), "reset_sys.ks")
        reset_calls = []
        globals_.get_value("ship").update(
            {"periapsis": 0, "partstitledpattern": lambda pattern: []}
        )
        globals_.get_value("dap")["envelope"] = {"min_throttle": 0}
        globals_.update({
            "abort_state": {"managed": False},
            "rapierson": lambda: reset_calls.append("rapiers_on"),
            "nervsoff": lambda: reset_calls.append("nervs_off"),
            "togglerapiermode": lambda mode: reset_calls.append(mode),
        })
        globals_.get_value("reset_sys")()
        self.assertEqual(globals_.get_value("dapthrottle"), 0)
        self.assertEqual(reset_calls, ["rapiers_on", "nervs_off", "AIR"])

        # Use the production preflight brake command, followed by the actual
        # launch altitude and spool blocks from Orbit Main.
        runtime.load_source(PREFLIGHT_BRAKES_SOURCE, "orbit-main-preflight-brakes")
        self.assertEqual(host.actions[-1], ("brakes", True))
        sample_calls = []
        globals_.get_value("ship")["control"]["mainthrottle"] = 0
        globals_.get_value("takeoff_spool").update(
            globals_.get_value("takeoff_spool_init")(["harvester-rapier"], spool_config())
        )
        globals_.update({"takeoff_spool_samples": lambda: (sample_calls.append(True) or {})})

        runtime.load_source(LAUNCH_SPOOL_SOURCE, "orbit-main-launch-spool")
        self.assertEqual(globals_.get_value("takeoff_spool")["status"], "waiting")
        self.assertEqual(globals_.get_value("step"), "launch")
        self.assertEqual(globals_.get_value("dapthrottle"), 1)
        self.assertEqual(host.actions[-1], ("brakes", True))

        globals_.get_value("time")["seconds"] = 30
        runtime.load_source(LAUNCH_SPOOL_SOURCE, "orbit-main-launch-spool-timeout")
        self.assertEqual(globals_.get_value("takeoff_spool")["status"], "timeout")
        self.assertEqual(globals_.get_value("step"), "end")
        self.assertEqual(globals_.get_value("dapthrottle"), 0)
        self.assertEqual(globals_.get_value("t0"), -1)
        self.assertEqual(host.actions[-1], ("brakes", True))
        self.assertFalse(any(name == "brakes" and not value for name, value in host.actions))
        self.assertEqual(sample_calls, [True, True])

    def test_rendezvous_window_waits_for_cooked_full_throttle_lock(self):
        runtime, _, _, _ = self.make_launch_runtime(altitude=100, samples=healthy_bank())
        globals_ = runtime.globals
        host = runtime.host
        globals_.update(
            {
                "step": "rendezvous_window",
                "ascent": {
                    "rendezvous_nominal_insertion_time": 120,
                    "rendezvous_window_angle": 5,
                },
                "ascent_rendezvous_target": {},
                "ship": {
                    "altitude": 100,
                    "airspeed": 0,
                    "geoposition": {"lat": -56.3, "lng": -11.1},
                    "position": Vec(0, 1, 0),
                    "body": {"position": Vec(0, 0, 0)},
                    "control": {"mainthrottle": 0},
                },
                "throttle": 0,
                "positionat": lambda target, when: Vec(0, 1, 0),
                "flight_log_event": lambda *args: None,
                "flight_log_capture_rendezvous": lambda *args: None,
            }
        )
        runtime.load_source(RENDEZVOUS_WINDOW_SOURCE, "orbit-main-rendezvous-window")
        self.assertEqual(globals_.get_value("step"), "launch")
        self.assertEqual(globals_.get_value("t0"), -1)

        self.run_launch_tick(runtime, 0)
        self.assertEqual(globals_.get_value("takeoff_spool")["status"], "waiting")
        self.assertEqual(globals_.get_value("takeoff_spool")["reason"], "waiting_full_throttle")
        self.assertTrue(host.actions)
        self.assertTrue(all(name == "brakes" and state for name, state in host.actions))
        self.assertFalse(any(name == "brakes" and not state for name, state in host.actions))
        self.assertEqual(globals_.get_value("t0"), -1)

        # Raw main throttle stays at zero; the production helper reads the
        # distinct cooked lock. It releases on the first qualifying update.
        globals_.update({"throttle": 1})
        self.run_launch_tick(runtime, 0.02)
        self.assertEqual(globals_.get_value("takeoff_spool")["status"], "ready")
        self.assertEqual(globals_.get_value("t0"), 0.02)
        self.assertEqual(globals_.get_value("ship")["control"]["mainthrottle"], 0)
        self.assertEqual(globals_.get_value("throttle"), 1)
        self.assertEqual([value for name, value in host.actions if name == "brakes"].count(False), 1)

    def test_flight431_replays_actual_frames_through_production_gate_and_launch_block(self):
        at_90 = self.replay_recorded_launch(0.90)
        at_95 = self.replay_recorded_launch(0.95)

        release_90 = at_90["release_frame"]
        previous_90 = at_90["previous_frame"]
        self.assertTrue(
            all(
                frame["raw_mainthrottle_from_original_spool_log"] == 0
                and frame["flight_throttle_command"] == 1
                and frame["flight_throttle_actual"] == 1
                for frame in at_90["fixture"]["frames"]
            )
        )
        self.assertTrue(
            all(
                71.9 <= sample["available_kn"] <= 72.1
                for frame in at_90["fixture"]["frames"]
                for sample in frame["engines"].values()
            )
        )
        self.assertAlmostEqual(release_90["elapsed_seconds"], 12.46, places=2)
        self.assertAlmostEqual(previous_90["elapsed_seconds"], 11.4, places=1)
        self.assertTrue(
            all(
                sample["thrust_kn"] < 0.90 * sample["available_kn"]
                for sample in previous_90["engines"].values()
            )
        )
        self.assertTrue(
            all(
                sample["thrust_kn"] >= 0.90 * sample["available_kn"]
                for sample in release_90["engines"].values()
            )
        )
        self.assertEqual(release_90["raw_mainthrottle_from_original_spool_log"], 0)
        self.assertEqual(release_90["flight_throttle_command"], 1)
        self.assertEqual(release_90["flight_throttle_actual"], 1)
        self.assertEqual(at_90["globals"].get_value("t0"), release_90["elapsed_seconds"])
        self.assertEqual(at_90["globals"].get_value("takeoff_spool")["status"], "ready")
        self.assertEqual(
            [value for name, value in at_90["runtime"].host.actions if name == "brakes"].count(False),
            1,
        )

        release_95 = at_95["release_frame"]
        self.assertAlmostEqual(release_95["elapsed_seconds"], 15.04, places=2)
        self.assertTrue(
            all(
                sample["thrust_kn"] >= 0.95 * sample["available_kn"]
                for sample in release_95["engines"].values()
            )
        )

        fixture = at_90["fixture"]
        first_wait_frame = next(
            frame
            for frame in fixture["frames"]
            if frame["original_reason"] == "waiting_full_throttle"
        )
        timeout_frame = next(
            frame for frame in fixture["frames"] if frame["original_status"] == "timeout"
        )
        self.assertAlmostEqual(first_wait_frame["elapsed_seconds"], 15.04, places=2)
        self.assertEqual(timeout_frame["original_reason"], "waiting_full_throttle")
        evidence = {
            "session": fixture["session"],
            "method": "replayed recorded engine and throttle samples through the real kOS helper and Orbit Main launch block; no physics model or altered scheduler/tick settings",
            "production_ready_fraction": 0.90,
            "timeout_seconds": 30,
            "raw_mainthrottle": 0,
            "matched_flight_throttle_command": release_90["flight_throttle_command"],
            "matched_flight_throttle_actual": release_90["flight_throttle_actual"],
            "previous_90_frame_seconds": previous_90["elapsed_seconds"],
            "release_90": {
                "elapsed_seconds": release_90["elapsed_seconds"],
                "thrust_kn": [x["thrust_kn"] for x in release_90["engines"].values()],
                "available_kn": [x["available_kn"] for x in release_90["engines"].values()],
                "brakes_released": True,
            },
            "explicit_95_percent_comparison": {
                "elapsed_seconds": release_95["elapsed_seconds"],
                "thrust_kn": [x["thrust_kn"] for x in release_95["engines"].values()],
                "available_kn": [x["available_kn"] for x in release_95["engines"].values()],
                "production_configuration_changed": False,
            },
            "original_first_block": {
                "elapsed_seconds": first_wait_frame["elapsed_seconds"],
                "status": first_wait_frame["original_status"],
                "reason": first_wait_frame["original_reason"],
            },
            "original_terminal_failure": {
                "elapsed_seconds": timeout_frame["elapsed_seconds"],
                "status": timeout_frame["original_status"],
                "reason": timeout_frame["original_reason"],
            },
            "recorded_frames": len(fixture["frames"]),
        }
        results_dir = ROOT / "tools/pos_sim/results"
        results_dir.mkdir(parents=True, exist_ok=True)
        (results_dir / "harvester-431-final.json").write_text(
            json.dumps(evidence, indent=2) + "\n", encoding="utf-8"
        )
        (results_dir / "harvester-431-final.txt").write_text(
            "Flight 431 Harvester spool observer replay\n"
            f"Frames: {evidence['recorded_frames']}\n"
            "Production ready fraction: 90%; timeout: 30 s\n"
            "Recorded raw main throttle: 0; matched cooked command/actual: 1 / 1\n"
            f"First 90% qualifying frame and release: {release_90['elapsed_seconds']:.2f} s\n"
            f"Engine thrust at release (kN): {evidence['release_90']['thrust_kn']}\n"
            f"Engine available thrust at release (kN): {evidence['release_90']['available_kn']}\n"
            f"Explicit 95% comparison release: {release_95['elapsed_seconds']:.2f} s\n"
            f"Original first full-throttle block: {first_wait_frame['elapsed_seconds']:.2f} s, reason waiting_full_throttle\n"
            f"Original terminal failure: timeout at {timeout_frame['elapsed_seconds']:.2f} s, reason waiting_full_throttle\n"
            "Evidence is an observer replay through production source, not a dynamics simulation.\n",
            encoding="utf-8",
        )


class TakeoffSpoolLoggerIntegrationTest(unittest.TestCase):
    def make_logger(self, level):
        host = FixtureHost()
        runtime = ScriptRuntime(ROOT, host)
        source = FLIGHT_LOG.read_text(encoding="utf-8-sig")
        runtime.load_source(
            kos_function(source, "flight_log_takeoff_spool_observe"),
            "flight_log_takeoff_spool_observe.ks",
        )
        events = []
        state = {
            "status": "waiting",
            "reason": "checking_engines",
            "blocked_engine": "",
            "elapsed": 1.25,
            "throttle_actual": 1,
            "expected_ids": ["e1", "e2"],
            "config": spool_config(),
            "samples": {
                "e1": engine_sample(),
                "e2": engine_sample(thrust_kn=73, available_kn=75, thrust_limit=99.9),
            },
        }
        globals_ = runtime.globals
        globals_.update(
            {
                "pos_log_level": level,
                "time": {"seconds": 0},
                "flight_log_event": lambda name, detail: events.append((name, detail)),
            }
        )
        return runtime, state, events

    @staticmethod
    def call_logger(runtime, state, evidence, now):
        runtime.globals.get_value("time")["seconds"] = now
        runtime.globals.get_value("flight_log_takeoff_spool_observe")(state, evidence)

    def test_low_level_logs_transition_once_and_never_samples_same_state(self):
        runtime, state, events = self.make_logger(1)
        before = deepcopy(state)
        evidence = {"status": "", "reason": "", "blocked_engine": "", "next_sample": 0}

        self.call_logger(runtime, state, evidence, 0)
        self.assertEqual([name for name, _ in events], ["takeoff_spool_state"])
        detail = events[0][1]
        for sample_field in (
            "throttle_source=cooked_lock",
            "e1_thrust_kn=74",
            "e1_available_kn=74",
            "e1_ignition=True",
            "e1_mode=AirBreathing",
            "e2_thrust_kn=73",
            "e2_available_kn=75",
            "e2_limit=99.9",
        ):
            self.assertIn(sample_field, detail)
        for removed_field in (
            "stable_since",
            "stable_elapsed",
            "stable_s",
            "required_stable_s",
            "stability_fraction",
        ):
            self.assertNotIn(removed_field, detail)
        self.assertEqual(state, before, "logger must not mutate readiness/decision state")

        self.call_logger(runtime, state, evidence, 0.5)
        self.assertEqual(len(events), 1, "low level emits transitions without periodic samples")

    def test_medium_samples_at_one_hertz_and_high_at_five_hertz(self):
        for level, due in ((2, 1.0), (3, 0.2)):
            with self.subTest(level=level):
                runtime, state, events = self.make_logger(level)
                before = deepcopy(state)
                evidence = {"status": "", "reason": "", "blocked_engine": "", "next_sample": 0}
                self.call_logger(runtime, state, evidence, 0)
                self.assertEqual(
                    [name for name, _ in events],
                    ["takeoff_spool_state", "takeoff_spool_sample"],
                )
                self.call_logger(runtime, state, evidence, due - 0.001)
                self.assertEqual(len(events), 2)
                self.call_logger(runtime, state, evidence, due)
                self.assertEqual([name for name, _ in events].count("takeoff_spool_sample"), 2)
                self.assertEqual(state, before, "periodic observation must stay passive")
                for _, detail in events:
                    self.assertIn("throttle_source=cooked_lock", detail)
                    self.assertNotIn("stable_elapsed", detail)

    def test_off_level_returns_without_events_or_state_changes(self):
        runtime, state, events = self.make_logger(0)
        evidence = {"status": "", "reason": "", "blocked_engine": "", "next_sample": 0}
        before = deepcopy(state)
        evidence_before = deepcopy(evidence)

        self.call_logger(runtime, state, evidence, 0)

        self.assertEqual(events, [])
        self.assertEqual(state, before)
        self.assertEqual(evidence, evidence_before)


if __name__ == "__main__":
    unittest.main()
