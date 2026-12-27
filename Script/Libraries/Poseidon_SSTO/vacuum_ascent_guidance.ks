// Pure, body-agnostic mathematics for the live vacuum ascent executive.
// Keep this file free of vessel reads, GUI calls, and flight logging so its
// functions execute unchanged in the offline kOS runtime tests.

function vacuum_ascent_clamp {
    parameter unclamped_value, minimum_value, maximum_value.
    return max(minimum_value,min(unclamped_value,maximum_value)).
}

// Numeric compatibility wrapper over the shared navigation guidance.
function vacuum_ascent_launch_heading {
    parameter requested_inclination, launch_site_latitude, northbound is true.
    return ascent_inclination_guidance(requested_inclination,launch_site_latitude,northbound)["heading"].
}

// Blend from a protected climb to the horizontal acceleration pitch.  A low
// vertical-speed measurement always wins over the nominal pitch schedule.
function vacuum_ascent_pitch_target {
    parameter surface_clearance, climb_vertical_speed, climb_horizontal_speed, predicted_apoapsis, desired_apoapsis, ascent_config.
    if surface_clearance < ascent_config["pitch_start_clearance"] { return 90. }
    local speed_progress is vacuum_ascent_clamp(climb_horizontal_speed/max(1,ascent_config["prograde_blend_speed"]),0,1).
    local apoapsis_progress is vacuum_ascent_clamp(predicted_apoapsis/max(1,desired_apoapsis),0,1).
    // Either enough orbital-speed build or a near-target apoapsis justifies
    // the shallow end of the schedule.  Do not cap either contribution below
    // one: that would strand the vehicle at a needlessly steep pitch.
    local progress is max(speed_progress,apoapsis_progress).
    local commanded_pitch is ascent_config["initial_pitch"]-(ascent_config["initial_pitch"]-ascent_config["terminal_pitch"])*progress.
    if climb_vertical_speed < ascent_config["minimum_vertical_speed"] {
        set commanded_pitch to max(commanded_pitch,ascent_config["vertical_recovery_pitch"]).
    }
    return vacuum_ascent_clamp(commanded_pitch,ascent_config["terminal_pitch"],90).
}

// A landed craft need only be nose-up enough for the brief RAPIER kick to
// unload its tail/rear wheel. Vertical alignment is still commanded after
// this gate, but it is not required before liftoff.
function vacuum_ascent_liftoff_pitch_ready {
    parameter measured_nose_up_pitch, required_liftoff_pitch.
    return measured_nose_up_pitch >= max(0,required_liftoff_pitch).
}

// What lifts a craft whose nose is still low: "nerv", "rapiers" or "" (stay down).
function vacuum_ascent_shallow_thrust {
    parameter nerv_vertical_twr, both_vertical_twr, oxidizer_left, ascent_config.
    if nerv_vertical_twr >= ascent_config["shallow_liftoff_twr"] { return "nerv". }
    if both_vertical_twr >= ascent_config["shallow_rapier_twr"] and
       oxidizer_left >= ascent_config["shallow_rapier_oxidizer"] { return "rapiers". }
    return "".
}

// Reason to turn those RAPIERs off after the liftoff, or "". On NERVs alone the craft first loses climb speed, until
// the nose is up at the pitch where they hold the weight; the climb must last that long at the present turn rate.
function vacuum_ascent_shallow_release {
    parameter nerv_twr, nose_up_pitch, turn_rate, vertical_speed, gravity, oxidizer_left, ascent_config.
    if oxidizer_left < 1 { return "oxidizer_gone". }
    if turn_rate >= ascent_config["shallow_release_turn_rate"] { return "turning_fast". }
    local balance_pitch is arcsin(min(1,ascent_config["shallow_release_twr"]/max(0.001,nerv_twr))).
    local turn_time is max(0,balance_pitch-nose_up_pitch)/max(ascent_config["shallow_turn_rate"],turn_rate).
    local mean_share is vacuum_ascent_vertical_twr(nerv_twr,(nose_up_pitch+balance_pitch)/2).
    local speed_loss is gravity*turn_time*max(0,1-mean_share).
    if vertical_speed >= ascent_config["shallow_release_climb"]+speed_loss { return "climb_lasts". }
    return "".
}

