@lazyglobal off.
// Orbital maneuver planners for POS.
//
// Every plan_* function takes one lexicon of named inputs (SI units, degrees)
// and returns
//   lex("ok", bool, "reason", text, "burns", list(burn, ...), "notes", list(text, ...))
//   burn = lex("label", text, "node", list(ut, radial, normal, prograde), "dv", m/s)
// Planners never warp or steer and leave no maneuver nodes behind. A few add
// the finished plan for one tick to read KSP's own patched-conic prediction,
// and remove it again (omp_ksp_patch).
//
// Frame: all vectors here live in an inertial, right-handed frame built from
// orbital elements: x along the solar prime vector, z along the body's north.
// It does not turn with the planet and does not move with the ship, so a
// planner may run over many physics ticks. POSITIONAT and BODY:POSITION do
// both, which puts metres to kilometres of error in a slow planner.
//
// An orbit is a lexicon from omp_make: a, e, slr (semi-latus rectum), px, qx,
// wx (unit vectors: periapsis, 90 degrees ahead, orbit normal), n (mean motion,
// rad/s), tp (a periapsis time), period, rp, ra, mu, root.
RUNONCEPATH("0:/Libraries/lib_orbital_nodes.ks").

global omp_deg is constant:radtodeg.
global omp_rad is constant:degtorad.
global omp_circle is 2*constant:pi.
// What an hour of waiting is worth when a later, cheaper burn exists (m/s). KSP
// caps the warp in low orbits (100x at 30 km above the Mun): 18 h there took ten
// real minutes to save 42 m/s.
global omp_patience is 3.
// Time needed to point the craft before a burn starts (s).
global omp_pointing_time is 60.

// ---------------------------------------------------------------- results

function omp_fail {
    parameter reason.
    return lex("ok",false,"reason",reason,"burns",list(),"notes",list()).
}

function omp_plan {
    parameter burns, notes is list().
    return lex("ok",true,"reason","","burns",burns,"notes",notes).
}

function omp_input {
    parameter inputs, key, default_value.
    if inputs:haskey(key) { return inputs[key]. }
    return default_value.
}

function omp_km {
    parameter meters.
    if abs(meters) < 100000 { return round(meters/1000,1)+" km". }
    return round(meters/1000,0)+" km".
}

function omp_duration {
    parameter seconds.
    if seconds < 120 { return round(seconds,0)+" s". }
    if seconds < 7200 { return round(seconds/60,0)+" min". }
    return round(seconds/3600,1)+" h".
}

// ---------------------------------------------------------------- small maths

function omp_clamp {
    parameter value, low, high.
    return max(low,min(high,value)).
}

function omp_wrap {
    parameter angle.
    set angle to mod(angle,360).
    if angle < 0 { return angle+360. }
    return angle.
}

function omp_wrap180 {
    parameter angle.
    set angle to omp_wrap(angle).
    if angle > 180 { return angle-360. }
    return angle.
}

function omp_unit {
    parameter vector, fallback.
    if vector:mag < 0.000000001 { return fallback. }
    return vector:normalized.
}

// Lowest value of a function on [low, high]: samples first, so several local
// minima are fine, then golden section around the best sample.
function omp_minimise {
    parameter cost, low, high, samples is 12, passes is 22.
    local spacing is (high-low)/samples.
    local best_x is low.
    local best_cost is cost(low).
    local index is 1.
    until index > samples {
        local x is low+index*spacing.
        local value is cost(x).
        if value < best_cost { set best_cost to value. set best_x to x. }
        set index to index+1.
    }
    local left is max(low,best_x-spacing).
    local right is min(high,best_x+spacing).
    local x1 is right-0.618034*(right-left).
    local x2 is left+0.618034*(right-left).
    local f1 is cost(x1).
    local f2 is cost(x2).
    set index to 0.
    until index >= passes {
        if f1 < f2 {
            set right to x2. set x2 to x1. set f2 to f1.
            set x1 to right-0.618034*(right-left).
            set f1 to cost(x1).
        } else {
            set left to x1. set x1 to x2. set f1 to f2.
            set x2 to left+0.618034*(right-left).
            set f2 to cost(x2).
        }
        set index to index+1.
    }
    if min(f1,f2) >= best_cost { return best_x. }
    if f1 < f2 { return x1. }
    return x2.
}

// ---------------------------------------------------------------- orbits

function omp_make {
    parameter sma, ecc, slr, px, qx, wx, periapsis_ut, mu.
    local o is lex("a",sma,"e",ecc,"slr",slr,"px",px,"qx",qx,"wx",wx,
        "n",sqrt(mu/abs(sma)^3),"tp",periapsis_ut,"mu",mu,"rp",slr/(1+ecc),
        "root",sqrt(slr/abs(sma)),"ra",-1,"period",-1).
    if ecc < 1 {
        set o["ra"] to slr/(1-ecc).
        set o["period"] to omp_circle/o["n"].
    }
    return o.
}

function omp_elements {
    parameter sma, ecc, inclination_deg, lan_deg, argument_deg, mean_deg, epoch_ut, mu.
    local cl is cos(lan_deg).
    local sl is sin(lan_deg).
    local cw is cos(argument_deg).
    local sw is sin(argument_deg).
    local ci is cos(inclination_deg).
    local si is sin(inclination_deg).
    return omp_make(sma,ecc,abs(sma)*abs(1-ecc^2),
        V(cl*cw-sl*sw*ci,sl*cw+cl*sw*ci,sw*si),
        V(-cl*sw-sl*cw*ci,-sl*sw+cl*cw*ci,cw*si),
        V(sl*si,-cl*si,ci),
        epoch_ut-mean_deg*omp_rad/sqrt(mu/abs(sma)^3),mu).
}

// The orbit of a vessel, a body or a KSP orbit patch. Off rails KSP rewrites
// the elements every tick; the epoch check rejects a read across two ticks.
function omp_orbit {
    parameter source.
    local epoch_ut is source:epoch.
    until false {
        local o is omp_elements(source:semimajoraxis,source:eccentricity,source:inclination,
            source:lan,source:argumentofperiapsis,source:meananomalyatepoch,epoch_ut,source:body:mu).
        if source:epoch = epoch_ut { return o. }
        set epoch_ut to source:epoch.
    }
}

// Seconds from periapsis to a true anomaly, -180..180 degrees.
function omp_since_periapsis {
    parameter o, ta.
    local ecc is o["e"].
    if ecc < 1 {
        local ea is arctan2(o["root"]*sin(ta),ecc+cos(ta)).
        return (ea*omp_rad-ecc*sin(ea))/o["n"].
    }
    local sinh_f is o["root"]*sin(ta)/max(0.0000000001,1+ecc*cos(ta)).
    local f_abs is ln(abs(sinh_f)+sqrt(sinh_f^2+1)).
    if sinh_f < 0 { set f_abs to -f_abs. }
    return (ecc*sinh_f-f_abs)/o["n"].
}

function omp_from_state {
    parameter position, velocity_vector, ut, mu.
    local h is vcrs(position,velocity_vector).
    local wx is h:normalized.
    local distance is position:mag.
    local inverse_a is 2/distance-velocity_vector:sqrmagnitude/mu.
    if abs(inverse_a*distance) < 0.0000000001 { set inverse_a to 0.0000000001/distance. }
    // Not "vector/number": kOS rounds that to seven digits.
    local ecc_vector is vcrs(velocity_vector,h)*(1/mu)-position*(1/distance).
    local px is omp_unit(ecc_vector,position:normalized).
    local qx is vcrs(wx,px).
    local o is omp_make(1/inverse_a,ecc_vector:mag,h:sqrmagnitude/mu,px,qx,wx,0,mu).
    set o["tp"] to ut-omp_since_periapsis(o,arctan2(vdot(position,qx),vdot(position,px))).
    return o.
}

// Position and velocity at a time: list(position, velocity).
function omp_state {
    parameter o, ut.
    local ecc is o["e"].
    local mean is o["n"]*(ut-o["tp"]).
    local move is 1.
    local count is 0.
    if ecc < 1 {
        set mean to mod(mean,omp_circle).
        if mean > constant:pi { set mean to mean-omp_circle. }
        else if mean < -constant:pi { set mean to mean+omp_circle. }
        local flip is 1.
        if mean < 0 { set flip to -1. set mean to -mean. }
        local sm is sin(mean*omp_deg).
        local ea is mean+ecc*sm/(1-sin((mean+ecc)*omp_deg)+sm).
        until abs(move) < 0.00001 or count > 12 {
            local es is ecc*sin(ea*omp_deg).
            local slope is 1-ecc*cos(ea*omp_deg).
            local miss is ea-es-mean.
            set move to miss/(slope-miss*es/(2*slope)).
            set ea to ea-move.
            set count to count+1.
        }
        set ea to ea*flip*omp_deg.
        local ce is cos(ea).
        local se is sin(ea).
        local rate is o["a"]*o["n"]/(1-ecc*ce).
        return list(o["px"]*(o["a"]*(ce-ecc))+o["qx"]*(o["a"]*o["root"]*se),
            o["qx"]*(rate*o["root"]*ce)-o["px"]*(rate*se)).
    }
    local flip is 1.
    if mean < 0 { set flip to -1. set mean to -mean. }
    local f is min((6*mean/ecc)^(1/3),ln(2*mean/ecc+1.8)).
    until abs(move) < 0.000001 or count > 30 {
        local grow is constant:e^f.
        set move to (ecc*(grow-1/grow)/2-f-mean)/(ecc*(grow+1/grow)/2-1).
        set f to f-omp_clamp(move,-2,2).
        set count to count+1.
    }
    local grow is constant:e^(f*flip).
    local ch is (grow+1/grow)/2.
    local sh is (grow-1/grow)/2.
    local size is -o["a"].
    local rate is size*o["n"]/(ecc*ch-1).
    return list(o["px"]*(size*(ecc-ch))+o["qx"]*(size*o["root"]*sh),
        o["qx"]*(rate*o["root"]*ch)-o["px"]*(rate*sh)).
}

function omp_state_at_ta {
    parameter o, ta.
    local ct is cos(ta).
    local st is sin(ta).
    local distance is o["slr"]/(1+o["e"]*ct).
    local rate is sqrt(o["mu"]/o["slr"]).
    return list((o["px"]*ct+o["qx"]*st)*distance,o["qx"]*(rate*(o["e"]+ct))-o["px"]*(rate*st)).
}

// First time at or after EARLIEST that the orbit reaches a true anomaly, or -1.
function omp_ut_at_ta {
    parameter o, ta, earliest.
    if o["e"] >= 1 and 1+o["e"]*cos(ta) < 0.000001 { return -1. }
    local ut is o["tp"]+omp_since_periapsis(o,ta).
    if o["e"] < 1 { return ut+ceiling((earliest-ut)/o["period"])*o["period"]. }
    if ut < earliest { return -1. }
    return ut.
}

// True anomaly 0..180 where the orbit has a given radius, -1 when it never has.
function omp_ta_at_radius {
    parameter o, radius.
    if o["e"] < 0.0000001 { return -1. }
    local cosine is (o["slr"]/radius-1)/o["e"].
    if abs(cosine) > 1.000001 { return -1. }
    return arccos(omp_clamp(cosine,-1,1)).
}

function omp_ta_of {
    parameter o, vector.
    return arctan2(vdot(vector,o["qx"]),vdot(vector,o["px"])).
}

function omp_inclination {
    parameter o.
    return arccos(omp_clamp(o["wx"]:z,-1,1)).
}

// Speed at radius NEAR on the ellipse whose apsides are NEAR and FAR.
function omp_apsis_speed {
    parameter near, far, mu.
    return sqrt(2*mu*far/(near*(near+far))).
}

// Direction of flight along the local horizontal, in the orbit plane.
function omp_forward {
    parameter o, position.
    return vcrs(o["wx"],position:normalized).
}

// Change of velocity as a burn. The orbit is the one before the burn.
function omp_burn {
    parameter label, o, ut, new_velocity.
    local now_velocity is omp_state(o,ut)[1].
    local along is now_velocity:normalized.
    local change is new_velocity-now_velocity.
    return lex("label",label,"node",list(ut,vdot(change,vcrs(along,o["wx"])),
        vdot(change,o["wx"]),vdot(change,along)),"dv",change:mag).
}

// ---------------------------------------------------------------- engines, timing, limits

// Radius of the sphere of influence. The Sun has none: its SOIRADIUS is
// infinite, and kOS stops a script that reads it.
function omp_soi {
    parameter around.
    if around:hasbody { return around:soiradius. }
    return 1e30.
}

// Thrust (kN) and exhaust speed (m/s) for burns in space. POS lights the
// nuclear engines for a node, so they count even while they are shut down.
function omp_engine {
    local thrust is 0.
    local flow is 0.
    for engine_part in ship:partstitledpattern("LV-N") {
        local part_thrust is engine_part:possiblethrustat(0).
        if part_thrust > 0 {
            set thrust to thrust+part_thrust.
            set flow to flow+part_thrust/max(1,engine_part:visp).
        }
    }
    if thrust > 0 { return lex("thrust",thrust,"exhaust",thrust/flow*constant:g0). }
    if ship:availablethrust > 0 and ship_isp() > 0 {
        return lex("thrust",ship:availablethrust,"exhaust",ship_isp()*constant:g0).
    }
    return lex("thrust",ship:mass*3,"exhaust",7800).
}

function omp_burn_seconds {
    parameter dv, engine is omp_engine().
    return ship:mass*engine["exhaust"]/engine["thrust"]*(1-constant:e^(-dv/engine["exhaust"])).
}

// A node is one instant; a burn over a long arc ends beside the planned path.
// Flown 2026-12-24: 832 m/s in 8 min of a 33 min orbit moved a Mun periapsis
// from 30 to -96 km, and 11 m/s an hour later put it back.
function omp_long_burn_note {
    parameter notes, dv, around_period.
    local burn_s is omp_burn_seconds(dv).
    if burn_s > around_period/12 {
        notes:add("The burn takes "+omp_duration(burn_s)+", so the real path will miss by some margin: use Correct an encounter about an hour after it.").
    }
}

// Shortest useful time from now to a node: point the craft, then half the burn.
function omp_lead {
    parameter dv.
    return omp_pointing_time+omp_burn_seconds(dv/2)+15.
}

// Lowest radius an orbit may dip to without hitting air or ground.
function omp_floor {
    parameter around.
    if around:atm:exists { return around:radius+around:atm:height. }
    return around:radius+8000.
}

function omp_low_note {
    parameter notes, around, lowest_radius.
    if lowest_radius < around:radius { notes:add("WARNING: periapsis is below the surface."). }
    else if lowest_radius < omp_floor(around) {
        if around:atm:exists { notes:add("WARNING: periapsis is inside the atmosphere."). }
        else { notes:add("WARNING: periapsis is only "+omp_km(lowest_radius-around:radius)+" above the surface."). }
    }
}

// ---------------------------------------------------------------- KSP's own prediction

// Adds the burns as nodes, reads the orbit KSP predicts around a body and
// removes the nodes. SKIP passes over that many earlier visits to the body.
function omp_ksp_patch {
    parameter burns, wanted_body, skip is 0.
    local result is lex("found",false).
    if hasnode { return result. }
    local probes is list().
    for burn in burns {
        local n is burn["node"].
        local probe is node(n[0],n[1],n[2],n[3]).
        add probe.
        probes:add(probe).
    }
    // NEXTNODE and HASNODE stay cached for the tick in which a node is added.
    wait 0.
    local patch is probes[probes:length-1]:orbit.
    local hops is 0.
    until hops > 6 {
        if patch:body:name = wanted_body:name {
            if skip > 0 { set skip to skip-1. }
            else {
                set result["found"] to true.
                set result["periapsis"] to patch:periapsis.
                set result["apoapsis"] to patch:apoapsis.
                set result["inclination"] to patch:inclination.
                set result["orbit"] to omp_orbit(patch).
                break.
            }
        }
        if not patch:hasnextpatch { break. }
        set patch to patch:nextpatch.
        set hops to hops+1.
    }
    for probe in probes { remove probe. }
    wait 0.
    return result.
}

// ---------------------------------------------------------------- targeting

// Smallest change of a velocity that brings every residual to zero. RESIDUALS
// takes the change (vector) and returns one or two numbers scaled so that 1 is
// good enough, or an empty list when the path makes no sense.
function omp_correct {
    parameter residuals, change is V(0,0,0), probe_step is 0.05, max_passes is 14.
    local result is lex("ok",false,"change",change).
    local errors is residuals(change).
    local pass is 0.
    local fine is 1.
    local size is 0.
    until pass >= max_passes {
        if errors:length = 0 { return result. }
        set size to abs(errors[0]).
        if errors:length > 1 { set size to max(size,abs(errors[1])). }
        if size < 1 { set result["ok"] to true. set result["change"] to change. return result. }
        local gx is residuals(change+V(probe_step,0,0)).
        local gy is residuals(change+V(0,probe_step,0)).
        local gz is residuals(change+V(0,0,probe_step)).
        if gx:length = 0 or gy:length = 0 or gz:length = 0 { return result. }
        local slope is V(gx[0]-errors[0],gy[0]-errors[0],gz[0]-errors[0])*(1/probe_step).
        // Months before an encounter 1 mm/s moves the passage by kilometers and
        // rounding shows: what 0.5 mm/s changes is close enough.
        set fine to max(1,0.0005*slope:mag).
        local move is V(0,0,0).
        if errors:length = 1 { set move to slope*(-errors[0]/max(0.0000000001,slope:sqrmagnitude)). }
        else {
            local slope2 is V(gx[1]-errors[1],gy[1]-errors[1],gz[1]-errors[1])*(1/probe_step).
            local aa is slope:sqrmagnitude.
            local ab is vdot(slope,slope2).
            local bb is slope2:sqrmagnitude.
            local det is aa*bb-ab*ab.
            if abs(det) < 0.0000000001*aa*bb { return result. }
            set move to slope*((ab*errors[1]-bb*errors[0])/det)+slope2*((ab*errors[0]-aa*errors[1])/det).
        }
        if move:mag > 200 { set move to move:normalized*200. }
        // Halve a step that makes things worse.
        local tries is 0.
        until tries > 5 {
            local trial is residuals(change+move).
            if trial:length > 0 {
                local trial_size is abs(trial[0]).
                if trial:length > 1 { set trial_size to max(trial_size,abs(trial[1])). }
                if trial_size < size or trial_size < 1 {
                    set change to change+move.
                    set errors to trial.
                    break.
                }
            }
            set move to move*0.5.
            set tries to tries+1.
        }
        if tries > 5 { break. }
        set pass to pass+1.
    }
    set result["ok"] to size < fine.
    set result["change"] to change.
    return result.
}

// Follow a state around a moon out of its sphere of influence. Returns the
// orbit around the parent, or an empty lexicon when the path does not leave.
function omp_leave_soi {
    parameter position, velocity_vector, ut, moon_mu, soi, moon_orbit.
    local track is omp_from_state(position,velocity_vector,ut,moon_mu).
    if track["e"] < 1 and track["ra"] <= soi { return lex(). }
    local exit_ta is omp_ta_at_radius(track,soi).
    if exit_ta < 0 { return lex(). }
    local exit_ut is omp_ut_at_ta(track,exit_ta,ut).
    if exit_ut < 0 { return lex(). }
    local leaving is omp_state_at_ta(track,exit_ta).
    local moon_state is omp_state(moon_orbit,exit_ut).
    return omp_from_state(leaving[0]+moon_state[0],leaving[1]+moon_state[1],exit_ut,moon_orbit["mu"]).
}

