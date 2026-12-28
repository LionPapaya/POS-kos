RUNONCEPATH("0:/Libraries/lib_body_env.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/terminal_energy.ks").
// Terminal-area route and energy manager for Poseidon.
//
// The planner deliberately separates energy management from final approach:
// a rectangular holding pattern absorbs excess energy, while the downwind,
// base, and final legs establish a repeatable localizer and glide-slope
// intercept from any arrival direction.

// Shared telemetry for the terminal-route GUI and diagnostic log.
// See elevon_limit_update.
global elevon_limit is lex("next_check",-1,"aoa",99,"speed_scale",1,"arm",0,"logged_aoa",99).
global terminal_route_debug is lex(
    "active", false,
    "phase", "inactive",
    "side", "",
    "target_location", "unknown",
    "target_runway", "unknown",
    "hold_laps", 0,
    "target_distance", 0,
    "remaining_distance", 0,
    "target_altitude", 0,
    "profile_region", "inactive",
    "profile_altitude", 0,
    "profile_gradient", 0,
    "profile_error", 0,
    "profile_feedforward_vs", 0,
    "profile_pitch_feedforward", 0,
    "pitch_saturated", false,
    "preflare_pullup_active", false,
    "preflare_pullup_fraction", 0,
    "preflare_pitch_floor_fraction", 0,
    "preflare_anticipation_active", false,
    "preflare_predictive_fraction", 0,
    "preflare_arrest_distance", 0,
    "preflare_profile_deficit_height", 0,
    "preflare_absolute_arrest_height", 0,
    "preflare_clearance_margin", 0,
    "preflare_clearance_used", 0,
    "preflare_target_vertical_speed", 0,
    "preflare_preview_seconds", 0,
    "preflare_preview_distance", 0,
    "preflare_preview_feedforward_vs", 0,
    "preflare_altitude_correction", 0,
    "preflare_response_delay", 0,
    "preflare_vertical_deceleration", 0,
    "pullup_far_valid", false,
    "pullup_far_age", -1,
    "pullup_far_time", -100,
    "pullup_far_altitude", 0,
    "pullup_far_speed", 0,
    "pullup_far_lift", 0,
    "pullup_far_raw_accel", 0,
    "pullup_far_accel", 0,
    "pullup_far_configuration_ut", -100,
    "pullup_far_brakes", false,
    "pullup_far_gear", false,
    "descent_recovery_active", false,
    "descent_recovery_trigger", "none",
    "descent_recovery_held", "none",
    "descent_reserve_seconds", 0,
    "preflare_sound", false,
    "preflare_sound_reason", "not_on_preflare_final",
    "preflare_gate_cross_track", 0,
    "level_pitch_fraction", 0,
    "final_intercept_offset", 0,
    "final_intercept_bank", 0,
    "final_intercept_lookahead", 0,
    "descent_recovery_elapsed", 0,
    "descent_tracking_error", 0,
    "descent_arrest_margin", 0,
    "descent_arrest_height", 0,
    "recovery_throttle_floor", 0,
    "propulsion_mode", "idle",
    "propulsion_throttle", 0,
    "mass_speed_scale", 1,
    "dump_lf_floor", 0,
    "dump_lf_paired_floor", 0,
    "dump_ox_floor", 0,
    "fuel_dump_active", false,
    "landing_desired_vs", 0,
    "landing_flare_fraction", 0,
    "flare_corridor_active", false,"flare_reference_height",0,
    "flare_corridor_vs",0,"flare_clearance_margin",0,"flare_trim_pitch",0,"flare_position_vs",0,
    "wheel_clearance",-99,"landing_trim_offset",0,"landing_wanted_pitch",0,
    "desired_vertical_speed", 0,
    "pitch_bias", 0,
    "turn_pitch_limit_active", false,
    "turn_pitch_raw_bias", 0,
    "turn_pitch_gs_altitude", 0,
    "turn_pitch_bank", 0,
    "fast_turn_active", false,
    "turn_model_mode", -1,
    "turn_model_rate", 0,
    "turn_model_radius", 0,
    "turn_model_loss", 0,
    "turn_model_required_radius", 0,
    "turn_sample_age", -1,
    "turn_sample_altitude", 0,
    "turn_sample_speed", 0,
    "turn_sample_pending", 0,
    "target_aoa", 0,
    "high_energy_final_active", false,
    "high_energy_desired_vs", 0,
    "high_energy_pitch_command", 0,
    "high_energy_pid_output", 0,
    "high_energy_time_to_aim", 0,
    "handoff_blend_active", false,
    "handoff_blend_elapsed", 0,
    "handoff_raw_target_aoa", 0,
    "handoff_raw_target_bank", 0,
    "energy_margin", 0,
    "target_energy", 0,
    "energy_capture", 0,
    "energy_drag_work", 0,
    "energy_turn_work", 0,
    "energy_reserve", 0,
    "energy_turn_extra_distance", 0,
    "energy_turn_reserve", 0,
    "energy_clean_loss", 0,
    "energy_margin_rate", 0,
    "energy_brake_margin", 0,

    "airbrake", false,
    "brake_mode", "inactive",
    "brake_reason", "inactive",
    "gear", false,
    "throttle", 0,
    "Pid_log", "none",
    "along_track", 0,
    "cross_track", 0,
    "runway_heading_error", 0,
    "landing_stable", false,
    "landing_handoff_kind", "none",
    "preflare_commit_stable", false,
    "preflare_commit_margin", 0,
    "landing_preflare_active", false,
    "landing_pullup_active", false,
    "landing_pullup_margin", 0,
    "landing_pullup_response_delay", 0,
    "go_around_reason", "",
    "go_around_count", 0,
    "circuit_climb_vs", 0,
    "circuit_throttle_scale", 1,
    "circuit_ceiling", 0,
    // Glide energy management (terminal_energy.ks).
    "glide_active", false,
    "glide_class", "inactive",
    "brake_fraction", 0,
    "brake_request", 0,
    "brake_angle", 0,
    "brake_variable", false,
    "brake_authority", 0,
    "glide_loss_scale", 1,
    "glide_range_clean", 0,
    "glide_range_nominal", 0,
    "glide_range_full", 0,
    "glide_route_distance", 0,
    "glide_target_energy", 0,
    "glide_nominal_error", 0,
    "glide_excess_energy", 0,
    "glide_natural_altitude", 0,
    "glide_vs_command", 0,
    "glide_vertical_reference", "none",
    "glide_measured_loss", 0,
    "glide_predicted_loss", 0,
    "s_turn_active", false,
    "s_turn_offset", 0,
    "route_extension", 0,
    "route_candidate", "none",
    "shortest_glide_margin", 0,
    "glide_sample_loss", 0,
    "glide_sample_model", 0,
    "glide_sample_used", false,
    "glide_planned_loss", 0,
    "glide_level_aoa", 0,
    "glide_guard_speed", 0,
    "glide_floor_speed", 0,
    "glide_turn_reserve", 0,
    "shortest_glide_distance", 0,
    "assist_margin", 0,
    "assist_deadband", 0,
    "assist_energy", 0,
    "assist_speed", 0,
    "assist_reason", "idle",
    "last_log_time", -1
).

// Route values that only the flight log reads, copied under the same name.
global terminal_route_logged_fields is list(
    "preflare_anticipation_active","preflare_predictive_fraction","preflare_pitch_floor_fraction",
    "preflare_arrest_distance","preflare_profile_deficit_height","preflare_absolute_arrest_height",
    "preflare_clearance_margin","preflare_clearance_used","preflare_target_vertical_speed",
    "preflare_preview_seconds","preflare_preview_distance","preflare_preview_feedforward_vs",
    "preflare_altitude_correction","preflare_response_delay","preflare_vertical_deceleration",
    "descent_arrest_margin","descent_arrest_height","descent_recovery_trigger","descent_recovery_held",
    "descent_reserve_seconds","preflare_sound","preflare_sound_reason","preflare_gate_cross_track",
    "pullup_far_valid","pullup_far_age","pullup_far_lift","pullup_far_raw_accel","pullup_far_accel",
    "propulsion_mode","propulsion_throttle","dump_lf_floor","dump_lf_paired_floor","dump_ox_floor").

// Set true from the terminal to show the active route waypoint.  It defaults
// off so normal flights do not add navigation visuals.
if not(defined terminal_route_target_arrow_enabled) {
    global terminal_route_target_arrow_enabled is false.
}
if not(defined terminal_route_target_arrow_active) {
    global terminal_route_target_arrow_active is false.
}
// The GUI only queues a request.  The reentry loop applies it between route
// updates, so every runway-dependent value changes together.
if not(defined terminal_route_runway_change_request) {
    global terminal_route_runway_change_request is "".
}

// The threshold height already applied to runway_altitude. Selecting a runway
// restores the catalog height, which allows one new correction.
global terminal_route_surveyed_altitude is -999999.

function terminal_route_available_runways {
    parameter location_name.
    local available is list().
    local runway_prefix is location_name + "_runway_".
    local runways is landing_runway_table().
    for key in runways:keys {
        if key:contains(runway_prefix) and key:endswith("_start") {
            local parts is key:split("_").
            if parts:length >= 3 {
                available:add(parts[2]).
            }
        }
    }
    return available.
}

// The site table can sit a few metres above the threshold that was surveyed.
// Use that threshold for the approach and the stop. A larger gap is left
// alone so an unloaded terrain sample cannot drop the reference to zero.
function terminal_route_apply_threshold_altitude {
    if not (defined runway_start) or not (defined runway_altitude) { return. }
    // Correct a selected runway once. Near KSC the terrain can briefly read
    // without its pavement, and a second pass took the reference another 4.3 m
    // down: flight 443 flared for ground below the runway and touched 100 m short.
    if terminal_route_surveyed_altitude = runway_altitude { return. }
    local surveyed is runway_start:terrainheight.
    local bias is runway_altitude-surveyed.
    local limit is AVES["Landing"]["threshold_altitude_bias"].
    // Ignore sub-metre terrain noise so a later sample cannot walk the
    // reference downward. A few metres of catalog excess still corrects.
    if bias > 1 and bias <= limit {
        flight_log_event("runway_altitude_threshold","catalog="+round(runway_altitude,2)+
            "|threshold="+round(surveyed,2)+"|bias="+round(bias,2)).
        set runway_altitude to surveyed.
        set terminal_route_surveyed_altitude to surveyed.
    }
}

// Changing runway direction late in the approach can require a turn through
// the touchdown area.  Keep the choice available early in TEAM, then make it
// irrevocable on final or inside the configured terminal envelope.
function terminal_route_runway_change_allowed {
    parameter route.
    local change_config is AVES["TerminalRoute"]["RunwayChange"].
    local geometry is terminal_route_geometry().
    if route["phase"] = "final" or route["phase"] = "go_around" {
        return false.
    }
    if geometry["distance"] <= change_config["lock_distance"] or
       geometry["altitude"] <= change_config["lock_altitude"] {
        return false.
    }
    return true.
}

function terminal_route_change_runway {
    parameter runway_number.
    if not(defined Location) or landing_runway_table():keys:length = 0 {
        return lex("success",false,"message","Runway change unavailable: landing location is not set").
    }
    if runway_number = runway_nr {
        return lex("success",false,"message","Runway " + runway_number + " is already selected").
    }

    local start_key is Location + "_runway_" + runway_number + "_start".
    local end_key is Location + "_runway_" + runway_number + "_end".
    local altitude_key is Location + "_runway".
    local runways is landing_runway_table().
    local site_altitudes is landing_altitude_table().
    if not runways:haskey(start_key) or not runways:haskey(end_key) or not site_altitudes:haskey(altitude_key) {
        return lex("success",false,"message","Runway " + runway_number + " is not available at " + Location).
    }

    set runway_nr to runway_number.
    set runway_start to runways[start_key].
    set runway_end to runways[end_key].
    set runway_altitude to site_altitudes[altitude_key].
    terminal_route_apply_threshold_altitude().
    set runway_heading to heading_between(runway_start,runway_end).
    set reentry_target to runway_start.
    if ADDONS:TR:available {
        ADDONS:TR:SETTARGET(runway_start).
        ADDONS:TR:RESETDESCENTPROFILE(20).
    }
    flight_log_set_runway(Location,runway_nr,runway_start,runway_end,runway_heading,runway_altitude).
    return lex("success",true,"message","Runway changed to " + Location + " runway " + runway_nr).
}

// Diagnostic fields that only the sampled logger reads are copied when a
// sample is close, not on every guidance update. The displays read the fields
// that are always written. High logging samples every update. The landing
// keeps the last TEAM values, so they stay live while a handoff is timed.
function terminal_route_debug_due {
    parameter route.
    if not (defined POS_LOG_NEXT_SAMPLE_TIME) { return true. }
    if route["landing_stable_since"] >= 0 or route["preflare_stable_since"] >= 0 { return POS_LOG_LEVEL > 1. }
    if POS_LOG_LEVEL = 2 { return time:seconds+0.3 >= POS_LOG_NEXT_SAMPLE_TIME. }
    return POS_LOG_LEVEL > 2.
}

// Distances between the fixes, and the turns along the legs behind the active
// target, change only when a route is built or re-planned. terminal_route_legs
// measures them once; anything that moves a fix must call the reset.
function terminal_route_legs {
    parameter route.
    if not route:haskey("legs") {
        route:add("legs",lex(
            "final",calcdistance_m(route["final_fix"],runway_start),
            "base",calcdistance_m(route["base_fix"],route["final_fix"]),
            "downwind",calcdistance_m(route["downwind_fix"],route["base_fix"]),
            "turn_key","","entry_heading",-1,"later_turns",0)).
    }
    return route["legs"].
}

function terminal_route_legs_reset {
    parameter route.
    if route:haskey("legs") { route:remove("legs"). }
}

// Heading of the first leg behind the active target (-1: none) and the sum of
// the heading changes after it, in degrees with each corner capped at 180.
function terminal_route_later_turns {
    parameter route, route_target.
    local fix_legs is terminal_route_legs(route).
    local phase is route["phase"].
    // The localizer target moves with the aircraft, so its legs do too.
    local moving_target is phase = "base" and route["laythe_localizer_active"].
    local turn_key is phase+route["hold_index"].
    if fix_legs["turn_key"] = turn_key and not moving_target { return fix_legs. }
    local points is list().
    if phase = "intercept" or phase = "hold" {
        local point_index is route["hold_index"]+1.
        until point_index > 4 {
            points:add(route["hold_points"][mod(point_index,4)]).
            set point_index to point_index+1.
        }
        points:add(route["downwind_fix"]).
    }
    if phase <> "base" { points:add(route["base_fix"]). }
    points:add(route["final_fix"]).
    points:add(runway_start).
    local last_point is route_target.
    local entry_heading is -1.
    local previous_heading is 0.
    local later_turns is 0.
    for next_point in points {
        if calcdistance_m(last_point,next_point) > 1 {
            local leg_heading is heading_between(last_point,next_point).
            if entry_heading < 0 { set entry_heading to leg_heading. }
            else { set later_turns to later_turns+min(180,abs(normalized_heading_error(leg_heading,previous_heading))). }
            set previous_heading to leg_heading.
        }
        set last_point to next_point.
    }
    set fix_legs["entry_heading"] to entry_heading.
    set fix_legs["later_turns"] to later_turns.
    set fix_legs["turn_key"] to turn_key.
    if moving_target { set fix_legs["turn_key"] to "". }
    return fix_legs.
}

// Pure switching laws: keep logging and vessel access in the flight callers.
function approach_brake_band {
    parameter prior_brake, measured_speed, engage_speed, release_speed.
    if measured_speed > engage_speed { return true. }
    if measured_speed <= release_speed { return false. }
    return prior_brake.
}

// 1 while the speed guard on final applies in full, 0 where it does not.
function terminal_final_guard_weight {
    parameter route, distance.
    local glide_config is AVES["TerminalRoute"]["GlideEnergy"].
    if route["phase"] <> "final" or route["landing_ready"] or
       distance <= AVES["glideslope"]["preflare_start"]+1500 { return 0. }
    return max(0,min(1,(ship:altitude-runway_altitude-glide_config["final_guard_height"])/
        glide_config["final_guard_fade"])).
}

function terminal_speed_control_active {
    parameter route_phase, route_distance, speed_config.
    return route_phase = "final" and route_distance <= speed_config["activation_distance"].
}

// Equal lift at the same density/AoA requires speed proportional to sqrt(mass).
// Preserve normal light approaches; this heavy allowance still needs KSP/FAR
// validation, including the runway stopping distance.
// Largest angle of attack the elevons can hold. Cargo sits ahead of the centre of mass, and the
// further forward that is, the sooner the elevons are at their stop: about 15 degrees empty,
// 10 with 6 t and 8.6 with 10 t in the bay (flights 770-818). The distance to the RAPIERs measures
// it, because every Poseidon has them at the same place behind the wing.
function elevon_limit_update {
    parameter limit_config.
    if time:seconds < elevon_limit["next_check"] { return elevon_limit. }
    set elevon_limit["next_check"] to time:seconds+limit_config["refresh_seconds"].
    local engine_parts is ship:partstitledpattern("R.A.P.I.E.R").
    if engine_parts:length = 0 { return elevon_limit. }
    local arm is 0.
    for engine_part in engine_parts { set arm to arm-vdot(engine_part:position,ship:facing:forevector)/engine_parts:length. }
    // Not a Poseidon as we know it: fly it by its mass.
    if arm < limit_config["minimum_arm"] or arm > limit_config["maximum_arm"] { return elevon_limit. }
    local arm_grid is limit_config["arms"].
    local aoa_grid is limit_config["aoas"].
    local limit_aoa is aoa_grid[0].
    for index in range(1,arm_grid:length) {
        if arm > arm_grid[index-1] {
            set limit_aoa to aoa_grid[index-1]+(aoa_grid[index]-aoa_grid[index-1])*
                min(1,(arm-arm_grid[index-1])/(arm_grid[index]-arm_grid[index-1])).
        }
    }
    set elevon_limit["arm"] to arm.
    set elevon_limit["aoa"] to limit_aoa.
    // Lift grows with angle of attack and speed squared: keep the reserve of the approach with 3 t.
    set elevon_limit["speed_scale"] to max(1,sqrt(limit_config["reference_aoa"]/limit_aoa)).
    if abs(limit_aoa-elevon_limit["logged_aoa"]) > 0.3 {
        set elevon_limit["logged_aoa"] to limit_aoa.
        flight_log_event("elevon_limit","aoa="+round(limit_aoa,2)+"|speed_scale="+round(elevon_limit["speed_scale"],3)+
            "|cg_to_engines_m="+round(arm,2)+"|mass="+round(ship:mass,2)+"|lf="+round(ship:liquidfuel,1)+
            "|airspeed="+round(ship:airspeed,1)).
    }
    return elevon_limit.
}

function terminal_mass_speed_scale {
    parameter measured_mass, config_TR.
    local scale is sqrt(max(1,measured_mass/max(1,config_TR["max_landing_mass"]))).
    // Kerbin leaves this at 1. Other bodies raise the reference when the
    // same wing needs more speed to carry the local weight at local density.
    if defined landing_speed_scale { set scale to scale * landing_speed_scale. }
    if defined elevon_limit { set scale to scale*elevon_limit["speed_scale"]. }
    return scale.
}

// Block 2 needs 600 m to stop after a soft contact, so the whole final to a short runway lies
// short_runway_shift closer (flights 1003 to 1032 at Island). Without thrust the shallow part is shorter,
// to reach the flare with speed. Call before terminal_profile_for_load, which joins the parts again.
function terminal_profile_for_runway {
    parameter glideslope_config, runway_length, landing_config, unpowered is false.
    if not glideslope_config:haskey("runway_shift") { set glideslope_config["runway_shift"] to 0. }
    if not glideslope_config:haskey("shallow_cut") { set glideslope_config["shallow_cut"] to 0. }
    local wanted_shift is 0.
    local wanted_cut is 0.
    if unpowered {
        set wanted_shift to landing_config["unpowered_shift"].
        set wanted_cut to landing_config["unpowered_shallow_cut"].
    } else if runway_length < landing_config["runway_round_out_length"] { set wanted_shift to landing_config["short_runway_shift"]. }
    local change is wanted_shift-glideslope_config["runway_shift"].
    local cut_change is wanted_cut-glideslope_config["shallow_cut"].
    set glideslope_config["runway_shift"] to wanted_shift.
    set glideslope_config["shallow_cut"] to wanted_cut.
    set glideslope_config["unpowered"] to unpowered.
    set glideslope_config["preflare_start"] to glideslope_config["preflare_start"]+change-cut_change.
    set glideslope_config["preflare_end"] to glideslope_config["preflare_end"]+change-cut_change.
    set glideslope_config["target1"] to glideslope_config["target1"]+change.
    set glideslope_config["shallow_aimpoint"] to glideslope_config["shallow_aimpoint"]-change.
}

// Speed the airbrakes leave a craft without thrust on the final, over the normal one.
function terminal_profile_brake_speed {
    parameter approach_config, runway_length, landing_config, unpowered.
    local wanted is 0.
    if unpowered and runway_length >= landing_config["runway_round_out_length"] { set wanted to landing_config["unpowered_extra_speed"]. }
    local change is wanted-approach_config["extra_speed"].
    set approach_config["extra_speed"] to wanted.
    set approach_config["brake_on_speed"] to approach_config["brake_on_speed"]+change.
    set approach_config["brake_off_speed"] to approach_config["brake_off_speed"]+change.
}

// Engines can die on the way down, and flamed-out RAPIERs come back in thicker air: decide while the
// steep final is still ahead, then leave the path alone.
function terminal_profile_check_thrust {
    parameter route, healthy_rapiers.
    local landing_config is AVES["Landing"].
    local glideslope_config is AVES["glideslope"].
    if not body_breathable() or not glideslope_config:haskey("full_gradient") { return. }
    if ship:altitude > landing_config["unpowered_check_altitude"] or
       route["geometry"]["along_track"] < glideslope_config["preflare_start"]+2000 { return. }
    local unpowered is healthy_rapiers <= 0 or ship:liquidfuel < 1.
    if not route:haskey("unpowered_since") { set route["unpowered_since"] to -1. }
    if unpowered = glideslope_config["unpowered"] {
        set route["unpowered_since"] to -1.
        return.
    }
    if route["unpowered_since"] < 0 { set route["unpowered_since"] to time:seconds. }
    if time:seconds-route["unpowered_since"] < landing_config["unpowered_confirm_time"] { return. }
    set route["unpowered_since"] to -1.
    local runway_length is calcdistance_m(runway_start,runway_end).
    terminal_profile_for_runway(glideslope_config,runway_length,landing_config,unpowered).
    terminal_profile_brake_speed(AVES["TerminalRoute"]["ApproachSpeed"],runway_length,landing_config,unpowered).
    terminal_profile_for_load(glideslope_config,AVES["TerminalRoute"],ship:mass).
    flight_log_event("final_profile_thrust","unpowered="+unpowered+"|rapiers="+healthy_rapiers+
        "|lf="+round(ship:liquidfuel,1)+"|shift="+glideslope_config["runway_shift"]+
        "|shallow_cut="+glideslope_config["shallow_cut"]+"|preflare_end="+round(glideslope_config["preflare_end"])+
        "|brake_speed="+AVES["TerminalRoute"]["ApproachSpeed"]["brake_on_speed"]+
        "|altitude="+round(ship:altitude)+"|along_track="+round(route["geometry"]["along_track"])).
}

// The pull-up out of the steep final needs (steep - shallow gradient) * speed^2 / its length. A heavy
// craft flies faster and has no more lift to spare, so it gets a flatter final that keeps the pull-up
// of the normal one: flight 816 (47 t, 163 m/s, 44 m/s of sink) had none left at 345 m.
function terminal_profile_for_load {
    parameter glideslope_config, config_TR, measured_mass.
    if not glideslope_config:haskey("full_gradient") { return. }
    local shallow is glideslope_config["angle2"].
    local steep is glideslope_config["full_gradient"].
    if body_breathable() {
        local scale is terminal_mass_speed_scale(measured_mass,config_TR).
        if defined landing_speed_scale { set scale to scale/max(0.1,landing_speed_scale). }
        set steep to shallow+(steep-shallow)*min(1,(glideslope_config["full_gradient_speed_scale"]/scale)^2).
    }
    local start is glideslope_config["preflare_start"].
    local finish is glideslope_config["preflare_end"].
    set glideslope_config["angle1"] to steep.
    set glideslope_config["target1"] to start-((finish+glideslope_config["shallow_aimpoint"])*shallow+
        (start-finish)*(steep+shallow)/2)/steep.
}

// Estimate how much runway-distance and height are needed to unwind sink
// toward a requested vertical speed.  The acceleration is intentionally
// derated and scales with dynamic pressure per unit mass.
function terminal_sink_arrest_prediction {
    parameter measured_vs, target_vs, horizontal_speed, measured_mass, measured_airspeed, config_TR,
        available_vertical_acceleration is -1, response_delay_credit is 0.
    local prediction_config is config_TR["PreflarePrediction"].
    local mass_scale is terminal_mass_speed_scale(measured_mass,config_TR).
    local reference_speed is config_TR["ApproachSpeed"]["target_speed"]*mass_scale.
    local capability_ratio is (measured_airspeed/max(reference_speed,1))^2.
    set capability_ratio to max(prediction_config["minimum_capability_scale"],
        min(prediction_config["maximum_capability_scale"],capability_ratio)).
    local heavy_ratio is max(0,measured_mass/max(1,config_TR["max_landing_mass"])-1).
    local response_delay is prediction_config["response_delay_seconds"]+
        heavy_ratio*prediction_config["heavy_mass_delay_seconds"].
    set response_delay to max(0,response_delay-max(0,response_delay_credit)).
    local vertical_deceleration is 0.1.
    if available_vertical_acceleration >= 0 {
        set vertical_deceleration to max(0.1,available_vertical_acceleration).
    } else {
        set vertical_deceleration to max(0.1,
            prediction_config["reference_vertical_deceleration"]*capability_ratio).
    }
    return terminal_sink_arrest_solution(measured_vs,target_vs,horizontal_speed,
        response_delay,vertical_deceleration,capability_ratio).
}

// Height and distance to unwind the sink with a known delay and deceleration.
// A second target sink for the same aircraft state reuses both.
function terminal_sink_arrest_solution {
    parameter measured_vs, target_vs, horizontal_speed, response_delay, vertical_deceleration, capability_ratio.
    local sink_speed is max(0,-measured_vs).
    local target_sink_speed is max(0,-target_vs).
    local sink_excess is max(0,sink_speed-target_sink_speed).
    local arrest_time is sink_excess/vertical_deceleration.
    // Relative profile deficit integrates only sink in excess of the target.
    // Absolute height loss keeps target sink throughout delay and deceleration.
    local profile_deficit_height is sink_excess*response_delay+
        sink_excess^2/(2*vertical_deceleration).
    local absolute_arrest_height is sink_speed*response_delay+
        max(0,sink_speed^2-target_sink_speed^2)/(2*vertical_deceleration).
    local arrest_distance is max(0,horizontal_speed)*(response_delay+arrest_time).
    return lex("sink_excess",sink_excess,"arrest_time",arrest_time,
        "profile_deficit_height",profile_deficit_height,
        "absolute_arrest_height",absolute_arrest_height,"arrest_distance",arrest_distance,
        "response_delay",response_delay,"vertical_deceleration",vertical_deceleration,
        "capability_ratio",capability_ratio).
}

// Preview only the upcoming profile over the aircraft response delay. The
// full sink-arrest time belongs to escape protection, not the approach path.
// Altitude correction is always applied after the feedforward preview: even
// maximum anticipation must still command descent back toward the profile.
function terminal_final_profile_command {
    parameter distance_to_threshold, measured_altitude_asl, horizontal_speed,
        measured_mass, config_TR, glideslope_config, runway_height_asl,
        preview_enabled is true, glide_line is false.
    local profile is calculate_glideslope_profile(distance_to_threshold,
        runway_height_asl,glideslope_config).
    local prediction_config is config_TR["PreflarePrediction"].
    local closure_speed is max(horizontal_speed,config_TR["time_to_go_min_speed"]).
    local heavy_ratio is max(0,measured_mass/max(1,config_TR["max_landing_mass"])-1).
    local lookahead_seconds is 0.
    if preview_enabled {
        set lookahead_seconds to max(0,min(prediction_config["maximum_preview_seconds"],
            prediction_config["response_delay_seconds"]+
            heavy_ratio*prediction_config["heavy_mass_delay_seconds"])).
    }
    local lookahead_distance is closure_speed*lookahead_seconds.
    // Without a preview both profiles are the same point.
    local preview_profile is profile.
    if lookahead_distance <> 0 {
        set preview_profile to calculate_glideslope_profile(
            distance_to_threshold-lookahead_distance,runway_height_asl,glideslope_config).
    }
    local profile_error is profile["altitude"]-measured_altitude_asl.
    // Release anticipation smoothly when above the reference. It must never
    // mask the need to descend back onto the path (flight 407).
    local preview_weight is max(0,min(1,1+profile_error/
        max(1,prediction_config["above_profile_preview_fade"]))).
    set preview_weight to preview_weight^2*(3-2*preview_weight).
    local feedforward_vs is -closure_speed*profile["gradient"].
    local preview_feedforward_vs is feedforward_vs+
        (-closure_speed*preview_profile["gradient"]-feedforward_vs)*preview_weight.
    local altitude_correction is profile_error/max(1,config_TR["final_profile_correction_time"]).
    local desired_vs is max(config_TR["final_profile_min_vertical_speed"],
        min(config_TR["final_profile_max_vertical_speed"],preview_feedforward_vs+altitude_correction)).
    // A glide below the steep path cannot wait level for it: the speed is gone
    // in seconds. Fly straight to the path ahead of the preflare.
    local line_slope is 0.
    if glide_line and profile["region"] = "steep" and
       profile_error > config_TR["GlideEnergy"]["final_line_error_start"] {
        local line_config is config_TR["GlideEnergy"].
        local line_target is glideslope_config["preflare_start"]+line_config["final_line_lead"].
        if distance_to_threshold > line_target+100 {
            local target_altitude is calculate_glideslope_profile(line_target,
                runway_height_asl,glideslope_config)["altitude"].
            set line_slope to max(0,min(profile["gradient"],
                (measured_altitude_asl-target_altitude)/(distance_to_threshold-line_target))).
            local line_weight is min(1,(profile_error-line_config["final_line_error_start"])/
                (line_config["final_line_error_full"]-line_config["final_line_error_start"])).
            set desired_vs to max(config_TR["final_profile_min_vertical_speed"],
                desired_vs+line_weight*min(0,-closure_speed*line_slope-desired_vs)).
        }
    }
    local anticipation_fraction is min(1,abs(preview_feedforward_vs-feedforward_vs)/
        max(1,closure_speed*abs(glideslope_config["angle1"]-glideslope_config["angle2"]))).
    return lex("altitude",profile["altitude"],"gradient",profile["gradient"],
        "region",profile["region"],"profile_error",profile_error,
        "feedforward_vs",feedforward_vs,"preview_feedforward_vs",preview_feedforward_vs,
        "altitude_correction",altitude_correction,"desired_vs",desired_vs,"line_slope",line_slope,
        "lookahead_seconds",lookahead_seconds,"lookahead_distance",lookahead_distance,
        "preview_weight",preview_weight,"fraction",anticipation_fraction).
}

// A final far below the steep path with speed to spare climbs instead of waiting level for the path: the
// speed turns into height, and the slower turn is tighter. Flight 909 (49 t) came off base 900 m low at
// 254 m/s, kept 220 m/s through the turn onto final and passed the centreline by 7 km.
function terminal_final_climb_trade {
    parameter desired_vs, profile_error, region, measured_speed, reference_speed, climb_config.
    local spare_speed is measured_speed-reference_speed*climb_config["speed_margin"].
    if region <> "steep" or spare_speed <= 0 { return desired_vs. }
    local weight is max(0,min(1,(profile_error-climb_config["start_error"])/
        (climb_config["full_error"]-climb_config["start_error"]))).
    return max(desired_vs,desired_vs+weight*(min(climb_config["maximum_climb"],spare_speed*climb_config["gain"])-desired_vs)).
}

// Lift is signed in the sampled relative-wind frame; never turn a negative
// FAR force into usable pull-up authority with ABS. kN / vessel tonnes = m/s^2.
function terminal_pullup_lift_force {
    parameter sampled_force, sample_velocity, vessel_top.
    local wind_direction is sample_velocity:normalized.
    local lift_axis is vessel_top-wind_direction*vdot(vessel_top,wind_direction).
    if lift_axis:mag < 0.001 { return 0. }
    return vdot(sampled_force,lift_axis:normalized).
}

function terminal_pullup_acceleration {
    parameter lift_force_kn, vessel_mass, gravity_value, surface_speed,
        measured_vs, bank_angle, prediction_config.
    local gamma_ratio is max(-1,min(1,measured_vs/max(1,surface_speed))).
    local vertical_lift_fraction is sqrt(max(0,1-gamma_ratio^2))*max(0,cos(bank_angle)).
    // Do not credit thrust or the upward component of drag in descent.
    local raw_acceleration is lift_force_kn/max(0.001,vessel_mass)*vertical_lift_fraction-gravity_value.
    return lex("raw",raw_acceleration,"usable",max(0,min(
        prediction_config["far_maximum_acceleration"],
        raw_acceleration*prediction_config["far_acceleration_safety"]))).
}

// One live FAR query per refresh, only on normal final. Cached force is
// invalidated by configuration or state drift; no trajectory integration or
// logger is involved. The familiar calibrated kOS left-handed sampling
// frame is shared with POS_Calibrate, not with the independent test physics.
function terminal_route_refresh_pullup_force {
    parameter route, prediction_config, eligible.
    if not eligible or not addons:available("FAR") {
        set route["pullup_far_valid"] to false.
        return.
    }
    if not addons:far:hassuffix("AEROFORCEAT") {
        set route["pullup_far_valid"] to false.
        return.
    }
    local configuration_changed is brakes <> route["pullup_far_brakes"] or gear <> route["pullup_far_gear"].
    if configuration_changed {
        set route["pullup_far_brakes"] to brakes.
        set route["pullup_far_gear"] to gear.
        set route["pullup_far_configuration_ut"] to time:seconds.
    }
    local refresh_seconds is prediction_config["far_refresh_seconds"].
    local settling is time:seconds-route["pullup_far_configuration_ut"] < prediction_config["far_configuration_settle"].
    if settling { set refresh_seconds to min(refresh_seconds,0.25). }
    if route["pullup_far_valid"] and not configuration_changed and
       time:seconds-route["pullup_far_time"] < refresh_seconds and
       abs(ship:altitude-route["pullup_far_altitude"]) < prediction_config["far_altitude_drift"] and
       abs(ship:airspeed-route["pullup_far_speed"]) < prediction_config["far_speed_drift"] { return. }
    local vessel_forward is ship:facing:forevector:normalized.
    local vessel_top is ship:facing:topvector:normalized.
    local vessel_right is vcrs(vessel_top,vessel_forward):normalized.
    local pitch_axis is vcrs(vessel_right,vessel_forward):normalized.
    local sample_aoa is prediction_config["far_sample_aoa"].
    if defined elevon_limit { set sample_aoa to min(sample_aoa,elevon_limit["aoa"]). }
    local sample_velocity is ship:airspeed*(vessel_forward*cos(sample_aoa)+pitch_axis*sin(sample_aoa)).
    local sampled_force is addons:far:aeroforceat(ship:altitude,sample_velocity).
    local measured_lift is terminal_pullup_lift_force(sampled_force,sample_velocity,vessel_top).
    if settling and route["pullup_far_valid"] and
       abs(ship:airspeed-route["pullup_far_speed"]) < prediction_config["far_speed_drift"] and
       abs(ship:altitude-route["pullup_far_altitude"]) < prediction_config["far_altitude_drift"] {
        set measured_lift to min(measured_lift,route["pullup_far_lift"]).
    }
    set route["pullup_far_lift"] to measured_lift.
    set route["pullup_far_time"] to time:seconds.
    set route["pullup_far_altitude"] to ship:altitude.
    set route["pullup_far_speed"] to ship:airspeed.
    set route["pullup_far_valid"] to true.
}

function terminal_route_surface_clearance {
    parameter altitude_asl, runway_altitude_asl, terrain_height_asl.
    return min(altitude_asl-runway_altitude_asl,altitude_asl-max(0,terrain_height_asl)).
}

function terminal_route_paired_lf_dump_floor {
    parameter lf_floor, ox_remaining, ox_floor, healthy_rapiers, config_TR.
    local dump_config is config_TR["RecoveryFuelDump"].
    local available_ox is max(0,ox_remaining-ox_floor).
    local preserved_ox is min(available_ox,dump_config["cc_partial_ox_budget"]).
    local paired_lf is 0.
    if healthy_rapiers > 0 and preserved_ox > 0 {
        set paired_lf to preserved_ox*dump_config["cc_lf_per_ox"]+dump_config["cc_lf_margin"].
    }
    return lf_floor+paired_lf.
}

