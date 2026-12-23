// Atmospheric powered landing.
// This is not the vacuum tail-sit. The craft stays wings-level, uses lift
// while it exists, and uses NERV plus closed-cycle RAPIER thrust to hold a
// descent while drag and brakes take out the remaining groundspeed.
// Touchdown is on the landing gear, upright, at landing_touchdown_speed.
// Closed-cycle oxidizer is reserved for the final arrest. The NERVs carry
// the long descent, and RAPIER thrust limits supply only the deficit.
//
// Duna has a separate glide, retrobrake and tail-first profile below, based
// on manual flight 556.

if not (defined landing_model_estimates) {
    global landing_model_estimates is lex(
        "thrust_attitude_deg", 12,
        "min_aoa_deg", 12,
        "sink_arrest_attitude_deg", 22,
        "max_command_aoa_deg", 30,
        "glide_angle_deg", 3,
        "default_descent_vs", -8,
        "high_descent_agl_m", 8000,
        "high_descent_vs", -45,
        "mid_descent_agl_m", 3000,
        "mid_descent_vs", -18,
        "low_descent_agl_m", 800,
        "low_descent_vs", -7,
        "final_descent_agl_m", 200,
        "final_descent_vs", -6,
        "flare_descent_vs", -3,
        "rapier_always_agl_m", 500,
        "rapier_align_agl_m", 1600,
        "rapier_sink_agl_m", 1800,
        "no_lift_seconds", 30,
        "propellant_margin", 1.2,
        "rollout_margin", 1.2,
        "brake_mu", 0.4,
        "ox_mixture_fraction", 0.55,
        "lf_mixture_fraction", 0.45,
        "lift_support_fraction", 0.75,
        "support_weight_margin", 1.08,
        "hover_thrust_fraction", 1.05,
        "hover_touchdown_mps", 70,
        "wheeled_max_slope_deg", 2.5,
        "powered_max_slope_deg", 6,
        "wheeled_max_roughness_m", 12,
        "powered_max_roughness_m", 30,
        "wheeled_max_approach_mps", 165,
        "powered_max_touchdown_mps", 155,
        "kerbin_approach_mps", 125,
        "kerbin_gravity", 9.80665,
        "sample_min_speed_mps", 40,
        "sample_min_lift_kn", 1,
        "wet_terrain_m", 1,
        "speed_scale_cap", 1.35
    ).
}

function landing_estimate {
    parameter key, fallback.
    if defined landing_model_estimates and landing_model_estimates:haskey(key) {
        return landing_model_estimates[key].
    }
    return fallback.
}

function atm_powered_restore_limits {
    for item in atm_land["engines"] {
        set item["engine"]:thrustlimit to item["limit"].
    }
}

// One throttle is shared by every engine. Limit the RAPIERs to the force the
// NERVs cannot provide so a thin-air landing does not burn the oxidizer reserve
// holding the whole weight on rocket mode.
function atm_powered_apply_thrust {
    parameter needed, use_rapier.
    if defined abort_state and abort_state:haskey("managed") and abort_state["managed"] {
        local available is ship:availablethrust.
        if available < 1 { set dapthrottle to 0. }
        else { set dapthrottle to max(0, min(1, needed / available)). }
        return dapthrottle.
    }
    if use_rapier {
        togglerapiermode("CLOSED").
        rapierson().
    } else { rapiersoff(). }
    local pressure is 0.
    if body_has_atmosphere() { set pressure to ship:body:atm:altitudepressure(ship:altitude). }
    local nerv_max is 0.
    local rapier_max is 0.
    for item in atm_land["engines"] {
        local engine is item["engine"].
        local capacity is engine:maxthrustat(pressure) * item["limit"] / 100.
        if item["rapier"] { set rapier_max to rapier_max + capacity. }
        else { set nerv_max to nerv_max + capacity. }
    }
    if needed <= 0 {
        set dapthrottle to 0.
        atm_powered_restore_limits().
        return 0.
    }
    local nerv_limit is 100.
    local rapier_limit is 0.
    if not use_rapier or rapier_max < 1 {
        set nerv_limit to max(0, min(100, 100 * needed / max(1, nerv_max))).
    } else {
        if needed <= nerv_max {
            set nerv_limit to max(0, min(100, 100 * needed / max(1, nerv_max))).
        } else {
            set nerv_limit to 100.
            set rapier_limit to max(0, min(100, 100 * (needed - nerv_max) / max(1, rapier_max))).
        }
    }
    for item in atm_land["engines"] {
        local fraction is nerv_limit.
        if item["rapier"] { set fraction to rapier_limit. }
        set item["engine"]:thrustlimit to item["limit"] * fraction / 100.
    }
    set dapthrottle to 1.
    return max(nerv_limit, rapier_limit) / 100.
}