// Where a path around the parent meets a moon. Without a sphere of influence
// (SOI 0) this is the closest approach ignoring the moon's gravity; with it,
// the entry point. Returns list(relative position, relative velocity, ut) or
// an empty list when the path misses the sphere.
function omp_meet {
    parameter track, moon_orbit, soi, guess_ut.
    local ut is guess_ut.
    local position is V(0,0,0).
    local speed is V(0,0,0).
    local move is 1000.
    local count is 0.
    until abs(move) < 0.5 or count > 10 {
        local craft_state is omp_state(track,ut).
        local moon_state is omp_state(moon_orbit,ut).
        set position to craft_state[0]-moon_state[0].
        set speed to craft_state[1]-moon_state[1].
        // Newton on position*speed = 0. Both paths curve, which matters where the
        // sphere is large against the orbit (Ike).
        local slope is speed:sqrmagnitude+track["mu"]*vdot(position,
            moon_state[0]*(1/moon_state[0]:mag^3)-craft_state[0]*(1/craft_state[0]:mag^3)).
        set move to -vdot(position,speed)/max(1,max(0.3*speed:sqrmagnitude,slope)).
        if abs(move) >= 0.5 { set ut to ut+move. }
        set count to count+1.
    }
    if soi = 0 { return list(position,speed,ut). }
    if position:mag >= soi { return list(). }
    set move to -sqrt(soi^2-position:sqrmagnitude)/speed:mag.
    set count to 0.
    until abs(move) < 0.02 or count > 10 {
        set ut to ut+move.
        local craft_state is omp_state(track,ut).
        local moon_state is omp_state(moon_orbit,ut).
        set position to craft_state[0]-moon_state[0].
        set speed to craft_state[1]-moon_state[1].
        set move to (soi-position:mag)*position:mag/vdot(position,speed).
        set count to count+1.
    }
    return list(position,speed,ut).
}

// What a path does at a moon, for encounters KSP does not show. KSP's map misses
// them from parking orbits steeper than about 45 deg to the moon's orbit, yet
// the craft does arrive (measured 2026-12-24: 30.0 and 29.9 km for 30 asked).
function omp_unseen_note {
    parameter track, moon, meet_ut.
    local entry is omp_meet(track,omp_orbit(moon:orbit),moon:soiradius,meet_ut).
    if entry:length = 0 { return "WARNING: the path misses "+moon:name+". Do not burn.". }
    local passage is omp_from_state(entry[0],entry[1],entry[2],moon:mu).
    return moon:name+" periapsis "+omp_km(passage["rp"]-moon:radius)+", inclination "+round(omp_inclination(passage),1)+
        " deg. KSP's map does not show encounters from orbits this steep; the path is right.".
}

// Velocity at a point whose escape path leaves with a given velocity far away.
function omp_escape_velocity {
    parameter position, far_velocity, mu.
    local speed is far_velocity:mag.
    local out is position:normalized.
    local along is far_velocity*(1/speed).
    local d is sqrt(mu/(position:mag*max(0.000001,1+vdot(out,along)))+speed^2/4).
    return along*(d+speed/2)+out*(d-speed/2).
}

// ---------------------------------------------------------------- return from a moon

// Inputs: periapsis (m above the planet), inclination (deg around the planet,
// -1 = cheapest). Optional max_wait (s, default half a month of the moon).
//
// The burn has an ejection point and direction: the craft must leave the moon
// against the moon's motion. The search covers the burn time, the radial part
// of the departure and its direction; the best one is refined on the exact
// patched-conic path. An orbit whose plane does not hold the wanted direction
// costs plane change now, or waiting until the moon has turned into the plane.
function plan_moon_return {
    parameter inputs.
    local moon is ship:body.
    if not moon:hasbody { return omp_fail(moon:name+" is not a moon."). }
    local planet is moon:body.
    if not planet:hasbody { return omp_fail(moon:name+" is a planet. Use a transfer planner to leave it."). }
    local goal is planet:radius+inputs["periapsis"].
    local wanted_inclination is omp_input(inputs,"inclination",-1).
    local moon_orbit is omp_orbit(moon:orbit).
    if inputs["periapsis"] < 0 { return omp_fail("The periapsis is below the surface of "+planet:name+"."). }
    if goal > 0.9*moon_orbit["rp"] { return omp_fail("The periapsis must be well below the orbit of "+moon:name+"."). }
    local o is omp_orbit(ship:orbit).
    local soi is moon:soiradius.
    local planet_mu is planet:mu.
    local hours is 1/3600.
    // Mean coast to the edge of the sphere of influence, from a tangential burn.
    local moon_speed is sqrt(planet_mu/moon_orbit["a"]).
    local slow is omp_apsis_speed(moon_orbit["a"],goal,planet_mu).
    local out_speed is max(moon_speed-slow,1.05*sqrt(2*moon:mu/soi)).
    local start_radius is min(o["a"],soi/2).
    if o["e"] >= 1 { set start_radius to o["rp"]. }
    local far_speed is sqrt(max(100,out_speed^2-2*moon:mu/soi)).
    local rough_dv is max(0,sqrt(far_speed^2+2*moon:mu/start_radius)-sqrt(moon:mu/start_radius)).
    local rough_path is omp_from_state(V(start_radius,0,0),V(0,sqrt(out_speed^2+2*moon:mu/start_radius-2*moon:mu/soi),0),0,moon:mu).
    local coast is omp_since_periapsis(rough_path,omp_ta_at_radius(rough_path,soi)).

    // Velocity the craft needs at the edge, relative to the moon: RISE is the
    // radial speed around the planet, HEADING the direction north of east.
    local function edge_velocity {
        parameter moon_state, rise, course.
        local distance is moon_state[0]:mag.
        local up_axis is moon_state[0]*(1/distance).
        local east is vcrs(V(0,0,1),up_axis):normalized.
        local flat is sqrt((rise^2+2*planet_mu*(1/goal-1/distance))/(distance^2/goal^2-1)).
        return up_axis*rise+east*(flat*cos(course))+vcrs(up_axis,east)*(flat*sin(course))-moon_state[1].
    }
    local function departure {
        parameter craft_state, moon_state, rise, course.
        local edge is edge_velocity(moon_state,rise,course).
        local far is sqrt(max(edge:sqrmagnitude/50,edge:sqrmagnitude-2*moon:mu/soi)).
        return omp_escape_velocity(craft_state[0],edge:normalized*far,moon:mu).
    }
    // Headings that give the wanted inclination at the moon's latitude.
    local function courses {
        parameter moon_state.
        local up_axis is moon_state[0]:normalized.
        local east is vcrs(V(0,0,1),up_axis):normalized.
        local latitude_cos is sqrt(max(0.0001,1-up_axis:z^2)).
        if wanted_inclination < 0 {
            return list(arctan2(vdot(moon_state[1],vcrs(up_axis,east)),vdot(moon_state[1],east))).
        }
        local angle is arccos(omp_clamp(cos(wanted_inclination)/latitude_cos,-1,1)).
        if angle < 0.01 or angle > 179.99 { return list(angle). }
        return list(angle,-angle).
    }
    local function cost_at {
        parameter ut, rise, course.
        local craft_state is omp_state(o,ut).
        local moon_state is omp_state(moon_orbit,ut+coast).
        return (departure(craft_state,moon_state,rise,course)-craft_state[1]):mag.
    }

    // Look at one revolution now and, for a month of the moon, at later ones.
    local earliest is time:seconds+omp_lead(rough_dv).
    local best is lex("score",1e30).
    local soonest is lex("score",1e30).
    local max_wait is omp_input(inputs,"max_wait",moon_orbit["period"]/2).
    local revolutions is 1.
    local span is 0.
    if o["e"] < 1 {
        set span to o["period"].
        set revolutions to 1+min(16,floor(max_wait/o["period"])).
    } else {
        local exit_ut is omp_ut_at_ta(o,omp_ta_at_radius(o,soi),0).
        set span to (exit_ut-earliest)*0.8.
        if span <= 0 { return omp_fail("The craft leaves "+moon:name+" too soon for a burn. Correct the path around "+planet:name+"."). }
    }
    local revolution is 0.
    until revolution >= revolutions {
        local start_ut is earliest.
        if revolutions > 1 { set start_ut to earliest+round(revolution*max_wait/(revolutions-1)/o["period"])*o["period"]. }
        local moon_state is omp_state(moon_orbit,start_ut+span/2+coast).
        local index is 0.
        until index >= 24 {
            local ut is start_ut+span*index/24.
            local craft_state is omp_state(o,ut).
            for course in courses(moon_state) {
                local dv is (departure(craft_state,moon_state,0,course)-craft_state[1]):mag.
                local score is dv+omp_patience*(ut-earliest)*hours.
                if score < best["score"] { set best to lex("score",score,"dv",dv,"ut",ut,"rise",0,"course",course). }
                if revolution = 0 and dv < soonest["score"] { set soonest to lex("score",dv,"dv",dv,"ut",ut,"rise",0,"course",course). }
            }
            set index to index+1.
        }
        set revolution to revolution+1.
    }

    // Pattern search around the best point.
    local function polish {
        parameter point.
        local ut_step is span/48.
        local rise_step is moon_speed/10.
        local turn_step is 4.
        if wanted_inclination >= 0 { set turn_step to 0. }
        local round_number is 0.
        until round_number >= 7 {
            local trials is list(list(ut_step,0,0),list(-ut_step,0,0),list(0,rise_step,0),list(0,-rise_step,0)).
            if turn_step > 0 { trials:add(list(0,0,turn_step)). trials:add(list(0,0,-turn_step)). }
            local better is false.
            for trial in trials {
                local ut is max(earliest,point["ut"]+trial[0]).
                local dv is cost_at(ut,point["rise"]+trial[1],point["course"]+trial[2]).
                if dv < point["dv"]-0.01 {
                    set point["dv"] to dv.
                    set point["ut"] to ut.
                    set point["rise"] to point["rise"]+trial[1].
                    set point["course"] to point["course"]+trial[2].
                    set better to true.
                }
            }
            if not better {
                set ut_step to ut_step/2.
                set rise_step to rise_step/2.
                set turn_step to turn_step/2.
                set round_number to round_number+1.
            }
        }
        return point.
    }
    set best to polish(best).

    // Exact path: change the burn as little as possible until the periapsis
    // (and inclination) come out right.
    local aim is goal.
    local tilt is wanted_inclination.
    local function solve {
        parameter ut, start_velocity.
        local craft_state is omp_state(o,ut).
        local residuals is {
            parameter change.
            local after is omp_leave_soi(craft_state[0],start_velocity+change,ut,moon:mu,soi,moon_orbit).
            if after:length = 0 { return list(). }
            // The root of the radius is nearly linear in the burn.
            local miss is (sqrt(after["rp"])-sqrt(aim))*2*sqrt(aim)/20.
            if wanted_inclination < 0 { return list(miss). }
            return list(miss,(omp_inclination(after)-tilt)*50).
        }.
        local fix is omp_correct(residuals).
        local velocity_after is start_velocity+fix["change"].
        return lex("ok",fix["ok"],"velocity",velocity_after,"dv",(velocity_after-craft_state[1]):mag,"ut",ut).
    }
    local craft_state is omp_state(o,best["ut"]).
    local answer is solve(best["ut"],departure(craft_state,omp_state(moon_orbit,best["ut"]+coast),best["rise"],best["course"])).
    if not answer["ok"] { return omp_fail("No escape path from this orbit reaches that periapsis."). }
    // Slide the burn along the orbit while that saves propellant.
    local slide is span/40.
    until slide < span/400 {
        local improved is false.
        for direction in list(1,-1) {
            local ut is answer["ut"]+direction*slide.
            if not improved and ut >= earliest {
                // Turn the burn with the orbit so that the start is close.
                local old_state is omp_state(o,answer["ut"]).
                local new_state is omp_state(o,ut).
                local gain is answer["velocity"]-old_state[1].
                local old_out is old_state[0]:normalized.
                local new_out is new_state[0]:normalized.
                local turned is new_out*vdot(gain,old_out)+o["wx"]*vdot(gain,o["wx"])+
                    vcrs(o["wx"],new_out)*vdot(gain,vcrs(o["wx"],old_out)).
                local trial is solve(ut,new_state[1]+turned).
                if trial["ok"] and trial["dv"] < answer["dv"]-0.02 { set answer to trial. set improved to true. }
            }
        }
        if not improved { set slide to slide/3. }
    }

    // KSP has the last word.
    local burn is omp_burn("Ejection from "+moon:name,o,answer["ut"],answer["velocity"]).
    local seen is omp_ksp_patch(list(burn),planet).
    local tries is 0.
    until not seen["found"] or tries >= 3 or (abs(seen["periapsis"]-inputs["periapsis"]) < 300 and
        (wanted_inclination < 0 or abs(seen["inclination"]-wanted_inclination) < 0.05)) {
        set aim to max(goal*0.2,aim-(seen["periapsis"]-inputs["periapsis"])).
        if wanted_inclination >= 0 { set tilt to tilt-(seen["inclination"]-wanted_inclination). }
        local again is solve(answer["ut"],answer["velocity"]).
        if not again["ok"] { break. }
        set answer to again.
        set burn to omp_burn("Ejection from "+moon:name,o,answer["ut"],answer["velocity"]).
        set seen to omp_ksp_patch(list(burn),planet).
        set tries to tries+1.
    }
    local notes is list().
    if seen["found"] {
        notes:add(planet:name+" periapsis "+omp_km(seen["periapsis"])+", inclination "+round(seen["inclination"],1)+" deg.").
        if wanted_inclination >= 0 and abs(seen["inclination"]-wanted_inclination) > 0.5 {
            notes:add("Inclination "+round(wanted_inclination,1)+" deg is not possible from here.").
        }
    } else { notes:add("KSP shows no path to "+planet:name+" yet: check the map before burning."). }
    local waiting is answer["ut"]-earliest.
    if waiting > 2*max(span,1) {
        notes:add("Waits "+omp_duration(waiting)+" for the orbit plane; leaving now costs about "+round(max(0,soonest["dv"]-best["dv"]),0)+" m/s more.").
    }
    if goal < omp_floor(planet) and planet:atm:exists { notes:add("The periapsis is inside the atmosphere of "+planet:name+"."). }
    return omp_plan(list(burn),notes).
}

// Velocities of the path from one point to another in a given time, less than
// one revolution, travelling counterclockwise around NORMAL. When the points
// are opposite each other the path stays in the plane of NORMAL. Returns
// list(start velocity, end velocity). Izzo's method with Lancaster's time
// equation; two or three iterations, about 500 opcodes.
function omp_lambert {
    parameter position1, position2, flight_time, mu, normal.
    local r1 is position1:mag.
    local r2 is position2:mag.
    local out1 is position1*(1/r1).
    local out2 is position2*(1/r2).
    local chord is (position2-position1):mag.
    local half_sum is (r1+r2+chord)/2.
    local lambda is sqrt(max(0,1-chord/half_sum)).
    local axis is vcrs(out1,out2).
    if axis:mag < 0.0000001 { set axis to vxcl(out1,normal):normalized. }
    else {
        set axis to axis:normalized.
        if vdot(axis,normal) < 0 { set axis to -axis. set lambda to -lambda. }
    }
    local goal is sqrt(2*mu/half_sum^3)*flight_time.
    local lambda2 is lambda^2.
    local lambda3 is lambda*lambda2.
    local goal0 is arccos(omp_clamp(lambda,-1,1))*omp_rad+lambda*sqrt(max(0,1-lambda2)).
    local goal1 is 2/3*(1-lambda3).
    local x is 0.
    if goal >= goal0 { set x to (goal0/goal)^(2/3)-1. }
    else if goal < goal1 { set x to 2.5*goal1*(goal1-goal)/(goal*(1-lambda2*lambda3))+1. }
    else { set x to (goal0/goal)^(ln(goal1/goal0)/ln(2))-1. }
    local count is 0.
    local change is 1.
    until abs(change) < 0.00001 or count > 10 {
        local gap is 1-x*x.
        if abs(gap) < 0.0000001 { set x to x+0.0000005. set gap to 1-x*x. }
        local y is sqrt(1-lambda2*gap).
        local root is sqrt(abs(gap)).
        local angle_part is 0.
        if gap > 0 { set angle_part to arccos(omp_clamp(x*y+lambda*gap,-1,1))*omp_rad. }
        else { set angle_part to ln(max(0.0000000001,root*(y-lambda*x)+x*y+lambda*gap)). }
        local now_time is (angle_part/root-x+lambda*y)/gap.
        local d1 is (3*now_time*x-2+2*lambda3*x/y)/gap.
        local d2 is (3*now_time+5*x*d1+2*(1-lambda2)*lambda3/y^3)/gap.
        local d3 is (7*x*d2+8*d1-6*(1-lambda2)*lambda2*lambda3*x/y^5)/gap.
        local miss is now_time-goal.
        set change to miss*(d1^2-miss*d2/2)/(d1*(d1^2-miss*d2)+d3*miss^2/6).
        set x to max(-0.999999,x-change).
        set count to count+1.
    }
    local y is sqrt(1-lambda2*(1-x*x)).
    local gamma is sqrt(mu*half_sum/2).
    local rho is (r1-r2)/chord.
    local sigma is sqrt(max(0,1-rho^2)).
    local part1 is lambda*y-x.
    local part2 is rho*(lambda*y+x).
    local cross_speed is gamma*sigma*(y+lambda*x).
    return list(out1*(gamma*(part1-part2)/r1)+vcrs(axis,out1)*(cross_speed/r1),
        out2*(-gamma*(part1+part2)/r2)+vcrs(axis,out2)*(cross_speed/r2)).
}

// ---------------------------------------------------------------- transfer to a moon

// A body from a body or its name, as a list with one entry; empty when unknown.
function omp_find_body {
    parameter wanted.
    if not wanted:istype("String") { return list(wanted). }
    if wanted = "" or not bodyexists(wanted) { return list(). }
    return list(body(wanted)).
}

// Angular momentum (per mass) around a body that gives a periapsis radius, for
// a craft that has the relative speed SPEED at distance DISTANCE.
function omp_wanted_momentum {
    parameter radius, speed, distance, mu.
    return radius*sqrt(max(1,speed^2-2*mu/distance+2*mu/radius)).
}

