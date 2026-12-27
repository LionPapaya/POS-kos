// Single-stage powered descent guidance for Poseidon's NERV cluster.
// Adapted from Giulio Dondi's kOS-UPFG_PDI, e777fbbc29c2f63be907a5788da39da729f604a1:
// Ships/Script/UPFG_pdi/src/pdi_upfg_library.ks (thrust integrals, range
// correction, linear tangent steering) and pdi_targeting_library.ks.
// https://github.com/giuliodondi/kOS-UPFG_PDI
//
// Pure mathematics: no SHIP reads, controls, waits, file I/O or flight logger.
// Inputs use a body-centred INERTIAL frame, metres, seconds, tonnes and kN.
// Live adapters construct that frame; it does not rotate with kOS SHIP-RAW.
// The single-stage specialization removes staging, GUI and Shuttle globals.
// A numerical powered predictor replaces the small-angle burnout estimate.

function pdi_defaults {
    return lex(
        "minimum_twr",1.10,"planning_throttle",0.85,"minimum_throttle",0.08,
        // Planning is run in kOS before the de-orbit node is offered for
        // review.  Keep its numerical work bounded; the accepted command is
        // subsequently checked again at a higher resolution.
        "minimum_tgo",8,"maximum_tgo",1800,"planning_iterations",36,"post_node_iterations",80,
        "predictor_steps",32,"range_gain",0.25,"velocity_gain",0.7,
        "position_tolerance",15,"velocity_tolerance",0.6,
        "time_tolerance",0.5,"steering_tolerance",2,"convergence_passes",2,
        "guidance_interval",0.5,"live_iterations",3,
        // Quadratic law, tried first: burn times as multiples of distance over speed; the plan may use
        // this share of the thrust and may not push the craft down more steeply than the elevation (degrees).
        // Closer than the hold time (s) the aim point stays that far ahead, which holds the arrival state.
        "quadratic_times",list(1.5,1.6,1.7,1.8,1.9,2,2.1,2.25,2.4,2.6,2.8,3.05,3.3,3.6,4),
        "quadratic_planned_throttle",0.9,
        "quadratic_minimum_elevation",-25,"quadratic_hold",10,"quadratic_steps",40,
        "quadratic_check_interval",2,"quadratic_timeout",90,"quadratic_pointing_limit",30,
        // A finite de-orbit burn is not an impulse.  This tighter terminal
        // residual keeps the measured PDI state inside the live corrector's
        // capture region without reintroducing the old long low-throttle tail.
        "deorbit_completion_dv",0.05,"post_node_position_tolerance",250,
        // A failed live candidate must not cut thrust while the last accepted
        // powered-descent command is still safe to fly.  Re-seed the corrector
        // from navigation instead of blocking the control loop in a full plan.
        "guidance_reseed_interval",2,"guidance_fallback_margin",250,
        "suborbital_replan_interval",2,"suborbital_brake_timeout",120,
        "live_position_tolerance",250,"live_velocity_tolerance",2,
        "live_terrain_samples",16,
        "handover_altitude",500,"handover_altitude_margin",25,"handover_speed",30,"handover_distance",200,
        "handover_horizontal_speed",2,"handover_drift_gravity",1.6,"handover_alignment_error",8,
        // Emergency brake: below the first drift it goes down, below the second
        // it may hand over. The tilt limit holds only on the way down.
        "emergency_descent_drift",100,"emergency_handover_drift",20,"emergency_reserve_share",0.35,
        "emergency_maximum_sink",100,"emergency_maximum_climb",20,"emergency_maximum_tilt",70,
        "emergency_aligned_error",5,
        "handover_vertical_speed",-3,"terrain_margin",100,"hull_margin",25,
        "reserve_delta_v",180,"deorbit_depth",2500,"node_lead_time",600,
        "node_time_iterations",10,"ignition_candidates",5,"plane_tolerance",0.5,
        // A node is an impulsive approximation.  Stop the finite correction
        // before its low-throttle tail moves the vehicle far from that state;
        // UPFG corrects the remaining residual from the measured state.
        "node_completion_dv",0.3,"node_terminal_time",2,
        "maximum_plane_burn_fraction",0.08,"maximum_node_burn_fraction",0.08,
        "maximum_translation_speed",25,"maximum_lateral_acceleration",2,
        "maximum_terminal_tilt",25,"maximum_terminal_descent_speed",3,"terminal_descent_rate",0.05,"fastest_terminal_descent_speed",15,"terminal_velocity_gain",0.7,
        "terminal_turn_rate",1.5,"terminal_response_share",0.6,
        // The nose follows about 1.5 s late. Quicker than this the craft rocks by 15 degrees (flight 838).
        "fastest_terminal_response",0.12,
        "terminal_alignment_full_thrust",5,"terminal_alignment_thrust_cutoff",90,
        // Once lateral precision is no longer worth a prolonged hover, fly a
        // controlled final descent.  The separate ground-commit threshold
        // below still determines when engines are cut for pitch-over.
        "final_descent_clearance",15,"contact_drift",3,"drift_clearance",20,"idle_throttle",0.005,"contact_clearance",0.3,"resting_time",10,"ground_commit_clearance",2,"ground_commit_descent_speed",2,
        "ground_commit_max_vertical_speed",2.8,"ground_commit_min_vertical_speed",0.5,
        "ground_commit_max_horizontal_speed",3.5,"ground_commit_max_distance",200,
        "ground_commit_max_angular_rate",4,
        "capture_distance",5,"capture_speed",0.4,"capture_height",30,
        "flip_clearance",0.4,"flip_vertical_speed",0.3,"flip_horizontal_speed",0.3,
        "flip_upright_error",4,"flip_stable_time",1,"flip_pitch_rate",10,
        "gear_pitch",5,"landed_pitch_tolerance",5,"landed_dwell",2,
        // Short tail-sit pad, not a runway. landing_admit_site already rejects
        // a powered gear site steeper than 6 degrees. That survey allows 12 m
        // of roughness on a long wheeled strip; this pad is only the pitch-over
        // (craft length is about 25 m, sampled out to 50 m, with the survey's
        // 30 m cross-offset). Roughness above 8 m is not a gear site: 8 m is
        // the craft height and the relief contingency_config already refuses
        // as maximum_relief. A pad with no terrain sample is rejected.
        "pad_length",50,"pad_half_width",30,"pad_max_slope",6,"pad_max_roughness",8
    ).
}

