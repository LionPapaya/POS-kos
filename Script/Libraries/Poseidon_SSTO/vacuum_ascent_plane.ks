// Orbital-plane targeting for the rocket ascent: any inclination, any ascending node, or the
// plane of a target. The craft flies its azimuth in a closed loop against the plane normal, so
// the launch site, the rotation of the body and the cross-range drift during the climb are all
// handled by one law instead of a fixed launch heading.
//
// Frame. KSP's raw axes are fixed to the body while the craft is landed or in the atmosphere and
// inertial in orbit (measured with set_orbit on Duna, 2026-12-20: the node direction of the same
// orbit differed by the body's rotation between a landed and an orbital scene). Everything here
// is therefore built in a frame of our own, "I": right-handed, centred on the body, z along the
// north pole, x toward longitude 0 at rotation angle 0, so that the longitude in I is the
// longitude plus the body's rotation angle. The craft's position and velocity are rebuilt in I
// from its latitude, longitude, altitude and local (up, north, east) surface velocity, which do
// not depend on the raw frame. KSP's longitude of the ascending node is the angle of the node
// in I with no offset (checked with set_orbit at several inclinations, landed and in orbit,
// before and after a 4,000 s warp).

function vacuum_plane_clamp {
    parameter value, low, high.
    return max(low,min(high,value)).
}

// Position unit vectors and velocity of the ship in frame I.
function vacuum_plane_state {
    local latitude_now is ship:geoposition:lat.
    local longitude_inertial is ship:geoposition:lng+ship:body:rotationangle.
    local up_i is V(cos(latitude_now)*cos(longitude_inertial),cos(latitude_now)*sin(longitude_inertial),sin(latitude_now)).
    local east_i is V(-sin(longitude_inertial),cos(longitude_inertial),0).
    local north_i is V(-sin(latitude_now)*cos(longitude_inertial),-sin(latitude_now)*sin(longitude_inertial),cos(latitude_now)).
    local up_raw is ship:up:vector.
    local north_raw is ship:north:vector.
    local east_raw is vcrs(up_raw,north_raw).
    local surface_velocity is ship:velocity:surface.
    local radius_now is ship:body:radius+ship:altitude.
    local spin_rate is ship:body:angularvel:mag.
    local east_speed is vdot(surface_velocity,east_raw)+spin_rate*radius_now*cos(latitude_now).
    local velocity_i is up_i*vdot(surface_velocity,up_raw)+north_i*vdot(surface_velocity,north_raw)+east_i*east_speed.
    return lex("up",up_i,"north",north_i,"east",east_i,"velocity",velocity_i,"radius",radius_now,
        "latitude",latitude_now,"longitude",longitude_inertial,"up_raw",up_raw,"north_raw",north_raw,"east_raw",east_raw).
}

// Orbit normal of the ship's current orbit in frame I.
function vacuum_plane_ship_normal {
    parameter state.
    return vcrs(state["up"]*state["radius"],state["velocity"]):normalized.
}

// Orbit normal for an inclination (0..180) and a KSP ascending node (deg), in frame I.
function vacuum_plane_from_elements {
    parameter inclination_degrees, node_longitude.
    return V(sin(inclination_degrees)*sin(node_longitude),-sin(inclination_degrees)*cos(node_longitude),cos(inclination_degrees)).
}

// Orbit normal of an orbiting target around the same body, or V(0,0,0).
function vacuum_plane_from_target {
    if not hastarget { return V(0,0,0). }
    if not target:hasobt { return V(0,0,0). }
    if target:body <> ship:body { return V(0,0,0). }
    return vacuum_plane_from_elements(target:orbit:inclination,target:orbit:lan).
}

