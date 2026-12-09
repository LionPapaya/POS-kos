"""Hosted real kOS planner against independently propagated, rotating Kerbin."""
import math
from pathlib import Path
import unittest

from tools.pos_sim.bodies import default_body
from tools.pos_sim.kos_runtime import OpcodeScheduler
from tools.pos_sim.kos_script_runtime import ScriptRuntime
from tools.pos_sim.math3d import Vec, dot
from tools.pos_sim.physics import PhysicsSimulator
from tools.pos_sim.pos5_host import OrbitHost, Pos5Host, orbital_elements, propagate_kepler

ROOT = Path(__file__).resolve().parents[1]

class HostedDeorbitTest(unittest.TestCase):
    def run_plan(self, altitude, site_lat, site_lng):
        host = Pos5Host(ROOT)
        host.body = default_body('Kerbin', ROOT)
        radius = host.body.radius + altitude
        host.state.position = Vec(radius, 0, 0)
        host.state.velocity = Vec(0, math.sqrt(host.body.mu/radius), 0)
        host.simulator = PhysicsSimulator(host.body, host.vehicle, dt=.02)
        runtime = ScriptRuntime(ROOT, host)
        host.attach_runtime(runtime)
        runtime.load_path('0:/Libraries/Poseidon_SSTO/deorbit_terra.ks')
        runtime.globals.update({'step':'Deorbit','running':True,'lastest_status':''})
        previous = getattr(OrbitHost, 'hasnextpatch', None)
        OrbitHost.hasnextpatch = property(lambda _: False)
        scheduler = OpcodeScheduler(ipu=2000, tick_seconds=.02, on_tick=runtime._physics_tick)
        runtime.scheduler = scheduler
        try:
            plan = runtime.globals.get_value('terra_deorbit_plan')(host.latlng(site_lat,site_lng))
        finally:
            runtime.scheduler = None
            if previous is None: del OrbitHost.hasnextpatch
            else: OrbitHost.hasnextpatch = previous
        return host, plan, scheduler.profile()

    def test_actual_source_search_matches_node_and_independent_crossing(self):
        for altitude in (100000,2000000):
            with self.subTest(altitude=altitude):
                host, plan, profile = self.run_plan(altitude,0,-74.5)
                self.assertTrue(plan['valid'], plan)
                self.assertGreater(profile.waits,0)
                self.assertGreater(host.state.time,0)
                node = host.node(plan['ut'],0,0,-plan['dv'])
                self.assertAlmostEqual(node.orbit.periapsis,18000,delta=200)
                r,v=node._unburned_state()
                r_cross,v_cross=propagate_kepler(r,v+node.planned_delta_v,plan['coast'],host.body.mu)
                self.assertAlmostEqual(r_cross.mag,host.body.radius+60000,delta=3)
                self.assertLess(sum(a*b for a,b in zip(r_cross,v_cross)),0)
                self.assertAlmostEqual(v_cross.mag,plan['entry_speed'],delta=.05)

    def test_eccentric_node_matches_the_planned_velocity_change(self):
        host=Pos5Host(ROOT)
        host.body=default_body('Kerbin',ROOT)
        radius,axis=700000.,1650000.
        host.state.position=Vec(radius,0,0)
        host.state.velocity=Vec(0,math.sqrt(host.body.mu*(2/radius-1/axis)),0)
        host.simulator=PhysicsSimulator(host.body,host.vehicle,dt=.02)
        runtime=ScriptRuntime(ROOT,host)
        host.attach_runtime(runtime)
        runtime.load_path('0:/Libraries/Poseidon_SSTO/deorbit_terra.ks')
        runtime.globals.update({'step':'Deorbit','running':True,'lastest_status':''})
        previous=getattr(OrbitHost,'hasnextpatch',None)
        OrbitHost.hasnextpatch=property(lambda _:False)
        scheduler=OpcodeScheduler(ipu=2000,tick_seconds=.02,on_tick=runtime._physics_tick)
        runtime.scheduler=scheduler
        try:
            burn_ut=1800.
            future_pos,future_vel=propagate_kepler(host.state.position,host.state.velocity,burn_ut,host.body.mu)
            low,high=0.,future_vel.mag*.8
            for _ in range(50):
                middle=(low+high)/2
                after=future_vel-future_vel.normalized*middle
                if orbital_elements(future_pos,after,host.body).periapsis_altitude>18000: low=middle
                else: high=middle
            plan={'ut':burn_ut,'dv':(low+high)/2}
            old_node=host.node(plan['ut'],0,0,-plan['dv'])
            self.assertGreater(abs(old_node.orbit.periapsis-18000),1000)
            result=runtime.globals.get_value('terra_deorbit_node')(plan)
            self.assertTrue(result['valid'],result)
            node=result['node']
            self.assertGreater(abs(node.radialout),1)
            self.assertAlmostEqual(node.orbit.periapsis,18000,delta=200)
            self.assertLess(result['vector_error'],.1)
        finally:
            runtime.scheduler=None
            if previous is None: del OrbitHost.hasnextpatch
            else: OrbitHost.hasnextpatch=previous

    def test_finite_burn_error_in_independent_gravity_model(self):
        # Ideal LV-N steering; RK4 dynamics are independent of the planner.
        # Gimbal, attitude errors and fuel delivery still require KSP tests.
        for altitude in (100000,2000000):
            with self.subTest(altitude=altitude):
                host,plan,_ = self.run_plan(altitude,0,-74.5)
                self.assertTrue(plan['valid'],plan)
                node=host.node(plan['ut'],0,0,-plan['dv'])
                delta=node.planned_delta_v
                mass=host.state.mass_t
                thrust, exhaust = 120., 800*9.80665
                final_mass=mass*math.exp(-delta.mag/exhaust)
                duration=(mass-final_mass)*exhaust/thrust
                pos,vel=propagate_kepler(host.state.position,host.state.velocity,
                    node.time-duration/2-host.state.time,host.body.mu)
                elapsed=0.
                while elapsed < duration-1e-9:
                    dt=min(.2,duration-elapsed)
                    def rhs(r,v,m):
                        return v, r*(-host.body.mu/r.mag**3)+delta.normalized*(thrust/m)
                    a=rhs(pos,vel,mass)
                    b=rhs(pos+a[0]*dt/2,vel+a[1]*dt/2,mass-thrust/exhaust*dt/2)
                    c=rhs(pos+b[0]*dt/2,vel+b[1]*dt/2,mass-thrust/exhaust*dt/2)
                    d=rhs(pos+c[0]*dt,vel+c[1]*dt,mass-thrust/exhaust*dt)
                    pos+=(a[0]+2*b[0]+2*c[0]+d[0])*dt/6
                    vel+=(a[1]+2*b[1]+2*c[1]+d[1])*dt/6
                    mass-=thrust/exhaust*dt
                    elapsed+=dt
                lo,hi=0.,plan['coast']
                for _ in range(40):
                    mid=(lo+hi)/2
                    probe,_=propagate_kepler(pos,vel,mid,host.body.mu)
                    if probe.mag>host.body.radius+60000: lo=mid
                    else: hi=mid
                actual,_=propagate_kepler(pos,vel,hi,host.body.mu)
                start,velocity=node._unburned_state()
                predicted,_=propagate_kepler(start,velocity+delta,plan['coast'],host.body.mu)
                angle=math.acos(max(-1,min(1,dot(actual.normalized,predicted.normalized))))
                self.assertLess(angle*host.body.radius,2000)
                self.assertLess(abs(hi+duration/2-plan['coast']),2)

    def test_polar_site_is_rejected_for_equatorial_orbit(self):
        host, plan, profile = self.run_plan(100000,90,0)
        self.assertFalse(plan['valid'])
        self.assertEqual(plan['reason'],'no_window_in_entry_envelope')
        self.assertFalse(host.nodes)

