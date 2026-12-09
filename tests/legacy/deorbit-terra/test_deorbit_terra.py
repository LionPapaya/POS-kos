import math
import unittest
from pathlib import Path
from tools.pos_sim.kos_runtime import Runtime, Vec

SOURCE = Path(__file__).resolve().parents[1] / 'Script/Libraries/Poseidon_SSTO/deorbit_terra.ks'

class DeorbitMathTest(unittest.TestCase):
    def setUp(self):
        text = SOURCE.read_text().split('function terra_deorbit_plan {')[0]
        self.rt = Runtime(text)
        self.rt.globals['mod'] = lambda x, y: x % y
        self.rt.globals['arccos'] = lambda x: math.degrees(math.acos(x))
        self.rt.globals['arcsin'] = lambda x: math.degrees(math.asin(x))
        self.rt.globals['arctan2'] = lambda y, x: math.degrees(math.atan2(y, x))
        self.rt.globals['constant'] = {'pi': math.pi, 'degtorad': math.pi/180, 'radtodeg': 180/math.pi}

    def call(self, name, *args):
        return self.rt.call_timed(name, *args, ipu=2000, tick_seconds=.02)[0]

    def test_feasible_window_beats_lower_score_outside_envelope(self):
        feasible={'valid':True,'crossrange':99000,'along':920000,'desired':900000,'score':218000}
        infeasible={'valid':True,'crossrange':101000,'along':900000,'desired':900000,'score':202000}
        self.assertTrue(self.call('terra_deorbit_better',feasible,infeasible))
        self.assertFalse(self.call('terra_deorbit_better',infeasible,feasible))

    def test_descending_crossing_matches_independent_ellipse(self):
        mu = 3.5316e12
        ra, rp, radius = 700000., 618000., 660000.
        axis = (ra+rp)/2
        speed = math.sqrt(mu*(2/ra-1/axis))
        result = self.call('terra_deorbit_crossing',Vec(ra,0,0),Vec(0,speed,0),mu,radius)
        self.assertTrue(result['valid'])
        eccentricity=(ra-rp)/(ra+rp)
        # At apoapsis E=pi; descending crossing E is between pi and 2pi.
        E=2*math.pi-math.acos((1-radius/axis)/eccentricity)
        expected=((E-eccentricity*math.sin(E))-math.pi)*math.sqrt(axis**3/mu)
        self.assertAlmostEqual(result['coast'], expected, delta=.02)
        self.assertAlmostEqual(result['direction'].mag,1,delta=1e-8)
        self.assertAlmostEqual(result['speed'], math.sqrt(mu*(2/radius-1/axis)),delta=.001)

    def test_predicted_crossing_against_independent_two_body_integration(self):
        mu=3.5316e12
        for apo in (700000.,2600000.):
            peri=618000.
            axis=(apo+peri)/2
            speed=math.sqrt(mu*(2/apo-1/axis))
            prediction=self.call('terra_deorbit_crossing',Vec(apo,0,0),Vec(0,speed,0),mu,660000.)
            self.assertTrue(prediction['valid'])
            state=[apo,0.,0.,speed]
            def rhs(q):
                x,y,vx,vy=q
                scale=-mu/(x*x+y*y)**1.5
                return [vx,vy,scale*x,scale*y]
            dt=.5
            elapsed=0.
            while math.hypot(*state[:2])>660000 and elapsed < prediction['coast']+2:
                k1=rhs(state)
                k2=rhs([q+dt*k/2 for q,k in zip(state,k1)])
                k3=rhs([q+dt*k/2 for q,k in zip(state,k2)])
                k4=rhs([q+dt*k for q,k in zip(state,k3)])
                state=[q+dt*(a+2*b+2*c+d)/6 for q,a,b,c,d in zip(state,k1,k2,k3,k4)]
                elapsed+=dt
            self.assertLess(abs(elapsed-prediction['coast']),dt+0.01)
            pos=Vec(state[0],state[1],0).normalized
            self.assertLess((pos-prediction['direction']).mag, .002)

    def test_rejects_nonintersecting_and_hyperbolic(self):
        mu=3.5316e12
        self.assertFalse(self.call('terra_deorbit_crossing',Vec(700000,0,0),Vec(0,math.sqrt(mu/700000),0),mu,660000)['valid'])
        self.assertFalse(self.call('terra_deorbit_crossing',Vec(700000,0,0),Vec(0,4000,0),mu,660000)['valid'])

    def test_rotating_target_moves_by_burn_coast_and_entry_time(self):
        mu=3.5316e12
        radius=700000.
        speed=math.sqrt(mu/radius)
        args=(Vec(radius,0,0),Vec(0,speed,0),mu,600000,660000,618000,Vec(0,1,0),Vec(0,0,1))
        fixed=self.call('terra_deorbit_candidate',*args,0,600,800)
        spin=2*math.pi/21600
        rotating=self.call('terra_deorbit_candidate',*args,spin,600,800)
        expected=(600+rotating['coast']+800)*spin*600000
        self.assertAlmostEqual(rotating['along']-fixed['along'],expected,delta=0.1)

    def test_candidate_respects_periapsis_and_crossrange(self):
        mu=3.5316e12
        r=700000.
        v=math.sqrt(mu/r)
        target=Vec(0,1,0)
        result=self.call('terra_deorbit_candidate',Vec(r,0,0),Vec(0,v,0),mu,600000,660000,618000,target,Vec(0,0,1),0,600,800)
        self.assertTrue(result['valid'])
        expected=v-math.sqrt(mu*(2/r-1/((r+618000)/2)))
        self.assertAlmostEqual(result['dv'],expected,delta=.01)
        self.assertAlmostEqual(result['crossrange'],0,delta=.01)
        polar=self.call('terra_deorbit_candidate',Vec(r,0,0),Vec(0,v,0),mu,600000,660000,618000,Vec(0,0,1),Vec(0,0,1),0,600,800)
        self.assertTrue(polar['valid'])
        self.assertAlmostEqual(abs(polar['crossrange']),math.pi*300000,delta=.1)