// Pure pad verdict. Readings are lexicon records of along (metres from the
// near end), height, and centerline. Slope is the absolute centerline grade.
// Roughness is the largest deviation from the straight line between the
// centerline ends. Empty or incomplete samples reject the site.
function pdi_pad_verdict {
    parameter length_m, readings, wet, max_slope, max_roughness.
    local count is readings:length.
    local result is lex("valid",false,"reason","vacuum_pad_no_sample","slope",0,"roughness",0,"wet",wet,"samples",count).
    if count = 0 or length_m <= 0 { return result. }
    local have_start is false.
    local have_end is false.
    local start_h is 0.
    local end_h is 0.
    local worst is 0.
    for reading in readings {
        if reading["centerline"] and reading["along"] <= 0.05 {
            set start_h to reading["height"].
            set have_start to true.
        }
        if reading["centerline"] and reading["along"] > 0.05 and abs(reading["along"]-length_m) <= 0.05 {
            set end_h to reading["height"].
            set have_end to true.
        }
    }
    if not have_start or not have_end { return result. }
    local slope is arctan(abs(end_h-start_h)/length_m).
    local expected is 0.
    for sample in readings {
        set expected to start_h+(end_h-start_h)*(sample["along"]/length_m).
        set worst to max(worst,abs(sample["height"]-expected)).
    }
    set result["slope"] to slope.
    set result["roughness"] to worst.
    set result["samples"] to count.
    if wet {
        set result["reason"] to "vacuum_pad_water".
        return result.
    }
    if slope > max_slope {
        set result["reason"] to "vacuum_pad_slope".
        return result.
    }
    if worst > max_roughness {
        set result["reason"] to "vacuum_pad_roughness".
        return result.
    }
    set result["valid"] to true.
    set result["reason"] to "vacuum_pad_clear".
    return result.
}

function pdi_clamp {
    parameter value, lower, upper.
    return max(lower,min(value,upper)).
}

function pdi_limit {
    parameter vec, limit.
    if vec:mag <= limit { return vec. }
    return vec:normalized * max(0,limit).
}