// NERV thrust against the weight, counting only its upward share at this pitch.
function vacuum_ascent_vertical_twr {
    parameter nerv_twr, nose_up_pitch.
    return nerv_twr*sin(max(0,min(90,nose_up_pitch))).
}

function vacuum_ascent_circular_speed {
    parameter orbit_radius, body_gravitational_parameter.
    if orbit_radius <= 0 or body_gravitational_parameter <= 0 { return 0. }
    return sqrt(body_gravitational_parameter/orbit_radius).
}

// Metres of periapsis moved by 1 m/s of prograde burn at the apoapsis of a
// near-circular orbit: about 4r/v. Roughly 1.5 km on the Mun, 2 km on Minmus.
function vacuum_ascent_periapsis_per_dv {
    parameter orbit_radius, body_gravitational_parameter.
    local circular is vacuum_ascent_circular_speed(orbit_radius,body_gravitational_parameter).
    if circular <= 0 { return 0. }
    return 4*orbit_radius/circular.
}

function vacuum_ascent_cutoff_throttle {
    // Full thrust moves the apoapsis over Gilly by 13 km per second, so the cut came 500 m late
    // (flight 874). Throttle back when less than a second is left. On the larger moons that is the
    // last moment only. At 5 % the engines still added 160 m after the cut (flight 880).
    parameter apoapsis_left, semimajor_axis, orbital_speed, gravity_parameter, full_acceleration.
    local apoapsis_rate is 4*semimajor_axis^2*orbital_speed*full_acceleration/max(1,gravity_parameter).
    return max(0.01,min(1,apoapsis_left/max(1,apoapsis_rate))).
}

// Remaining node delta-v at which the circularization may stop: what is left
// moves the periapsis by at most half of the orbit tolerance.
function vacuum_ascent_node_completion_dv {
    parameter orbit_radius, body_gravitational_parameter, orbit_tolerance, largest_dv.
    local sensitivity is vacuum_ascent_periapsis_per_dv(orbit_radius,body_gravitational_parameter).
    if sensitivity <= 0 { return largest_dv. }
    return max(0.02,min(largest_dv,orbit_tolerance/(2*sensitivity))).
}

// Thin atmosphere: keep the commanded pitch within maximum_aoa of the surface
// flight-path pitch once the craft is moving, so drag and aerodynamic moments
// stay small. Below aoa_limit_airspeed the flight path is not meaningful.
function vacuum_ascent_atmosphere_pitch {
    parameter scheduled_pitch, flight_path_pitch, air_speed_mps, inside_atmosphere, thin_config.
    if not inside_atmosphere or air_speed_mps < thin_config["aoa_limit_airspeed"] { return scheduled_pitch. }
    return vacuum_ascent_clamp(scheduled_pitch,flight_path_pitch-thin_config["maximum_aoa"],flight_path_pitch+thin_config["maximum_aoa"]).
}

// Closed-cycle RAPIERs stay on after liftoff until one release condition.
// Returns "" while they should keep burning.
function vacuum_ascent_rapier_release_reason {
    parameter oxidizer_units, nerv_twr, predicted_apoapsis, desired_apoapsis, thin_config.
    if oxidizer_units < thin_config["rapier_release_oxidizer"] { return "oxidizer_exhausted". }
    if predicted_apoapsis >= desired_apoapsis { return "apoapsis_reached". }
    if nerv_twr >= thin_config["rapier_release_nerv_twr"] { return "nerv_twr_sufficient". }
    return "".
}