class DeorbitSearchTest(unittest.TestCase):
    def run_search(self, altitude, target):
        mu, body_radius = 3.5316e12, 600000.
        radius=body_radius+altitude
        speed=math.sqrt(mu/radius)
        period=2*math.pi*math.sqrt(radius**3/mu)
        body={'radius':body_radius,'mu':mu,'name':'Kerbin','position':Vec(0,0,0),'angularvel':Vec(0,0,0)}
        vessel={'orbit':{'eccentricity':0,'hasnextpatch':False,'period':period},'body':body}
        equator={'altitudeposition':lambda alt:Vec(body_radius+alt,0,0),'velocity':{'orbit':Vec(0,0,0)}}
        pole={'position':Vec(0,0,body_radius)}
        site={'altitudeposition':lambda alt:target*(body_radius+alt)}
        rt=Runtime(SOURCE.read_text().split('function terra_deorbit_node_next {')[0])
        rt.globals.update({'ship':vessel,'hasnode':False,'time':{'seconds':0},'running':True,'step':'Deorbit','lastest_status':'',
            'constant':{'pi':math.pi,'degtorad':math.pi/180,'radtodeg':180/math.pi},
            'latlng':lambda lat,lng: pole if lat==90 else equator,
            'positionat':lambda ship,ut:Vec(radius*math.cos(ut*2*math.pi/period),radius*math.sin(ut*2*math.pi/period),0),
            'velocityat':lambda ship,ut:{'orbit':Vec(-speed*math.sin(ut*2*math.pi/period),speed*math.cos(ut*2*math.pi/period),0)},
            'arctan2':lambda y,x:math.degrees(math.atan2(y,x)), 'arccos':lambda x:math.degrees(math.acos(x)),
            'arcsin':lambda x:math.degrees(math.asin(x)),'mod':lambda x,y:x%y,'round':lambda x,n=0:round(x,int(n))})
        return rt.call_timed('terra_deorbit_plan',site,ipu=2000,tick_seconds=.02)

    def test_orbital_window_at_low_and_high_altitude(self):
        for altitude in (100000,2000000):
            with self.subTest(altitude=altitude):
                result, profile=self.run_search(altitude,Vec(1,0,0))
                self.assertTrue(result['valid'],result)
                self.assertLess(abs(result['crossrange']),1)
                self.assertLess(abs(result['along']-result['desired']),150000)
                self.assertGreater(result['ut'],600)
                self.assertGreater(profile.waits,0)

    def test_pole_outside_equatorial_planning_envelope(self):
        result,_=self.run_search(100000,Vec(0,0,1))
        self.assertFalse(result['valid'])
        self.assertEqual(result['reason'],'no_window_in_entry_envelope')

if __name__ == '__main__': unittest.main()