// Inputs: moon (name), periapsis (m), direction (prograde or retrograde around
// the moon), free_return (true = swing back to the planet without a burn).
// Optional: max_wait (s), return_periapsis (m, free return only).
//
// One burn along the orbit when the moon crosses the plane of the parking
// orbit. When waiting for that costs more than it saves, a second small burn on
// the way corrects the plane. Both are solved on the exact patched-conic path.
function plan_moon_transfer {
    parameter inputs.
    local planet is ship:body.
    local moon_choice is omp_find_body(inputs["moon"]).
    if moon_choice:length = 0 { return omp_fail("There is no moon with that name."). }
    local moon is moon_choice[0].
    if not moon:hasbody { return omp_fail(moon:name+" is not a moon."). }
    if moon:body:name <> planet:name { return omp_fail(moon:name+" does not orbit "+planet:name+"."). }
    local free_return is omp_input(inputs,"free_return",false).
    if free_return:istype("String") { set free_return to free_return = "true". }
    local backwards is omp_input(inputs,"direction","prograde") = "retrograde".
    local notes is list().
    if free_return and not backwards {
        set backwards to true.
        notes:add("A free return passes the moon on the retrograde side.").
    }
    local goal is moon:radius+inputs["periapsis"].
    local soi is moon:soiradius.
    if inputs["periapsis"] < 0 { return omp_fail("The periapsis is below the surface of "+moon:name+"."). }
    if goal > 0.7*soi { return omp_fail("The periapsis must be well inside the sphere of influence ("+omp_km(soi-moon:radius)+")."). }
    local o is omp_orbit(ship:orbit).
    if o["e"] >= 1 { return omp_fail("The craft is on an escape path. Capture first."). }
    local moon_orbit is omp_orbit(moon:orbit).
    if o["ra"] > moon_orbit["rp"]-1.5*soi and o["rp"] < moon_orbit["ra"]+1.5*soi {
        return omp_fail("The orbit already reaches the orbit of "+moon:name+". Use Correct an encounter or lower the apoapsis first.").
    }
    local mu is planet:mu.
    local moon_mu is moon:mu.
    local side is 1.
    if backwards { set side to -1. }

    // Ideal transfer for an arrival time: burn opposite to the arrival point.
    local function sketch {
        parameter arrive_ut.
        local moon_state is omp_state(moon_orbit,arrive_ut).
        local height is vdot(moon_state[0],o["wx"]).
        local flat is moon_state[0]-o["wx"]*height.
        local distance is flat:mag.
        local burn_ta is omp_ta_of(o,flat)+180.
        local radius is o["slr"]/(1+o["e"]*cos(burn_ta)).
        local need is omp_apsis_speed(radius,distance,mu).
        local coast is constant:pi*sqrt(((radius+distance)/2)^3/mu).
        // How much of the height the approach can swallow by its own offset.
        local arrive_speed is need*radius/distance.
        local approach is (vcrs(o["wx"],flat*(1/distance))*arrive_speed-moon_state[1]):mag.
        local offset is omp_wanted_momentum(goal,sqrt(approach^2+2*moon_mu/soi),soi,moon_mu)/approach.
        // A free return also has to leave in the plane, or it misses the planet.
        local excess is max(0,abs(height)-(choose 0.1 if free_return else 0.7)*offset).
        local plane_dv is 0.
        if excess > 0 {
            local ecc is abs(distance-radius)/(distance+radius).
            local slr is radius*2*distance/(radius+distance).
            set plane_dv to 1e9.
            for left_angle in list(12,20,30,45,60) {
                local spot is slr/(1+(choose -ecc if distance > radius else ecc)*cos(left_angle)).
                local cost is 2*need*radius/spot*sin(arctan2(excess/distance,sin(left_angle))/2).
                if cost < plane_dv { set plane_dv to cost. }
            }
            // A free return has no second burn: waiting is the only way.
            if free_return { set plane_dv to 100+excess/1000. }
        }
        return lex("ta",burn_ta,"coast",coast,"need",need,"height",height,"excess",excess,"plane_dv",plane_dv,
            "dv",abs(need-sqrt(mu*o["slr"])/radius)).
    }
    local first is sketch(time:seconds).
    local earliest is time:seconds+omp_lead(first["dv"]).
    // A circular orbit is ready once per half month; an eccentric one wants the
    // moon opposite its periapsis, which takes up to a whole month.
    local max_wait is omp_input(inputs,"max_wait",moon_orbit["period"]*(choose 0.55 if o["e"] < 0.02 else 1.05)).
    local function score {
        parameter arrive_ut.
        local s is sketch(arrive_ut).
        return s["dv"]+s["plane_dv"]+omp_patience*max(0,arrive_ut-s["coast"]-earliest)/3600.
    }
    local arrive_ut is omp_minimise(score@,earliest+first["coast"],earliest+first["coast"]+max(max_wait,o["period"]),40,14).

    // The burn point comes round once per revolution: compare the neighbours.
    local best is lex("score",1e30).
    local base_ut is arrive_ut-sketch(arrive_ut)["coast"].
    for offset in list(-1,0,1) {
        local ut is base_ut+offset*o["period"].
        local s is 0.
        local count is 0.
        until count >= 5 {
            set s to sketch(ut+first["coast"]).
            set s to sketch(ut+s["coast"]).
            set ut to omp_ut_at_ta(o,s["ta"],ut-o["period"]/2).
            set count to count+1.
        }
        if ut >= earliest {
            local value is s["dv"]+s["plane_dv"]+omp_patience*(ut-earliest)/3600.
            if value < best["score"] { set best to lex("score",value,"ut",ut,"s",s). }
        }
    }
    if not best:haskey("ut") {
        local ut is earliest+o["period"]/2.
        local s is sketch(ut+first["coast"]).
        set ut to omp_ut_at_ta(o,s["ta"],earliest).
        set best to lex("score",0,"ut",ut,"s",sketch(ut+s["coast"])).
    }

    // The moon crosses the plane of the orbit twice a month. Arriving at exactly
    // that moment needs one burn from any inclination; the flight time gives way.
    local plane_angle is vang(o["wx"],moon_orbit["wx"]).
    if best["s"]["excess"] > 0 and plane_angle > 0.2 and plane_angle < 179.8 {
        local line is vcrs(o["wx"],moon_orbit["wx"]).
        for crossing in list(line,-line) {
            local meet_ut is omp_ut_at_ta(moon_orbit,omp_ta_of(moon_orbit,crossing),earliest+first["coast"]*0.55).
            local goal_point is omp_state(moon_orbit,meet_ut)[0].
            local function crossing_cost {
                parameter ut.
                local craft_state is omp_state(o,ut).
                return (omp_lambert(craft_state[0],goal_point,meet_ut-ut,mu,o["wx"])[0]-craft_state[1]):mag.
            }
            local coast is sketch(meet_ut)["coast"].
            local latest_ut is meet_ut-coast*0.5.
            local start_ut is max(earliest,meet_ut-coast-0.6*o["period"]).
            if latest_ut > start_ut and meet_ut-earliest < max_wait+first["coast"]+moon_orbit["period"]*0.1 {
                local ut is omp_minimise(crossing_cost@,start_ut,min(latest_ut,start_ut+1.2*o["period"]),30,14).
                local dv is crossing_cost(ut).
                local value is dv+omp_patience*(ut-earliest)/3600.
                if value < best["score"] {
                    local craft_state is omp_state(o,ut).
                    set best to lex("score",value,"ut",ut,"velocity",omp_lambert(craft_state[0],goal_point,meet_ut-ut,mu,o["wx"])[0],
                        "s",lex("coast",meet_ut-ut,"excess",0,"dv",dv)).
                }
            }
        }
    }

    // Residuals for omp_correct: angular momentum about the moon at arrival.
    // EXACT uses the entry into the sphere of influence, otherwise the closest
    // approach without the moon's gravity, which also works far off the mark.
    local memory is lex("meet_ut",0,"aim",goal,"across",V(1,0,0),"speed",500).
    local function momentum_residuals {
        parameter track, exact, whole_plane.
        local meeting is omp_meet(track,moon_orbit,choose soi if exact else 0,memory["meet_ut"]).
        if meeting:length = 0 { return list(). }
        if not exact { set memory["meet_ut"] to meeting[2]. }
        local speed is meeting[1]:mag.
        local momentum is vcrs(meeting[0],meeting[1]).
        local distance is meeting[0]:mag.
        if not exact { set distance to 1e30. }
        local wanted is omp_wanted_momentum(memory["aim"],speed,distance,moon_mu).
        local sideways is sqrt(max(0,momentum:sqrmagnitude-momentum:z^2)).
        set memory["speed"] to speed.
        // The pilot asked for a side, not a plane: keep whatever tilt there is.
        local miss is momentum:z-side*sqrt(max(0.16*wanted^2,wanted^2-sideways^2)).
        if not whole_plane {
            if sideways > 0.9*wanted and momentum:z*side > 0 { set miss to side*(momentum:mag-wanted). }
            return list(miss/speed/20).
        }
        return list(miss/speed/20,vdot(momentum,memory["across"])/speed/500).
    }
    local function ejection {
        parameter ut, guess_velocity, plane_is_free.
        local craft_state is omp_state(o,ut).
        local result is lex("ok",false,"ut",ut).
        local exact is false.
        local residuals is {
            parameter change.
            local track is omp_from_state(craft_state[0],guess_velocity+change,ut,mu).
            if track["e"] < 1 and track["ra"] < moon_orbit["rp"]-soi and track["ra"] > 0 and o["ra"] < moon_orbit["rp"] { return list(). }
            local errors is momentum_residuals(track,exact,false).
            if errors:length > 0 and not plane_is_free {
                // Leave the plane error to the second burn.
                local meeting is omp_meet(track,moon_orbit,0,memory["meet_ut"]).
                local wanted is omp_wanted_momentum(memory["aim"],meeting[1]:mag,1e30,moon_mu).
                return list((vcrs(meeting[0],meeting[1]):z-side*wanted)/meeting[1]:mag/20).
            }
            return errors.
        }.
        local fix is omp_correct(residuals).
        if fix["ok"] and plane_is_free {
            set exact to true.
            set fix to omp_correct(residuals,fix["change"]).
        }
        set result["ok"] to fix["ok"].
        set result["velocity"] to guess_velocity+fix["change"].
        set result["dv"] to (result["velocity"]-craft_state[1]):mag.
        set result["meet_ut"] to memory["meet_ut"].
        return result.
    }
    local plane_is_free is best["s"]["excess"] < 0.3*moon:radius.
    local craft_state is omp_state(o,best["ut"]).
    local out is craft_state[0]:normalized.
    local start_velocity is V(0,0,0).
    if best:haskey("velocity") { set start_velocity to best["velocity"]. }
    else { set start_velocity to out*vdot(out,craft_state[1])+vcrs(o["wx"],out)*best["s"]["need"]. }
    set memory["meet_ut"] to best["ut"]+best["s"]["coast"].
    local answer is ejection(best["ut"],start_velocity,plane_is_free).
    if not answer["ok"] and plane_is_free {
        set plane_is_free to false.
        set memory["meet_ut"] to best["ut"]+best["s"]["coast"].
        set answer to ejection(best["ut"],start_velocity,plane_is_free).
    }
    if not answer["ok"] { return omp_fail("No transfer to "+moon:name+" found from this orbit."). }
    // Slide the burn along the orbit while that saves propellant.
    local slide is o["period"]/60.
    until slide < o["period"]/600 or free_return {
        local improved is false.
        for direction in list(1,-1) {
            local ut is answer["ut"]+direction*slide.
            if not improved and ut >= earliest {
                local old_state is omp_state(o,answer["ut"]).
                local new_state is omp_state(o,ut).
                set memory["meet_ut"] to answer["meet_ut"]+direction*slide.
                local trial is ejection(ut,new_state[1]*(answer["velocity"]:mag/old_state[1]:mag),plane_is_free).
                if trial["ok"] and trial["dv"] < answer["dv"]-0.02 { set answer to trial. set improved to true. }
            }
        }
        if not improved { set slide to slide/3. }
    }
    set memory["meet_ut"] to answer["meet_ut"].

    // Free return: a faster transfer bends back to the planet. Walk the speed up
    // until the path after the moon has the wanted periapsis, retiming each try.
    if free_return {
        local return_goal is planet:radius+omp_input(inputs,"return_periapsis",
            choose planet:atm:height*0.55 if planet:atm:exists else 30000).
        local base_speed is answer["velocity"]:mag.
        local base_ut is answer["ut"].
        local base_meet_ut is answer["meet_ut"].
        local base_place is omp_ta_of(o,omp_state(moon_orbit,base_meet_ut)[0]).
        // Same extra speed, burn time slid until the moon passage is right.
        local function swing {
            parameter extra, near_ut.
            local result is lex("ok",false,"ut",near_ut).
            local ut is near_ut.
            local old_ut is 0.
            local old_error is 0.
            local count is 0.
            // First aim the point where the path reaches the moon's distance.
            until count >= 3 {
                local state_now is omp_state(o,ut).
                local track is omp_from_state(state_now[0],state_now[1]:normalized*(base_speed+extra),ut,mu).
                local hit_ta is omp_ta_at_radius(track,omp_state(moon_orbit,memory["meet_ut"])[0]:mag).
                if hit_ta < 0 { set hit_ta to 180. }
                set memory["meet_ut"] to omp_ut_at_ta(track,hit_ta,ut).
                if count = 0 {
                    // A faster path arrives earlier and turns less. Leave a few
                    // revolutions later to still meet the moon in the plane.
                    local ready_ut is base_meet_ut-(memory["meet_ut"]-ut).
                    if abs(ready_ut-ut) > 0.8*o["period"] {
                        local later_ut is omp_ut_at_ta(o,base_place-hit_ta+omp_ta_of(track,state_now[0]),ready_ut-o["period"]/2).
                        set memory["meet_ut"] to memory["meet_ut"]+later_ut-ut.
                        set ut to later_ut.
                        set state_now to omp_state(o,ut).
                        set track to omp_from_state(state_now[0],state_now[1]:normalized*(base_speed+extra),ut,mu).
                    }
                }
                local ahead is omp_wrap180(omp_ta_of(track,omp_state(moon_orbit,memory["meet_ut"])[0])-hit_ta).
                set ut to ut+ahead/360/(1/o["period"]-1/moon_orbit["period"]).
                set count to count+1.
            }
            set count to 0.
            local exact is false.
            local has_slope is false.
            until count >= 16 {
                local state_now is omp_state(o,ut).
                local new_velocity is state_now[1]:normalized*(base_speed+extra).
                local track is omp_from_state(state_now[0],new_velocity,ut,mu).
                // The real approach differs by up to 100 km from the one without
                // the moon's gravity: change over once, then stay exact.
                local errors is momentum_residuals(track,false,false).
                if exact { set errors to momentum_residuals(track,true,false). }
                else if abs(errors[0]) < 3000 {
                    local exact_errors is momentum_residuals(track,true,false).
                    if exact_errors:length > 0 { set errors to exact_errors. set exact to true. set has_slope to false. }
                }
                if errors:length = 0 { return result. }
                if exact and abs(errors[0]) < 2 {
                    local entry is omp_meet(track,moon_orbit,soi,memory["meet_ut"]).
                    if entry:length = 0 { return result. }
                    local after is omp_leave_soi(entry[0],entry[1],entry[2],moon_mu,soi,moon_orbit).
                    if after:length = 0 { return result. }
                    set result["ok"] to true.
                    set result["ut"] to ut.
                    set result["velocity"] to new_velocity.
                    set result["dv"] to (new_velocity-state_now[1]):mag.
                    // A path that leaves the planet's side never comes back.
                    set result["back"] to after["rp"].
                    if after["e"] >= 1 { set result["back"] to 1e12. }
                    // Signed by the direction of travel, so the search sees a sign change.
                    if after["wx"]:z*o["wx"]:z < 0 { set result["back"] to -result["back"]. }
                    return result.
                }
                local next_ut is ut+2.
                if has_slope and abs(errors[0]-old_error) > 0.000001 {
                    set next_ut to ut-omp_clamp(errors[0]*(ut-old_ut)/(errors[0]-old_error),-o["period"]/12,o["period"]/12).
                }
                set has_slope to true.
                set old_error to errors[0].
                set old_ut to ut.
                set ut to next_ut.
                set count to count+1.
            }
            return result.
        }
        local found is lex("ok",false).
        local last is lex("ok",false).
        local extra is 0.
        local jump is max(1,first["dv"]/300).
        local steps is 0.
        until found["ok"] or steps > 40 {
            local now_try is swing(extra,choose last["ut"] if last["ok"] else base_ut).
            if now_try["ok"] {
                set now_try["extra"] to extra.
                if last["ok"] and (last["back"]-return_goal)*(now_try["back"]-return_goal) <= 0 and abs(last["back"]) < 1e11 and abs(now_try["back"]) < 1e11 {
                    // Close in with false position, halving when it stalls.
                    local low is last.
                    local high is now_try.
                    local count is 0.
                    until count > 14 {
                        local part is omp_clamp((return_goal-low["back"])/(high["back"]-low["back"]),0.1,0.9).
                        if mod(count,3) = 2 { set part to 0.5. }
                        local middle_extra is low["extra"]+part*(high["extra"]-low["extra"]).
                        local middle is swing(middle_extra,low["ut"]+part*(high["ut"]-low["ut"])).
                        if not middle["ok"] { break. }
                        set middle["extra"] to middle_extra.
                        set found to middle.
                        if abs(middle["back"]-return_goal) < 1000 { break. }
                        if (middle["back"]-return_goal)*(low["back"]-return_goal) > 0 { set low to middle. } else { set high to middle. }
                        set count to count+1.
                    }
                    break.
                }
                set last to now_try.
            }
            set extra to extra+jump.
            set steps to steps+1.
        }
        if not found["ok"] { return omp_fail("No free return with that periapsis from this orbit. It needs a parking orbit close to the plane of "+moon:name+"."). }
        set answer to found.
        set answer["meet_ut"] to memory["meet_ut"].
    }

    // Second burn: turn the plane on the way, where the total is lowest.
    local burns is list(omp_burn("Transfer to "+moon:name,o,answer["ut"],answer["velocity"])).
    local track is omp_from_state(omp_state(o,answer["ut"])[0],answer["velocity"],answer["ut"],mu).
    local coast is answer["meet_ut"]-answer["ut"].
    local function correction {
        parameter ut, guess, finish.
        local craft_state is omp_state(track,ut).
        local exact is false.
        local residuals is {
            parameter change.
            return momentum_residuals(omp_from_state(craft_state[0],craft_state[1]+change,ut,mu),exact,true).
        }.
        set memory["meet_ut"] to answer["meet_ut"].
        local fix is omp_correct(residuals,guess).
        if fix["ok"] and finish { set exact to true. set fix to omp_correct(residuals,fix["change"]). }
        return lex("ok",fix["ok"],"ut",ut,"velocity",craft_state[1]+fix["change"],"change",fix["change"],"dv",fix["change"]:mag).
    }
    local second is lex("ok",false,"dv",1e30).
    if not plane_is_free {
        local meeting is omp_meet(track,moon_orbit,0,answer["meet_ut"]).
        set memory["across"] to vcrs(V(0,0,1),meeting[1]):normalized.
        for share in list(0.1,0.2,0.35,0.5,0.65,0.8) {
            local trial is correction(answer["ut"]+share*coast,V(0,0,0),false).
            if trial["ok"] and trial["dv"] < second["dv"] { set second to trial. }
        }
        if second["ok"] { set second to correction(second["ut"],second["change"],true). }
        if not second["ok"] { return omp_fail("No plane correction found on the way to "+moon:name+"."). }
        burns:add(omp_burn("Plane correction",track,second["ut"],second["velocity"])).
    }

    // KSP has the last word.
    local seen is omp_ksp_patch(burns,moon).
    local tries is 0.
    until tries >= 3 or not seen["found"] or free_return or abs(seen["periapsis"]-inputs["periapsis"]) < 500 {
        set memory["aim"] to max(goal*0.3,memory["aim"]-(seen["periapsis"]-inputs["periapsis"])).
        if plane_is_free {
            set memory["meet_ut"] to answer["meet_ut"].
            local again is ejection(answer["ut"],answer["velocity"],true).
            if not again["ok"] { break. }
            set answer to again.
            set burns[0] to omp_burn("Transfer to "+moon:name,o,answer["ut"],answer["velocity"]).
        } else {
            local again is correction(second["ut"],second["change"],true).
            if not again["ok"] { break. }
            set burns[1] to omp_burn("Plane correction",track,again["ut"],again["velocity"]).
        }
        set seen to omp_ksp_patch(burns,moon).
        set tries to tries+1.
    }
    if seen["found"] {
        notes:add(moon:name+" periapsis "+omp_km(seen["periapsis"])+", inclination "+round(seen["inclination"],1)+" deg.").
        local arrival is seen["orbit"].
        local arrival_speed is sqrt(moon_mu*(2/arrival["rp"]-1/arrival["a"])).
        notes:add("Circular capture there costs about "+round(arrival_speed-sqrt(moon_mu/arrival["rp"]),0)+" m/s.").
        if free_return {
            local back is omp_ksp_patch(burns,planet,1).
            if back["found"] { notes:add("Without a burn the craft returns to a "+planet:name+" periapsis of "+omp_km(back["periapsis"])+"."). }
            else { notes:add("KSP does not show the return leg: check it on the map."). }
        }
    } else {
        local last_ut is burns[burns:length-1]["node"][0].
        local flown is omp_from_state(omp_state(o,answer["ut"])[0],answer["velocity"],answer["ut"],mu).
        if burns:length > 1 { set flown to omp_after(track,last_ut,second["velocity"]). }
        notes:add(omp_unseen_note(flown,moon,memory["meet_ut"])).
    }
    if burns:length = 1 { omp_long_burn_note(notes,burns[0]["dv"],o["period"]). }
    local waiting is answer["ut"]-earliest.
    if waiting > 2*o["period"] { notes:add("Waits "+omp_duration(waiting)+" until "+moon:name+" lines up with the orbit."). }
    omp_low_note(notes,moon,goal).
    return omp_plan(burns,notes).
}