// Insertion around the apoapsis: burn time to reach circular speed there.
function vacuum_ascent_insertion_burn_time {
    parameter apoapsis_radius, semimajor_axis, body_gravitational_parameter, thrust_kn, vessel_mass_t.
    if apoapsis_radius <= 0 or semimajor_axis <= 0 or thrust_kn <= 0 or vessel_mass_t <= 0 { return 0. }
    local speed_at_apoapsis is sqrt(max(0,body_gravitational_parameter*(2/apoapsis_radius-1/semimajor_axis))).
    local needed is max(0,vacuum_ascent_circular_speed(apoapsis_radius,body_gravitational_parameter)-speed_at_apoapsis).
    return needed*vessel_mass_t/thrust_kn.
}

// Pitch above the horizon during the insertion burn. Hold the altitude near
// the target: the pitch that cancels gravity less centrifugal relief, plus a
// vertical-speed correction. Horizontal speed then builds until the periapsis
// rises, and the apoapsis cannot run away even after the apoapsis has passed.
function vacuum_ascent_insertion_pitch {
    parameter current_altitude, desired_altitude, vertical_speed, net_down_accel, thrust_accel, thin_config.
    local hold_pitch is 90.
    if thrust_accel > 0 { set hold_pitch to arcsin(vacuum_ascent_clamp(net_down_accel/thrust_accel,-1,1)). }
    local vertical_speed_goal is vacuum_ascent_clamp((desired_altitude-current_altitude)/thin_config["insertion_vs_time"],
        -thin_config["insertion_max_vs"],thin_config["insertion_max_vs"]).
    return vacuum_ascent_clamp(hold_pitch+thin_config["insertion_vs_gain"]*(vertical_speed_goal-vertical_speed),
        thin_config["insertion_min_pitch"],thin_config["insertion_max_pitch"]).
}

// Insertion burn on/off in thin air. The burn starts at the apoapsis lead (or
// at once when the apoapsis has decayed) and then stays on, as before, with
// one exception: below the minimum orbit altitude, climbing, with the apoapsis
// already at the target, it coasts. Burning there only holds a low altitude,
// where the periapsis cannot rise above the craft, and the speed then runs
// on past circular toward escape. A coast up to the apoapsis costs nothing.
function vacuum_ascent_insertion_should_burn {
    parameter burning_now, current_altitude, vertical_speed, predicted_apoapsis, apoapsis_eta, burn_time,
        target_altitude, minimum_orbit_altitude, thin_config.
    if predicted_apoapsis < target_altitude-thin_config["insertion_rebuild_margin"] { return true. }
    if current_altitude < minimum_orbit_altitude and vertical_speed > 0 { return false. }
    if burning_now { return true. }
    return apoapsis_eta <= burn_time/2+thin_config["insertion_minimum_lead"].
}

// Engine-out detection: available thrust of an engine family has dropped
// below (1 - loss_fraction) of the most it gave since liftoff.
function vacuum_ascent_thrust_dropped {
    parameter thrust_now, thrust_reference, loss_fraction.
    if thrust_reference <= 0 { return false. }
    return thrust_now < thrust_reference*(1-loss_fraction).
}

// Osculating periapsis and apoapsis radii of a planar state. The apoapsis is
// -1 when the orbit is not bound.
function vacuum_ascent_state_apsides {
    parameter orbit_radius, radial_speed, horizontal_speed, body_gravitational_parameter.
    local angular_momentum is orbit_radius*horizontal_speed.
    local specific_energy is (radial_speed^2+horizontal_speed^2)/2-body_gravitational_parameter/orbit_radius.
    local eccentricity is sqrt(max(0,1+2*specific_energy*angular_momentum^2/body_gravitational_parameter^2)).
    local periapsis_radius is angular_momentum^2/(body_gravitational_parameter*(1+eccentricity)).
    local apoapsis_radius is -1.
    if specific_energy < 0 and eccentricity < 1 { set apoapsis_radius to periapsis_radius*(1+eccentricity)/(1-eccentricity). }
    return lex("periapsis",periapsis_radius,"apoapsis",apoapsis_radius,"energy",specific_energy,"eccentricity",eccentricity).
}

