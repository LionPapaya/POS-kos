import unittest
import test_terminal_guidance_laws as laws
from test_approach_speed import craft_config
from tools.pos_sim.kos_runtime import Runtime

class LandingCorridorTest(unittest.TestCase):
    def setUp(self):
        self.landing=craft_config('Landing');self.gs=craft_config('Glideslope')
        self.kos=Runtime(laws.function_source(laws.LIB/'terminal_route.ks','terminal_landing_corridor_command')+'\n'+laws.function_source(laws.LIB/'terminal_route.ks','terminal_landing_pitch_command'))
    def command(self,along,height,vs,delay=0,accel=4.6):
        return self.kos.call('terminal_landing_corridor_command',along,height,vs,127,delay,accel,self.landing,self.gs)
    def test_failed_449_keeps_position_guidance_and_detects_unrecoverable_shortfall(self):
        c=self.command(776,34.3,-7.94,2.06)
        self.assertGreater(c['desired_vs'],-4)
        c=self.command(266,5.88,-6.03)
        self.assertTrue(c['unsafe']);self.assertGreater(c['desired_vs'],-3)
    def test_successful_442_has_room_to_clear_threshold(self):
        c=self.command(694,34.6,-7.3,2.06)
        self.assertFalse(c['unsafe'])
        c=self.command(-34,2.335,-3.85)
        self.assertFalse(c['unsafe'])
    def test_signed_position_does_not_create_second_approach_after_threshold(self):
        self.assertEqual(self.command(-500,4,-.7)['reference_height'],self.gs['shallow_aimpoint']*self.gs['angle2'])
        self.assertGreater(self.command(500,4,-.7)['reference_height'],30)
    def test_pitch_trim_supports_lift_without_persistent_sink_error(self):
        self.assertEqual(self.kos.call('terminal_landing_pitch_command',-.7,-.7,self.landing,8),8)
        self.assertEqual(self.kos.call('terminal_landing_pitch_command',0,-20,self.landing,8),25)
    def test_standard_scheduler_budget(self):
        _,p=self.kos.call_timed('terminal_landing_corridor_command',776,34.3,-7.94,127,2.06,4.6,self.landing,self.gs,ipu=2000,tick_seconds=.02)
        self.assertLess(p.total_opcodes,2000)

    def test_actual_landing_owner_retains_corridor_and_escapes_after_response(self):
        from tools.pos_sim.terminal_energy_replay import destination
        f=laws.TerminalPreflareCommitSourceReplayTest();f.setUp();h=f.host;g=h.kos.globals
        def set_sample(ut,along,height,sink):
            s=dict(f.samples[-1],ut=ut,altitude=1188+height,radar_altitude=height+7.5,vertical_speed=sink,airspeed=127,surface_speed=127,pitch=8)
            point=destination({'lat':s['runway_start_latitude'],'lng':s['runway_start_longitude']},s['runway_heading']+180,along)
            s['latitude']=point['lat'];s['longitude']=point['lng']
            f._set_row(s,True,False,step='landing',overrides={'pitch':8})
        set_sample(1000,776,34.3,-7.94)
        route=h.call('terminal_route_init');route['phase']='final';route['landing_handoff_kind']='preflare';route['landing_last_desired_vs']=-4
        g.update({'terminal_route':route,'step':'landing','landing_preflare_active':True,'dapthrottle':0,'brakes':False})
        h.call('replay_production_landing_step')
        self.assertTrue(g.get_value('landing_flare_started'))
        self.assertFalse(g.get_value('landing_preflare_active'))
        self.assertTrue(g.get_value('terminal_route_debug')['flare_corridor_active'])
        self.assertGreater(g.get_value('terminal_route_debug')['landing_desired_vs'],-3)
        self.assertGreater(g.get_value('terminal_route_debug')['flare_trim_pitch'],8)
        for ut in (1002.2,1002.8):
            set_sample(ut,450,15,-7)
            g['terminal_route']=route;g['step']='landing'
            h.call('replay_production_landing_step')
        self.assertEqual(g.get_value('step'),'TEAM')
        self.assertEqual(route['go_around_reason'],'landing_flare_unstable')
        self.assertEqual(g.get_value('dapthrottle'),f.config['GoAround']['recovery_throttle'])
        self.assertTrue(any(name=='terminal_go_around' and 'flare_sink_tracking' in detail for name,detail in h.events))

    def test_flare_telemetry_columns_and_low_mode_transitions(self):
        f=laws.TerminalPreflareCommitSourceReplayTest();f.setUp();h=f.host;g=h.kos.globals
        h.kos.load_source('\n'.join(laws.function_source(laws.LIB/'flight_log.ks',n) for n in ('flight_log_flare_header','flight_log_flare_columns','flight_log_flare_transition')),'real-flare-logger')
        self.assertEqual(len(h.call('flight_log_flare_header').split(',')),len(h.call('flight_log_flare_columns').split(',')))
        g['pos_log_level']=1;g['pos_log_flare_corridor_active']=False
        d=g.get_value('terminal_route_debug');d['flare_corridor_active']=True
        h.call('flight_log_flare_transition');h.call('flight_log_flare_transition')
        d['flare_corridor_active']=False;h.call('flight_log_flare_transition')
        self.assertEqual(len([e for e in h.events if e[0]=='landing_corridor_state']),2)