function pdi_cross {
    parameter a, b.
    return V(a:y*b:z-a:z*b:y,a:z*b:x-a:x*b:z,a:x*b:y-a:y*b:x).
}

function pdi_rotate {
    parameter vec, axis, angle.
    return vec*cos(angle) + pdi_cross(axis,vec)*sin(angle) + axis*vdot(axis,vec)*(1-cos(angle)).
}

function pdi_gravity {
    parameter radius, mu.
    return -mu*radius / max(1,radius:mag^3).
}

function pdi_target_at {
    parameter pdi_target, ut.
    local angle is (ut-pdi_target["ut"])*pdi_target["omega"]*constant:radtodeg.
    local trajectory_position is pdi_rotate(pdi_target["r"],V(0,0,1),angle).
    local vel is pdi_cross(V(0,0,pdi_target["omega"]),trajectory_position) + trajectory_position:normalized*pdi_target["vs"].
    return lex("r",trajectory_position,"v",vel).
}

// Seconds from this state to the next periapsis of its orbit; -1 on an escape path.
function pdi_time_to_periapsis {
    parameter position_now, velocity_now, mu.
    local axis is 1/(2/position_now:mag-velocity_now:sqrmagnitude/mu).
    if axis <= 0 { return -1. }
    local out_part is vdot(position_now,velocity_now)/sqrt(mu*axis).
    local near_part is 1-position_now:mag/axis.
    local eccentricity is sqrt(out_part^2+near_part^2).
    local eccentric_angle is arctan2(out_part,near_part).
    local mean_angle is eccentric_angle*constant:degtorad-eccentricity*sin(eccentric_angle).
    if mean_angle > 0 { set mean_angle to mean_angle-2*constant:pi. }
    return -mean_angle*sqrt(axis^3/mu).
}

// Seconds until this orbit comes down through the radius; the periapsis time if it stays above, -1 on an escape path.
function pdi_time_to_radius {
    parameter position_now, velocity_now, radius, mu.
    local fall_time is pdi_time_to_periapsis(position_now,velocity_now,mu).
    if fall_time < 0 { return -1. }
    local axis is 1/(2/position_now:mag-velocity_now:sqrmagnitude/mu).
    local eccentricity is sqrt((vdot(position_now,velocity_now)^2)/(mu*axis)+(1-position_now:mag/axis)^2).
    if eccentricity < 0.000001 or radius <= axis*(1-eccentricity) { return fall_time. }
    local angle is arccos(pdi_clamp((1-radius/axis)/eccentricity,-1,1)).
    return fall_time-(angle*constant:degtorad-eccentricity*sin(angle))*sqrt(axis^3/mu).
}

function pdi_coast {
    parameter trajectory_position, vel, duration, mu, steps is 32.
    // RK4 two-body propagation. Used only on bounded same-SOI coast arcs.
    local dt is duration/max(1,steps).
    local i is 0.
    until i >= steps {
        local a1 is pdi_gravity(trajectory_position,mu).
        local v2 is vel+a1*dt/2.
        local a2 is pdi_gravity(trajectory_position+vel*dt/2,mu).
        local v3 is vel+a2*dt/2.
        local a3 is pdi_gravity(trajectory_position+v2*dt/2,mu).
        local v4 is vel+a3*dt.
        local a4 is pdi_gravity(trajectory_position+v3*dt,mu).
        set trajectory_position to trajectory_position+(vel+2*v2+2*v3+v4)*dt/6.
        set vel to vel+(a1+2*a2+2*a3+a4)*dt/6.
        set i to i+1.
    }
    return lex("r",trajectory_position,"v",vel).
}