// Seconds to the apoapsis of a bound planar state, negative once it has
// passed (descending), like the ascent's own eta convention.
function vacuum_ascent_time_to_apoapsis {
    parameter orbit_radius, radial_speed, horizontal_speed, body_gravitational_parameter.
    local apsides is vacuum_ascent_state_apsides(orbit_radius,radial_speed,horizontal_speed,body_gravitational_parameter).
    if apsides["apoapsis"] < 0 or apsides["eccentricity"] < 0.000001 { return 0. }
    local semimajor_axis is (apsides["periapsis"]+apsides["apoapsis"])/2.
    local mean_motion is sqrt(body_gravitational_parameter/semimajor_axis^3).
    local eccentric_anomaly is arccos(vacuum_ascent_clamp((1-orbit_radius/semimajor_axis)/apsides["eccentricity"],-1,1)).
    if radial_speed < 0 { set eccentric_anomaly to 360-eccentric_anomaly. }
    local mean_anomaly is eccentric_anomaly*constant:degtorad-apsides["eccentricity"]*sin(eccentric_anomaly).
    return (constant:pi-mean_anomaly)/mean_motion.
}

// Engine-out reach check: can the remaining burn still end the insertion
// with a safe orbit? Planar, vacuum (no drag, no lift), from start_state
// lex("radius","radial_speed","horizontal_speed","mass","burning") around a
// body lex("mu","radius","surface_radius"), burning at full thrust through
// burn_segments (lex("thrust" kN,"flow" t/s,"duration" s), in order). It flies
// the flight's own engine-out insertion law: the burn on/off rule above and
// the altitude-hold pitch with the engine-out pitch ceiling. The goal
// lex("target_altitude","minimum_orbit_altitude","success_periapsis") is met
// like the flight's end condition. Without drag it leans optimistic, so "not
// reachable" means the orbit is lost, not merely marginal.
// Pure: no vessel reads, no logging. Returns reachable, reason (orbit |
// impact | propellant | escape | time), time, periapsis and apoapsis
// altitudes there (apoapsis -1 when unbound), dv_left and mass.
function vacuum_ascent_reach_predict {
    parameter start_state, body_data, burn_segments, goal, thin_config.
    local body_gravitational_parameter is body_data["mu"].
    local body_radius is body_data["radius"].
    local step_seconds is thin_config["reach_step"].
    local orbit_radius is start_state["radius"].
    local radial_speed is start_state["radial_speed"].
    local horizontal_speed is start_state["horizontal_speed"].
    local craft_mass is start_state["mass"].
    local burning is start_state["burning"].
    local elapsed is 0.
    local segment_index is 0.
    local segment_used is 0.
    local target_radius is body_radius+goal["target_altitude"].
    local pitch_limits is lex("insertion_vs_time",thin_config["insertion_vs_time"],"insertion_max_vs",thin_config["insertion_max_vs"],
        "insertion_vs_gain",thin_config["insertion_vs_gain"],"insertion_min_pitch",thin_config["insertion_min_pitch"],
        "insertion_max_pitch",thin_config["engine_out_max_pitch"]).
    local result is lex("reachable",false,"reason","propellant","time",0,"periapsis",0,"apoapsis",-1,"dv_left",0,"mass",craft_mass).
    local prediction_done is false.
    until prediction_done {
        local apsides is vacuum_ascent_state_apsides(orbit_radius,radial_speed,horizontal_speed,body_gravitational_parameter).
        local periapsis_altitude is apsides["periapsis"]-body_radius.
        local apoapsis_altitude is -1.
        if apsides["apoapsis"] > 0 { set apoapsis_altitude to apsides["apoapsis"]-body_radius. }
        set result["periapsis"] to periapsis_altitude.
        set result["apoapsis"] to apoapsis_altitude.
        set result["time"] to elapsed.
        set result["mass"] to craft_mass.
        set prediction_done to true.
        if apsides["energy"] < 0 and (periapsis_altitude >= goal["success_periapsis"] or
           (periapsis_altitude >= goal["minimum_orbit_altitude"] and
            apoapsis_altitude > goal["target_altitude"]+2*thin_config["insertion_apoapsis_tolerance"])) {
            set result["reachable"] to true.
            set result["reason"] to "orbit".
        } else if apsides["energy"] >= 0 {
            set result["reason"] to "escape".
        } else if orbit_radius <= body_data["surface_radius"] {
            set result["reason"] to "impact".
        } else if elapsed >= thin_config["reach_horizon"] {
            set result["reason"] to "time".
        } else if segment_index >= burn_segments:length {
            // Out of propellant: the coast keeps this orbit, so the result is
            // decided here, by whether the periapsis clears the ground.
            set result["reason"] to "propellant".
            if apsides["periapsis"] <= body_data["surface_radius"] { set result["reason"] to "impact". }
        } else {
            set prediction_done to false.
            local segment is burn_segments[segment_index].
            local thrust_now is segment["thrust"].
            local burn_time is vacuum_ascent_insertion_burn_time(apsides["apoapsis"],(apsides["periapsis"]+apsides["apoapsis"])/2,
                body_gravitational_parameter,thrust_now,craft_mass).
            set burning to vacuum_ascent_insertion_should_burn(burning,orbit_radius-body_radius,radial_speed,apoapsis_altitude,
                vacuum_ascent_time_to_apoapsis(orbit_radius,radial_speed,horizontal_speed,body_gravitational_parameter),
                burn_time,goal["target_altitude"],goal["minimum_orbit_altitude"],thin_config).
            local step_now is thin_config["reach_coast_step"].
            local flow_now is 0.
            if burning {
                set step_now to min(step_seconds,segment["duration"]-segment_used).
                set flow_now to segment["flow"].
            } else {
                set thrust_now to 0.
            }
            // Midpoint (RK2) step of the polar equations.
            local half_state is vacuum_ascent_reach_derivatives(orbit_radius,radial_speed,horizontal_speed,thrust_now/max(0.001,craft_mass),
                body_gravitational_parameter,target_radius,pitch_limits).
            local mid_accel is thrust_now/max(0.001,craft_mass-flow_now*step_now/2).
            local full_state is vacuum_ascent_reach_derivatives(orbit_radius+half_state["radius"]*step_now/2,
                radial_speed+half_state["radial"]*step_now/2,horizontal_speed+half_state["horizontal"]*step_now/2,mid_accel,
                body_gravitational_parameter,target_radius,pitch_limits).
            set orbit_radius to orbit_radius+full_state["radius"]*step_now.
            set radial_speed to radial_speed+full_state["radial"]*step_now.
            set horizontal_speed to horizontal_speed+full_state["horizontal"]*step_now.
            set craft_mass to craft_mass-flow_now*step_now.
            set elapsed to elapsed+step_now.
            if burning {
                set segment_used to segment_used+step_now.
                if segment_used >= segment["duration"]-0.001 {
                    set segment_index to segment_index+1.
                    set segment_used to 0.
                }
            }
        }
    }
    set result["dv_left"] to vacuum_ascent_segments_dv(burn_segments,segment_index,segment_used,craft_mass).
    return result.
}