function terminal_route_healthy_rapier_count {
    local healthy is 0.
    if defined recovery_engines {
        for entry in recovery_engines:values {
            if entry["kind"] = "rapier" and entry["present"] and not entry["failed"] and not entry["isolated"] {
                local engine_part is entry["part"].
                if engine_part:thrustlimit > 0 and not engine_part:flameout { set healthy to healthy+1. }
            }
        }
        return healthy.
    }
    if defined abort_state and abort_state:haskey("active") and abort_state["active"] and
       abort_state:haskey("engines") and abort_state["engines"]:haskey("rapier") {
        return abort_state["engines"]["rapier"]["working"].
    }
    for engine_part in ship:partstitledpattern("R.A.P.I.E.R") {
        if engine_part:thrustlimit > 0 and not engine_part:flameout {
            set healthy to healthy+1.
        }
    }
    return healthy.
}

// Rocket mode is only an option when TEAM already requests thrust and enough
// paired propellant remains above the recovery/orbit floors. Engine health,
// isolation, and individual thrust limits are still applied by the engine
// command helpers used by terminal_route_fly.
function terminal_descent_rapier_mode {
    parameter flight_step, route_phase, requested_throttle, atmospheric_descent,
        clearance, healthy_rapiers, lf_remaining, ox_remaining, lf_floor, ox_floor, config_TR,
        abort_active is false.
    if requested_throttle <= 0.05 { return "idle". }
    // AED/EDR reach this controller after the reentry handoff to TEAM. Keep
    // engine-mode changes inside atmospheric terminal phases; orbital, entry,
    // coast, and landing-flare owners retain their existing propulsion policy.
    local terminal_descent_phase is route_phase = "reposition" or route_phase = "intercept" or
        route_phase = "hold" or route_phase = "downwind" or route_phase = "base" or
        route_phase = "final" or route_phase = "go_around".
    local escape_phase is route_phase = "go_around".
    if flight_step <> "TEAM" or not terminal_descent_phase or not atmospheric_descent or
       (not escape_phase and clearance <= config_TR["LandingGate"]["altitude"]) or
       (escape_phase and clearance <= config_TR["GoAround"]["minimum_altitude"]) { return "air". }
    if healthy_rapiers <= 0 { return "air". }
    local dump_config is config_TR["RecoveryFuelDump"].
    local usable_ox is max(0,ox_remaining-ox_floor).
    local usable_lf is max(0,lf_remaining-lf_floor).
    local burnable_lf is min(usable_lf,usable_ox*dump_config["cc_lf_per_ox"]).
    local enough_propellant_for_cc is burnable_lf >= dump_config["cc_min_lf_burn"] and
        usable_ox >= dump_config["cc_min_ox_burn"].
    if abort_active {
        // During an abort, spend every remaining unit in closed cycle. The
        // normal descent threshold and reserve floor otherwise switch early
        // to airbreathing and strand usable oxidizer.
        set enough_propellant_for_cc to usable_lf > 0 and usable_ox > 0.
    }
    if not enough_propellant_for_cc { return "air". }
    return "closed".
}

function terminal_fuel_dump_decision {
    parameter phase, measured_mass, lf_remaining, lf_floor, descent_recovery_active,
        atmospheric_descent, clearance, vertical_speed, config_TR.
    local stop_margin is config_TR["RecoveryFuelDump"]["stop_margin"].
    return atmospheric_descent and vertical_speed < 0 and
        clearance > config_TR["RecoveryFuelDump"]["minimum_dump_clearance"] and
        phase <> "go_around" and
        measured_mass > config_TR["max_landing_mass"] and
        lf_remaining > lf_floor+stop_margin.
}

function terminal_brake_decision {
    parameter prior_brake, route_phase, speed_active, measured_speed, energy_error, config_TR, predicted_margin is 999999999,
        speed_scale is 1.
    local brake_mode is "energy".
    local brake_reason is "energy_band".
    if predicted_margin = 999999999 { set predicted_margin to energy_error. }
    local brake_command is predicted_margin > config_TR["brake_energy"].
    if prior_brake { set brake_command to predicted_margin > config_TR["EnergyPlan"]["brake_release_margin"]. }
    if speed_active {
        set brake_mode to "approach_speed".
        set brake_reason to "speed_band".
        set brake_command to approach_brake_band(prior_brake,measured_speed,
            config_TR["ApproachSpeed"]["brake_on_speed"]*speed_scale,config_TR["ApproachSpeed"]["brake_off_speed"]*speed_scale).
    }
    if predicted_margin <= 0 {
        set brake_command to false.
        set brake_reason to "route_reserve".
    }
    if energy_error < -config_TR["low_energy_margin"] {
        set brake_command to false.
        set brake_reason to "low_energy".
    }
    if measured_speed < config_TR["Propulsion"]["throttle_speed"]*speed_scale {
        set brake_command to false.
        set brake_reason to "low_speed".
    }
    if route_phase = "go_around" {
        set brake_command to false.
        set brake_reason to "go_around".
    }
    return lex("command",brake_command,"mode",brake_mode,"reason",brake_reason).
}

// Debounce ordinary engagements only. Every protection/release stays immediate;
// urgent overspeed or excess route energy bypasses both engagement delays.
function terminal_brake_timing {
    parameter prior_brake, requested_brake, pending_since, released_at, now_ut,
        urgent_engagement, timing_config.
    if not requested_brake or prior_brake or urgent_engagement {
        return lex("command",requested_brake,"pending_since",-1,"delayed",false).
    }
    if pending_since < 0 { set pending_since to now_ut. }
    local ready is now_ut-pending_since >= timing_config["engage_confirm"] and
        now_ut-released_at >= timing_config["release_dwell"].
    return lex("command",ready,"pending_since",pending_since,"delayed",not ready).
}

// Preview measured deceleration so power starts before the speed floor is
// crossed. This runs only in the live landing owner, independent of logging.
function terminal_landing_speed_command {
    parameter measured_speed, previous_speed, sample_dt, speed_scale, on_ground,
        runway_height, landing_config, reference_speed, measured_vs is 0.
    local speed_rate is 0.
    if sample_dt > 0 and sample_dt <= 1 and previous_speed >= 0 {
        set speed_rate to max(-landing_config["maximum_deceleration"],
            min(0,(measured_speed-previous_speed)/sample_dt)).
    }
    local predicted_speed is measured_speed+speed_rate*landing_config["speed_preview_seconds"].
    local target_speed is reference_speed*speed_scale.
    local speed_throttle is max(0,min(landing_config["maximum_throttle"],
        (target_speed-predicted_speed)*landing_config["speed_gain"])).
    // Height is not wheel contact. A gentle flare can spend several seconds
    // below 10 m and still needs speed support while it is still descending
    // (flight 491). Upward speed in that window is a bounce: do not spend the
    // remaining liquid fuel into it (flight 500).
    local thrust_cutoff is on_ground or
        (measured_vs > 0 and runway_height <= landing_config["wheel_brake_altitude"]).
    if thrust_cutoff { set speed_throttle to 0. }
    return lex("command",speed_throttle,"target",target_speed,"predicted",predicted_speed,
        "thrust_cutoff",thrust_cutoff).
}

function landing_brake_decision {
    parameter prior_brake, measured_speed, on_ground, runway_height, landing_config, speed_scale is 1.
    // The caller latches confirmed contact through bounce. Airborne craft
    // retain speed-band airbrakes; proximity alone must not force drag on.
    if on_ground { return true. }
    return approach_brake_band(prior_brake,measured_speed,
        landing_config["brake_on_speed"]*speed_scale,landing_config["brake_off_speed"]*speed_scale).
}

// Energy-height work budget. Clean loss is energy-height loss per horizontal
// metre (approximately D/(mg) in a shallow glide). Circuit legs pay drag
// work instead of extending the steep landing slope around the whole route.
function terminal_energy_budget {
    parameter route_distance, final_leg_distance, capture_height, reference_speed,
        gravity_value, clean_loss, turn_allowance, energy_config.
    local cruise_distance is max(0,route_distance-final_leg_distance).
    local capture_energy is capture_height + reference_speed^2/(2*gravity_value).
    local drag_work is cruise_distance*clean_loss.
    return lex("required",capture_energy+drag_work+turn_allowance,
        "capture",capture_energy,"drag_work",drag_work,"turn_work",turn_allowance,
        "reserve",cruise_distance*energy_config["loss_uncertainty"]).
}

function terminal_energy_turn_work {
    parameter heading_change, planning_speed, gravity_value, clean_loss, energy_config.
    local turn_angle is min(180,abs(heading_change)).
    local radians_value is turn_angle*constant:degtorad.
    local turn_bank is energy_config["planning_bank"].
    local turn_radius is planning_speed^2/(gravity_value*tan(turn_bank)).
    // The waypoint polyline already pays for straight distance through each
    // corner. Add only bank-induced drag, not another full turn arc: rounded
    // corners can cut inside that polyline. Turn speed is the planned circuit
    // speed; entry-speed dissipation is handled by the measured margin trend.
    return clean_loss*turn_radius*energy_config["induced_drag_fraction"]*
        tan(turn_bank)^2*radians_value.
}

// FAR evaluates the current craft at a synthetic relative-wind vector.
// Match POS_Calibrate's left-handed basis and bank convention exactly.
// Each result is stored per tonne so changing fuel mass needs no FAR refresh.
function terminal_turn_force_metrics {
    parameter far_force, vessel_right, vessel_top, vessel_forward,
        sample_aoa, sample_bank, sample_speed, gravity_value.
    local force_right is vdot(vessel_right,far_force).
    local force_top is vdot(vessel_top,far_force).
    local force_forward is vdot(vessel_forward,far_force).
    local lateral_force is -(force_right*cos(sample_bank)+force_top*sin(sample_bank)).
    local drag_force is -(force_forward*cos(sample_aoa)+
        (-force_top*cos(sample_bank)+force_right*sin(sample_bank))*sin(sample_aoa)).
    local signed_rate_mass is lateral_force*constant:radTOdeg/max(sample_speed,1).
    // FAR samples have produced both signs for this projection. The route
    // supplies turn direction separately through nominal_bank; candidate
    // feasibility needs the magnitude of turn authority.
    return lex("signed_rate_mass",signed_rate_mass,
        "rate_mass",abs(signed_rate_mass),
        "loss_mass",max(0,drag_force)/gravity_value).
}

// Angle of attack of a turn mode: 12/16/20 degrees, with bank 30/45/60 in each group. Fast flight
// is held to a smaller angle (dap_team_fast_share); there the three steps end at that limit, so
// that no turn is planned with lift the controls will not give.
function terminal_turn_sample_aoa {
    parameter turn_mode_index, turn_speed.
    local limits is AVES["Envelope"]["TeamAttitude"].
    local highest is 20-dap_team_fast_share(turn_speed,limits)*max(0,20-limits["fast_incidence"]).
    return 12+(highest-12)*floor(turn_mode_index/3)/2.
}

// This string is assembled only for an event, never for the turn planner.
function terminal_turn_sample_detail {
    parameter route.
    local signed_rates is "".
    local loss_masses is "".
    local mode_index is 0.
    until mode_index >= route["turn_force_signed_rates"]:length {
        if mode_index > 0 {
            set signed_rates to signed_rates+"/".
            set loss_masses to loss_masses+"/".
        }
        set signed_rates to signed_rates+round(route["turn_force_signed_rates"][mode_index],2).
        set loss_masses to loss_masses+round(route["turn_force_losses"][mode_index],2).
        set mode_index to mode_index+1.
    }
    return "signed_rate_mass="+signed_rates+"|loss_mass="+loss_masses.
}

function terminal_turn_sample {
    parameter rate_masses, loss_masses, turn_mode_index, turn_mass, turn_speed.
    local turn_rate_value is max(0,rate_masses[turn_mode_index]/max(turn_mass,1)).
    local turn_loss_value is max(0,loss_masses[turn_mode_index]/max(turn_mass,1)).
    local turn_radius_value is min(999999999,max(turn_speed,1)*constant:radTOdeg/max(turn_rate_value,0.0001)).
    return lex("rate",turn_rate_value,"radius",turn_radius_value,"loss",turn_loss_value).
}

// A constant-radius turn reaches a target at range d and bearing error e
// when r is roughly d/(2 sin e). Use a conservative fraction because actual
// bank and AoA take time to settle. Pick the lowest-drag feasible mode; if
// none can turn tightly enough, use the mode with the smallest radius.
function terminal_turn_choice {
    parameter rate_masses, loss_masses, turn_speed, turn_mass, target_distance, heading_error,
        prior_mode, energy_config.
    local angle is min(90,max(1,abs(heading_error))).
    local required_radius is target_distance/(2*sin(angle)) *
        energy_config["turn_radius_safety_fraction"].
    local best_mode is -1.
    local best_cost is 999999999.
    local best_radius is 999999999.
    local best_feasible is false.
    local prior_result is lex("rate",0,"radius",999999999,"loss",999999999).
    local turn_mode_index is 0.
    until turn_mode_index >= rate_masses:length {
        local result is terminal_turn_sample(rate_masses,loss_masses,turn_mode_index,turn_mass,turn_speed).
        if turn_mode_index = prior_mode { set prior_result to result. }
        if result["rate"] > 0.01 {
            local feasible is result["radius"] <= required_radius.
            local cost is result["loss"]+
                0.03*max(0,1-result["radius"]/max(required_radius,1)).
            if feasible and (not best_feasible or cost < best_cost) {
                set best_mode to turn_mode_index.
                set best_cost to cost.
                set best_radius to result["radius"].
                set best_feasible to true.
            } else if not best_feasible and result["radius"] < best_radius {
                set best_mode to turn_mode_index.
                set best_cost to cost.
                set best_radius to result["radius"].
            }
        }
        set turn_mode_index to turn_mode_index+1.
    }
    // Avoid switching between adjacent AoA/bank modes on small sample noise.
    if prior_mode >= 0 and prior_result["rate"] > 0.01 {
        if best_feasible and prior_result["radius"] <= required_radius and
           prior_result["loss"] <= best_cost*1.08 {
            set best_mode to prior_mode.
        } else if not best_feasible and prior_result["radius"] <= best_radius*1.05 {
            set best_mode to prior_mode.
        }
    }
    if best_mode < 0 {
        return lex("valid",false,"mode",-1,"aoa",0,"bank",0,
            "rate",0,"radius",999999999,"loss",0,"required_radius",required_radius).
    }
    local chosen is terminal_turn_sample(rate_masses,loss_masses,best_mode,turn_mass,turn_speed).
    return lex("valid",true,"mode",best_mode,
        "aoa",terminal_turn_sample_aoa(best_mode,turn_speed),
        "bank",30+15*mod(best_mode,3),
        "rate",chosen["rate"],"radius",chosen["radius"],
        "loss",chosen["loss"],"required_radius",required_radius).
}

function terminal_aero_turn_work {
    parameter heading_change, turn_speed, turn_rate, turn_loss, clean_loss,
        energy_config.
    if turn_rate <= 0 { return 0. }
    local arc_distance is min(energy_config["turn_model_max_arc_distance"],
        turn_speed*min(180,abs(heading_change))/turn_rate).
    return min(energy_config["turn_model_max_work"],
        max(0,turn_loss-clean_loss)*arc_distance).
}

// The remaining-route polyline assumes immediate progress toward the next
// waypoint. During a wide turn the aircraft can fly a long arc while that
// distance barely closes. Reserve only the extra arc length beyond the direct
// waypoint distance; planned bank drag is already in turn_work. This reserve
// protects the brake decision, not the nominal engine-assist threshold.
function terminal_energy_current_turn {
    parameter target_distance, heading_error, measured_speed, measured_bank,
        gravity_value, clean_loss, energy_config, calibrated_radius is -1.
    local turn_angle is min(120,abs(heading_error)).
    if target_distance <= 0 or turn_angle <= energy_config["turn_reserve_deadband"] {
        return lex("extra_distance",0,"reserve",0).
    }
    local bank_angle is max(energy_config["planning_bank"],abs(measured_bank)).
    set bank_angle to min(60,bank_angle).
    local turn_radius_value is measured_speed^2/(gravity_value*tan(bank_angle)).
    if calibrated_radius > 0 { set turn_radius_value to calibrated_radius. }
    local radians_value is turn_angle*constant:degtorad.
    // Rotate the local frame toward the target. Target is initially at
    // (distance*sin(angle), distance*cos(angle)); the arc ends at
    // (radius*(1-cos(angle)), radius*sin(angle)).
    local remaining_x is target_distance*sin(turn_angle)-turn_radius_value*(1-cos(turn_angle)).
    local remaining_y is target_distance*cos(turn_angle)-turn_radius_value*sin(turn_angle).
    local arc_distance is turn_radius_value*radians_value.
    local extra_distance is max(0,arc_distance+sqrt(remaining_x^2+remaining_y^2)-target_distance).
    set extra_distance to min(extra_distance,energy_config["turn_reserve_max_distance"]).
    return lex("extra_distance",extra_distance,"reserve",extra_distance*clean_loss).
}

// Keep a large bank turn flyable when the glide slope at the current waypoint
// is above the aircraft. This applies to the ordinary circuit pitch law;
// final and go-around retain their dedicated vertical controllers.
function terminal_turn_pitch_limit {
    parameter raw_bias, commanded_bank, actual_bank, glideslope_altitude,
        actual_altitude, config_TR.
    local turning is max(abs(commanded_bank),abs(actual_bank)) >=
        config_TR["turn_pitch_bank_threshold"].
    local active is turning and glideslope_altitude > actual_altitude.
    local command is raw_bias.
    if active {
        local limit is config_TR["turn_pitch_bias_limit"].
        set command to max(-limit,min(limit,raw_bias)).
    }
    return lex("command",command,"active",active).
}

function terminal_fast_turn_command {
    parameter nominal_bank, measured_speed, glideslope_altitude,
        actual_altitude, config_TR.
    local active is abs(nominal_bank) >= config_TR["fast_turn_min_bank"] and
        measured_speed >= config_TR["fast_turn_min_speed"] and
        glideslope_altitude > actual_altitude.
    local command is nominal_bank.
    if active {
        set command to nominal_bank*config_TR["fast_turn_bank_max"]/
            max(config_TR["bank_max"],1).
        set command to max(-config_TR["fast_turn_bank_max"],
            min(config_TR["fast_turn_bank_max"],command)).
    }
    return lex("command",command,"active",active).
}

// Two independent triggers for recovering sink on final.
// Tracking: well below the profile and sinking faster than the profile asks.
// Away from the landing final a gliding aircraft does that on purpose: the speed
// guard holds the sink that keeps the speed (flights 601, 603, 607). It matters
// there only once the height left is used up within the reserve time.
// Arrest: the requested descent itself can be unsafe while the aircraft tracks
// it (flight 436). It counts only on the landing final. The steep final starts
// its preflare inside the full-stop margin, so a preflare that is committed or
// sound (terminal_preflare_sound_reason) holds it back.
// "held" names what kept an otherwise tripped trigger from acting.
function terminal_final_descent_recovery {
    parameter phase, profile_error, wanted_vs, measured_vs, config_TR,
        sink_arrest_margin is 999999, clearance is 999999, contact is false, safe_preflare_commit is false,
        arrest_allowed is true, preflare_sound is false.
    local config_GA is config_TR["GoAround"].
    local reserve_seconds is (sink_arrest_margin-config_GA["vertical_recovery_arrest_margin"])/max(1,-measured_vs).
    local decision is lex("active",false,"trigger","none","held","none","reserve_seconds",reserve_seconds).
    if phase <> "final" or contact or measured_vs >= config_GA["vertical_sink_limit"] { return decision. }
    if clearance <> 999999 and clearance <= config_GA["minimum_altitude"] { return decision. }
    if arrest_allowed and sink_arrest_margin <= config_GA["vertical_recovery_arrest_margin"] {
        if safe_preflare_commit { set decision["held"] to "preflare_commit". }
        else if preflare_sound { set decision["held"] to "preflare_sound". }
        else { set decision["trigger"] to "arrest_margin". }
    }
    // Far out and high there is nothing to recover: a final entered below
    // its profile waits level for it (flight 347 fired thrust 20 km out with
    // 3.9 km of clearance). Only the landing final or low clearance qualifies.
    if profile_error >= config_GA["vertical_profile_error"] and
       wanted_vs-measured_vs >= config_GA["vertical_tracking_error"] and
       (arrest_allowed or clearance < config_GA["vertical_recovery_clearance"]) {
        if arrest_allowed or reserve_seconds <= config_GA["vertical_recovery_reserve_seconds"] {
            if decision["trigger"] = "none" { set decision["trigger"] to "tracking". }
        } else { set decision["held"] to "height_reserve". }
    }
    set decision["active"] to decision["trigger"] <> "none".
    if decision["active"] { set decision["held"] to "none". }
    return decision.
}

function terminal_vertical_go_around_decision {
    parameter descent_recovery_active, distance_to_threshold, recovery_elapsed,
        sink_arrest_margin, clearance, contact, config_TR.
    local config_GA is config_TR["GoAround"].
    local critical is sink_arrest_margin <= config_GA["vertical_critical_arrest_margin"].
    return descent_recovery_active and not contact and
        distance_to_threshold < config_GA["vertical_decision_distance"] and
        clearance > config_GA["minimum_altitude"] and
        (recovery_elapsed >= config_GA["vertical_persistence"] or
         (critical and recovery_elapsed >= config_GA["vertical_critical_persistence"])).
}

// A go-around that starts kilometres above the profile has nothing to climb away from: it is
// a gliding escape and keeps its fuel (flight 740 burned 56 LF in 17 s of climbout from 14.4 km).
// Not when the sink itself forced the go-around: that one needs the engines at any height.
function terminal_go_around_glides {
    parameter height_above_profile, surface_clearance, sink_forced, config_GA.
    return not sink_forced and height_above_profile >= config_GA["glide_excess_height"] and
        surface_clearance >= config_GA["glide_minimum_clearance"].
}

function terminal_recovery_throttle_floor {
    parameter phase, descent_recovery_active, config_TR, glide_go_around is false.
    if phase = "go_around" {
        if glide_go_around { return 0. }
        return config_TR["GoAround"]["climbout_throttle"].
    }
    if descent_recovery_active {
        return config_TR["GoAround"]["recovery_throttle"].
    }
    return 0.
}

// Sustained climb releases the short powered escape. No waypoint capture or
// circuit altitude is required before normal TEAM energy management resumes.
function terminal_go_around_climb_gate {
    parameter phase, measured_vertical_speed, stable_since, current_time, config_GA, glide_go_around is false.
    // A gliding escape has no climb to establish: the circuit is rebuilt on the next update.
    if phase = "go_around" and glide_go_around { return lex("ready",true,"since",current_time). }
    if phase <> "go_around" or measured_vertical_speed < config_GA["established_climb_rate"] {
        return lex("ready",false,"since",-1).
    }
    if stable_since < 0 { set stable_since to current_time. }
    return lex("ready",current_time-stable_since >= config_GA["established_climb_time"],
        "since",stable_since).
}

function terminal_route_rejoin_team {
    parameter previous_route.
    // Rebuild all waypoints, turn choices, PID and energy samples from the
    // live state. Force a fresh circuit instead of re-entering the failed final.
    local rebuilt_route is terminal_route_init(true).
    set rebuilt_route["go_around_count"] to previous_route["go_around_count"].
    set rebuilt_route["go_around_reason"] to previous_route["go_around_reason"].
    set rebuilt_route["glide_rejoin"] to previous_route["go_around_glide"].
    set rebuilt_route["clean_energy_loss"] to previous_route["clean_energy_loss"].
    set rebuilt_route["laythe_circuit_start_lf"] to previous_route["laythe_circuit_start_lf"].
    flight_log_event("terminal_phase","from=go_around|to="+rebuilt_route["phase"]+
        "|reason=climb_established").
    local rejoin_geometry is terminal_route_geometry().
    flight_log_event("terminal_team_rejoin","reason=climb_established|runway="+Location+"_"+runway_nr+
        "|altitude="+round(ship:altitude-runway_altitude,1)+"|airspeed="+round(ship:airspeed,1)+
        "|vertical_speed="+round(ship:verticalspeed,2)+"|go_arounds="+rebuilt_route["go_around_count"]+
        "|go_around_reason="+rebuilt_route["go_around_reason"]+"|glide="+rebuilt_route["glide_rejoin"]+
        "|side="+rebuilt_route["side"]+"|alignment_error="+round(rebuilt_route["circuit_alignment_error"],1)+
        "|base_offset="+round(rebuilt_route["circuit_base_offset"],1)+
        "|downwind_fix_distance="+round(calcdistance_m(ship:geoposition,rebuilt_route["downwind_fix"]),1)+
        "|route_distance="+round(terminal_route_remaining_distance(rebuilt_route),1)+
        "|along_track="+round(rejoin_geometry["along_track"],1)+"|cross_track="+round(rejoin_geometry["cross_track"],1)+
        "|energy_height="+round(terminal_route_energy_height(),1)+
        "|liquid_fuel="+round(ship:liquidfuel,1)).
    return rebuilt_route.
}

function terminal_energy_throttle {
    parameter energy_margin, measured_speed, config_TR, speed_scale is 1.
    local propulsion_config is config_TR["Propulsion"].
    local energy_request is max(0,(-energy_margin-config_TR["low_energy_margin"])/
        max(propulsion_config["full_assist_energy_deficit"],1)).
    local speed_request is max(0,(propulsion_config["throttle_speed"]*speed_scale-measured_speed)*propulsion_config["speed_assist_gain"]).
    return lex("energy",energy_request,"speed",speed_request,
        "command",min(propulsion_config["maximum_throttle"],max(energy_request,speed_request))).
}

function terminal_scaled_assist {
    parameter assist, energy_scale, config_TR.
    // Scale the throttle the request asks for, not a deficit far beyond it.
    local energy_request is min(config_TR["Propulsion"]["maximum_throttle"],assist["energy"])*energy_scale.
    return lex("energy",energy_request,"speed",assist["speed"],
        "command",min(config_TR["Propulsion"]["maximum_throttle"],max(energy_request,assist["speed"]))).
}

// The circuit after a go-around starts low and far short of the energy its
// glide budget wants, so the energy assist runs at its limit. The circuit's
// descent turned that thrust into speed instead: 450-480 m/s, turns several
// kilometres wide, and on base the speed became height, so final began
// 600-950 m above the profile (simulator, KSC 09). The route target on base
// is the steep glideslope stretched over the whole remaining route, higher
// than the aircraft can descend from before final. Fly that circuit under
// power near approach speed against a path it can descend to the final fix:
// excess speed climbs up to the path, less the height base adds shedding
// speed; above it the energy assist stops and the circuit descends to it.
function terminal_powered_circuit_active {
    parameter route.
    if not route:haskey("go_around_count") or route["go_around_count"] < 1 { return false. }
    // After a gliding escape the circuit starts high: the glide budget, its airbrake and S-turns fly it.
    if route:haskey("glide_rejoin") and route["glide_rejoin"] and route["glide_active"] { return false. }
    if not AVES["TerminalRoute"]["GoAround"]["powered_rejoin"] { return false. }
    if route["phase"] = "final" or route["phase"] = "go_around" { return false. }
    return not body_profile_has("wheeled_circuit").
}

function terminal_powered_circuit_throttle_scale {
    parameter measured_speed, circuit_speed, config_GA.
    return max(0,min(1,1-(measured_speed-circuit_speed)/max(1,config_GA["circuit_speed_taper"]))).
}

// Largest bank of the circuit after a go-around at this height. A 50 degree turn 380 m up sank a
// 41 t craft to 45 m four times (flight 809, 6 t of cargo).
function terminal_low_circuit_bank {
    parameter commanded_bank, height_above_ground, config_TR.
    local config_GA is config_TR["GoAround"].
    local height_fraction is max(0,min(1,(height_above_ground-config_GA["circuit_low_height"])/
        max(1,config_GA["circuit_turn_height"]-config_GA["circuit_low_height"]))).
    local bank_limit is config_GA["circuit_low_bank"]+height_fraction*(config_TR["bank_max"]-config_GA["circuit_low_bank"]).
    return max(-bank_limit,min(bank_limit,commanded_bank)).
}

// Speed the engines hold on final, as a scale on the throttle speed. The glide lets the speed fall
// to its own floor, from which a heavy craft cannot arrest the steep final any more: at 41 t and
// 126 m/s instead of 133 the go-around became unavoidable (flight 809). Only while short of energy.
function terminal_final_speed_floor_scale {
    parameter glide_scale, mass_scale, energy_margin, final_distance, config_TR.
    local approach_config is config_TR["ApproachSpeed"].
    if energy_margin >= 0 or final_distance > approach_config["activation_distance"] { return glide_scale. }
    return max(glide_scale,(approach_config["target_speed"]*mass_scale-approach_config["thrust_margin"])/
        config_TR["Propulsion"]["throttle_speed"]).
}

// Highest altitude, at this route distance, from which the final fix is
// still reached at its ceiling descending no steeper than the gradient.
function terminal_powered_circuit_path {
    parameter remaining_distance, final_distance, final_ceiling, descent_gradient.
    return final_ceiling + max(0,remaining_distance-final_distance)*max(0,descent_gradient).
}

function terminal_powered_circuit_command {
    parameter measured_speed, circuit_speed, current_altitude, path_altitude, low_energy,
        reference_speed, body_gravity, descent_rate, config_GA.
    local throttle_scale is terminal_powered_circuit_throttle_scale(measured_speed,circuit_speed,config_GA).
    // Speed above the approach reference is height that base will add.
    local ceiling_altitude is path_altitude -
        max(0,measured_speed^2-reference_speed^2)/(2*max(0.1,body_gravity)).
    local ceiling_time is max(1,config_GA["circuit_ceiling_time"]).
    local climb_vs is 0.
    if low_energy and current_altitude < ceiling_altitude {
        set climb_vs to max(0,min(config_GA["circuit_climb_rate"],
            min((measured_speed-circuit_speed)*config_GA["circuit_climb_gain"],
                (ceiling_altitude-current_altitude)/ceiling_time))).
    }
    // Thrust cannot help once height and speed already reach the path.
    if current_altitude >= ceiling_altitude { set throttle_scale to 0. }
    local descent_vs is 0.
    if current_altitude > path_altitude {
        set descent_vs to max(-abs(descent_rate),(path_altitude-current_altitude)/ceiling_time).
    }
    return lex("throttle_scale",throttle_scale,"climb_vs",climb_vs,"descent_vs",descent_vs,
        "ceiling",ceiling_altitude,"path",path_altitude).
}

function terminal_powered_circuit_state {
    parameter route, remaining_distance, low_energy, config_TR.
    local speed_scale is terminal_mass_speed_scale(ship:mass,config_TR).
    local circuit_speed is config_TR["GoAround"]["circuit_speed"]*speed_scale.
    local reference_speed is config_TR["ApproachSpeed"]["target_speed"]*speed_scale.
    local final_distance is terminal_route_legs(route)["final"].
    local capture_distance is AVES["glideslope"]["preflare_start"].
    // The Laythe base ceiling: reach preflare from the final fix with a
    // quarter of the final sink authority in reserve.
    local final_ceiling is terminal_laythe_base_ceiling(final_distance,capture_distance,
        calculate_glideslope_alt(capture_distance),reference_speed,
        abs(config_TR["final_profile_min_vertical_speed"]),config_TR["FinalEnergyGate"]["capture_time_reserve"]).
    return terminal_powered_circuit_command(ship:airspeed,circuit_speed,ship:altitude,
        terminal_powered_circuit_path(remaining_distance,final_distance,final_ceiling,
            config_TR["downwind_descent_rate"]/max(1,circuit_speed)),
        low_energy,reference_speed,ship:body:mu/(ship:body:radius^2),config_TR["hold_descent_rate"],
        config_TR["GoAround"]).
}

function terminal_energy_loss_filter {
    parameter previous_loss, energy_change, travelled_distance, elapsed, eligible, energy_config.
    if not eligible or travelled_distance <= 0 or elapsed <= 0 { return previous_loss. }
    local observed_loss is -energy_change/travelled_distance.
    if observed_loss < energy_config["minimum_loss"] or observed_loss > energy_config["maximum_loss"] {
        return previous_loss.
    }
    local weight is elapsed/(energy_config["learning_time"]+elapsed).
    return previous_loss+(observed_loss-previous_loss)*weight.
}

function terminal_energy_brake_margin {
    parameter energy_margin, reserve_height, margin_rate, energy_config.
    return energy_margin-reserve_height+min(0,margin_rate)*energy_config["brake_lookahead"].
}

function terminal_route_energy_plan {
    parameter route, reference_speed, route_target is terminal_route_current_target(route),
        target_distance is calcdistance_m(ship:geoposition,route_target),
        route_distance is terminal_route_remaining_distance(route,route_target,target_distance),
        target_heading is heading_between(ship:geoposition,route_target),
        track_course is compass_for_prograde().
    local energy_config is AVES["TerminalRoute"]["EnergyPlan"].
    local clean_loss is route["clean_energy_loss"].
    local gravity_value is ship:body:mu/(ship:body:radius^2).
    local on_final is route["phase"] = "final".
    local final_leg_distance is route_distance.
    if not on_final { set final_leg_distance to terminal_route_legs(route)["final"]. }
    // The leg being flown uses the measured turn model when there is one. The
    // corners behind it use the planning bank, whose work is linear in angle.
    local turn_work is 0.
    local planned_angle is 0.
    local first_turn is route["turn_model_valid"].
    local previous_heading is track_course.
    if target_distance > 1 {
        local heading_change is normalized_heading_error(target_heading,previous_heading).
        if first_turn {
            set turn_work to terminal_aero_turn_work(heading_change,ship:airspeed,route["turn_model_rate"],
                route["turn_model_loss"],clean_loss,energy_config).
            set first_turn to false.
        } else { set planned_angle to min(180,abs(heading_change)). }
        set previous_heading to target_heading.
    }
    if not on_final {
        local fix_legs is terminal_route_later_turns(route,route_target).
        local entry_heading is fix_legs["entry_heading"].
        if entry_heading >= 0 {
            local heading_change is normalized_heading_error(entry_heading,previous_heading).
            if first_turn {
                set turn_work to terminal_aero_turn_work(heading_change,ship:airspeed,route["turn_model_rate"],
                    route["turn_model_loss"],clean_loss,energy_config).
            } else { set planned_angle to planned_angle+min(180,abs(heading_change)). }
            set planned_angle to planned_angle+fix_legs["later_turns"].
        }
    }
    if planned_angle > 0 {
        local planning_speed is max(reference_speed,min(ship:airspeed,energy_config["circuit_turn_speed"])).
        set turn_work to turn_work+planned_angle*
            terminal_energy_turn_work(1,planning_speed,gravity_value,clean_loss,energy_config).
    }
    return terminal_energy_budget(route_distance,final_leg_distance,
        calculate_glideslope_alt(min(route_distance,final_leg_distance))-runway_altitude,
        reference_speed,gravity_value,clean_loss,turn_work,energy_config).
}

// Learn only from uninterrupted clean, unpowered, nearly straight glides.
// Braking, powered recovery, gear drag and hard turns must not teach the
// planner that their extra losses are unavoidable on every remaining leg.
function terminal_route_measure_energy {
    parameter route.
    local energy_config is AVES["TerminalRoute"]["EnergyPlan"].
    local now_time is time:seconds.
    local elapsed is now_time-route["energy_sample_time"].
    local clean_sample is not brakes and not gear and ship:thrust < 0.1 and
        throttle < 0.01 and ship:airspeed >= 120 and ship:airspeed <= energy_config["learning_max_speed"] and
        abs(roll_for()) < 15 and abs(calc_aoa()) < 18.
    if not clean_sample {
        set route["energy_clean_since"] to now_time.
    }
    if elapsed >= energy_config["sample_interval"] {
        local now_energy is terminal_route_energy_height().
        local travelled_distance is calcdistance_m(route["energy_sample_position"],ship:geoposition).
        local eligible is clean_sample and now_time-route["energy_clean_since"] >=
            elapsed+energy_config["clean_settle_time"] and elapsed <= 5.
        set route["clean_energy_loss"] to terminal_energy_loss_filter(route["clean_energy_loss"],
            now_energy-route["energy_sample_height"],travelled_distance,elapsed,eligible,energy_config).
        set route["energy_sample_time"] to now_time.
        set route["energy_sample_height"] to now_energy.
        set route["energy_sample_position"] to ship:geoposition.
    }
}

function terminal_route_energy_height {
    // Specific kinetic energy expressed as an equivalent altitude in metres.
    local body_gravity is ship:body:mu / (ship:body:radius ^ 2).
    return ship:altitude - runway_altitude + (ship:airspeed ^ 2) / (2 * body_gravity).
}