function atm_powered_init {
    local support is 80.
    if defined landing_touchdown_speed { set support to max(50, landing_touchdown_speed). }
    global atm_land is lex(
        "support_speed", support,
        "gear", false,
        "engines", list(),
        "contact_on_strip", true,
        "duna_profile", landing_uses_duna_profile(),
        "phase", "glide",
        "pitch_target", 0,
        "contact_ut", -1,
        "settled_ut", -1,
        "log_next_ut", -1,
        "started", time:seconds
    ).
    set dap["str_mode"] to "aoa".
    set dap["aoa"]["target_aoa"] to 16.
    set dap["aoa"]["target_bank"] to 0.
    set dapthrottle to 0.
    local eng_list is list().
    list engines in eng_list.
    for engine in eng_list {
        local title is engine:title.
        local rocket is title:contains("R.A.P.I.E.R") or title:contains("RAPIER").
        if rocket or title:contains("LV-N") or title:contains("Nerv") or title:contains("Atomic") {
            atm_land["engines"]:add(lex("engine", engine, "limit", engine:thrustlimit, "rapier", rocket)).
        }
    }
    nervson().
    rapiersoff().
    brakes off.
    gear off.
    if atm_land["duna_profile"] {
        rcs off.
        local strip_length is calcdistance_m(runway_start, runway_end).
        local pad is get_geoposition_along_heading(runway_start, runway_heading, strip_length * 0.3).
        atm_land:add("pad", pad).
        atm_land:add("pad_altitude", pad:terrainheight).
        atm_land:add("strip_length", strip_length).
        local pad_half_width is 30.
        if landing_catalog:haskey(Location) and landing_catalog[Location]:haskey("half_width") {
            set pad_half_width to landing_catalog[Location]["half_width"].
        }
        atm_land:add("pad_half_width", pad_half_width).
        atm_land:add("turn_roof", heading(runway_heading,0):vector * -1).
        atm_land:add("pitch_prep_until", -1).
        atm_land:add("pitch_up_start_ut", -1).
        atm_land:add("rotation_assist", false).
        atm_land:add("high_energy_brake_deferred", false).
        atm_land:add("saved_roll_control_range", -1).
        atm_land:add("force_ut", time:seconds).
        atm_land:add("force_applied", 0).
        atm_land:add("thrust_available", 0).
        atm_land:add("engine_next_ut", -1).
        local starting_mono is vessel_monopropellant_amount().
        atm_land:add("mono_floor", max(12,starting_mono * 0.10)).
        atm_land:add("mono_available", starting_mono).
        atm_land:add("mono_next_ut", -1).
        atm_land:add("rcs_assist", false).
        atm_land:add("rcs_error", 0).
        atm_land:add("resurvey_done", false).
        atm_land:add("resurvey_next_ut", -1).
        atm_land:add("survey_floor", 0).
        atm_land:add("stop_range", 0).
        atm_land:add("rapier_braking", false).
        atm_land:add("rapier_switch_ut", 0).
        atm_land:add("target_miss_logged", false).
        atm_land:add("skip_logged", false).
        atm_land:add("initial_part_count", ship:parts:length).
        set substep to "duna_glide".
        flight_log_event("atm_powered_start", "profile=duna_556|sink_policy=late_arrest|lf=" + ship:liquidfuel +
            "|ox=" + ship:oxidizer + "|mass=" + ship:mass + "|axial_kn=" + landing_powered_axial +
            "|pad_lat=" + pad:lat + "|pad_lng=" + pad:lng + "|pad_alt=" + atm_land["pad_altitude"] +
            "|pad_length=" + round(strip_length,1) + "|pad_half_width=" + pad_half_width +
            "|rcs_floor=" + round(atm_land["mono_floor"],1)).
        return.
    }
    rcs on.
    flight_log_event("atm_powered_start", "support_speed=" + round(support, 1) +
        "|breathable=" + body_breathable() + "|ox=" + round(ship:oxidizer, 1) +
        "|mass=" + round(ship:mass, 2) +
        "|thrust_attitude_deg=" + landing_estimate("thrust_attitude_deg", 12) +
        "|min_aoa_deg=" + landing_estimate("min_aoa_deg", 12) +
        "|sink_arrest_attitude_deg=" + landing_estimate("sink_arrest_attitude_deg", 22) +
        "|max_command_aoa_deg=" + landing_estimate("max_command_aoa_deg", 30) +
        "|glide_angle_deg=" + landing_estimate("glide_angle_deg", 3) +
        "|default_descent_vs=" + landing_estimate("default_descent_vs", -8) +
        "|high_descent_agl_m=" + landing_estimate("high_descent_agl_m", 8000) +
        "|high_descent_vs=" + landing_estimate("high_descent_vs", -45) +
        "|mid_descent_agl_m=" + landing_estimate("mid_descent_agl_m", 3000) +
        "|mid_descent_vs=" + landing_estimate("mid_descent_vs", -18) +
        "|low_descent_agl_m=" + landing_estimate("low_descent_agl_m", 800) +
        "|low_descent_vs=" + landing_estimate("low_descent_vs", -7) +
        "|final_descent_agl_m=" + landing_estimate("final_descent_agl_m", 200) +
        "|final_descent_vs=" + landing_estimate("final_descent_vs", -6) +
        "|flare_descent_vs=" + landing_estimate("flare_descent_vs", -3) +
        "|rapier_always_agl_m=" + landing_estimate("rapier_always_agl_m", 500) +
        "|rapier_align_agl_m=" + landing_estimate("rapier_align_agl_m", 1600) +
        "|rapier_sink_agl_m=" + landing_estimate("rapier_sink_agl_m", 1800)).
}

function atm_powered_finished {
    parameter distance_m, failure_reason is "".
    set dapthrottle to 0.
    atm_powered_restore_limits().
    local on_pad is atm_land["contact_on_strip"].
    local reason is "powered_touchdown".
    if ship:status = "SPLASHED" { set reason to "splashed". set on_pad to false. }
    else if not on_pad { set reason to "powered_stop_off_site". }
    local damage_detail is "".
    if atm_land["duna_profile"] {
        local remaining_parts is ship:parts:length.
        local lost_parts is max(0, atm_land["initial_part_count"] - remaining_parts).
        set damage_detail to "|parts_remaining="+remaining_parts+"|parts_lost="+lost_parts.
        if ship:status = "LANDED" and lost_parts > 0 {
            set reason to "duna_landing_damage".
            set on_pad to false.
        }
        if failure_reason <> "pilot_handoff" { atm_duna_rcs_update(0). }
    }
    if failure_reason <> "" { set reason to failure_reason. }
    set recovery_result to lex("complete", true, "success", on_pad and ship:status = "LANDED" and failure_reason = "", "reason", reason).
    flight_log_event("landing_outcome", "success=" + recovery_result["success"] + "|reason=" + reason +
        "|distance=" + round(distance_m, 1) + "|method=powered" + damage_detail).
    if defined reentry_preserve_propulsion and reentry_preserve_propulsion and defined abort_state {
        set abort_state["active"] to false.
        set abort_state["result"] to lex("success", recovery_result["success"], "reason", reason).
        flight_log_event("recovery_outcome", "mode=" + abort_state["mode"] +
            "|success=" + recovery_result["success"] + "|reason=" + reason).
    }
    if recovery_result["success"] { log_status("Powered landing completed"). }
    else { log_status("Powered landing ended: " + reason). }
    return true.
}

