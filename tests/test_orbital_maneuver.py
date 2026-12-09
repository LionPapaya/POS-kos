"""Real-source math and UI sequencing checks; these are not a KSP flight model."""
import hashlib
import math
from pathlib import Path
import re
from types import SimpleNamespace as NS
import unittest

from tools.pos_sim.kos_runtime import Runtime, OpcodeScheduler
from tools.pos_sim.kos_script_runtime import ScriptRuntime, SourceParser
from tools.pos_sim.kos_gui import GuiHost, WidgetHost, ButtonHost, TextFieldHost
from tools.pos_sim.math3d import Vec

ROOT = Path(__file__).resolve().parents[1]
LIBRARY = ROOT / 'Script/Libraries/lib_orbital_nodes.ks'
ADAPTER = '0:/Libraries/lib_vacstr.ks'
UI = '0:/Libraries/Poseidon_SSTO/orbital_maneuver.ks'


def function_source(name):
    # Extract a verbatim function, including nested bodies and comments.
    source = LIBRARY.read_text()
    start = re.search(r'^function '+re.escape(name)+r'\s*\{', source, re.M).start()
    next_function = re.search(r'^function ', source[start+1:], re.M)
    return source[start:start+1+next_function.start()] if next_function else source[start:]


class ImportedMathTest(unittest.TestCase):
    def setUp(self):
        names = ['calculate_burn_time', 'orbital_velocity_circular', 'vis_viva_equation',
                 'calculate_semimajor_axis', 'angle_wrap']
        self.kos = Runtime('\n'.join(function_source(name) for name in names))
        self.kos.globals.update(body={'radius': 600000, 'mu': 3.5316e12}, ship={'mass': 40})
        self.kos.globals['constant']['g0'] = 9.80665
        self.kos.globals['mod'] = lambda a,b: a % b

    def test_upstream_copy_with_lambert_c3_correction_and_preserved_pos_helpers(self):
        data = LIBRARY.read_bytes()
        fixed = b'local sqrtmz is sqrt(-z).'
        original = b'local sqrtmz is sqrtmz.'
        self.assertEqual(data.count(fixed), 1)
        upstream_equivalent = data.replace(fixed, original)
        self.assertEqual(hashlib.sha256(upstream_equivalent[:155839]).hexdigest(),
                         'f5c4a9f7e6ae23080d136c43fc9f79ef9ecf2527ac720c96e6f0c3bc82312152')
        self.assertIn(b'function pos_plan_inclination', data[155839:])
        SourceParser(data.decode(), str(LIBRARY)).parse()

    def test_short_flight_lambert_solution_reaches_target(self):
        # A 100-second quarter-orbit transfer needs negative Stumpff z. Run
        # the real KerboScript solver, then validate it with an independent
        # Newtonian two-body integration rather than reusing its equations.
        runtime = ScriptRuntime(ROOT, FlowHost())
        runtime.globals['constant']['pi'] = math.pi
        runtime.load_source(function_source('lambert_solver'), 'lambert_solver')
        mu = 3.5316e12
        position = Vec(700000, 0, 0)
        destination = Vec(0, 0, 700000)
        departure_velocity, arrival_velocity = runtime.globals.get_value('lambert_solver')(
            position, destination, 100, mu, 1)
        self.assertTrue(departure_velocity.finite())
        self.assertTrue(arrival_velocity.finite())

        velocity = departure_velocity
        dt = 0.1
        for _ in range(1000):
            acceleration = position * (-mu / position.mag**3)
            next_position = position + velocity * dt + acceleration * (dt**2 / 2)
            next_acceleration = next_position * (-mu / next_position.mag**3)
            velocity = velocity + (acceleration + next_acceleration) * (dt / 2)
            position = next_position
        self.assertLess((position - destination).mag, 1)
        self.assertLess((velocity - arrival_velocity).mag, 0.01)

    def test_circular_speed_and_vis_viva_use_altitudes_and_centered_axis(self):
        axis = self.kos.call('calculate_semimajor_axis', 100000, 300000)
        self.assertEqual(axis, 800000)
        self.assertAlmostEqual(self.kos.call('vis_viva_equation',100000,axis),
                               math.sqrt(3.5316e12*(2/700000-1/800000)))
        expected = math.sqrt(3.5316e12/700000)
        self.assertAlmostEqual(self.kos.call('orbital_velocity_circular',100000),expected)
        self.assertAlmostEqual(self.kos.call('orbital_velocity_circular',700000,'radius'),expected)

    def test_burn_time_uses_rocket_equation_and_rejects_no_thrust(self):
        expected = 40*800*9.80665/120*(1-math.exp(-250/(800*9.80665)))
        actual, profile = self.kos.call_timed('calculate_burn_time',250,800,120,ipu=2000,tick_seconds=0.02)
        self.assertAlmostEqual(actual,expected)
        self.assertLessEqual(profile.max_opcodes_in_update,2000)
        self.assertEqual(self.kos.call('calculate_burn_time',250,0,120),0)
        self.assertEqual(self.kos.call('calculate_burn_time',250,800,0),0)

    def test_angle_wrapping_handles_negative_and_multiple_turns(self):
        for value, expected in [(-370,350),(-10,350),(360,0),(725,5)]:
            self.assertEqual(self.kos.call('angle_wrap',value),expected)