// Express the aircraft position and direction in runway coordinates.  Positive
// along-track is on the approach side of the threshold; cross-track is signed.
// Compass heading of the centreline abeam this point. Near a pole the meridians
// converge, so it turns along the runway: 12 degrees over Kermundsen's 1.5 km,
// where a fixed heading stopped 5-9 m off centre (flights 485, 486).
function terminal_centreline_course {
    parameter runway_course, threshold_point, craft_point, course_config.
    // The Laythe circuit has its own correction and is not flown with this one.
    if body_profile_has("wheeled_circuit") or abs(threshold_point:lat) < course_config["polar_course_latitude"] { return runway_course. }
    return runway_course+normalized_heading_error(craft_point:lng,threshold_point:lng)*
        sin((craft_point:lat+threshold_point:lat)/2).
}

function terminal_route_geometry {
    local distance is calcdistance_m(runway_start,ship:geoposition).
    local outward_heading is runway_heading + 180.
    local course_at_ship is runway_heading.
    local bearing_from_threshold is heading_between(runway_start,ship:geoposition).
    local bearing_error is normalized_heading_error(bearing_from_threshold,outward_heading).
    local along_track is distance * cos(bearing_error).
    if body_profile_has("wheeled_circuit") and along_track > 25 {
        // The inbound course on this near-polar runway changes along the
        // extended centerline. Compare ground track with the local course.
        local course_reference is get_geoposition_along_heading(runway_start,outward_heading,along_track).
        set course_at_ship to heading_between(course_reference,runway_start).
    }
    else {
        set course_at_ship to terminal_centreline_course(runway_heading,runway_start,ship:geoposition,AVES["TerminalRoute"]).
    }
    return lex(
        "distance",distance,
        "along_track",along_track,
        "cross_track",distance * sin(bearing_error),
        "bearing_error",bearing_error,
        "heading_error",normalized_heading_error(course_at_ship,compass_for_prograde()),
        "altitude",ship:altitude - runway_altitude
    ).
}

function terminal_route_waypoint_captured {
    parameter route, target_distance.
    local geometry_config is AVES["TerminalRoute"]["Geometry"].
    local closest_distance is min(route["closest_target_distance"],target_distance).
    set route["closest_target_distance"] to closest_distance.
    return target_distance < geometry_config["waypoint_capture_distance"] or
        (closest_distance < geometry_config["overshoot_eligible_distance"] and
         target_distance > closest_distance + geometry_config["waypoint_overshoot_distance"]).
}

// Convert the remaining altitude and distance to the preflare intercept into
// a high-speed final command.  This remains pure guidance mathematics so the
// real KerboScript implementation is exercised directly by offline tests.
function calculate_high_energy_final_command {
    parameter altitude_above_runway.
    parameter remaining_distance.
    parameter horizontal_closure_speed.
    parameter aim_altitude_above_runway.
    parameter high_energy_config.

    local distance_to_aim is max(
        remaining_distance-high_energy_config["aim_distance"],1
    ).
    local time_to_aim is max(
        distance_to_aim/max(horizontal_closure_speed,1),
        high_energy_config["minimum_time_to_aim"]
    ).
    local desired_vertical_speed is
        (aim_altitude_above_runway-altitude_above_runway)/time_to_aim.
    return lex(
        "desired_vertical_speed",desired_vertical_speed,
        "time_to_aim",time_to_aim,
        "distance_to_aim",distance_to_aim
    ).
}

// One policy for terminal, landing-commit and committed-flare escapes.
// Suppressed requests are logged once per reason, not on every flight tick.
// LF the engines can still burn; see fuel_feed_update for what they cannot draw.
function engine_usable_lf {
    if not (defined fuel_feed) { return ship:liquidfuel. }
    return max(0,ship:liquidfuel-fuel_feed["stranded"]).
}

function terminal_route_go_around_allowed {
    parameter route, reason, lost_final is false.
    local enabled is AVES["TerminalRoute"]["GoAround"]["enabled"].
    // A go-around needs thrust. Flights 458 and 485 broke off final with empty
    // tanks; without engines, the approach being flown is the only one left.
    local powered is false.
    if enabled { set powered to ship:liquidfuel >= 1 and terminal_route_healthy_rapier_count() > 0. }
    // Nor can it be finished on the last fuel: flight 809 broke off a usable final with 64 LF and
    // crashed on the circuit. Continuing keeps the engines for the sink arrest on this final.
    // Only where the engines breathe air; Duna's circuits have not been measured.
    local required_lf is 0.
    if body_breathable() {
        set required_lf to AVES["TerminalRoute"]["GoAround"]["circuit_lf_per_tonne"]*ship:mass*elevon_limit["speed_scale"]^2.
        // A final too far to the side to reach the runway cannot be continued: flight 909 was refused
        // with 270 of 307 LF, circled low over the airfield and hit the ground.
        if lost_final { set required_lf to required_lf*AVES["TerminalRoute"]["GoAround"]["lost_final_fuel_fraction"]. }
    }
    local fuelled is engine_usable_lf() >= required_lf.
    if enabled and powered and fuelled {
        set route["go_around_suppressed_reason"] to "".
        return true.
    }
    if not route:haskey("go_around_suppressed_reason") {
        set route["go_around_suppressed_reason"] to "".
    }
    if route["go_around_suppressed_reason"] <> reason {
        local cause is "disabled".
        if enabled { set cause to "no_thrust". }
        if enabled and powered { set cause to "fuel". }
        flight_log_event("terminal_go_around_suppressed","reason="+reason+"|enabled="+enabled+
            "|cause="+cause+"|lf="+round(engine_usable_lf(),1)+"|required_lf="+round(required_lf,1)).
        set route["go_around_suppressed_reason"] to reason.
    }
    return false.
}

function terminal_laythe_retry_allowed {
    parameter route, retry_reason.
    if not body_profile_has("wheeled_circuit") { return true. }

    // The previous Laythe retry spent about 136 LF before reaching base.
    // Use that as a floor and retain fuel for final and flare. Consumption
    // on this approach can raise the estimate as conditions change.
    local available_lf is ship:liquidfuel.
    local circuit_used_lf is max(0,route["laythe_circuit_start_lf"]-available_lf).
    local required_lf is max(140,circuit_used_lf)+35.
    local retry_allowed is available_lf >= required_lf.
    flight_log_event("laythe_retry_fuel","reason="+retry_reason+
        "|phase="+route["phase"]+"|available_lf="+round(available_lf,1)+
        "|required_lf="+round(required_lf,1)+"|circuit_used_lf="+round(circuit_used_lf,1)+
        "|reserve_lf=35|allowed="+retry_allowed).
    if retry_allowed {
        set route["laythe_circuit_start_lf"] to available_lf.
    } else {
        set route["laythe_handoff"] to "laythe_fuel_handoff".
    }
    return retry_allowed.
}

function terminal_route_park {
    // Stop the automatic DAP from rearming airborne protection when the
    // launcher resumes after rollout. The pilot can still taxi afterward.
    local previous_pilot_throttle is ship:control:pilotmainthrottle.
    set ship:control:pilotmainthrottle to 0.
    set dap["envelope"]["min_throttle"] to 0.
    dap:set_off().
    brakes on.
    flight_log_event("runway_parked","dap="+dap["dap_mode"]+
        "|previous_pilot_throttle="+round(previous_pilot_throttle,3)+
        "|pilot_throttle="+round(ship:control:pilotmainthrottle,3)+
        "|wheel_brakes="+brakes+"|ground_speed="+round(ship:groundspeed,2)).
}

// Where to begin the turn onto the centreline when the craft comes back towards the final fix. sweep is the
// turn from its course to the runway course, counted through the runway's side: 90 crosses the centreline
// square, 180 flies away from the runway. Flown as a circle of turn_radius it must end rollout_distance out.
// lateral is measured from the centreline to the craft's own side, along outward from the threshold.
function terminal_base_lead_point {
    parameter sweep, turn_radius, capture_distance, rollout_distance.
    // Base ends capture_distance before the point, so the point lies that much further along the course.
    return lex(
        "along",rollout_distance+turn_radius*sin(sweep)-capture_distance*cos(sweep),
        "lateral",turn_radius*(1-cos(sweep))-capture_distance*sin(sweep)
    ).
}

// A heavy craft arrives at 230-250 m/s and needs up to 8 km across for that turn. Aimed at the centreline
// itself it passed it by 5-7 km and lost the first final (flights 909, 911, 912, 913). Lighter craft are slow
// and high enough to come back and keep the flown route. Moves the base fix once per base leg.
function terminal_base_lead_update {
    parameter route, geometry, speed_scale, reference_speed, track_course.
    local lead_config is AVES["TerminalRoute"]["BaseLead"].
    if route["phase"] <> "base" { set route["base_lead_set"] to false. return false. }
    if route["base_lead_set"] or speed_scale < lead_config["speed_scale"] or
       body_profile_has("wheeled_circuit") or not body_breathable() { return false. }
    local ship_side is 1.
    local ship_offset is 90.
    if geometry["cross_track"] > 0 { set ship_side to -1. set ship_offset to -90. }
    local fix_course is terminal_centreline_course(runway_heading,runway_start,route["final_fix"],AVES["TerminalRoute"]).
    local fix_bearing is heading_between(ship:geoposition,route["base_fix"]).
    // Only on the way back, once the craft points at the fix.
    if abs(normalized_heading_error(fix_bearing,fix_course)) < lead_config["minimum_turn"] or
       abs(normalized_heading_error(fix_bearing,track_course)) > lead_config["maximum_track_error"] or
       calcdistance_m(ship:geoposition,route["base_fix"]) < lead_config["minimum_distance"] { return false. }
    local turn_speed is min(ship:velocity:surface:mag,reference_speed*lead_config["turn_speed_ratio"]).
    local turn_radius is turn_speed^2/(ship:body:mu/ship:body:radius^2*tan(lead_config["turn_bank"])).
    local capture_distance is AVES["TerminalRoute"]["Geometry"]["waypoint_capture_distance"].
    local lead_fix is route["base_fix"].
    local sweep is 0.
    local lead_point is lex("along",0,"lateral",0).
    local pass is 0.
    until pass = 4 {
        // The course to the point and the point depend on each other.
        set sweep to max(lead_config["minimum_turn"],min(200,
            180-ship_side*normalized_heading_error(heading_between(ship:geoposition,lead_fix),fix_course+180))).
        set lead_point to terminal_base_lead_point(sweep,turn_radius,capture_distance,lead_config["rollout_distance"]).
        set lead_fix to get_geoposition_along_heading(
            get_geoposition_along_heading(runway_start,runway_heading+180,lead_point["along"]),
            fix_course+ship_offset,lead_point["lateral"]).
        set pass to pass+1.
    }
    set route["base_lead_set"] to true.
    set route["base_fix"] to lead_fix.
    set route["closest_target_distance"] to 999999999.
    terminal_route_legs_reset(route).
    flight_log_event("terminal_base_lead","along="+round(lead_point["along"])+"|lateral="+round(-ship_side*lead_point["lateral"])+
        "|sweep="+round(sweep,1)+"|turn_radius="+round(turn_radius)+"|turn_speed="+round(turn_speed,1)+
        "|airspeed="+round(ship:airspeed,1)+"|altitude="+round(geometry["altitude"])+
        "|along_track="+round(geometry["along_track"])+"|cross_track="+round(geometry["cross_track"])+
        "|speed_scale="+round(speed_scale,3)+"|lf="+round(ship:liquidfuel,1)).
    return true.
}

function terminal_route_change_phase {
    parameter route, new_phase.
    if route["phase"] <> new_phase {
        flight_log_event("terminal_phase","from=" + route["phase"] + "|to=" + new_phase).
    }
    set route["phase"] to new_phase.
    if new_phase <> "base" { set route["laythe_localizer_active"] to false. }
    set route["last_phase_change_time"] to time:seconds.
    set route["closest_target_distance"] to 999999999.
    if new_phase = "go_around" {
        set route["go_around_climb_since"] to -1.
        // Landing/flare escapes can call fly() before the next route update.
        // Arm full power immediately instead of inheriting the final's cap.
        set route["recovery_throttle_floor"] to terminal_recovery_throttle_floor("go_around",false,AVES["TerminalRoute"],
            route:haskey("go_around_glide") and route["go_around_glide"]).
        set route["propulsion_throttle"] to route["recovery_throttle_floor"].
    }
}

// The strict approach-capture test is shared by the landing handoff and GPWS.
// It uses fresh runway geometry, so a control tick cannot inherit a stale
// "final" route state after the aircraft has already left the localizer or
// glideslope.
function terminal_route_final_approach_capture {
    parameter route, minimum_vertical_speed is AVES["TerminalRoute"]["LandingCommit"]["minimum_vertical_speed"], maximum_vertical_speed is AVES["TerminalRoute"]["LandingCommit"]["maximum_vertical_speed"], minimum_glideslope_error is -AVES["TerminalRoute"]["LandingCommit"]["maximum_glideslope_error"], maximum_glideslope_error is AVES["TerminalRoute"]["LandingCommit"]["maximum_glideslope_error"], use_upper_glideslope_limit is true, maximum_cross_track is -1, maximum_speed is AVES["TerminalRoute"]["LandingCommit"]["maximum_speed"].
    local config_TR is AVES["TerminalRoute"].
    local commit_gate is config_TR["LandingCommit"].
    local speed_scale is terminal_mass_speed_scale(ship:mass,config_TR).
    if maximum_cross_track < 0 { set maximum_cross_track to commit_gate["maximum_cross_track"]. }
    local geometry is terminal_route_geometry().
    local glideslope_altitude is calculate_glideslope_alt(geometry["distance"]).
    local glideslope_error is ship:altitude - glideslope_altitude.
    local glideslope_captured is glideslope_error >= minimum_glideslope_error.
    if use_upper_glideslope_limit {
        set glideslope_captured to glideslope_captured and glideslope_error <= maximum_glideslope_error.
    }
    local captured is route["phase"] = "final" and
        abs(geometry["cross_track"]) <= maximum_cross_track and
        abs(geometry["heading_error"]) <= commit_gate["maximum_heading_error"] and
        glideslope_captured and
        ship:verticalspeed >= minimum_vertical_speed and
        ship:verticalspeed <= maximum_vertical_speed and
        ship:airspeed >= commit_gate["minimum_speed"]*speed_scale and
        ship:airspeed <= maximum_speed*speed_scale and
        abs(roll_for()) <= commit_gate["maximum_bank"] and
        geometry["along_track"] > commit_gate["minimum_along_track"].
    return lex("captured",captured,"glideslope_error",glideslope_error).
}

// This is intentionally a single-sample check. The normal LandingGate has
// already held the approach stable for its configured time before this is
// called; this check decides whether to commit to landing or fly the go-around.
// Pure acceptance test. Geometry alone cannot authorize a preflare handoff:
// FAR must show enough height to reach the shallow sink before final flare.
function terminal_preflare_commit_decision {
    parameter sample, config_TR.
    local commit_config is config_TR["PreflareCommit"].
    local landing_commit is config_TR["LandingCommit"].
    return sample["phase"] = "final" and sample["region"] = "preflare" and
        not sample["high_energy"] and not sample["contact"] and not sample["terrain_pullup"] and sample["gear"] and
        sample["distance"] <= commit_config["distance"] and sample["along_track"] > 0 and
        sample["height"] >= commit_config["minimum_height"] and sample["height"] <= commit_config["maximum_height"] and
        abs(sample["profile_error"]) <= commit_config["maximum_glideslope_error"] and
        abs(sample["cross_track"]) <= commit_config["maximum_cross_track"] and
        abs(sample["heading_error"]) <= commit_config["maximum_heading_error"] and
        abs(sample["bank"]) <= commit_config["maximum_bank"] and
        sample["speed"] >= landing_commit["minimum_speed"]*sample["speed_scale"] and
        sample["speed"] <= landing_commit["maximum_speed"]*sample["speed_scale"] and
        sample["vertical_speed"] >= commit_config["minimum_vertical_speed"] and
        sample["vertical_speed"] <= commit_config["maximum_vertical_speed"] and
        sample["far_valid"] and sample["far_age"] >= 0 and sample["far_age"] <= commit_config["maximum_far_age"] and
        sample["exit_margin"] >= commit_config["minimum_exit_margin"].
}

// Why the preflare ahead cannot be flown from here, or "" if it can. Unlike the
// commit it accepts an aircraft still converging on the centreline: the sink
// protections must not call a normal steep final unsafe for its cross-track.
// Being above the path is no sink hazard; sinking faster than the path is.
// Below minimum height an uncommitted final gets no more credit and goes around.
function terminal_preflare_sound_reason {
    parameter sample, config_TR.
    local sound_config is config_TR["PreflareSound"].
    local landing_commit is config_TR["LandingCommit"].
    if sample["phase"] <> "final" or sample["contact"] or sample["high_energy"] or
       sample["distance"] > sound_config["distance"] or sample["along_track"] <= 0 { return "not_on_preflare_final". }
    if sample["height"] < sound_config["minimum_height"] { return "height". }
    if not sample["far_valid"] or sample["far_age"] < 0 or
       sample["far_age"] > config_TR["PreflareCommit"]["maximum_far_age"] { return "no_fresh_force". }
    if sample["exit_margin"] < sound_config["minimum_exit_margin"] { return "exit_margin". }
    if sample["profile_error"] > config_TR["PreflareCommit"]["maximum_glideslope_error"] { return "below_profile". }
    if sample["path_vs"]-sample["vertical_speed"] > config_TR["GoAround"]["vertical_tracking_error"] { return "excess_sink". }
    if sample["speed"] < landing_commit["minimum_speed"]*sample["speed_scale"] or
       sample["speed"] > landing_commit["maximum_speed"]*sample["speed_scale"] { return "speed". }
    if abs(sample["bank"]) > sound_config["maximum_bank"] { return "bank". }
    if abs(sample["cross_track"]) > sound_config["maximum_cross_track"] or
       abs(sample["heading_error"]) > sound_config["maximum_heading_error"] or
       abs(sample["gate_cross_track"]) > landing_commit["maximum_cross_track"] { return "not_converging". }
    return "".
}

function terminal_route_preflare_commit_check {
    parameter route, geometry is terminal_route_geometry().
    local config_TR is AVES["TerminalRoute"].
    local profile is calculate_glideslope_profile(geometry["distance"]).
    local clearance is terminal_route_surface_clearance(ship:altitude,runway_altitude,ship:geoposition:terrainheight).
    local closure_speed is sqrt(max(0,ship:velocity:surface:mag^2-ship:verticalspeed^2))*max(0,cos(geometry["heading_error"])).
    local target_vs is -max(closure_speed,config_TR["time_to_go_min_speed"])*AVES["glideslope"]["angle2"].
    local available_acceleration is 0.
    local raw_acceleration is 0.
    if route["pullup_far_valid"] {
        local gravity_value is ship:body:mu/(ship:body:radius+ship:altitude)^2.
        local capability is terminal_pullup_acceleration(route["pullup_far_lift"],ship:mass,
            gravity_value,ship:velocity:surface:mag,ship:verticalspeed,roll_for(),config_TR["PreflarePrediction"]).
        set available_acceleration to capability["usable"].
        set raw_acceleration to capability["raw"].
    }
    local arrest is terminal_sink_arrest_prediction(ship:verticalspeed,target_vs,closure_speed,
        ship:mass,ship:airspeed,config_TR,available_acceleration).
    local exit_margin is clearance-arrest["absolute_arrest_height"]-AVES["Landing"]["flare_start_altitude"].
    local terrain_pullup is false.
    if defined dap and dap:haskey("envelope") {
        if dap["envelope"]:haskey("terrain_state") {
            set terrain_pullup to dap["envelope"]["terrain_state"] = "pullup".
        }
    }
    local sample is lex("phase",route["phase"],"region",profile["region"],
        "high_energy",route["high_energy_final_active"],"contact",ship:status = "LANDED" or ship:status = "SPLASHED",
        "terrain_pullup",terrain_pullup,"gear",gear,"distance",geometry["distance"],"along_track",geometry["along_track"],
        "height",geometry["altitude"],"profile_error",profile["altitude"]-ship:altitude,
        "cross_track",geometry["cross_track"],"heading_error",geometry["heading_error"],"bank",roll_for(),
        "speed",ship:airspeed,"speed_scale",terminal_mass_speed_scale(ship:mass,config_TR),
        "vertical_speed",ship:verticalspeed,"far_valid",route["pullup_far_valid"],
        "far_age",time:seconds-route["pullup_far_time"],"exit_margin",exit_margin,
        "path_vs",-max(closure_speed,config_TR["time_to_go_min_speed"])*profile["gradient"],
        "gate_cross_track",geometry["cross_track"]+max(0,geometry["along_track"]-config_TR["LandingGate"]["distance"])*
            tan(max(-60,min(60,geometry["heading_error"])))).
    return lex("sound_reason",terminal_preflare_sound_reason(sample,config_TR),
        "gate_cross_track",sample["gate_cross_track"],"stable",terminal_preflare_commit_decision(sample,config_TR),
        "glideslope_error",ship:altitude-profile["altitude"],"exit_margin",exit_margin,
        "arrest_height",arrest["absolute_arrest_height"],"target_vertical_speed",target_vs,
        "usable_acceleration",available_acceleration,"raw_acceleration",raw_acceleration,
        "clearance",clearance,"closure_speed",closure_speed).
}

// Start from the established preflare sink. Height progress uses a smooth
// curve, and the prior request prevents a rising/bouncing craft from undoing
// flare progress. Crossing 35 m must never ask for a steeper descent.
function terminal_landing_flare_command {
    parameter runway_height, entry_vs, previous_vs, landing_config.
    local fraction is max(0,min(1,(landing_config["flare_start_altitude"]-runway_height)/
        max(1,landing_config["flare_start_altitude"]-landing_config["touchdown_altitude"]))).
    local blend_fraction is fraction^2*(3-2*fraction).
    local initial_vs is max(entry_vs,landing_config["approach_vertical_speed"]).
    set initial_vs to min(initial_vs,landing_config["touchdown_vertical_speed"]).
    local desired_vs is initial_vs+
        (landing_config["touchdown_vertical_speed"]-initial_vs)*blend_fraction.
    if previous_vs < 0 { set desired_vs to max(previous_vs,desired_vs). }
    return lex("desired_vs",desired_vs,"fraction",fraction).
}

// The corridor supplies a minimum vertical speed before the threshold.
// Position guidance is diagnostic during flare: forcing touchdown at its
// aimpoint must not cancel the height-based reduction in sink rate.
function terminal_landing_descent_command {
    parameter flare_vs, corridor_floor.
    return max(flare_vs,corridor_floor).
}

// Height of the lowest wheel over the surface below, from the radar height and the places of the gear
// legs. alt:radar and ship:altitude belong to the root part, 13.5 m ahead of the centre of mass: with the
// nose 9 degrees up they read 2.1 m more than the centre of mass has (flights 986 to 988).
// -99 when no leg of a known length is aboard.
function terminal_landing_wheel_clearance {
    parameter radar_height, gear_legs, up_vector, top_vector.
    local lowest is 99.
    for gear_leg in gear_legs {
        set lowest to min(lowest,vdot(up_vector,gear_leg["part"]:position-ship:rootpart:position-top_vector*gear_leg["length"])).
    }
    if lowest = 99 { return -99. }
    return radar_height+lowest.
}

function terminal_landing_gear_legs {
    parameter landing_config.
    local gear_legs is list().
    for leg_name in landing_config["gear_leg_length"]:keys {
        for gear_part in ship:partsnamed(leg_name) {
            gear_legs:add(lex("part",gear_part,"length",landing_config["gear_leg_length"][leg_name])).
        }
    }
    return gear_legs.
}

// One steady deceleration from the start of the flare to the contact: the sink follows from the height
// that is left. Holding the sink and braking late set off swings of several m/s (flights 986 to 1000).
// Never less deceleration than the height allows, never more than FAR gives.
function terminal_landing_runway_flare {
    parameter along_track, runway_height, closure_speed, runway_length,
        remaining_delay, available_acceleration, landing_config, entry_sink_limit is 0, wheel_clearance is -99.
    local aim_distance is min(landing_config["runway_touchdown_distance"],runway_length*0.3).
    local contact_sink is landing_config["runway_touchdown_sink"].
    local wheel_height is landing_config["runway_wheel_height"].
    local height_to_contact is max(0,runway_height-wheel_height).
    if wheel_clearance > -99 { set height_to_contact to max(0,wheel_clearance). }
    local entry_sink is landing_config["runway_flare_maximum_sink"].
    if entry_sink_limit > 0 { set entry_sink to max(contact_sink,min(entry_sink,entry_sink_limit)). }
    local wanted_acceleration is landing_config["runway_round_out_acceleration"].
    if runway_length < landing_config["runway_round_out_length"] {
        set wanted_acceleration to landing_config["runway_flare_acceleration"].
    }
    set wanted_acceleration to max(wanted_acceleration,(entry_sink^2-contact_sink^2)/
        (2*max(1,landing_config["flare_start_altitude"]-wheel_height))).
    local flare_acceleration is max(0.1,min(available_acceleration,wanted_acceleration)).
    local planned_sink is sqrt(contact_sink^2+2*flare_acceleration*height_to_contact).
    return lex("desired_vs",-min(entry_sink,planned_sink),"aim_distance",aim_distance,
        "time_to_contact",max(1,(along_track+aim_distance)/max(20,closure_speed)),
        "safe_sink",planned_sink,"flare_acceleration",flare_acceleration).
}

// Confirmed contact owns rollout even during a bounce. Lower the nose at a
// bounded rate instead of chasing suspension/rebound vertical speed.
function terminal_landing_rollout_pitch {
    parameter previous_pitch, sample_dt, landing_config.
    local target_pitch is landing_config["rollout_pitch"].
    return max(target_pitch,previous_pitch-landing_config["rollout_pitch_rate"]*max(0,min(1,sample_dt))).
}

// Signed along-track is positive BEFORE the threshold. Keep this geometry
// through flare: height alone must never authorize a touchdown short of it.
// Pure law; force/delay inputs come from the existing live FAR arrest model.
function terminal_landing_corridor_command {
    parameter along_track, runway_height, measured_vs, closure_speed,
        response_delay, vertical_acceleration, landing_config, glideslope_config.
    local reference_height is max(landing_config["touchdown_altitude"],
        (glideslope_config["shallow_aimpoint"]+max(0,along_track))*glideslope_config["angle2"]).
    local corridor_vs is -max(0,closure_speed)*glideslope_config["angle2"]+
        (reference_height-runway_height)*landing_config["corridor_height_gain"].
    set corridor_vs to min(landing_config["maximum_flare_climb"],corridor_vs).
    local time_to_touchdown is max(1,(along_track+glideslope_config["shallow_aimpoint"])/max(20,closure_speed)).
    local position_vs is max(landing_config["approach_vertical_speed"],
        min(landing_config["touchdown_vertical_speed"],
            (landing_config["touchdown_altitude"]-runway_height)/time_to_touchdown)).
    local sink_speed is max(0,-measured_vs).
    local arrest_loss is sink_speed*response_delay+sink_speed^2/(2*max(0.1,vertical_acceleration)).
    local touchdown_loss is sink_speed*response_delay+
        max(0,sink_speed^2-2.5^2)/(2*max(0.1,vertical_acceleration)).
    local clearance_margin is runway_height-touchdown_loss-landing_config["runway_contact_height"].
    // Once over the runway, a normal touchdown sink is permitted. Before it,
    // require the ability to arrest above the minimum gear clearance. The
    // higher reference height supplies a tracking buffer, not an abort floor.
    if along_track > 0 {
        set clearance_margin to runway_height-arrest_loss-landing_config["touchdown_altitude"].
    }
    local unsafe is clearance_margin < 0 and
        (along_track > 0 or measured_vs < -2.5).
    return lex("desired_vs",corridor_vs,"position_vs",position_vs,"reference_height",reference_height,
        "clearance_margin",clearance_margin,"unsafe",unsafe).
}

// Called during flare as well as before touchdown. No logger participates in
// the prediction; telemetry only observes the already-computed result.
function terminal_landing_minimum_speed {
    parameter along_track, cross_track, runway_height, runway_length, speed_scale,
        landing_config, commit_config.
    local speed_floor is commit_config["minimum_speed"].
    if along_track <= 0 and along_track >= -runway_length and runway_length > 0 and
       runway_height >= 0 and runway_height <= landing_config["touchdown_speed_gate_height"] and
       abs(cross_track) <= landing_config["touchdown_speed_gate_cross_track"] {
        set speed_floor to min(speed_floor,landing_config["touchdown_minimum_speed"]).
    }
    return speed_floor*speed_scale.
}

function terminal_landing_flare_guidance {
    parameter route.
    local config_TR is AVES["TerminalRoute"].
    local landing_config is AVES["Landing"].
    local geometry is terminal_route_geometry().
    terminal_route_refresh_pullup_force(route,config_TR["PreflarePrediction"],true).
    local check is terminal_route_preflare_commit_check(route,geometry).
    // An ongoing, progressively shallower flare has already spent its
    // actuator response delay. Tracking close to the last request must not
    // restart that delay on every small error (flight 495).
    local arrest_requested is route["landing_flare_entry_vs"] < 0 and
        route["landing_last_desired_vs"] > route["landing_flare_entry_vs"]+0.25.
    local request_steepened is route["landing_arrest_request_vs"] < 0 and
        route["landing_last_desired_vs"] < route["landing_arrest_request_vs"]-0.25.
    if not arrest_requested or request_steepened {
        if route["landing_corridor_since"] >= 0 {
            flight_log_event("landing_arrest_response","phase=reset|steepened="+request_steepened).
        }
        set route["landing_corridor_since"] to -1.
    } else if route["landing_corridor_since"] < 0 {
        set route["landing_corridor_since"] to time:seconds.
        flight_log_event("landing_arrest_response","phase=start|entry_vs="+
            round(route["landing_flare_entry_vs"],2)+"|requested_vs="+round(route["landing_last_desired_vs"],2)).
    }
    set route["landing_arrest_request_vs"] to route["landing_last_desired_vs"].
    local response_credit is 0.
    if route["landing_corridor_since"] >= 0 { set response_credit to time:seconds-route["landing_corridor_since"]. }
    local runway_length is calcdistance_m(runway_start,runway_end).
    local arrest_target_vs is 0.
    if geometry["along_track"] <= 0 and geometry["along_track"] >= -runway_length and
       abs(geometry["cross_track"]) <= landing_config["touchdown_speed_gate_cross_track"] {
        set arrest_target_vs to -landing_config["runway_touchdown_sink"].
    }
    local arrest is terminal_sink_arrest_prediction(ship:verticalspeed,arrest_target_vs,check["closure_speed"],
        ship:mass,ship:airspeed,config_TR,check["usable_acceleration"],
        response_credit).
    local corridor is terminal_landing_corridor_command(geometry["along_track"],geometry["altitude"],
        ship:verticalspeed,check["closure_speed"],arrest["response_delay"],arrest["vertical_deceleration"],
        landing_config,AVES["glideslope"]).
    local entry_sink_limit is max(0,-ship:verticalspeed).
    if route["landing_flare_entry_vs"] < 0 { set entry_sink_limit to -route["landing_flare_entry_vs"]. }
    // The radar height counts only over the runway itself.
    local wheel_clearance is -99.
    if geometry["along_track"] <= 0 and geometry["along_track"] >= -runway_length and
       abs(geometry["cross_track"]) <= landing_config["pavement_half_width"] {
        if not route:haskey("landing_gear_legs") { set route["landing_gear_legs"] to terminal_landing_gear_legs(landing_config). }
        set wheel_clearance to terminal_landing_wheel_clearance(alt:radar,route["landing_gear_legs"],
            ship:up:vector,ship:facing:topvector).
    }
    local runway_flare is terminal_landing_runway_flare(geometry["along_track"],geometry["altitude"],
        check["closure_speed"],runway_length,arrest["response_delay"],check["usable_acceleration"],landing_config,entry_sink_limit,
        wheel_clearance).
    set terminal_route_debug["wheel_clearance"] to wheel_clearance.
    // Surface clearance can be smaller than runway-relative height on an
    // uneven approach. Neither reference may conceal an arrest shortfall.
    set corridor["clearance_margin"] to min(corridor["clearance_margin"],
        check["clearance"]-arrest["absolute_arrest_height"]-landing_config["runway_contact_height"]).
    if corridor["clearance_margin"] < 0 and (geometry["along_track"] > 0 or ship:verticalspeed < -2.5) {
        set corridor["unsafe"] to true.
    }
    local far_age is time:seconds-route["pullup_far_time"].
    set terminal_route_debug["pullup_far_valid"] to route["pullup_far_valid"].
    set terminal_route_debug["pullup_far_age"] to far_age.
    set terminal_route_debug["pullup_far_lift"] to route["pullup_far_lift"].
    set terminal_route_debug["pullup_far_accel"] to check["usable_acceleration"].
    set terminal_route_debug["along_track"] to geometry["along_track"].
    set terminal_route_debug["cross_track"] to geometry["cross_track"].
    set terminal_route_debug["runway_heading_error"] to geometry["heading_error"].
    local live_profile is calculate_glideslope_profile(max(0,geometry["along_track"])).
    set terminal_route_debug["profile_region"] to live_profile["region"].
    set terminal_route_debug["profile_altitude"] to live_profile["altitude"].
    set terminal_route_debug["profile_gradient"] to live_profile["gradient"].
    set terminal_route_debug["profile_error"] to live_profile["altitude"]-ship:altitude.
    local fresh_force is route["pullup_far_valid"] and far_age >= 0 and
        far_age <= config_TR["PreflareCommit"]["maximum_far_age"].
    local escape_reason is "".
    if corridor["unsafe"] { set escape_reason to "flare_clearance". }
    if geometry["along_track"] > 0 and
       time:seconds-route["landing_corridor_since"] >= config_TR["PreflarePrediction"]["response_delay_seconds"] and
       route["landing_last_desired_vs"]-ship:verticalspeed > landing_config["maximum_flare_sink_error"] and
       corridor["reference_height"]-geometry["altitude"] > landing_config["maximum_flare_height_deficit"] {
        set escape_reason to "flare_sink_tracking".
    }
    if not fresh_force { set escape_reason to "flare_force_stale". }
    if abs(geometry["cross_track"]) > 150 or abs(geometry["heading_error"]) > 15 or
       abs(roll_for()) > config_TR["PreflareCommit"]["escape_bank"] {
        set escape_reason to "flare_alignment".
    }
    local landing_speed_scale is terminal_mass_speed_scale(ship:mass,config_TR).
    local minimum_landing_speed is terminal_landing_minimum_speed(geometry["along_track"],
        geometry["cross_track"],geometry["altitude"],calcdistance_m(runway_start,runway_end),
        landing_speed_scale,landing_config,config_TR["LandingCommit"]).
    local touchdown_speed_gate is minimum_landing_speed < config_TR["LandingCommit"]["minimum_speed"]*landing_speed_scale.
    if touchdown_speed_gate <> route["landing_speed_gate_active"] {
        flight_log_event("landing_speed_gate","touchdown="+touchdown_speed_gate+
            "|minimum_speed="+round(minimum_landing_speed,2)+"|airspeed="+round(ship:airspeed,2)+
            "|height="+round(geometry["altitude"],2)+"|along_track="+round(geometry["along_track"],1)+
            "|cross_track="+round(geometry["cross_track"],1)).
        set route["landing_speed_gate_active"] to touchdown_speed_gate.
    }
    if ship:airspeed < minimum_landing_speed {
        set escape_reason to "flare_low_airspeed".
    }
    if geometry["along_track"] < -max(0,runway_length-landing_config["minimum_rollout_distance"]) {
        set escape_reason to "flare_touchdown_zone_missed".
    }
    set terminal_route_debug["flare_corridor_active"] to geometry["along_track"] > 0.
    set terminal_route_debug["flare_reference_height"] to corridor["reference_height"].
    set terminal_route_debug["flare_corridor_vs"] to corridor["desired_vs"].
    set terminal_route_debug["flare_position_vs"] to corridor["position_vs"].
    set terminal_route_debug["flare_clearance_margin"] to corridor["clearance_margin"].
    set terminal_route_debug["landing_pullup_response_delay"] to arrest["response_delay"].
    set terminal_route_debug["landing_pullup_margin"] to corridor["clearance_margin"].
    return lex("desired_vs",corridor["desired_vs"],"position_vs",corridor["position_vs"],"unsafe",escape_reason <> "",
        "runway_flare_vs",runway_flare["desired_vs"],"touchdown_aim",runway_flare["aim_distance"],
        "touchdown_time",runway_flare["time_to_contact"],"safe_sink",runway_flare["safe_sink"],
        "flare_acceleration",runway_flare["flare_acceleration"],
        "escape_reason",escape_reason,"pullup_margin",corridor["clearance_margin"],
        "response_delay",arrest["response_delay"],
        "profile_error",corridor["reference_height"]-geometry["altitude"],"exit_margin",corridor["clearance_margin"]).
}

