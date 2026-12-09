"""Execute onboard route energy maths against independent work/energy cases."""
import math
import unittest

from test_approach_speed import function_source, craft_config
from tools.pos_sim.kos_runtime import Runtime


class TerminalEnergyTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.kos = Runtime('\n'.join(function_source(name) for name in (
            'terminal_energy_budget', 'terminal_energy_turn_work', 'terminal_energy_current_turn',
            'terminal_turn_pitch_limit',
            'terminal_fast_turn_command',
            'terminal_energy_loss_filter', 'terminal_energy_brake_margin', 'terminal_energy_throttle',
            'terminal_brake_decision', 'approach_brake_band',
        )))
        cls.config = craft_config('TerminalRoute')
        cls.energy = cls.config['EnergyPlan']

    def budget(self, distance=60000, final_distance=14000, capture=3600,
               speed=132, loss=.22, turns=0):
        return self.kos.call('terminal_energy_budget', distance, final_distance,
            capture, speed, 9.81, loss, turns, self.energy)

    def test_drag_work_matches_independent_force_integral_and_mass_cancels(self):
        for mass in (24000, 36000, 50000):
            drag_force = .22 * mass * 9.81
            physical_work = drag_force * 46000
            required_joules = mass * 9.81 * 3600 + .5 * mass * 132**2 + physical_work
            self.assertAlmostEqual(self.budget()['required'], required_joules/(mass*9.81))

    def test_longer_circuit_pays_drag_instead_of_steep_profile_extension(self):
        delta = self.budget(distance=70000)['required']-self.budget()['required']
        self.assertAlmostEqual(delta, 2200)
        self.assertNotAlmostEqual(delta, math.tan(math.radians(15))*10000)
        self.assertGreater(self.budget()['reserve'], 0)

    def test_final_capture_is_continuous_and_reserve_does_not_request_thrust(self):
        at_fix = self.budget(distance=14000)
        before = self.budget(distance=14000.01)
        self.assertAlmostEqual(before['required']-at_fix['required'], .0022)
        self.assertEqual(at_fix['drag_work'], 0)
        self.assertEqual(at_fix['reserve'], 0)
        changed = dict(self.energy, loss_uncertainty=.1)
        extra_reserve = self.kos.call('terminal_energy_budget',60000,14000,3600,132,9.81,.22,0,changed)
        self.assertEqual(extra_reserve['required'],self.budget()['required'])
        self.assertGreater(extra_reserve['reserve'],self.budget()['reserve'])

    def test_turn_allowance_accounts_for_speed_and_heading(self):
        def turn(angle, speed):
            return self.kos.call('terminal_energy_turn_work',angle,speed,9.81,.22,self.energy)
        self.assertEqual(turn(0,200),0)
        self.assertAlmostEqual(turn(-90,200),turn(90,200))
        self.assertAlmostEqual(turn(90,200),4*turn(90,100))
        self.assertGreater(turn(180,200),turn(90,200))
        self.assertGreater(turn(90,200),0)

    def test_current_turn_reserves_extra_arc_without_charging_straight_route_twice(self):
        def forecast(distance,angle,speed=500,bank=50):
            return self.kos.call('terminal_energy_current_turn',distance,angle,speed,bank,9.81,.22,self.energy)
        self.assertEqual(forecast(10000,0)['reserve'],0)
        self.assertEqual(forecast(10000,10)['reserve'],0)
        right=forecast(10000,90)
        self.assertAlmostEqual(right['reserve'],forecast(10000,-90)['reserve'])
        self.assertGreater(right['reserve'],0)
        self.assertLessEqual(right['extra_distance'],self.energy['turn_reserve_max_distance'])
        self.assertAlmostEqual(right['reserve'],right['extra_distance']*.22)
        self.assertGreater(forecast(10000,90,500)['reserve'],forecast(10000,90,250)['reserve'])

    def test_below_glideslope_turn_caps_pitch_bias_both_directions(self):
        def limit(raw,commanded_bank=50,actual_bank=0,gs_alt=22000,altitude=19000):
            return self.kos.call('terminal_turn_pitch_limit',raw,commanded_bank,
                actual_bank,gs_alt,altitude,self.config)
        self.assertEqual(limit(20),{'command':5,'active':True})
        self.assertEqual(limit(-20),{'command':-5,'active':True})
        self.assertEqual(limit(3),{'command':3,'active':True})
        self.assertEqual(limit(20,commanded_bank=0,actual_bank=45)['command'],5)
        self.assertEqual(limit(20,commanded_bank=0,actual_bank=0),
            {'command':20,'active':False})
        self.assertEqual(limit(20,gs_alt=19000),{'command':20,'active':False})
        self.assertEqual(limit(20,gs_alt=18000),{'command':20,'active':False})

    def test_large_fast_turn_uses_more_bank_only_below_glideslope(self):
        def command(bank,speed=500,gs_alt=22000,altitude=19000):
            return self.kos.call('terminal_fast_turn_command',bank,speed,
                gs_alt,altitude,self.config)
        self.assertEqual(command(-50),{'command':-60,'active':True})
        self.assertEqual(command(50),{'command':60,'active':True})
        self.assertEqual(command(40),{'command':48,'active':True})
        self.assertEqual(command(39),{'command':39,'active':False})
        self.assertEqual(command(-50,speed=299),{'command':-50,'active':False})
        self.assertEqual(command(-50,gs_alt=19000),{'command':-50,'active':False})

    def test_only_valid_clean_glides_update_loss_estimate(self):
        def learn(delta=-30, distance=100, dt=1, eligible=True):
            return self.kos.call('terminal_energy_loss_filter',.22,delta,distance,dt,eligible,self.energy)
        self.assertGreater(learn(),.22)
        self.assertLess(learn(),.3)
        for kwargs in ({'eligible':False},{'distance':0},{'dt':0},{'delta':30},{'delta':-1000}):
            self.assertEqual(learn(**kwargs),.22)

    def test_release_before_deficit_despite_positive_current_margin(self):
        forecast = self.kos.call('terminal_energy_brake_margin',400,100,-80,self.energy)
        self.assertLess(forecast,0)
        for approach_active in (True,False):
            decision = self.kos.call('terminal_brake_decision',True,'final',approach_active,150,400,self.config,forecast)
            self.assertFalse(decision['command'])
            self.assertEqual(decision['reason'],'route_reserve')
        # Future gains are not banked before they happen.
        self.assertEqual(self.kos.call('terminal_energy_brake_margin',400,100,80,self.energy),300)

    def test_brake_hysteresis_prevents_threshold_chatter(self):
        state = False
        switches = 0
        for margin in (149,151,149,151,100,51,49,51,100,149):
            result = self.kos.call('terminal_brake_decision',state,'base',False,180,500,self.config,margin)
            switches += state != result['command']
            state = result['command']
        self.assertEqual(switches,2)

    def test_safety_release_and_final_speed_band_are_preserved(self):
        for phase,speed,energy in [('go_around',180,500),('final',119,500),('base',180,-221)]:
            self.assertFalse(self.kos.call('terminal_brake_decision',True,phase,False,speed,energy,self.config,1000)['command'])
        self.assertTrue(self.kos.call('terminal_brake_decision',False,'final',True,131,500,self.config,100)['command'])
        self.assertFalse(self.kos.call('terminal_brake_decision',True,'final',True,125,500,self.config,100)['command'])

    def test_thrust_only_recovers_nominal_deficit_or_speed_floor(self):
        def assist(margin,speed):
            return self.kos.call('terminal_energy_throttle',margin,speed,self.config)
        self.assertEqual(assist(0,132)['command'],0)
        self.assertEqual(assist(-220,132)['command'],0)
        self.assertAlmostEqual(assist(-520,132)['command'],.5)
        self.assertAlmostEqual(assist(1000,110)['command'],.4)
        self.assertEqual(assist(-10000,100)['command'],.7)

    def test_math_fits_standard_scheduler_budget(self):
        _, profile = self.kos.call_timed('terminal_energy_budget',60000,14000,3600,132,9.81,.22,400,self.energy,ipu=2000,tick_seconds=.02)
        self.assertLess(profile.total_opcodes,2000)