// One guidance tick. Returns true when the reentry loop should end.
function atm_powered_update {
    if not (defined atm_land) { atm_powered_init(). }
    if atm_land["duna_profile"] { return atm_duna_update(). }
    // CSS and OFF belong to the pilot: stop moving limits, engines, gear and
    // brakes. The Duna controller makes the same check itself. NOT FLOWN.
    if dap["dap_mode"] <> "auto" {
        flight_log_event("atm_powered_pilot_handoff","dap_mode="+dap["dap_mode"]+
            "|agl="+round(alt:radar,1)+"|ground_speed="+round(ship:groundspeed,1)+
            "|vertical_speed="+round(ship:verticalspeed,1)).
        // No DAP tick follows, so a CSS steering lock would freeze in place.
        dap:set_off().
        return atm_powered_finished(calcdistance_m(ship:geoposition, runway_start), "pilot_handoff").
    }
    local agl is alt:radar.
    local geometry is terminal_route_geometry().
    local length_m is calcdistance_m(runway_start, runway_end).
    local aim is min(AVES["Landing"]["runway_touchdown_distance"], length_m * 0.3).
    local remaining is geometry["along_track"] + aim.
    local aim_point is get_geoposition_along_heading(runway_start, runway_heading, aim).
    if remaining > 1500 {
        local intercept is max(0, geometry["along_track"] - 1500).
        set aim_point to get_geoposition_along_heading(runway_start, runway_heading + 180, intercept).
    } else { set aim_point to runway_end. }
    local distance_m is calcdistance_m(ship:geoposition, runway_start).
    local local_up is (-ship:body:position):normalized.
    local gravity is body_local_gravity(ship:altitude).
    local ground_speed is ship:groundspeed.
    local support is atm_land["support_speed"].

    if ship:status = "LANDED" {
        if geometry["along_track"] > 0 or -geometry["along_track"] > length_m or abs(geometry["cross_track"]) > 30 {
            set atm_land["contact_on_strip"] to false.
        }
    }
    if ship:status = "LANDED" and ground_speed < 2 { return atm_powered_finished(distance_m). }
    if ship:status = "SPLASHED" { return atm_powered_finished(distance_m). }

    local default_vs is landing_estimate("default_descent_vs", -8).
    local high_agl is landing_estimate("high_descent_agl_m", 8000).
    local mid_agl is landing_estimate("mid_descent_agl_m", 3000).
    local low_agl is landing_estimate("low_descent_agl_m", 800).
    local final_agl is landing_estimate("final_descent_agl_m", 200).
    local glide_deg is landing_estimate("glide_angle_deg", 3).
    local min_aoa is landing_estimate("min_aoa_deg", 12).
    local thrust_attitude is landing_estimate("thrust_attitude_deg", 12).
    local max_aoa is landing_estimate("max_command_aoa_deg", 30).
    local sink_attitude is landing_estimate("sink_arrest_attitude_deg", 22).
    local rapier_always is landing_estimate("rapier_always_agl_m", 500).
    local rapier_align is landing_estimate("rapier_align_agl_m", 1600).
    local rapier_sink_agl is landing_estimate("rapier_sink_agl_m", 1800).
    local desired_vs is default_vs.
    if agl > high_agl { set desired_vs to landing_estimate("high_descent_vs", -45). }
    else if agl > mid_agl { set desired_vs to landing_estimate("mid_descent_vs", -18). }
    else if agl > low_agl { set desired_vs to landing_estimate("low_descent_vs", -7). }
    else if agl > final_agl { set desired_vs to landing_estimate("final_descent_vs", -6). }
    else { set desired_vs to landing_estimate("flare_descent_vs", -3). }
    // Fast and already low: do not dive, but do not demand a hover the NERVs
    // cannot pay for. The final arrest is the RAPIER segment below.
    if ground_speed > support + 35 and agl < 5000 and agl > 400 { set desired_vs to max(desired_vs, default_vs). }
    // Follow the threshold approach plane while protecting actual terrain clearance.
    local profile_height is max(0, remaining) * tan(glide_deg).
    local profile_error is ship:altitude - runway_altitude - profile_height.
    set desired_vs to max(desired_vs, min(15, -ground_speed * tan(glide_deg) - profile_error * 0.15)).
    if abs(geometry["cross_track"]) > 30 or remaining > aim {
        local clearance_floor is max(8, min(60, profile_height)).
        if abs(geometry["cross_track"]) > 30 { set clearance_floor to 60. }
        if agl < clearance_floor { set desired_vs to max(desired_vs, (clearance_floor - agl) * 0.3). }
    }
    local path_angle is arctan2(ship:verticalspeed, max(1,ground_speed)).
    local aoa is max(min_aoa, min(max_aoa, thrust_attitude - path_angle)).
    if ship:verticalspeed < desired_vs - 2 { set aoa to min(max_aoa, aoa + desired_vs - ship:verticalspeed). }

    local bank_limit is 25.
    if ground_speed < 140 { set bank_limit to 12. }
    if ground_speed < 45 or agl < 80 { set bank_limit to 0. }
    local bank is 0.
    if bank_limit > 0 {
        set bank to terminal_route_bank_command(heading_to_target(aim_point), AVES["TerminalRoute"]).
        set bank to max(-bank_limit, min(bank_limit, bank)).
    }

    set dap["str_mode"] to "aoa".
    set dap["aoa"]["target_aoa"] to aoa.
    set dap["aoa"]["target_bank"] to bank.

    nervson().
    local use_rapier is agl < rapier_always or (agl < rapier_align and ground_speed < support + 40).
    local lift_up is 0.
    if addons:far:available {
        set lift_up to cur_aeroforce_ld()["lift"] * vdot(ship:facing:topvector, local_up).
    }
    local weight is ship:mass * gravity.
    // Positive vertical-speed error means the craft is sinking faster than asked.
    local vs_error is desired_vs - ship:verticalspeed.
    local needed is weight - lift_up + ship:mass * vs_error * 0.4.
    if ship:status = "LANDED" { set needed to 0. }
    local projection is vdot(ship:facing:vector, local_up).
    local sink is max(0, -ship:verticalspeed).
    local net_accel is (lift_up + landing_powered_axial * max(0,projection) - weight) / ship:mass.
    if sink > 3 and agl < 5 * sink + sink^2 / (2 * max(0.1, net_accel)) {
        set use_rapier to true.
        set needed to max(needed, weight - lift_up + ship:mass * sink^2 / (2 * max(1, agl - 5 * sink))).
        if net_accel <= 0 {
            set dap["aoa"]["target_aoa"] to min(max_aoa, max(aoa, sink_attitude - path_angle)).
            set dap["aoa"]["target_bank"] to 0.
        }
    }
    local axial_force is 0.
    if projection > 0 { set axial_force to max(0, needed) / projection. }
    if ship:verticalspeed < desired_vs - 3 and agl < rapier_sink_agl { set use_rapier to true. }
    local command_fraction is atm_powered_apply_thrust(axial_force, use_rapier).

    if agl < 400 and ground_speed < max(150, support + 25) {
        gear on.
        set atm_land["gear"] to true.
    }
    if agl < 40 or ship:status = "LANDED" { gear on. }

    local use_airbrake is ground_speed > support + 15 and agl > 60 and command_fraction < 0.4 and ship:status <> "LANDED".
    if ship:status = "LANDED" { brakes on. }
    else if use_airbrake { brakes on. }
    else { brakes off. }

    set Lastest_status to "Powered landing " + round(distance_m) + " m | AGL " + round(agl) +
        " | GS " + round(ground_speed) + " | thr " + round(command_fraction, 2).
    return false.
}

// Allocate time beside the horizontal braking burn to arrest sink.
function atm_duna_brake_gate {
    parameter horizontal_speed, sink_speed, gravity, thrust_accel.
    return landing_duna_brake_gate(horizontal_speed, sink_speed, gravity, thrust_accel).
}

// During pitch-up and initial alignment the craft still covers ground.
// The horizontal deceleration allowance includes attitude and sink arrest.
function atm_duna_stop_range {
    parameter horizontal_speed, thrust_accel.
    return landing_duna_stop_distance(horizontal_speed, thrust_accel).
}