function terminal_landing_pitch_command {
    parameter desired_vs, measured_vs, landing_config, trim_pitch is 0.
    return max(landing_config["minimum_turn_pitch"],min(landing_config["maximum_turn_pitch"],
        trim_pitch+(desired_vs-measured_vs)*landing_config["pitch_gain"])).
}

// Comfortable pull-up envelope: finish sink reduction with height left to
// settle before flare. FAR's maximum acceleration is an escape capability,
// not the acceleration the normal tracking controller has demonstrated.
function terminal_landing_pullup_schedule {
    parameter runway_height, measured_vs, target_vs, response_delay,
        vertical_acceleration, flare_height, height_reserve.
    local sink_speed is max(0,-measured_vs).
    local target_sink is max(0,-target_vs).
    local acceleration is max(0.1,vertical_acceleration).
    local start_height is flare_height+height_reserve+sink_speed*response_delay+
        max(0,sink_speed^2-target_sink^2)/(2*acceleration).
    local usable_height is max(0,runway_height-flare_height-height_reserve-sink_speed*response_delay).
    local scheduled_sink is sqrt(target_sink^2+2*acceleration*usable_height).
    return lex("active",sink_speed > target_sink and runway_height <= start_height,
        "desired_vs",-scheduled_sink,"start_height",start_height).
}

// The pitch law alone leaves a standing error of about 1 m/s: the lift needed changes with speed and
// ground effect. Slowly move the supporting pitch until the sink is the requested one.
function terminal_landing_trim_step {
    parameter trim_offset, desired_vs, measured_vs, sample_dt, landing_config.
    local limit is landing_config["round_out_trim_limit"].
    if sample_dt <= 0 or sample_dt > 0.5 { return trim_offset. }
    return max(-limit,min(limit,trim_offset+(desired_vs-measured_vs)*landing_config["round_out_trim_rate"]*sample_dt)).
}

// How fast the requested sink is being reduced, smoothed. The pitch needs about a second to follow, so
// the round-out has to begin before a sink error shows.
function terminal_landing_request_rate {
    parameter smoothed_rate, desired_vs, previous_desired_vs, sample_dt.
    if sample_dt <= 0 or sample_dt > 0.5 { return smoothed_rate. }
    local request_rate is max(0,min(1.5,(desired_vs-previous_desired_vs)/sample_dt)).
    return smoothed_rate+(request_rate-smoothed_rate)*min(1,sample_dt/0.4).
}

// Flight-path feedforward supplies supporting attitude instead of making
// sink error provide all the lift. Predict the near-term vertical speed to
// damp corrections; limit unloading so the logged pull-up/unload cycle cannot
// repeat as an abrupt nose-down command during the final metres.
function terminal_landing_pitch_control {
    parameter desired_vs, measured_vs, surface_speed, trim_pitch,
        previous_vs, previous_pitch, previous_acceleration, sample_dt, landing_config,
        minimum_pitch is landing_config["minimum_turn_pitch"].
    local control_dt is max(0,min(0.5,sample_dt)).
    local filtered_acceleration is previous_acceleration.
    if sample_dt > 0 and sample_dt <= 0.5 {
        local measured_acceleration is max(-landing_config["pitch_acceleration_limit"],
            min(landing_config["pitch_acceleration_limit"],(measured_vs-previous_vs)/sample_dt)).
        local weight is sample_dt/(landing_config["pitch_acceleration_filter"]+sample_dt).
        set filtered_acceleration to previous_acceleration+(measured_acceleration-previous_acceleration)*weight.
    } else { set filtered_acceleration to 0. }
    local predicted_vs is measured_vs+filtered_acceleration*landing_config["pitch_response_lead"].
    local flight_path_pitch is arcsin(max(-1,min(1,desired_vs/max(1,surface_speed)))).
    local raw_pitch is trim_pitch+flight_path_pitch+
        (desired_vs-predicted_vs)*landing_config["tracking_pitch_gain"].
    set raw_pitch to max(minimum_pitch,min(landing_config["maximum_turn_pitch"],raw_pitch)).
    local command_pitch is max(previous_pitch-landing_config["pitch_rate_down"]*control_dt,
        min(previous_pitch+landing_config["pitch_rate_up"]*control_dt,raw_pitch)).
    set command_pitch to max(minimum_pitch,min(landing_config["maximum_turn_pitch"],command_pitch)).
    return lex("command",command_pitch,"raw",raw_pitch,"acceleration",filtered_acceleration).
}

// State of the flare's own pitch control, from the first flare tick to the last bounce.
function terminal_landing_round_out_state {
    parameter now_ut, measured_vs, surface_speed, support_pitch, command_pitch.
    return lex("ut",now_ut,"vs",measured_vs,"command",command_pitch,"acceleration",0,"offset",0,"rate",0,
        "request",measured_vs,"speed",surface_speed,"support",support_pitch,"wanted",command_pitch,
        "nose",-99,"nose_rate",0,"settling",false).
}

// Pitch for the requested sink in the flare. Measured on flights 986 to 1000: 1.35 m/s^2 of lift per degree,
// and a nose that follows its command 1.3 s late. A higher gain than this swings (flights 997 to 1000).
function terminal_landing_round_out_pitch {
    parameter state, now_ut, desired_vs, measured_vs, surface_speed, landing_config,
        minimum_pitch is landing_config["minimum_turn_pitch"], follow_trim is true, measured_pitch is -99,
        pitch_gain is landing_config["round_out_pitch_gain"], response_lead is landing_config["round_out_response_lead"],
        wheel_clearance is -99.
    local sample_dt is now_ut-state["ut"].
    if sample_dt > 0 and sample_dt <= 0.5 {
        local measured_acceleration is max(-landing_config["pitch_acceleration_limit"],
            min(landing_config["pitch_acceleration_limit"],(measured_vs-state["vs"])/sample_dt)).
        set state["acceleration"] to state["acceleration"]+(measured_acceleration-state["acceleration"])*
            sample_dt/(landing_config["pitch_acceleration_filter"]+sample_dt).
    } else {
        set state["acceleration"] to 0.
        set sample_dt to 0.
    }
    if follow_trim { set state["offset"] to terminal_landing_trim_step(state["offset"],desired_vs,measured_vs,sample_dt,landing_config). }
    set state["rate"] to terminal_landing_request_rate(state["rate"],desired_vs,state["request"],sample_dt).
    // The supporting pitch grows as the craft slows down.
    local raw_pitch is state["support"]*(state["speed"]/max(20,surface_speed))^2+state["offset"]+
        state["rate"]*landing_config["round_out_feedforward"]+
        arcsin(max(-1,min(1,desired_vs/max(1,surface_speed))))+
        (desired_vs-measured_vs-(state["acceleration"]-state["rate"])*response_lead)*pitch_gain.
    set state["settling"] to wheel_clearance > -99 and wheel_clearance < landing_config["settle_clearance"] and measured_vs > desired_vs.
    if state["settling"] { set raw_pitch to raw_pitch+(desired_vs-measured_vs)*landing_config["settle_pitch_gain"]. }
    // The nose follows late and can stay 1 to 2 degrees off for seconds, so ask for more than is wanted
    // until it is there. Block 2 answers 0.2 to 0.3 s later than F and its nose rocks: without the
    // damping it swung into the runway at 3.6 m/s (flight 1009).
    if measured_pitch > -90 {
        if state["nose"] > -90 and sample_dt > 0 {
            set state["nose_rate"] to state["nose_rate"]+((measured_pitch-state["nose"])/sample_dt-state["nose_rate"])*
                min(1,sample_dt/0.2).
        }
        set state["nose"] to measured_pitch.
        set state["wanted"] to max(minimum_pitch,min(landing_config["maximum_turn_pitch"],raw_pitch)).
        set raw_pitch to state["wanted"]+(state["wanted"]-measured_pitch)*landing_config["round_out_nose_gain"]-
            state["nose_rate"]*landing_config["round_out_nose_damping"].
    }
    set raw_pitch to max(minimum_pitch,min(landing_config["maximum_turn_pitch"],raw_pitch)).
    local step_limit is landing_config["round_out_pitch_rate"]*sample_dt.
    set state["command"] to max(state["command"]-step_limit,min(state["command"]+step_limit,raw_pitch)).
    set state["request"] to desired_vs.
    set state["vs"] to measured_vs.
    set state["ut"] to now_ut.
    return state["command"].
}

// Thrown back up after a contact: fly down to a second soft contact. Lowering the nose in the air, as for
// the rollout, brought it to 3 to 4.7 m/s (flights 992 to 994); holding it up flew away (flight 1000).
function terminal_landing_bounce_pitch {
    parameter state, now_ut, wheel_clearance, measured_vs, surface_speed, landing_config, measured_pitch is -99.
    local bounce_sink is min(landing_config["bounce_maximum_sink"],landing_config["bounce_contact_sink"]+max(0,wheel_clearance)/3).
    return terminal_landing_round_out_pitch(state,now_ut,-bounce_sink,measured_vs,surface_speed,landing_config,
        landing_config["bounce_minimum_pitch"],false,measured_pitch,landing_config["bounce_pitch_gain"],
        landing_config["bounce_response_lead"]).
}

// Runway heading offset and bank that bring the ground track onto the
// centreline. track_error is the ground track minus the runway heading; both
// it and cross_track are positive in the logged convention, where a positive
// heading offset removes a positive cross-track.
// In the air the bank closes the track error without a deadband: the 1 degree
// one left 3-4 m at contact. On the ground the braked wheels slide and the
// track angle at contact persists (flights 391-395), so aim at the stopping
// point; a sharper intercept only crosses the centreline and drifts away.
// The bank fades out by 8 m, because the roll lags the command by over a
// second: 2.5-3 degrees at contact rocked the craft 20 degrees onto one gear
// (flights 462, 465).
function terminal_landing_centreline_command {
    parameter cross_track, track_error, runway_height, ground_speed, on_ground, landing_config.
    local limit is landing_config["centreline_heading_limit"].
    if on_ground {
        local stop_distance is max(landing_config["rollout_centreline_lookahead"],
            ground_speed^2/(2*landing_config["rollout_deceleration"])).
        local ground_offset is arctan(cross_track/stop_distance).
        return lex("heading_offset",max(-limit,min(limit,2*ground_offset-track_error)),"bank",0).
    }
    local offset is max(-limit,min(limit,arctan(cross_track/landing_config["centreline_lookahead"]))).
    local bank_limit is min(landing_config["centreline_bank_limit"],max(0,runway_height-8)*0.35).
    return lex("heading_offset",offset,"bank",max(-bank_limit,min(bank_limit,
        -landing_config["centreline_bank_gain"]*(offset-track_error)))).
}

// Hold the wheel brakes off while the craft rocks from one main gear to the
// other just after contact. Limited by time and by the runway left: flight 465
// rocked for 500 m and stopped 5 m before the end of Harvester 08.
function terminal_rollout_roll_settling {
    parameter settling, measured_roll, contact_age, ground_speed, runway_remaining, landing_config.
    if runway_remaining < ground_speed^2/(2*landing_config["rollout_deceleration"])+
       landing_config["rollout_brake_roll_reserve"] { return false. }
    if contact_age > landing_config["rollout_brake_roll_seconds"] { return false. }
    if settling { return abs(measured_roll) > landing_config["rollout_brake_roll_clear"]. }
    return abs(measured_roll) > landing_config["rollout_brake_roll_limit"].
}

// Keep the configuration whose FAR lift supported commitment. A low-speed
// release is latched by the caller so speed recovery cannot cycle the flaps.
// Without thrust it comes extra_speed earlier: the open brakes took 140 to 128 m/s in 1,400 m (flight 1084).
function terminal_landing_config_brake {
    parameter committed_brakes, measured_airspeed, speed_scale, config_TR.
    return committed_brakes and measured_airspeed >
        (config_TR["LandingCommit"]["minimum_speed"]+
         config_TR["PreflareCommit"]["brake_release_speed_margin"]+config_TR["ApproachSpeed"]["extra_speed"])*speed_scale.
}

// Height left after arresting the sink. Flare height is needed above the
// runway only. A hill under the approach needs a clearance reserve: the one
// 80 m high, 1.6 km before Area-15 31, forced a go-around from a pull-up that
// was on profile and cleared it (flight 469).
function terminal_landing_pullup_margin {
    parameter runway_height, surface_clearance, arrest_height, landing_config.
    return min(runway_height-landing_config["flare_start_altitude"],
        surface_clearance-landing_config["preflare_terrain_reserve"])-arrest_height.
}

// Committed preflare continues to follow the same curved reference, using
// the landing pitch controller rather than switching early to a fixed -7 m/s.
function terminal_landing_preflare_guidance {
    parameter route.
    local config_TR is AVES["TerminalRoute"].
    local geometry is terminal_route_geometry().
    local horizontal_speed is sqrt(max(0,ship:velocity:surface:mag^2-ship:verticalspeed^2))*max(0,cos(geometry["heading_error"])).
    terminal_route_refresh_pullup_force(route,config_TR["PreflarePrediction"],ship:status = "FLYING").
    local command is terminal_final_profile_command(geometry["distance"],ship:altitude,
        horizontal_speed,ship:mass,config_TR,AVES["glideslope"],runway_altitude,true).
    local check is terminal_route_preflare_commit_check(route,geometry).
    local far_age is -1.
    if route["pullup_far_valid"] { set far_age to time:seconds-route["pullup_far_time"]. }
    set terminal_route_debug["pullup_far_valid"] to route["pullup_far_valid"].
    set terminal_route_debug["pullup_far_age"] to far_age.
    set terminal_route_debug["pullup_far_lift"] to route["pullup_far_lift"].
    set terminal_route_debug["preflare_commit_margin"] to check["exit_margin"].
    set terminal_route_debug["preflare_commit_stable"] to check["stable"].
    set terminal_route_debug["pullup_far_accel"] to check["usable_acceleration"].
    set terminal_route_debug["pullup_far_raw_accel"] to check["raw_acceleration"].
    set terminal_route_debug["landing_preflare_active"] to true.
    // TEAM no longer updates its route after ownership transfers. Keep the
    // logged geometry live during committed preflare instead of freezing it
    // at the handoff point.
    set terminal_route_debug["remaining_distance"] to geometry["distance"].
    set terminal_route_debug["along_track"] to geometry["along_track"].
    set terminal_route_debug["cross_track"] to geometry["cross_track"].
    set terminal_route_debug["runway_heading_error"] to geometry["heading_error"].
    set terminal_route_debug["profile_region"] to command["region"].
    set terminal_route_debug["profile_altitude"] to command["altitude"].
    set terminal_route_debug["profile_gradient"] to command["gradient"].
    set terminal_route_debug["profile_error"] to command["profile_error"].
    set terminal_route_debug["desired_vertical_speed"] to command["desired_vs"].
    set terminal_route_debug["preflare_preview_feedforward_vs"] to command["preview_feedforward_vs"].
    set terminal_route_debug["preflare_altitude_correction"] to command["altitude_correction"].
    // Plan with comfortable tracking acceleration and full response delay.
    // Maximum FAR lift remains the independent escape test. The height-based
    // schedule shallows continuously, avoiding a premature level segment.
    // Only an active pull-up earns response-time credit in the escape model.
    local fresh_force is route["pullup_far_valid"] and far_age >= 0 and
        far_age <= config_TR["PreflareCommit"]["maximum_far_age"].
    local planning_acceleration is max(0.1,min(check["usable_acceleration"],
        AVES["Landing"]["preflare_pullup_acceleration"])).
    local planned_arrest is terminal_sink_arrest_prediction(ship:verticalspeed,
        AVES["Landing"]["preflare_capture_vs"],check["closure_speed"],ship:mass,ship:airspeed,
        config_TR,planning_acceleration).
    local pullup_schedule is terminal_landing_pullup_schedule(geometry["altitude"],ship:verticalspeed,
        AVES["Landing"]["preflare_capture_vs"],planned_arrest["response_delay"],planning_acceleration,
        AVES["Landing"]["flare_start_altitude"],AVES["Landing"]["preflare_height_reserve"]).
    if route["landing_pullup_since"] < 0 and fresh_force and
       pullup_schedule["active"] {
        set route["landing_pullup_since"] to time:seconds.
        flight_log_event("landing_pullup_start","height="+round(geometry["altitude"],1)+
            "|vertical_speed="+round(ship:verticalspeed,2)+"|profile_error="+round(command["profile_error"],1)+
            "|full_delay_margin="+round(check["exit_margin"],1)+
            "|planned_start_height="+round(pullup_schedule["start_height"],1)+
            "|planned_acceleration="+round(planning_acceleration,2)).
    }
    local pullup_active is route["landing_pullup_since"] >= 0.
    local pullup_margin is check["exit_margin"].
    local remaining_delay is 0.
    if pullup_active {
        set command["desired_vs"] to max(command["desired_vs"],pullup_schedule["desired_vs"]).
        // The flare takes up to runway_flare_maximum_sink itself. Flight 1035 went around for 6.8 m/s at 40 m.
        local arrest is terminal_sink_arrest_prediction(ship:verticalspeed,
            min(AVES["Landing"]["preflare_capture_vs"],-AVES["Landing"]["runway_flare_maximum_sink"]),
            check["closure_speed"],ship:mass,ship:airspeed,config_TR,check["usable_acceleration"],
            time:seconds-route["landing_pullup_since"]).
        set remaining_delay to arrest["response_delay"].
        set pullup_margin to terminal_landing_pullup_margin(geometry["altitude"],check["clearance"],
            arrest["absolute_arrest_height"],AVES["Landing"]).
    }
    set terminal_route_debug["landing_pullup_active"] to pullup_active.
    set terminal_route_debug["landing_pullup_margin"] to pullup_margin.
    set terminal_route_debug["landing_pullup_response_delay"] to remaining_delay.
    set terminal_route_debug["desired_vertical_speed"] to command["desired_vs"].
    local escape_reason is "".
    // Profile error is the profile minus the aircraft, so a negative error
    // is high. High has runway left to land long (flights 344-345 went
    // around 65 m high at 290 m with 2.4 km to run); low has no recovery.
    if command["profile_error"] > config_TR["PreflareCommit"]["escape_profile_error"] or
       command["profile_error"] < -config_TR["PreflareCommit"]["escape_profile_error_high"] {
        set escape_reason to "profile_error".
    }
    if abs(roll_for()) > config_TR["PreflareCommit"]["escape_bank"] or
       abs(geometry["heading_error"]) > 15 or abs(geometry["cross_track"]) > 150 {
        set escape_reason to "alignment".
    }
    // Power support must not conceal an unrecoverable speed loss until the
    // remaining height is already consumed by sink arrest.
    if ship:airspeed < config_TR["LandingCommit"]["minimum_speed"]*terminal_mass_speed_scale(ship:mass,config_TR) {
        set escape_reason to "low_airspeed".
    }
    if fresh_force and pullup_active and pullup_margin < 0 {
        set escape_reason to "pullup_clearance".
    }
    return lex("desired_vs",command["desired_vs"],"unsafe",escape_reason <> "",
        "escape_reason",escape_reason,"pullup_margin",pullup_margin,"response_delay",remaining_delay,
        "profile_error",command["profile_error"],"exit_margin",check["exit_margin"]).
}

function terminal_route_landing_commit_check {
    parameter route.
    if route:haskey("landing_handoff_kind") and route["landing_handoff_kind"] = "preflare" {
        return terminal_route_preflare_commit_check(route).
    }
    local capture is terminal_route_final_approach_capture(route).
    return lex("stable",capture["captured"],"glideslope_error",capture["glideslope_error"]).
}

// Terminal-only lateral controller.  Unlike aeroturn's fixed-radius command,
// this fades bank to zero near the target heading so that small heading-error
// sign changes cannot command alternating full-bank turns.
function terminal_route_bank_command {
    parameter desired_heading, config_TR, track_course is compass_for_prograde().
    local heading_error is desired_heading - track_course.
    until abs(heading_error) <= 180 {
        if heading_error > 180 { set heading_error to heading_error - 360. }
        if heading_error < -180 { set heading_error to heading_error + 360. }
    }

    local deadband is config_TR["bank_deadband"].
    local error_size is abs(heading_error).
    if error_size <= deadband { return 0. }
    local full_error is max(config_TR["bank_full_error"], deadband + 1).
    local magnitude is config_TR["bank_max"] * min(1, (error_size - deadband) / (full_error - deadband)).
    // kOS roll convention: negative bank turns toward a positive heading error.
    if heading_error > 0 { return -magnitude. }
    return magnitude.
}

// The direct-final budget excludes holding distance. Otherwise adding a lap
// makes its own energy margin look small and immediately cancels the hold.
function terminal_final_energy_hold_needed {
    parameter measured_speed, surface_clearance, direct_margin, profile_excess, config_gate.
    return measured_speed <= config_gate["maximum_turn_speed"] and
        surface_clearance >= config_gate["minimum_clearance"] and
        direct_margin > config_gate["entry_margin"] and
        profile_excess > config_gate["maximum_profile_excess"].
}

function terminal_final_energy_ready {
    parameter direct_margin, profile_excess, config_gate.
    return direct_margin <= config_gate["exit_margin"] and
        profile_excess <= config_gate["maximum_profile_excess"].
}

// A high profile error alone does not justify another circuit. Check whether
// the normal final controller can still descend to preflare with time spare.
function terminal_final_descent_feasible {
    parameter along_track, runway_height, capture_distance, capture_height,
        closure_speed, maximum_sink, time_reserve.
    local descent_time is (along_track-capture_distance)/max(1,closure_speed)-time_reserve.
    return descent_time > 0 and max(0,runway_height-capture_height) <= maximum_sink*descent_time.
}

function terminal_laythe_base_ceiling {
    parameter final_distance, capture_distance, capture_altitude, planning_speed, maximum_sink, time_reserve.
    // Leave a quarter of the commanded sink authority in reserve for the
    // turn onto final and the transition to the preflare path.
    local descent_seconds is max(0,(final_distance-capture_distance)/max(1,planning_speed)-time_reserve).
    return capture_altitude + 0.75 * maximum_sink * descent_seconds.
}

function terminal_route_final_energy_check {
    parameter route, geometry is terminal_route_geometry(),
        speed_scale is terminal_mass_speed_scale(ship:mass,AVES["TerminalRoute"]).
    local config_TR is AVES["TerminalRoute"].
    local gate_config is config_TR["FinalEnergyGate"].
    local profile_altitude is calculate_glideslope_alt(geometry["distance"]).
    local gravity_value is ship:body:mu/(ship:body:radius^2).
    local reference_speed is config_TR["ApproachSpeed"]["target_speed"]*speed_scale.
    local direct_plan is terminal_energy_budget(geometry["distance"],geometry["distance"],
        profile_altitude-runway_altitude,reference_speed,gravity_value,
        route["clean_energy_loss"],0,config_TR["EnergyPlan"]).
    local direct_margin is terminal_route_energy_height()-direct_plan["required"].
    local profile_excess is ship:altitude-profile_altitude.
    local clearance is terminal_route_surface_clearance(ship:altitude,runway_altitude,ship:geoposition:terrainheight).
    local capture_distance is AVES["glideslope"]["preflare_start"].
    local capture_altitude is calculate_glideslope_alt(capture_distance).
    local horizontal_speed is sqrt(max(0,ship:velocity:surface:mag^2-ship:verticalspeed^2)).
    local closure_speed is horizontal_speed * max(0,cos(geometry["heading_error"])).
    local hold_geometry_ok is true.
    if body_profile_has("wheeled_circuit") {
        // Sideways motion on base does not give us infinite descent time.
        // Budget for the actual speed after turning onto the localizer.
        set closure_speed to max(horizontal_speed,reference_speed).
        set hold_geometry_ok to route["phase"] = "final" and abs(geometry["heading_error"]) <= 15 and
            abs(geometry["cross_track"]) <= 1000.
    }
    local descent_feasible is terminal_final_descent_feasible(geometry["along_track"],geometry["altitude"],
        capture_distance,capture_altitude-runway_altitude,closure_speed,
        abs(config_TR["final_profile_min_vertical_speed"]),gate_config["capture_time_reserve"]).
    local capture_time is (geometry["along_track"]-capture_distance)/max(1,closure_speed)-
        gate_config["capture_time_reserve"].
    local required_sink is max(0,ship:altitude-capture_altitude)/max(1,capture_time).
    return lex("margin",direct_margin,"profile_excess",profile_excess,"clearance",clearance,
        "hold_needed",hold_geometry_ok and not descent_feasible and
            terminal_final_energy_hold_needed(ship:airspeed,clearance,direct_margin,profile_excess,gate_config),
        "descent_feasible",descent_feasible,
        "capture_time",capture_time,"required_sink",required_sink,"planning_closure",closure_speed,
        "ready",terminal_final_energy_ready(direct_margin,profile_excess,gate_config)).
}

// After a go-around the aircraft flies the runway heading away from the final
// fix. Judged against the runway that read as aligned, and the rebuilt circuit
// collapsed onto the centreline: out to a downwind fix far behind, a reversal
// onto base and another onto final (simulator, KSC 09). A rebuilt circuit is
// judged by the way to the final fix instead.
function terminal_circuit_alignment_error {
    parameter runway_heading_error, rebuilt_circuit, bearing_to_final_fix, track_course.
    if rebuilt_circuit { return abs(normalized_heading_error(bearing_to_final_fix,track_course)). }
    return abs(runway_heading_error).
}

// ---------------------------------------------------------------------------
// Glide energy management (TEAM interface to landing gate).
// The pure planning and control laws live in terminal_energy.ks. These
// helpers connect them to the route: geometry, the route probe, the
// shortest-route emergency check, the loss-scale learner and the airbrake.

// Kerbin only: the tables are fitted to Poseidon's Kerbin TEAM flights.
// Wheeled-circuit bodies keep their own descent logic.
function terminal_glide_active {
    if not AVES["TerminalRoute"]:haskey("GlideEnergy") { return false. }
    if not AVES["TerminalRoute"]["GlideEnergy"]["enabled"] { return false. }
    if ship:body:name <> "Kerbin" { return false. }
    return not body_profile_has("wheeled_circuit").
}

function terminal_glide_mach {
    if addons:available("FAR") and addons:far:hassuffix("MACH") { return addons:far:mach. }
    return ship:airspeed/AVES["TerminalRoute"]["GlideEnergy"]["speed_of_sound_fallback"].
}

// kOS SHIP:Q is in atmospheres; the drag-area fit uses kPa.
function terminal_glide_q_kpa {
    return ship:q*101.325.
}

function terminal_glide_gravity {
    return ship:body:mu/(ship:body:radius^2).
}

function terminal_glide_brake_variable {
    return defined terminal_airbrake_actuator and terminal_airbrake_actuator["variable"].
}

// Circuit or straight-in waypoints for one candidate. Straight-in puts the
// downwind fix on the extended centreline beyond the final fix, so the
// base leg is the inbound centreline and final starts at the final fix.
function terminal_route_circuit_points {
    parameter side, extension, lateral, base_offset, straight_in, final_distance.
    local final_fix is get_geoposition_along_heading(runway_start,runway_heading+180,final_distance).
    // Offsets start at the fixes, so they use the course there. With the course
    // at the threshold, Kermundsen 01's downwind fix lay towards the runway
    // (flights 510-513: the final passes the pole).
    local fix_course is terminal_centreline_course(runway_heading,runway_start,final_fix,AVES["TerminalRoute"]).
    local middle_downwind is get_geoposition_along_heading(final_fix,fix_course+180,extension).
    local side_offset is -90.
    if side = "right" { set side_offset to 90. }
    local base_fix is final_fix.
    local downwind_fix is middle_downwind.
    if not straight_in {
        set base_fix to get_geoposition_along_heading(final_fix,fix_course+side_offset,base_offset).
        set downwind_fix to get_geoposition_along_heading(middle_downwind,
            terminal_centreline_course(runway_heading,runway_start,middle_downwind,AVES["TerminalRoute"])+side_offset,lateral).
    }
    return lex("final_fix",final_fix,"base_fix",base_fix,"downwind_fix",downwind_fix).
}

function terminal_route_hold_points {
    parameter downwind_fix, hold_radius.
    local fix_course is terminal_centreline_course(runway_heading,runway_start,downwind_fix,AVES["TerminalRoute"]).
    return list(
        get_geoposition_along_heading(downwind_fix, fix_course + 180, hold_radius),
        get_geoposition_along_heading(downwind_fix, fix_course - 90, hold_radius),
        get_geoposition_along_heading(downwind_fix, fix_course, hold_radius),
        get_geoposition_along_heading(downwind_fix, fix_course + 90, hold_radius)
    ).
}

function terminal_glide_candidate_key {
    parameter straight_in, extension.
    if straight_in { return "straight_"+round(extension/1000). }
    return "circuit_"+round(extension/1000).
}

// At supersonic speed a large reversal takes tens of kilometres of arc;
// such a first leg is not a usable route.
function terminal_glide_turn_feasible {
    parameter first_fix, glide_config.
    if ship:airspeed <= glide_config["supersonic_turn_speed"] { return true. }
    return abs(normalized_heading_error(heading_between(ship:geoposition,first_fix),compass_for_prograde())) <=
        glide_config["supersonic_maximum_turn"].
}

// Energy the glide plan targets at the end of the cruise route, and the
// cruise distance to it. Final aims at the preflare capture point; every
// other phase aims at the final fix at the final-fix speed.
function terminal_glide_target {
    parameter route, remaining_distance, speed_scale, reference_speed.
    local gravity_value is terminal_glide_gravity().
    if route["phase"] = "final" {
        local capture_distance is AVES["glideslope"]["preflare_start"].
        return lex("energy",calculate_glideslope_alt(capture_distance)-runway_altitude+reference_speed^2/(2*gravity_value),
            "distance",max(0,remaining_distance-capture_distance)).
    }
    local final_leg_distance is terminal_route_legs(route)["final"].
    local fix_speed is AVES["TerminalRoute"]["GlideEnergy"]["final_fix_speed"]*speed_scale.
    return lex("energy",calculate_glideslope_alt(final_leg_distance)-runway_altitude+fix_speed^2/(2*gravity_value),
        "distance",max(0,remaining_distance-final_leg_distance)).
}

function terminal_glide_refresh_table {
    parameter route, force_build is false.
    local glide_config is AVES["TerminalRoute"]["GlideEnergy"].
    if force_build or not route:haskey("glide_table") or
       abs(ship:mass-route["glide_table"]["mass"]) > glide_config["table_mass_change"] {
        set route["glide_table"] to glide_range_table(ship:mass,terminal_glide_gravity(),glide_config).
    }
}

// The shortest route that still joins final: straight to the runway when
// already inside the final fix and roughly aligned, otherwise direct to
// the final fix and down final. Its clean-glide margin decides whether
// thrust is an emergency or the route only needs to be shortened. The energy
// it needs comes from the same loss table and learned scale as the route plan,
// with the turns towards the fix and onto final.
function terminal_glide_shortest_margin {
    parameter route, geometry, reference_speed.
    local config_TR is AVES["TerminalRoute"].
    local energy_config is config_TR["EnergyPlan"].
    local gravity_value is terminal_glide_gravity().
    // Where a final below the glideslope meets it.
    local capture_distance is AVES["glideslope"]["preflare_start"]+config_TR["GlideEnergy"]["final_line_lead"].
    local final_distance is terminal_route_legs(route)["final"].
    local route_distance is 0.
    local turn_energy is 0.
    if geometry["along_track"] > 0 and geometry["along_track"] <= final_distance+2000 and
       abs(geometry["cross_track"]) < 3000 and abs(geometry["heading_error"]) < 60 {
        // Below the glideslope the aircraft glides flatter and meets it later.
        // Asking for the glideslope height here started the engines 16 km out
        // with 47 km of clean range (flights 490 and 569).
        set route_distance to geometry["distance"].
    } else {
        local fix_distance is calcdistance_m(ship:geoposition,route["final_fix"]).
        local fix_heading is heading_between(ship:geoposition,route["final_fix"]).
        local fix_turn is normalized_heading_error(fix_heading,compass_for_prograde()).
        local turn_loss is route["glide_loss_scale"]*
            glide_clean_loss(terminal_route_energy_height(),config_TR["GlideEnergy"]).
        local first_turn is terminal_energy_current_turn(fix_distance,fix_turn,ship:airspeed,roll_for(),
            gravity_value,turn_loss,energy_config).
        set route_distance to fix_distance+final_distance+first_turn["extra_distance"].
        local final_turn is normalized_heading_error(heading_between(route["final_fix"],runway_start),fix_heading).
        set turn_energy to terminal_energy_turn_work(1,min(ship:airspeed,energy_config["circuit_turn_speed"]),
            gravity_value,turn_loss,energy_config)*(min(180,abs(fix_turn))+min(180,abs(final_turn))).
    }
    local target_distance is min(route_distance,capture_distance).
    local target_energy is calculate_glideslope_alt(target_distance)-runway_altitude+
        reference_speed^2/(2*gravity_value).
    set route["shortest_glide_distance"] to max(0,route_distance-capture_distance).
    return terminal_route_energy_height()-turn_energy-glide_required_energy(route["glide_table"],
        target_energy,route["shortest_glide_distance"],route["glide_loss_scale"]).
}

// Speed scale that puts the throttle law's speed floor at the glide's floor.
function terminal_glide_floor_scale {
    parameter route, speed_scale.
    local config_TR is AVES["TerminalRoute"].
    return max(speed_scale*config_TR["GlideEnergy"]["thrust_floor_speed"],route["glide_speeds"]["thrust_floor"])/
        config_TR["Propulsion"]["throttle_speed"].
}

// Energy margin for the thrust assist. With glide management the engines
// answer only a deficit that the shortest route cannot glide; a longer
// planned route is shortened instead. Go-around circuits keep their margin.
// The throttle law starts at low_energy_margin; the deadband replaces it, so
// the start follows the distance that is still open to error.
function terminal_glide_assist_margin {
    parameter route, route_margin.
    if not route["glide_active"] or route["phase"] = "go_around" or terminal_powered_circuit_active(route) {
        return route_margin.
    }
    local config_TR is AVES["TerminalRoute"].
    local deadband is glide_assist_deadband(route["shortest_glide_distance"],config_TR["GlideEnergy"]).
    set route["assist_deadband"] to deadband.
    return max(route_margin,route["shortest_glide_margin"])+deadband-config_TR["low_energy_margin"].
}

// Probe every candidate route against the glide ranges and keep or switch
// the planned route. Rejections are logged with their reasons.
function terminal_glide_probe {
    parameter route, state, force_apply, minimum_length is 0.
    local glide_config is AVES["TerminalRoute"]["GlideEnergy"].
    local final_distance is terminal_route_legs(route)["final"].
    local lateral is route["circuit_base_offset"]*30.
    local best is lex("valid",false,"key","none","error",0,"length",0).
    local shortest is lex("valid",false,"key","none","length",999999999,"error",0).
    local current_error is 999999999.
    local current_found is false.
    local rejected is "".
    local any_feasible is false.
    for straight_in in list(true,false) {
        if straight_in or lateral > 500 {
            for extension in glide_config["extension_options"] {
                local points is terminal_route_circuit_points(route["side"],extension,lateral,
                    route["circuit_base_offset"],straight_in,final_distance).
                local route_length is calcdistance_m(ship:geoposition,points["downwind_fix"])+
                    calcdistance_m(points["downwind_fix"],points["base_fix"])+
                    calcdistance_m(points["base_fix"],points["final_fix"]).
                local key is terminal_glide_candidate_key(straight_in,extension).
                local score is glide_candidate_score(route_length,state,glide_config).
                if key = route["route_candidate"] {
                    set current_error to score["error"].
                    set current_found to true.
                }
                if route_length < minimum_length {
                    set rejected to rejected+key+":shorter,".
                } else if not terminal_glide_turn_feasible(points["downwind_fix"],glide_config) {
                    set rejected to rejected+key+":turn_infeasible,".
                } else {
                    set any_feasible to true.
                    local candidate is lex("valid",score["valid"],"key",key,"straight_in",straight_in,
                        "extension",extension,"length",route_length,"error",score["error"],
                        "reason",score["reason"],"points",points).
                    if route_length < shortest["length"] { set shortest to candidate. }
                    if score["valid"] {
                        if not best["valid"] or abs(score["error"]) < abs(best["error"]) { set best to candidate. }
                    } else {
                        set rejected to rejected+key+":"+score["reason"]+",".
                    }
                }
            }
        }
    }
    if not any_feasible or (minimum_length > 0 and not best["valid"]) { return false. }
    local choice is best.
    local choice_reason is "nominal_range".
    if not best["valid"] {
        set choice to shortest.
        set choice_reason to "low_energy_shortest".
    } else if best["reason"] = "needs_s_turn" {
        set choice_reason to "longest_needs_s_turn".
    }
    if choice["key"] = route["route_candidate"] {
        set route["glide_pending_key"] to "".
        set route["glide_pending_count"] to 0.
        return false.
    }
    local accept is force_apply.
    local gate_reason is "initial".
    if not accept {
        if not current_found { set current_error to 999999999. }
        local gate is glide_replan_gate(current_error,choice["error"],choice["key"],
            route["glide_pending_key"],route["glide_pending_count"],glide_config).
        set route["glide_pending_key"] to gate["pending_key"].
        set route["glide_pending_count"] to gate["pending_count"].
        set accept to gate["accept"].
        set gate_reason to gate["reason"].
        if not accept {
            if time:seconds-route["glide_reject_log_time"] >= 15 {
                set route["glide_reject_log_time"] to time:seconds.
                flight_log_event("terminal_glide_replan_reject","reason="+gate["reason"]+
                    "|current="+route["route_candidate"]+"|candidate="+choice["key"]+
                    "|gain="+round(gate["gain"],0)+"|pending="+gate["pending_count"]+
                    "|range_nominal="+round(state["range_nominal"],0)).
            }
            return false.
        }
    }
    local previous_key is route["route_candidate"].
    set route["final_fix"] to choice["points"]["final_fix"].
    set route["base_fix"] to choice["points"]["base_fix"].
    set route["downwind_fix"] to choice["points"]["downwind_fix"].
    terminal_route_legs_reset(route).
    set route["hold_points"] to terminal_route_hold_points(route["downwind_fix"],route["hold_radius"]).
    set route["route_extension"] to choice["extension"].
    set route["route_straight_in"] to choice["straight_in"].
    set route["route_candidate"] to choice["key"].
    set route["closest_target_distance"] to 999999999.
    set route["glide_geometry_changed"] to true.
    set route["glide_pending_key"] to "".
    set route["glide_pending_count"] to 0.
    flight_log_event("terminal_glide_plan","from="+previous_key+"|to="+choice["key"]+
        "|reason="+choice_reason+"|gate="+gate_reason+"|phase="+route["phase"]+
        "|route_length="+round(choice["length"],0)+"|range_clean="+round(state["range_clean"],0)+
        "|range_nominal="+round(state["range_nominal"],0)+"|range_full="+round(state["range_full"],0)+
        "|energy="+round(terminal_route_energy_height(),0)+"|loss_scale="+round(route["glide_loss_scale"],3)+
        "|airspeed="+round(ship:airspeed,1)+"|altitude="+round(ship:altitude-runway_altitude,0)+
        "|rejected="+rejected).
    return true.
}