function pdi_predict_powered {
    parameter state, vehicle, duration, throttle_set, lambda, lambda_dot, jol, steps.
    local trajectory_position is state["r"].
    local vel is state["v"].
    local pdi_mass is state["mass"].
    local force is vehicle["thrust"]*throttle_set.
    local flow is force/vehicle["ve"].
    local result is lex("valid",false,"reason","fuel_reserve","path",list()).
    if duration <= 0 or pdi_mass-flow*duration < vehicle["reserve_mass"] { return result. }
    local dt is duration/steps.
    local rgrav is V(0,0,0).
    local vgrav is V(0,0,0).
    local rthrust is V(0,0,0).
    local vthrust is V(0,0,0).
    local min_radius is trajectory_position:mag.
    result["path"]:add(lex("t",0,"r",trajectory_position,"v",vel)).
    local i is 0.
    until i >= steps {
        local mid_time is (i+0.5)*dt.
        local thrust_direction is lambda+lambda_dot*(mid_time-jol).
        if thrust_direction:mag < 0.000001 {
            set result["reason"] to "zero_thrust_vector".
            return result.
        }
        local accel is thrust_direction:normalized*force/(pdi_mass-flow*mid_time).
        local grav is pdi_gravity(trajectory_position,vehicle["mu"]).
        local mid_r is trajectory_position+vel*dt/2+(grav+accel)*dt^2/8.
        set grav to pdi_gravity(mid_r,vehicle["mu"]).
        set trajectory_position to trajectory_position+vel*dt+(grav+accel)*dt^2/2.
        set vel to vel+(grav+accel)*dt.
        set rgrav to rgrav+vgrav*dt+grav*dt^2/2.
        set vgrav to vgrav+grav*dt.
        set rthrust to rthrust+vthrust*dt+accel*dt^2/2.
        set vthrust to vthrust+accel*dt.
        set min_radius to min(min_radius,min(trajectory_position:mag,mid_r:mag)).
        result["path"]:add(lex("t",(i+1)*dt,"r",trajectory_position,"v",vel)).
        set i to i+1.
    }
    set result["valid"] to true.
    set result["reason"] to "predicted".
    result:add("r",trajectory_position).
    result:add("v",vel).
    result:add("rgrav",rgrav).
    result:add("vgrav",vgrav).
    result:add("rthrust",rthrust).
    result:add("vthrust",vthrust).
    result:add("min_radius",min_radius).
    result:add("mass",pdi_mass-flow*duration).
    return result.
}

function pdi_seed {
    parameter state, pdi_target, vehicle, pdi_config.
    local throttle_set is pdi_config["planning_throttle"].
    local duration is max(pdi_config["minimum_tgo"],state["v"]:mag/(vehicle["thrust"]/state["mass"]*throttle_set)).
    set duration to min(duration,pdi_config["maximum_tgo"]).
    local arrival is pdi_target_at(pdi_target,state["ut"]+duration).
    local grav is pdi_gravity(state["r"],vehicle["mu"]).
    return lex(
        "valid",true,"converged",false,"reason","initializing","iterations",0,"stable",0,
        "ut",state["ut"],"last_v",state["v"],"tgo",duration,
        "vgo",arrival["v"]-state["v"]-grav*duration,
        "rgrav",grav*duration^2/2,"rbias",V(0,0,0),
        // Callers read command_throttle next to valid/converged. kOS does
        // short-circuit AND/OR, but seed the key anyway so it exists even when
        // a first-iteration pdi_fail never adds it.
        "throttle",throttle_set,"command_throttle",throttle_set,"steering",-state["v"]:normalized,
        "lambda",V(1,0,0),"lambda_dot",V(0,0,0),"jol",0,
        "position_error",1e9,"velocity_error",1e9,"prediction",lex("valid",false)
    ).
}

function pdi_rebase {
    parameter internal, state.
    // State vectors already share an inertial basis, even across kOS's
    // rotating-frame threshold. Remove delivered delta-v once per live update.
    set internal["vgo"] to internal["vgo"]-(state["v"]-internal["last_v"]).
    set internal["last_v"] to state["v"].
    local elapsed is max(0,state["ut"]-internal["ut"]).
    set internal["ut"] to state["ut"].
    if internal["tgo"] > elapsed+1 {
        set internal["rgrav"] to internal["rgrav"]*((internal["tgo"]-elapsed)/internal["tgo"])^2.
        set internal["tgo"] to internal["tgo"]-elapsed.
    }
    set internal["stable"] to 0.
    set internal["converged"] to false.
}

function pdi_fail {
    parameter internal, reason.
    set internal["valid"] to false.
    set internal["converged"] to false.
    set internal["reason"] to reason.
    return internal.
}