// ---------------------------------------------------------------- velocities that shape an orbit

// Velocity at a point for an orbit with one apsis at a radius, closest to the
// current velocity. The radius may be above or below the point.
function omp_apsis_velocity {
    parameter position, velocity_vector, wx, apsis_radius, mu.
    local out is position:normalized.
    local along is vcrs(wx,out).
    local distance is position:mag.
    local climb is vdot(velocity_vector,out).
    local level is vdot(velocity_vector,along).
    if abs(distance-apsis_radius) < 1 { return along*level. }
    local sign_out is 1.
    if climb < 0 { set sign_out to -1. set climb to -climb. }
    local ratio is distance/apsis_radius.
    local energy_gap is abs(2*mu*(1/distance-1/apsis_radius)).
    local level_max is sqrt(energy_gap/abs(1-ratio^2)).
    local climb_max is sqrt(energy_gap).
    if apsis_radius > distance {
        // Velocities with this apoapsis form a quarter ellipse.
        local miss is { parameter x. return (level_max*cos(x)-level)^2+(climb_max*sin(x)-climb)^2. }.
        local x is omp_minimise(miss,0,90,10,26).
        if x < 0.002 { set x to 0. }
        return along*(level_max*cos(x))+out*(sign_out*climb_max*sin(x)).
    }
    // Velocities with this periapsis form a hyperbola.
    local miss is {
        parameter x.
        local grow is constant:e^x.
        return (level_max*(grow+1/grow)/2-level)^2+(climb_max*(grow-1/grow)/2-climb)^2.
    }.
    local x is omp_minimise(miss,0,ln(2+2*max(level/level_max,climb/climb_max)),12,26).
    if x < 0.00003 { set x to 0. }
    local grow is constant:e^x.
    return along*(level_max*(grow+1/grow)/2)+out*(sign_out*climb_max*(grow-1/grow)/2).
}

// Velocity at a point for an orbit with both apsides given; keeps the climb or
// descent of the current velocity. Returns a zero vector when the point is outside.
function omp_two_apsis_velocity {
    parameter position, velocity_vector, wx, low_radius, high_radius, mu.
    local distance is position:mag.
    if distance < low_radius-1 or distance > high_radius+1 { return V(0,0,0). }
    local out is position*(1/distance).
    local level is sqrt(2*mu*low_radius*high_radius/(low_radius+high_radius))/distance.
    local climb is sqrt(max(0,2*mu*(1/distance-1/(low_radius+high_radius))-level^2)).
    if vdot(velocity_vector,out) < 0 { set climb to -climb. }
    return vcrs(wx,out)*level+out*climb.
}

// The orbit after a burn.
function omp_after {
    parameter o, ut, new_velocity.
    return omp_from_state(omp_state(o,ut)[0],new_velocity,ut,o["mu"]).
}

// ---------------------------------------------------------------- moons in the way

// The first moon whose sphere of influence a path enters between two times, as
// a list with one entry; empty when the way is clear.
function omp_moon_ahead {
    parameter track, from_ut, to_ut, home.
    for moon in home:orbitingchildren {
        local moon_orbit is omp_orbit(moon:orbit).
        local soi is moon:soiradius.
        if track["rp"] < moon_orbit["ra"]+soi and (track["e"] >= 1 or track["ra"] > moon_orbit["rp"]-soi) {
            // The craft cannot close the gap faster than both speeds together,
            // so each step may be as long as the gap allows.
            local ut is from_ut.
            local count is 0.
            until ut > to_ut or count > 300 {
                local craft_state is omp_state(track,ut).
                local moon_state is omp_state(moon_orbit,ut).
                local gap is (craft_state[0]-moon_state[0]):mag-soi.
                if gap < 0 { return list(moon). }
                set ut to ut+max(gap,0.05*soi)/(craft_state[1]:mag+moon_state[1]:mag).
                set count to count+1.
            }
        }
    }
    return list().
}

// The first moon on the way between the burns of a plan that starts on O.
function omp_moon_on_way {
    parameter o, burns, home.
    local track is o.
    local index is 0.
    until index >= burns:length-1 {
        local n is burns[index]["node"].
        local here is omp_state(track,n[0]).
        local along is here[1]:normalized.
        set track to omp_from_state(here[0],here[1]+vcrs(along,track["wx"])*n[1]+track["wx"]*n[2]+along*n[3],n[0],o["mu"]).
        local met is omp_moon_ahead(track,n[0],burns[index+1]["node"][0],home).
        if met:length > 0 { return met. }
        set index to index+1.
    }
    return list().
}

// Burns from BUILD(start time) whose path between the burns meets no moon. The
// moons move on while the craft waits whole revolutions in its first orbit.
function omp_clear_burns {
    parameter o, start_ut, build, notes.
    local home is ship:body.
    local burns is build(start_ut).
    if not home:hasbody { return burns. }
    local first_met is omp_moon_on_way(o,burns,home).
    if first_met:length = 0 { return burns. }
    local limit is min(40,first_met[0]:orbit:period/o["period"]).
    local count is 1.
    until count > limit {
        local trial is build(start_ut+count*o["period"]).
        if omp_moon_on_way(o,trial,home):length = 0 {
            notes:add("Waits "+omp_duration(count*o["period"])+" so that the path stays clear of "+first_met[0]:name+".").
            return trial.
        }
        set count to count+1.
    }
    notes:add("WARNING: the path runs into "+first_met[0]:name+" before the last burn.").
    return burns.
}

// ---------------------------------------------------------------- set both apsides

// Two burns along the orbit at opposite apsides. START_TA is 0 or 180, TURN the
// radius the first burn sets at the other side, FINISH the radius the second
// burn sets back where the first one was.
function omp_two_burns {
    parameter o, start_ut, turn_radius, finish_radius, first_label, second_label.
    local burns is list().
    local here is omp_state(o,start_ut).
    local radius is here[0]:mag.
    local mu is o["mu"].
    local first_velocity is omp_forward(o,here[0])*omp_apsis_speed(radius,turn_radius,mu).
    if (first_velocity-here[1]):mag > 0.02 { burns:add(omp_burn(first_label,o,start_ut,first_velocity)). }
    local between is omp_from_state(here[0],first_velocity,start_ut,mu).
    local second_ut is start_ut+between["period"]/2.
    local there is omp_state(between,second_ut).
    local second_velocity is omp_forward(between,there[0])*omp_apsis_speed(there[0]:mag,finish_radius,mu).
    if (second_velocity-there[1]):mag > 0.02 { burns:add(omp_burn(second_label,between,second_ut,second_velocity)). }
    return burns.
}

function omp_total {
    parameter burns.
    local total is 0.
    for burn in burns { set total to total+burn["dv"]. }
    return total.
}

// Inputs: periapsis, apoapsis (m). Cheapest one or two burns.
function plan_set_apses {
    parameter inputs.
    local home is ship:body.
    local low_radius is home:radius+min(inputs["periapsis"],inputs["apoapsis"]).
    local high_radius is home:radius+max(inputs["periapsis"],inputs["apoapsis"]).
    local o is omp_orbit(ship:orbit).
    if o["e"] >= 1 { return omp_fail("The craft is on an escape path. Use Capture first."). }
    if high_radius >= omp_soi(home) { return omp_fail("The apoapsis is outside the sphere of influence of "+home:name+"."). }
    if low_radius <= home:radius { return omp_fail("The periapsis is below the surface."). }
    local mu is o["mu"].
    local notes is list().
    if abs(o["rp"]-low_radius) < 20 and abs(o["ra"]-high_radius) < 20 { return omp_fail("The orbit already has these apsides."). }

    // One burn where the two orbits can touch.
    local function single_cost {
        parameter ta.
        local craft_state is omp_state_at_ta(o,ta).
        local wanted is omp_two_apsis_velocity(craft_state[0],craft_state[1],o["wx"],low_radius,high_radius,mu).
        if wanted:mag = 0 { return 1e9. }
        return (wanted-craft_state[1]):mag.
    }
    local single_ta is omp_minimise(single_cost@,0,360,48,20).
    local single_dv is single_cost(single_ta).

    // Two burns along the orbit, from either apsis, either way round.
    local floor_radius is min(omp_floor(home),min(o["rp"],low_radius)).
    local best is lex("dv",1e9).
    for start_ta in list(0,180) {
        local radius is choose o["rp"] if start_ta = 0 else o["ra"].
        local speed is sqrt(mu*(2/radius-1/o["a"])).
        for turn_high in list(true,false) {
            local turn is choose high_radius if turn_high else low_radius.
            local finish is choose low_radius if turn_high else high_radius.
            local dv is abs(omp_apsis_speed(radius,turn,mu)-speed)+
                abs(omp_apsis_speed(turn,finish,mu)-omp_apsis_speed(turn,radius,mu)).
            if dv < best["dv"]-0.01 and min(radius,turn) >= floor_radius-1 { set best to lex("dv",dv,"ta",start_ta,"turn",turn,"finish",finish). }
        }
    }
    omp_low_note(notes,home,low_radius).
    if single_dv < 1e8 and single_dv <= best["dv"]+0.5 {
        local ut is omp_ut_at_ta(o,single_ta,time:seconds+omp_lead(single_dv)).
        local craft_state is omp_state(o,ut).
        local wanted is omp_two_apsis_velocity(craft_state[0],craft_state[1],o["wx"],low_radius,high_radius,mu).
        // Rounding can put the point a hair outside the new orbit.
        if wanted:mag = 0 { return omp_fail("No burn point found for this orbit."). }
        return omp_plan(list(omp_burn("Set both apsides",o,ut,wanted)),notes).
    }
    if best["dv"] > 1e8 { return omp_fail("No safe way to that orbit: the transfer would dip below "+omp_km(floor_radius-home:radius)+"."). }
    local ut is omp_ut_at_ta(o,best["ta"],time:seconds+omp_lead(best["dv"]*0.7)).
    local burns is omp_clear_burns(o,ut,{
        parameter start_ut.
        return omp_two_burns(o,start_ut,best["turn"],best["finish"],
            choose "Set apoapsis" if best["turn"] = high_radius else "Set periapsis",
            choose "Set periapsis" if best["turn"] = high_radius else "Set apoapsis").
    },notes).
    if burns:length = 0 { return omp_fail("The orbit already has these apsides."). }
    if single_dv < 1e8 { notes:add("One burn could do it for "+round(single_dv-best["dv"],0)+" m/s more."). }
    return omp_plan(burns,notes).
}

// ---------------------------------------------------------------- capture

// Inputs: mode (circular, apoapsis, period), value (apoapsis altitude in m or
// period in s), burn_at (periapsis, now). Works on the current escape path and,
// before arrival, on the next encounter KSP predicts.
function plan_capture {
    parameter inputs.
    local source is ship:orbit.
    local notes is list().
    local arriving is false.
    local entry_ut is time:seconds.
    if source:eccentricity < 1 or source:hasnextpatch {
        if source:hasnextpatch {
            if source:transition = "ENCOUNTER" {
                set entry_ut to time:seconds+source:nextpatcheta.
                set source to source:nextpatch.
                set arriving to true.
            }
        }
    }
    local home is source:body.
    local soi is omp_soi(home).
    local o is omp_orbit(source).
    if not arriving and o["e"] < 1 and o["ra"] < soi { return omp_fail("The orbit around "+home:name+" is already closed."). }
    local mode is omp_input(inputs,"mode","circular").
    local value is omp_input(inputs,"value",0).
    local mu is o["mu"].
    local burn_now is omp_input(inputs,"burn_at","periapsis") = "now".
    if burn_now and arriving { return omp_fail("The craft is not at "+home:name+" yet. Plan the burn at periapsis."). }
    if not burn_now and o["rp"] < home:radius { return omp_fail("The path hits "+home:name+". Raise the periapsis first (Correct an encounter)."). }

    // The velocity after the burn; an impossible request sets PROBLEM instead.
    local problem is "".
    local function capture_velocity {
        parameter craft_state.
        local radius is craft_state[0]:mag.
        if mode = "circular" { return omp_forward(o,craft_state[0])*sqrt(mu/radius). }
        if mode = "apoapsis" {
            if home:radius+value < radius-1 { set problem to "The apoapsis must be above the burn point ("+omp_km(radius-home:radius)+").". return craft_state[1]. }
            if home:radius+value >= soi { set problem to "The apoapsis is outside the sphere of influence of "+home:name+".". return craft_state[1]. }
            return omp_apsis_velocity(craft_state[0],craft_state[1],o["wx"],home:radius+value,mu).
        }
        if value <= 0 { set problem to "The period must be positive.". return craft_state[1]. }
        local sma is (mu*(value/omp_circle)^2)^(1/3).
        if 2*sma <= radius { set problem to "That period is too short for the burn altitude.". return craft_state[1]. }
        if 2*sma-o["rp"] >= soi { set problem to "That period needs an apoapsis outside the sphere of influence of "+home:name+".". return craft_state[1]. }
        return craft_state[1]:normalized*sqrt(mu*(2/radius-1/sma)).
    }
    local speed is sqrt(mu*(2/o["rp"]-1/o["a"])).
    local ut is omp_ut_at_ta(o,0,choose entry_ut if arriving else time:seconds).
    if not burn_now and ut < 0 { return omp_fail("Periapsis is already behind the craft. Burn now instead."). }
    local wanted is V(0,0,0).
    if not burn_now {
        set wanted to capture_velocity(omp_state(o,ut)).
        if problem <> "" { return omp_fail(problem). }
        if ut < time:seconds+omp_lead((wanted-omp_state(o,ut)[1]):mag) {
            set burn_now to true.
            notes:add("Periapsis is too close for a centred burn: burning as soon as possible.").
        }
    }
    if burn_now {
        set ut to time:seconds+omp_lead(speed-sqrt(mu/o["rp"])).
        set wanted to capture_velocity(omp_state(o,ut)).
        if problem <> "" { return omp_fail(problem). }
    }
    local after is omp_after(o,ut,wanted).
    omp_low_note(notes,home,after["rp"]).
    if omp_lead(0)+ut < entry_ut { return omp_fail("The burn would come before the arrival at "+home:name+"."). }
    local burn is omp_burn("Capture at "+home:name,o,ut,wanted).
    notes:add("Orbit after the burn: "+omp_km(after["rp"]-home:radius)+" x "+omp_km(after["ra"]-home:radius)+", burn time "+omp_duration(omp_burn_seconds(burn["dv"]))+".").
    return omp_plan(list(burn),notes).
}

// ---------------------------------------------------------------- bi-elliptic transfer

// Inputs: target_altitude (m), intermediate_altitude (m, 0 = choose best).
function plan_bielliptic {
    parameter inputs.
    local home is ship:body.
    local goal is home:radius+inputs["target_altitude"].
    local o is omp_orbit(ship:orbit).
    if o["e"] >= 1 { return omp_fail("The craft is on an escape path. Use Capture first."). }
    if goal >= omp_soi(home) { return omp_fail("The target is outside the sphere of influence of "+home:name+"."). }
    if goal < omp_floor(home) { return omp_fail("The target altitude is not a safe orbit around "+home:name+"."). }
    local mu is o["mu"].
    // Burn at one apsis, turn at TURN, circularize at the goal.
    local function leg_costs {
        parameter start_radius, turn.
        local speed is sqrt(mu*(2/start_radius-1/o["a"])).
        return lex("dv",abs(omp_apsis_speed(start_radius,turn,mu)-speed)+
            abs(omp_apsis_speed(turn,goal,mu)-omp_apsis_speed(turn,start_radius,mu))+
            abs(sqrt(mu/goal)-omp_apsis_speed(goal,turn,mu)),
            "time",constant:pi*(sqrt(((start_radius+turn)/2)^3/mu)+sqrt(((turn+goal)/2)^3/mu))).
    }
    local direct is min(leg_costs(o["rp"],goal)["dv"],leg_costs(o["ra"],goal)["dv"]).
    local top is omp_soi(home)*0.9.
    if not home:hasbody { set top to o["ra"]*50. }
    local lowest is max(goal,o["ra"]).
    local wanted is omp_input(inputs,"intermediate_altitude",0).
    local best is lex("cost",1e30).
    for start_ta in list(0,180) {
        local start_radius is choose o["rp"] if start_ta = 0 else o["ra"].
        local function cost {
            parameter share.
            local leg is leg_costs(start_radius,lowest*(top/lowest)^share).
            return leg["dv"]+omp_patience*leg["time"]/3600.
        }
        local turn is home:radius+wanted.
        if wanted <= 0 { set turn to lowest*(top/lowest)^omp_minimise(cost@,0,1,12,16). }
        else if turn < lowest-1 { return omp_fail("The intermediate altitude must be above the current apoapsis and the target."). }
        else if turn > top { return omp_fail("The intermediate altitude is too close to the edge of the sphere of influence."). }
        local leg is leg_costs(start_radius,turn).
        local value is leg["dv"]+omp_patience*leg["time"]/3600.
        if value < best["cost"] { set best to lex("cost",value,"ta",start_ta,"radius",start_radius,"turn",turn,"dv",leg["dv"],"time",leg["time"]). }
    }
    local notes is list().
    local speed is sqrt(mu*(2/best["radius"]-1/o["a"])).
    local ut is omp_ut_at_ta(o,best["ta"],time:seconds+omp_lead(abs(omp_apsis_speed(best["radius"],best["turn"],mu)-speed))).
    if wanted <= 0 and best["turn"] < lowest*1.02 {
        // No detour pays off: this is the ordinary two-burn transfer.
        local start_ta is choose 0 if leg_costs(o["rp"],goal)["dv"] <= leg_costs(o["ra"],goal)["dv"] else 180.
        set ut to omp_ut_at_ta(o,start_ta,time:seconds+omp_lead(direct*0.7)).
        notes:add("A detour does not pay off here: this is the direct two-burn transfer.").
        local burns is omp_clear_burns(o,ut,{ parameter start_ut. return omp_two_burns(o,start_ut,goal,goal,"Transfer","Circularize"). },notes).
        if burns:length = 0 { return omp_fail("The craft is already in that orbit."). }
        return omp_plan(burns,notes).
    }
    local function three_burns {
        parameter start_ut.
        local burns is omp_two_burns(o,start_ut,best["turn"],goal,"Raise apoapsis","Set target altitude").
        // Rebuild the second leg to place the last burn.
        local here is omp_state(o,start_ut).
        local first_leg is omp_from_state(here[0],omp_forward(o,here[0])*omp_apsis_speed(here[0]:mag,best["turn"],mu),start_ut,mu).
        local turn_ut is start_ut+first_leg["period"]/2.
        local there is omp_state(first_leg,turn_ut).
        local second_leg is omp_from_state(there[0],omp_forward(first_leg,there[0])*omp_apsis_speed(there[0]:mag,goal,mu),turn_ut,mu).
        local end_ut is turn_ut+second_leg["period"]/2.
        local finish is omp_state(second_leg,end_ut).
        burns:add(omp_burn("Circularize",second_leg,end_ut,omp_forward(second_leg,finish[0])*sqrt(mu/finish[0]:mag))).
        return burns.
    }
    local burns is omp_clear_burns(o,ut,three_burns@,notes).
    notes:add("Turns at "+omp_km(best["turn"]-home:radius)+", takes "+omp_duration(best["time"])+".").
    if best["dv"] < direct { notes:add("Saves "+round(direct-best["dv"],1)+" m/s against the direct transfer."). }
    else { notes:add("The direct transfer would be "+round(best["dv"]-direct,1)+" m/s cheaper."). }
    return omp_plan(burns,notes).
}