// Route management before the energy is re-planned for this update: the
// probe (until the downwind fix is near) and low-energy shortcuts.
function terminal_glide_manage_route {
    parameter route, geometry, energy_margin, speed_scale, reference_speed.
    local config_TR is AVES["TerminalRoute"].
    local glide_config is config_TR["GlideEnergy"].
    if not route["glide_active"] or terminal_powered_circuit_active(route) { return. }
    if route["phase"] = "reposition" and not route["glide_committed"] and
       calcdistance_m(ship:geoposition,route["downwind_fix"]) < glide_config["commit_distance"] {
        set route["glide_committed"] to true.
        flight_log_event("terminal_glide_commit","route="+route["route_candidate"]+
            "|distance_to_downwind_fix="+round(calcdistance_m(ship:geoposition,route["downwind_fix"]),0)+
            "|energy="+round(terminal_route_energy_height(),0)+"|loss_scale="+round(route["glide_loss_scale"],3)).
    }
    if route["phase"] = "reposition" and not route["glide_committed"] and
       time:seconds-route["glide_probe_time"] >= glide_config["probe_interval"] {
        set route["glide_probe_time"] to time:seconds.
        local remaining_distance is terminal_route_remaining_distance(route).
        local glide_target is terminal_glide_target(route,remaining_distance,speed_scale,reference_speed).
        local state is glide_energy_state(route["glide_table"],terminal_route_energy_height(),
            glide_target["energy"],glide_target["distance"],route["glide_loss_scale"],glide_config).
        terminal_glide_probe(route,state,false).
    }
    // Low energy on a committed circuit: cut the corner instead of using
    // thrust, while the shortest route can still be glided.
    // The glide model must agree: the legacy margin alone is pessimistic and
    // cut a route the aircraft could glide (flight 340: base at 5,000 m with
    // 2,000 m of excess, then a hold and thrust).
    if energy_margin < -config_TR["low_energy_margin"] and route["shortest_glide_margin"] >= -config_TR["low_energy_margin"] and
       route["glide_class"] = "low" and
       route["shortest_glide_margin"] <= glide_config["shortcut_margin_fraction"]*route["shortest_glide_distance"] and
       (route["phase"] = "downwind" or (route["phase"] = "reposition" and route["glide_committed"])) {
        flight_log_event("terminal_glide_downmode","reason=low_energy_shortcut|from="+route["phase"]+
            "|to=base|route_margin="+round(energy_margin,1)+"|shortest_margin="+round(route["shortest_glide_margin"],1)).
        terminal_route_change_phase(route,"base").
        set route["glide_geometry_changed"] to true.
    }
}

// Too much energy for the glideslope on base or final. The hold that answered
// this left for points beside the downwind fix, up to 60 km away, and did not
// count the way back: flight 601 entered it 28 km out with 24 km of energy for
// a 142 km route and came home short. Fly back out on a route sized to the
// energy instead. Without one, a hold is right only if the glide covers it.
// Returns "route", "hold" or "none".
function terminal_glide_excess_action {
    parameter route, geometry, remaining_distance, speed_scale, reference_speed.
    local config_TR is AVES["TerminalRoute"].
    local glide_config is config_TR["GlideEnergy"].
    if time:seconds-route["glide_excess_time"] < glide_config["excess_retry_interval"] { return "none". }
    set route["glide_excess_time"] to time:seconds.
    terminal_glide_refresh_table(route).
    local gravity_value is terminal_glide_gravity().
    local energy_height is terminal_route_energy_height().
    local final_leg is terminal_route_legs(route)["final"].
    local target_energy is calculate_glideslope_alt(final_leg)-runway_altitude+
        (glide_config["final_fix_speed"]*speed_scale)^2/(2*gravity_value).
    // The way out starts with a turn away from the runway.
    local out_heading is heading_between(ship:geoposition,route["downwind_fix"]).
    local out_turn is normalized_heading_error(out_heading,compass_for_prograde()).
    local turn_loss is route["glide_loss_scale"]*glide_clean_loss(energy_height,glide_config).
    local turn_cost is terminal_energy_current_turn(calcdistance_m(ship:geoposition,route["downwind_fix"]),out_turn,
        ship:airspeed,roll_for(),gravity_value,turn_loss,config_TR["EnergyPlan"])["reserve"]+
        2*terminal_energy_turn_work(180,min(ship:airspeed,config_TR["EnergyPlan"]["circuit_turn_speed"]),
            gravity_value,turn_loss,config_TR["EnergyPlan"]).
    // Candidate lengths end at the final fix.
    local fix_distance is max(0,remaining_distance-final_leg).
    local state is glide_energy_state(route["glide_table"],energy_height-turn_cost,target_energy,
        fix_distance,route["glide_loss_scale"],glide_config).
    local action is "none".
    local hold_distance is calcdistance_m(ship:geoposition,route["hold_points"][0])+
        calcdistance_m(route["hold_points"][0],route["base_fix"])+
        calcdistance_m(route["base_fix"],route["final_fix"]).
    if (route["phase"] <> "final" or geometry["along_track"] > final_leg) and
       terminal_glide_probe(route,state,true,fix_distance+glide_config["replan_minimum_gain"]) {
        set action to "route".
    } else if hold_distance <= state["range_clean"]-state["range_reserve"] {
        set action to "hold".
    }
    flight_log_event("terminal_glide_excess","action="+action+"|phase="+route["phase"]+
        "|route="+route["route_candidate"]+"|energy="+round(energy_height,0)+"|turn_cost="+round(turn_cost,0)+
        "|range_clean="+round(state["range_clean"],0)+"|range_nominal="+round(state["range_nominal"],0)+
        "|range_full="+round(state["range_full"],0)+"|remaining="+round(remaining_distance,0)+
        "|hold_distance="+round(hold_distance,0)+"|along_track="+round(geometry["along_track"],0)+
        "|airspeed="+round(ship:airspeed,1)+"|loss_scale="+round(route["glide_loss_scale"],3)).
    return action.
}

// Learn the loss scale from unpowered samples with a steady airbrake. The
// model is evaluated at both ends of the sample, at the AoA really flown.
function terminal_glide_learn_scale {
    parameter route, applied_fraction, energy_height, model_loss.
    local glide_config is AVES["TerminalRoute"]["GlideEnergy"].
    // Once a sample is spoiled it stays spoiled until the next one starts.
    if route["glide_scale_eligible"] and not (ship:thrust < 0.1 and throttle < 0.01 and not gear and
       abs(applied_fraction-route["glide_scale_fraction"]) < 0.15 and route["phase"] <> "go_around" and
       abs(roll_for()) < glide_config["scale_max_bank"] and abs(calc_aoa()) < glide_config["scale_max_aoa"]) {
        set route["glide_scale_eligible"] to false.
    }
    local elapsed is time:seconds-route["glide_scale_time"].
    if elapsed < glide_config["scale_sample_interval"] { return. }
    local travelled is calcdistance_m(route["glide_scale_position"],ship:geoposition).
    local predicted is (route["glide_scale_model"]+model_loss)/2.
    local measured is 0.
    if travelled > 0 { set measured to -(energy_height-route["glide_scale_energy"])/travelled. }
    local eligible is route["glide_scale_eligible"] and travelled >= glide_config["scale_min_distance"] and elapsed <= 5.
    local previous_scale is route["glide_loss_scale"].
    set route["glide_loss_scale"] to glide_loss_scale_update(previous_scale,measured,predicted,elapsed,eligible,glide_config).
    // Every sample is logged, used or not: the next flight must show where the
    // model is wrong, in turns and under power too.
    set terminal_route_debug["glide_sample_loss"] to measured.
    set terminal_route_debug["glide_sample_model"] to predicted.
    set terminal_route_debug["glide_sample_used"] to eligible.
    if eligible {
        set route["glide_measured_loss"] to measured.
        set route["glide_predicted_loss"] to predicted.
    }
    if abs(route["glide_loss_scale"]-route["glide_scale_logged"]) >= 0.2 {
        set route["glide_scale_logged"] to route["glide_loss_scale"].
        flight_log_event("terminal_glide_scale","scale="+round(route["glide_loss_scale"],3)+
            "|measured_loss="+round(measured,4)+"|predicted_loss="+round(predicted,4)+
            "|fraction="+round(applied_fraction,3)+"|aoa="+round(calc_aoa(),1)+
            "|bank="+round(roll_for(),1)+"|mach="+round(terminal_glide_mach(),2)+
            "|q_kpa="+round(terminal_glide_q_kpa(),2)+"|energy="+round(energy_height,0)).
    }
    set route["glide_scale_time"] to time:seconds.
    set route["glide_scale_energy"] to energy_height.
    set route["glide_scale_model"] to model_loss.
    set route["glide_scale_position"] to ship:geoposition.
    set route["glide_scale_fraction"] to applied_fraction.
    set route["glide_scale_eligible"] to true.
}

// One update of the glide energy controller. Returns the airbrake decision
// in the shape the existing brake logging expects.
function terminal_glide_control {
    parameter route, energy_plan, energy_margin, remaining_distance, speed_active, speed_scale,
        reference_speed, geometry, debug_due is true, turn_reserve is 0.
    local config_TR is AVES["TerminalRoute"].
    local glide_config is config_TR["GlideEnergy"].
    local now_time is time:seconds.
    terminal_glide_refresh_table(route).
    if now_time-route["shortest_margin_time"] >= 1 {
        set route["shortest_margin_time"] to now_time.
        set route["shortest_glide_margin"] to terminal_glide_shortest_margin(route,geometry,reference_speed).
    }
    local energy_height is terminal_route_energy_height().
    local clean_loss is glide_clean_loss(energy_height,glide_config).
    local phase is route["phase"].
    local mach_number is terminal_glide_mach().
    local q_kpa is terminal_glide_q_kpa().
    local authority is glide_brake_authority(q_kpa,mach_number,ship:mass,
        terminal_glide_gravity(),glide_config).
    local variable is terminal_glide_brake_variable().
    local applied_fraction is 0.
    if route["airbrake"] {
        set applied_fraction to 1.
        if variable { set applied_fraction to route["airbrake_fraction"]. }
    }
    local gravity_value is terminal_glide_gravity().
    local polar is glide_polar_at(mach_number,glide_config).
    local horizontal_speed is sqrt(max(0,ship:velocity:surface:mag^2-ship:verticalspeed^2)).
    // Per ground metre, like every loss here.
    local model_loss is glide_polar_loss(polar,calc_aoa(),applied_fraction,q_kpa,ship:mass,gravity_value)*
        min(3,ship:velocity:surface:mag/max(1,horizontal_speed)).
    terminal_glide_learn_scale(route,applied_fraction,energy_height,model_loss).
    local speeds is glide_protected_speeds(polar,ship:airspeed,q_kpa,ship:mass,gravity_value,glide_config).
    set route["glide_speeds"] to speeds.
    set route["glide_level_aoa"] to glide_level_aoa(polar,q_kpa,ship:mass,gravity_value,glide_config).
    set route["glide_planned_loss"] to route["glide_loss_scale"]*(clean_loss+applied_fraction*authority).
    local glide_target is terminal_glide_target(route,remaining_distance,speed_scale,reference_speed).
    local available_energy is energy_height-energy_plan["turn_work"]-turn_reserve.
    local state is glide_energy_state(route["glide_table"],available_energy,glide_target["energy"],
        glide_target["distance"],route["glide_loss_scale"],glide_config).
    if state["class"] <> route["glide_class"] {
        flight_log_event("terminal_glide_class","from="+route["glide_class"]+"|to="+state["class"]+
            "|phase="+route["phase"]+"|fraction="+round(state["fraction"],3)+
            "|route_distance="+round(glide_target["distance"],0)+"|range_clean="+round(state["range_clean"],0)+
            "|range_nominal="+round(state["range_nominal"],0)+"|range_full="+round(state["range_full"],0)+
            "|nominal_error="+round(state["nominal_error"],0)+"|loss_scale="+round(route["glide_loss_scale"],3)+
            "|route="+route["route_candidate"]).
        set route["glide_class"] to state["class"].
    }

    // S-turn: far-field only, before the circuit is committed to base. A base that is still far
    // over energy may also S-turn: flight 740 reached the base fix with 24.7 km of excess, could not
    // lose it there (a hold needs 350 m/s or less) and joined final 14 km out at 18 km height.
    local s_turn_active is route["s_turn_active"].
    local s_turn_allowed is glide_s_turn_allowed(phase,state["class"],state["excess_energy"],s_turn_active,glide_config).
    local s_turn_elapsed is 0.
    if s_turn_active { set s_turn_elapsed to now_time-route["s_turn_since"]. }
    local s_turn is glide_s_turn_decision(s_turn_active,state["fraction"],state["class"],
        glide_target["distance"],s_turn_elapsed,s_turn_allowed,glide_config).
    if s_turn["active"] <> s_turn_active {
        local route_target is terminal_route_current_target(route).
        local offset is glide_s_turn_offset(normalized_heading_error(heading_between(ship:geoposition,route_target),
            compass_for_prograde()),0,glide_config).
        if s_turn["active"] {
            set route["s_turn_since"] to now_time.
            set route["s_turn_side"] to offset["side"].
            set route["s_turn_offset"] to offset["offset"].
        } else {
            set route["s_turn_offset"] to 0.
        }
        set route["s_turn_active"] to s_turn["active"].
        flight_log_event("terminal_s_turn","active="+s_turn["active"]+"|reason="+s_turn["reason"]+
            "|side="+route["s_turn_side"]+"|offset="+route["s_turn_offset"]+"|phase="+route["phase"]+
            "|fraction="+round(state["fraction"],3)+"|excess_energy="+round(state["excess_energy"],0)+
            "|route_distance="+round(glide_target["distance"],0)+"|airspeed="+round(ship:airspeed,1)).
    }

    // Airbrake fraction: energy plan away from the runway, approach speed
    // band on the final ten kilometres. Protections retract immediately.
    local brake_mode is "glide".
    local brake_reason is "energy_fraction".
    local request is state["fraction"].
    if speed_active {
        set brake_mode to "approach_speed".
        set brake_reason to "speed_band".
        // High on final the speed guard holds more than the approach speed. The
        // airbrake opened fully against it, and the guard dived up to 50 m below
        // the glideslope to pay for the drag (flights 612, 615, 626, 628). Brake
        // down to the guard speed first; the approach speed follows as it fades.
        local brake_off_speed is config_TR["ApproachSpeed"]["brake_off_speed"]*speed_scale.
        local speed_raise is terminal_final_guard_weight(route,remaining_distance)*max(0,speeds["final_guard"]-brake_off_speed).
        set request to glide_speed_brake_fraction(ship:airspeed,brake_off_speed+speed_raise,
            (config_TR["ApproachSpeed"]["brake_on_speed"]+config_TR["BrakeTiming"]["overspeed_margin"])*speed_scale+speed_raise).
        if speed_raise > 0 { set brake_reason to "guard_speed_band". }
    } else if route["s_turn_active"] {
        set brake_reason to "s_turn".
    }
    local protection is false.
    if energy_margin < -config_TR["low_energy_margin"] or (not speed_active and state["class"] = "low") {
        set brake_reason to "low_energy". set protection to true.
    }
    if ship:airspeed < config_TR["Propulsion"]["throttle_speed"]*speed_scale or
       (not speed_active and ship:airspeed < max(glide_config["brake_minimum_speed"]*speed_scale,speeds["brake_minimum"])) {
        set brake_reason to "low_speed". set protection to true.
    }
    if phase = "go_around" {
        set brake_reason to "go_around". set protection to true.
    }
    // Last, so that the log names the heat and not an energy reason that would let them open again.
    if (request > 0 or route["airbrake"]) and not protection and not heat_airbrake(true) {
        set brake_reason to "airbrake_heat". set protection to true.
    }
    if protection { set request to 0. }
    local fraction is glide_brake_slew(route["airbrake_fraction"],request,now_time-route["airbrake_update_time"],
        protection,glide_config).
    set route["airbrake_update_time"] to now_time.
    local deployed is glide_brake_deployed(route["airbrake"],fraction,variable,glide_config).
    set route["airbrake_request"] to request.
    set route["airbrake_fraction"] to fraction.
    local deploy_angle is 0.
    if variable { set deploy_angle to glide_deploy_angle(fraction,glide_config). }
    else { set deploy_angle to glide_config["maximum_deploy_angle"]. }
    set route["airbrake_angle"] to deploy_angle.

    // Vertical channel on the circuit legs.
    set route["glide_vertical_active"] to false.
    set route["glide_follow_descent"] to false.
    if (s_turn_allowed or phase = "base") and not terminal_powered_circuit_active(route) {
        local floor_height is 300.
        if phase = "reposition" { set floor_height to 500. }
        local ceiling_height is calculate_glideslope_alt(remaining_distance)-runway_altitude-config_TR["early_descent_margin"].
        local predicted_loss is route["glide_loss_scale"]*(clean_loss+fraction*authority).
        local vertical is glide_vertical_command(ship:altitude-runway_altitude,energy_height,
            state["nominal_energy"],predicted_loss,horizontal_speed,mach_number,q_kpa,floor_height,
            max(floor_height,ceiling_height),glide_config,ship:airspeed,speeds["guard"]).
        set route["glide_vertical_active"] to true.
        set route["glide_vs_command"] to vertical["command"].
        // A low or slow glide flies the commanded descent as a path; the AoA
        // law would hold the high-drag AoA of the slow side.
        set route["glide_follow_descent"] to vertical["guard_active"] or state["class"] = "low".
        set route["target_altitude"] to runway_altitude+vertical["altitude"].
        if debug_due {
            set terminal_route_debug["glide_natural_altitude"] to vertical["natural_altitude"].
            set terminal_route_debug["glide_vertical_reference"] to vertical["reference"].
        }
    }

    set route["glide_nominal_error"] to state["nominal_error"].
    set route["glide_excess_energy"] to state["excess_energy"].
    local debug_data is terminal_route_debug.
    set debug_data["glide_active"] to true.
    set debug_data["brake_fraction"] to fraction.
    set debug_data["brake_angle"] to deploy_angle.
    if debug_due {
        set debug_data["glide_class"] to state["class"].
        set debug_data["brake_request"] to request.
        set debug_data["brake_variable"] to variable.
        set debug_data["brake_authority"] to authority.
        set debug_data["glide_loss_scale"] to route["glide_loss_scale"].
        set debug_data["glide_range_clean"] to state["range_clean"].
        set debug_data["glide_range_nominal"] to state["range_nominal"].
        set debug_data["glide_range_full"] to state["range_full"].
        set debug_data["glide_route_distance"] to glide_target["distance"].
        set debug_data["glide_target_energy"] to glide_target["energy"].
        set debug_data["glide_nominal_error"] to state["nominal_error"].
        set debug_data["glide_excess_energy"] to state["excess_energy"].
        set debug_data["glide_vs_command"] to route["glide_vs_command"].
        set debug_data["glide_measured_loss"] to route["glide_measured_loss"].
        set debug_data["glide_predicted_loss"] to route["glide_predicted_loss"].
        set debug_data["s_turn_active"] to route["s_turn_active"].
        set debug_data["s_turn_offset"] to route["s_turn_offset"].
        set debug_data["route_extension"] to route["route_extension"].
        set debug_data["route_candidate"] to route["route_candidate"].
        set debug_data["shortest_glide_margin"] to route["shortest_glide_margin"].
        set debug_data["shortest_glide_distance"] to route["shortest_glide_distance"].
        set debug_data["glide_planned_loss"] to route["glide_planned_loss"].
        set debug_data["glide_level_aoa"] to route["glide_level_aoa"].
        set debug_data["glide_guard_speed"] to speeds["guard"].
        set debug_data["glide_floor_speed"] to speeds["thrust_floor"].
        set debug_data["glide_turn_reserve"] to energy_plan["turn_work"]+turn_reserve.
    }
    return lex("command",deployed,"mode",brake_mode,"reason",brake_reason).
}

function terminal_route_init {
    parameter force_circuit is false.
    terminal_route_apply_threshold_altitude().
    local config_TR is AVES["TerminalRoute"].
    terminal_profile_for_runway(AVES["glideslope"],calcdistance_m(runway_start,runway_end),AVES["Landing"]).
    terminal_profile_brake_speed(config_TR["ApproachSpeed"],calcdistance_m(runway_start,runway_end),AVES["Landing"],false).
    terminal_profile_for_load(AVES["glideslope"],config_TR,ship:mass).
    local geometry_config is config_TR["Geometry"].
    local arrival_geometry is terminal_route_geometry().
    local final_distance is geometry_config["wide_final_distance"].
    // Blend continuously between a straight-in setup and the full-width
    // circuit.  The cosine curve gives 0%, 50%, and 100% lateral offset at
    // heading errors of 0, 90, and 180 degrees respectively, while keeping
    // the change gentle near both endpoints.  Freeze the result at route
    // initialization so the waypoint cannot move inward while it is chased.
    local rebuilt_circuit is force_circuit and config_TR["GoAround"]["rejoin_full_circuit"] and
        not body_profile_has("wheeled_circuit").
    local bearing_to_final_fix is 0.
    if rebuilt_circuit {
        set bearing_to_final_fix to heading_between(ship:geoposition,
            get_geoposition_along_heading(runway_start,runway_heading+180,final_distance)).
    }
    local alignment_error is terminal_circuit_alignment_error(arrival_geometry["heading_error"],
        rebuilt_circuit,bearing_to_final_fix,compass_for_prograde()).
    local alignment_factor is (1 - cos(alignment_error)) / 2.
    local base_offset is geometry_config["wide_base_offset"] * alignment_factor.
    if body_profile_has("wheeled_circuit") {
        // Capture the inbound ground track while there is still room to
        // descend, and give the turn a usable lateral lead even on retries.
        set final_distance to max(final_distance,18000).
        set base_offset to max(base_offset,200).
    }
    local downwind_extension is geometry_config["wide_downwind_extension"].
    local hold_radius is config_TR["hold_radius"].
    local hold_planning_speed is min(ship:airspeed,config_TR["EnergyPlan"]["circuit_turn_speed"]).
    local hold_gravity is ship:body:mu/(ship:body:radius^2).
    set hold_radius to max(hold_radius,hold_planning_speed^2/
        (hold_gravity*tan(config_TR["EnergyPlan"]["planning_bank"]))).

    local final_fix is get_geoposition_along_heading(runway_start, runway_heading + 180, final_distance).
    local fix_course is terminal_centreline_course(runway_heading,runway_start,final_fix,config_TR).
    local left_base is get_geoposition_along_heading(final_fix, fix_course - 90, base_offset).
    local right_base is get_geoposition_along_heading(final_fix, fix_course + 90, base_offset).
    local middle_downwind is get_geoposition_along_heading(final_fix, fix_course + 180, downwind_extension).
    set fix_course to terminal_centreline_course(runway_heading,runway_start,middle_downwind,config_TR).
    local left_downwind is get_geoposition_along_heading(middle_downwind, fix_course - 90, base_offset*30).
    local right_downwind is get_geoposition_along_heading(middle_downwind, fix_course + 90 , base_offset*30).

    // Use the nearer circuit side.  This makes the first intercept sensible
    // even when the craft reaches terminal guidance from the opposite side of
    // the runway or from behind it.
    local side is "left".
    local base_fix is left_base.
    local downwind_fix is left_downwind.
    local right_side is calcdistance_m(ship:geoposition, right_downwind) < calcdistance_m(ship:geoposition, left_downwind).
    if rebuilt_circuit {
        // After a final that ended across the centreline the nearer side can lie behind the turn: flight 913
        // turned south, crossed to the northern circuit and flew 21 km off to the side.
        local left_turn is abs(normalized_heading_error(heading_between(ship:geoposition,left_downwind),compass_for_prograde())).
        local right_turn is abs(normalized_heading_error(heading_between(ship:geoposition,right_downwind),compass_for_prograde())).
        if abs(left_turn-right_turn) > config_TR["GoAround"]["side_turn_margin"] { set right_side to right_turn < left_turn. }
    }
    if right_side {
        set side to "right".
        set base_fix to right_base.
        set downwind_fix to right_downwind.
    }

    // A four-point hold is less sensitive to an imperfect circular turn than
    // a pure orbit and gives the aircraft a clean exit back to downwind.
    local hold_points is terminal_route_hold_points(downwind_fix,hold_radius).

    local high_energy_config is config_TR["HighEnergyFinal"].
    local high_energy_pitch_pid is pidloop(
        high_energy_config["pitch_kp"],
        high_energy_config["pitch_ki"],
        high_energy_config["pitch_kd"]
    ).
    set high_energy_pitch_pid:minoutput to high_energy_config["minimum_pitch"].
    set high_energy_pitch_pid:maxoutput to high_energy_config["maximum_pitch"].

    local route is lex(
        "phase", "reposition",
        "side", side,
        "final_fix", final_fix,
        "base_fix", base_fix,
        "base_lead_set", false,
        "downwind_fix", downwind_fix,
        "hold_points", hold_points,
        "hold_index", 0,
        "hold_laps", 0,
        "energy_hold_active", false,
        "energy_hold_margin", 0,
        "laythe_circuit_descent", false,
        "laythe_localizer_active", false,
        "laythe_handoff", "",
        "laythe_circuit_start_lf", ship:liquidfuel,
        "hold_radius", hold_radius,
        "hold_segment", hold_radius * 1.42,
        "target_altitude", ship:altitude,
        "remaining_distance", 0,
        "profile_region", "inactive",
        "profile_altitude", 0,
        "profile_gradient", 0,
        "pitch_saturated", false,
        "turn_pitch_limit_active", false,
        "fast_turn_active", false,
        "turn_model_valid", false,
        "turn_model_mode", -1,
        "turn_model_aoa", 0,
        "turn_model_bank", 0,
        "turn_model_rate", 0,
        "turn_model_radius", 0,
        "turn_model_loss", 0,
        "turn_model_required_radius", 0,
        "turn_choice_time", -100,
        "turn_choice_distance", 0,
        "turn_choice_heading_error", 0,
        "turn_choice_sample_time", -100,
        "turn_force_rates", list(),
        "turn_force_signed_rates", list(),
        "turn_force_losses", list(),
        "turn_force_valid", false,
        "turn_force_time", -100,
        "turn_force_altitude", 0,
        "turn_force_speed", 0,
        "turn_force_brakes", brakes,
        "turn_force_gear", gear,
        "turn_force_config_change_time", -100,
        "turn_force_config_refresh", false,
        "turn_force_pending_rates", list(),
        "turn_force_pending_signed_rates", list(),
        "turn_force_pending_losses", list(),
        "turn_force_pending_index", -1,
        "turn_force_pending_time", -100,
        "turn_force_pending_altitude", 0,
        "turn_force_pending_speed", 0,
        "turn_force_calls_time", -1,
        "turn_force_calls_count", 0,
        "turn_diagnostic_reason", "",
        "turn_diagnostic_time", -100,
        "preflare_pullup_active", false,
        "preflare_anticipation_active", false,
        "preflare_predictive_fraction", 0,
        "preflare_pitch_floor_fraction", 0,
        "preflare_arrest_distance", 0,
        "preflare_profile_deficit_height", 0,
        "preflare_absolute_arrest_height", 0,
        "preflare_clearance_margin", 0,
        "preflare_clearance_used", 0,
        "preflare_target_vertical_speed", 0,
    "preflare_preview_seconds", 0,
    "preflare_preview_distance", 0,
    "preflare_preview_feedforward_vs", 0,
    "preflare_altitude_correction", 0,
        "preflare_response_delay", 0,
        "preflare_vertical_deceleration", 0,
    "pullup_far_valid", false,
    "pullup_far_age", -1,
    "pullup_far_time", -100,
    "pullup_far_altitude", 0,
    "pullup_far_speed", 0,
    "pullup_far_lift", 0,
    "pullup_far_raw_accel", 0,
    "pullup_far_accel", 0,
    "pullup_far_configuration_ut", -100,
    "pullup_far_brakes", brakes,
    "pullup_far_gear", gear,
        "descent_recovery_active", false,
        "descent_recovery_trigger", "none",
        "descent_recovery_held", "none",
        "descent_reserve_seconds", 0,
        "preflare_sound", false,
        "preflare_sound_reason", "not_on_preflare_final",
        "preflare_gate_cross_track", 0,
        "preflare_sound_ut", -1,
        "descent_recovery_since", -1,
        "descent_recovery_elapsed", 0,
        "descent_tracking_error", 0,
        "descent_arrest_margin", 0,
        "descent_arrest_height", 0,
        "recovery_throttle_floor", 0,
        "propulsion_mode", "idle",
        "propulsion_throttle", 0,
        "dump_lf_floor", config_TR["RecoveryFuelDump"]["minimum_lf"],
        "dump_lf_paired_floor", config_TR["RecoveryFuelDump"]["minimum_lf"],
        "dump_ox_floor", config_TR["RecoveryFuelDump"]["minimum_ox"],
        "fuel_dump", false,
        "energy_margin", 0,
        "clean_energy_loss", config_TR["EnergyPlan"]["initial_clean_loss"],
        "energy_sample_time", time:seconds,
        "energy_sample_height", terminal_route_energy_height(),
        "energy_sample_position", ship:geoposition,
        "energy_clean_since", time:seconds,
        "margin_sample_time", time:seconds,
        "margin_sample_value", 0,
        "margin_sample_phase", "inactive",
        "margin_rate", 0,
        "brake_energy_margin", 0,
        "energy_assist_reason", "idle",
        "airbrake", false,
        "brake_mode", "inactive",
        "brake_reason", "inactive",
        "brake_pending_since", -1,
        "brake_released_at", -100,
        "gear", false,
        "landing_ready", false,
        "geometry", arrival_geometry,
        "closest_target_distance", 999999999,
        "landing_stable_since", -1,
        "preflare_stable_since", -1,
        "landing_handoff_kind", "none",
        "landing_speed_gate_active", false,
        "landing_pullup_since", -1,
        "landing_corridor_since", -1,"landing_flare_trim",0,"landing_last_flare_vs",0,
        "landing_arrest_request_vs", 0,
        "landing_speed_previous", -1,
        "landing_speed_time", -1,
        "landing_last_desired_vs", 0,
        "landing_pitch_time", -1,"landing_pitch_vs",0,"landing_pitch_command",0,"landing_pitch_acceleration",0,
        "landing_flare_entry_vs", 0,
        "landing_rollout_pitch", 0,
        "landing_rollout_time", -1,
        "go_around_count", 0,
        "go_around_reason", "",
        "go_around_climb_since", -1,"go_around_glide",false,"glide_rejoin",false,
        "circuit_alignment_error", alignment_error,
        "circuit_base_offset", base_offset,
        "circuit_climb_vs", 0,
        "circuit_throttle_scale", 1,
        "low_circuit",false,"powered_circuit", false,
        "high_energy_final_active", false,
        "high_energy_pitch_pid", high_energy_pitch_pid,
        "last_phase_change_time", time:seconds
    ).

    if defined abort_state and abort_state:haskey("active") and abort_state["active"] {
        local dump_config is config_TR["RecoveryFuelDump"].
        set route["dump_lf_floor"] to max(abort_state["lf_reserve"],
            dump_config["minimum_lf"]).
        set route["dump_ox_floor"] to 0.
        if abort_state:haskey("ox_reserve") {
            set route["dump_ox_floor"] to abort_state["ox_reserve"].
        }
    }
    set route["dump_lf_paired_floor"] to terminal_route_paired_lf_dump_floor(
        route["dump_lf_floor"],ship:oxidizer,route["dump_ox_floor"],0,config_TR).

    local glide_active is terminal_glide_active().
    local glide_config is lex().
    if glide_active { set glide_config to config_TR["GlideEnergy"]. }
    route:add("glide_active",glide_active).
    route:add("glide_loss_scale",1).
    if glide_active { set route["glide_loss_scale"] to glide_config["scale_initial"]. }
    // The legacy planner feeds the energy margin and the shortest-route margin
    // that decide thrust. Its 0.22 prior came from AoA-16 flying; the glide
    // controller flies the natural AoA, so start from the straight-flight loss.
    if glide_active { set route["clean_energy_loss"] to glide_config["legacy_clean_loss"]. }
    route:add("glide_scale_logged",route["glide_loss_scale"]).
    route:add("glide_scale_time",time:seconds).
    route:add("glide_scale_energy",terminal_route_energy_height()).
    route:add("glide_scale_position",ship:geoposition).
    route:add("glide_scale_fraction",0).
    route:add("glide_scale_eligible",false).
    route:add("glide_class","inactive").
    route:add("glide_committed",false).
    route:add("glide_probe_time",-100).
    route:add("glide_pending_key","").
    route:add("glide_pending_count",0).
    route:add("glide_reject_log_time",-100).
    route:add("glide_excess_time",-100).
    route:add("glide_scale_model",0).
    route:add("glide_planned_loss",0).
    route:add("glide_level_aoa",8).
    route:add("glide_follow_descent",false).
    route:add("assist_deadband",0).
    route:add("shortest_glide_distance",0).
    if config_TR:haskey("GlideEnergy") {
        // Replaced by the first update; fly() may run before it.
        local speed_config is config_TR["GlideEnergy"].
        route:add("glide_speeds",lex("guard",speed_config["guard_speed"],
            "final_guard",speed_config["final_guard_speed"],"brake_minimum",speed_config["brake_minimum_speed"],
            "thrust_floor",speed_config["thrust_floor_speed"])).
    }
    route:add("glide_geometry_changed",false).
    route:add("glide_vertical_active",false).
    route:add("glide_vs_command",0).
    route:add("glide_nominal_error",0).
    route:add("glide_excess_energy",0).
    route:add("glide_measured_loss",0).
    route:add("glide_predicted_loss",0).
    route:add("shortest_glide_margin",0).
    route:add("shortest_margin_time",-100).
    route:add("airbrake_fraction",0).
    route:add("airbrake_request",0).
    route:add("airbrake_angle",70).
    route:add("airbrake_update_time",time:seconds).
    route:add("s_turn_active",false).
    route:add("s_turn_since",-1).
    route:add("s_turn_side",0).
    route:add("s_turn_offset",0).
    route:add("route_extension",downwind_extension).
    route:add("route_straight_in",false).
    route:add("route_candidate","legacy").

    // A well positioned arrival may join final directly.  All other arrival
    // orientations get a deliberately wide downwind/base/final setup. With
    // glide management a far aligned arrival flies a straight-in route to
    // the final fix instead: a 100 km "final" from the TEAM interface left
    // the excess energy to a dive at the runway (flight 543).
    local direct_final_limit is 999999999.
    if glide_active { set direct_final_limit to glide_config["direct_final_max_along_track"]. }
    // An arrival too high to reach the preflare at the allowed sink loses its
    // energy on a route first. Flight 507 joined final at 16 km and 4,400 m
    // and crossed the threshold 286 m up.
    local direct_final_feasible is true.
    if glide_active and arrival_geometry["along_track"] > AVES["glideslope"]["preflare_start"] and
       arrival_geometry["altitude"] > config_TR["FinalEnergyGate"]["minimum_clearance"] and
       ship:altitude > calculate_glideslope_alt(arrival_geometry["along_track"]) {
        set direct_final_feasible to terminal_final_descent_feasible(
            arrival_geometry["along_track"],arrival_geometry["altitude"],AVES["glideslope"]["preflare_start"],
            calculate_glideslope_alt(AVES["glideslope"]["preflare_start"])-runway_altitude,
            sqrt(max(0,ship:velocity:surface:mag^2-ship:verticalspeed^2))*max(0,cos(arrival_geometry["heading_error"])),
            abs(glide_config["final_catch_up_vs"]),config_TR["FinalEnergyGate"]["capture_time_reserve"]).
    }
    if direct_final_feasible and (not force_circuit) and
       arrival_geometry["along_track"] > geometry_config["direct_final_min_along_track"] and
       arrival_geometry["along_track"] <= direct_final_limit and
       abs(arrival_geometry["cross_track"]) < geometry_config["direct_final_cross_track"] and
       abs(arrival_geometry["heading_error"]) < geometry_config["direct_final_heading_error"] {
        set route["phase"] to "final".
    }

    // Size the first route to the glide range from wherever terminal
    // guidance starts: a downwind extension or a straight-in, chosen so the
    // nominal airbrake fraction absorbs the energy.
    if glide_active {
        terminal_glide_refresh_table(route,true).
        local init_speed_scale is terminal_mass_speed_scale(ship:mass,config_TR).
        local init_reference_speed is config_TR["target_speed"]*init_speed_scale.
        set route["shortest_glide_margin"] to terminal_glide_shortest_margin(route,arrival_geometry,init_reference_speed).
        if route["phase"] = "reposition" and not force_circuit {
            local init_target is terminal_glide_target(route,terminal_route_remaining_distance(route),
                init_speed_scale,init_reference_speed).
            local init_state is glide_energy_state(route["glide_table"],terminal_route_energy_height(),
                init_target["energy"],init_target["distance"],route["glide_loss_scale"],glide_config).
            terminal_glide_probe(route,init_state,true).
        }
    }

    // Low-energy arrivals still enter through reposition and the circuit.
    // Skipping directly to base can demand an infeasible high-speed intercept
    // before the craft has established a usable approach geometry.
    // Log the configured geometry once. Live samples already record profile
    // region/altitude/gradient and control ownership at normal cadence.
    flight_log_event("terminal_profile_config","steep_gradient="+AVES["glideslope"]["angle1"]+
        "|shallow_gradient="+AVES["glideslope"]["angle2"]+"|steep_intercept="+AVES["glideslope"]["target1"]+
        "|preflare_start="+AVES["glideslope"]["preflare_start"]+"|preflare_end="+AVES["glideslope"]["preflare_end"]+
        "|shallow_aimpoint="+AVES["glideslope"]["shallow_aimpoint"]+
        "|go_around_enabled="+config_TR["GoAround"]["enabled"]+"|glide_energy="+route["glide_active"]+
        "|brake_engage_confirm="+config_TR["BrakeTiming"]["engage_confirm"]+
        "|brake_release_dwell="+config_TR["BrakeTiming"]["release_dwell"]+
        "|brake_overspeed_margin="+config_TR["BrakeTiming"]["overspeed_margin"]).
    set terminal_route_debug["active"] to true.
    set terminal_route_debug["phase"] to route["phase"].
    set terminal_route_debug["side"] to route["side"].
    return route.
}