function pdi_iterate {
    parameter state, pdi_target, vehicle, internal, pdi_config.
    if not internal["valid"] { return internal. }
    set internal["iterations"] to internal["iterations"]+1.
    local throttle_set is internal["throttle"].
    if vehicle["thrust"] <= 0 or vehicle["ve"] <= 0 or throttle_set <= 0 {
        return pdi_fail(internal,"no_thrust").
    }
    local ve is vehicle["ve"].
    local tu is state["mass"]*ve/(vehicle["thrust"]*throttle_set).
    local impulse is internal["vgo"]:mag.
    local old_tgo is internal["tgo"].
    local duration is tu*(1-constant:e^(-impulse/ve)).
    if duration < pdi_config["minimum_tgo"] or duration > pdi_config["maximum_tgo"] or impulse < 0.01 {
        return pdi_fail(internal,"tgo_out_of_bounds").
    }
    // Single constant-thrust stage, with exact mass-depletion integrals.
    local jint is tu*impulse-ve*duration.
    local sint is duration*impulse-jint.
    local qint is sint*tu-ve*duration^2/2.
    local jol is jint/impulse.
    local qprime is qint-sint*jol.
    if abs(qprime) < 0.0001 { return pdi_fail(internal,"singular_thrust_integrals"). }
    local lambda is internal["vgo"]:normalized.
    local arrival is pdi_target_at(pdi_target,state["ut"]+duration).
    local ix is arrival["r"]:normalized.
    local plane is pdi_cross(arrival["r"],state["r"]).
    // Near-vertical terminal flight belongs to the position controller.
    if plane:mag < state["r"]:mag*arrival["r"]:mag*0.000001 {
        return pdi_fail(internal,"terminal_geometry").
    }
    local iy is plane:normalized.
    local iz is pdi_cross(ix,iy).
    local longitudinal is vdot(lambda,iz).
    if abs(longitudinal) < 0.015 { return pdi_fail(internal,"singular_range_geometry"). }
    local rgrav is internal["rgrav"]*(duration/max(1,old_tgo))^2.
    local rgo is arrival["r"]-(state["r"]+state["v"]*duration+rgrav)+internal["rbias"].
    local rgoxy is ix*vdot(ix,rgo)+iy*vdot(iy,rgo).
    set rgo to rgoxy+iz*(sint-vdot(lambda,rgoxy))/longitudinal.
    local lambda_dot is (rgo-sint*lambda)/qprime.
    local pdi_steering is lambda-lambda_dot*jol.
    if pdi_steering:mag < 0.000001 { return pdi_fail(internal,"zero_steering"). }
    set pdi_steering to pdi_steering:normalized.
    local prediction is pdi_predict_powered(state,vehicle,duration,throttle_set,lambda,lambda_dot,jol,pdi_config["predictor_steps"]).
    if not prediction["valid"] { return pdi_fail(internal,prediction["reason"]). }
    local position_error is (arrival["r"]-prediction["r"]):mag.
    local velocity_error is (arrival["v"]-prediction["v"]):mag.
    if position_error > vehicle["radius"]*2 or velocity_error > max(500,state["v"]:mag*2) {
        return pdi_fail(internal,"diverged").
    }
    local range_error is vdot(iz,arrival["r"]-prediction["r"]).
    local range_vgo is vdot(iz,internal["vgo"]).
    if abs(range_vgo) < 0.1 { return pdi_fail(internal,"singular_range_rate"). }
    local delta_tgo is -2*range_error/range_vgo.
    local gain is pdi_clamp(duration/max(1,duration+delta_tgo),0.5,1.5).
    // Upstream's /100 and angle multiplier are deliberately removed: throttle
    // is a fraction, and the numerical predictor already accounts for turns.
    local next_throttle is pdi_clamp(throttle_set*(1+pdi_config["range_gain"]*(gain-1)),pdi_config["minimum_throttle"],1).
    local stable is position_error <= pdi_config["position_tolerance"] and velocity_error <= pdi_config["velocity_tolerance"] and
        abs(duration-old_tgo) <= pdi_config["time_tolerance"] and vang(pdi_steering,internal["steering"]) <= pdi_config["steering_tolerance"].
    if stable { set internal["stable"] to internal["stable"]+1. }
    else { set internal["stable"] to 0. }
    set internal["converged"] to internal["stable"] >= pdi_config["convergence_passes"].
    set internal["reason"] to "iterating".
    if internal["converged"] { set internal["reason"] to "converged". }
    set internal["rgrav"] to prediction["rgrav"].
    set internal["rbias"] to rgo-prediction["rthrust"].
    set internal["vgo"] to internal["vgo"]+pdi_config["velocity_gain"]*(arrival["v"]-prediction["v"]).
    set internal["tgo"] to duration.
    set internal["throttle"] to next_throttle.
    // Command uses the throttle that was actually validated by the predictor.
    set internal["steering"] to pdi_steering.
    set internal["lambda"] to lambda.
    set internal["lambda_dot"] to lambda_dot.
    set internal["jol"] to jol.
    set internal["position_error"] to position_error.
    set internal["velocity_error"] to velocity_error.
    set internal["prediction"] to prediction.
    if not internal:haskey("command_throttle") { internal:add("command_throttle",throttle_set). }
    else { set internal["command_throttle"] to throttle_set. }
    return internal.
}