class TestNode:
    def __init__(self, host, ut, radial, normal, prograde):
        self.host, self.time = host, ut
        self.radialout, self.normal, self.prograde = radial, normal, prograde
        self.orbit = NS(periapsis=100000,apoapsis=200000,inclination=10)
    @property
    def eta(self): return self.time-self.host.time.seconds
    @property
    def deltav(self): return Vec(self.prograde,self.normal,self.radialout)


class ManualGui(GuiHost):
    # Approval is driven by each test, never by the POS5 autoapproval hook.
    def show(self): WidgetHost.show(self)


class FlowHost:
    maximum_loop_iterations = 10000
    def __init__(self):
        self.time = NS(seconds=1000.)
        self.body = NS(radius=600000.,mu=3.5316e12)
        self.ship = NS(apoapsis=300000.,periapsis=100000.,mass=40.,availablethrust=120.,
                       orbit=NS(semimajoraxis=800000.,eccentricity=0.125,inclination=10,period=2400.,periapsis=100000.),
                       control=NS(mainthrottle=0.,pilotmainthrottle=0.),facing=NS(vector=Vec(1,0,0)),body=self.body)
        self.eta = NS(apoapsis=600.,periapsis=1800.)
        self.nodes, self.guis, self.events, self.console, self.calls = [],[],[],[],[]
        self.click = None
        self.runtime = None
        self.edited = False
    def builtins(self):
        return {'node':lambda *a:TestNode(self,*a), 'gui':self.gui, 'char':lambda n:chr(int(n)),
                'flight_log_event':lambda *a:self.events.append(a),
                'flight_log_maneuver_observe':lambda *a:None, 'nervson':lambda:None,'rapiersoff':lambda:None}
    def gui(self,*args):
        panel = ManualGui(self,*args); self.guis.append(panel); return panel
    def resolve_name(self,name):
        values={'time':self.time,'body':self.body,'ship':self.ship,'obt':self.ship.orbit,'eta':self.eta,
                'hasnode':bool(self.nodes),'allnodes':self.nodes,'hastarget':False,'warp':0}
        if name=='nextnode' and self.nodes: return self.nodes[0]
        if name in values:return values[name]
        raise NameError(name)
    def install_virtual_module(self,path,runtime):
        return path.lower().endswith('/flight_log.ks')
    def attach_runtime(self,runtime):self.runtime=runtime
    def physics_tick(self,dt):
        self.time.seconds += dt
        for panel in self.guis:
            if not panel.visible or panel.disposed:continue
            for widget in panel.walk():
                if isinstance(widget,ButtonHost) and widget.text==self.click:
                    self.click=None; widget.activate(); return
    def command(self,kind,value):
        if kind=='add':self.nodes.append(value)
        elif kind=='remove':self.nodes.remove(value)
        elif kind=='print':self.console.append(value)
        else:raise NotImplementedError(kind)
    def log(self,*args):pass
    def action(self,*args):self.calls.append(('action',args))
    def lock(self,*args):pass
    def unlock(self,*args):pass