// ---------------------------------------------------------------- longitudes

// Surface longitude (-180..180) under an inertial vector at a time.
function omp_longitude {
    parameter vector, ut, home.
    return omp_wrap180(arctan2(vector:y,vector:x)-home:rotationangle-360*(ut-time:seconds)/home:rotationperiod).
}

// Periods with which a burn point drifts from longitude START to GOAL in a
// number of revolutions: list(period, revolutions) for every fit in range.
function omp_drift_periods {
    parameter start_longitude, goal_longitude, day, shortest, longest, revolutions.
    local fits is list().
    local shift is omp_wrap(start_longitude-goal_longitude)/360.
    local count is 1.
    until count > revolutions {
        local turns is max(0,ceiling(count*shortest/day-shift)).
        until day*(turns+shift)/count > longest or fits:length > 60 {
            fits:add(list(day*(turns+shift)/count,count)).
            set turns to turns+1.
        }
        set count to count+1.
    }
    return fits.
}

// Inputs: longitude (deg, -999 = any), ratio (orbit period / day: 1 =
// synchronous, 0.5 = semi-synchronous).
function plan_synchronous {
    parameter inputs.
    local home is ship:body.
    local o is omp_orbit(ship:orbit).
    if o["e"] >= 1 { return omp_fail("The craft is on an escape path. Use Capture first."). }
    local ratio is omp_input(inputs,"ratio",1).
    if ratio <= 0 { return omp_fail("The period ratio must be positive."). }
    local mu is o["mu"].
    local day is abs(home:rotationperiod).
    local goal_period is day*ratio.
    local goal is (mu*(goal_period/omp_circle)^2)^(1/3).
    if goal >= omp_soi(home)*0.98 { return omp_fail(home:name+" turns too slowly: that orbit lies outside its sphere of influence."). }
    if goal < omp_floor(home) { return omp_fail("That orbit would be too low around "+home:name+"."). }
    local wanted is omp_input(inputs,"longitude",-999).
    local notes is list().
    notes:add("Target altitude "+omp_km(goal-home:radius)+", period "+omp_duration(goal_period)+".").
    local tilt is omp_inclination(o).
    if tilt > 1 { notes:add("The orbit is tilted "+round(tilt,1)+" deg: the ground point swings that far north and south."). }
    local circle_speed is sqrt(mu/goal).
    local on_station is abs(o["rp"]-goal) < goal*0.01 and abs(o["ra"]-goal) < goal*0.01.

    // Arrival by a plain two-burn transfer from an apsis (or from anywhere on
    // a circular orbit).
    local function transfer_cost {
        parameter radius.
        return abs(omp_apsis_speed(radius,goal,mu)-sqrt(mu*(2/radius-1/o["a"])))+abs(circle_speed-omp_apsis_speed(goal,radius,mu)).
    }
    local start_ta is choose 0 if transfer_cost(o["rp"]) <= transfer_cost(o["ra"]) else 180.
    local earliest is time:seconds+omp_lead(transfer_cost(o["rp"])*0.7).
    if wanted < -900 {
        if on_station { return omp_fail("The craft is already in that orbit. Give a longitude to move to."). }
        return omp_plan(omp_clear_burns(o,omp_ut_at_ta(o,start_ta,earliest),{
            parameter start_ut.
            return omp_two_burns(o,start_ut,goal,goal,"Transfer","Circularize").
        },notes),notes).
    }
    local function arrival_longitude {
        parameter ut.
        local here is omp_state(o,ut)[0].
        local coast is constant:pi*sqrt(((here:mag+goal)/2)^3/mu).
        return omp_longitude(-here,ut+coast,home).
    }
    // From a circular orbit the departure time sets the arrival longitude.
    local rate is 360/o["period"]-360/day.
    if not on_station and o["e"] < 0.02 and abs(rate) > 360/day*0.2 {
        local direction is choose 1 if rate > 0 else -1.
        local ut is earliest+omp_wrap(direction*(wanted-arrival_longitude(earliest)))/abs(rate).
        local count is 0.
        until count >= 6 {
            set ut to ut+omp_wrap180(wanted-arrival_longitude(ut))/rate.
            set count to count+1.
        }
        if ut < earliest { set ut to ut+360/abs(rate). }
        notes:add("Arrives over longitude "+round(arrival_longitude(ut),1)+".").
        return omp_plan(omp_two_burns(o,ut,goal,goal,"Transfer","Circularize"),notes).
    }
    // Otherwise stop short of the final period and drift to the longitude.
    local burns is list().
    local arrive_ut is earliest.
    local track is o.
    if not on_station {
        local ut is omp_ut_at_ta(o,start_ta,earliest).
        local here is omp_state(o,ut).
        local first_velocity is omp_forward(o,here[0])*omp_apsis_speed(here[0]:mag,goal,mu).
        burns:add(omp_burn("Transfer",o,ut,first_velocity)).
        set track to omp_from_state(here[0],first_velocity,ut,mu).
        set arrive_ut to ut+track["period"]/2.
    }
    local there is omp_state(track,arrive_ut).
    local radius is there[0]:mag.
    local floor_a is (omp_floor(home)+radius)/2.
    local top_a is (min(omp_soi(home)*0.95,radius*3)+radius)/2.
    local best is lex("cost",1e30).
    for fit in omp_drift_periods(omp_longitude(there[0],arrive_ut,home),wanted,day,
        omp_circle*sqrt(floor_a^3/mu),omp_circle*sqrt(top_a^3/mu),8) {
        local speed is sqrt(max(0,mu*(2/radius-1/(mu*(fit[0]/omp_circle)^2)^(1/3)))).
        local dv is (omp_forward(track,there[0])*speed-there[1]):mag+abs(circle_speed-speed).
        local value is dv+omp_patience*fit[0]*fit[1]/3600.
        if value < best["cost"] { set best to lex("cost",value,"speed",speed,"period",fit[0],"count",fit[1]). }
    }
    if not best:haskey("speed") { return omp_fail("No drift orbit reaches that longitude."). }
    local drift_velocity is omp_forward(track,there[0])*best["speed"].
    if (drift_velocity-there[1]):mag > 0.02 { burns:add(omp_burn("Drift orbit",track,arrive_ut,drift_velocity)). }
    local drift is omp_from_state(there[0],drift_velocity,arrive_ut,mu).
    local end_ut is arrive_ut+best["count"]*best["period"].
    local finish is omp_state(drift,end_ut).
    burns:add(omp_burn("Circularize",drift,end_ut,omp_forward(drift,finish[0])*sqrt(mu/finish[0]:mag))).
    notes:add("Drifts "+best["count"]+" orbits to longitude "+round(omp_longitude(finish[0],end_ut,home),1)+".").
    return omp_plan(burns,notes).
}

// Inputs: longitude (deg), burn_at (periapsis or apoapsis). The burn stays an
// apsis; its period change brings that apsis over the longitude later.
function plan_apsis_longitude {
    parameter inputs.
    local home is ship:body.
    local o is omp_orbit(ship:orbit).
    if o["e"] >= 1 { return omp_fail("The craft is on an escape path. Use Capture first."). }
    local at_apoapsis is (""+omp_input(inputs,"burn_at","apoapsis")):contains("apoapsis").
    local name is choose "Apoapsis" if at_apoapsis else "Periapsis".
    local mu is o["mu"].
    local day is abs(home:rotationperiod).
    local first_ut is omp_ut_at_ta(o,choose 180 if at_apoapsis else 0,time:seconds+omp_lead(50)).
    local here is omp_state(o,first_ut).
    local radius is here[0]:mag.
    // The burn point must stay the same kind of apsis.
    local low_a is radius.
    local high_a is (min(omp_soi(home)*0.95,radius*20)+radius)/2.
    if at_apoapsis { set low_a to (min(omp_floor(home),o["rp"])+radius)/2. set high_a to radius. }
    local best is lex("cost",1e30).
    local waits is 0.
    until waits > 3 {
        local start_ut is first_ut+waits*o["period"].
        for fit in omp_drift_periods(omp_longitude(here[0],start_ut,home),inputs["longitude"],day,
            omp_circle*sqrt(low_a^3/mu),omp_circle*sqrt(high_a^3/mu),8) {
            local speed is sqrt(max(0,mu*(2/radius-1/(mu*(fit[0]/omp_circle)^2)^(1/3)))).
            local value is abs(speed-here[1]:mag)+omp_patience*(waits*o["period"]+fit[0]*fit[1])/3600.
            if value < best["cost"] { set best to lex("cost",value,"speed",speed,"period",fit[0],"count",fit[1],"ut",start_ut). }
        }
        set waits to waits+1.
    }
    if not best:haskey("speed") { return omp_fail("No safe orbit brings the "+name+" over that longitude."). }
    local wanted is omp_forward(o,here[0])*best["speed"].
    local after is omp_after(o,best["ut"],wanted).
    local pass_ut is best["ut"]+best["count"]*best["period"].
    local notes is list().
    notes:add(name+" passes longitude "+round(omp_longitude(here[0],pass_ut,home),1)+" after "+best["count"]+" orbits, in "+omp_duration(pass_ut-time:seconds)+".").
    omp_low_note(notes,home,after["rp"]).
    return omp_plan(list(omp_burn("Move "+name,o,best["ut"],wanted)),notes).
}

// ---------------------------------------------------------------- plane and apsis together

// Velocity direction along the horizon at a point for an inclination, closest
// to the current direction. Zero vector when the latitude is too high for it.
function omp_course {
    parameter position, velocity_vector, inclination_deg.
    local up_axis is position:normalized.
    local latitude_cos is sqrt(max(0,1-up_axis:z^2)).
    if latitude_cos < 0.000001 {
        if abs(inclination_deg-90) > 0.01 { return V(0,0,0). }
        return vxcl(up_axis,velocity_vector):normalized.
    }
    local cosine is cos(inclination_deg)/latitude_cos.
    if abs(cosine) > 1.0000001 { return V(0,0,0). }
    set cosine to omp_clamp(cosine,-1,1).
    local east is vcrs(V(0,0,1),up_axis):normalized.
    local north_axis is vcrs(up_axis,east).
    local sine is sqrt(1-cosine^2).
    if vdot(velocity_vector,north_axis) < 0 { set sine to -sine. }
    return east*cosine+north_axis*sine.
}

// Inputs: inclination (deg), new_apsis (m, altitude of the other side of the
// orbit), burn_at (apoapsis or periapsis). One burn does both.
function plan_plane_and_apsis {
    parameter inputs.
    local home is ship:body.
    local o is omp_orbit(ship:orbit).
    local at_apoapsis is (""+omp_input(inputs,"burn_at","apoapsis")):contains("apoapsis").
    local name is choose "apoapsis" if at_apoapsis else "periapsis".
    if at_apoapsis and o["e"] >= 1 { return omp_fail("An escape path has no apoapsis. Burn at periapsis."). }
    local mu is o["mu"].
    local far_radius is home:radius+inputs["new_apsis"].
    if far_radius <= home:radius { return omp_fail("The new apsis is below the surface."). }
    if home:hasbody and far_radius >= home:soiradius { return omp_fail("The new apsis is outside the sphere of influence of "+home:name+"."). }
    local ta is choose 180 if at_apoapsis else 0.
    local here is omp_state_at_ta(o,ta).
    local radius is here[0]:mag.
    local site_latitude is arcsin(omp_clamp(here[0]:z/radius,-1,1)).
    local course is omp_course(here[0],here[1],inputs["inclination"]).
    if course:mag = 0 {
        return omp_fail("The "+name+" is at latitude "+round(site_latitude,1)+": inclinations below "+round(abs(site_latitude),1)+
            " deg cannot be reached there. Use the other apsis or Change inclination.").
    }
    local wanted is course*omp_apsis_speed(radius,far_radius,mu).
    local dv is (wanted-here[1]):mag.
    local ut is omp_ut_at_ta(o,ta,time:seconds+omp_lead(dv)).
    if ut < 0 { return omp_fail("Periapsis is already behind the craft."). }
    local notes is list().
    local turn is 2*here[1]:mag*sin(vang(course,here[1])/2).
    local apart is min(turn,2*omp_apsis_speed(radius,far_radius,mu)*sin(vang(course,here[1])/2))+abs(wanted:mag-here[1]:mag).
    if apart-dv > 0.5 { notes:add("Saves "+round(apart-dv,0)+" m/s against two separate burns."). }
    omp_low_note(notes,home,min(radius,far_radius)).
    return omp_plan(list(omp_burn("Plane and apsis",o,ut,wanted)),notes).
}

// ---------------------------------------------------------------- phasing

// Inputs: orbits (number of revolutions, 0 = choose), and either target_name
// (meet it) or angle (deg to move ahead in the own orbit, negative = back).
function plan_phase_orbit {
    parameter inputs.
    local home is ship:body.
    local o is omp_orbit(ship:orbit).
    if o["e"] >= 1 { return omp_fail("The craft is on an escape path. Use Capture first."). }
    local mu is o["mu"].
    local orbits is round(omp_input(inputs,"orbits",0)).
    local wanted_name is omp_input(inputs,"target_name","").
    local meets is wanted_name <> "".
    local goal_orbit is o.
    if meets {
        local goal_craft is omp_find_target(wanted_name).
        if goal_craft:length = 0 { return omp_fail("There is no target named "+wanted_name+"."). }
        if goal_craft[0]:orbit:body:name <> home:name { return omp_fail(wanted_name+" does not orbit "+home:name+"."). }
        set goal_orbit to omp_orbit(goal_craft[0]:orbit).
        if goal_orbit["e"] >= 1 { return omp_fail(wanted_name+" is on an escape path."). }
    }
    local angle is omp_input(inputs,"angle",0).
    if not meets and abs(angle) < 0.001 { return omp_fail("Give a phase angle or a target."). }
    local lead is omp_lead(50).
    local start_ut is time:seconds+lead.
    if o["e"] > 0.005 and not meets { set start_ut to omp_ut_at_ta(o,0,start_ut). }
    // Meeting another craft: burn where the two orbits come closest.
    if meets {
        local function gap {
            parameter ta.
            local spot is omp_state_at_ta(o,ta)[0].
            return (spot-omp_state_at_ta(goal_orbit,omp_ta_of(goal_orbit,spot))[0]):mag.
        }
        local meet_ta is omp_minimise(gap@,0,360,24,14).
        if gap(omp_ta_of(o,omp_state(o,start_ut)[0])) > gap(meet_ta)+200 { set start_ut to omp_ut_at_ta(o,meet_ta,start_ut). }
    }
    local here is omp_state(o,start_ut).
    local radius is here[0]:mag.
    local floor_radius is min(omp_floor(home),o["rp"]).
    local top is omp_soi(home)*0.95.
    local best is lex("cost",1e30).
    // Times at which the own orbit must close: now or later target passages.
    local first_pass is start_ut.
    if meets { set first_pass to omp_ut_at_ta(goal_orbit,omp_ta_of(goal_orbit,here[0]),start_ut+1). }
    local count is choose 1 if orbits < 1 else orbits.
    local last_count is choose 12 if orbits < 1 else orbits.
    until count > last_count {
        local lap is 0.
        until lap > 1 {
            local end_ut is 0.
            if meets {
                // The passage nearest to COUNT revolutions, and its neighbour.
                set end_ut to first_pass+max(0,floor((start_ut+count*o["period"]-first_pass)/goal_orbit["period"])+lap)*goal_orbit["period"].
            } else { set end_ut to start_ut+o["period"]*(count-angle/360). if lap = 1 { set end_ut to 0. } }
            local period is (end_ut-start_ut)/count.
            if period > 0 {
                local sma is (mu*(period/omp_circle)^2)^(1/3).
                local speed2 is mu*(2/radius-1/sma).
                if speed2 > 0 {
                    local first_velocity is here[1]:normalized*sqrt(speed2).
                    local loop_orbit is omp_from_state(here[0],first_velocity,start_ut,mu).
                    if loop_orbit["rp"] >= floor_radius-1 and loop_orbit["ra"] < top {
                        local last_velocity is choose omp_state(goal_orbit,end_ut)[1] if meets else here[1].
                        local value is (first_velocity-here[1]):mag+(last_velocity-first_velocity):mag+omp_patience*(end_ut-start_ut)/3600.
                        if value < best["cost"] {
                            set best to lex("cost",value,"first",first_velocity,"last",last_velocity,"end",end_ut,"orbit",loop_orbit,"count",count).
                        }
                    }
                }
            }
            set lap to lap+1.
        }
        set count to count+1.
    }
    if not best:haskey("first") { return omp_fail("No safe phasing orbit fits. Allow more orbits."). }
    local notes is list().
    notes:add("Phasing takes "+best["count"]+" orbits, "+omp_duration(best["end"]-start_ut)+".").
    if meets {
        local miss is (omp_state(best["orbit"],best["end"])[0]-omp_state(goal_orbit,best["end"])[0]):mag.
        notes:add("Closest point "+omp_km(miss)+" from "+wanted_name+".").
        if miss > 20000 { notes:add("The orbits differ too much for phasing alone: use Intercept or Match target plane first."). }
    }
    local burns is list(omp_burn("Enter phasing orbit",o,start_ut,best["first"]),
        omp_burn(choose "Match "+wanted_name if meets else "Leave phasing orbit",best["orbit"],best["end"],best["last"])).
    return omp_plan(burns,notes).
}