function pdi_solve {
    parameter state, pdi_target, vehicle, pdi_config.
    local internal is pdi_seed(state,pdi_target,vehicle,pdi_config).
    until internal["converged"] or not internal["valid"] or internal["iterations"] >= pdi_config["planning_iterations"] {
        pdi_iterate(state,pdi_target,vehicle,internal,pdi_config).
    }
    if not internal["converged"] and internal["valid"] { set internal["reason"] to "iteration_limit". }
    return internal.
}

// Quadratic descent: the total acceleration changes linearly with time so that position and velocity are
// both right at the arrival. There is an answer from any state, and any later state just gives a new one.
// UPFG has one constant throttle for the whole burn; from 17 km over Minmus it found a solution only from a
// few of the ignition times and none after the deorbit burn (flights 692, 695, 704).
function pdi_quadratic_acceleration {
    parameter state, pdi_target, tgo, mu.
    local arrival is pdi_target_at(pdi_target,state["ut"]+tgo).
    return (arrival["r"]-state["r"]-state["v"]*tgo)*6/tgo^2-(arrival["v"]-state["v"])*2/tgo-pdi_gravity(state["r"],mu).
}

// Flies the law to its end with the thrust there is. Peak throttle above 1 means it cannot be flown.
// It leaves the hold time out: with steps shorter than that, the hold showed up as a thrust peak of 0.2 that
// is not there, and moved the arrival on Ike four times (flight 838).
function pdi_quadratic_flight {
    parameter state, pdi_target, vehicle, tgo, pdi_config.
    local steps is pdi_config["quadratic_steps"].
    local dt is tgo/steps.
    local now is lex("r",state["r"],"v",state["v"],"mass",state["mass"],"ut",state["ut"]).
    local result is lex("valid",false,"reason","fuel_reserve","path",list(lex("t",0,"r",now["r"],"v",now["v"])),
        "peak",0,"elevation",90,"lowest",state["r"]:mag).
    local i is 0.
    until i >= steps {
        local wanted is pdi_quadratic_acceleration(now,pdi_target,tgo-i*dt,vehicle["mu"]).
        local throttle_set is wanted:mag*now["mass"]/vehicle["thrust"].
        set result["peak"] to max(result["peak"],throttle_set).
        if throttle_set > 0.03 {
            set result["elevation"] to min(result["elevation"],90-vang(wanted,now["r"])).
        }
        set throttle_set to min(1,throttle_set).
        local thrust_accel is V(0,0,0).
        if wanted:mag > 0.000001 { set thrust_accel to wanted:normalized*vehicle["thrust"]*throttle_set/now["mass"]. }
        local mid_r is now["r"]+now["v"]*dt/2.
        local accel is thrust_accel+pdi_gravity(mid_r,vehicle["mu"]).
        set now["r"] to now["r"]+now["v"]*dt+accel*dt^2/2.
        set now["v"] to now["v"]+accel*dt.
        set now["mass"] to now["mass"]-vehicle["thrust"]*throttle_set/vehicle["ve"]*dt.
        set now["ut"] to now["ut"]+dt.
        set result["lowest"] to min(result["lowest"],now["r"]:mag).
        result["path"]:add(lex("t",(i+1)*dt,"r",now["r"],"v",now["v"])).
        set i to i+1.
    }
    if now["mass"] < vehicle["reserve_mass"] { return result. }
    local arrival is pdi_target_at(pdi_target,now["ut"]).
    set result["valid"] to true.
    set result["reason"] to "predicted".
    result:add("r",now["r"]).
    result:add("v",now["v"]).
    result:add("mass",now["mass"]).
    result:add("position_error",(now["r"]-arrival["r"]):mag).
    result:add("velocity_error",(now["v"]-arrival["v"]):mag).
    return result.
}