// Time derivatives of radius, radial speed and horizontal speed under gravity
// and thrust steered by the insertion law; pitch_limits carries its gains and
// the engine-out pitch ceiling.
function vacuum_ascent_reach_derivatives {
    parameter orbit_radius, radial_speed, horizontal_speed, thrust_accel, body_gravitational_parameter, target_radius, pitch_limits.
    local net_down_accel is body_gravitational_parameter/orbit_radius^2-horizontal_speed^2/orbit_radius.
    local thrust_pitch is 0.
    if thrust_accel > 0 {
        set thrust_pitch to vacuum_ascent_insertion_pitch(orbit_radius,target_radius,radial_speed,net_down_accel,thrust_accel,pitch_limits).
    }
    return lex("radius",radial_speed,
        "radial",-net_down_accel+thrust_accel*sin(thrust_pitch),
        "horizontal",-radial_speed*horizontal_speed/orbit_radius+thrust_accel*cos(thrust_pitch)).
}

// Ideal delta-v left in the burn segments from segment_index on, the first
// of them already segment_used seconds in.
function vacuum_ascent_segments_dv {
    parameter burn_segments, segment_index, segment_used, craft_mass.
    local delta_v is 0.
    local mass_now is craft_mass.
    local segment_cursor is segment_index.
    local seconds_used is segment_used.
    until segment_cursor >= burn_segments:length {
        local segment is burn_segments[segment_cursor].
        local burn_left is max(0,segment["duration"]-seconds_used).
        local mass_after is max(0.001,mass_now-segment["flow"]*burn_left).
        if segment["flow"] > 0 and burn_left > 0 {
            set delta_v to delta_v+segment["thrust"]/segment["flow"]*ln(mass_now/mass_after).
        }
        set mass_now to mass_after.
        set segment_cursor to segment_cursor+1.
        set seconds_used to 0.
    }
    return delta_v.
}

