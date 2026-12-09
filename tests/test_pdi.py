"""Numerical and integration-contract tests for the actual KerboScript source.

Run: python3 -m unittest discover -s tests -v
These tests exercise guidance with an independent RK4 flight model. They do
not model KSP colliders, wheel suspension, engine modules or the kOS VM.
"""
import math
from pathlib import Path
import unittest

from tools.pos_sim.kos_runtime import Runtime, Vec, angle, cross, dot

ROOT = Path(__file__).resolve().parents[1]
LIB = ROOT / 'Script/Libraries/Poseidon_SSTO/PDI'


def flight_step(r, v, mass, thrust, ve, direction, dt, mu):
    """Independent fourth-order dynamics, not the guidance's midpoint model."""
    def accel(pos, m): return pos*(-mu/pos.mag**3)+direction*(thrust/m)
    flow = thrust/ve
    a1 = accel(r, mass)
    v2 = v+a1*dt/2
    a2 = accel(r+v*dt/2, mass-flow*dt/2)
    v3 = v+a2*dt/2
    a3 = accel(r+v2*dt/2, mass-flow*dt/2)
    v4 = v+a3*dt
    a4 = accel(r+v3*dt, mass-flow*dt)
    return r+(v+2*v2+2*v3+v4)*dt/6, v+(a1+2*a2+2*a3+a4)*dt/6, mass-flow*dt