// Shortest burn time that the engines can fly without going below the arrival height: a longer one costs more
// fuel. Steps of a third of the time cost 250 m/s too much on the Mun (flight 840). The result has the fields of pdi_solve and "law".
function pdi_quadratic_solve {
    parameter state, pdi_target, vehicle, pdi_config.
    local best is pdi_seed(state,pdi_target,vehicle,pdi_config).
    best:add("law","quadratic").
    set best["valid"] to false.
    set best["reason"] to "quadratic_infeasible".
    if vehicle["thrust"] <= 0 { return best. }
    if state["v"]:mag < 1 { return best. }
    local straight_time is (pdi_target_at(pdi_target,state["ut"])["r"]-state["r"]):mag/state["v"]:mag.
    local lowest_allowed is pdi_target["r"]:mag-100.
    for factor in pdi_config["quadratic_times"] { if not best["valid"] {
        local tgo is pdi_clamp(straight_time*factor,pdi_config["quadratic_hold"]*2,pdi_config["maximum_tgo"]).
        set best["iterations"] to best["iterations"]+1.
        local flight is pdi_quadratic_flight(state,pdi_target,vehicle,tgo,pdi_config).
        if flight["valid"] and flight["peak"] <= pdi_config["quadratic_planned_throttle"] and
            flight["elevation"] >= pdi_config["quadratic_minimum_elevation"] and
            flight["position_error"] < 100 and flight["velocity_error"] < 10 and flight["lowest"] >= lowest_allowed {
            local wanted is pdi_quadratic_acceleration(state,pdi_target,tgo,vehicle["mu"]).
            set best["valid"] to true.
            set best["converged"] to true.
            set best["reason"] to "converged".
            set best["tgo"] to tgo.
            set best["steering"] to wanted:normalized.
            set best["lambda"] to wanted:normalized.
            set best["throttle"] to wanted:mag*state["mass"]/vehicle["thrust"].
            set best["command_throttle"] to flight["peak"].
            set best["position_error"] to flight["position_error"].
            set best["velocity_error"] to flight["velocity_error"].
            set best["prediction"] to flight.
        }
    } }
    return best.
}

// Quadratic law first, UPFG where the thrust is too small for it.
function pdi_descent_solve {
    parameter state, pdi_target, vehicle, pdi_config.
    local solution is pdi_quadratic_solve(state,pdi_target,vehicle,pdi_config).
    if solution["valid"] { return solution. }
    return pdi_solve(state,pdi_target,vehicle,pdi_config).
}

function pdi_command_predict {
    parameter state, vehicle, command, steps.
    // Validate the remaining segment of an already accepted guidance command.
    // The reference time is retained so the tangent steering schedule remains
    // continuous as propellant is consumed and the body rotates beneath it.
    local elapsed is max(0,state["ut"]-command["ut"]).
    local duration is command["tgo"]-elapsed.
    if duration <= 0 { return lex("valid",false,"reason","command_expired"). }
    return pdi_predict_powered(state,vehicle,duration,command["throttle"],
        command["lambda"],command["lambda_dot"],command["jol"]-elapsed,steps).
}

function pdi_vertical_priority {
    parameter pdi_up, requested, available, tilt_limit.
    // Preserve vertical force before assigning any of the remaining thrust to
    // translation. A final scalar throttle clamp alone cannot do this.
    local vertical is pdi_clamp(vdot(requested,pdi_up),0,available).
    local lateral is requested-pdi_up*vdot(requested,pdi_up).
    local budget is sqrt(max(0,available^2-vertical^2)).
    set budget to min(budget,vertical*tan(tilt_limit)).
    return pdi_up*vertical+pdi_limit(lateral,budget).
}