function terminal_route_current_target {
    parameter route.
    local phase is route["phase"].
    if phase = "reposition" or phase = "downwind" or phase = "go_around" {
        return route["downwind_fix"].
    }
    if phase = "intercept" or phase = "hold" {
        return route["hold_points"][route["hold_index"]].
    }
    if phase = "base" {
        if not route["laythe_localizer_active"] { return route["base_fix"]. }
        local along_track is route["geometry"]["along_track"].
        local lookahead is max(3500,ship:velocity:surface:mag*20).
        return get_geoposition_along_heading(runway_start,runway_heading+180,max(0,along_track-lookahead)).
    }

    // On final, aim at a point on the extended centreline.  The aim point
    // is now allowed to sit farther out when the aircraft is still distant,
    // so alignment begins sooner and is less likely to be a late correction.
    local config_TR is AVES["TerminalRoute"].
    local distance is calcdistance_m(ship:geoposition, runway_start).
    local lead_distance is distance * config_TR["final_lead_fraction"].
    if abs(normalized_heading_error(heading_to_target(runway_start),
        terminal_centreline_course(runway_heading,runway_start,ship:geoposition,config_TR))) < 3 {
        set lead_distance to distance * (config_TR["final_lead_fraction"] * 0.5).
    }
    set lead_distance to max(0,min(min(lead_distance,config_TR["final_lead_max"]),distance - config_TR["Geometry"]["final_target_lookahead"])).
    return get_geoposition_along_heading(runway_start, runway_heading + 180, lead_distance).
}

// Refresh three of the nine candidates per guidance update. A complete set
// uses one altitude/speed/configuration; the previous set remains available
// during routine refreshes. No trajectory integration is involved.
function terminal_route_refresh_turn_forces {
    parameter route, energy_config.
    if not addons:available("FAR") {
        set route["turn_force_valid"] to false.
        set route["turn_force_pending_index"] to -1.
        return.
    }
    if not addons:far:hassuffix("AEROFORCEAT") {
        set route["turn_force_valid"] to false.
        set route["turn_force_pending_index"] to -1.
        return.
    }
    if brakes <> route["turn_force_brakes"] or gear <> route["turn_force_gear"] {
        local previous_age is -1.
        if route["turn_force_valid"] {
            set previous_age to round(time:seconds-route["turn_force_time"],1).
        }
        flight_log_event("terminal_turn_far_refresh","reason=configuration_change|from_brakes="+
            route["turn_force_brakes"]+"|to_brakes="+brakes+
            "|from_gear="+route["turn_force_gear"]+"|to_gear="+gear+
            "|retained_prediction="+route["turn_force_valid"]+
            "|previous_age="+previous_age).
        set route["turn_force_brakes"] to brakes.
        set route["turn_force_gear"] to gear.
        set route["turn_force_config_change_time"] to time:seconds.
        set route["turn_force_config_refresh"] to true.
        set route["turn_force_pending_index"] to -1.
    }
    // Keep the last completed prediction while FAR's new configuration
    // settles, subject to a bounded age and flight-state drift.
    local altitude_drift is abs(ship:altitude-route["turn_force_altitude"]).
    local speed_drift is abs(ship:airspeed-route["turn_force_speed"]).
    local stale_multiplier is 2.
    local stale_time_multiplier is 2.
    if route["turn_force_config_refresh"] {
        set stale_multiplier to 3.
        set stale_time_multiplier to 4.
    }
    if route["turn_force_pending_index"] >= 0 and (
       time:seconds-route["turn_force_pending_time"] > 1 or
       abs(ship:altitude-route["turn_force_pending_altitude"]) >
           energy_config["turn_model_refresh_altitude"] or
       abs(ship:airspeed-route["turn_force_pending_speed"]) >
           energy_config["turn_model_refresh_speed"]) {
        set route["turn_force_pending_index"] to -1.
    }
    if route["turn_force_valid"] and (
       altitude_drift > stale_multiplier*energy_config["turn_model_refresh_altitude"] or
       speed_drift > stale_multiplier*energy_config["turn_model_refresh_speed"] or
       time:seconds-route["turn_force_time"] >
           stale_time_multiplier*energy_config["turn_model_refresh_time"]) {
        set route["turn_force_valid"] to false.
    }
    // Start a new set after FAR's brake or gear animation has settled.
    if time:seconds-route["turn_force_config_change_time"] <
       energy_config["turn_model_config_settle_time"] { return. }
    if route["turn_force_pending_index"] < 0 and (
       route["turn_force_config_refresh"] or not route["turn_force_valid"] or
       altitude_drift > energy_config["turn_model_refresh_altitude"] or
       speed_drift > energy_config["turn_model_refresh_speed"] or
       time:seconds-route["turn_force_time"] >= energy_config["turn_model_refresh_time"]) {
        set route["turn_force_pending_index"] to 0.
        set route["turn_force_pending_time"] to time:seconds.
        set route["turn_force_pending_rates"] to list().
        set route["turn_force_pending_signed_rates"] to list().
        set route["turn_force_pending_losses"] to list().
        set route["turn_force_pending_altitude"] to ship:altitude.
        set route["turn_force_pending_speed"] to ship:airspeed.
    }
    if route["turn_force_pending_index"] < 0 { return. }
    if route["turn_force_calls_time"] <> time:seconds {
        set route["turn_force_calls_time"] to time:seconds.
        set route["turn_force_calls_count"] to 0.
    }
    local vessel_forward is ship:facing:forevector:normalized.
    local vessel_top is ship:facing:topvector:normalized.
    local vessel_right is vcrs(vessel_top,vessel_forward):normalized.
    local pitch_axis is vcrs(vessel_right,vessel_forward):normalized.
    local gravity_value is ship:body:mu/(ship:body:radius^2).
    until route["turn_force_calls_count"] >= energy_config["turn_model_far_calls_per_update"] or
          route["turn_force_pending_index"] >= 9 {
        local mode_index is route["turn_force_pending_index"].
        local sample_aoa is terminal_turn_sample_aoa(mode_index,route["turn_force_pending_speed"]).
        local sample_bank is 30+15*mod(mode_index,3).
        local bank_axis is pitch_axis*cos(sample_bank)+vessel_right*sin(sample_bank).
        local sample_velocity is route["turn_force_pending_speed"]*(
            vessel_forward*cos(sample_aoa)+bank_axis*sin(sample_aoa)).
        local far_force is addons:far:aeroforceat(route["turn_force_pending_altitude"],sample_velocity).
        local metrics is terminal_turn_force_metrics(far_force,vessel_right,vessel_top,
            vessel_forward,sample_aoa,sample_bank,route["turn_force_pending_speed"],gravity_value).
        route["turn_force_pending_rates"]:add(metrics["rate_mass"]).
        route["turn_force_pending_signed_rates"]:add(metrics["signed_rate_mass"]).
        route["turn_force_pending_losses"]:add(metrics["loss_mass"]).
        set route["turn_force_pending_index"] to mode_index+1.
        set route["turn_force_calls_count"] to route["turn_force_calls_count"]+1.
    }
    if route["turn_force_pending_index"] >= 9 {
        local first_valid is not route["turn_force_valid"] or
            route["turn_force_config_refresh"].
        set route["turn_force_rates"] to route["turn_force_pending_rates"].
        set route["turn_force_signed_rates"] to route["turn_force_pending_signed_rates"].
        set route["turn_force_losses"] to route["turn_force_pending_losses"].
        set route["turn_force_altitude"] to route["turn_force_pending_altitude"].
        set route["turn_force_speed"] to route["turn_force_pending_speed"].
        set route["turn_force_valid"] to true.
        set route["turn_force_config_refresh"] to false.
        set route["turn_force_time"] to time:seconds.
        set route["turn_force_pending_index"] to -1.
        if first_valid {
            flight_log_event("terminal_turn_far_sample","valid=true|altitude="+
                round(route["turn_force_altitude"],1)+"|airspeed="+
                round(route["turn_force_speed"],1)+"|brakes="+brakes+
                "|gear="+gear+"|"+terminal_turn_sample_detail(route)).
        }
    }
}

function terminal_route_clear_turn_model {
    parameter route.
    // An invalid model is already cleared: every field is set together.
    if not route["turn_model_valid"] and route["turn_model_mode"] < 0 { return. }
    set route["turn_model_valid"] to false.
    set route["turn_model_mode"] to -1.
    set route["turn_model_aoa"] to 0.
    set route["turn_model_bank"] to 0.
    set route["turn_model_rate"] to 0.
    set route["turn_model_radius"] to 0.
    set route["turn_model_loss"] to 0.
    set route["turn_model_required_radius"] to 0.
}

// Report the first rejection and then at most once every 15 seconds while
// the same reason persists. The full signed sample is included only when
// a completed FAR set still produces no usable turn mode.
function terminal_route_log_turn_rejection {
    parameter route, reason, nominal_bank, heading_error, target_distance.
    if reason = route["turn_diagnostic_reason"] and
       time:seconds-route["turn_diagnostic_time"] < 15 { return. }
    set route["turn_diagnostic_reason"] to reason.
    set route["turn_diagnostic_time"] to time:seconds.
    local detail is "reason="+reason+"|phase="+route["phase"]+
        "|altitude="+round(ship:altitude,1)+"|airspeed="+round(ship:airspeed,1)+
        "|mass="+round(ship:mass,2)+"|distance="+round(target_distance,1)+
        "|heading_error="+round(heading_error,1)+"|nominal_bank="+round(nominal_bank,1)+
        "|sample_valid="+route["turn_force_valid"]+
        "|sample_age="+round(time:seconds-route["turn_force_time"],1)+
        "|pending="+route["turn_force_pending_index"]+
        "|brakes="+brakes+"|gear="+gear.
    if reason = "no_usable_rate" {
        set detail to detail+"|sample_altitude="+round(route["turn_force_altitude"],1)+
            "|sample_speed="+round(route["turn_force_speed"],1)+
            "|"+terminal_turn_sample_detail(route).
    }
    flight_log_event("terminal_turn_reject",detail).
}

function terminal_route_choose_turn {
    parameter route, turn_target, target_distance,
        target_heading is heading_between(ship:geoposition,turn_target),
        track_course is compass_for_prograde().
    local prior_mode is route["turn_model_mode"].
    if ship:altitude < 7000 or route["phase"] = "final" or route["phase"] = "go_around" or
       not ship:body:atm:exists or ship:altitude >= ship:body:atm:height or
       ship:airspeed < 100 {
        terminal_route_clear_turn_model(route).
        if prior_mode >= 0 { flight_log_event("terminal_turn_model","mode=-1|reason=outside_envelope"). }
        return.
    }
    local config_TR is AVES["TerminalRoute"].
    local energy_config is config_TR["EnergyPlan"].
    local heading_error is normalized_heading_error(target_heading,track_course).
    local nominal_bank is terminal_route_bank_command(target_heading,config_TR,track_course).
    if abs(nominal_bank) < energy_config["turn_model_min_bank"] {
        terminal_route_log_turn_rejection(route,"small_turn",nominal_bank,heading_error,target_distance).
        terminal_route_clear_turn_model(route).
        if prior_mode >= 0 { flight_log_event("terminal_turn_model","mode=-1|reason=small_turn"). }
        return.
    }
    terminal_route_refresh_turn_forces(route,energy_config).
    if not route["turn_force_valid"] {
        terminal_route_log_turn_rejection(route,"far_sample_pending",nominal_bank,heading_error,target_distance).
        terminal_route_clear_turn_model(route).
        if prior_mode >= 0 { flight_log_event("terminal_turn_model","mode=-1|reason=far_sample_pending"). }
        return.
    }
    if route["turn_model_valid"] and route["turn_force_time"] = route["turn_choice_sample_time"] and
       time:seconds-route["turn_choice_time"] < 0.5 and
       abs(target_distance-route["turn_choice_distance"]) < 250 and
       abs(heading_error-route["turn_choice_heading_error"]) < 3 {
        local cached is terminal_turn_sample(route["turn_force_rates"],route["turn_force_losses"],
            prior_mode,ship:mass,ship:airspeed).
        set route["turn_model_rate"] to cached["rate"].
        set route["turn_model_radius"] to cached["radius"].
        set route["turn_model_loss"] to cached["loss"].
        set route["turn_model_required_radius"] to target_distance/
            (2*sin(min(90,max(1,abs(heading_error))))) *
            energy_config["turn_radius_safety_fraction"].
        return.
    }
    local choice is terminal_turn_choice(route["turn_force_rates"],route["turn_force_losses"],
        ship:airspeed,ship:mass,
        target_distance,heading_error,prior_mode,energy_config).
    terminal_route_clear_turn_model(route).
    set route["turn_choice_time"] to time:seconds.
    set route["turn_choice_distance"] to target_distance.
    set route["turn_choice_heading_error"] to heading_error.
    set route["turn_choice_sample_time"] to route["turn_force_time"].
    if choice["valid"] {
        set route["turn_diagnostic_reason"] to "".
        set route["turn_model_valid"] to true.
        set route["turn_model_mode"] to choice["mode"].
        // The angle the forces were sampled at, not the one for the speed since then.
        set route["turn_model_aoa"] to terminal_turn_sample_aoa(choice["mode"],route["turn_force_speed"]).
        set route["turn_model_bank"] to choice["bank"].
        set route["turn_model_rate"] to choice["rate"].
        set route["turn_model_radius"] to choice["radius"].
        set route["turn_model_loss"] to choice["loss"].
        set route["turn_model_required_radius"] to choice["required_radius"].
    } else {
        terminal_route_log_turn_rejection(route,"no_usable_rate",nominal_bank,heading_error,target_distance).
    }
    if route["turn_model_mode"] <> prior_mode {
        local signed_rate_mass is 0.
        if route["turn_model_mode"] >= 0 {
            set signed_rate_mass to route["turn_force_signed_rates"][route["turn_model_mode"]].
        }
        flight_log_event("terminal_turn_model","phase="+route["phase"]+
            "|mode="+route["turn_model_mode"]+"|aoa="+route["turn_model_aoa"]+
            "|bank="+route["turn_model_bank"]+"|rate="+round(route["turn_model_rate"],3)+
            "|signed_rate_mass="+round(signed_rate_mass,2)+
            "|radius="+round(route["turn_model_radius"],1)+
            "|distance="+round(target_distance,1)).
    }
}

function terminal_route_remaining_distance {
    parameter route, route_target is terminal_route_current_target(route),
        distance is calcdistance_m(ship:geoposition,route_target).
    local phase is route["phase"].
    if phase = "final" { return calcdistance_m(ship:geoposition, runway_start). }
    if phase = "base" and route["laythe_localizer_active"] {
        return distance + calcdistance_m(route_target,runway_start).
    }
    // From the active target, add the legs still behind it.
    local fix_legs is terminal_route_legs(route).
    local remaining is distance + fix_legs["base"] + fix_legs["final"].
    if phase = "base" { return remaining. }
    set remaining to remaining + fix_legs["downwind"].
    if phase = "intercept" or phase = "hold" {
        local segments is 4.
        if phase = "hold" { set segments to 4 - route["hold_index"]. }
        set remaining to remaining + route["hold_segment"] * segments +
            calcdistance_m(route["hold_points"][0], route["downwind_fix"]).
    }
    return remaining.
}