// The selected target when its name fits, else a vessel or body by name, as a
// list with one entry; empty when unknown.
function omp_find_target {
    parameter wanted_name.
    if hastarget { if wanted_name = "" or target:name = wanted_name { return list(target). } }
    if wanted_name = "" { return list(). }
    if bodyexists(wanted_name) { return list(body(wanted_name)). }
    local all_craft is list().
    list targets in all_craft.
    for craft in all_craft { if craft:name = wanted_name { return list(craft). } }
    return list().
}

// ---------------------------------------------------------------- split a long burn

// Inputs: passes (2 or more). Splits the next node into kicks at the same point
// of successive orbits. The last kick keeps the time and place of the node, so
// a transfer or an escape still works. The caller replaces the node.
function plan_split_burn {
    parameter inputs.
    if not hasnode { return omp_fail("There is no maneuver node to split."). }
    local kicks is round(omp_input(inputs,"passes",2)).
    if kicks < 2 { return omp_fail("Split into at least two passes."). }
    if kicks > 8 { return omp_fail("Split into at most eight passes."). }
    local home is ship:body.
    local mu is home:mu.
    local o is omp_orbit(ship:orbit).
    if o["e"] >= 1 { return omp_fail("An escape path passes the burn point only once."). }
    local plan_node is nextnode.
    local node_ut is plan_node:time.
    local here is omp_state(o,node_ut).
    local along is here[1]:normalized.
    local change is along*plan_node:prograde+o["wx"]*plan_node:normal+vcrs(along,o["wx"])*plan_node:radialout.
    if change:mag < 1 { return omp_fail("The node is too small to split."). }
    // Kick orbits must stay clear of moons and of the sphere of influence.
    local top is omp_soi(home)*0.9.
    for moon in home:orbitingchildren {
        set top to min(top,moon:orbit:semimajoraxis*(1-moon:orbit:eccentricity)-1.5*moon:soiradius).
    }
    local floor_radius is min(omp_floor(home),o["rp"]).
    local function kick_orbit {
        parameter share.
        return omp_from_state(here[0],here[1]+change*share,node_ut,mu).
    }
    local function safe {
        parameter share.
        local loop_orbit is kick_orbit(share).
        return loop_orbit["e"] < 1 and loop_orbit["ra"] > 0 and loop_orbit["ra"] < top and loop_orbit["rp"] >= floor_radius-1.
    }
    // Largest share of the burn that may be done before the last kick.
    local limit is (kicks-1)/kicks.
    if not safe(limit) {
        local low is 0.
        local high is limit.
        local count is 0.
        until count >= 24 {
            local middle is (low+high)/2.
            if safe(middle) { set low to middle. } else { set high to middle. }
            set count to count+1.
        }
        set limit to low.
    }
    if limit < 0.02 { return omp_fail("The first kick would already leave the safe orbits around "+home:name+"."). }
    local function kick_time {
        parameter scale.
        local total is 0.
        local count is 1.
        until count >= kicks {
            set total to total+kick_orbit(limit*scale*count/(kicks-1))["period"].
            set count to count+1.
        }
        return total.
    }
    local timing_matters is plan_node:orbit:hasnextpatch.
    local kick_seconds is omp_burn_seconds(change:mag/kicks).
    local earliest is time:seconds+omp_pointing_time+kick_seconds/2+15.
    local notes is list().
    local scale is 1.
    local start_ut is node_ut.
    if timing_matters {
        // The kicks must fill whole revolutions of the present orbit.
        local laps is min(floor(kick_time(1)/o["period"]+0.000001),floor((node_ut-earliest)/o["period"])).
        if laps < kicks {
            local need is max(kicks,1)*o["period"]+omp_pointing_time+kick_seconds.
            return omp_fail("The node is too close: the kicks need about "+omp_duration(need)+" before it. Use fewer passes or a later node.").
        }
        local low is 0.
        local high is 1.
        local count is 0.
        until count >= 40 {
            set scale to (low+high)/2.
            if kick_time(scale) < laps*o["period"] { set low to scale. } else { set high to scale. }
            set count to count+1.
        }
        set start_ut to node_ut-laps*o["period"].
        notes:add("The last kick keeps the time of the node, "+omp_duration(node_ut-start_ut)+" after the first.").
    } else {
        until start_ut-o["period"] < earliest { set start_ut to start_ut-o["period"]. }
        if start_ut < earliest { set start_ut to omp_ut_at_ta(o,omp_ta_of(o,here[0]),earliest). }
        notes:add("The kicks take "+omp_duration(kick_time(1))+".").
    }
    local burns is list().
    local ut is start_ut.
    local before is o.
    local count is 1.
    until count > kicks {
        local share is choose 1 if count = kicks else limit*scale*count/(kicks-1).
        local now_ut is choose node_ut if timing_matters and count = kicks else ut.
        burns:add(omp_burn("Kick "+count+" of "+kicks,before,now_ut,here[1]+change*share)).
        if count < kicks {
            set before to omp_from_state(here[0],here[1]+change*share,now_ut,mu).
            set ut to now_ut+before["period"].
        }
        set count to count+1.
    }
    local longest is 0.
    for burn in burns { set longest to max(longest,burn["dv"]). }
    notes:add("Longest burn "+omp_duration(omp_burn_seconds(longest))+" instead of "+omp_duration(omp_burn_seconds(change:mag))+".").
    return omp_plan(burns,notes).
}

// Kicks burn several times at one place. Returns the orbit planned after each
// node, with the burn's time and state on it; empty when these are no kicks.
function omp_kick_goals {
    parameter nodes.
    local goals is list().
    if nodes:length < 2 { return goals. }
    for maneuver in nodes {
        local after is maneuver:orbit.
        if after:body:name <> ship:body:name { return list(). }
        local o is omp_orbit(after).
        local state is omp_state(o,maneuver:time).
        if goals:length > 0 and vang(goals[0]["position"],state[0]) > 2 { return list(). }
        goals:add(lex("ut",maneuver:time,"position",state[0],"velocity",state[1])).
    }
    return goals.
}

// Move the nodes from FIRST on so that they reach the planned orbits from the
// orbit the craft has now. A kick a little too long or short changes the period,
// and the next node would burn beside the planned place. Flight 688: three good
// kicks, but 45 s of delay at the last one turned an escape to Duna by 10 deg.
// Returns the largest shift in time, or -1 when the nodes were left alone.
function omp_aim_kicks {
    parameter nodes, goals, first.
    local o is omp_orbit(ship:orbit).
    local moved is list().
    local largest is 0.
    local index is first.
    until index >= nodes:length {
        if o["e"] >= 1 { return -1. }
        local goal is goals[index].
        local ut is omp_ut_at_ta(o,omp_ta_of(o,goal["position"]),goal["ut"]-o["period"]/2).
        local position is omp_state(o,ut)[0].
        // The energy of the planned orbit, a little higher or lower.
        local square is goal["velocity"]:sqrmagnitude+2*o["mu"]*(1/position:mag-1/goal["position"]:mag).
        if square <= 0 or ut < time:seconds+omp_lead(1) { return -1. }
        local wanted is goal["velocity"]:normalized*sqrt(square).
        moved:add(omp_burn("",o,ut,wanted)["node"]).
        set largest to max(largest,abs(ut-goal["ut"])).
        set o to omp_from_state(position,wanted,ut,o["mu"]).
        set index to index+1.
    }
    set index to first.
    for values in moved {
        local maneuver is nodes[index].
        set maneuver:time to values[0].
        set maneuver:radialout to values[1].
        set maneuver:normal to values[2].
        set maneuver:prograde to values[3].
        set index to index+1.
    }
    wait 0.
    return largest.
}

// ---------------------------------------------------------------- tune an encounter

// Inputs: body (name), periapsis (m), inclination (deg around the body, -1 =
// any), delay (s from now). Smallest burn that gives the encounter these
// values. Works for a moon ahead, for the body the craft is flying past now,
// and, through KSP's prediction, for an encounter several patches ahead.
function plan_tune_encounter {
    parameter inputs.
    local wanted_name is inputs["body"].
    if not wanted_name:istype("String") { set wanted_name to wanted_name:name. }
    if wanted_name = "" and ship:orbit:hasnextpatch { set wanted_name to ship:orbit:nextpatch:body:name. }
    local body_choice is omp_find_body(wanted_name).
    if body_choice:length = 0 { return omp_fail("There is no body with that name."). }
    local goal_body is body_choice[0].
    local home is ship:body.
    local goal is goal_body:radius+inputs["periapsis"].
    local wanted_inclination is omp_input(inputs,"inclination",-1).
    if inputs["periapsis"] < 0 { return omp_fail("The periapsis is below the surface of "+goal_body:name+"."). }
    if goal_body:hasbody and goal > 0.8*goal_body:soiradius { return omp_fail("The periapsis must be well inside the sphere of influence of "+goal_body:name+"."). }
    local o is omp_orbit(ship:orbit).
    local ut is time:seconds+max(omp_input(inputs,"delay",0),omp_lead(5)).
    local craft_state is omp_state(o,ut).
    local goal_mu is goal_body:mu.
    local memory is lex("meet_ut",0,"aim",goal,"tilt",wanted_inclination,"side",0,"clamped",false,"exact",false).

    // Residuals from the passage: angular momentum H, speed far out and the
    // direction the craft comes from.
    local function passage_residuals {
        parameter momentum, speed, incoming, distance.
        local wanted is omp_wanted_momentum(memory["aim"],speed,distance,goal_mu).
        if wanted_inclination < 0 { return list((momentum:mag-wanted)/speed/20). }
        local upright is omp_unit(vxcl(incoming,V(0,0,1)),V(1,0,0)).
        local across is vcrs(incoming,upright).
        // Lowest possible inclination is the declination of the incoming path.
        local reach is sqrt(max(0.000001,1-incoming:z^2)).
        local cosine is cos(memory["tilt"])/reach.
        set memory["clamped"] to abs(cosine) > 1.
        set cosine to omp_clamp(cosine,-1,1).
        if memory["side"] = 0 { set memory["side"] to choose 1 if vdot(momentum,across) >= 0 else -1. }
        return list((vdot(momentum,upright)-wanted*cosine)/speed/20,
            (vdot(momentum,across)-memory["side"]*wanted*sqrt(1-cosine^2))/speed/20).
    }
    local function conic_residuals {
        parameter passage.
        if passage["e"] < 1.000001 { return list(). }
        local speed is sqrt(-goal_mu/passage["a"]).
        local incoming is (passage["px"]+passage["qx"]*passage["root"])/passage["e"].
        return passage_residuals(passage["wx"]*sqrt(goal_mu*passage["slr"]),speed,incoming,1e30).
    }

    local answer is V(0,0,0).
    local solved is false.
    if home:name = goal_body:name {
        if o["e"] < 1 { return omp_fail("The orbit around "+home:name+" is closed. Use Change periapsis."). }
        local pass_ut is omp_ut_at_ta(o,0,time:seconds).
        if pass_ut < ut { return omp_fail("Periapsis is too close or already behind the craft."). }
        local residuals is {
            parameter change.
            return conic_residuals(omp_from_state(craft_state[0],craft_state[1]+change,ut,o["mu"])).
        }.
        local fix is omp_correct(residuals,V(0,0,0),0.02).
        set answer to fix["change"].
        set solved to fix["ok"].
    } else if goal_body:hasbody and goal_body:body:name = home:name {
        // Own patched conics; KSP checks the result below.
        local goal_orbit is omp_orbit(goal_body:orbit).
        local soi is goal_body:soiradius.
        if ship:orbit:hasnextpatch {
            if ship:orbit:nextpatch:body:name = goal_body:name { set memory["meet_ut"] to ship:orbit:nextpatch:epoch+soi/max(100,craft_state[1]:mag). }
        }
        if memory["meet_ut"] = 0 {
            // Closest approach on the present path, up to the edge or one revolution.
            local end_ut is ut.
            if o["e"] < 1 { set end_ut to ut+o["period"]. }
            else { set end_ut to omp_ut_at_ta(o,omp_ta_at_radius(o,min(omp_soi(home),goal_orbit["ra"]*1.5)),ut). }
            local function gap {
                parameter when_ut.
                return (omp_state(o,when_ut)[0]-omp_state(goal_orbit,when_ut)[0]):mag.
            }
            if end_ut > ut { set memory["meet_ut"] to omp_minimise(gap@,ut,end_ut,60,12). }
            if end_ut <= ut or gap(memory["meet_ut"]) > max(6*soi,0.1*goal_orbit["a"]) {
                return omp_fail("The path does not come near "+goal_body:name+". Plan a transfer first.").
            }
        }
        if memory["meet_ut"] < ut { return omp_fail("The burn would come after the encounter."). }
        local residuals is {
            parameter change.
            local track is omp_from_state(craft_state[0],craft_state[1]+change,ut,o["mu"]).
            local meeting is omp_meet(track,goal_orbit,choose soi if memory["exact"] else 0,memory["meet_ut"]).
            if meeting:length = 0 { return list(). }
            if not memory["exact"] {
                set memory["meet_ut"] to meeting[2].
                return passage_residuals(vcrs(meeting[0],meeting[1]),meeting[1]:mag,meeting[1]:normalized,1e30).
            }
            return conic_residuals(omp_from_state(meeting[0],meeting[1],meeting[2],goal_mu)).
        }.
        local fix is omp_correct(residuals,V(0,0,0),0.02).
        if fix["ok"] {
            set memory["exact"] to true.
            set fix to omp_correct(residuals,fix["change"],0.02).
        }
        set answer to fix["change"].
        set solved to fix["ok"].
        // KSP has the last word.
        local tries is 0.
        until tries >= 3 or not solved {
            local seen is omp_ksp_patch(list(omp_burn("",o,ut,craft_state[1]+answer)),goal_body).
            if not seen["found"] { break. }
            if abs(seen["periapsis"]-inputs["periapsis"]) < 300 { break. }
            set memory["aim"] to max(goal*0.3,memory["aim"]-(seen["periapsis"]-inputs["periapsis"])).
            set fix to omp_correct(residuals,answer,0.02).
            if not fix["ok"] { break. }
            set answer to fix["change"].
            set tries to tries+1.
        }
    } else {
        if hasnode { return omp_fail("Execute or delete the existing nodes first."). }
        // Several patches ahead: move a node and read KSP's prediction.
        local along is craft_state[1]:normalized.
        local out is vcrs(along,o["wx"]).
        local probe is node(ut,0,0,0).
        add probe.
        wait 0.
        local residuals is {
            parameter change.
            set probe:prograde to vdot(change,along).
            set probe:normal to vdot(change,o["wx"]).
            set probe:radialout to vdot(change,out).
            local patch is probe:orbit.
            local hops is 0.
            until patch:body:name = goal_body:name or hops > 6 {
                if not patch:hasnextpatch { return list(). }
                set patch to patch:nextpatch.
                set hops to hops+1.
            }
            if patch:body:name <> goal_body:name { return list(). }
            return conic_residuals(omp_orbit(patch)).
        }.
        if residuals(V(0,0,0)):length = 0 {
            remove probe.
            wait 0.
            return omp_fail("KSP predicts no encounter with "+goal_body:name+" to tune. Plan a transfer first.").
        }
        local fix is omp_correct(residuals,V(0,0,0),0.02,20).
        remove probe.
        wait 0.
        set answer to fix["change"].
        set solved to fix["ok"].
    }
    if not solved { return omp_fail("No small correction reaches that periapsis. Try an earlier burn or another periapsis."). }
    if answer:mag < 0.02 { return omp_fail("This needs a change of only "+round(answer:mag*1000,1)+" mm/s, too small to burn. Check again closer to "+goal_body:name+"."). }
    local burn is omp_burn("Tune "+goal_body:name+" encounter",o,ut,craft_state[1]+answer).
    local notes is list().
    local seen is omp_ksp_patch(list(burn),goal_body).
    if seen["found"] { notes:add(goal_body:name+" periapsis "+omp_km(seen["periapsis"])+", inclination "+round(seen["inclination"],1)+" deg."). }
    else if goal_body:hasbody and home:name = goal_body:body:name { notes:add(omp_unseen_note(omp_after(o,ut,craft_state[1]+answer),goal_body,memory["meet_ut"])). }
    else { notes:add("KSP shows no encounter: check the map before burning."). }
    if memory["clamped"] { notes:add("That inclination is not possible on this approach: the closest one is planned."). }
    omp_low_note(notes,goal_body,goal).
    return omp_plan(list(burn),notes).
}

// ---------------------------------------------------------------- intercept