class ManeuverFlowTest(unittest.TestCase):
    def setUp(self):
        self.host=FlowHost()
        self.runtime=ScriptRuntime(ROOT,self.host)
        self.runtime.load_path(UI,once=True)
        self.runtime.globals['ship_isp']=lambda:800
        self.runtime.globals['half_burn_time']=lambda node:30

    def call(self,name,*args,click=None):
        self.host.click=click
        self.runtime.scheduler=OpcodeScheduler(ipu=2000,tick_seconds=0.02,on_tick=self.runtime._physics_tick)
        try:return self.runtime.globals.get_value(name)(*args)
        finally:self.runtime.scheduler=None

    def test_circularization_plans_without_creating_or_executing_node(self):
        plan=self.call('pos_om_plan','circularize','at apoapsis',[240])
        expected=math.sqrt(self.host.body.mu/900000)-math.sqrt(self.host.body.mu*(2/900000-1/800000))
        self.assertAlmostEqual(plan[0],1600,delta=0.1)
        self.assertAlmostEqual(plan[3],expected)
        self.assertEqual(self.host.nodes,[])
        self.assertEqual(self.host.calls,[])

    def test_apoapsis_and_periapsis_planners_replace_iterative_search(self):
        for key,mode,altitude,burn_radius,new_axis in [
            ('apoapsis','at periapsis',500000,700000,900000),
            ('periapsis','at apoapsis',200000,900000,850000)]:
            plan=self.call('pos_om_plan',key,mode,[altitude,240])
            expected=math.sqrt(self.host.body.mu*(2/burn_radius-1/new_axis))-math.sqrt(self.host.body.mu*(2/burn_radius-1/800000))
            self.assertAlmostEqual(plan[3],expected)

    def test_return_from_moon_uses_next_periapsis_and_parent_return_energy(self):
        moon=self.host.body
        parent=NS(radius=600000.,mu=3.5316e12,position=Vec(0,0,0))
        moon.body=parent
        moon_position=Vec(12000000.,0,0)
        moon_velocity=Vec(0,540.,0)
        parking_velocity=Vec(0,550.,0)
        captured={}
        self.runtime.globals['positionat']=lambda craft,ut:moon_position
        self.runtime.globals['velocityat']=lambda craft,ut:NS(orbit=moon_velocity if craft is moon else parking_velocity)
        self.runtime.globals['inertial_to_prn']=lambda dv,ut:captured.update(dv=dv,ut=ut) or [ut,dv.x,dv.y,dv.z]
        plan=self.call('pos_return_from_a_moon',80000)
        target_radius=parent.radius+80000
        return_axis=(moon_position.mag+target_radius)/2
        parent_apoapsis_speed=math.sqrt(parent.mu*(2/moon_position.mag-1/return_axis))
        escape_speed=moon_velocity.mag-parent_apoapsis_speed
        expected_speed=math.sqrt(escape_speed**2+2*moon.mu/(moon.radius+self.host.ship.orbit.periapsis))
        self.assertAlmostEqual(captured['ut'],2800,delta=0.1)
        self.assertAlmostEqual(captured['dv'].y,-expected_speed-parking_velocity.y)
        self.assertEqual(plan[0],captured['ut'])

    def test_capture_at_current_body_is_exposed_and_dispatched(self):
        catalog=self.call('pos_om_catalog')
        capture=next(c for c in catalog if c['key']=='capture_at_body')
        self.assertEqual(capture['label'],'Capture at current body')
        self.assertFalse(capture['target'])
        self.host.ship.orbit.eccentricity=1.2
        self.runtime.globals['pos_capture_at_body']=lambda:[2800,0,0,-250]
        self.assertEqual(self.call('pos_om_plan','capture_at_body','at periapsis',[]),[2800,0,0,-250])
        self.assertEqual(self.call('pos_om_validate',capture,'at periapsis',[]),'')

    def test_capture_at_body_circularizes_the_next_hyperbolic_periapsis(self):
        self.host.ship.orbit.eccentricity=1.2
        self.host.body.position=Vec(0,0,0)
        periapsis_position=Vec(700000,0,0)
        incoming_velocity=Vec(0,4000,0)
        captured={}
        self.runtime.globals['positionat']=lambda craft,ut:periapsis_position
        self.runtime.globals['velocityat']=lambda craft,ut:NS(orbit=incoming_velocity)
        self.runtime.globals['inertial_to_prn']=lambda dv,ut:captured.update(dv=dv,ut=ut) or [ut,dv.x,dv.y,dv.z]
        plan=self.call('pos_capture_at_body')
        circular_speed=math.sqrt(self.host.body.mu/periapsis_position.mag)
        self.assertAlmostEqual(captured['ut'],2800,delta=0.1)
        self.assertAlmostEqual(captured['dv'].x,0)
        self.assertAlmostEqual(captured['dv'].y,circular_speed-incoming_velocity.y)
        self.assertEqual(plan[0],captured['ut'])

    def test_keep_never_executes_and_retains_created_node(self):
        self.runtime.globals['pos_execute_node']=lambda:self.fail('executed without approval')
        result=self.call('pos_om_create_review',[2000,0,0,100],'Test',click='Keep node; do not execute')
        self.assertFalse(result);self.assertEqual(len(self.host.nodes),1)

    def test_delete_removes_only_reviewed_node(self):
        node=TestNode(self.host,2000,0,0,100);other=TestNode(self.host,3000,0,0,50)
        self.host.nodes=[node,other]
        self.runtime.globals['pos_execute_node']=lambda:self.fail('executed rejected node')
        self.assertFalse(self.call('pos_om_review_node',node,click='Delete this node'))
        self.assertEqual(self.host.nodes,[other])

    def test_execute_requires_review_and_calls_adapter(self):
        calls=[]
        self.runtime.globals['pos_execute_node']=lambda:calls.append(self.host.nodes[0]) or True
        self.assertTrue(self.call('pos_om_create_review',[2000,0,0,100],'Test',click='Execute this node'))
        self.assertEqual(calls,self.host.nodes)
        self.assertTrue(any(e[0]=='maneuver_review' and 'execute' in e[1] for e in self.host.events))

    def test_invalid_and_past_plans_cannot_create_or_execute(self):
        for plan in [[-1,0,0,0],[999,0,0,100],[2000,1,2],0]:
            self.assertFalse(self.call('pos_om_create_review',plan,'Invalid'))
        self.assertEqual(self.host.nodes,[])

    def test_existing_node_is_not_overwritten(self):
        original=TestNode(self.host,2000,0,0,100);self.host.nodes=[original]
        self.assertFalse(self.call('pos_om_create_review',[3000,0,0,100],'Test'))
        self.assertEqual(self.host.nodes,[original])

    def test_missing_target_is_rejected_before_planner(self):
        command=next(c for c in self.call('pos_om_catalog') if c['key']=='intercept')
        self.assertIn('target',self.call('pos_om_validate',command,'lowest dv',[]).lower())

    def test_every_input_dialog_can_cancel_without_creating_a_node(self):
        for command in self.call('pos_om_catalog'):
            with self.subTest(command=command['key']):
                result=self.call('pos_om_inputs',command,click='Cancel')
                self.assertFalse(result['accepted'])
        self.assertFalse(self.host.nodes)

    def test_catalog_has_no_empty_commands_or_unimplemented_inclination_modes(self):
        catalog=self.call('pos_om_catalog')
        self.assertGreaterEqual(len(catalog),18)
        keys=[c['key'] for c in catalog]
        self.assertNotIn('dock_to_target',keys)
        self.assertNotIn('free_return_trajectory',keys)
        inclination=next(c for c in catalog if c['key']=='inclination')
        self.assertNotIn('after fixed time',inclination['modes'])
        self.assertNotIn('at altitude',inclination['modes'])

    def test_adapter_rejects_missing_node_unpowered_and_too_late(self):
        self.runtime.globals['execute_node']=lambda *args:self.fail('should not execute')
        self.assertFalse(self.call('pos_execute_node'))
        node=TestNode(self.host,2000,0,0,100);self.host.nodes=[node]
        self.host.ship.availablethrust=0
        self.assertFalse(self.call('pos_execute_node'))
        self.host.ship.availablethrust=120;node.time=1010
        self.assertFalse(self.call('pos_execute_node'))
        self.assertEqual(self.host.nodes,[node])

    def test_adapter_passes_manual_steering_and_cleans_up_after_executor(self):
        node=TestNode(self.host,2000,0,0,100);self.host.nodes=[node]
        args_seen=[]
        def executor(*args):
            args_seen.append(args)
            self.host.ship.control.mainthrottle=1
            self.runtime.scheduler.wait(0.02)
            self.host.ship.control.mainthrottle=0
            self.host.nodes.remove(node)
        self.runtime.globals['execute_node']=executor
        self.assertTrue(self.call('pos_execute_node',False))
        self.assertEqual(args_seen,[(False,False,'engine',True)])
        self.assertEqual(self.host.ship.control.pilotmainthrottle,0)
        self.runtime._physics_tick(0.02)
        self.assertEqual(self.runtime._triggers,[])

    def test_changed_node_cannot_execute_an_outdated_review(self):
        node=TestNode(self.host,2000,0,0,100);self.host.nodes=[node]
        self.runtime.globals['pos_execute_node']=lambda:self.fail('outdated review executed')
        original_tick=self.host.physics_tick
        def change_after_click(dt):
            original_tick(dt)
            if self.host.click is None: node.prograde=101
        self.host.physics_tick=change_after_click
        self.assertFalse(self.call('pos_om_review_node',node,click='Execute this node'))
        self.assertTrue(any(e[0]=='maneuver_review_invalidated' for e in self.host.events))

    def test_all_planner_adapters_pass_arguments_accepted_by_upstream(self):
        catalog=self.call('pos_om_catalog')
        ast=SourceParser(LIBRARY.read_text()).parse()
        calls=[]
        for declaration in ast:
            if declaration[0]!='function':continue
            name,body=declaration[1:]
            if name in ('null_mnv',):continue
            params=self.runtime._parameter_list(body)
            minimum=sum(default is None for _,default in params)
            maximum=len(params)
            def stub(*args,name=name,minimum=minimum,maximum=maximum):
                self.assertGreaterEqual(len(args),minimum,name)
                self.assertLessEqual(len(args),maximum,name)
                calls.append((name,args))
                return [2000,0,0,10]
            self.runtime.globals[name]=stub
        for command in catalog:
            if command['key'] in ('rcs','hohmann_orbit'):continue
            for mode in command['modes']:
                with self.subTest(key=command['key'],mode=mode):
                    before=len(calls)
                    self.call('pos_om_plan',command['key'],mode,[spec[1] for spec in command['fields']])
                    self.assertEqual(len(calls),before+1)

    def test_observer_sampling_respects_low_medium_high(self):
        logger=(ROOT/'Script/Libraries/Poseidon_SSTO/flight_log.ks').read_text()
        observer=logger[logger.index('function flight_log_maneuver_observe'):]
        self.runtime.load_source(observer,'maneuver observers')
        node=TestNode(self.host,2000,0,0,100)
        for level,expected in [(0,0),(1,0),(2,1),(3,3)]:
            self.host.events.clear()
            self.runtime.globals['pos_log_level']=level
            evidence={'phase':'aligning','next_sample':0,'burn_seen':False}
            start=self.host.time.seconds
            for offset in [0,0.02,0.04]:
                self.host.time.seconds=start+offset
                self.runtime.globals.get_value('flight_log_maneuver_observe')(node,30,evidence)
            samples=[e for e in self.host.events if e[0]=='maneuver_sample']
            self.assertEqual(len(samples),expected)
            if level>0:self.assertTrue(any(e[0]=='maneuver_phase' for e in self.host.events))


if __name__=='__main__':unittest.main()
