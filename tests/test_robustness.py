"""Regression coverage for POS5 robustness inputs and evidence handling."""
import json
import math
from pathlib import Path
import tempfile
import unittest

from tools.pos_sim.craft import STOCK_RESOURCE_DENSITIES_T_PER_UNIT
from tools.pos_sim.physics import FlightCommand
from tools.pos_sim.math3d import Vec
from tools.pos_sim.scenarios import REPOSITORY_ROOT
from tools.pos_sim.pos5_conditions import ConstantElevationTerrain, Pos5Conditions
from tools.pos_sim.pos5_host import Pos5Host
from tools.pos_sim.robustness import (BASE_FUEL, BASE_MASS, BASE_OXIDIZER,
    CampaignCase, CampaignWallTimeout, clean_json, make_cases, summarize, write_report)
from tools.pos_sim.scenarios import minmus_pos5


class RobustnessInputsTest(unittest.TestCase):
    def test_case_validation_rejects_unsafe_and_malformed_inputs(self):
        for kwargs in ({'name':'Bad'}, {'name':'above','orbit_altitude_m':0},
                       {'name':'fuel','fuel_fraction':1.01}, {'name':'mass','payload_delta_t':-1000},
                       {'name':'nan','payload_delta_t':float('nan')}):
            with self.subTest(kwargs=kwargs), self.assertRaises((ValueError, TypeError)):
                CampaignCase(**kwargs)

    def test_resource_mass_reconciles_against_fixed_nonfuel_mass(self):
        case = CampaignCase('half', fuel_fraction=.5, payload_delta_t=2)
        kw = case.scenario_kwargs()
        lf = STOCK_RESOURCE_DENSITIES_T_PER_UNIT['LiquidFuel']
        ox = STOCK_RESOURCE_DENSITIES_T_PER_UNIT['Oxidizer']
        self.assertAlmostEqual(kw['mass_t'], kw['dry_mass_t'] + kw['liquid_fuel_units']*lf)
        self.assertAlmostEqual(kw['dry_mass_t'], BASE_MASS-BASE_FUEL*lf+2)
        self.assertEqual(kw['oxidizer_units'], BASE_OXIDIZER)
        self.assertEqual(kw['ipu'], 2000); self.assertEqual(kw['dt'], .02)

    def test_random_cases_are_seeded(self):
        self.assertEqual(make_cases(random_cases=5, seed=19), make_cases(random_cases=5, seed=19))
        self.assertNotEqual(make_cases(random_cases=5, seed=19), make_cases(random_cases=5, seed=20))

    def test_outcomes_distinguish_timeout_runtime_abort_and_impact(self):
        for raw, expected in [({'runtime_error':'CampaignWallTimeout: x'},'timeout'),
            ({'runtime_error':'ValueError: x'},'runtime_error'), ({'execution_complete':True},'mission_abort'),
            ({'crashed':True,'last_contact':{'x':1}},'impact')]:
            self.assertEqual(summarize(raw, [], [])['outcome'], expected)

    def test_json_html_escaping_and_nonfinite_values(self):
        self.assertEqual(clean_json({'x':math.inf}), {'x':None})
        with tempfile.TemporaryDirectory() as tmp:
            report={'results':[{'case':{'name':'x','description':'<script>x</script>'},'outcome':'landed',
                'raw':{'final_ut':1,'reason':'<img>'},'last_contact':None}],
                'outcome_counts':{'landed':1},'model_limits':[],'provenance':{'fingerprint':'abc'}}
            write_report(Path(tmp),report)
            content=(Path(tmp)/'report.html').read_text()
            self.assertNotIn('<script>',content); self.assertNotIn('<img>',content)

    def test_partial_timeout_evidence_from_real_subprocess(self):
        from tools.pos_sim.robustness import run_case, provenance, read_csv
        with tempfile.TemporaryDirectory() as tmp:
            result = run_case(CampaignCase('timeout'), tmp, provenance(), 1.0)
            self.assertEqual(result['outcome'], 'timeout', result)
            self.assertIn('CampaignWallTimeout', result['raw']['runtime_error'])
            folder = Path(tmp) / 'timeout'
            self.assertGreater(len(read_csv(folder / 'flight.csv')), 0)
            self.assertEqual(read_csv(folder / 'events.csv')[-1]['event'], 'sim_execution_error')
            self.assertGreater(result['raw']['guidance_opcodes'], 0)

    def test_host_default_and_perturbed_engine_capacity_and_terrain(self):
        from tools.pos_sim.scenarios import REPOSITORY_ROOT
        baseline=Pos5Host(REPOSITORY_ROOT)
        default=Pos5Host(REPOSITORY_ROOT,conditions=Pos5Conditions())
        self.assertEqual(baseline.vehicle.thrust_kn, default.vehicle.thrust_kn)
        stressed=Pos5Host(REPOSITORY_ROOT,conditions=Pos5Conditions(thrust_scale=.5,terrain_height_m=1234))
        self.assertAlmostEqual(stressed.vehicle.thrust_kn, baseline.vehicle.thrust_kn*.5)
        self.assertEqual(stressed.simulator.terrain.elevation(0,0),1234)
        self.assertEqual(ConstantElevationTerrain(1234).elevation(40,80),1234)

    def test_interrupted_execution_keeps_scheduler_profile(self):
        # Mission timeout still captures actual profile counters instead of zeros.
        raw=minmus_pos5(conditions=Pos5Conditions(maximum_simulation_time_s=.04))
        self.assertGreater(raw['guidance_opcodes'],0)
        self.assertGreater(raw['guidance_physics_ticks'],0)

    def test_thrust_and_wheel_perturbations_reach_independent_physics(self):
        base = Pos5Host(REPOSITORY_ROOT)
        stressed = Pos5Host(REPOSITORY_ROOT, conditions=Pos5Conditions(thrust_scale=.5, wheel_torque_scale=.25))
        base.nervs_on(); stressed.nervs_on()
        self.assertAlmostEqual(stressed.ship.availablethrust, base.ship.availablethrust * .5)
        fuel_before = base.state.liquid_fuel_t
        command = FlightCommand(1, Vec(1, 0, 0))
        full = base.simulator.step(base.state, command)
        reduced = stressed.simulator.step(stressed.state, command)
        self.assertAlmostEqual(reduced.thrust_force.mag, full.thrust_force.mag * .5)
        self.assertAlmostEqual(fuel_before - stressed.state.liquid_fuel_t,
                               (fuel_before - base.state.liquid_fuel_t) * .5)
        self.assertAlmostEqual(stressed.state.angular_velocity.mag, base.state.angular_velocity.mag * .25)

    def test_synthetic_terrain_is_shared_by_navigation_and_collision(self):
        host = Pos5Host(REPOSITORY_ROOT, conditions=Pos5Conditions(terrain_height_m=1234))
        self.assertEqual(host.latlng(0, 0).terrainheight, 1234)
        host.state.position = Vec(host.body.radius + 1234.01, 0, 0)
        host.state.velocity = Vec(-12, 0, 0)
        with self.assertRaisesRegex(RuntimeError, 'terrain impact'):
            host.physics_tick(.02)
        self.assertTrue(host.state.crashed)
        self.assertAlmostEqual(host.state.position.mag, host.body.radius + 1234)

    def test_impact_evidence_keeps_preclamp_velocity(self):
        host = Pos5Host(REPOSITORY_ROOT)
        host.state.position = Vec(host.body.radius + .01, 0, 0)
        host.state.velocity = Vec(-12, 0, 0)
        with self.assertRaisesRegex(RuntimeError, 'terrain impact'):
            host.physics_tick(.02)
        self.assertLess(host.simulator.last_contact['vertical_speed_m_s'], -12)
        self.assertAlmostEqual(host.ship.verticalspeed, 0)
        contact = next(event for event in host.events if event['event'] == 'sim_first_contact')
        from tools.pos_sim.robustness import detail_fields
        self.assertLess(float(detail_fields(contact)['vertical_speed_m_s']), -12)

    def test_resume_reuses_matching_evidence_and_rejects_changed_inputs(self):
        from tools.pos_sim.robustness import run_case, provenance
        with tempfile.TemporaryDirectory() as tmp:
            case = CampaignCase('short', conditions=Pos5Conditions(maximum_simulation_time_s=.04))
            origin = provenance()
            first = run_case(case, tmp, origin, 10)
            second = run_case(case, tmp, origin, 10, resume=True)
            self.assertEqual(first, second)
            for changed_origin, timeout in ((dict(fingerprint='changed'), 10), (origin, 11)):
                with self.assertRaisesRegex(ValueError, 'changed'):
                    run_case(case, tmp, changed_origin, timeout, resume=True)
            with self.assertRaisesRegex(ValueError, 'already exists'):
                run_case(case, tmp, origin, 10)

    def test_warning_is_not_failure_and_contact_is_not_unsafe_by_itself(self):
        events = [dict(ut=1, event='pdi_live_reseed', detail='reason=iteration_limit'),
                  dict(ut=2, event='sim_safety_violation', detail='violation=terrain_contact'),
                  dict(ut=3, event='vacuum_landing_complete', detail='success=True|reason=ok')]
        result = summarize(dict(passed=True, landed=True, safety_violations=['terrain_contact']), [], events)
        self.assertEqual(result['outcome'], 'landed')
        self.assertIsNone(result['first_failure'])
        self.assertEqual(result['first_warning']['ut'], 1)
        self.assertEqual(summarize(dict(passed=True), [], [])['outcome'], 'mission_complete')

    def test_ground_boundary_stops_observation_without_claiming_landing(self):
        from tools.pos_sim.pos5_conditions import ModelBoundaryReached
        from tools.pos_sim.math3d import cross
        host = Pos5Host(REPOSITORY_ROOT, conditions=Pos5Conditions(post_contact_observation_s=.04))
        host._phase = lambda: 'vacuum_pitch_over'
        host.state.position = Vec(host.body.radius + .001, 0, 0)
        host.state.velocity = cross(host.body.angular_velocity, host.state.position) + Vec(-.2, .86, 0)
        with self.assertRaises(ModelBoundaryReached):
            for _ in range(6):
                host.physics_tick(.02)
        self.assertFalse(host.state.landed)
        self.assertFalse(host.state.crashed)
        self.assertEqual(host.events[-1]['event'], 'sim_model_boundary')
        raw = dict(runtime_error='ModelBoundaryReached: unresolved ground motion')
        summary = summarize(raw, [], [dict(ut=1, event='sim_execution_error', detail=raw['runtime_error'])])
        self.assertEqual(summary['outcome'], 'model_boundary')
        self.assertIsNone(summary['first_failure'])

    def test_command_health_excludes_cached_post_pdi_samples(self):
        samples = [dict(phase='vacuum_pdi', pdi_command_valid='True', pdi_command_age_s='1.2'),
                   dict(phase='vacuum_pitch_over', pdi_command_valid='False', pdi_command_age_s='99')]
        health = summarize({}, samples, [])['command_health']
        self.assertEqual(health['sampled_valid'], 1)
        self.assertEqual(health['sampled_invalid'], 0)
        self.assertEqual(health['maximum_observed_command_age_s'], 1.2)

    def test_early_mission_abort_is_not_an_incomplete_harness_run(self):
        events = [dict(ut=1, event='vacuum_landing_complete', detail='success=False|reason=no_available_thrust')]
        summary = summarize(dict(execution_complete=False), [], events)
        self.assertEqual(summary['outcome'], 'mission_abort')
        self.assertEqual(summary['first_failure'], events[0])

    def test_no_fuel_executes_real_safety_abort_with_initial_warp_zero(self):
        from tools.pos_sim.robustness import read_csv
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            raw = minmus_pos5(**CampaignCase('no-fuel', fuel_fraction=0).scenario_kwargs(),
                              trace_path=folder/'flight.csv', events_path=folder/'events.csv')
            self.assertEqual(raw['runtime_error'], '')
            self.assertFalse(raw['landing_success'])
            self.assertEqual(raw['reason'], 'insufficient_nerv_thrust_or_fuel_reserve')
            summary = summarize(raw, read_csv(folder/'flight.csv'), read_csv(folder/'events.csv'))
            self.assertEqual(summary['outcome'], 'mission_abort')
            self.assertEqual(summary['first_failure']['event'], 'vacuum_landing_complete')


if __name__ == '__main__': unittest.main()