// Orbit normal of a plane with the given inclination that contains the site (or, when the site
// is farther from the equator than the inclination allows, comes closest to it). northbound
// picks the plane the craft leaves through toward the north.
function vacuum_plane_through_site {
    parameter state, inclination_degrees, northbound.
    if sin(inclination_degrees) < 0.000001 {
        if inclination_degrees > 90 { return V(0,0,-1). }
        return V(0,0,1).
    }
    local site_latitude is state["latitude"].
    local site_longitude is state["longitude"].
    local ratio is vacuum_plane_clamp(-tan(site_latitude)/tan(inclination_degrees),-1,1).
    local relative_node is arcsin(ratio).
    local best is V(0,0,1).
    local best_score is -2.
    // sin(node - longitude) = ratio has two roots: one on the rising side of the orbit, one on
    // the falling side.
    for branch in list(0,1) {
        local node_angle is site_longitude+relative_node.
        if branch = 1 { set node_angle to site_longitude+180-relative_node. }
        local candidate is V(sin(inclination_degrees)*sin(node_angle),-sin(inclination_degrees)*cos(node_angle),cos(inclination_degrees)).
        local tangent is vxcl(state["up"],vcrs(candidate,state["up"])).
        local north_component is 0.
        if tangent:mag > 0.000001 { set north_component to vdot(tangent:normalized,state["north"]). }
        local score is north_component.
        if not northbound { set score to -north_component. }
        if score > best_score { set best_score to score. set best to candidate. }
    }
    return best.
}

// Horizontal unit direction (in frame I) to thrust along so the craft converges on the plane.
// Out-of-plane velocity and out-of-plane position are both turned into a yaw angle, limited to
// max_yaw.
function vacuum_plane_aim {
    parameter state, plane_normal, gain_time, max_yaw, yaw_gain.
    local site_up is state["up"].
    local tangent is vxcl(site_up,vcrs(plane_normal,site_up)).
    if tangent:mag < 0.000001 { return vxcl(site_up,state["velocity"]):normalized. }
    set tangent to tangent:normalized.
    local lateral is vxcl(site_up,plane_normal).
    if lateral:mag < 0.000001 { return tangent. }
    set lateral to lateral:normalized.
    local along is max(150,vdot(state["velocity"],tangent)).
    local cross_speed is vdot(state["velocity"],plane_normal).
    local offset is state["radius"]*vdot(site_up,plane_normal).
    local wanted_cross is -vacuum_plane_clamp(offset/max(1,gain_time),-0.5*along,0.5*along).
    local yaw is -arctan(yaw_gain*(cross_speed-wanted_cross)/along).
    set yaw to vacuum_plane_clamp(yaw,-max_yaw,max_yaw).
    return (tangent*cos(yaw)+lateral*sin(yaw)):normalized.
}

// Compass heading of a horizontal direction given in frame I.
function vacuum_plane_heading {
    parameter state, horizontal_direction.
    local heading_value is arctan2(vdot(horizontal_direction,state["east"]),vdot(horizontal_direction,state["north"])).
    if heading_value < 0 { set heading_value to heading_value+360. }
    return heading_value.
}

// A frame-I direction as a raw-frame vector, for the steering lock.
function vacuum_plane_raw_direction {
    parameter state, direction_i.
    return state["up_raw"]*vdot(direction_i,state["up"])+state["north_raw"]*vdot(direction_i,state["north"])
        +state["east_raw"]*vdot(direction_i,state["east"]).
}

// The burn at the apoapsis that makes the orbit circular and turns it into the plane, as the
// prograde and normal parts of a KSP maneuver. A steep ascent leaves most of the orbital speed
// to this burn, so a few degrees of plane change cost almost nothing here.
function vacuum_plane_apoapsis_burn {
    parameter state, plane_normal, gravity_parameter.
    local result is lex("valid",false,"prograde",0,"normal",0,"plane_change",0).
    local momentum is vcrs(state["up"]*state["radius"],state["velocity"]).
    if momentum:mag < 0.001 { return result. }
    local eccentricity_vector is vcrs(state["velocity"],momentum)*(1/gravity_parameter)-state["up"].
    local eccentricity_now is eccentricity_vector:mag.
    if eccentricity_now < 0.0001 or eccentricity_now >= 1 { return result. }
    local apoapsis_up is eccentricity_vector:normalized*-1.
    local apoapsis_radius is momentum:mag^2/(gravity_parameter*(1-eccentricity_now)).
    local along_before is vcrs(momentum:normalized,apoapsis_up).
    local along_after is vcrs(plane_normal,apoapsis_up).
    if along_after:mag < 0.000001 { return result. }
    set along_after to along_after:normalized.
    local circular_speed is sqrt(gravity_parameter/apoapsis_radius).
    set result["valid"] to true.
    set result["prograde"] to circular_speed*vdot(along_after,along_before)-momentum:mag/apoapsis_radius.
    set result["normal"] to circular_speed*vdot(along_after,momentum:normalized).
    set result["plane_change"] to vang(along_before,along_after).
    return result.
}