function terminal_route_update {
    parameter route.
    local config_TR is AVES["TerminalRoute"].
    if route["phase"] = "go_around" {
        if not route:haskey("go_around_climb_since") { set route["go_around_climb_since"] to -1. }
        local climb_gate is terminal_go_around_climb_gate(route["phase"],ship:verticalspeed,
            route["go_around_climb_since"],time:seconds,config_TR["GoAround"],
            route:haskey("go_around_glide") and route["go_around_glide"]).
        set route["go_around_climb_since"] to climb_gate["since"].
        if climb_gate["ready"] { set route to terminal_route_rejoin_team(route). }
    }
    local dump_config is config_TR["RecoveryFuelDump"].

    // The circuit after a go-around costs more at the higher speed of a nose-heavy craft:
    // flight 816 (47 t) burned 230 LF and came down 9 km short.
    // It also grows with the mass: flight 909 (49 t) kept 450 LF, burned 180 on the first approach
    // and had too little left for the go-around it needed.
    set route["dump_lf_floor"] to dump_config["minimum_lf"]*elevon_limit["speed_scale"]^2.
    if body_breathable() {
        set route["dump_lf_floor"] to route["dump_lf_floor"]*max(1,ship:mass/max(1,config_TR["max_landing_mass"])).
    }
    set route["dump_ox_floor"] to dump_config["minimum_ox"].
    local abort_active is defined abort_state and abort_state:haskey("active") and abort_state["active"].
    if abort_active {
        // The reentry loop has normally just checked the engines.
        if not abort_state:haskey("last_failure_refresh") or time:seconds-abort_state["last_failure_refresh"] > 0.2 {
            set abort_state to abort_refresh_state(abort_state).
        }
        set route["dump_lf_floor"] to max(abort_state["lf_reserve"],route["dump_lf_floor"]).
        set route["dump_ox_floor"] to 0.
        if abort_state:haskey("ox_reserve") {
            set route["dump_ox_floor"] to abort_state["ox_reserve"].
        }
    }
    local debug_data is terminal_route_debug.
    local debug_due is terminal_route_debug_due(route).
    local contact is ship:status = "LANDED" or ship:status = "SPLASHED".
    local atmospheric_descent is false.
    if defined step and step = "TEAM" and ship:verticalspeed < 0 and not contact and
       ship:body:atm:exists and ship:altitude < ship:body:atm:height {
        set atmospheric_descent to true.
    }
    local healthy_rapiers is 0.
    if atmospheric_descent {
        set healthy_rapiers to terminal_route_healthy_rapier_count().
        terminal_profile_check_thrust(route,healthy_rapiers).
    }
    set route["dump_lf_paired_floor"] to terminal_route_paired_lf_dump_floor(
        route["dump_lf_floor"],ship:oxidizer,route["dump_ox_floor"],healthy_rapiers,config_TR).
    local speed_scale is terminal_mass_speed_scale(ship:mass,config_TR).
    terminal_route_measure_energy(route).
    local geometry is terminal_route_geometry().
    set route["geometry"] to geometry.
    local wheeled_circuit is body_profile_has("wheeled_circuit").
    if wheeled_circuit and route["phase"] = "base" and not route["laythe_localizer_active"] and
       (calcdistance_m(ship:geoposition,route["base_fix"]) < 9000 or
        abs(geometry["heading_error"]) < 30 and abs(geometry["cross_track"]) < 3500) {
        set route["laythe_localizer_active"] to true.
        set route["closest_target_distance"] to 999999999.
        flight_log_event("laythe_localizer","state=intercept|along_track="+round(geometry["along_track"],1)+
            "|cross_track="+round(geometry["cross_track"],1)+"|heading_error="+round(geometry["heading_error"],1)+
            "|liquid_fuel="+round(ship:liquidfuel,1)).
    }
    terminal_base_lead_update(route,geometry,speed_scale,config_TR["ApproachSpeed"]["target_speed"]*speed_scale,compass_for_prograde()).
    local energy_phase is route["phase"].
    // Follows route["phase"]; read again wherever this update can change it.
    local phase is energy_phase.
    local energy_hold_index is route["hold_index"].
    local route_target is terminal_route_current_target(route).
    local target_distance is calcdistance_m(ship:geoposition, route_target).
    local target_heading is heading_between(ship:geoposition,route_target).
    local track_course is compass_for_prograde().
    terminal_route_choose_turn(route,route_target,target_distance,target_heading,track_course).
    local remaining_distance is geometry["distance"].
    if phase <> "final" { set remaining_distance to terminal_route_remaining_distance(route,route_target,target_distance). }
    local profile_altitude is calculate_glideslope_alt(remaining_distance).
    local speed_active is terminal_speed_control_active(phase,remaining_distance,config_TR["ApproachSpeed"]).
    local reference_speed is config_TR["target_speed"].
    if speed_active { set reference_speed to config_TR["ApproachSpeed"]["target_speed"]. }
    set reference_speed to reference_speed*speed_scale.
    local energy_plan is terminal_route_energy_plan(route,reference_speed,route_target,target_distance,
        remaining_distance,target_heading,track_course).
    local target_energy is energy_plan["required"].
    local energy_margin is terminal_route_energy_height() - target_energy.

    local target_altitude is profile_altitude.
    local speed is max(ship:airspeed, config_TR["time_to_go_min_speed"]).
    if phase = "reposition" or phase = "intercept" or phase = "hold" or phase = "go_around" {
        local hold_time is max(remaining_distance / speed, config_TR["time_to_go_min"]).
        local descent_time is min(hold_time, config_TR["hold_descent_time_limit"]).
        local descent_target is ship:altitude - config_TR["hold_descent_rate"] * descent_time.
        set target_altitude to min(profile_altitude - config_TR["early_descent_margin"], descent_target).
        set target_altitude to max(target_altitude, runway_altitude + 500).
    } else if phase = "downwind" or phase = "base" {
        local downwind_time is max(remaining_distance / speed, config_TR["time_to_go_min"]).
        local descent_target is ship:altitude - config_TR["downwind_descent_rate"] * min(downwind_time, config_TR["downwind_descent_time_limit"]).
        set target_altitude to min(profile_altitude - config_TR["early_descent_margin"], descent_target).
        set target_altitude to max(target_altitude, runway_altitude + 300).
    } else if phase = "final" {
        local final_time is max(remaining_distance / speed, config_TR["final_time_to_go_min"]).
        local descent_target is ship:altitude - config_TR["final_descent_rate"] * min(final_time, config_TR["final_descent_time_limit"]).
        set target_altitude to min(profile_altitude, descent_target).
        set target_altitude to max(target_altitude, runway_altitude + 100).
    }
    local laythe_base_ceiling is 0.
    if wheeled_circuit and (phase = "base" or phase = "downwind") {
        local capture_distance is AVES["glideslope"]["preflare_start"].
        local final_fix_distance is terminal_route_legs(route)["final"].
        local planning_speed is max(ship:velocity:surface:mag,config_TR["ApproachSpeed"]["target_speed"]*speed_scale).
        set laythe_base_ceiling to terminal_laythe_base_ceiling(final_fix_distance,capture_distance,
            calculate_glideslope_alt(capture_distance),planning_speed,abs(config_TR["final_profile_min_vertical_speed"]),
            config_TR["FinalEnergyGate"]["capture_time_reserve"]).
        local terrain_floor is max(runway_altitude,ship:geoposition:terrainheight) + 500.
        set target_altitude to min(target_altitude,max(terrain_floor,laythe_base_ceiling)).
    }
    local circuit_state is lex("throttle_scale",1,"climb_vs",0,"descent_vs",0,"ceiling",0,"path",0).
    local powered_circuit is terminal_powered_circuit_active(route).
    if powered_circuit {
        set circuit_state to terminal_powered_circuit_state(route,remaining_distance,
            energy_margin < -config_TR["low_energy_margin"],config_TR).
        if phase = "base" or phase = "downwind" {
            local circuit_terrain_floor is max(runway_altitude,ship:geoposition:terrainheight) + 500.
            set target_altitude to min(target_altitude,max(circuit_terrain_floor,circuit_state["path"])).
        }
    }
    if phase = "go_around" {
        set target_altitude to max(target_altitude,runway_altitude + config_TR["GoAround"]["target_altitude"]).
    }

    set route["remaining_distance"] to remaining_distance.
    set route["target_altitude"] to target_altitude.
    set route["energy_margin"] to energy_margin.

    local phase_elapsed is time:seconds - route["last_phase_change_time"].
    local captured_target is terminal_route_waypoint_captured(route,target_distance).


    // The powered circuit's outbound leg climbs on purpose and passes abeam
    // the runway, where the direct-to-runway check called it high; its climb
    // ceiling already bounds it to a path it can descend (simulator).
    // With glide management the reposition leg is sized to the energy and
    // has S-turns; the straight-to-runway check would call it high.
    local direct_energy_phase is phase = "final" or phase = "base" or
        (phase = "reposition" and not powered_circuit and not route["glide_active"]).
    // Nothing reads the direct-to-runway energy on the other circuit legs.
    local final_energy is lex().
    if direct_energy_phase or phase = "intercept" or phase = "hold" {
        set final_energy to terminal_route_final_energy_check(route,geometry,speed_scale).
        set route["energy_hold_margin"] to final_energy["margin"].
    }
    if direct_energy_phase and final_energy["hold_needed"] and not route["landing_ready"] and
       // A hold lap costs more energy than a modest excess (flights 355 and 373
       // ended in engines after one); the high-energy final takes the rest.
       (not route["glide_active"] or final_energy["profile_excess"] > config_TR["GlideEnergy"]["hold_min_excess"]) and
       terminal_laythe_retry_allowed(route,"final_energy_hold") {
        local excess_action is "hold".
        if route["glide_active"] {
            set excess_action to terminal_glide_excess_action(route,geometry,remaining_distance,speed_scale,reference_speed).
        }
        if excess_action = "route" {
            terminal_route_change_phase(route,"reposition").
            set route["glide_committed"] to false.
            set route["glide_probe_time"] to time:seconds.
            set phase_elapsed to 0.
            set target_distance to calcdistance_m(ship:geoposition,terminal_route_current_target(route)).
            // Judged against the leg just left.
            set captured_target to false.
        } else if excess_action = "hold" {
            set route["energy_hold_active"] to true.
            set route["hold_index"] to 0.
            terminal_route_change_phase(route,"intercept").
            set phase_elapsed to 0.
            set target_distance to calcdistance_m(ship:geoposition,terminal_route_current_target(route)).
            flight_log_event("terminal_energy_hold","active=true|reason=final_excess|direct_margin="+
                round(final_energy["margin"],1)+"|profile_excess="+round(final_energy["profile_excess"],1)+
                "|airspeed="+round(ship:airspeed,1)+"|along_track="+round(geometry["along_track"],1)+
                "|required_sink="+round(final_energy["required_sink"],2)+
                "|capture_time="+round(final_energy["capture_time"],1)).
        }
    }

    set phase to route["phase"].
    if phase = "reposition" {
        if captured_target {
            terminal_route_change_phase(route,"base").
        }
    } else if phase = "intercept" {
        // A low-energy craft must not spend more time intercepting a hold
        // point.  Go directly to the downwind leg and preserve its energy.
        if (route["energy_hold_active"] and final_energy["ready"]) or
           (route["energy_hold_active"] and final_energy["clearance"] < config_TR["FinalEnergyGate"]["minimum_clearance"]) or
           (not route["energy_hold_active"] and energy_margin < -config_TR["low_energy_margin"]) {
            if route["energy_hold_active"] {
                flight_log_event("terminal_energy_hold","active=false|reason=intercept_exit|direct_margin="+
                    round(final_energy["margin"],1)+"|profile_excess="+round(final_energy["profile_excess"],1)).
            }
            set route["energy_hold_active"] to false.
            terminal_route_change_phase(route,"downwind").
        } else if phase_elapsed > config_TR["phase_change_delay"] and target_distance < config_TR["intercept_hold_distance"] {
            set route["phase"] to "hold".
            set route["hold_index"] to 1.
            set route["last_phase_change_time"] to time:seconds.
            set route["closest_target_distance"] to 999999999.
        }
    } else if phase = "hold" {
        // A low-energy aircraft leaves the hold immediately.  A high-energy
        // aircraft completes as many full circuits as necessary before exit.
        if (route["energy_hold_active"] and final_energy["ready"]) or
           (route["energy_hold_active"] and final_energy["clearance"] < config_TR["FinalEnergyGate"]["minimum_clearance"]) or
           (not route["energy_hold_active"] and energy_margin < -config_TR["low_energy_margin"]) {
            if route["energy_hold_active"] {
                flight_log_event("terminal_energy_hold","active=false|reason=hold_exit|laps="+
                    route["hold_laps"]+"|direct_margin="+round(final_energy["margin"],1)+
                    "|profile_excess="+round(final_energy["profile_excess"],1)).
            }
            set route["energy_hold_active"] to false.
            terminal_route_change_phase(route,"downwind").
        } else if phase_elapsed > config_TR["phase_change_delay"] and target_distance < config_TR["intercept_hold_distance"] {
            set route["hold_index"] to route["hold_index"] + 1.
            if route["hold_index"] > 3 {
                set route["hold_index"] to 0.
                set route["hold_laps"] to route["hold_laps"] + 1.
                flight_log_event("terminal_hold_lap","laps="+route["hold_laps"]+
                    "|direct_margin="+round(final_energy["margin"],1)+
                    "|profile_excess="+round(final_energy["profile_excess"],1)).
                if (route["energy_hold_active"] and final_energy["ready"]) or
                   (not route["energy_hold_active"] and energy_margin < config_TR["hold_exit_energy"]) {
                    set route["energy_hold_active"] to false.
                    terminal_route_change_phase(route,"downwind").
                }
            }
        }
    } else if phase = "downwind" and phase_elapsed > config_TR["phase_change_delay"] and captured_target {
        terminal_route_change_phase(route,"base").
    } else if phase = "base" and phase_elapsed > config_TR["phase_change_delay"] {
        local join_final is captured_target.
        if wheeled_circuit {
            local capture_distance is AVES["glideslope"]["preflare_start"].
            set join_final to route["laythe_localizer_active"] and geometry["along_track"] > capture_distance and
                abs(geometry["cross_track"]) <= 1000 and abs(geometry["heading_error"]) <= 15.
            if not join_final and route["laythe_localizer_active"] and geometry["along_track"] <= capture_distance+2500 and
               terminal_route_go_around_allowed(route,"laythe_localizer_missed") and
               terminal_laythe_retry_allowed(route,"laythe_localizer_missed") {
                set route["go_around_reason"] to "laythe_localizer_missed".
                set route["go_around_count"] to route["go_around_count"]+1.
                terminal_route_change_phase(route,"go_around").
            }
        }
        if join_final {
            terminal_route_change_phase(route,"final").
            // The circuit-entry check for a later flight: how far above the
            // profile, how fast and with how much energy the final starts,
            // and whether this is a circuit flown after a go-around.
            flight_log_event("terminal_final_descent_plan","feasible="+final_energy["descent_feasible"]+
                "|go_arounds="+route["go_around_count"]+"|altitude="+round(geometry["altitude"],1)+
                "|airspeed="+round(ship:airspeed,1)+"|energy_margin="+round(energy_margin,1)+
                "|direct_energy_margin="+round(final_energy["margin"],1)+
                "|required_sink="+round(final_energy["required_sink"],2)+
                "|capture_time="+round(final_energy["capture_time"],1)+
                "|profile_excess="+round(final_energy["profile_excess"],1)+
                "|planning_closure="+round(final_energy["planning_closure"],1)+
                "|laythe_base_ceiling="+round(laythe_base_ceiling,1)+
                "|along_track="+round(geometry["along_track"],1)+"|cross_track="+round(geometry["cross_track"],1)+
                "|heading_error="+round(geometry["heading_error"],1)+"|liquid_fuel="+round(ship:liquidfuel,1)).
        }
    }

    set phase to route["phase"].
    local direct_distance is geometry["distance"].
    local direct_profile is calculate_glideslope_profile(direct_distance).
    local surface_clearance is terminal_route_surface_clearance(ship:altitude,runway_altitude,
        ship:geoposition:terrainheight).
    local descent_recovery_active is false.
    local preflare_capture is lex().
    // Sink arrest, preflare anticipation and the go-around decision act only
    // on final. On the circuit legs they run when a log sample is close, and
    // once after final to close whatever state it left open.
    if phase = "final" or debug_due or route["preflare_anticipation_active"] or
       route["descent_recovery_active"] or route["pullup_far_valid"] {
    local recovery_closure_speed is sqrt(max(0,ship:velocity:surface:mag^2-ship:verticalspeed^2)) *
        max(0,cos(geometry["heading_error"])).
    local preview_enabled is phase = "final" and
        not route["high_energy_final_active"] and not route["landing_ready"] and not contact.
    local final_profile_command is terminal_final_profile_command(direct_distance,ship:altitude,
        recovery_closure_speed,ship:mass,config_TR,AVES["glideslope"],runway_altitude,preview_enabled,
        route["glide_active"]).
    local recovery_wanted_vs is final_profile_command["desired_vs"].
    if route["high_energy_final_active"] {
        local high_energy_config is config_TR["HighEnergyFinal"].
        local recovery_high_energy is calculate_high_energy_final_command(geometry["altitude"],direct_distance,
            recovery_closure_speed,calculate_glideslope_alt(high_energy_config["aim_distance"])-runway_altitude,
            high_energy_config).
        set recovery_wanted_vs to recovery_high_energy["desired_vertical_speed"].
    }
    // From the end of the preflare on, the profile gradient is angle2.
    local preflare_target_vs is -max(recovery_closure_speed,config_TR["time_to_go_min_speed"])*
        AVES["glideslope"]["angle2"].
    local prior_far_valid is route["pullup_far_valid"].
    terminal_route_refresh_pullup_force(route,config_TR["PreflarePrediction"],preview_enabled).
    local pullup_acceleration is -1.
    set route["pullup_far_age"] to -1.
    set route["pullup_far_raw_accel"] to 0.
    set route["pullup_far_accel"] to 0.
    if route["pullup_far_valid"] {
        local gravity_value is ship:body:mu/(ship:body:radius+ship:altitude)^2.
        local capability is terminal_pullup_acceleration(route["pullup_far_lift"],ship:mass,
            gravity_value,ship:velocity:surface:mag,ship:verticalspeed,roll_for(),config_TR["PreflarePrediction"]).
        set route["pullup_far_age"] to time:seconds-route["pullup_far_time"].
        set route["pullup_far_raw_accel"] to capability["raw"].
        set route["pullup_far_accel"] to capability["usable"].
        set pullup_acceleration to capability["usable"].
    }
    if prior_far_valid <> route["pullup_far_valid"] {
        flight_log_event("terminal_pullup_capability","far_valid="+route["pullup_far_valid"]+
            "|sample_aoa="+round(min(config_TR["PreflarePrediction"]["far_sample_aoa"],elevon_limit["aoa"]),2)+
            "|lift_kn="+round(route["pullup_far_lift"],2)+
            "|raw_acceleration="+round(route["pullup_far_raw_accel"],2)+
            "|usable_acceleration="+round(route["pullup_far_accel"],2)+
            "|mass="+round(ship:mass,2)+"|airspeed="+round(ship:airspeed,1)).
    }
    local preflare_prediction is terminal_sink_arrest_prediction(ship:verticalspeed,
        preflare_target_vs,recovery_closure_speed,ship:mass,ship:airspeed,config_TR,pullup_acceleration).
    local anticipation_fraction is 0.
    if preview_enabled { set anticipation_fraction to final_profile_command["fraction"]. }
    set preflare_prediction["fraction"] to anticipation_fraction.
    // No predictive pitch floor: retain only the existing below-profile
    // feedback floor in terminal_route_fly. A short feedforward preview is
    // enough to anticipate the curve without an independent pitch schedule.
    set preflare_prediction["pitch_floor_fraction"] to 0.
    set preflare_prediction["response_fraction"] to 0.
    set preflare_prediction["preview_fraction"] to anticipation_fraction.
    set route["preflare_preview_seconds"] to final_profile_command["lookahead_seconds"].
    set route["preflare_preview_distance"] to final_profile_command["lookahead_distance"].
    set route["preflare_preview_feedforward_vs"] to final_profile_command["preview_feedforward_vs"].
    set route["preflare_altitude_correction"] to final_profile_command["altitude_correction"].
    // Escape margin uses the absolute height to reach near-zero sink, not the
    // smaller relative profile-deficit height used for preflare anticipation.
    local sink_arrest is terminal_sink_arrest_solution(ship:verticalspeed,0,recovery_closure_speed,
        preflare_prediction["response_delay"],preflare_prediction["vertical_deceleration"],
        preflare_prediction["capability_ratio"]).
    local sink_arrest_margin is surface_clearance-sink_arrest["absolute_arrest_height"]-
        config_TR["PreflarePrediction"]["minimum_clearance"].
    set route["preflare_predictive_fraction"] to preflare_prediction["fraction"].
    set route["preflare_pitch_floor_fraction"] to preflare_prediction["pitch_floor_fraction"].
    set route["preflare_arrest_distance"] to preflare_prediction["arrest_distance"].
    set route["preflare_profile_deficit_height"] to preflare_prediction["profile_deficit_height"].
    set route["preflare_absolute_arrest_height"] to preflare_prediction["absolute_arrest_height"].
    set route["preflare_clearance_used"] to surface_clearance.
    set route["preflare_clearance_margin"] to surface_clearance-
        preflare_prediction["absolute_arrest_height"]-config_TR["PreflarePrediction"]["minimum_clearance"].
    set route["preflare_target_vertical_speed"] to final_profile_command["desired_vs"].
    set route["preflare_response_delay"] to preflare_prediction["response_delay"].
    set route["preflare_vertical_deceleration"] to preflare_prediction["vertical_deceleration"].
    local preflare_anticipation_active is preflare_prediction["fraction"] > 0.05.
    if preflare_anticipation_active <> route["preflare_anticipation_active"] {
        flight_log_event("terminal_preflare_anticipation","active="+preflare_anticipation_active+
            "|distance="+round(direct_distance,1)+"|altitude="+round(geometry["altitude"],1)+
            "|clearance="+round(surface_clearance,1)+"|vertical_speed="+round(ship:verticalspeed,2)+
            "|target_vertical_speed="+round(final_profile_command["desired_vs"],2)+
            "|preview_seconds="+round(final_profile_command["lookahead_seconds"],2)+
            "|preview_distance="+round(final_profile_command["lookahead_distance"],1)+
            "|profile_error="+round(final_profile_command["profile_error"],1)+
            "|altitude_correction="+round(final_profile_command["altitude_correction"],2)+
            "|fraction="+round(preflare_prediction["fraction"],3)+
            "|pitch_floor_fraction="+round(preflare_prediction["pitch_floor_fraction"],3)+
            "|response_fraction="+round(preflare_prediction["response_fraction"],3)+
            "|preview_fraction="+round(preflare_prediction["preview_fraction"],3)+
            "|profile_deficit_height="+round(preflare_prediction["profile_deficit_height"],1)+
            "|absolute_arrest_height="+round(preflare_prediction["absolute_arrest_height"],1)+
            "|mass="+round(ship:mass,2)+"|airspeed="+round(ship:airspeed,1)).
    }
    set route["preflare_anticipation_active"] to preflare_anticipation_active.
    // A committed preflare keeps its own shallow-sink exit margin. Preview
    // ends once that handoff is armed, so landing_ready from the previous
    // tick still has to suppress the larger full-stop reserve. An uncommitted
    // final keeps the independent escape.
    local safe_preflare_commit is false.
    local committed_preflare is route["landing_ready"] and route["landing_handoff_kind"] = "preflare".
    local sound_reason is "not_on_preflare_final".
    set route["preflare_gate_cross_track"] to 0.
    // GPWS needs the answer before the preflare begins: its constant-sink
    // look-ahead already conflicts on the last of the steep segment.
    if phase = "final" and not contact and
       (direct_profile["region"] = "preflare" or committed_preflare or
        direct_distance <= config_TR["PreflareSound"]["distance"]) {
        set preflare_capture to terminal_route_preflare_commit_check(route,geometry).
        if preflare_capture["exit_margin"] >= config_TR["PreflareCommit"]["minimum_exit_margin"] and
           (preflare_capture["stable"] or committed_preflare) {
            set safe_preflare_commit to true.
        }
        set sound_reason to preflare_capture["sound_reason"].
        set route["preflare_gate_cross_track"] to preflare_capture["gate_cross_track"].
    }
    local preflare_sound is sound_reason = "".
    set route["preflare_sound"] to preflare_sound.
    set route["preflare_sound_ut"] to time:seconds.
    set route["preflare_sound_reason"] to "sound".
    if not preflare_sound { set route["preflare_sound_reason"] to sound_reason. }
    // Phase "final" also covers the steep leg and the turn off base. Sink
    // arrest belongs only to an aligned preflare or shallow final, still
    // short of the threshold.
    local on_landing_final is phase = "final" and
        direct_profile["region"] <> "steep" and
        abs(geometry["cross_track"]) <= config_TR["LandingGate"]["cross_track"] and
        abs(geometry["heading_error"]) <= config_TR["LandingGate"]["heading_error"] and
        geometry["along_track"] > 0.
    local recovery_decision is terminal_final_descent_recovery(phase,
        direct_profile["altitude"]-ship:altitude,recovery_wanted_vs,ship:verticalspeed,config_TR,
        sink_arrest_margin,surface_clearance,contact,safe_preflare_commit,on_landing_final,preflare_sound).
    set descent_recovery_active to recovery_decision["active"].
    if descent_recovery_active {
        if route["descent_recovery_since"] < 0 { set route["descent_recovery_since"] to time:seconds. }
        set route["descent_recovery_elapsed"] to time:seconds-route["descent_recovery_since"].
    } else {
        set route["descent_recovery_since"] to -1.
        set route["descent_recovery_elapsed"] to 0.
    }
    set route["descent_tracking_error"] to recovery_wanted_vs-ship:verticalspeed.
    set route["descent_arrest_margin"] to sink_arrest_margin.
    set route["descent_arrest_height"] to sink_arrest["absolute_arrest_height"].
    // One event whenever the trigger or what holds it back changes, so a flight
    // shows why the protection acted and why it did not.
    if descent_recovery_active <> route["descent_recovery_active"] or
       recovery_decision["trigger"] <> route["descent_recovery_trigger"] or
       recovery_decision["held"] <> route["descent_recovery_held"] {
        local arrest_estimate is "reference".
        if route["pullup_far_valid"] { set arrest_estimate to "far". }
        flight_log_event("terminal_descent_recovery","active="+descent_recovery_active+
            "|trigger="+recovery_decision["trigger"]+"|held="+recovery_decision["held"]+
            "|reserve_seconds="+round(recovery_decision["reserve_seconds"],1)+
            "|commanded_vertical_speed="+round(terminal_route_debug["desired_vertical_speed"],2)+
            "|arrest_estimate="+arrest_estimate+"|preflare="+route["preflare_sound_reason"]+
            "|cross_track="+round(geometry["cross_track"],1)+"|heading_error="+round(geometry["heading_error"],2)+
            "|gate_cross_track="+round(route["preflare_gate_cross_track"],1)+
            "|distance="+round(direct_distance,1)+"|profile_error="+round(direct_profile["altitude"]-ship:altitude,1)+
            "|vertical_speed="+round(ship:verticalspeed,2)+"|target_vertical_speed="+round(recovery_wanted_vs,2)+
            "|clearance="+round(surface_clearance,1)+
            "|arrest_height="+round(sink_arrest["absolute_arrest_height"],1)+
            "|arrest_margin="+round(sink_arrest_margin,1)+"|response_delay="+round(sink_arrest["response_delay"],2)+
            "|vertical_deceleration="+round(sink_arrest["vertical_deceleration"],2)+
            "|arrest_trigger="+(recovery_decision["trigger"] = "arrest_margin")+
            "|on_landing_final="+on_landing_final+
            "|tracking_error="+round(recovery_wanted_vs-ship:verticalspeed,2)+"|safe_preflare_commit="+safe_preflare_commit).
    }
    set route["descent_recovery_active"] to descent_recovery_active.
    set route["descent_recovery_trigger"] to recovery_decision["trigger"].
    set route["descent_recovery_held"] to recovery_decision["held"].
    set route["descent_reserve_seconds"] to recovery_decision["reserve_seconds"].

    local go_around_config is config_TR["GoAround"].
    local unstable_final is abs(geometry["heading_error"]) > go_around_config["maximum_heading_error"] or
        abs(geometry["cross_track"]) > go_around_config["maximum_cross_track"] or
        geometry["along_track"] < go_around_config["passed_threshold"].
    local vertical_critical is sink_arrest_margin <= go_around_config["vertical_critical_arrest_margin"].
    local vertical_unstable is terminal_vertical_go_around_decision(descent_recovery_active,
        direct_distance,route["descent_recovery_elapsed"],sink_arrest_margin,
        surface_clearance,contact,config_TR).
    local lateral_unstable is unstable_final and direct_distance < go_around_config["decision_distance"].
    local lost_final is lateral_unstable and abs(geometry["cross_track"]) > max(go_around_config["maximum_cross_track"],
        geometry["along_track"]*go_around_config["lost_final_slope"]).
    local powered_vertical_escape is false.
    if vertical_unstable and abort_active {
        set powered_vertical_escape to abort_state["engines"]["rapier"]["working"] > 0 and
            ship:liquidfuel > abort_state["lf_reserve"].
    }
    if phase = "final" and
       surface_clearance > go_around_config["minimum_altitude"] and not contact and
       (vertical_unstable or lateral_unstable) and
       (energy_margin > go_around_config["minimum_reposition_energy"] or powered_vertical_escape) and
       terminal_route_go_around_allowed(route,"unstable_final",lost_final) and
       terminal_laythe_retry_allowed(route,"unstable_final") {
        set route["go_around_count"] to route["go_around_count"] + 1.
        set route["go_around_reason"] to "unstable_final".
        set route["go_around_glide"] to terminal_go_around_glides(ship:altitude-direct_profile["altitude"],
            surface_clearance,vertical_unstable or vertical_critical,go_around_config).
        if vertical_unstable { set route["go_around_reason"] to "unrecovered_descent". }
        if vertical_unstable and recovery_decision["trigger"] = "arrest_margin" {
            set route["go_around_reason"] to "sink_arrest_margin".
        }
        flight_log_event("terminal_go_around","reason="+route["go_around_reason"]+
            "|distance="+round(direct_distance,1)+"|altitude="+round(geometry["altitude"],1)+
            "|clearance="+round(surface_clearance,1)+
            "|profile_error="+round(direct_profile["altitude"]-ship:altitude,1)+
            "|vertical_speed="+round(ship:verticalspeed,2)+"|tracking_error="+round(route["descent_tracking_error"],2)+
            "|recovery_elapsed="+round(route["descent_recovery_elapsed"],2)+"|arrest_height="+
            round(sink_arrest["absolute_arrest_height"],1)+"|arrest_margin="+round(sink_arrest_margin,1)+
            "|critical="+vertical_critical+"|powered_escape="+powered_vertical_escape+
            "|glide_escape="+route["go_around_glide"]+"|lf="+round(ship:liquidfuel,1)+
            "|trigger="+recovery_decision["trigger"]+"|preflare="+route["preflare_sound_reason"]+
            "|cross_track="+round(geometry["cross_track"],1)+"|heading_error="+round(geometry["heading_error"],2)+
            "|gate_cross_track="+round(route["preflare_gate_cross_track"],1)).
        terminal_route_change_phase(route,"go_around").
        set phase to route["phase"].
    }
    }

    // Do not re-enter intercept from downwind/base during the terminal phase.
    // This avoids oscillation and keeps the approach stable once the pattern
    // has already committed to downwind or base.
    local active_profile_region is "inactive".
    if phase = "final" { set active_profile_region to direct_profile["region"]. }
    if active_profile_region <> route["profile_region"] {
        flight_log_event("terminal_profile_region","from="+route["profile_region"]+"|to="+active_profile_region+
            "|distance="+round(direct_distance,1)+"|altitude="+round(geometry["altitude"],1)+
            "|vertical_speed="+round(ship:verticalspeed,2)).
        set route["profile_region"] to active_profile_region.
    }
    set route["profile_altitude"] to direct_profile["altitude"].
    set route["profile_gradient"] to direct_profile["gradient"].
    if route["glide_active"] {
        terminal_glide_manage_route(route,geometry,energy_margin,speed_scale,reference_speed).
        set phase to route["phase"].
    }
    // Phase changes alter the route immediately; do not command brakes or
    // thrust using the discarded leg's energy budget for one more update.
    if phase <> energy_phase or route["hold_index"] <> energy_hold_index or route["glide_geometry_changed"] {
        set route["glide_geometry_changed"] to false.
        set route_target to terminal_route_current_target(route).
        set target_distance to calcdistance_m(ship:geoposition,route_target).
        set target_heading to heading_between(ship:geoposition,route_target).
        terminal_route_choose_turn(route,route_target,target_distance,target_heading,track_course).
        set remaining_distance to terminal_route_remaining_distance(route,route_target,target_distance).
        set route["remaining_distance"] to remaining_distance.
        set speed_active to terminal_speed_control_active(phase,remaining_distance,config_TR["ApproachSpeed"]).
        set reference_speed to config_TR["target_speed"].
        if speed_active { set reference_speed to config_TR["ApproachSpeed"]["target_speed"]. }
        set reference_speed to reference_speed*speed_scale.
        set energy_plan to terminal_route_energy_plan(route,reference_speed,route_target,target_distance,
            remaining_distance,target_heading,track_course).
        set target_energy to energy_plan["required"].
        set energy_margin to terminal_route_energy_height()-target_energy.
        set route["energy_margin"] to energy_margin.
    }
    local energy_config is config_TR["EnergyPlan"].
    local margin_elapsed is time:seconds-route["margin_sample_time"].
    if route["margin_sample_phase"] <> phase or route["hold_index"] <> energy_hold_index {
        set route["margin_rate"] to 0.
        set route["margin_sample_time"] to time:seconds.
        set route["margin_sample_value"] to energy_margin.
        set route["margin_sample_phase"] to phase.
    } else if margin_elapsed >= energy_config["sample_interval"] {
        set route["margin_rate"] to (energy_margin-route["margin_sample_value"])/max(margin_elapsed,0.01).
        set route["margin_sample_time"] to time:seconds.
        set route["margin_sample_value"] to energy_margin.
    }
    set route["brake_energy_margin"] to terminal_energy_brake_margin(
        energy_margin,energy_plan["reserve"],route["margin_rate"],energy_config).
    local current_turn is lex("extra_distance",0,"reserve",0).
    if phase <> "final" and phase <> "go_around" {
        local calibrated_radius is -1.
        if route["turn_model_valid"] { set calibrated_radius to route["turn_model_radius"]. }
        set current_turn to terminal_energy_current_turn(target_distance,
            normalized_heading_error(target_heading,track_course),
            ship:airspeed,roll_for(),ship:body:mu/(ship:body:radius^2),
            route["clean_energy_loss"],energy_config,calibrated_radius).
        set route["brake_energy_margin"] to route["brake_energy_margin"]-current_turn["reserve"].
    }
    if debug_due {
        set debug_data["mass_speed_scale"] to speed_scale.
        set debug_data["energy_capture"] to energy_plan["capture"].
        set debug_data["energy_drag_work"] to energy_plan["drag_work"].
        set debug_data["energy_turn_work"] to energy_plan["turn_work"].
        set debug_data["energy_reserve"] to energy_plan["reserve"].
        set debug_data["energy_turn_extra_distance"] to current_turn["extra_distance"].
        set debug_data["energy_turn_reserve"] to current_turn["reserve"].
        set debug_data["energy_clean_loss"] to route["clean_energy_loss"].
        set debug_data["energy_margin_rate"] to route["margin_rate"].
        set debug_data["energy_brake_margin"] to route["brake_energy_margin"].
        set debug_data["turn_model_mode"] to route["turn_model_mode"].
        set debug_data["turn_model_rate"] to route["turn_model_rate"].
        set debug_data["turn_model_radius"] to route["turn_model_radius"].
        set debug_data["turn_model_loss"] to route["turn_model_loss"].
        set debug_data["turn_model_required_radius"] to route["turn_model_required_radius"].
        set debug_data["turn_sample_age"] to -1.
        if route["turn_force_valid"] {
            set debug_data["turn_sample_age"] to time:seconds-route["turn_force_time"].
        }
        set debug_data["turn_sample_altitude"] to route["turn_force_altitude"].
        set debug_data["turn_sample_speed"] to route["turn_force_speed"].
        set debug_data["turn_sample_pending"] to route["turn_force_pending_index"].
    }
    local landing_gate is config_TR["LandingGate"].
    // Final/preflare use speed hysteresis; early descent retains energy control.
    // Use the same activation/reference as this update's energy calculation.
    // Go-around releases immediately even if the phase changed above.
    local brake_decision is lex("command",false,"mode","inactive","reason","inactive").
    if route["glide_active"] {
        // Continuous airbrake: the fraction is slewed and hysteresis-gated
        // inside the glide controller, so no engagement debounce is needed.
        set brake_decision to terminal_glide_control(route,energy_plan,energy_margin,remaining_distance,
            speed_active,speed_scale,reference_speed,geometry,debug_due,current_turn["reserve"]).
        if descent_recovery_active {
            set brake_decision to lex("command",false,"mode","recovery","reason","unrecovered_descent").
            set route["airbrake_fraction"] to 0.
        }
    } else {
        set brake_decision to terminal_brake_decision(route["airbrake"],route["phase"],speed_active,
            ship:airspeed,energy_margin,config_TR,route["brake_energy_margin"],speed_scale).
        if descent_recovery_active {
            set brake_decision to lex("command",false,"mode","recovery","reason","unrecovered_descent").
        }
        local urgent_braking is route["brake_energy_margin"] > config_TR["high_energy_threshold"].
        if speed_active {
            set urgent_braking to ship:airspeed >= (config_TR["ApproachSpeed"]["brake_on_speed"]+
                config_TR["BrakeTiming"]["overspeed_margin"])*speed_scale.
        }
        local brake_timing is terminal_brake_timing(route["airbrake"],brake_decision["command"],
            route["brake_pending_since"],route["brake_released_at"],time:seconds,
            urgent_braking,config_TR["BrakeTiming"]).
        set route["brake_pending_since"] to brake_timing["pending_since"].
        if route["airbrake"] and not brake_timing["command"] { set route["brake_released_at"] to time:seconds. }
        set brake_decision["command"] to brake_timing["command"].
        if brake_timing["delayed"] { set brake_decision["reason"] to "engagement_delay". }
        if brake_decision["command"] and not heat_airbrake(true) {
            set brake_decision["command"] to false.
            set brake_decision["reason"] to "airbrake_heat".
        }
        set route["airbrake_fraction"] to 0.
        if brake_decision["command"] { set route["airbrake_fraction"] to 1. }
        set route["airbrake_angle"] to 70.
        if AVES["TerminalRoute"]:haskey("GlideEnergy") {
            set route["airbrake_angle"] to AVES["TerminalRoute"]["GlideEnergy"]["maximum_deploy_angle"].
        }
        set terminal_route_debug["glide_active"] to false.
        set terminal_route_debug["brake_fraction"] to route["airbrake_fraction"].
        set terminal_route_debug["brake_angle"] to route["airbrake_angle"].
    }
    set route["recovery_throttle_floor"] to terminal_recovery_throttle_floor(phase,descent_recovery_active,config_TR,
        route:haskey("go_around_glide") and route["go_around_glide"]).
    local laythe_circuit_descent is wheeled_circuit and
        (phase = "base" or phase = "downwind") and
        ship:altitude > route["target_altitude"] + 200 and alt:radar > 800.
    if laythe_circuit_descent <> route["laythe_circuit_descent"] {
        flight_log_event("laythe_circuit_descent","active="+laythe_circuit_descent+
            "|phase="+route["phase"]+"|altitude="+round(ship:altitude,1)+
            "|target_altitude="+round(route["target_altitude"],1)+
            "|vertical_speed="+round(ship:verticalspeed,1)+"|lf="+round(ship:liquidfuel,1)).
        set route["laythe_circuit_descent"] to laythe_circuit_descent.
    }
    if debug_due {
        set debug_data["descent_recovery_active"] to descent_recovery_active.
        set debug_data["descent_recovery_elapsed"] to route["descent_recovery_elapsed"].
        set debug_data["descent_tracking_error"] to route["descent_tracking_error"].
        set debug_data["recovery_throttle_floor"] to route["recovery_throttle_floor"].
    }
    local propulsion_margin is terminal_glide_assist_margin(route,route["energy_margin"]).
    if route["energy_hold_active"] { set propulsion_margin to max(propulsion_margin,route["energy_hold_margin"]). }
    if laythe_circuit_descent { set propulsion_margin to max(0,propulsion_margin). }
    // Same thrust floor as terminal_route_fly, so the engine mode and fuel dump
    // follow the throttle that is really commanded.
    local propulsion_speed_scale is speed_scale.
    if route["glide_active"] and phase <> "go_around" {
        set propulsion_speed_scale to terminal_glide_floor_scale(route,speed_scale).
    }
    local propulsion_assist is terminal_energy_throttle(propulsion_margin,ship:airspeed,
        config_TR,propulsion_speed_scale).
    if terminal_powered_circuit_active(route) {
        set propulsion_assist to terminal_scaled_assist(propulsion_assist,circuit_state["throttle_scale"],config_TR).
    }
    local requested_throttle is max(propulsion_assist["command"],route["recovery_throttle_floor"]).
    local propulsion_mode is "idle".
    if requested_throttle > 0.05 { set propulsion_mode to "air". }
    if atmospheric_descent and requested_throttle > 0.05 {
        set propulsion_mode to terminal_descent_rapier_mode(step,phase,requested_throttle,
            atmospheric_descent,surface_clearance,healthy_rapiers,engine_usable_lf(),
            ship:oxidizer,route["dump_lf_floor"],route["dump_ox_floor"],config_TR,abort_active).
    }
    // Hysteresis: after leaving closed cycle, stay air-breathing for a while. With one RAPIER
    // left (flights 652/653) the mode flipped air/closed every 15-20 s, each flip changing the
    // thrust and the energy plan.
    if not route:haskey("closed_block_until") { set route["closed_block_until"] to 0. }
    if route["propulsion_mode"] = "closed" and propulsion_mode <> "closed" {
        set route["closed_block_until"] to time:seconds+config_TR["RecoveryFuelDump"]["closed_reentry_hold_s"].
    }
    if propulsion_mode = "closed" and route["propulsion_mode"] <> "closed" and
       time:seconds < route["closed_block_until"] and phase <> "go_around" {
        set propulsion_mode to "air".
    }
    local commanded_propulsion_throttle is requested_throttle.
    if propulsion_mode = "closed" and
       phase <> "go_around" and not descent_recovery_active {
        set commanded_propulsion_throttle to min(requested_throttle,
            config_TR["RecoveryFuelDump"]["cc_assist_throttle_limit"]).
    }
    if propulsion_mode <> route["propulsion_mode"] {
        local abort_mode_label is "none".
        local abort_ox_reserve is 0.
        if abort_active {
            if abort_state:haskey("mode") { set abort_mode_label to abort_state["mode"]. }
            if abort_state:haskey("ox_reserve") { set abort_ox_reserve to abort_state["ox_reserve"]. }
        }
        flight_log_event("terminal_propulsion_mode","from="+route["propulsion_mode"]+
            "|to="+propulsion_mode+"|phase="+route["phase"]+
            "|requested_throttle="+round(requested_throttle,3)+
            "|commanded_throttle="+round(commanded_propulsion_throttle,3)+
            "|healthy_rapiers="+healthy_rapiers+
            "|lf="+round(ship:liquidfuel,1)+"|ox="+round(ship:oxidizer,1)+
            "|lf_floor="+round(route["dump_lf_floor"],1)+
            "|lf_paired_floor="+round(route["dump_lf_paired_floor"],1)+
            "|ox_floor="+round(route["dump_ox_floor"],1)+
            "|abort_mode="+abort_mode_label+"|abort_ox_reserve="+abort_ox_reserve).
    }
    set route["propulsion_mode"] to propulsion_mode.
    set route["propulsion_throttle"] to commanded_propulsion_throttle.
    local dump_command is false.
    if propulsion_mode <> "closed" {
        // Dump only LF that is above both the true recovery floor and a
        // bounded reserve for a future partial CC burn. OX remains untouched.
        set dump_command to terminal_fuel_dump_decision(phase,ship:mass,
            engine_usable_lf(),route["dump_lf_paired_floor"],descent_recovery_active,
            atmospheric_descent,surface_clearance,ship:verticalspeed,config_TR).
    }
    if dump_command <> route["fuel_dump"] {
        flight_log_event("terminal_fuel_dump","active="+dump_command+"|phase="+route["phase"]+
            "|mass="+round(ship:mass,2)+"|lf="+round(ship:liquidfuel,1)+"|usable_lf="+round(engine_usable_lf(),1)+
            "|ox="+round(ship:oxidizer,1)+"|lf_floor="+round(route["dump_lf_floor"],1)+
            "|lf_paired_floor="+round(route["dump_lf_paired_floor"],1)+
            "|ox_floor="+round(route["dump_ox_floor"],1)+
            "|speed_scale="+round(speed_scale,3)+"|descent_recovery="+descent_recovery_active+
            "|propulsion_mode="+propulsion_mode).
    }
    set route["fuel_dump"] to dump_command.
    abort_set_fuel_dump(dump_command).
    if debug_due { set debug_data["fuel_dump_active"] to dump_command. }
    if brake_decision["command"] <> route["airbrake"] or brake_decision["mode"] <> route["brake_mode"] or
       brake_decision["reason"] <> route["brake_reason"] {
        flight_log_approach_brake(brake_decision["mode"],brake_decision["reason"],brake_decision["command"],
            reference_speed,config_TR["ApproachSpeed"]["brake_on_speed"]*speed_scale,config_TR["ApproachSpeed"]["brake_off_speed"]*speed_scale,energy_margin,
            route["brake_energy_margin"],target_energy,current_turn["extra_distance"],current_turn["reserve"]).
    }
    set route["airbrake"] to brake_decision["command"].
    set route["brake_mode"] to brake_decision["mode"].
    set route["brake_reason"] to brake_decision["reason"].
    set debug_data["brake_reason"] to brake_decision["reason"].
    set debug_data["brake_mode"] to brake_decision["mode"].
    set route["gear"] to (direct_distance < landing_gate["gear_distance"] and geometry["altitude"] < landing_gate["gear_altitude"]) or
        (phase = "final" and not route["high_energy_final_active"] and
         direct_distance < config_TR["PreflareCommit"]["gear_distance"] and
         geometry["altitude"] < config_TR["PreflareCommit"]["gear_height"]).
    // Do not start the landing handoff timer until the preflare is complete
    // and the aircraft is established on the three-degree shallow segment.
    local landing_stable is phase = "final" and route["profile_region"] = "shallow" and
        direct_distance < landing_gate["distance"] and
        geometry["altitude"] < landing_gate["altitude"] and geometry["along_track"] > landing_gate["minimum_along_track"] and
        abs(geometry["heading_error"]) < landing_gate["heading_error"] and abs(geometry["cross_track"]) < landing_gate["cross_track"] and
        ship:airspeed > landing_gate["minimum_speed"]*speed_scale and ship:airspeed < landing_gate["maximum_speed"]*speed_scale.
    if landing_stable {
        if route["landing_stable_since"] < 0 { set route["landing_stable_since"] to time:seconds. }
    }else{
        set route["landing_stable_since"] to -1.
    }
    local preflare_commit is lex("stable",false,"exit_margin",0).
    if phase = "final" and not route["high_energy_final_active"] and
       direct_profile["region"] = "preflare" and direct_distance <= config_TR["PreflareCommit"]["distance"] {
        // The escape logic above already ran this check for this update.
        if preflare_capture:haskey("stable") { set preflare_commit to preflare_capture. }
        else { set preflare_commit to terminal_route_preflare_commit_check(route,geometry). }
    }
    if preflare_commit["stable"] {
        if route["preflare_stable_since"] < 0 { set route["preflare_stable_since"] to time:seconds. }
    } else { set route["preflare_stable_since"] to -1. }
    local preflare_ready is preflare_commit["stable"] and
        time:seconds-route["preflare_stable_since"] >= config_TR["PreflareCommit"]["stable_time"].
    local shallow_ready is landing_stable and
        time:seconds-route["landing_stable_since"] >= landing_gate["stable_time"].
    local landing_was_ready is route["landing_ready"].
    set route["landing_ready"] to preflare_ready or shallow_ready.
    set route["landing_handoff_kind"] to "none".
    if shallow_ready { set route["landing_handoff_kind"] to "shallow". }
    if preflare_ready { set route["landing_handoff_kind"] to "preflare". }
    if debug_due or route["landing_ready"] {
        set debug_data["landing_handoff_kind"] to route["landing_handoff_kind"].
        set debug_data["preflare_commit_stable"] to preflare_commit["stable"].
        set debug_data["preflare_commit_margin"] to preflare_commit["exit_margin"].
    }
    if route["landing_ready"] and not landing_was_ready {
        flight_log_event("landing_gate_ready","distance="+round(direct_distance,1)+
            "|altitude="+round(geometry["altitude"],1)+"|vertical_speed="+round(ship:verticalspeed,2)+
            "|profile_region="+route["profile_region"]+"|handoff_kind="+route["landing_handoff_kind"]+
            "|exit_margin="+round(preflare_commit["exit_margin"],1)).
    }

    set debug_data["active"] to true.
    set debug_data["phase"] to phase.
    set debug_data["side"] to route["side"].
    if defined Location { set debug_data["target_location"] to Location. }
    else { set debug_data["target_location"] to "unknown". }
    if defined runway_nr { set debug_data["target_runway"] to runway_nr. }
    else { set debug_data["target_runway"] to "unknown". }
    set debug_data["hold_laps"] to route["hold_laps"].
    set debug_data["target_distance"] to target_distance.
    set debug_data["remaining_distance"] to remaining_distance.
    set debug_data["target_altitude"] to route["target_altitude"].
    set debug_data["profile_region"] to active_profile_region.
    set debug_data["energy_margin"] to energy_margin.
    set debug_data["target_energy"] to target_energy.
    set debug_data["airbrake"] to brake_decision["command"].
    set debug_data["gear"] to route["gear"].
    set debug_data["along_track"] to geometry["along_track"].
    set debug_data["cross_track"] to geometry["cross_track"].
    set debug_data["runway_heading_error"] to geometry["heading_error"].
    if debug_due {
        set debug_data["landing_stable"] to landing_stable.
        set debug_data["go_around_reason"] to route["go_around_reason"].
    }
    return route.
}

// Heading for a final that is not lined up yet. Homing on the threshold keeps the
// bearing error of an overshot turn all the way in. Positive cross-track needs a
// positive heading offset. The angle never drops below the threshold bearing.
function terminal_final_intercept_heading {
    parameter threshold_heading, runway_course, cross_track, along_track, track_error, config_TR, lookahead.
    if along_track <= 0 or abs(track_error) > config_TR["final_intercept_max_track_error"] { return threshold_heading. }
    return runway_course+max(-config_TR["final_intercept_angle"],
        min(config_TR["final_intercept_angle"],arctan(cross_track/max(1,min(lookahead,along_track))))).
}

// Aiming a fixed distance ahead closes the last few hundred metres
// exponentially over that distance. Take the shortest one the planned bank can
// follow: the roll-out turns by at most 0.385/lookahead radians per metre
// (the maximum of sin*cos^2 of the intercept angle).
function terminal_final_intercept_lookahead {
    parameter ground_speed, gravity_value, config_TR.
    return min(config_TR["final_intercept_lookahead"],0.385*max(ground_speed,config_TR["final_intercept_min_speed"])^2/
        (gravity_value*tan(config_TR["final_intercept_bank"]))).
}

// Bank that turns with the intercept heading as it rolls out. The heading-error
// bank alone lags by about 8 s and would cross the centreline. Zero on the
// straight part of the intercept and once homing on the threshold.
function terminal_final_intercept_bank {
    parameter cross_track, along_track, track_error, ground_speed, gravity_value, config_TR, lookahead.
    if along_track <= lookahead or abs(track_error) > config_TR["final_intercept_max_track_error"] { return 0. }
    local intercept_angle is arctan(cross_track/lookahead).
    if abs(intercept_angle) >= config_TR["final_intercept_angle"] { return 0. }
    local bank_value is arctan(ground_speed^2*sin(track_error)*cos(intercept_angle)^2/(lookahead*gravity_value)).
    // kOS roll convention: negative bank turns toward a positive heading error.
    return -max(-config_TR["final_intercept_bank"],min(config_TR["final_intercept_bank"],bank_value)).
}