if __name__ == '__main__': unittest.main()

class HostedExecutiveTest(unittest.TestCase):
    def setUp(self):
        self.host = Pos5Host(ROOT)
        self.host.body = default_body('Kerbin',ROOT)
        radius = self.host.body.radius+100000
        self.host.state.position = Vec(radius,0,0)
        self.host.state.velocity = Vec(0,math.sqrt(self.host.body.mu/radius),0)
        self.host.simulator = PhysicsSimulator(self.host.body,self.host.vehicle,dt=.02)
        self.runtime = ScriptRuntime(ROOT,self.host)
        self.host.attach_runtime(self.runtime)
        src=(ROOT/'Script/Poseidon_SSTO/Poseidon_SSTO_Reentry.ks').read_text()
        start=src.index('    if step = "Deorbit" {')
        end=src.index('    if step = "reentry_low"',start)
        self.runtime.load_path('0:/Libraries/Poseidon_SSTO/deorbit_terra.ks')
        self.runtime.load_source('function test_deorbit_step {\n'+src[start:end]+'\n}', 'executive-test.ks')
        self.events=[]
        site=self.host.latlng(0,-74.5)
        self.g=self.runtime.globals
        self.g.update({'step':'Deorbit','running':True,'substep':'findStep','console_mode':'DATA',
            'reentry_mode':'Auto','location':'KSC','runway_nr':'09','runway_start':site,'runway_heading':90,
            'runway_altitude':70,'reentry_preserve_propulsion':False,'lastest_status':'',
            'recovery_result':{'complete':False},'define_team_interface':lambda *args:{'target_latlng':site},
            'flight_log_event':lambda name,detail:self.events.append((name,detail)),
            'nervson':self.host.nervs_on,'rapiersoff':lambda:None})
        OrbitHost.hasnextpatch=property(lambda _:False)
        self.addCleanup(lambda:delattr(OrbitHost,'hasnextpatch'))
        r=radius; mu=self.host.body.mu
        dv=math.sqrt(mu/r)-math.sqrt(mu*(2/r-1/((r+618000)/2)))
        self.plan={'valid':True,'ut':800,'dv':dv,'entry_speed':2300,'coast':450,
                   'along':900000,'crossrange':0,'desired':900000}
        self.g['terra_deorbit_plan']=lambda site:self.plan.copy()
        self.calls=[]
        self.g['pos_execute_node']=self.execute_success

    def execute_success(self):
        self.calls.append('execute')
        node=self.host.nodes[0]
        pos,vel=node._unburned_state()
        self.host.state.position=pos
        self.host.state.velocity=vel+node.planned_delta_v
        self.host.state.time=node.time
        self.host.nodes.remove(node)
        return True

    def step(self):
        return self.g.get_value('test_deorbit_step')()

    def test_auto_executes_then_transitions_only_after_verified_burn(self):
        self.step()
        self.assertEqual(self.calls,['execute'])
        self.assertEqual(self.g.get_value('step'),'Deorbit')
        self.assertLess(self.host.ship.periapsis,70000)
        self.step()
        self.assertEqual(self.g.get_value('step'),'reentry_low')
        self.assertTrue(any(name=='deorbit_execution_result' and 'completed=True' in detail for name,detail in self.events))

    def test_failed_burn_does_not_enter_guidance(self):
        self.g['pos_execute_node']=lambda:False
        self.step()
        self.assertEqual(self.g.get_value('step'),'end')
        self.assertEqual(self.g.get_value('recovery_result')['reason'],'deorbit_execution_incomplete')

    def test_bad_predicted_periapsis_rejects_before_engine_activation(self):
        self.plan['dv']=5
        self.step()
        self.assertEqual(self.g.get_value('step'),'end')
        self.assertEqual(self.g.get_value('recovery_result')['reason'],'node_periapsis_mismatch')
        self.assertFalse(self.host.nerv_enabled)
        self.assertFalse(self.host.nodes)
        self.assertFalse(self.calls)

    def test_existing_node_blocks_plan_without_removing_it(self):
        existing=self.host.node(1000,0,0,-10)
        self.host.nodes.append(existing)
        self.g['terra_deorbit_plan']=lambda *_:{'valid':False,'reason':'existing_maneuver_nodes'}
        self.step()
        self.assertEqual(self.g.get_value('step'),'end')
        self.assertEqual(self.host.nodes,[existing])
        self.assertFalse(self.calls)
        self.assertFalse(self.host.nerv_enabled)

    def test_cancelled_node_setup_removes_only_owned_node(self):
        self.g['running']=False
        result=self.g.get_value('terra_deorbit_node')(self.plan)
        self.assertFalse(result['valid'])
        self.assertEqual(result['reason'],'planning_cancelled')
        self.assertFalse(self.host.nodes)

    def test_manual_mode_never_plans_or_burns(self):
        self.g['reentry_mode']='Man'
        self.g['terra_deorbit_plan']=lambda *_:self.fail('manual mode must not plan')
        self.step()
        self.assertEqual(self.g.get_value('step'),'Deorbit')
        self.assertFalse(self.host.nodes)
        self.assertFalse(self.calls)