class TerminalEnergyIntegrationTest(unittest.TestCase):
    def setUp(self):
        from tools.pos_sim.terminal_energy_replay import EnergyReplay
        self.host = EnergyReplay()
        self.row = dict(latitude=0,longitude=-4,runway_start_latitude=0,runway_start_longitude=0,
            runway_heading=90,runway_altitude=72,altitude=10000,airspeed=200,vertical_speed=-30,
            thrust=0,ut=0,throttle_actual=0,terminal_airbrake='False',terminal_gear='False',
            terminal_runway_heading_error=0,roll=0,aoa_actual=10)
        self.host.set_row(self.row)
        # These tests isolate turn-force sampling from the approach planner;
        # the replay's default FAR force is not a physical landing model.
        self.host.kos.globals['addons'] = {'available':lambda name:False,'far':{}}
        self.route = self.host.call('terminal_route_init')

    def test_real_route_update_and_turn_plan_execute_with_standard_ipu(self):
        from tools.pos_sim.kos_runtime import OpcodeScheduler
        self.host.kos.scheduler = OpcodeScheduler(ipu=2000,tick_seconds=.02)
        self.host.call('terminal_route_update',self.route)
        self.assertTrue(math.isfinite(self.route['energy_margin']))
        self.assertIn('energy_brake_margin',self.host.kos.globals.get_value('terminal_route_debug'))
        self.assertGreater(self.host.kos.scheduler.total,0)
        # This includes the real update and navigation callbacks, not physics.
        self.assertLess(self.host.kos.scheduler.total,12000)

    def test_real_turn_lookup_matches_far_grid_at_several_conditions(self):
        import csv
        from pathlib import Path
        from tools.pos_sim.math3d import Vec
        source = Path(__file__).resolve().parents[1]/'Script/POS_calibration/far.csv'
        if not source.exists():
            self.skipTest('local FAR calibration export is unavailable')
        cases = {(14000,300,12,30),(21000,500,16,45),(28000,750,20,60)}
        found = {}
        with source.open(newline='',encoding='utf-8-sig') as stream:
            for row in csv.DictReader(stream):
                if row['body'] == 'Kerbin' and row['craft_name'] == 'Poseidon SSTO Block 2.5' and row['configuration'] == 'clean':
                    key = tuple(int(float(row[name])) for name in ('altitude_m','speed_mps','aoa_deg','bank_deg'))
                    if key in cases:
                        found[key] = row
        self.assertEqual(set(found),cases)
        for (altitude,speed,aoa,bank),row in found.items():
            with self.subTest(altitude=altitude,speed=speed,aoa=aoa,bank=bank):
                right,top,forward = (float(row[name]) for name in
                    ('force_right_kn','force_top_kn','force_forward_kn'))
                gravity = 3.5316e12/600000**2
                sample = self.host.call('terminal_turn_force_metrics',
                    Vec(right,top,forward),Vec(1,0,0),Vec(0,1,0),Vec(0,0,1),
                    aoa,bank,speed,gravity)
                beta,alpha = math.radians(bank),math.radians(aoa)
                lateral = -(right*math.cos(beta)+top*math.sin(beta))
                drag = -(forward*math.cos(alpha)+(-top*math.cos(beta)+right*math.sin(beta))*math.sin(alpha))
                self.assertAlmostEqual(sample['signed_rate_mass'],lateral*180/math.pi/speed,delta=.0002)
                self.assertAlmostEqual(sample['rate_mass'],abs(lateral)*180/math.pi/speed,delta=.0002)
                self.assertAlmostEqual(sample['loss_mass'],drag/gravity,delta=.0002)

    def test_turn_choice_uses_reachable_radius_and_more_authority_when_needed(self):
        energy = self.host.kos.globals.get_value('aves')['TerminalRoute']['EnergyPlan']
        self.row.update(altitude=17000,airspeed=500)
        self.host.set_row(self.row)
        for index in range(3):
            self.row.update(ut=index*.02)
            self.host.set_row(self.row)
            self.host.call('terminal_route_refresh_turn_forces',self.route,energy)
            if index == 0:
                self.host.call('terminal_route_refresh_turn_forces',self.route,energy)
                self.assertEqual(self.host.far_calls,3)
        self.assertTrue(self.route['turn_force_valid'])
        self.assertEqual(self.host.far_calls,9)
        self.assertEqual(self.route['turn_force_pending_index'],-1)
        for index,(sample_altitude,sample_velocity) in enumerate(self.host.far_samples):
            aoa=12+4*(index//3)
            bank=30+15*(index%3)
            self.assertEqual(sample_altitude,17000)
            self.assertAlmostEqual(sample_velocity.mag,500,delta=.00001)
            # POS_Calibrate's vessel frame has forward +Z, right +X,
            # and pitch axis -Y in this hosted orientation.
            self.assertAlmostEqual(sample_velocity.x,500*math.sin(math.radians(aoa))*math.sin(math.radians(bank)),delta=.00001)
            self.assertAlmostEqual(sample_velocity.y,-500*math.sin(math.radians(aoa))*math.cos(math.radians(bank)),delta=.00001)
            self.assertAlmostEqual(sample_velocity.z,500*math.cos(math.radians(aoa)),delta=.00001)
        self.host.call('terminal_route_refresh_turn_forces',self.route,energy)
        self.assertEqual(self.host.far_calls,9)
        self.row.update(ut=2.1)
        self.host.set_row(self.row)
        self.host.call('terminal_route_refresh_turn_forces',self.route,energy)
        self.assertEqual(self.host.far_calls,12)
        self.assertTrue(self.route['turn_force_valid'])
        self.host.kos.globals['brakes']=True
        self.host.call('terminal_route_refresh_turn_forces',self.route,energy)
        self.assertTrue(self.route['turn_force_valid'])
        self.assertTrue(self.route['turn_force_config_refresh'])
        self.assertEqual(self.route['turn_force_pending_index'],-1)
        self.assertEqual(self.host.far_calls,12)
        self.row.update(ut=2.6)
        self.host.set_row(self.row)
        self.host.kos.globals['brakes']=True
        self.host.call('terminal_route_refresh_turn_forces',self.route,energy)
        self.assertEqual(self.host.far_calls,12)
        self.assertTrue(self.route['turn_force_valid'])
        self.row.update(ut=4.2)
        self.host.set_row(self.row)
        self.host.kos.globals['brakes']=True
        self.host.call('terminal_route_refresh_turn_forces',self.route,energy)
        self.assertEqual(self.host.far_calls,15)
        self.assertTrue(self.route['turn_force_valid'])
        for sample_time in (4.4,4.6):
            self.row.update(ut=sample_time)
            self.host.set_row(self.row)
            self.host.kos.globals['brakes']=True
            self.host.call('terminal_route_refresh_turn_forces',self.route,energy)
        self.assertEqual(self.host.far_calls,21)
        self.assertFalse(self.route['turn_force_config_refresh'])
        self.assertTrue(self.route['turn_force_valid'])
        self.assertTrue(any(name=='terminal_turn_far_refresh' and
            'reason=configuration_change' in detail for name,detail in self.host.events))
        self.row.update(ut=4.8,terminal_airbrake='False')
        self.host.set_row(self.row)
        self.host.call('terminal_route_refresh_turn_forces',self.route,energy)
        self.assertTrue(self.route['turn_force_valid'])
        self.assertTrue(self.route['turn_force_config_refresh'])
        self.assertEqual(self.host.far_calls,21)
        self.assertEqual(len([name for name,detail in self.host.events
            if name=='terminal_turn_far_refresh']),2)
        self.assertTrue(any('from_brakes=True|to_brakes=False' in detail
            for name,detail in self.host.events if name=='terminal_turn_far_refresh'))
        rates,losses=self.route['turn_force_rates'],self.route['turn_force_losses']
        loose = self.host.call('terminal_turn_choice',rates,losses,500,37,100000,90,-1,energy)
        tight = self.host.call('terminal_turn_choice',rates,losses,500,37,50000,90,-1,energy)
        self.assertTrue(loose['valid'] and tight['valid'])
        self.assertLessEqual(loose['radius'],loose['required_radius'])
        self.assertLessEqual(tight['radius'],loose['radius'])
        self.assertLessEqual(tight['aoa'],20)
        self.assertLessEqual(tight['bank'],60)

    def test_route_uses_live_far_turn_and_falls_back_when_far_is_unavailable(self):
        self.row.update(altitude=17000,airspeed=500,terminal_runway_heading_error=90)
        self.host.set_row(self.row)
        self.route['phase']='reposition'
        turn_target={'lat':0,'lng':0}
        for index in range(3):
            self.row.update(ut=index*.02)
            self.host.set_row(self.row)
            self.host.call('terminal_route_choose_turn',self.route,turn_target,80000)
        self.assertTrue(self.route['turn_model_valid'])
        self.assertIn(self.route['turn_model_aoa'],(12,16,20))
        self.assertIn(self.route['turn_model_bank'],(30,45,60))
        self.assertGreater(self.route['turn_model_rate'],0)
        self.assertGreater(self.route['turn_model_loss'],0)
        choice_time=self.route['turn_choice_time']
        self.row.update(ut=.06)
        self.host.set_row(self.row)
        self.host.call('terminal_route_choose_turn',self.route,turn_target,80000)
        self.assertEqual(self.route['turn_choice_time'],choice_time)
        self.row.update(ut=.6)
        self.host.set_row(self.row)
        self.host.call('terminal_route_choose_turn',self.route,turn_target,80000)
        self.assertEqual(self.route['turn_choice_time'],.6)
        self.assertEqual(self.host.far_calls,9)
        self.row.update(ut=.8,terminal_airbrake='True')
        self.host.set_row(self.row)
        self.host.call('terminal_route_choose_turn',self.route,turn_target,80000)
        self.assertTrue(self.route['turn_model_valid'])
        self.assertTrue(self.route['turn_force_config_refresh'])
        self.assertFalse(any(name=='terminal_turn_model' and 'mode=-1' in detail
            for name,detail in self.host.events))
        self.host.kos.globals['addons']={'available':lambda name:False}
        self.host.call('terminal_route_choose_turn',self.route,turn_target,80000)
        self.assertFalse(self.route['turn_model_valid'])
        self.assertEqual(self.route['turn_model_mode'],-1)

    def test_live_far_turn_can_sample_beyond_old_table_speed_limit(self):
        self.row.update(altitude=30000,airspeed=1800,terminal_runway_heading_error=90)
        self.route['phase']='reposition'
        for index in range(3):
            self.row.update(ut=index*.02)
            self.host.set_row(self.row)
            self.host.call('terminal_route_choose_turn',self.route,{'lat':0,'lng':0},80000)
        self.assertEqual(self.host.far_calls,9)
        self.assertTrue(self.route['turn_model_valid'])

    def test_negative_far_turn_rates_still_select_mode_and_log_sign(self):
        from tools.pos_sim.math3d import Vec
        self.host.far_force = lambda sample_altitude,sample_velocity: Vec(100,100,-100)
        self.row.update(altitude=17000,airspeed=500,terminal_runway_heading_error=90)
        self.route['phase']='reposition'
        for index in range(3):
            self.row.update(ut=index*.02)
            self.host.set_row(self.row)
            self.host.call('terminal_route_choose_turn',self.route,{'lat':0,'lng':0},80000)
        self.assertTrue(self.route['turn_model_valid'])
        self.assertGreater(self.route['turn_model_rate'],0)
        self.assertTrue(all(rate < 0 for rate in self.route['turn_force_signed_rates']))
        samples=[detail for name,detail in self.host.events if name=='terminal_turn_far_sample']
        rejects=[detail for name,detail in self.host.events if name=='terminal_turn_reject']
        modes=[detail for name,detail in self.host.events if name=='terminal_turn_model']
        self.assertEqual(len(samples),1)
        self.assertIn('signed_rate_mass=',samples[0])
        self.assertIn('loss_mass=',samples[0])
        self.assertFalse(any('reason=no_usable_rate' in detail for detail in rejects))
        self.assertTrue(any('signed_rate_mass=-' in detail for detail in modes))
        count=len(rejects)
        self.row.update(ut=.1)
        self.host.set_row(self.row)
        self.host.call('terminal_route_choose_turn',self.route,{'lat':0,'lng':0},80000)
        self.assertEqual(len([event for event in self.host.events if event[0]=='terminal_turn_reject']),count)

    def test_clean_learning_rejects_brakes_thrust_and_recent_contamination(self):
        initial = self.route['clean_energy_loss']
        for t in (1,2,3,4,5):
            self.row.update(ut=t,longitude=-4+t*.01,altitude=10000-t*30,terminal_airbrake='True')
            self.host.set_row(self.row)
            self.host.call('terminal_route_measure_energy',self.route)
        self.assertEqual(self.route['clean_energy_loss'],initial)
        for t in (6,7,8):
            self.row.update(ut=t,longitude=-4+t*.01,altitude=10000-t*30,terminal_airbrake='False')
            self.host.set_row(self.row)
            self.host.call('terminal_route_measure_energy',self.route)
        self.assertEqual(self.route['clean_energy_loss'],initial)
        self.row.update(ut=9,longitude=-3.91,altitude=9730)
        self.host.set_row(self.row)
        self.host.call('terminal_route_measure_energy',self.route)
        self.assertGreater(self.route['clean_energy_loss'],initial)
        learned=self.route['clean_energy_loss']
        self.row.update(ut=10,longitude=-3.9,altitude=9700,thrust=20)
        self.host.set_row(self.row)
        self.host.call('terminal_route_measure_energy',self.route)
        self.assertEqual(self.route['clean_energy_loss'],learned)

    def test_phase_change_rebudgets_before_brake_command(self):
        self.route['phase']='intercept'
        self.row.update(altitude=200,airspeed=120,ut=20)
        self.host.set_row(self.row)
        self.host.call('terminal_route_update',self.route)
        self.assertEqual(self.route['phase'],'downwind')
        plan=self.host.call('terminal_route_energy_plan',self.route,132*math.sqrt(37/36))
        actual=self.host.call('terminal_route_energy_height')
        self.assertAlmostEqual(self.route['energy_margin'],actual-plan['required'])
        self.assertEqual(self.route['margin_rate'],0)
        self.assertFalse(self.route['airbrake'])

    def test_energy_logger_header_and_row_have_matching_columns(self):
        from test_approach_speed import LIB
        source=(LIB/'flight_log.ks').read_text()
        start=source.index('function flight_log_terminal_energy_header {')
        end=source.index('function flight_log_entry_predictive_header {',start)
        self.host.kos.load_source(source[start:end],'energy_log_columns')
        self.host.call('terminal_route_update',self.route)
        header=self.host.call('flight_log_terminal_energy_header').split(',')[1:]
        columns=self.host.call('flight_log_terminal_energy_columns').split(',')[1:]
        self.assertEqual(len(header),69)
        self.assertEqual(len(columns),len(header))
        self.assertEqual(header[-13:-3], ["terminal_landing_handoff_kind",
                                       "terminal_preflare_commit_stable",
                                       "terminal_preflare_commit_margin",
                                       "terminal_landing_preflare_active",
                                       "terminal_landing_pullup_active",
                                       "terminal_landing_pullup_margin",
                                       "terminal_landing_pullup_response_delay",
                                       "steering_manager_enabled",
                                       "steering_manager_target_pitch",
                                       "steering_manager_pitch_error"])
        self.assertTrue(all(math.isfinite(float(value)) for index, value in enumerate(columns)
                            if header[index] not in ("terminal_propulsion_mode",
                                "terminal_landing_handoff_kind",
                                "terminal_preflare_commit_stable",
                                "terminal_landing_preflare_active",
                                "terminal_landing_pullup_active",
                                "steering_manager_enabled")))
        self.assertIn(columns[header.index("terminal_propulsion_mode")], ('idle','air','closed'))


if __name__ == '__main__':
    unittest.main()