// Feed the stopping distance into the horizontal speed command. Keep the
// approach moving toward the pad while there is room to stop.
function atm_duna_thrust_command {
    parameter pad_offset, horizontal_velocity, local_up, clearance, vertical_speed, gravity, thrust_accel, settling.
    parameter off_site is false, fixed_runway is false.
    local pad_range is pad_offset:mag.
    // The CPU's radar altitude at first tail contact was about 22 m in 556.
    local height_to_contact is max(0, clearance - 22).
    local speed_cap is 130.
    local tilt_limit is 82.
    if off_site { set tilt_limit to 55. }
    // Flight 625 accelerated back toward the pad just above terrain after
    // stopping horizontally, consuming the oxidizer needed for the flare.
    if fixed_runway and not off_site {
        set speed_cap to min(speed_cap,max(8,height_to_contact / 5)).
        set tilt_limit to min(65,25 + height_to_contact / 25).
    }
    if settling {
        set speed_cap to 8.
        set tilt_limit to 12.
    }
    local lateral_braking is min(4, 0.25 * thrust_accel).
    local target_speed is min(speed_cap, min(sqrt(2 * lateral_braking * pad_range), pad_range / 3)).
    if settling { set target_speed to min(target_speed, max(0.8, (clearance - 22) / 5)). }
    local target_velocity is v(0,0,0).
    if pad_range > 0.01 { set target_velocity to pad_offset:normalized * target_speed. }
    local lateral_accel is (target_velocity - horizontal_velocity) / 3.
    // Retain descent energy high up. Budget two seconds of travel for thrust
    // response, and leave most thrust available for the horizontal arrest.
    local arrest_height is max(0, height_to_contact - 2 * max(0, -vertical_speed)).
    local arrest_decel is min(3.2, max(1, 0.45 * thrust_accel - gravity)).
    local target_sink is min(150, sqrt(1.8^2 + 2 * arrest_decel * arrest_height)).
    if off_site {
        // Preserve upward authority on the off-site stop. Flight 611
        // pitched close to horizontal and could not turn upright in time.
        // Descend fast and arrest late. Holding 90 m/s on the engines cost the
        // gravity loss for the whole descent: with a 170 m/s cap and 6 m/s^2 arrest
        // the same stop from 250 m/s used 8-12 % less propellant and 12-15 s less
        // (flights 159, 173 against 150-151, 172; touchdown 2 m/s, no damage).
        local off_site_decel is min(6, max(1, 0.7 * thrust_accel - gravity)).
        set target_sink to min(170, sqrt(1.8^2 + 2 * off_site_decel * arrest_height)).
    }
    if settling {
        set target_sink to min(target_sink, sqrt(1.8^2 + 1.5 * height_to_contact)).
        // Give the remaining short lateral correction time to finish above
        // tail contact. Use the normal descent if the target is out of reach.
        if pad_range > 6 and pad_range < 180 {
            local translation_seconds is pad_range / max(1,target_speed) + 3.
            set target_sink to min(target_sink, max(1.8, height_to_contact / translation_seconds)).
        }
    }
    local vertical_floor is 0.15.
    if not settling { set vertical_floor to gravity * 0.7. }
    local vertical_accel is max(vertical_floor, gravity + (-target_sink - vertical_speed) / 1.6).
    set vertical_accel to min(thrust_accel, vertical_accel).
    local lateral_limit is min(vertical_accel * tan(tilt_limit),
        sqrt(max(0, thrust_accel^2 - vertical_accel^2))).
    if lateral_accel:mag > lateral_limit { set lateral_accel to lateral_accel:normalized * lateral_limit. }
    return lex("acceleration", local_up * vertical_accel + lateral_accel, "target_vs", -target_sink,
        "target_groundspeed", target_speed, "tilt_limit", tilt_limit).
}

function atm_duna_runway_glide {
    parameter clearance, gate, pad_along, stop_range, horizontal_speed, vertical_speed.
    // Shape the glide to reach braking height near the start of the
    // stopping footprint. Increasing AoA in a shallow descent can lift
    // the craft back up and carry it past the runway, as in flight 611.
    local coast_seconds is max(12,(pad_along-stop_range)/max(1,horizontal_speed)).
    local target_sink is max(15,min(125,(clearance-gate)/coast_seconds)).
    local target_aoa is max(0,min(22,10-0.25*(vertical_speed+target_sink))).
    return lex("target_vs",-target_sink,"target_aoa",target_aoa).
}

function atm_duna_set_phase {
    parameter phase_name, reason.
    set atm_land["phase"] to phase_name.
    set substep to "duna_" + phase_name.
    flight_log_event("duna_landing_phase", "phase=" + phase_name + "|reason=" + reason +
        "|agl=" + round(alt:radar,1) + "|gs=" + round(ship:groundspeed,1) +
        "|vs=" + round(ship:verticalspeed,1) + "|lf=" + round(ship:liquidfuel,1) +
        "|ox=" + round(ship:oxidizer,1)).
}

function atm_duna_restore_roll_control {
    if not (defined atm_land) { return. }
    if not atm_land:haskey("saved_roll_control_range") or atm_land["saved_roll_control_range"] < 0 { return. }
    set steeringmanager:rollcontrolanglerange to atm_land["saved_roll_control_range"].
    set atm_land["saved_roll_control_range"] to -1.
}