class PDITest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.kos = Runtime((LIB/'pdi_guidance.ks').read_text()+'\n'+(LIB/'pdi_terminal.ks').read_text())

    def setUp(self):
        self.config = self.kos.call('pdi_defaults')
        self.state = {'r': Vec(215000, 0, 0), 'v': Vec(-25, 530, 0), 'mass': 60, 'ut': 0}
        self.target = {'r': Vec(math.cos(math.radians(20)), math.sin(math.radians(20)), 0)*200500,
                       'omega': 0, 'ut': 0, 'vs': -3}
        self.vehicle = {'thrust': 240, 've': 800*9.80665, 'mu': 6.5138398e10, 'radius': 200000, 'reserve_mass': 45}

    def test_powered_endpoint_against_independent_integrator(self):
        solve = self.kos.call('pdi_solve', self.state, self.target, self.vehicle, self.config)
        self.assertTrue(solve['converged'], solve['reason'])
        r, v, mass = self.state['r'], self.state['v'], self.state['mass']
        n = 2000
        dt = solve['tgo']/n
        for i in range(n):
            direction = (solve['lambda']+solve['lambda_dot']*((i+0.5)*dt-solve['jol'])).normalized
            r, v, mass = flight_step(r, v, mass, self.vehicle['thrust']*solve['command_throttle'], self.vehicle['ve'], direction, dt, self.vehicle['mu'])
            self.assertGreater(r.mag-self.vehicle['radius'], 400)
        self.assertLess((r-self.target['r']).mag, 100)
        self.assertLess((v-self.target['r'].normalized*self.target['vs']).mag, 2)
        self.assertGreater(mass, self.vehicle['reserve_mass'])

    def test_rotating_target_uses_future_ground_velocity(self):
        target = dict(self.target, r=Vec(200500, 0, 0), omega=2*math.pi/40000)
        predicted = self.kos.call('pdi_target_at', target, 10000)
        self.assertLess((predicted['r']-Vec(0, 200500, 0)).mag, 1e-7)
        self.assertLess((predicted['v']-Vec(-target['omega']*200500, -3, 0)).mag, 1e-7)

    def test_coast_propagation_preserves_a_circular_orbit(self):
        radius = 215000
        velocity = math.sqrt(self.vehicle['mu']/radius)
        period = 2*math.pi*math.sqrt(radius**3/self.vehicle['mu'])
        propagated = self.kos.call('pdi_coast', Vec(radius, 0, 0), Vec(0, velocity, 0),
                                   period, self.vehicle['mu'], 400)
        self.assertLess((propagated['r']-Vec(radius, 0, 0)).mag, 0.1)
        self.assertLess((propagated['v']-Vec(0, velocity, 0)).mag, 0.001)

    def test_low_twr_allocates_vertical_force_before_lateral(self):
        command = self.kos.call('pdi_vertical_priority', Vec(1, 0, 0), Vec(1.7, 2.5, 0), 1.8, 25)
        self.assertAlmostEqual(command.x, 1.7)
        self.assertLessEqual(command.mag, 1.8+1e-12)
        self.assertLessEqual(angle(command, Vec(1, 0, 0)), 25+1e-9)

    def test_terminal_never_climbs_while_positioning(self):
        command = self.kos.call('pdi_terminal_command', Vec(0, 200, 0), Vec(0, 10, 0), Vec(1, 0, 0), 30, 1.63, 2, self.config)
        self.assertFalse(command['captured'])
        self.assertLessEqual(command['desired_vs'], 0)
        self.assertLessEqual(command['acceleration'].mag, 2+1e-12)
        self.assertGreaterEqual(command['acceleration'].x, 1.63)

    def test_terminal_descends_when_lateral_capture_stalls_at_capture_height(self):
        command = self.kos.call(
            'pdi_terminal_command', Vec(0, 20, 0), Vec(0, 0, 0),
            Vec(1, 0, 0), 30, 0.49, 2.58, self.config,
        )
        self.assertFalse(command['captured'])
        self.assertLess(command['hold_height'], self.config['capture_height'])
        self.assertTrue(command['descent_committed'])
        self.assertLess(command['desired_vs'], -0.12)

    def test_terminal_ground_commit_targets_controlled_descent(self):
        command = self.kos.call(
            'pdi_terminal_command', Vec(0, 4, 0), Vec(0, 2.2, 0),
            Vec(1, 0, 0), 1.5, 0.49, 2.58, self.config,
        )
        self.assertAlmostEqual(command['desired_vs'], -self.config['ground_commit_descent_speed'])
        gate = self.kos.call(
            'pdi_ground_commit_gate', 1.5, 2.2, -2.0, command['distance'], 1.0, self.config,
        )
        self.assertTrue(gate)
        self.assertFalse(self.kos.call(
            'pdi_ground_commit_gate', 1.5, 2.2, -3.2, command['distance'], 1.0, self.config,
        ))

    def test_terminal_final_descent_does_not_hover_for_lateral_precision(self):
        command = self.kos.call(
            'pdi_terminal_command', Vec(0, 30, 0), Vec(0, 1.5, 0),
            Vec(1, 0, 0), 10, 0.49, 2.58, self.config,
        )
        self.assertAlmostEqual(command['desired_vs'], -self.config['ground_commit_descent_speed'])
        self.assertTrue(self.kos.call(
            'pdi_ground_commit_gate', 1.5, 2.0, -2.0, 150, 1.0, self.config,
        ))

    def test_minmus_terminal_prioritizes_braking_then_uses_tilt_limited_authority(self):
        braking = self.kos.call(
            'pdi_terminal_command', Vec(-586, 200, 0), Vec(-8, 26, 0),
            Vec(1, 0, 0), 586, 0.49, 2.58, self.config,
        )
        braking_lateral = braking['acceleration']-Vec(1, 0, 0)*braking['acceleration'].x
        self.assertAlmostEqual(braking['acceleration'].x, 2.58)
        self.assertAlmostEqual(braking_lateral.mag, 0)

        command = self.kos.call(
            'pdi_terminal_command', Vec(-586, 200, 0), Vec(-3, 26, 0),
            Vec(1, 0, 0), 586, 0.49, 2.58, self.config,
        )
        lateral = command['acceleration']-Vec(1, 0, 0)*command['acceleration'].x
        self.assertGreaterEqual(command['acceleration'].x, 0.49)
        self.assertGreater(lateral.mag, 0.2)
        self.assertLessEqual(lateral.mag, 0.49*math.tan(math.radians(25))+1e-12)
        self.assertLessEqual(command['acceleration'].mag, 2.58+1e-12)

    def test_terminal_throttle_is_cut_while_thrust_direction_is_misaligned(self):
        throttle = lambda error: self.kos.call(
            'pdi_terminal_aligned_throttle', 0.8, error, self.config,
        )
        self.assertAlmostEqual(throttle(5), 0.8)
        self.assertAlmostEqual(throttle(47.5), 0.4)
        self.assertGreater(throttle(25), 0.6)
        self.assertEqual(throttle(90), 0)
        self.assertEqual(throttle(120), 0)

    def test_flip_requires_slow_level_capture_even_with_tail_contact(self):
        gate = lambda h, hs, vs, distance, tilt, rate, landed: self.kos.call('pdi_flip_gate', h, hs, vs, distance, tilt, rate, landed, self.config)
        self.assertTrue(gate(0.3, 0.1, -0.1, 1, 1, 0.1, False))
        self.assertTrue(gate(0, 0, 0, 1, 1, 0.1, True))
        self.assertFalse(gate(0, 4, 0, 1, 1, 0.1, True))
        self.assertFalse(gate(0.3, 0, -2, 1, 1, 0.1, False))
        self.assertFalse(gate(5, 0, 0, 1, 1, 0.1, False))
        self.assertFalse(gate(0.3, 0, 0, 100, 1, 0.1, False))
        self.assertFalse(gate(0.3, 0, 0, 1, 30, 0.1, False))

    def test_fuel_reserve_and_singular_geometry_fail_closed(self):
        vehicle = dict(self.vehicle, reserve_mass=59.9)
        solve = self.kos.call('pdi_solve', self.state, self.target, vehicle, self.config)
        self.assertFalse(solve['valid'])
        self.assertEqual(solve['reason'], 'fuel_reserve')
        target = dict(self.target, r=self.state['r'].normalized*200500)
        solve = self.kos.call('pdi_solve', self.state, target, self.vehicle, self.config)
        self.assertFalse(solve['valid'])
        self.assertEqual(solve['reason'], 'terminal_geometry')

    def test_iteration_limit_is_not_convergence(self):
        config = dict(self.config, planning_iterations=2)
        solve = self.kos.call('pdi_solve', self.state, self.target, self.vehicle, config)
        self.assertFalse(solve['converged'])
        self.assertEqual(solve['reason'], 'iteration_limit')
        self.assertEqual(solve['iterations'], 2)

    def test_closed_loop_reaches_terminal_capture_with_rotating_site(self):
        target = dict(self.target, omega=2*math.pi/138984.38)
        solve = self.kos.call('pdi_solve', self.state, target, self.vehicle, self.config)
        self.assertTrue(solve['converged'], solve['reason'])
        r, v, mass = self.state['r'], self.state['v'], self.state['mass']
        t = 0
        dt = 0.5
        command = {'ut': 0, 'lambda': solve['lambda'], 'lambda_dot': solve['lambda_dot'],
                   'jol': solve['jol'], 'tgo': solve['tgo'], 'throttle': solve['command_throttle']}
        for _ in range(1600):
            theta = target['omega']*t
            site = Vec(target['r'].x*math.cos(theta)-target['r'].y*math.sin(theta),
                       target['r'].x*math.sin(theta)+target['r'].y*math.cos(theta), 0)
            ground_velocity = cross(Vec(0, 0, target['omega']), r)
            surface_v = v-ground_velocity
            offset = site-r
            horizontal_offset = offset-r.normalized*dot(offset, r.normalized)
            if r.mag-200000 < 800 and horizontal_offset.mag < 200 and surface_v.mag < 30:
                break
            state = {'r': r, 'v': v, 'mass': mass, 'ut': t}
            prediction = self.kos.call('pdi_command_predict', state, self.vehicle, command, 64)
            self.assertTrue(prediction['valid'])
            arrival = self.kos.call('pdi_target_at', target, t+command['tgo']-(t-command['ut']))
            self.assertLess((prediction['r']-arrival['r']).mag, 250)
            self.assertLess((prediction['v']-arrival['v']).mag, 2)
            direction = (command['lambda']+command['lambda_dot']*(t-command['jol'])).normalized
            r, v, mass = flight_step(r, v, mass, self.vehicle['thrust']*command['throttle'], self.vehicle['ve'], direction, dt, self.vehicle['mu'])
            self.assertGreater(r.mag-200000, 300)
            t += dt
        else:
            self.fail('Did not enter terminal capture')
        self.assertGreater(mass, self.vehicle['reserve_mass'])


if __name__ == '__main__': unittest.main()
