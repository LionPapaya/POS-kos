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
        atm_land:add("target_miss_logged", false).
        set substep to "duna_glide".
        flight_log_event("atm_powered_start", "profile=duna_556|lf=" + ship:liquidfuel +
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
    if failure_reason <> "" { set reason to failure_reason. }
    set recovery_result to lex("complete", true, "success", on_pad and ship:status = "LANDED" and failure_reason = "", "reason", reason).
    flight_log_event("landing_outcome", "success=" + recovery_result["success"] + "|reason=" + reason +
        "|distance=" + round(distance_m, 1) + "|method=powered").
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
    local attitude_seconds is 9.
    local sink_after_turn is sink_speed + gravity * attitude_seconds.
    local turn_height is 0.5 * (sink_speed + sink_after_turn) * attitude_seconds.
    local vertical_accel is max(0.5, 0.55 * thrust_accel - gravity).
    local horizontal_seconds is horizontal_speed / max(1, 0.70 * thrust_accel).
    local brake_height is max(sink_after_turn^2 / (2 * vertical_accel),
        sink_after_turn * horizontal_seconds).
    return max(1600, turn_height + brake_height + 150).
}

// Cancel horizontal speed first, then limit tilt for the tail-first descent.
function atm_duna_thrust_command {
    parameter pad_offset, horizontal_velocity, local_up, clearance, vertical_speed, gravity, thrust_accel, settling.
    local pad_range is pad_offset:mag.
    local speed_cap is 60.
    local tilt_limit is 82.
    if settling {
        set speed_cap to 8.
        set tilt_limit to 12.
    }
    local target_speed is min(speed_cap, max(0, pad_range - 5) / 4).
    if settling { set target_speed to min(target_speed, max(0.8, (clearance - 20) / 6)). }
    local target_velocity is v(0,0,0).
    if pad_range > 0.01 { set target_velocity to pad_offset:normalized * target_speed. }
    local lateral_accel is (target_velocity - horizontal_velocity) / 3.
    // The CPU's radar altitude at first tail contact was about 22 m in 556.
    local target_sink is min(50, 1.8 + sqrt(2 * max(0, clearance - 22))).
    local vertical_floor is 0.15.
    if not settling { set vertical_floor to gravity * 0.7. }
    local vertical_accel is max(vertical_floor, gravity + (-target_sink - vertical_speed) / 1.6).
    set vertical_accel to min(thrust_accel, vertical_accel).
    local lateral_limit is min(vertical_accel * tan(tilt_limit),
        sqrt(max(0, thrust_accel^2 - vertical_accel^2))).
    if lateral_accel:mag > lateral_limit { set lateral_accel to lateral_accel:normalized * lateral_limit. }
    return lex("acceleration", local_up * vertical_accel + lateral_accel, "target_vs", -target_sink).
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

// Use the pilot's saved limits and one shared throttle for Duna. In 558 the
// controller kept requesting RAPIER thrust that never appeared at the ship.
function atm_duna_apply_thrust {
    parameter requested_force.
    if time:seconds >= atm_land["engine_next_ut"] {
        togglerapiermode("CLOSED").
        atm_powered_restore_limits().
        nervson().
        rapierson().
        set atm_land["engine_next_ut"] to time:seconds + 0.5.
    }
    local deliverable_force is 0.
    for item in atm_land["engines"] {
        set deliverable_force to deliverable_force + item["engine"]:availablethrust.
    }
    set atm_land["thrust_available"] to deliverable_force.
    set dapthrottle to 0.
    if deliverable_force > 1 { set dapthrottle to min(1, max(0, requested_force / deliverable_force)). }
    return dapthrottle.
}

function atm_duna_keep_surveying {
    return step = "ATM_LAND" and not abort_flag and dap["dap_mode"] = "auto" and alt:radar > 6500.
}

// Trajectories can move the footprint by many kilometres after atmospheric
// deceleration. Refresh an automatic target once, while still gliding high.
function atm_duna_refresh_auto_pad {
    if not (defined duna_auto_site_selected and duna_auto_site_selected) or atm_land["resurvey_done"] or
        time:seconds < atm_land["resurvey_next_ut"] { return. }
    set atm_land["resurvey_next_ut"] to time:seconds + 2.
    if not atm_duna_keep_surveying() or not ADDONS:TR:available or not ADDONS:TR:hasimpact { return. }
    local footprint is ADDONS:TR:impactpos.
    local drift_m is calcdistance_m(atm_land["pad"],footprint).
    if drift_m < 8000 { return. }
    set atm_land["resurvey_done"] to true.
    local inbound_heading is compass_for_prograde().
    if calcdistance_m(ship:geoposition,footprint) > 1000 { set inbound_heading to heading_between(ship:geoposition,footprint). }
    local survey is landing_duna_survey_impact(footprint,inbound_heading,alt:radar,atm_duna_keep_surveying@).
    if not survey["valid"] or not atm_duna_keep_surveying() {
        flight_log_event("duna_auto_resurvey","result=no_replacement|drift_m="+round(drift_m)+"|surveyed="+survey["surveyed"]).
        return.
    }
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
        "|lat="+record["lat"]+"|lng="+record["lng"]+"|surveyed="+survey["surveyed"]).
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
    local gate is atm_duna_brake_gate(horizontal_speed, max(0,-vertical_speed), gravity, thrust_accel).

    if ship:status = "LANDED" {
        local geometry is terminal_route_geometry().
        if geometry["along_track"] > 0 or -geometry["along_track"] > atm_land["strip_length"] or
            abs(geometry["cross_track"]) > atm_land["pad_half_width"] {
            set atm_land["contact_on_strip"] to false.
        }
        if atm_land["phase"] <> "pitch_over" {
            set atm_land["contact_ut"] to time:seconds.
            set atm_land["pitch_target"] to max(0, pitch_for()).
            set dapthrottle to 0.
            nervsoff().
            rapiersoff().
            atm_duna_set_phase("pitch_over", "ground_contact_latched").
        }
    }
    if atm_land["phase"] = "pitch_over" {
        set dapthrottle to 0.
        set atm_land["force_applied"] to 0.
        atm_duna_rcs_update(0).
        gear on.
        brakes on.
        set atm_land["pitch_target"] to changeRate(atm_land["pitch_target"], 3, min(0.1,max(0,dap["dt"])), 12).
        set dap["str_mode"] to "vector".
        set dap["vector"]["targetVector"] to heading(runway_heading, atm_land["pitch_target"], 0).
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

    if atm_land["phase"] = "glide" and clearance > gate {
        set dapthrottle to 0.
        rcs off.
        set dap["str_mode"] to "aoa".
        set dap["aoa"]["target_aoa"] to 22.
        set dap["aoa"]["target_bank"] to max(-30, min(30,
            terminal_route_bank_command(heading_to_target(pad), AVES["TerminalRoute"]))).
        brakes on.
        set Lastest_status to "Duna: aerodynamic deceleration".
        flight_log_duna_sample(atm_land, clearance, pad_offset:mag, gate, 0, 0, 0).
        if clearance > gate + 2000 { atm_duna_refresh_auto_pad(). }
        return false.
    }
    local facing_up is vdot(ship:facing:vector, local_up).
    if atm_land["phase"] = "glide" {
        if horizontal_speed > 5 { set atm_land["turn_roof"] to horizontal_velocity:normalized * -1. }
        atm_duna_set_phase("pitch_up", "braking_height").
    }
    if atm_land["phase"] = "pitch_up" and facing_up >= 0.6 {
        atm_duna_set_phase("brake", "upward_thrust_available").
    }
    if atm_land["phase"] = "brake" and horizontal_speed < 12 and clearance < 160 {
        atm_duna_set_phase("settle", "horizontal_speed_captured").
    }
    if clearance < 400 and horizontal_speed < 40 { gear on. }
    brakes on.
    local pad_range is calcdistance_m(ship:geoposition,pad).
    local translation_target is pad_offset.
    if pad_range > max(5000, 3 * clearance) {
        // Brake over the ground we can reach. Keep the selected pad for
        // outcome reporting and resume target tracking if it comes in range.
        set translation_target to v(0,0,0).
        if not atm_land["target_miss_logged"] {
            set atm_land["target_miss_logged"] to true.
            flight_log_event("duna_brake_off_target","pad_range="+round(pad_range)+"|agl="+round(clearance)).
        }
    }
    local command is atm_duna_thrust_command(translation_target, horizontal_velocity, local_up, clearance,
        vertical_speed, gravity, thrust_accel, atm_land["phase"] = "settle").
    local thrust_vector is command["acceleration"].
    if atm_land["phase"] = "pitch_up" { set thrust_vector to local_up * vdot(thrust_vector,local_up). }
    local thrust_direction is thrust_vector:normalized.
    // Carry the pitch-up roll reference through the retrograde turn. Replacing
    // it with local up mid-turn asks the steering manager for a half-roll.
    local roof_reference is atm_land["turn_roof"].
    if atm_land["phase"] = "settle" {
        set roof_reference to heading(runway_heading, 0):vector * -1.
    }
    if abs(vdot(thrust_direction,roof_reference)) > 0.98 { set roof_reference to local_up. }
    set dap["str_mode"] to "vector".
    local attitude_command is lookdirup(thrust_direction, roof_reference).
    set dap["vector"]["targetVector"] to attitude_command.
    local alignment_error is vang(ship:facing:vector, thrust_direction).
    local steering_error is alignment_error.
    if alignment_error < 25 { set steering_error to max(alignment_error,vang(ship:facing:topvector,attitude_command:topvector)). }
    atm_duna_rcs_update(steering_error).
    // Support the descent while the nose has upward authority, even between
    // attitude targets. The alignment factor adds horizontal braking smoothly.
    local alignment_scale is max(0, min(1, (45 - alignment_error) / 25)).
    local requested_force is ship:mass * thrust_vector:mag * alignment_scale.
    if facing_up > 0.30 and vertical_speed < command["target_vs"] {
        local upward_force is ship:mass * vdot(thrust_vector,local_up) / facing_up.
        set requested_force to max(requested_force, min(upward_force, landing_powered_axial)).
    }
    local force_dt is min(0.25,max(0,time:seconds - atm_land["force_ut"])).
    set atm_land["force_ut"] to time:seconds.
    set atm_land["force_applied"] to changeRate(atm_land["force_applied"],requested_force,force_dt,landing_powered_axial * 1.5).
    if facing_up <= 0.10 { set atm_land["force_applied"] to 0. }
    local applied_fraction is atm_duna_apply_thrust(atm_land["force_applied"]).
    set Lastest_status to "Duna: " + atm_land["phase"] + " | AGL " + round(clearance) +
        " | GS " + round(horizontal_speed) + " | pad " + round(pad_range) + " m".
    flight_log_duna_sample(atm_land, clearance, pad_range, gate, command["target_vs"], alignment_error, applied_fraction).
    return false.
}