// Use NERVs whenever they can provide the commanded force. On flight 588
// limiting the RAPIERs with full main throttle still produced excess thrust,
// so regulate the active engine group with main throttle.
function atm_duna_apply_thrust {
    parameter requested_force, target_vs is 0.
    local refresh_engines is time:seconds >= atm_land["engine_next_ut"].
    if refresh_engines {
        togglerapiermode("CLOSED").
        nervson().
        set atm_land["engine_next_ut"] to time:seconds + 0.5.
    }
    local nerv_max is 0.
    for item in atm_land["engines"] {
        if not item["rapier"] { set nerv_max to nerv_max + item["engine"]:availablethrust. }
    }
    local assist_threshold is nerv_max.
    if atm_land["rapier_braking"] { set assist_threshold to 0.90 * nerv_max. }
    // Close to the flare's sink target, the NERVs can hold most of the load.
    // Bring the RAPIERs in for a real arrest or when sink grows outside the band.
    if atm_land["phase"] = "settle" and target_vs < 0 and ship:verticalspeed >= target_vs - 0.8 {
        set assist_threshold to 1.25 * nerv_max.
    }
    local use_rapier is requested_force > assist_threshold.
    // In the flare the two switch levels straddle what the NERVs deliver, so
    // the RAPIERs cycle, which saves oxidizer. Hold each state for a second so
    // they cannot cycle every few ticks (flights 596 and 607). A real sink
    // still brings them in at once.
    if atm_land["phase"] = "settle" and time:seconds < atm_land["rapier_switch_ut"] + 1 and
        not (use_rapier and ship:verticalspeed < target_vs - 2) {
        set use_rapier to atm_land["rapier_braking"].
    }
    if use_rapier <> atm_land["rapier_braking"] {
        if use_rapier { rapierson(). }
        else { rapiersoff(). }
        set atm_land["rapier_braking"] to use_rapier.
        set atm_land["rapier_switch_ut"] to time:seconds.
        flight_log_event("duna_rapier_assist","active="+use_rapier+"|phase="+atm_land["phase"]+
            "|requested_kn="+round(requested_force,1)+"|nerv_kn="+round(nerv_max,1)+
            "|threshold_kn="+round(assist_threshold,1)+"|vs="+round(ship:verticalspeed,1)+"|target_vs="+round(target_vs,1)).
    }
    local deliverable_force is nerv_max.
    if use_rapier {
        for item in atm_land["engines"] {
            if item["rapier"] { set deliverable_force to deliverable_force + item["engine"]:availablethrust. }
        }
    }
    set atm_land["thrust_available"] to deliverable_force.
    set dapthrottle to 0.
    if deliverable_force > 1 { set dapthrottle to min(1, max(0, requested_force / deliverable_force)). }
    return dapthrottle.
}

// Height above the ground under the craft. KSP radar altitude reads plain
// altitude above about 14 km and then jumps to the true height (flights
// 581-584), which made the brake gate late and skipped the resurvey window.
// Terrain height under the craft is valid at any altitude.
function atm_duna_ground_clearance {
    return min(alt:radar, ship:altitude - ship:geoposition:terrainheight).
}

function atm_duna_keep_surveying {
    return step = "ATM_LAND" and not abort_flag and dap["dap_mode"] = "auto" and
        atm_duna_ground_clearance() > atm_land["survey_floor"].
}

// The unpowered impact point keeps moving as the aircraft glides and it
// does not account for the braking burn. Survey near the powered stopping
// point, shortly before committing to pitch-up.
function atm_duna_refresh_auto_pad {
    parameter brake_gate, horizontal_speed, sink_speed, stop_range.
    if not (defined duna_auto_site_selected and duna_auto_site_selected) or atm_land["resurvey_done"] or
        time:seconds < atm_land["resurvey_next_ut"] { return. }
    local radar_clearance is atm_duna_ground_clearance().
    local gate_margin is radar_clearance - brake_gate.
    if gate_margin > max(1000, sink_speed * 15) or gate_margin < max(350, sink_speed * 4) { return. }
    set atm_land["survey_floor"] to brake_gate + max(150, sink_speed * 2).
    set atm_land["resurvey_next_ut"] to time:seconds + 3.
    local inbound_heading is compass_for_prograde().
    local coast_seconds is min(14, gate_margin / max(15, sink_speed)).
    local stop_distance is stop_range + horizontal_speed * coast_seconds.
    local footprint is get_geoposition_along_heading(ship:geoposition,inbound_heading,stop_distance).
    local drift_m is calcdistance_m(atm_land["pad"],footprint).
    local survey is landing_duna_survey_impact(footprint,inbound_heading,radar_clearance,atm_duna_keep_surveying@).
    if not survey["valid"] or not atm_duna_keep_surveying() {
        flight_log_event("duna_auto_resurvey","result=no_replacement|drift_m="+round(drift_m)+
            "|gate_margin_m="+round(gate_margin)+"|surveyed="+survey["surveyed"]).
        return.
    }
    set atm_land["resurvey_done"] to true.
    local strip is survey["strip"].
    local record is landing_install_strip("AutoFinal",strip).
    set Location to record["name"].
    set runway_nr to record["runway"].
    set runway_start to strip["start"].
    set runway_end to strip["end"].
    set runway_heading to heading_between(runway_start,runway_end).
    set runway_altitude to strip["elevation"].
    set atm_land["pad"] to strip["touchdown"].
    set atm_land["pad_altitude"] to strip["elevation"].
    set atm_land["strip_length"] to strip["length"].
    set atm_land["pad_half_width"] to strip["half_width"].
    set atm_land["turn_roof"] to heading(runway_heading,0):vector * -1.
    flight_log_set_runway(Location,runway_nr,runway_start,runway_end,runway_heading,runway_altitude).
    flight_log_event("duna_auto_resurvey","result=selected|drift_m="+round(drift_m)+
        "|lat="+record["lat"]+"|lng="+record["lng"]+"|surveyed="+survey["surveyed"]+
        "|stop_distance_m="+round(stop_distance)+"|offset_m="+round(survey["footprint_miss"])+
        "|gate_margin_m="+round(gate_margin)).
}

function atm_duna_rcs_update {
    parameter steering_error.
    set atm_land["rcs_error"] to steering_error.
    if time:seconds >= atm_land["mono_next_ut"] {
        set atm_land["mono_next_ut"] to time:seconds + 0.5.
        set atm_land["mono_available"] to vessel_monopropellant_amount().
    }
    local assist is atm_land["rcs_assist"].
    if atm_land["mono_available"] <= atm_land["mono_floor"] or steering_error <= 3 {
        set assist to false.
    } else if steering_error >= 8 { set assist to true. }
    if assist <> atm_land["rcs_assist"] {
        set atm_land["rcs_assist"] to assist.
        flight_log_event("duna_rcs_assist","active="+assist+"|phase="+atm_land["phase"]+
            "|error_deg="+round(steering_error,1)+"|mono="+round(atm_land["mono_available"],1)).
    }
    if assist { rcs on. }
    else { rcs off. }
}