// Decision after an engine-out reach check. Keep the target when it is still
// reachable, settle for the lowest safe orbit when only that is, otherwise
// stop burning: no orbit is reachable and more thrust only spends propellant.
function vacuum_ascent_engine_out_decision {
    parameter target_check, lower_check.
    if target_check["reachable"] { return "continue". }
    if lower_check["reachable"] { return "continue_lower". }
    return "stop".
}

// Escape guard while burning in thin air: an unbound orbit or an apoapsis
// past escape_guard_factor times the target altitude means the insertion is
// no longer converging on the target, so the burn must end.
function vacuum_ascent_escape_guard_tripped {
    parameter predicted_apoapsis, orbit_eccentricity, target_altitude, thin_config.
    if orbit_eccentricity >= 1 or predicted_apoapsis < 0 { return true. }
    return predicted_apoapsis > thin_config["escape_guard_factor"]*target_altitude.
}

// Thrust-direction guard after an engine-out. A lone NERV pushes off the
// centreline; if the attitude control cannot hold that, the nose swings away
// and full thrust would push the craft the wrong way. While the error is past
// engine_out_trim_error and still growing, trim the cap down. Each time the
// error first crosses that threshold, the ceiling drops to just under the cap
// at that moment, so the cap settles below the thrust the attitude control
// can hold instead of cycling through it. Once the error is back under half
// the threshold the cap creeps up to the ceiling. Past engine_out_cut_error
// the throttle is cut altogether. Returns lex("cap","ceiling").
function vacuum_ascent_attitude_throttle_cap {
    parameter cap_now, ceiling_now, attitude_error, previous_error, time_step, thin_config.
    local trim_error is thin_config["engine_out_trim_error"].
    local rate is thin_config["engine_out_cap_rate"].
    local floor_cap is thin_config["engine_out_min_cap"].
    local cap_limit is ceiling_now.
    local cap is cap_now.
    if attitude_error > trim_error and previous_error <= trim_error {
        set cap_limit to max(floor_cap,min(cap_limit,cap_now-thin_config["engine_out_ceiling_step"])).
    }
    if attitude_error > trim_error and attitude_error > previous_error {
        set cap to max(floor_cap,cap_now-rate*time_step).
    } else if attitude_error < trim_error/2 {
        set cap to min(cap_limit,cap_now+rate*time_step/2).
    }
    return lex("cap",cap,"ceiling",cap_limit).
}

function vacuum_ascent_attitude_throttle {
    parameter cap_now, attitude_error, thin_config.
    if attitude_error > thin_config["engine_out_cut_error"] { return 0. }
    return cap_now.
}