// Cheapest path to a target orbit over a grid of departure and arrival times,
// then refined. WINDOW: lex("start","end","longest" (flight time),"match"
// (count the arrival burn), "hurry" (prefer early arrival)). Returns
// lex("ok","ut","meet_ut","velocity","dv") with DV the counted cost.
function omp_search_paths {
    parameter o, goal_orbit, window, floor_radius.
    local mu is o["mu"].
    local result is lex("ok",false).
    local shortest is min(window["longest"]*0.05,0.1*min(o["period"],abs(goal_orbit["period"]))).
    local rows is omp_clamp(ceiling((window["end"]-window["start"])/o["period"]*14),6,36).
    if window["end"]-window["start"] < 1 { set rows to 0. }
    local columns is 26.
    // Departure and arrival states are shared by the whole grid.
    local first_arrival is window["start"]+shortest.
    local arrival_spacing is (window["end"]+window["longest"]-first_arrival)/(rows+columns).
    local arrivals is list().
    local index is 0.
    until index > rows+columns {
        local ut is first_arrival+index*arrival_spacing.
        arrivals:add(list(ut,omp_state(goal_orbit,ut))).
        set index to index+1.
    }
    local function cost_of {
        parameter here, there, flight_time.
        local ways is omp_lambert(here[0],there[0],flight_time,mu,o["wx"]).
        local cost is (ways[0]-here[1]):mag.
        if window["match"] { set cost to cost+(there[1]-ways[1]):mag. }
        // Keep off paths whose periapsis lies on the way and too low.
        local climb1 is vdot(ways[0],here[0]).
        local climb2 is vdot(ways[1],there[0]).
        if (climb1 < 0 and climb2 > 0) or (climb1*climb2 > 0 and (there[0]:mag-here[0]:mag)*climb1 < 0) {
            local slr is vcrs(here[0],ways[0]):sqrmagnitude/mu.
            local ecc is sqrt(max(0,1-slr*(2/here[0]:mag-ways[0]:sqrmagnitude/mu))).
            local lowest is slr/(1+ecc).
            if lowest < floor_radius { set cost to cost+500+(floor_radius-lowest)/100. }
        }
        return cost.
    }
    local picks is list().
    local row is 0.
    until row > rows {
        local ut is window["start"].
        if rows > 0 { set ut to ut+(window["end"]-window["start"])*row/rows. }
        local here is omp_state(o,ut).
        local row_best is lex("dv",1e30).
        for arrival in arrivals {
            local flight_time is arrival[0]-ut.
            if flight_time >= shortest and flight_time <= window["longest"]*1.0001 {
                local dv is cost_of(here,arrival[1],flight_time).
                if dv < row_best["dv"] { set row_best to lex("dv",dv,"ut",ut,"meet_ut",arrival[0]). }
                if window["hurry"] { picks:add(lex("dv",dv,"ut",ut,"meet_ut",arrival[0])). }
            }
        }
        if not window["hurry"] and row_best:haskey("ut") { picks:add(row_best). }
        set row to row+1.
    }
    if picks:length = 0 { return result. }
    // Refine the best few starting points.
    local function refine {
        parameter pick, fixed_arrival.
        local move_ut is max(5,(window["end"]-window["start"])/max(1,rows)/2).
        local move_meet is arrival_spacing/2.
        local halvings is 0.
        until halvings > 9 {
            local better is false.
            for trial in list(list(1,0),list(-1,0),list(0,1),list(0,-1),list(1,1),list(-1,-1)) {
                if not (fixed_arrival and trial[1] <> 0) {
                    local ut is omp_clamp(pick["ut"]+trial[0]*move_ut,window["start"],window["end"]).
                    local meet_ut is pick["meet_ut"]+trial[1]*move_meet.
                    if meet_ut-ut >= shortest and meet_ut-ut <= window["longest"]*1.0001 {
                        local dv is cost_of(omp_state(o,ut),omp_state(goal_orbit,meet_ut),meet_ut-ut).
                        if dv < pick["dv"]-0.001 { set pick to lex("dv",dv,"ut",ut,"meet_ut",meet_ut). set better to true. }
                    }
                }
            }
            if not better { set move_ut to move_ut/2. set move_meet to move_meet/2. set halvings to halvings+1. }
        }
        return pick.
    }
    local best is lex("score",1e30).
    local tries is 0.
    until tries >= 3 or picks:length = 0 {
        local chosen is 0.
        set index to 1.
        until index >= picks:length {
            local waiting is omp_patience/3600*(picks[index]["meet_ut"]-picks[chosen]["meet_ut"]).
            if picks[index]["dv"]+waiting < picks[chosen]["dv"] { set chosen to index. }
            set index to index+1.
        }
        local start_pick is picks[chosen].
        if not window["hurry"] {
            // Drop the neighbours of this one: they lead to the same minimum.
            local rest is list().
            for pick in picks {
                if abs(pick["ut"]-start_pick["ut"]) > 1.5*(window["end"]-window["start"])/max(1,rows) { rest:add(pick). }
            }
            set picks to rest.
        }
        local pick is refine(start_pick,false).
        local score is pick["dv"]+omp_patience*(pick["meet_ut"]-window["start"])/3600.
        if score < best["score"] { set best to pick. best:add("score",score). }
        if window["hurry"] { break. }
        set tries to tries+1.
    }
    if not best:haskey("ut") { return result. }
    if window["hurry"] {
        // Earliest arrival that costs at most half as much again plus 50 m/s.
        local budget is best["dv"]*1.5+50.
        local soon is best.
        for pick in picks {
            if pick["dv"] <= budget and pick["meet_ut"] < soon["meet_ut"] { set soon to pick. }
        }
        set best to refine(soon,true).
    }
    local here is omp_state(o,best["ut"]).
    set result["ok"] to true.
    set result["ut"] to best["ut"].
    set result["meet_ut"] to best["meet_ut"].
    set result["dv"] to best["dv"].
    set result["velocity"] to omp_lambert(here[0],omp_state(goal_orbit,best["meet_ut"])[0],best["meet_ut"]-best["ut"],mu,o["wx"])[0].
    return result.
}

// A way to the target over several revolutions. Two orbits of almost the same size drift
// past each other slowly: a direct path to a target half an orbit away costs kilometres per
// second, a slightly different period next to nothing. Three burns: into a phasing orbit, after COUNT
// revolutions at the same point over to the target's orbit, and the match there.
// Returns lex("ok","score","ut","velocity","over_ut","over_velocity","meet_ut","dv","count").
function omp_search_revolutions {
    parameter o, goal_orbit, start_ut, floor_radius, match is true.
    local best is lex("ok",false,"score",1e30).
    local mu is o["mu"].
    local top is omp_soi(ship:body)*0.95.
    local here is omp_state(o,start_ut).
    local radius is here[0]:mag.
    local out is here[0]:normalized.
    local along is here[1]:normalized.
    local ahead is vcrs(o["wx"],out).
    // Beside the half turn: exactly there the arc has no plane of its own.
    for part_turn in list(0.44,0.56) {
        local place is out*cos(360*part_turn)+ahead*sin(360*part_turn).
        local first_pass is omp_ut_at_ta(goal_orbit,omp_ta_of(goal_orbit,place),start_ut+1).
        for count in range(1,13) {
            local nearest is max(0,floor((start_ut+(count+part_turn)*o["period"]-first_pass)/goal_orbit["period"])).
            for lap in list(nearest,nearest+1) {
                local meet_ut is first_pass+lap*goal_orbit["period"].
                local there is omp_state(goal_orbit,meet_ut).
                // An ellipse that touches both heights takes about this long for the way over.
                local over_time is omp_circle*sqrt(((radius+there[0]:mag)/2)^3/mu)*part_turn.
                local period is (meet_ut-over_time-start_ut)/count.
                local sma is choose (mu*(period/omp_circle)^2)^(1/3) if period > 0 else 0.
                local speed2 is choose mu*(2/radius-1/sma) if sma > 0 else -1.
                if speed2 > 0 {
                    local first_velocity is along*sqrt(speed2).
                    local wait_orbit is omp_from_state(here[0],first_velocity,start_ut,mu).
                    local dv is (first_velocity-here[1]):mag.
                    if wait_orbit["rp"] >= floor_radius-1 and wait_orbit["ra"] < top and dv < best["score"] {
                        local ways is omp_lambert(here[0],there[0],over_time,mu,o["wx"]).
                        local track is omp_from_state(here[0],ways[0],start_ut+count*period,mu).
                        set dv to dv+(ways[0]-first_velocity):mag.
                        if match { set dv to dv+(there[1]-ways[1]):mag. }
                        local score is dv+omp_patience*(meet_ut-start_ut)/3600.
                        if track["rp"] >= floor_radius-1 and score < best["score"] {
                            set best to lex("ok",true,"score",score,"ut",start_ut,"velocity",first_velocity,"over_ut",start_ut+count*period,
                                "over_velocity",ways[0],"meet_ut",meet_ut,"dv",dv,"count",count).
                        }
                    }
                }
            }
        }
    }
    return best.
}

// Inputs: target_name, earliest and latest departure (s from now, latest 0 =
// choose), max_flight_time (s, 0 = choose), priority (dv or time), arrival
// (match or flyby).
function plan_intercept {
    parameter inputs.
    local home is ship:body.
    local wanted_name is omp_input(inputs,"target_name","").
    local goal_craft is omp_find_target(wanted_name).
    if goal_craft:length = 0 { return omp_fail(choose "Select a target in map view first." if wanted_name = "" else "There is no target named "+wanted_name+"."). }
    set goal_craft to goal_craft[0].
    if goal_craft:name = ship:name and goal_craft:istype("Vessel") { if goal_craft = ship { return omp_fail("The target is this craft."). } }
    if goal_craft:name = home:name { return omp_fail("The craft already orbits "+home:name+"."). }
    if goal_craft:orbit:body:name <> home:name { return omp_fail(goal_craft:name+" does not orbit "+home:name+"."). }
    local o is omp_orbit(ship:orbit).
    if o["e"] >= 1 { return omp_fail("The craft is on an escape path. Use Capture first."). }
    local goal_orbit is omp_orbit(goal_craft:orbit).
    local goal_period is choose goal_orbit["period"] if goal_orbit["e"] < 1 else o["period"]*2.
    local longer is max(o["period"],goal_period).
    local start_ut is time:seconds+max(omp_input(inputs,"earliest",0),omp_lead(100)).
    local latest is omp_input(inputs,"latest",0).
    local end_ut is time:seconds+latest.
    if latest <= 0 {
        // One meeting cycle of the two orbits, within reason.
        local cycle is 1/max(0.000000000001,abs(1/o["period"]-1/goal_period)).
        set end_ut to start_ut+omp_clamp(cycle*1.05,o["period"],8*longer).
    }
    if end_ut < start_ut { return omp_fail("The departure window ends before the craft can be ready ("+omp_duration(start_ut-time:seconds)+")."). }
    local longest is omp_input(inputs,"max_flight_time",0).
    if longest <= 0 { set longest to longer. }
    local match is omp_input(inputs,"arrival","match") <> "flyby".
    local hurry is omp_input(inputs,"priority","dv") = "time".
    local floor_radius is min(omp_floor(home),min(o["rp"],goal_orbit["rp"])).
    local found is omp_search_paths(o,goal_orbit,lex("start",start_ut,"end",end_ut,"longest",longest,"match",match,"hurry",hurry),floor_radius).

    // Two craft on nearly the same orbit: a phasing orbit beats every direct path.
    local notes is list().
    if latest <= 0 and vang(o["wx"],goal_orbit["wx"]) < 2 and abs(o["a"]-goal_orbit["a"]) < 0.08*o["a"] {
        local phased is plan_phase_orbit(lex("target_name",goal_craft:name,"orbits",0)).
        if phased["ok"] {
            local after_first is omp_apply(o,phased["burns"][0]).
            local meet_ut is phased["burns"][1]["node"][0].
            local miss is (omp_state(after_first,meet_ut)[0]-omp_state(goal_orbit,meet_ut)[0]):mag.
            // A flyby needs only the first of the two burns.
            if not match { set phased["burns"] to phased["burns"]:sublist(0,1). }
            local total is omp_total(phased["burns"]).
            local better is not found["ok"].
            if found["ok"] {
                set better to total+omp_patience*(meet_ut-found["meet_ut"])/3600 < found["dv"].
                if hurry { set better to 2*total+50 < found["dv"]. }
            }
            if miss < 5000 and better {
                phased["notes"]:add("Phasing is cheaper here than a direct path.").
                return phased.
            }
        }
    }
    if latest <= 0 and longest = longer and vang(o["wx"],goal_orbit["wx"]) < 20 and abs(o["a"]-goal_orbit["a"]) < 0.3*o["a"] and not hurry {
        local later is omp_search_revolutions(o,goal_orbit,start_ut,floor_radius,match).
        if later["ok"] {
            // The same measure for both: the burns and the hours until the meeting.
            local direct_score is choose found["dv"]+omp_patience*(found["meet_ut"]-start_ut)/3600 if found["ok"] else 1e30.
            if later["score"] < direct_score {
                local wait_orbit is omp_after(o,later["ut"],later["velocity"]).
                local over_orbit is omp_after(wait_orbit,later["over_ut"],later["over_velocity"]).
                local three is list(omp_burn("Enter phasing orbit",o,later["ut"],later["velocity"]),
                    omp_burn("Intercept "+goal_craft:name,wait_orbit,later["over_ut"],later["over_velocity"])).
                if match { three:add(omp_burn("Match velocity",over_orbit,later["meet_ut"],omp_state(goal_orbit,later["meet_ut"])[1])). }
                notes:add("Phasing takes "+later["count"]+" orbits, meets "+goal_craft:name+" in "+omp_duration(later["meet_ut"]-time:seconds)+".").
                notes:add("Total "+round(omp_total(three),0)+" m/s.").
                local three_plan is omp_plan(three,notes).
                set three_plan["meet_ut"] to later["meet_ut"].
                return three_plan.
            }
        }
    }
    if not found["ok"] { return omp_fail("No safe path to "+goal_craft:name+" in that window. Allow a later departure or a longer flight."). }
    local burns is list(omp_burn("Intercept "+goal_craft:name,o,found["ut"],found["velocity"])).
    local track is omp_after(o,found["ut"],found["velocity"]).
    local arrival is omp_state(track,found["meet_ut"]).
    local arrival_speed is (omp_state(goal_orbit,found["meet_ut"])[1]-arrival[1]):mag.
    if match { burns:add(omp_burn("Match velocity",track,found["meet_ut"],omp_state(goal_orbit,found["meet_ut"])[1])). }
    notes:add("Departs in "+omp_duration(found["ut"]-time:seconds)+", flies "+omp_duration(found["meet_ut"]-found["ut"])+", arrives with "+round(arrival_speed,0)+" m/s.").
    notes:add("Total "+round(omp_total(burns),0)+" m/s.").
    if goal_craft:istype("Body") { notes:add("The path aims at the centre of "+goal_craft:name+": use Fly to a moon or Correct an encounter for a periapsis."). }
    return omp_plan(burns,notes).
}

// The orbit after a planned burn.
function omp_apply {
    parameter o, burn.
    local n is burn["node"].
    local here is omp_state(o,n[0]).
    local along is here[1]:normalized.
    return omp_from_state(here[0],here[1]+along*n[3]+o["wx"]*n[2]+vcrs(along,o["wx"])*n[1],n[0],o["mu"]).
}

// ---------------------------------------------------------------- one-burn changes of the orbit

// When the current path ends in a change of sphere of influence, else never.
function omp_path_end {
    if hasnode { return 1e30. }
    if ship:orbit:hasnextpatch { return time:seconds+ship:orbit:nextpatcheta. }
    return 1e30.
}

// Direction of the ascending node, or a zero vector for an equatorial orbit.
function omp_node_line {
    parameter o.
    local line is V(-o["wx"]:y,o["wx"]:x,0).
    if line:mag < 0.0002 { return V(0,0,0). }
    return line:normalized.
}

// First time from EARLIEST on that the craft is at the chosen burn position.
// Returns lex("ut","problem").
function omp_burn_time {
    parameter o, inputs, earliest.
    local place is omp_input(inputs,"burn_at","at periapsis").
    local result is lex("ut",-1,"problem","").
    if place = "after fixed time" {
        set result["ut"] to max(earliest,time:seconds+omp_input(inputs,"delay",0)).
    } else if place = "at apoapsis" {
        if o["e"] >= 1 { set result["problem"] to "An escape path has no apoapsis.". return result. }
        set result["ut"] to omp_ut_at_ta(o,180,earliest).
    } else if place = "at altitude" {
        local height is omp_input(inputs,"burn_altitude",0).
        local radius is ship:body:radius+height.
        local ta is omp_ta_at_radius(o,radius).
        if ta < 0 {
            // Within a hair of an apsis, or a round orbit at that altitude.
            if abs(radius-o["rp"]) < 50 { set ta to 0. }
            if o["e"] < 1 and abs(radius-o["ra"]) < 50 { set ta to 180. }
            if ta >= 0 and o["e"] < 0.000001 { set result["ut"] to earliest. return result. }
        }
        if ta < 0 {
            local range_text is "above "+omp_km(o["rp"]-ship:body:radius).
            if o["e"] < 1 { set range_text to "between "+omp_km(o["rp"]-ship:body:radius)+" and "+omp_km(o["ra"]-ship:body:radius). }
            set result["problem"] to "The craft never is at "+omp_km(height)+": its orbit stays "+range_text+".".
            return result.
        }
        local climbing is omp_ut_at_ta(o,ta,earliest).
        local sinking is omp_ut_at_ta(o,-ta,earliest).
        set result["ut"] to min(climbing,sinking).
        if result["ut"] < 0 { set result["ut"] to max(climbing,sinking). }
    } else if place:contains("equatorial") {
        local line is omp_node_line(o).
        if line:mag = 0 { set result["problem"] to "The orbit is equatorial: it never crosses the equator.". return result. }
        if place:contains("DN") { set line to -line. }
        set result["ut"] to omp_ut_at_ta(o,omp_ta_of(o,line),earliest).
    } else {
        set result["ut"] to omp_ut_at_ta(o,0,earliest).
    }
    if result["ut"] < 0 { set result["problem"] to "The craft does not pass that point again on this path.". }
    else if result["ut"] > omp_path_end() {
        set result["ut"] to -1.
        set result["problem"] to "The craft changes to another sphere of influence before it gets there.".
    }
    return result.
}

// One burn at the chosen position. SHAPE takes list(position, velocity) before
// the burn and returns list(new velocity, problem). A long burn needs more
// lead, which can move it to the next pass.
function omp_shape_burn {
    parameter label, o, inputs, shape, nothing_text, notes is list().
    local lead is omp_lead(0).
    local ut is 0.
    local wanted is list().
    local here is list().
    local count is 0.
    until count >= 4 {
        local slot is omp_burn_time(o,inputs,time:seconds+lead).
        if slot["problem"] <> "" { return omp_fail(slot["problem"]). }
        if count > 0 and abs(slot["ut"]-ut) < 0.5 { break. }
        set ut to slot["ut"].
        set here to omp_state(o,ut).
        set wanted to shape(here).
        if wanted[1] <> "" { return omp_fail(wanted[1]). }
        set lead to max(lead,omp_lead((wanted[0]-here[1]):mag)).
        set count to count+1.
    }
    if (wanted[0]-here[1]):mag < 0.01 { return omp_fail(nothing_text). }
    if inputs:haskey("burn_at") {
        if inputs["burn_at"] = "after fixed time" and ut > time:seconds+omp_input(inputs,"delay",0)+5 {
            notes:add("Burns in "+omp_duration(ut-time:seconds)+": pointing and half the burn need that long.").
        }
    }
    local after is omp_after(o,ut,wanted[0]).
    omp_low_note(notes,ship:body,after["rp"]).
    if after["e"] >= 1 { notes:add("WARNING: the new path leaves "+ship:body:name+"."). }
    else if ship:body:hasbody and after["ra"] >= ship:body:soiradius { notes:add("WARNING: the new orbit leaves the sphere of influence of "+ship:body:name+"."). }
    return omp_plan(list(omp_burn(label,o,ut,wanted[0])),notes).
}

// Velocity turned about the local vertical onto another direction.
function omp_turned {
    parameter position, velocity_vector, direction.
    local out is position:normalized.
    local climb is out*vdot(velocity_vector,out).
    return climb+direction*(velocity_vector-climb):mag.
}

// Which end of the line where the old plane meets the new one to burn at.
// ASCENDING points to the end where the craft climbs. Returns a true anomaly.
function omp_crossing {
    parameter o, ascending, mode.
    local ta is omp_ta_of(o,ascending).
    if mode:contains("AN") or mode:contains("north") { return ta. }
    if mode:contains("DN") or mode:contains("south") { return ta+180. }
    local earliest is time:seconds+omp_lead(50).
    local first_ut is omp_ut_at_ta(o,ta,earliest).
    local other_ut is omp_ut_at_ta(o,ta+180,earliest).
    if first_ut < 0 { return ta+180. }
    if other_ut < 0 { return ta. }
    // The horizontal speed is lowest where the craft is highest. Do not wait
    // half an orbit for a few centimetres per second.
    if mode:contains("cheapest") and abs(cos(ta)*o["e"]) > 0.0005 {
        if cos(ta) > 0 { return ta+180. }
        return ta.
    }
    if other_ut < first_ut { return ta+180. }
    return ta.
}

// Turn the orbit plane onto a new normal where the two planes cross.
function omp_turn_plane {
    parameter label, o, new_normal, ascending, mode, notes is list().
    local ta is omp_crossing(o,ascending,mode).
    local here is omp_state_at_ta(o,ta).
    local wanted is omp_turned(here[0],here[1],vcrs(new_normal,here[0]:normalized)).
    local dv is (wanted-here[1]):mag.
    local ut is omp_ut_at_ta(o,ta,time:seconds+omp_lead(dv)).
    if ut < 0 or ut > omp_path_end() { return omp_fail("The craft does not pass that point again on this path."). }
    set here to omp_state(o,ut).
    return omp_plan(list(omp_burn(label,o,ut,omp_turned(here[0],here[1],vcrs(new_normal,here[0]:normalized)))),notes).
}