function atm_duna_update {
    local distance_m is calcdistance_m(ship:geoposition, runway_start).
    if abort_flag or dap["dap_mode"] <> "auto" {
        if dap["dap_mode"] = "auto" { dap:set_off(). }
        return atm_powered_finished(distance_m, "pilot_handoff").
    }
    if ship:status = "SPLASHED" { return atm_powered_finished(distance_m). }

    local pad is atm_land["pad"].
    local local_up is (-ship:body:position):normalized.
    local pad_offset is vxcl(local_up, pad:altitudeposition(ship:altitude)).
    local horizontal_velocity is vxcl(local_up, ship:velocity:surface).
    local horizontal_speed is horizontal_velocity:mag.
    local vertical_speed is ship:verticalspeed.
    local gravity is body_local_gravity(ship:altitude).
    local thrust_accel is landing_powered_axial / max(1, ship:mass).
    local clearance is min(alt:radar, ship:altitude - atm_land["pad_altitude"]).
    local automatic_pad is defined duna_auto_site_selected and duna_auto_site_selected.
    if automatic_pad and not atm_land["resurvey_done"] { set clearance to atm_duna_ground_clearance(). }
    local gate is atm_duna_brake_gate(horizontal_speed, max(0,-vertical_speed), gravity, thrust_accel).
    local stop_range is atm_duna_stop_range(horizontal_speed,thrust_accel).
    set atm_land["stop_range"] to stop_range.
    local pad_range is calcdistance_m(ship:geoposition,pad).
    local pad_outside_capture is pad_range > max(5000, stop_range + 2 * clearance).
    if atm_land["phase"] <> "glide" and pad_outside_capture {
        set clearance to atm_duna_ground_clearance().
    }

    // Record an atmospheric skip once per landing. A positive vertical speed
    // during the glide means lift has carried the craft back upward; this is
    // essential evidence when evaluating the entry corridor.
    if atm_land["phase"] = "glide" and vertical_speed > 0 and not atm_land["skip_logged"] {
        set atm_land["skip_logged"] to true.
        flight_log_event("duna_entry_skip", "clearance=" + round(clearance,1) +
            "|radar_agl=" + round(alt:radar,1) + "|pad_range=" + round(pad_offset:mag,1) +
            "|horizontal_speed=" + round(horizontal_speed,1) + "|vertical_speed=" + round(vertical_speed,1)).
    }

    if ship:status = "LANDED" {
        local geometry is terminal_route_geometry().
        if geometry["along_track"] > 0 or -geometry["along_track"] > atm_land["strip_length"] or
            abs(geometry["cross_track"]) > atm_land["pad_half_width"] {
            set atm_land["contact_on_strip"] to false.
        }
        if atm_land["phase"] <> "pitch_over" {
            atm_duna_restore_roll_control().
            set atm_land["contact_ut"] to time:seconds.
            set atm_land["pitch_target"] to max(0, pitch_for()).
            set dapthrottle to 0.
            nervsoff().
            rapiersoff().
            set atm_land["rapier_braking"] to false.
            flight_log_event("duna_tail_contact","pad_m="+round(pad_offset:mag,1)+
                "|along_m="+round(geometry["along_track"],1)+"|cross_m="+round(geometry["cross_track"],1)+
                "|on_strip="+atm_land["contact_on_strip"]+"|gs="+round(horizontal_speed,1)+
                "|vs="+round(vertical_speed,1)+"|lf="+round(ship:liquidfuel,2)+
                "|ox="+round(ship:oxidizer,2)+"|mono="+round(vessel_monopropellant_amount(),2)+
                "|parts="+ship:parts:length).
            atm_duna_set_phase("pitch_over", "ground_contact_latched").
        }
    }
    if atm_land["phase"] = "pitch_over" {
        set dapthrottle to 0.
        set atm_land["force_applied"] to 0.
        gear on.
        brakes on.
        set atm_land["pitch_target"] to changeRate(atm_land["pitch_target"], 3, min(0.1,max(0,dap["dt"])), 8).
        set dap["str_mode"] to "vector".
        local wheel_attitude is heading(runway_heading, atm_land["pitch_target"], 0).
        set dap["vector"]["targetVector"] to wheel_attitude.
        atm_duna_rcs_update(max(vang(ship:facing:vector, wheel_attitude:vector),
            vang(ship:facing:topvector, wheel_attitude:topvector))).
        local settled is ship:status = "LANDED" and ship:velocity:surface:mag < 0.8 and
            abs(pitch_for() - 3) <= 10 and abs(roll_for()) <= 12.
        if settled {
            if atm_land["settled_ut"] < 0 { set atm_land["settled_ut"] to time:seconds. }
            if time:seconds - atm_land["settled_ut"] >= 1 { return atm_powered_finished(distance_m). }
        } else { set atm_land["settled_ut"] to -1. }
        if ship:status = "LANDED" and time:seconds - atm_land["contact_ut"] > 25 {
            return atm_powered_finished(distance_m, "duna_pitch_over_not_settled").
        }
        set Lastest_status to "Duna: pitch onto gear".
        flight_log_duna_sample(atm_land, clearance, pad_offset:mag, gate, 0, 0, 0).
        return false.
    }

    local pad_along is 0.
    local pad_cross is pad_offset:mag.
    if horizontal_speed > 1 {
        set pad_along to vdot(pad_offset,horizontal_velocity:normalized).
        set pad_cross to (pad_offset - horizontal_velocity:normalized * pad_along):mag.
    }
    local capture_gate is clearance <= gate + 450 and pad_along > 0 and
        pad_along <= stop_range and pad_cross < 350 and (not automatic_pad or atm_land["resurvey_done"]).
    local hard_floor is max(1600, 0.6 * gate).
    // At 710 m/s in flight 635, the braking-prep pull-up set up a climb
    // to 16 km and consumed oxidizer long before the final descent.
    local high_energy_approach is not automatic_pad and (horizontal_speed > 320 or vertical_speed > 0).
    local defer_braking is high_energy_approach and clearance > hard_floor.
    // Start the fixed-runway transition while the wings can still shed speed
    // and level the bank. Flight 636 had already passed the runway and went
    // directly to vector steering without aerodynamic braking preparation.
    local runway_passed is pad_along <= 0.
    local runway_approach_ready is pad_along > 0 and pad_along <= 1.4 * stop_range and pad_cross < 4500.
    if atm_land["phase"] = "glide" and not automatic_pad and not high_energy_approach and
        horizontal_speed > 180 and vertical_speed <= -10 and clearance > gate and
        (clearance <= gate + 1600 or runway_approach_ready and clearance <= gate + 3000) and
        (runway_passed or runway_approach_ready) {
        set atm_land["pitch_prep_until"] to time:seconds + 22.
        local prep_reason is "fixed_runway_braking_approach".
        if runway_passed { set prep_reason to "runway_passed_aero_braking". }
        else if clearance > gate + 1600 { set prep_reason to "pad_in_range_above_window". }
        atm_duna_set_phase("pitch_prep", prep_reason).
    }
    // The 24 degree pitch-prep attitude itself makes the craft level off or
    // climb briefly. Treating that climb as excess energy bounced the phase
    // back to glide, then into a fresh prep window, delaying the brake commit
    // (simulated Lowlands runs). Only excess ground speed ends the prep.
    if atm_land["phase"] = "pitch_prep" and not automatic_pad and horizontal_speed > 320 and
        clearance > hard_floor {
        atm_duna_set_phase("glide", "pitch_prep_energy_high").
    }
    if atm_land["phase"] = "pitch_prep" and vertical_speed > 0 and not atm_land:haskey("prep_climb_logged") {
        atm_land:add("prep_climb_logged", true).
        flight_log_event("duna_pitch_prep_climb", "agl=" + round(clearance,1) + "|gs=" + round(horizontal_speed,1) +
            "|vs=" + round(vertical_speed,1) + "|pad_along_m=" + round(pad_along) + "|aoa=" + round(vang(ship:facing:vector,ship:velocity:surface),1)).
    }
    // Commit once the pad is inside the stopping distance. On the replayed
    // flight 638 approach the full 22 s prep ended over the pad and the craft
    // stopped 9.4 km beyond it, just outside the translation capture.
    local prep_pad_in_range is pad_along > 0 and pad_along <= stop_range + 500 and pad_cross < 2500.
    if atm_land["phase"] = "pitch_prep" and prep_pad_in_range and not atm_land:haskey("prep_range_logged") {
        atm_land:add("prep_range_logged", true).
        flight_log_event("duna_pitch_prep_pad_in_range","pad_along_m="+round(pad_along)+"|stop_range_m="+round(stop_range)+
            "|pad_cross_m="+round(pad_cross)+"|agl="+round(clearance)+"|gs="+round(horizontal_speed,1)+
            "|vs="+round(vertical_speed,1)+"|prep_left_s="+round(atm_land["pitch_prep_until"] - time:seconds,1)).
    }
    if atm_land["phase"] = "pitch_prep" and clearance > gate and not prep_pad_in_range and
        horizontal_speed > 180 and time:seconds < atm_land["pitch_prep_until"] {
        set dapthrottle to 0.
        rcs off.
        brakes on.
        set dap["str_mode"] to "aoa".
        set dap["aoa"]["target_aoa"] to 24.
        set dap["aoa"]["target_bank"] to 0.
        set Lastest_status to "Duna: align for powered braking".
        flight_log_duna_sample(atm_land, clearance, pad_range, gate, 0, 0, 0,
            -1, dap["aoa"]["target_aoa"], pad_along, pad_cross).
        return false.
    }
    // Commit only when the pad is within stop range (flight 587 committed with
    // the pad 22 km ahead against a 19 km stop distance). Below the gate with
    // the pad still out of reach, keep gliding and bleed speed, down to a hard
    // floor where the burn has to start regardless.
    local out_of_reach is pad_along > stop_range.
    if atm_land["phase"] = "glide" and (defer_braking or
        (not capture_gate and clearance > hard_floor and (clearance > gate or out_of_reach))) {
        if defer_braking and not atm_land["high_energy_brake_deferred"] and
            (clearance <= gate or pad_along > 0 and pad_along <= 1.4 * stop_range and clearance <= gate + 1600) {
            set atm_land["high_energy_brake_deferred"] to true.
            flight_log_event("duna_high_energy_brake_deferred","clearance_m="+round(clearance)+
                "|hard_floor_m="+round(hard_floor)+"|groundspeed="+round(horizontal_speed,1)+
                "|vertical_speed="+round(vertical_speed,1)+"|pad_along_m="+round(pad_along)).
        }
        set dapthrottle to 0.
        rcs off.
        set dap["str_mode"] to "aoa".
        set dap["aoa"]["target_aoa"] to 22.
        set dap["aoa"]["target_bank"] to 0.
        local hold_energy is false.
        if not automatic_pad or atm_land["resurvey_done"] {
            set dap["aoa"]["target_bank"] to max(-30, min(30,
                terminal_route_bank_command(heading_to_target(pad), AVES["TerminalRoute"]))).
            set hold_energy to pad_along > stop_range + max(0,clearance - gate) * horizontal_speed /
                max(15,-vertical_speed) and pad_cross < max(2500,0.2 * pad_along).
        }
        if not automatic_pad {
            // Turn onto a path that intersects the pad before leveling for
            // pitch preparation. On 624 the generic heading command left
            // more than 4 km of cross-track error at that transition.
            local heading_error is normalized_heading_error(heading_to_target(pad),compass_for_prograde()).
            local lateral_accel is 2 * horizontal_speed^2 * sin(heading_error) / max(3000,pad_range).
            set dap["aoa"]["target_bank"] to max(-30,min(30,-arctan(lateral_accel / gravity))).
        }
        local glide_target_vs is 0.
        if clearance <= gate and not defer_braking {
            // Below the gate and still out of range: maximum drag to bleed speed.
            set dap["aoa"]["target_aoa"] to 30.
            brakes on.
        } else if not automatic_pad {
            // Keep the glide reference relative to the pad. A step in the
            // radar altitude over intervening terrain must not pull the nose up.
            local glide is atm_duna_runway_glide(ship:altitude - atm_land["pad_altitude"],
                gate,pad_along,stop_range,horizontal_speed,vertical_speed).
            set glide_target_vs to glide["target_vs"].
            set dap["aoa"]["target_aoa"] to glide["target_aoa"].
            brakes on.
        } else if hold_energy {
            set dap["aoa"]["target_aoa"] to 12.
            brakes off.
        } else {
            brakes on.
        }
        set Lastest_status to "Duna: aerodynamic deceleration".
        flight_log_duna_sample(atm_land, clearance, pad_offset:mag, gate, glide_target_vs, 0, 0,
            -1, dap["aoa"]["target_aoa"], pad_along, pad_cross).
        if automatic_pad { atm_duna_refresh_auto_pad(gate,horizontal_speed,max(0,-vertical_speed),stop_range). }
        return false.
    }
    local facing_up is vdot(ship:facing:vector, local_up).
    if atm_land["phase"] = "glide" or atm_land["phase"] = "pitch_prep" {
        if horizontal_speed > 5 { set atm_land["turn_roof"] to horizontal_velocity:normalized * -1. }
        set atm_land["pitch_target"] to max(0,min(20,pitch_for())).
        if not automatic_pad {
            // Prioritize the thrust axis while the target is far from the
            // current attitude. Flight 626 spent 98 s reaching braking attitude.
            set atm_land["saved_roll_control_range"] to steeringmanager:rollcontrolanglerange.
            set steeringmanager:rollcontrolanglerange to 20.
        }
        local brake_reason is "braking_height".
        if capture_gate { set brake_reason to "pad_stop_range". }
        if atm_land["phase"] = "pitch_prep" and prep_pad_in_range { set brake_reason to "prep_pad_in_range". }
        flight_log_event("duna_brake_commit","pad_along_m="+round(pad_along)+"|pad_cross_m="+round(pad_cross)+
            "|stop_range_m="+round(stop_range)+"|clearance_m="+round(clearance)+"|gate_m="+round(gate)+
            "|groundspeed="+round(horizontal_speed,1)+"|vertical_speed="+round(vertical_speed,1)+
            "|roll_control_range="+steeringmanager:rollcontrolanglerange+"|high_energy="+high_energy_approach).
        set atm_land["pitch_up_start_ut"] to time:seconds.
        atm_duna_set_phase("pitch_up", brake_reason).
    }
    if atm_land["phase"] = "pitch_up" and facing_up >= 0.6 and
        (automatic_pad or atm_land["pitch_target"] >= 90) {
        atm_duna_set_phase("brake", "upward_thrust_available").
    }
    if atm_land["phase"] = "brake" and horizontal_speed < 12 and clearance < 160 {
        atm_duna_set_phase("settle", "horizontal_speed_captured").
    }
    if clearance < 400 and horizontal_speed < 40 { gear on. }
    brakes on.
    local translation_target is pad_offset.
    if pad_outside_capture {
        // Brake over the ground we can reach. Keep the selected pad for
        // outcome reporting and resume target tracking if it comes in range.
        set translation_target to v(0,0,0).
        if not atm_land["target_miss_logged"] {
            set atm_land["target_miss_logged"] to true.
            flight_log_event("duna_brake_off_target","pad_range="+round(pad_range)+
                "|agl="+round(clearance)+"|pad_altitude="+round(atm_land["pad_altitude"])).
        }
    }
    local command is atm_duna_thrust_command(translation_target, horizontal_velocity, local_up, clearance,
        vertical_speed, gravity, thrust_accel, atm_land["phase"] = "settle", pad_outside_capture, not automatic_pad).
    local thrust_vector is command["acceleration"].
    if atm_land["phase"] = "pitch_up" { set thrust_vector to local_up * vdot(thrust_vector,local_up). }
    local thrust_direction is thrust_vector:normalized.
    // Carry the pitch-up roll reference through the retrograde turn. Replacing
    // it with local up mid-turn asks the steering manager for a half-roll.
    local roof_reference is atm_land["turn_roof"].
    if atm_land["phase"] = "settle" {
        set roof_reference to heading(runway_heading, 0):vector * -1.
    }
    if abs(vdot(thrust_direction,roof_reference)) > 0.999 { set roof_reference to local_up. }
    set dap["str_mode"] to "vector".
    local attitude_command is lookdirup(thrust_direction, roof_reference).
    local pitch_up_command is -1.
    if atm_land["phase"] = "pitch_up" and not automatic_pad {
        // Flight 621 tumbled after an immediate upright command from a
        // banked glide. Roll onto the pitch plane while pitching progressively.
        set atm_land["pitch_target"] to changeRate(atm_land["pitch_target"],90,min(0.1,max(0,dap["dt"])),9).
        set pitch_up_command to atm_land["pitch_target"].
        local inbound_vector is vxcl(local_up,-atm_land["turn_roof"]):normalized.
        set attitude_command to lookdirup(inbound_vector*cos(pitch_up_command)+local_up*sin(pitch_up_command),
            local_up*cos(pitch_up_command)-inbound_vector*sin(pitch_up_command)).
    }
    set dap["vector"]["targetVector"] to attitude_command.
    local alignment_error is vang(ship:facing:vector, thrust_direction).
    local steering_error is vang(ship:facing:vector,attitude_command:vector).
    if steering_error < 25 { set steering_error to max(steering_error,vang(ship:facing:topvector,attitude_command:topvector)). }
    atm_duna_rcs_update(steering_error).
    // Support the descent while the nose has upward authority, even between
    // attitude targets. The alignment factor adds horizontal braking smoothly.
    local alignment_scale is max(0, min(1, (45 - alignment_error) / 25)).
    local requested_force is ship:mass * thrust_vector:mag * alignment_scale.
    if facing_up > 0.30 and vertical_speed < command["target_vs"] {
        local upward_force is ship:mass * vdot(thrust_vector,local_up) / facing_up.
        set requested_force to max(requested_force, min(upward_force, landing_powered_axial)).
    }
    // Unpowered, the airbrakes trim the nose about 17 deg above a level flight
    // path: flights 632/637/638 needed 105-135 s to reach the 37 deg thrust
    // gate and passed 25 km beyond the pad meanwhile. Full thrust broke the
    // same trim on flights 555 and 589 (pitch 10-14 -> 47-76 deg in 3-4 s).
    // Once the progressive command reaches vertical and the nose is clearly
    // up, use the whole engine group so the RAPIER gimbals finish the flip.
    // Keep it through the brake transition until the nose is near the thrust
    // axis: without thrust, the trim returns the nose to the flight path.
    local rotation_assist is false.
    if not automatic_pad and facing_up >= 0.17 and horizontal_speed > 40 {
        if atm_land["phase"] = "pitch_up" {
            set rotation_assist to atm_land["pitch_target"] >= 90 and facing_up < 0.6.
        } else if atm_land["phase"] = "brake" {
            set rotation_assist to alignment_error > 40.
        }
    }
    if rotation_assist {
        // Flight 579 completed the flip at 54% throttle; more only adds climb.
        set requested_force to max(requested_force, 0.5 * landing_powered_axial).
    }
    if rotation_assist <> atm_land["rotation_assist"] {
        set atm_land["rotation_assist"] to rotation_assist.
        local assist_elapsed is -1.
        if atm_land["pitch_up_start_ut"] > 0 { set assist_elapsed to time:seconds - atm_land["pitch_up_start_ut"]. }
        flight_log_event("duna_rotation_assist","active="+rotation_assist+"|phase="+atm_land["phase"]+
            "|since_pitch_up_s="+round(assist_elapsed,1)+"|pitch="+round(pitch_for(),1)+"|facing_up="+round(facing_up,3)+
            "|alignment="+round(alignment_error,1)+"|aoa="+round(vang(ship:facing:vector,ship:velocity:surface),1)+
            "|fpa="+round(arctan2(vertical_speed,max(1,horizontal_speed)),1)+"|agl="+round(clearance)+
            "|gs="+round(horizontal_speed,1)+"|vs="+round(vertical_speed,1)+"|force_kn="+round(requested_force,1)).
    }
    local force_dt is min(0.25,max(0,time:seconds - atm_land["force_ut"])).
    set atm_land["force_ut"] to time:seconds.
    set atm_land["force_applied"] to changeRate(atm_land["force_applied"],requested_force,force_dt,landing_powered_axial * 1.5).
    if facing_up <= 0.10 { set atm_land["force_applied"] to 0. }
    local applied_fraction is atm_duna_apply_thrust(atm_land["force_applied"], command["target_vs"]).
    set Lastest_status to "Duna: " + atm_land["phase"] + " | AGL " + round(clearance) +
        " | GS " + round(horizontal_speed) + " | pad " + round(pad_range) + " m".
    flight_log_duna_sample(atm_land, clearance, pad_range, gate, command["target_vs"], alignment_error, applied_fraction,
        facing_up, -1, 0, 0, pitch_up_command, command["target_groundspeed"], command["tilt_limit"]).
    return false.
}
