"""Independent central-gravity fixture executing real contingency KerboScript.

This studies the vacuum orbit raise/coast/insertion path and scheduler timing.
It does not model aerodynamic moments, atmospheric flight or runway landing.
Engine/control helpers are actuators; the guidance law is never reimplemented.
The flight logger is replaced by a passive event observer.
"""
import csv
import json
import math
from pathlib import Path

from .kos_runtime import OpcodeScheduler
from .kos_script_runtime import ScriptRuntime
from .math3d import Vec, dot, cross

ROOT = Path(__file__).resolve().parents[2]


class NervOrbitFixture:
    maximum_loop_iterations = 100000

    def __init__(self, *, fuel_units=3000, thrust_kn=120, radial_speed=200,
                 tangential_speed=2150, initial_altitude=71000):
        self.mu = 3.5316e12
        self.radius = 600000
        self.r = Vec(self.radius+initial_altitude, 0, 0)
        self.v = Vec(radial_speed, tangential_speed, 0)
        self.facing = self.v.normalized
        self.mass = 50.0
        self.fuel = float(fuel_units)
        self.isp = 800.0
        self.thrust = thrust_kn
        self.engines = [dict(ignition=True, flameout=False, availablethrust=thrust_kn/2,
                             isp=self.isp, vacuumisp=self.isp, blocked=False, uid=index) for index in (1, 2)]
        self.events = []
        self.trace = []
        self.actions = {}
        self.runtime = ScriptRuntime(ROOT, self)
        self.runtime.globals.update(self.builtins())
        self.runtime.load_source((ROOT/'Script/Libraries/Poseidon_SSTO/contingency.ks').read_text(),
                                 '0:/Libraries/Poseidon_SSTO/contingency.ks')
        self.state = {'active': True, 'mode': 'contingency_abort', 'phase': 'initialize',
                      'phase_entered': 0, 'target': {'selected': False}, 'result': {},
                      'scenario': {'rapiers_out': 4, 'nervs_out': 0}, 'nervs_were_active': True}
        g = self.runtime.globals
        g['abort_state'] = self.state
        g['time'] = {'seconds': 0.0}
        g['nervs'] = True
        g['dapthrottle'] = 0.0
        g['dap'] = {'dap_mode': 'auto', 'str_mode': 'aerostr', 'vector': {}, 'aoa': {},
                    'aerostr': {}, 'envelope': {'min_throttle': 0, 'terrain_state': 'normal'},
                    'update': lambda: None, 'set_off': lambda: None}
        self.ship = {'body': {'name': 'Kerbin', 'mu': self.mu, 'radius': self.radius,
                             'atm': {'height': 70000}}, 'status': 'FLYING',
                     'control': {'mainthrottle': 0}, 'geoposition': {'lat': 0, 'lng': 0, 'terrainheight': 0},
                     'partstitledpattern': lambda pattern: self.engines if pattern == 'LV-N' else [],
                     'oxidizer': 0}
        g['ship'] = self.ship
        g['location_constants'] = {'kerbin': {}}
        g['kerbinrunwayalt'] = {}
        self.refresh_sensors()
        self.runtime.scheduler = OpcodeScheduler(ipu=2000, tick_seconds=.02, on_tick=self.tick)

    def builtins(self):
        return {'flight_log_event': self.observe, 'abort_set_fuel_dump': lambda *args: None,
                'rapiersoff': lambda: None, 'nervson': self.nerv_on, 'nervsoff': self.nerv_off,
                'engine_blocked_by_abort': lambda kind, engine: engine['blocked'],
                'compass_for_prograde': lambda: 90, 'pitch_for_prograde': self.flight_pitch,
                'calc_aoa': lambda: 0, 'roll_for': lambda: 0}

    def resolve_name(self, name):
        if name in self.actions: return self.actions[name]
        raise NameError(name)

    def command(self, *args): pass
    def action(self, name, value): self.actions[name] = value
    def lock(self, *args): pass
    def unlock(self, *args): pass
    def observe(self, name, detail):
        # Passive: observes no physics or command state changes.
        self.events.append({'ut': self.runtime.globals.get_value('time')['seconds'],
                            'name': name, 'detail': detail})
    def nerv_on(self):
        for engine in self.engines:
            if not engine['blocked']: engine['ignition'] = True
    def nerv_off(self):
        for engine in self.engines: engine['ignition'] = False

    def flight_pitch(self):
        up = self.r.normalized
        return math.degrees(math.asin(max(-1, min(1, dot(self.v.normalized,up)))))

    def refresh_sensors(self):
        # Orbital elements derived directly from the independent physical state.
        radius = self.r.mag
        speed = self.v.mag
        h = cross(self.r,self.v).mag
        energy = speed*speed/2-self.mu/radius
        e = math.sqrt(max(0, 1+2*energy*h*h/self.mu**2))
        if energy < 0 and e < 1:
            a = -self.mu/(2*energy)
            ap = a*(1+e)-self.radius
            pe = a*(1-e)-self.radius
            if e > 1e-8:
                cos_e = max(-1, min(1, (1-radius/a)/e))
                sin_e = dot(self.r,self.v)/(e*math.sqrt(self.mu*a))
                eccentric_anomaly = math.atan2(sin_e, cos_e)
                mean_anomaly = eccentric_anomaly-e*math.sin(eccentric_anomaly)
                eta = ((math.pi-mean_anomaly) % (2*math.pi))/math.sqrt(self.mu/a**3)
            else: eta = 0
        else: ap, pe, eta = 1e12, -self.radius, 1e12
        self.ship.update(altitude=radius-self.radius, airspeed=speed, groundspeed=speed,
                         verticalspeed=dot(self.v,self.r.normalized), apoapsis=ap, periapsis=pe,
                         mass=self.mass, liquidfuel=self.fuel, bounds={'bottomalt': radius-self.radius-5},
                         up={'vector': self.r.normalized}, velocity={'orbit': self.v},
                         facing={'vector': self.facing}, orbit={'eccentricity': e, 'eta': {'apoapsis': eta}})
        for engine in self.engines:
            engine['flameout'] = self.fuel <= 0
            engine['availablethrust'] = self.thrust/2 if engine['ignition'] and self.fuel > 0 else 0

    def tick(self, dt):
        g = self.runtime.globals
        dap = g.get_value('dap')
        up = self.r.normalized
        tangent = (self.v-up*dot(self.v,up)).normalized
        if dap['str_mode'] == 'vector' and 'targetVector' in dap['vector']:
            desired = dap['vector']['targetVector'].normalized
        elif dap['str_mode'] == 'aerostr' and 'turn_pitch' in dap['aerostr']:
            pitch = math.radians(dap['aerostr']['turn_pitch'])
            desired = up*math.sin(pitch)+tangent*math.cos(pitch)
        else: desired = self.v.normalized
        # Independent slew-limited actuator, not the onboard steering law.
        current_angle = math.atan2(self.facing.y, self.facing.x)
        goal_angle = math.atan2(desired.y, desired.x)
        error = (goal_angle-current_angle+math.pi) % (2*math.pi)-math.pi
        delta = max(-math.radians(3)*dt, min(math.radians(3)*dt, error))
        self.facing = Vec(math.cos(current_angle+delta), math.sin(current_angle+delta), 0)
        throttle = max(0, min(1, g.get_value('dapthrottle')))
        self.ship['control']['mainthrottle'] = throttle
        force = sum(engine['availablethrust'] for engine in self.engines)*throttle
        fuel_t = min(self.fuel*.005, force/(self.isp*9.80665)*dt)
        self.fuel -= fuel_t/.005
        self.mass -= fuel_t
        accel_thrust = self.facing*(force/self.mass)
        # Velocity Verlet gravity integration, independent of onboard budgets.
        gravity_before = self.r*(-self.mu/self.r.mag**3)
        self.r = self.r+self.v*dt+(gravity_before+accel_thrust)*(dt*dt/2)
        gravity_after = self.r*(-self.mu/self.r.mag**3)
        self.v = self.v+(gravity_before+gravity_after)*(dt/2)+accel_thrust*dt
        g.get_value('time')['seconds'] += dt
        self.refresh_sensors()
        now = g.get_value('time')['seconds']
        if not self.trace or now-self.trace[-1]['ut'] >= 1:
            self.trace.append(dict(ut=now, phase=self.state['phase'], altitude=self.ship['altitude'],
                                   apoapsis=self.ship['apoapsis'], periapsis=self.ship['periapsis'],
                                   speed=self.v.mag, vertical_speed=self.ship['verticalspeed'],
                                   fuel=self.fuel, throttle=throttle,
                                   alignment_deg=math.degrees(math.acos(max(-1,min(1,dot(self.facing,desired)))))))

    def run(self, *, trace_path=None, events_path=None, stop_at_fallback=False):
        while self.state['active'] and self.runtime.globals.get_value('time')['seconds'] < 500:
            self.runtime.globals.get_value('contingency_update')(self.state)
            if stop_at_fallback and self.state.get('orbit_abandoned'): break
            self.runtime.scheduler.wait(0)
        result = {'success': self.state['result'].get('success', False),
                  'reason': self.state['result'].get('reason', self.state['phase']),
                  'phase': self.state['phase'], 'orbit_abandoned': self.state.get('orbit_abandoned', False),
                  'apoapsis': self.ship['apoapsis'], 'periapsis': self.ship['periapsis'],
                  'fuel': self.fuel, 'elapsed': self.runtime.globals.get_value('time')['seconds'],
                  'phases': [item['detail'] for item in self.events if item['name'] == 'contingency_phase'],
                  'ipu': 2000, 'physics_tick': .02, 'physics': 'central_gravity_vacuum_with_slew_limited_thrust',
                  'logger': 'passive_observer'}
        if trace_path:
            path = Path(trace_path); path.parent.mkdir(parents=True, exist_ok=True)
            with path.open('w', newline='') as out:
                writer = csv.DictWriter(out, fieldnames=['ut', 'phase', 'altitude', 'apoapsis', 'periapsis',
                    'speed', 'vertical_speed', 'fuel', 'throttle', 'alignment_deg'])
                writer.writeheader(); writer.writerows(self.trace)
        if events_path:
            path = Path(events_path); path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(json.dumps({'result': result, 'events': self.events}, indent=2)+'\n')
        return result