function omp_plan_inclination {
    parameter o, inputs, label.
    local mode is omp_input(inputs,"burn_at","at cheapest node").
    local goal is inputs["inclination"].
    local turn is abs(goal-omp_inclination(o)).
    if turn < 0.005 { return omp_fail("The inclination already is "+round(goal,2)+" deg."). }
    local line is omp_node_line(o).
    if line:mag = 0 {
        // An equatorial orbit can start its new plane anywhere: use the highest
        // point, or the first one when the orbit is round.
        local spot is -o["px"].
        if o["e"] < 0.0005 or o["e"] >= 1 or mode:contains("nearest") {
            set spot to omp_state(o,time:seconds+omp_lead(2*o["mu"]/sqrt(o["mu"]*o["slr"])*sin(turn/2))+1)[0].
        }
        set line to V(spot:x,spot:y,0):normalized.
        if mode:contains("DN") { set line to -line. }
        else { set mode to "at AN". }
    }
    // The new plane keeps the ascending node.
    return omp_turn_plane(label,o,V(line:y*sin(goal),-line:x*sin(goal),cos(goal)),line,mode).
}

function omp_plan_lan {
    parameter o, inputs, label.
    local mode is omp_input(inputs,"burn_at","at cheapest peak latitude").
    local goal is omp_wrap(inputs["angle"]).
    if omp_node_line(o):mag = 0 { return omp_fail("The orbit is equatorial: it has no ascending node to move."). }
    local now_lan is omp_wrap(arctan2(o["wx"]:x,-o["wx"]:y)).
    if abs(omp_wrap180(goal-now_lan)) < 0.005 { return omp_fail("The ascending node already is at "+round(goal,2)+" deg."). }
    local tilt is omp_inclination(o).
    if not mode:contains("apsis") {
        // The two planes cross near the highest latitudes.
        local new_normal is V(sin(goal)*sin(tilt),-cos(goal)*sin(tilt),cos(tilt)).
        local line is vcrs(o["wx"],new_normal):normalized.
        if line:z < 0 { set line to -line. }
        return omp_turn_plane(label,o,new_normal,line,mode).
    }
    // At an apsis the plane through the new node and the craft has another tilt.
    local earliest is time:seconds+omp_lead(100).
    local ta is choose 180 if mode:contains("apoapsis") else 0.
    if o["e"] < 1 and (mode:contains("cheapest") or mode:contains("nearest")) {
        set ta to 180.
        if mode:contains("nearest") and omp_ut_at_ta(o,0,earliest) < omp_ut_at_ta(o,180,earliest) { set ta to 0. }
    }
    if ta = 180 and o["e"] >= 1 { return omp_fail("An escape path has no apoapsis."). }
    local node_axis is V(cos(goal),sin(goal),0).
    local function turned_at {
        parameter here.
        local normal_vector is vcrs(node_axis,here[0]:normalized).
        if normal_vector:x*node_axis:y-normal_vector:y*node_axis:x < 0 { set normal_vector to -normal_vector. }
        set normal_vector to normal_vector:normalized.
        return list(omp_turned(here[0],here[1],vcrs(normal_vector,here[0]:normalized)),"",arccos(omp_clamp(normal_vector:z,-1,1))).
    }
    local here is omp_state_at_ta(o,ta).
    if abs(here[0]:z) < 0.002*here[0]:mag { return omp_fail("That apsis lies over the equator. Burn at the highest latitude instead."). }
    local turned is turned_at(here).
    if mode:contains("cheapest") and o["e"] < 1 {
        local low_state is omp_state_at_ta(o,0).
        if (turned_at(low_state)[0]-low_state[1]):mag < (turned[0]-here[1]):mag { set ta to 0. set here to low_state. set turned to turned_at(here). }
    }
    local ut is omp_ut_at_ta(o,ta,time:seconds+omp_lead((turned[0]-here[1]):mag)).
    if ut < 0 or ut > omp_path_end() { return omp_fail("The craft does not pass that apsis again on this path."). }
    set here to omp_state(o,ut).
    set turned to turned_at(here).
    local notes is list().
    if abs(turned[2]-tilt) > 0.05 { notes:add("The inclination changes from "+round(tilt,1)+" to "+round(turned[2],1)+" deg. Burn at a peak latitude to keep it."). }
    return omp_plan(list(omp_burn(label,o,ut,turned[0])),notes).
}

// Turn the ellipse in its plane: a radial burn where the old and the new
// ellipse cross. Both crossings cost the same.
function omp_plan_argument {
    parameter o, inputs, label.
    local mode is omp_input(inputs,"burn_at","nearest").
    if o["e"] < 0.0005 { return omp_fail("The orbit is circular: it has no periapsis to move."). }
    local line is omp_node_line(o).
    if line:mag = 0 { set line to V(cos(ship:orbit:lan),sin(ship:orbit:lan),0). }
    local now_argument is -omp_ta_of(o,line).
    local turn is omp_wrap180(inputs["angle"]-now_argument).
    if abs(turn) < 0.005 { return omp_fail("The periapsis already is there."). }
    local dv is 2*sqrt(o["mu"]/o["slr"])*o["e"]*abs(sin(turn/2)).
    local earliest is time:seconds+omp_lead(dv).
    local climbing is omp_wrap(turn/2).
    if climbing > 180 { set climbing to climbing-180. }
    local climb_ut is omp_ut_at_ta(o,climbing,earliest).
    local sink_ut is omp_ut_at_ta(o,climbing-180,earliest).
    local ut is climb_ut.
    if mode:contains("second") { set ut to sink_ut. }
    else if mode:contains("nearest") {
        set ut to min(climb_ut,sink_ut).
        if ut < 0 { set ut to max(climb_ut,sink_ut). }
    }
    if ut < 0 or ut > omp_path_end() { return omp_fail("The craft does not pass that crossing again on this path."). }
    local here is omp_state(o,ut).
    local out is here[0]:normalized.
    return omp_plan(list(omp_burn(label,o,ut,here[1]-out*(2*vdot(here[1],out)))),list()).
}

// ---------------------------------------------------------------- simple work with a target

// Warn when a path passes a low periapsis between two times.
function omp_dip_note {
    parameter notes, track, from_ut, to_ut.
    if track["rp"] >= omp_floor(ship:body) { return. }
    local low_ut is omp_ut_at_ta(track,0,from_ut).
    if low_ut > 0 and low_ut < to_ut { notes:add("WARNING: the path dips to "+omp_km(track["rp"]-ship:body:radius)+" on the way."). }
}

// Time and distance of the closest approach between two orbits in a window.
function omp_closest {
    parameter o, goal_orbit, from_ut, to_ut.
    local function apart {
        parameter ut.
        return (omp_state(o,ut)[0]-omp_state(goal_orbit,ut)[0]):mag.
    }
    local shorter is to_ut-from_ut.
    if o["e"] < 1 { set shorter to min(shorter,o["period"]). }
    if goal_orbit["e"] < 1 { set shorter to min(shorter,goal_orbit["period"]). }
    local samples is omp_clamp(ceiling((to_ut-from_ut)/shorter*24),24,120).
    local spacing is (to_ut-from_ut)/samples.
    local gaps is list().
    local index is 0.
    until index > samples {
        gaps:add(apart(from_ut+index*spacing)).
        set index to index+1.
    }
    // Refine the three deepest dips: neighbouring passes can be nearly alike.
    local best is lex("ut",from_ut,"distance",gaps[0]).
    local tries is 0.
    until tries >= 3 {
        local lowest is -1.
        set index to 0.
        until index > samples {
            if gaps[index] < 1e29 and (index = 0 or gaps[index] <= gaps[index-1]) and (index = samples or gaps[index] <= gaps[index+1]) {
                if lowest < 0 { set lowest to index. }
                else if gaps[index] < gaps[lowest] { set lowest to index. }
            }
            set index to index+1.
        }
        if lowest < 0 { break. }
        local ut is omp_minimise(apart@,from_ut+max(0,lowest-1)*spacing,from_ut+min(samples,lowest+1)*spacing,2,20).
        local distance is apart(ut).
        if distance < best["distance"] { set best to lex("ut",ut,"distance",distance). }
        set gaps[lowest] to 1e30.
        set tries to tries+1.
    }
    return best.
}

// How far ahead to look for the closest approach.
function omp_approach_end {
    parameter o, goal_orbit, from_ut.
    local span is 0.
    if o["e"] < 1 { set span to o["period"]. }
    else { set span to max(3600,omp_ut_at_ta(o,omp_ta_at_radius(o,omp_soi(ship:body)*0.999),from_ut)-from_ut). }
    if goal_orbit["e"] < 1 { set span to min(max(span,goal_orbit["period"]),3*span). }
    return max(from_ut+60,min(from_ut+1.05*span,omp_path_end()-10)).
}

function omp_plan_match_velocity {
    parameter o, goal_craft, goal_orbit, inputs, label.
    local notes is list().
    local lead is omp_lead(0).
    local ut is 0.
    local dv is 0.
    local early is false.
    local distance is 0.
    local count is 0.
    until count >= 3 {
        local start_ut is time:seconds+lead.
        local next_ut is start_ut.
        if omp_input(inputs,"burn_at","at closest approach") = "after fixed time" {
            set next_ut to max(start_ut,time:seconds+omp_input(inputs,"delay",0)).
        } else {
            local closest is omp_closest(o,goal_orbit,start_ut,omp_approach_end(o,goal_orbit,start_ut)).
            set next_ut to closest["ut"].
            set early to next_ut-start_ut < 2.
        }
        if count > 0 and abs(next_ut-ut) < 1 { break. }
        set ut to next_ut.
        local here is omp_state(o,ut).
        local there is omp_state(goal_orbit,ut).
        set distance to (here[0]-there[0]):mag.
        set dv to (here[1]-there[1]):mag.
        set lead to max(lead,omp_lead(dv)).
        set count to count+1.
    }
    if dv < 0.05 { return omp_fail("The craft already moves with "+goal_craft:name+"."). }
    notes:add(goal_craft:name+" is "+omp_km(distance)+" away at the burn.").
    if early { notes:add("The closest approach comes too soon to prepare: this is the earliest burn."). }
    if distance > 20000 { notes:add("WARNING: too far apart to dock from here. Plan an intercept first."). }
    return omp_plan(list(omp_burn(label,o,ut,omp_state(goal_orbit,ut)[1])),notes).
}

// A small burn now that brings the coming closest approach onto the target.
function omp_plan_fine_tune {
    parameter o, goal_craft, goal_orbit, inputs, label.
    local ut is time:seconds+max(omp_lead(20),omp_input(inputs,"delay",0)).
    local last_ut is omp_approach_end(o,goal_orbit,ut).
    local closest is omp_closest(o,goal_orbit,ut,last_ut).
    if closest["distance"] <= omp_input(inputs,"distance",0) {
        return omp_fail("The craft already passes "+goal_craft:name+" at "+omp_km(closest["distance"])+".").
    }
    local here is omp_state(o,ut).
    local shortest is max(60,(closest["ut"]-ut)*0.5).
    if closest["ut"]-ut < 60 { return omp_fail("The closest approach is too soon after the burn. Burn earlier or match velocity."). }
    local function cost {
        parameter meet_ut.
        return (omp_lambert(here[0],omp_state(goal_orbit,meet_ut)[0],meet_ut-ut,o["mu"],o["wx"])[0]-here[1]):mag.
    }
    local meet_ut is omp_minimise(cost@,ut+shortest,max(ut+shortest+60,min(last_ut,closest["ut"]+(closest["ut"]-ut)*0.5)),16,16).
    local wanted is omp_lambert(here[0],omp_state(goal_orbit,meet_ut)[0],meet_ut-ut,o["mu"],o["wx"])[0].
    local dv is (wanted-here[1]):mag.
    local notes is list("Closest approach was "+omp_km(closest["distance"])+". New one in "+omp_duration(meet_ut-time:seconds)+".").
    if omp_lead(dv) > ut-time:seconds { return omp_fail("That needs "+round(dv,0)+" m/s, too much for a burn so soon. Burn later or plan an intercept."). }
    if dv > 100 { notes:add("WARNING: "+round(dv,0)+" m/s is not a small correction. A new intercept may be cheaper."). }
    if goal_craft:istype("Body") { notes:add("The path aims at the centre of "+goal_craft:name+": use Correct an encounter for a periapsis."). }
    omp_dip_note(notes,omp_after(o,ut,wanted),ut,meet_ut).
    return omp_plan(list(omp_burn(label,o,ut,wanted)),notes).
}

function omp_plan_fixed_intercept {
    parameter o, goal_craft, goal_orbit, inputs.
    local ut is time:seconds+inputs["delay"].
    local flight_time is inputs["flight_time"].
    local here is omp_state(o,ut).
    local there is omp_state(goal_orbit,ut+flight_time).
    local ways is omp_lambert(here[0],there[0],flight_time,o["mu"],o["wx"]).
    local dv is (ways[0]-here[1]):mag.
    if dv < 0.05 { return omp_fail("The craft already is on that path."). }
    if ut < time:seconds+omp_lead(dv) {
        return omp_fail("A burn of "+round(dv,0)+" m/s cannot start before "+omp_duration(omp_lead(dv))+" from now. Leave later.").
    }
    local notes is list("Arrives with "+round((there[1]-ways[1]):mag,0)+" m/s, "+omp_duration(flight_time)+" after the burn.").
    omp_dip_note(notes,omp_after(o,ut,ways[0]),ut,ut+flight_time).
    if goal_craft:istype("Body") { notes:add("The path aims at the centre of "+goal_craft:name+": use Fly to a moon for a periapsis."). }
    return omp_plan(list(omp_burn("Intercept "+goal_craft:name,o,ut,ways[0])),notes).
}

// ---------------------------------------------------------------- basic maneuvers by name

// Maneuvers with one simple burn that this file plans itself.
function omp_is_basic {
    parameter key, inputs.
    if key = "intercept" { return omp_input(inputs,"priority","dv") = "fixed". }
    return list("circularize","apoapsis","periapsis","eccentricity","period","resonance","argument",
        "inclination","lan","match_planes","match_velocity","fine_tune"):contains(key).
}

// INPUTS holds the fields of the maneuver window. AXIS is the wanted semi-major
// axis for period and resonance.
function plan_basic {
    parameter key, inputs, axis is 0, label is "".
    if label = "" { set label to key. }
    local home is ship:body.
    local o is omp_orbit(ship:orbit).
    local mu is o["mu"].
    if key = "circularize" {
        return omp_shape_burn(label,o,inputs,{
            parameter here.
            return list(omp_forward(o,here[0])*sqrt(mu/here[0]:mag),"").
        },"The orbit already is circular.").
    }
    if key = "apoapsis" or key = "periapsis" {
        local radius is home:radius+inputs["altitude"].
        local high is key = "apoapsis".
        if high and home:hasbody and radius >= home:soiradius { return omp_fail("That apoapsis is outside the sphere of influence of "+home:name+"."). }
        return omp_shape_burn(label,o,inputs,{
            parameter here.
            local distance is here[0]:mag.
            if high and radius < distance-1 { return list(here[1],"The craft is at "+omp_km(distance-home:radius)+" at that point: the apoapsis cannot be lower."). }
            if not high and radius > distance+1 { return list(here[1],"The craft is at "+omp_km(distance-home:radius)+" at that point: the periapsis cannot be higher."). }
            if abs(radius-distance) <= 1 {
                // The burn point itself becomes the apsis.
                local along is omp_forward(o,here[0]).
                local level is vdot(here[1],along).
                local round_speed is sqrt(mu/distance).
                return list(along*(choose min(level,round_speed) if high else max(level,round_speed)),"").
            }
            return list(omp_apsis_velocity(here[0],here[1],o["wx"],radius,mu),"").
        },"The "+key+" already is there.").
    }
    if key = "period" or key = "resonance" {
        return omp_shape_burn(label,o,inputs,{
            parameter here.
            local distance is here[0]:mag.
            if 2*axis <= distance*1.0001 { return list(here[1],"No orbit that short passes the burn point."). }
            return list(here[1]:normalized*sqrt(mu*(2/distance-1/axis)),"").
        },"The orbit already has that period.").
    }
    if key = "eccentricity" {
        local ecc is inputs["eccentricity"].
        if ecc < 0 { return omp_fail("The eccentricity cannot be negative."). }
        return omp_shape_burn(label,o,inputs,{
            parameter here.
            local distance is here[0]:mag.
            local out is here[0]*(1/distance).
            local along is omp_forward(o,here[0]).
            local level is vdot(here[1],along).
            local climb is vdot(here[1],out).
            local round_speed is sqrt(mu/distance).
            local function level_for { parameter ta. return round_speed*sqrt(max(0.000001,1+ecc*cos(ta))). }
            local function climb_for { parameter ta. return round_speed*ecc*sin(ta)/sqrt(max(0.000001,1+ecc*cos(ta))). }
            local miss is { parameter ta. return (level_for(ta)-level)^2+(climb_for(ta)-climb)^2. }.
            local ta is 0.
            if abs(climb) < 0.0001*round_speed {
                if miss(180) < miss(0) { set ta to 180. }
            } else { set ta to omp_minimise(miss,-180,180,18,24). }
            return list(along*level_for(ta)+out*climb_for(ta),"").
        },"The orbit already has that eccentricity.").
    }
    if key = "argument" { return omp_plan_argument(o,inputs,label). }
    if key = "inclination" { return omp_plan_inclination(o,inputs,label). }
    if key = "lan" { return omp_plan_lan(o,inputs,label). }

    // The rest needs a target around the same body.
    local goal_craft is list().
    if inputs:haskey("target") { goal_craft:add(inputs["target"]). }
    else { set goal_craft to omp_find_target(omp_input(inputs,"target_name","")). }
    if goal_craft:length = 0 { return omp_fail("Select a target in map view first."). }
    set goal_craft to goal_craft[0].
    if goal_craft:orbit:body:name <> home:name { return omp_fail(goal_craft:name+" does not orbit "+home:name+"."). }
    local goal_orbit is omp_orbit(goal_craft:orbit).
    if key = "match_planes" {
        local apart is vang(o["wx"],goal_orbit["wx"]).
        if apart < 0.005 { return omp_fail("The craft already orbits in the plane of "+goal_craft:name+"."). }
        local notes is list("The planes are "+round(apart,2)+" deg apart.").
        if apart > 90 { notes:add("WARNING: "+goal_craft:name+" orbits the other way round."). }
        return omp_turn_plane(label,o,goal_orbit["wx"],vcrs(goal_orbit["wx"],o["wx"]):normalized,
            omp_input(inputs,"burn_at","at cheapest node"),notes).
    }
    if key = "match_velocity" { return omp_plan_match_velocity(o,goal_craft,goal_orbit,inputs,label). }
    if key = "fine_tune" { return omp_plan_fine_tune(o,goal_craft,goal_orbit,inputs,label). }
    if key = "intercept" { return omp_plan_fixed_intercept(o,goal_craft,goal_orbit,inputs). }
    return omp_fail("There is no planner for this maneuver.").
}