function terminal_route_fly {
    parameter route.
    local config_TR is AVES["TerminalRoute"].
    local debug_data is terminal_route_debug.
    local debug_due is terminal_route_debug_due(route).
    // This function never changes the phase.
    local phase is route["phase"].
    local on_final is phase = "final".
    local glide_active is route:haskey("glide_active") and route["glide_active"].
    local route_target is terminal_route_current_target(route).
    local target_distance is calcdistance_m(ship:geoposition,route_target).
    local laythe_circuit_descent is route["laythe_circuit_descent"] and
        (phase = "base" or phase = "downwind").
    local target_heading is heading_to_target(route_target).
    local route_heading is target_heading.
    local track_course is compass_for_prograde().
    if route:haskey("s_turn_active") and route["s_turn_active"] {
        // S-turn: hold a heading offset from the route to add path length.
        set route_heading to route_heading+route["s_turn_offset"].
    }
    local final_intercept_active is false.
    local final_intercept_bank is 0.
    local final_intercept_lookahead is 0.
    // Compass course of the centreline here. It differs from runway_heading only
    // near the poles, where runway_heading alone kept aerostr off (flight 507).
    local centreline_course is runway_heading.
    if on_final { set centreline_course to terminal_centreline_course(runway_heading,runway_start,ship:geoposition,config_TR). }
    if route["phase"] = "final" and route:haskey("glide_active") and route["glide_active"] {
        // The aerostr final below ignores this bank heading.
        local intercept_gravity is terminal_glide_gravity().
        local intercept_speed is sqrt(max(0,ship:velocity:surface:mag^2-ship:verticalspeed^2)).
        set final_intercept_lookahead to terminal_final_intercept_lookahead(intercept_speed,intercept_gravity,config_TR).
        local intercept_heading is terminal_final_intercept_heading(route_heading,centreline_course,
            route["geometry"]["cross_track"],route["geometry"]["along_track"],
            route["geometry"]["heading_error"],config_TR,final_intercept_lookahead).
        set final_intercept_bank to terminal_final_intercept_bank(route["geometry"]["cross_track"],
            route["geometry"]["along_track"],route["geometry"]["heading_error"],intercept_speed,
            intercept_gravity,config_TR,final_intercept_lookahead).
        set debug_data["final_intercept_offset"] to normalized_heading_error(intercept_heading,centreline_course).
        set final_intercept_active to intercept_heading <> route_heading and
            abs(normalized_heading_error(route_heading,centreline_course)) >= config_TR["final_alignment_heading_tolerance"].
        set route_heading to intercept_heading.
    }
    if final_intercept_lookahead = 0 { set debug_data["final_intercept_offset"] to 0. }
    set debug_data["final_intercept_bank"] to final_intercept_bank.
    set debug_data["final_intercept_lookahead"] to final_intercept_lookahead.
    if not route:haskey("final_intercept_active") { route:add("final_intercept_active",false). }
    if final_intercept_active <> route["final_intercept_active"] {
        set route["final_intercept_active"] to final_intercept_active.
        flight_log_event("terminal_final_intercept","active="+final_intercept_active+"|phase="+route["phase"]+
            "|along_track="+round(route["geometry"]["along_track"],1)+"|cross_track="+round(route["geometry"]["cross_track"],1)+
            "|track_error="+round(route["geometry"]["heading_error"],2)+"|heading="+round(route_heading,2)+
            "|runway_heading="+round(runway_heading,2)+"|lookahead="+round(final_intercept_lookahead,0)+
            "|bank="+round(roll_for(),1)+"|airspeed="+round(ship:airspeed,1)+"|altitude="+round(route["geometry"]["altitude"],1)).
    }
    local turn_bank_command is terminal_route_bank_command(route_heading,config_TR,track_course).
    if final_intercept_bank <> 0 {
        set turn_bank_command to max(-config_TR["bank_max"],min(config_TR["bank_max"],turn_bank_command+final_intercept_bank)).
    }
    local turn_pitch_gs_altitude is 0.
    local fast_turn_active is false.
    if not on_final and phase <> "go_around" {
        set turn_pitch_gs_altitude to calculate_glideslope_alt(target_distance).
        if route["turn_model_valid"] {
            if turn_bank_command > 0 { set turn_bank_command to route["turn_model_bank"]. }
            if turn_bank_command < 0 { set turn_bank_command to -route["turn_model_bank"]. }
            set fast_turn_active to true.
        } else {
            local fast_turn_solution is terminal_fast_turn_command(
                turn_bank_command,ship:airspeed,turn_pitch_gs_altitude,
                ship:altitude,config_TR).
            set turn_bank_command to fast_turn_solution["command"].
            set fast_turn_active to fast_turn_solution["active"].
        }
    }
    local low_circuit is terminal_powered_circuit_active(route) and
        alt:radar < config_TR["GoAround"]["circuit_turn_height"].
    local unlimited_bank is turn_bank_command.
    if low_circuit { set turn_bank_command to terminal_low_circuit_bank(turn_bank_command,alt:radar,config_TR). }
    if low_circuit <> route["low_circuit"] {
        flight_log_event("terminal_low_circuit","active="+low_circuit+"|phase="+route["phase"]+
            "|height="+round(alt:radar,1)+"|vertical_speed="+round(ship:verticalspeed,2)+
            "|commanded_bank="+round(unlimited_bank,1)+"|limited_bank="+round(turn_bank_command,1)+
            "|airspeed="+round(ship:airspeed,1)+"|lf="+round(ship:liquidfuel,1)).
        set route["low_circuit"] to low_circuit.
    }
    if laythe_circuit_descent {
        set turn_bank_command to max(-35,min(35,turn_bank_command)).
        set fast_turn_active to false.
    }
    local distance is route["remaining_distance"].
    local time_to_go is max(distance / max(ship:airspeed, config_TR["time_to_go_min_speed"]), config_TR["time_to_go_min"]).
    local desired_vertical_speed is 0.
    local profile_feedforward_vs is 0.
    local profile_altitude_error is 0.
    local active_profile_region is "inactive".
    local pid_log is "none".
    local high_energy_config is config_TR["HighEnergyFinal"].
    local high_energy_was_active is route["high_energy_final_active"].
    local high_energy_active is high_energy_was_active.
    local runway_closure_speed is 0.
    local high_energy_solution is lex().
    // Only final flies this law; the other phases need it for the log alone.
    if on_final or high_energy_was_active or debug_due {
        set runway_closure_speed to sqrt(max(0,ship:velocity:surface:mag^2 - ship:verticalspeed^2)) *
            max(0,cos(route["geometry"]["heading_error"])).
        set high_energy_solution to calculate_high_energy_final_command(
            route["geometry"]["altitude"],distance,runway_closure_speed,
            calculate_glideslope_alt(high_energy_config["aim_distance"])-runway_altitude,high_energy_config
        ).
    }
    if on_final and not high_energy_was_active and
       ship:airspeed >= high_energy_config["activation_speed"] and
       route["energy_margin"] >= high_energy_config["activation_energy_margin"] and
       distance > high_energy_config["aim_distance"] {
        set high_energy_active to true.
        set route["high_energy_pitch_pid"] to pidloop(
            high_energy_config["pitch_kp"],
            high_energy_config["pitch_ki"],
            high_energy_config["pitch_kd"]
        ).
        set route["high_energy_pitch_pid"]:minoutput to high_energy_config["minimum_pitch"].
        set route["high_energy_pitch_pid"]:maxoutput to high_energy_config["maximum_pitch"].
    }
    if high_energy_active {
        local high_energy_profile_error is route["profile_altitude"]-ship:altitude.
        local high_energy_captured is
            ship:airspeed <= high_energy_config["exit_speed"] and
            high_energy_solution["desired_vertical_speed"] >= high_energy_config["exit_desired_vertical_speed"] and
            abs(high_energy_profile_error) <= high_energy_config["profile_capture_tolerance"].
        if not on_final or high_energy_captured {
            set high_energy_active to false.
        }
    }
    if high_energy_active <> high_energy_was_active {
        set route["high_energy_final_active"] to high_energy_active.
        flight_log_event("terminal_high_energy_final","active="+high_energy_active+
            "|distance="+round(distance,1)+"|altitude="+round(route["geometry"]["altitude"],1)+
            "|airspeed="+round(ship:airspeed,1)+"|vertical_speed="+round(ship:verticalspeed,2)+
            "|desired_vertical_speed="+round(high_energy_solution["desired_vertical_speed"],2)+
            "|profile_error="+round(route["profile_altitude"]-ship:altitude,1)).
    }

    if high_energy_active {
        set desired_vertical_speed to high_energy_solution["desired_vertical_speed"].
        set profile_feedforward_vs to desired_vertical_speed.
        set profile_altitude_error to route["profile_altitude"]-ship:altitude.
        set active_profile_region to route["profile_region"].
        set pid_log to "high_energy_final".
    } else if on_final {
        local profile_command is terminal_final_profile_command(distance,ship:altitude,
            runway_closure_speed,ship:mass,config_TR,AVES["glideslope"],runway_altitude,
            not route["landing_ready"] and ship:status <> "LANDED" and ship:status <> "SPLASHED",
            glide_active).
        set profile_feedforward_vs to profile_command["feedforward_vs"].
        set profile_altitude_error to profile_command["profile_error"].
        set active_profile_region to profile_command["region"].
        set desired_vertical_speed to profile_command["desired_vs"].
        set desired_vertical_speed to terminal_final_climb_trade(desired_vertical_speed,profile_altitude_error,
            active_profile_region,ship:airspeed,config_TR["ApproachSpeed"]["target_speed"]*
            terminal_mass_speed_scale(ship:mass,config_TR),config_TR["FinalClimb"]).
        // The glideslope alone needs 42 m/s at 160 m/s, so the -45 limit never
        // closes a high join: flight 387 flew 13 km of final 150-400 m high and
        // went around. While high up, allow a steeper catch-up; the extra speed
        // also burns the surplus energy.
        if glide_active and
           ship:altitude-runway_altitude > config_TR["GlideEnergy"]["final_catch_up_height"] {
            set desired_vertical_speed to max(config_TR["GlideEnergy"]["final_catch_up_vs"],
                min(desired_vertical_speed,profile_command["preview_feedforward_vs"]+profile_command["altitude_correction"])).
        }
        // Too slow on final: glide at the sink that recovers the speed while
        // there is height to spare (flight 345). It fades out above the height
        // where the sink-recovery check starts to compare with the profile.
        local guard_weight is 0.
        if glide_active { set guard_weight to terminal_final_guard_weight(route,distance). }
        if guard_weight > 0 {
            local guard_config is config_TR["GlideEnergy"].
            local guard_sink is glide_guard_sink(ship:airspeed,route["glide_speeds"]["final_guard"],
                route["glide_planned_loss"],runway_closure_speed,guard_config).
            if -guard_sink < desired_vertical_speed {
                set desired_vertical_speed to min(desired_vertical_speed,
                    max(config_TR["final_profile_min_vertical_speed"],
                        desired_vertical_speed+(-guard_sink-desired_vertical_speed)*guard_weight)).
            }
        }
        if route["descent_recovery_active"] {
            // Power alone cannot recover sink while pitch still requests the
            // unsafe steep descent. Command the shallow exit speed now.
            set desired_vertical_speed to max(desired_vertical_speed,
                -max(runway_closure_speed,config_TR["time_to_go_min_speed"])*AVES["glideslope"]["angle2"]).
        }
        set route["profile_altitude"] to profile_command["altitude"].
        set route["profile_gradient"] to profile_command["gradient"].
        set route["preflare_preview_seconds"] to profile_command["lookahead_seconds"].
        set route["preflare_preview_distance"] to profile_command["lookahead_distance"].
        set route["preflare_preview_feedforward_vs"] to profile_command["preview_feedforward_vs"].
        set route["preflare_altitude_correction"] to profile_command["altitude_correction"].
        set route["preflare_predictive_fraction"] to profile_command["fraction"].
        set route["preflare_target_vertical_speed"] to desired_vertical_speed.
    } else if route:haskey("glide_vertical_active") and route["glide_vertical_active"] {
        set desired_vertical_speed to route["glide_vs_command"].
    } else {
        set desired_vertical_speed to (route["target_altitude"] - ship:altitude) / time_to_go.
        if laythe_circuit_descent {
            local waypoint_time is target_distance / max(ship:airspeed,config_TR["time_to_go_min_speed"]).
            set desired_vertical_speed to max(-32,min(-8,(route["target_altitude"]-ship:altitude)/max(15,waypoint_time))).
        }
    }

    local powered_circuit is terminal_powered_circuit_active(route).
    local circuit_low_energy is powered_circuit and route["energy_margin"] < -config_TR["low_energy_margin"].
    local circuit_command is lex("throttle_scale",1,"climb_vs",0,"descent_vs",0,"ceiling",0,"path",0).
    if powered_circuit {
        set circuit_command to terminal_powered_circuit_state(route,route["remaining_distance"],
            circuit_low_energy,config_TR).
    }
    local glide_vertical is route:haskey("glide_vertical_active") and route["glide_vertical_active"].
    if (phase = "intercept" or phase = "hold" or
        (phase = "reposition" and not glide_vertical)) and
       not circuit_low_energy {
        // Bleed excess energy in a controlled descent rather than trying to
        // climb onto the glideslope calculated from the entire holding route.
        set desired_vertical_speed to min(desired_vertical_speed, -config_TR["hold_descent_rate"]).
    }else if phase = "go_around" {
        set desired_vertical_speed to max(desired_vertical_speed,config_TR["GoAround"]["target_climb_rate"]).
    }
    if circuit_command["climb_vs"] > 0 {
        set desired_vertical_speed to max(desired_vertical_speed,circuit_command["climb_vs"]).
    } else if circuit_command["descent_vs"] < 0 {
        set desired_vertical_speed to min(desired_vertical_speed,circuit_command["descent_vs"]).
    }
    if powered_circuit <> route["powered_circuit"] {
        flight_log_event("terminal_powered_circuit","active="+powered_circuit+"|phase="+route["phase"]+
            "|go_arounds="+route["go_around_count"]+"|altitude="+round(ship:altitude-runway_altitude,1)+
            "|ceiling="+round(circuit_command["ceiling"]-runway_altitude,1)+
            "|airspeed="+round(ship:airspeed,1)+"|vertical_speed="+round(ship:verticalspeed,2)+
            "|energy_margin="+round(route["energy_margin"],1)+"|remaining_distance="+round(distance,1)).
        set route["powered_circuit"] to powered_circuit.
    }
    set route["circuit_climb_vs"] to circuit_command["climb_vs"].
    set route["circuit_throttle_scale"] to circuit_command["throttle_scale"].
    if debug_due {
        set debug_data["circuit_climb_vs"] to circuit_command["climb_vs"].
        set debug_data["circuit_throttle_scale"] to circuit_command["throttle_scale"].
        set debug_data["circuit_ceiling"] to 0.
        if powered_circuit { set debug_data["circuit_ceiling"] to circuit_command["ceiling"]-runway_altitude. }
        set debug_data["go_around_count"] to route["go_around_count"].
    }

    local pitch_bias is 0.
    local profile_pitch_feedforward is 0.
    local pitch_saturated is false.
    local preflare_pullup_active is false.
    local preflare_pullup_fraction is 0.
    local high_energy_pid_output is 0.
    local turn_pitch_raw_bias is 0.
    local turn_pitch_limit_active is false.
    if high_energy_active {
        set route["high_energy_pitch_pid"]:setpoint to desired_vertical_speed.
        set high_energy_pid_output to route["high_energy_pitch_pid"]:update(time:seconds,ship:verticalspeed).
        set pitch_bias to high_energy_pid_output.
        set pitch_saturated to
            pitch_bias <= high_energy_config["minimum_pitch"] or
            pitch_bias >= high_energy_config["maximum_pitch"].
        set route["pitch_saturated"] to pitch_saturated.
        set route["preflare_pullup_active"] to false.
        set pid_log to high_energy_pid_output.
    } else if on_final {
        local pitch_solution is calculate_glideslope_pitch_command(
            desired_vertical_speed,ship:verticalspeed,ship:velocity:surface:mag,
            config_TR["final_pitch_trim_aoa"],config_TR["final_pitch_vertical_speed_gain"],
            config_TR["final_pitch_command_min"],config_TR["final_pitch_command_max"]
        ).
        set pitch_bias to pitch_solution["command"].
        set profile_pitch_feedforward to pitch_solution["feedforward"].
        set pitch_saturated to pitch_solution["saturated"].
        set pid_log to pitch_solution["correction"].
        local pullup_solution is calculate_preflare_pullup_command(
            active_profile_region,profile_altitude_error,pitch_bias,
            config_TR["final_preflare_pullup_start_error"],config_TR["final_preflare_pullup_full_error"],
            config_TR["final_preflare_pullup_pitch"]
        ).
        set pitch_bias to pullup_solution["command"].
        set preflare_pullup_active to pullup_solution["active"].
        set preflare_pullup_fraction to pullup_solution["fraction"].
        if preflare_pullup_active <> route["preflare_pullup_active"] {
            flight_log_event("terminal_preflare_pullup","active="+preflare_pullup_active+
                "|distance="+round(distance,1)+"|altitude="+round(ship:altitude-runway_altitude,1)+
                "|profile_error="+round(profile_altitude_error,1)+"|vertical_speed="+round(ship:verticalspeed,2)+
                "|pitch_command="+round(pitch_bias,2)+"|fraction="+round(preflare_pullup_fraction,2)+
                "|predictive_fraction="+round(route["preflare_predictive_fraction"],2)+
                "|pitch_floor_fraction="+round(route["preflare_pitch_floor_fraction"],2)+
                "|arrest_distance="+round(route["preflare_arrest_distance"],1)+
                "|profile_deficit_height="+round(route["preflare_profile_deficit_height"],1)+
                "|absolute_arrest_height="+round(route["preflare_absolute_arrest_height"],1)+
                "|clearance="+round(route["preflare_clearance_used"],1)+
                "|clearance_margin="+round(route["preflare_clearance_margin"],1)+
                "|response_delay="+round(route["preflare_response_delay"],2)+
                "|vertical_deceleration="+round(route["preflare_vertical_deceleration"],2)+
                "|mass="+round(ship:mass,2)+"|airspeed="+round(ship:airspeed,1)).
        }
        set route["preflare_pullup_active"] to preflare_pullup_active.
        if pitch_saturated <> route["pitch_saturated"] {
            flight_log_event("terminal_pitch_saturation","active="+pitch_saturated+
                "|distance="+round(distance,1)+"|altitude="+round(ship:altitude-runway_altitude,1)+
                "|vertical_speed="+round(ship:verticalspeed,2)+"|target_vertical_speed="+round(desired_vertical_speed,2)+
                "|pitch_command="+round(pitch_bias,2)).
        }
        set route["pitch_saturated"] to pitch_saturated.
    } else {
        set pitch_bias to max(config_TR["pitch_bias_min"], min(config_TR["pitch_bias_max"], (desired_vertical_speed - ship:verticalspeed) * config_TR["pitch_bias_gain"])).
        set turn_pitch_raw_bias to pitch_bias.
        if laythe_circuit_descent {
            // AoA steering adds the requested angle of attack to the pitch
            // baseline. Give it the descent path angle plus sink feedback.
            local descent_pitch is calculate_glideslope_pitch_command(desired_vertical_speed,ship:verticalspeed,
                ship:velocity:surface:mag,0,config_TR["pitch_bias_gain"],-27,8).
            set pitch_bias to descent_pitch["command"].
            set profile_pitch_feedforward to descent_pitch["feedforward"].
        } else if phase <> "go_around" and not low_circuit {
            local turn_pitch_solution is terminal_turn_pitch_limit(
                pitch_bias,turn_bank_command,roll_for(),turn_pitch_gs_altitude,
                ship:altitude,config_TR).
            set pitch_bias to turn_pitch_solution["command"].
            set turn_pitch_limit_active to turn_pitch_solution["active"].
        }
        set route["pitch_saturated"] to false.
        if route["preflare_pullup_active"] {
            flight_log_event("terminal_preflare_pullup","active=False|reason=left_final").
        }
        set route["preflare_pullup_active"] to false.
    }
    if turn_pitch_limit_active <> route["turn_pitch_limit_active"] {
        flight_log_event("terminal_turn_pitch_limit","active="+turn_pitch_limit_active+
            "|phase="+route["phase"]+"|target_distance="+round(target_distance,1)+
            "|glideslope_altitude="+round(turn_pitch_gs_altitude,1)+
            "|altitude="+round(ship:altitude,1)+"|turn_bank="+round(turn_bank_command,1)+
            "|actual_bank="+round(roll_for(),1)+"|raw_bias="+round(turn_pitch_raw_bias,2)+
            "|command="+round(pitch_bias,2)).
    }
    set route["turn_pitch_limit_active"] to turn_pitch_limit_active.
    local target_aoa is config_TR["nominal_target_aoa"].
    local max_energy_aoa is config_TR["max_energy_aoa"].
    local descent_min_aoa is config_TR["descent_min_aoa"].
    local descent_aoa_max is config_TR["descent_aoa_max"].
    if phase = "base" {
        set max_energy_aoa to config_TR["base_aoa_max"].
        set descent_min_aoa to config_TR["base_aoa_min"].
        set descent_aoa_max to config_TR["base_aoa_max"].
    }
    if phase = "intercept" or phase = "hold" {
        set max_energy_aoa to config_TR["hold_aoa_max"].
    }

    if glide_active {
        // Lift-induced drag is the next lever once the airbrake is open.
        if route["airbrake_fraction"] >= 0.95 and route["glide_excess_energy"] > 0 {
            set target_aoa to min(max_energy_aoa, config_TR["nominal_target_aoa"] +
                route["glide_excess_energy"] / config_TR["energy_aoa_gain_denominator"]).
        }
    } else if route["brake_energy_margin"] > config_TR["high_energy_threshold"] {
        set target_aoa to min(max_energy_aoa, config_TR["nominal_target_aoa"] + route["brake_energy_margin"] / config_TR["energy_aoa_gain_denominator"]).
    }
    if route["energy_margin"] < -config_TR["low_energy_margin"] {
        set target_aoa to descent_min_aoa.
        // 12-20 degrees costs a glide with normal lift a third more energy than
        // the AoA of its speed (flight 601, low on base).
        if glide_active and phase <> "go_around" and not powered_circuit {
            set target_aoa to min(target_aoa,route["glide_level_aoa"]).
        }
    }
    // Protect the mass-adjusted speed floor and energy budget. Unarrested
    // descent and go-around also require power, even with positive energy.
    local assist_margin is route["energy_margin"].
    if route:haskey("glide_active") { set assist_margin to terminal_glide_assist_margin(route,assist_margin). }
    if route["energy_hold_active"] { set assist_margin to max(assist_margin,route["energy_hold_margin"]). }
    if laythe_circuit_descent { set assist_margin to max(0,assist_margin). }
    // Gliding: the speed guard trades height for speed first, so thrust for
    // speed waits for a lower floor than the legacy 120 m/s.
    local assist_speed_scale is terminal_mass_speed_scale(ship:mass,config_TR).
    if glide_active and phase <> "go_around" {
        local mass_speed_scale is assist_speed_scale.
        set assist_speed_scale to terminal_glide_floor_scale(route,assist_speed_scale).
        if on_final {
            set assist_speed_scale to terminal_final_speed_floor_scale(assist_speed_scale,mass_speed_scale,
                route["energy_margin"],route["remaining_distance"],config_TR).
        }
    }
    local assist is terminal_scaled_assist(terminal_energy_throttle(assist_margin,ship:airspeed,config_TR,
        assist_speed_scale),circuit_command["throttle_scale"],config_TR).
    local energy_throttle is assist["energy"].
    local speed_throttle is assist["speed"].
    set dapthrottle to assist["command"].
    set dapthrottle to max(dapthrottle,route["recovery_throttle_floor"]).
    if route["propulsion_mode"] = "closed" {
        set dapthrottle to min(dapthrottle,route["propulsion_throttle"]).
    }
    local assist_reason is "idle".
    if energy_throttle > 0 { set assist_reason to "route_deficit". }
    if speed_throttle > energy_throttle { set assist_reason to "speed_floor". }
    if route["recovery_throttle_floor"] > 0 { set assist_reason to "descent_recovery". }
    if phase = "go_around" { set assist_reason to "go_around". }
    set debug_data["assist_margin"] to assist_margin.
    set debug_data["assist_deadband"] to 0.
    if route:haskey("assist_deadband") { set debug_data["assist_deadband"] to route["assist_deadband"]. }
    set debug_data["assist_energy"] to energy_throttle.
    set debug_data["assist_speed"] to speed_throttle.
    set debug_data["assist_reason"] to assist_reason.
    if assist_reason <> route["energy_assist_reason"] {
        local shortest_margin_text is "none".
        if route:haskey("shortest_glide_margin") { set shortest_margin_text to round(route["shortest_glide_margin"],1). }
        flight_log_event("terminal_energy_assist","from="+route["energy_assist_reason"]+"|to="+assist_reason+
            "|margin="+round(route["energy_margin"],1)+"|assist_margin="+round(assist_margin,1)+
            "|shortest_glide_margin="+shortest_margin_text+"|deadband="+round(debug_data["assist_deadband"],1)+
            "|loss_scale="+round(debug_data["glide_loss_scale"],3)+"|airspeed="+round(ship:airspeed,1)+
            "|energy_request="+round(energy_throttle,3)+
            "|speed_request="+round(speed_throttle,3)+"|throttle="+round(dapthrottle,3)).
        set route["energy_assist_reason"] to assist_reason.
    }
    if route["propulsion_mode"] = "closed" and dapthrottle > 0 {
        rapierson().
        togglerapiermode("closed").
    } else if dapthrottle > 0 {
        rapierson().
        togglerapiermode(body_landing_rapier_command("AIR")).
    } else if defined rapier_mode and rapier_mode = "ClosedCycle" {
        // Return to air mode after the requested descent assist ends; do not
        // keep the vessel in rocket mode while the route is coasting.
        // Bodies without oxygen stay in closed cycle instead of flaming out.
        togglerapiermode(body_landing_rapier_command("AIR")).
    }
    if dapthrottle > 0 {
        if defined abort_state and abort_state:haskey("policy") and abort_state["policy"]["use_nervs"] { nervson(). }
    }

    // AoA is lift as well as drag.  When the vertical controller needs more
    // descent, unload AoA instead of relying on pitch bias to fight a large
    // positive AoA command.  Low-energy cases keep their protective AoA and
    // throttle logic above.
    if route["energy_margin"] > config_TR["brake_energy"] {
        local descent_error is min(0, desired_vertical_speed - ship:verticalspeed).
        if descent_error < 0 {
            // Once the craft is descending too slowly, unload to a low-drag
            // descent AoA first, then reduce further as the error grows.
            set target_aoa to min(target_aoa, descent_aoa_max).
            set target_aoa to max(descent_min_aoa, target_aoa + descent_error * config_TR["descent_aoa_gain"]).
        }
    }
    if laythe_circuit_descent and ship:airspeed >= config_TR["minimum_speed"]*terminal_mass_speed_scale(ship:mass,config_TR) {
        set target_aoa to min(target_aoa,10).
    } else if route["turn_model_valid"] and not laythe_circuit_descent {
        set target_aoa to route["turn_model_aoa"].
    } else if fast_turn_active {
        set target_aoa to max(target_aoa,config_TR["fast_turn_target_aoa"]).
    }
    // Speed guard on the circuit legs (after the turn-model AoA, which
    // otherwise holds 20 deg and keeps the nose up while the speed bleeds,
    // flight 351): AoA 16 settles near 115 m/s, where the
    // envelope protection adds thrust (flight 346). Lower the AoA command as
    // the speed falls below the guard speed so the aircraft trades height for
    // speed. Short of energy it matters most: slow flight costs the most range.
    if glide_active and phase <> "go_around" and not on_final and not powered_circuit {
        local aoa_guard_config is config_TR["GlideEnergy"].
        local aoa_guard_deficit is max(0,route["glide_speeds"]["guard"]-ship:airspeed).
        if aoa_guard_deficit > 0 {
            set target_aoa to max(aoa_guard_config["guard_min_aoa"],target_aoa-aoa_guard_config["guard_aoa_gain"]*aoa_guard_deficit).
        }
    }

    if fast_turn_active <> route["fast_turn_active"] {
        flight_log_event("terminal_fast_turn","active="+fast_turn_active+
            "|phase="+route["phase"]+"|target_distance="+round(target_distance,1)+
            "|airspeed="+round(ship:airspeed,1)+"|glideslope_altitude="+
            round(turn_pitch_gs_altitude,1)+"|altitude="+round(ship:altitude,1)+
            "|bank="+round(turn_bank_command,1)+"|aoa="+round(target_aoa,1)+
            "|energy_margin="+round(route["energy_margin"],1)).
    }
    set route["fast_turn_active"] to fast_turn_active.
    // Restore the original final handoff: aerostr takes over once the bearing
    // to the threshold matches the runway heading.  Do not add a cross-track
    // or actual-prograde gate here; aerostr is responsible for the small
    // corrections that finish the alignment.
    local aerostr_final is false.
    if on_final {
        local threshold_heading is heading_to_target(runway_start).
        local alignment_tolerance is config_TR["final_alignment_heading_tolerance"].
        set aerostr_final to
            abs(normalized_heading_error(threshold_heading,centreline_course)) < alignment_tolerance and
            abs(normalized_heading_error(threshold_heading,track_course)) < alignment_tolerance * 5.
    }
    local go_around_climbout is phase = "go_around" and not (route:haskey("go_around_glide") and route["go_around_glide"]).
    if go_around_climbout {
        // Wings level while the commanded climb takes effect.  Turning at low
        // altitude was allowing the route to keep descending toward terrain.
        set dap["str_mode"] to "aoa".
        set dap["aoa"]["target_aoa"] to max(target_aoa,config_TR["GoAround"]["climb_aoa"]).
        set dap["aoa"]["target_bank"] to 0.
    } else if not(aerostr_final) {
        set dap["str_mode"] to "aoa".
        
        set dap["aoa"]["target_aoa"] to target_aoa.
        set dap["aoa"]["target_bank"] to turn_bank_command.

    }else{
        set dap["str_mode"] to "aerostr".
        local hed_error is normalized_heading_error(target_heading,track_course).
        set dap["aerostr"]["turn_heading"] to target_heading + hed_error * config_TR["final_heading_correction"].
        //if dap["aerostr"]["turn_heading"] > compass_for_prograde() + 2{
        //    set dap["aerostr"]["aerostr_Roll"] to 10.
        //}else if dap["aerostr"]["turn_heading"] < compass_for_prograde() - 2{
        //    set dap["aerostr"]["aerostr_Roll"] to -10.
        //}else{
            set dap["aerostr"]["aerostr_Roll"] to 0.
        //}
        set dap["aerostr"]["distance_pitch"] to pitch_bias.
        // The final controller supplies an absolute pitch; ascent trim must
        // not be added again by aerostr.
        set dap["aerostr"]["turn_pitch"] to 0.
        set dap["aerostr"]["turn_roll"] to 0.

    }

    // aoa_bank_management treats base_pitch as an absolute pitch
    // baseline, replacing pitch_for_prograde().  Terminal-route pitch_bias is
    // therefore passed directly in every AoA phase; adding prograde here
    // would double-count the baseline and make the DAP command disagree with
    // the displayed bias.
    set dap["aoa"]["base_pitch_override"] to true.
    local level_pitch_fraction is 0.
    local base_capture_active is false.
    local base_capture_pitch is 0.
    if on_final {
        local final_aoa is target_aoa + config_TR["final_aoa_offset"].
        set dap["aoa"]["base_pitch"] to pitch_bias.
        set dap["aoa"]["target_aoa"] to final_aoa.
        // AoA steering points the nose at base_pitch + AoA*cos(bank), but the
        // final pitch command is already an absolute pitch. Near wings level
        // that added up to 20 deg, so the command bottomed out near -2 deg and
        // the craft floated above the glideslope (flights 489, 530, 641).
        // It holds down to the handoff. Dropped at the start of the preflare it raised
        // the nose 21 deg on a final still converging, 90 m above the path (flight 608).
        if dap["str_mode"] = "aoa" and not high_energy_active {
            // The planned roll-out bank does not count as a turn: without this the
            // nose rose 6 degrees and the speed fell to 115 m/s (simulator, 613).
            set level_pitch_fraction to max(0,min(1,(20-abs(turn_bank_command-final_intercept_bank))/15)).
        }
        if level_pitch_fraction > 0 {
            set dap["aoa"]["base_pitch"] to pitch_bias - level_pitch_fraction*
                min(final_aoa,dap["envelope"]["max_aoa"])*cos(turn_bank_command).
        }
    }else{
        set dap["aoa"]["base_pitch"] to pitch_bias.
        // Every circuit leg, not only base: flights 510 and 511 repositioned with
        // -5 to -9 m/s for a -25 command, bled to 140 m/s, where the airbrake
        // closes, and reached base 2 km above the glideslope.
        if route:haskey("glide_vertical_active") and route["glide_vertical_active"] and
           (route["shortest_glide_margin"] > 0 or route["glide_follow_descent"]) {
            // The stored profile is for the direct distance to the runway. Legs that
            // lead away from it need the height for the way still to fly: flights
            // 537 and 545 dived early on it and joined final badly placed.
            local leg_profile_altitude is route["profile_altitude"].
            local leg_profile_gradient is route["profile_gradient"].
            if route["phase"] <> "base" {
                set leg_profile_altitude to max(leg_profile_altitude,calculate_glideslope_alt(distance)).
                set leg_profile_gradient to AVES["glideslope"]["angle1"].
            }
            local base_descent is glide_base_descent_command(desired_vertical_speed,ship:verticalspeed,ship:altitude,
                leg_profile_altitude,leg_profile_gradient,
                sqrt(max(0,ship:velocity:surface:mag^2-ship:verticalspeed^2)),ship:airspeed,
                max(abs(turn_bank_command),abs(roll_for())),route["glide_level_aoa"],
                route["glide_follow_descent"],config_TR["GlideEnergy"]).
            // AoA steering adds AoA*cos(bank) to the baseline. Only ever lower the nose.
            local lift_pitch is min(target_aoa,dap["envelope"]["max_aoa"])*cos(turn_bank_command).
            set dap["aoa"]["base_pitch"] to pitch_bias+base_descent["weight"]*
                min(0,base_descent["pitch"]-lift_pitch-pitch_bias).
            set desired_vertical_speed to desired_vertical_speed+base_descent["weight"]*
                (base_descent["vertical_speed"]-desired_vertical_speed).
            set base_capture_active to base_descent["weight"] > 0.5.
            set base_capture_pitch to base_descent["pitch"].
        }
    }
    if not route:haskey("base_capture_active") { route:add("base_capture_active",false). }
    if base_capture_active <> route["base_capture_active"] {
        set route["base_capture_active"] to base_capture_active.
        flight_log_event("terminal_base_capture","active="+base_capture_active+"|phase="+route["phase"]+
            "|distance="+round(distance,1)+"|altitude="+round(ship:altitude,1)+
            "|profile_altitude="+round(route["profile_altitude"],1)+"|airspeed="+round(ship:airspeed,1)+
            "|vertical_speed="+round(ship:verticalspeed,2)+"|target_vertical_speed="+round(desired_vertical_speed,2)+
            "|pitch="+round(pitch_for(),2)+"|pitch_command="+round(base_capture_pitch,2)+
            "|bank="+round(turn_bank_command,1)).
    }
    if not route:haskey("level_pitch_active") { route:add("level_pitch_active",false). }
    if (level_pitch_fraction > 0.5) <> route["level_pitch_active"] {
        set route["level_pitch_active"] to level_pitch_fraction > 0.5.
        flight_log_event("terminal_final_level_pitch","active="+route["level_pitch_active"]+
            "|distance="+round(distance,1)+"|altitude="+round(ship:altitude-runway_altitude,1)+
            "|bank="+round(turn_bank_command,1)+"|pitch_command="+round(pitch_bias,2)+
            "|aoa="+round(target_aoa,1)+"|base_pitch="+round(dap["aoa"]["base_pitch"],2)+
            "|vertical_speed="+round(ship:verticalspeed,2)+"|region="+active_profile_region+
            "|steering_mode="+dap["str_mode"]).
    }
    set debug_data["level_pitch_fraction"] to level_pitch_fraction.
    set debug_data["desired_vertical_speed"] to desired_vertical_speed.
    set debug_data["preflare_pullup_active"] to preflare_pullup_active.
    set debug_data["pitch_bias"] to pitch_bias.
    set debug_data["target_aoa"] to target_aoa.
    set debug_data["throttle"] to dapthrottle.
    set debug_data["Pid_log"] to pid_log.
    if debug_due {
        set debug_data["profile_altitude"] to route["profile_altitude"].
        set debug_data["profile_gradient"] to route["profile_gradient"].
        set debug_data["profile_error"] to route["profile_altitude"] - ship:altitude.
        set debug_data["profile_feedforward_vs"] to profile_feedforward_vs.
        set debug_data["profile_pitch_feedforward"] to profile_pitch_feedforward.
        set debug_data["pitch_saturated"] to pitch_saturated.
        set debug_data["preflare_pullup_fraction"] to preflare_pullup_fraction.
        for route_field in terminal_route_logged_fields { set debug_data[route_field] to route[route_field]. }
        set debug_data["turn_pitch_limit_active"] to turn_pitch_limit_active.
        set debug_data["turn_pitch_raw_bias"] to turn_pitch_raw_bias.
        set debug_data["turn_pitch_gs_altitude"] to turn_pitch_gs_altitude.
        set debug_data["turn_pitch_bank"] to turn_bank_command.
        set debug_data["fast_turn_active"] to fast_turn_active.
        set debug_data["high_energy_final_active"] to high_energy_active.
        set debug_data["high_energy_pitch_command"] to pitch_bias.
        set debug_data["high_energy_pid_output"] to high_energy_pid_output.
        if high_energy_solution:haskey("time_to_aim") {
            set debug_data["high_energy_desired_vs"] to high_energy_solution["desired_vertical_speed"].
            set debug_data["high_energy_time_to_aim"] to high_energy_solution["time_to_aim"].
        }
    }

    // pos_arrow's length is the height above the surface waypoint.  Clearing
    // before each redraw guarantees one current marker at the target altitude.
    if terminal_route_target_arrow_enabled {
        clearVecDraws().
        pos_arrow(route_target,"TR " + phase,route["target_altitude"],0.1).
        set terminal_route_target_arrow_active to true.
    } else if terminal_route_target_arrow_active {
        clearVecDraws().
        set terminal_route_target_arrow_active to false.
    }

    set Lastest_status to "terminal " + phase + " | energy " + round(route["energy_margin"]) + "m | loop " + route["hold_laps"].
}
