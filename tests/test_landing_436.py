"""Local regressions for Harvester final capture and independent sink safety."""
import unittest
import test_terminal_guidance_laws as laws
from test_approach_speed import craft_config
from tools.pos_sim.kos_runtime import Runtime

class Final436Test(unittest.TestCase):
    def setUp(self):
        self.config=laws.terminal_config()
        self.terrain=craft_config('Envelope')['Terrain']
        self.kos=Runtime(laws.function_source(laws.LIB/'terminal_route.ks','terminal_final_descent_recovery')+'\n'+
            laws.function_source(laws.LIB/'control.ks','envelope_terrain_final_cross_track_limit'))

    def test_unsafe_arrest_margin_overrides_unsafe_command_even_with_negative_tracking_error(self):
        # Flight 436: aircraft followed a shallower descent than the requested
        # -45, but its remaining height could no longer support that sink.
        for actual in (-47,-33,-29):
            self.assertTrue(self.kos.call('terminal_final_descent_recovery',
                'final',-276,-45,actual,self.config,154,426,False))
        for phase,margin,height,contact,sink in (
            ('final',201,426,False,-33),('base',154,426,False,-33),
            ('final',154,10,False,-33),('final',154,426,True,-33),
            ('final',-20,40,False,-7),
        ):
            self.assertFalse(self.kos.call('terminal_final_descent_recovery',
                phase,-276,-45,sink,self.config,margin,height,contact))

    def test_valid_far_preflare_commit_retains_its_own_exit_margin(self):
        self.assertFalse(self.kos.call('terminal_final_descent_recovery',
            'final',0,-7,-33,self.config,50,300,False,True))

    def test_gpws_corridor_converges_to_unchanged_touchdown_limit(self):
        for distance,expected in ((10000,300),(6000,300),(4800,225),(3600,150),(1000,150)):
            self.assertAlmostEqual(self.kos.call('envelope_terrain_final_cross_track_limit',
                distance,self.terrain,self.config),expected)
        self.assertEqual(self.config['LandingCommit']['maximum_cross_track'],150)

    def test_actual_final_owner_changes_pitch_and_releases_brakes_during_recovery(self):
        fixture=laws.TerminalPreflareCommitSourceReplayTest();fixture.setUp()
        sample=dict(fixture.samples[-1],ut=314717.36,altitude=4382.2834,
            radar_altitude=800,airspeed=144.3944,surface_speed=144.3944,
            vertical_speed=-33.3518,mass=35.51,
            runway_altitude=3956,thrust=0)
        fixture._set_row(sample,True,True)
        h=fixture.host;g=h.kos.globals
        route=h.call('terminal_route_init');route['phase']='final'
        route['descent_recovery_active']=True
        route['recovery_throttle_floor']=.7
        route['geometry']=h.call('terminal_route_geometry')
        route['remaining_distance']=2043.49
        route['profile_altitude']=4105.57
        h.call('terminal_route_fly',route)
        self.assertGreater(g.get_value('terminal_route_debug')['desired_vertical_speed'],-8)
        self.assertGreater(g.get_value('dap')['aerostr']['distance_pitch'],10)
        self.assertEqual(g.get_value('dapthrottle'),.7)

    def test_recovery_laws_fit_standard_scheduler(self):
        _,profile=self.kos.call_timed('terminal_final_descent_recovery','final',-276,
            -45,-33,self.config,154,426,False,ipu=2000,tick_seconds=.02)
        self.assertLess(profile.total_opcodes,2000)