// The burn that turns a nearly circular orbit into the plane: where the two planes cross, next
// time the craft comes by, but not sooner than least_wait seconds. The burn at the apoapsis can
// only turn the orbit about the apoapsis itself, so what that point lies off the plane stays: on
// Gilly the climb is over in seconds and flight 874 ended 2.8 degrees off.
function vacuum_plane_trim_burn {
    parameter state, plane_normal, period, least_wait.
    local result is lex("valid",false,"wait",0,"prograde",0,"normal",0,"angle",0,"dv",0).
    local ship_normal is vacuum_plane_ship_normal(state).
    set result["angle"] to vang(ship_normal,plane_normal).
    local crossing is vcrs(ship_normal,plane_normal).
    if crossing:mag < 0.0001 { return result. }
    set crossing to crossing:normalized.
    local ahead is vcrs(ship_normal,state["up"]).
    local least_angle is 360*least_wait/max(1,period).
    local travel is arctan2(vdot(crossing,ahead),vdot(crossing,state["up"])).
    until travel >= least_angle {
        set travel to travel+180.
        set crossing to crossing*-1.
    }
    if travel >= least_angle+180 {
        set travel to travel-180.
        set crossing to crossing*-1.
    }
    local along_before is vcrs(ship_normal,crossing).
    local along_after is vcrs(plane_normal,crossing).
    local level_speed is vxcl(state["up"],state["velocity"]):mag.
    set result["wait"] to period*travel/360.
    set result["prograde"] to level_speed*(vdot(along_before,along_after)-1).
    set result["normal"] to level_speed*vdot(along_after,ship_normal).
    set result["dv"] to sqrt(result["prograde"]^2+result["normal"]^2).
    set result["valid"] to true.
    return result.
}

// How long before the site is in the plane to lift off: the vertical start, plus the time the
// climb needs to turn the cross speed of the spinning surface into the plane.
function vacuum_plane_lead {
    parameter circular_speed, thrust_acceleration.
    return 15+0.35*circular_speed/max(0.1,thrust_acceleration).
}

// Seconds from now until the site, carried round by the body's spin, lies in the plane, less
// lead_time of climb. Slightly late (down to -10 s) still counts.
function vacuum_plane_window {
    parameter state, plane_normal, lead_time.
    local result is lex("wait",0,"spread",0,"valid",false).
    local site_latitude is state["latitude"].
    local site_longitude is state["longitude"].
    // up . h = cos(lat) * sin(i) * sin(node - longitude) + sin(lat) * cos(i) with the plane in
    // frame I; write the normal as (hx, hy, hz).
    local hx is plane_normal:x.
    local hy is plane_normal:y.
    local hz is plane_normal:z.
    local horizontal_part is sqrt(hx^2+hy^2).
    if horizontal_part < 0.000001 or abs(cos(site_latitude)) < 0.000001 { return result. }
    // up(lambda) . h = cos(lat) * (hx cos(l) + hy sin(l)) + sin(lat) hz
    //                = cos(lat) * horizontal_part * cos(l - phase) + sin(lat) hz
    local phase is arctan2(hy,hx).
    local closing is vacuum_plane_clamp(-sin(site_latitude)*hz/(cos(site_latitude)*horizontal_part),-1,1).
    local spread is arccos(closing).
    local spin_rate is ship:body:angularvel:mag*180/constant:pi.
    if spin_rate <= 0 { return result. }
    local best_wait is -1.
    for sign_ in list(1,-1) {
        local longitude_needed is phase+sign_*spread.
        local angle_to_go is mod(longitude_needed-site_longitude+720,360).
        local wait_s is angle_to_go/spin_rate-lead_time.
        until wait_s >= -10 { set wait_s to wait_s+360/spin_rate. }
        if best_wait < 0 or wait_s < best_wait { set best_wait to wait_s. }
    }
    set result["wait"] to max(0,best_wait).
    set result["spread"] to spread.
    set result["valid"] to true.
    return result.
}
