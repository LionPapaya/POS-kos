RUNONCEPATH("0:/Libraries/lib_body_env.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/terrain_navigation.ks").


// Libraries/Poseidon_SSTO/control.ks
// Purpose: Poseidon autopilot and control helpers (the `dap` control lexicon).
// - Initializes `dap` with `dap:setup()` and updates via `dap:update()`.
// - Implements autopilot modes (auto/aoa/aerostr/vector/css/off), engine helpers and utility actions (execute_node, reset_sys).
// Baseline pitch uses the AoA pitch-rate schedule; protection handbacks slew
// from the last applied recovery attitude before normal guidance resumes.
global dap is lex().
if not (dap:haskey("setup_done")) {
    dap:add("setup_done", false).
}
if not (dap:haskey("setup")) {
    dap:add("setup", {
    // Add variables to the lexicon
    if not (dap:haskey("aerostr")) {
        local aero_str is lexicon().
        aero_str:add("targetPitch", 0).
        aero_str:add("targetRoll", 0).
        aero_str:add("targetDirection", 90).
        aero_str:add("turn_pitch", 0).
        aero_str:add("turn_heading", 90).
        aero_str:add("turn_roll", 0).
        aero_str:add("distance_pitch", 0).
        aero_str:add("aerostr_pitch", 0).
        aero_str:add("aerostr_roll", 0).
        aero_str:add("aerostr_heading", 90).
        dap:add("aerostr", aero_str).
    }

    if not (dap:haskey("aoa")) {
        local aoa_str is lexicon().
        aoa_str:add("aoa_pitch", 0).
        aoa_str:add("aoa_yaw", 90).
        aoa_str:add("aoa_roll", 0).
        aoa_str:add("target_aoa", 0).
        aoa_str:add("target_bank", 0).
        aoa_str:add("smooth_target_aoa", 0).
        aoa_str:add("smooth_target_bank", 0).
        aoa_str:add("base_pitch", 0).
        aoa_str:add("base_pitch_override",false).
        aoa_str:add("requested_base_pitch",0).
        aoa_str:add("smooth_base_pitch",pitch_for_prograde()).
        // Fast-flight limit on the TEAM pitch command, for the logger.
        aoa_str:add("limit_reason","none").
        aoa_str:add("limit_event_reason","none").
        aoa_str:add("limit_changed_ut",0).
        aoa_str:add("raw_incidence",0).
        aoa_str:add("applied_incidence",0).
        aoa_str:add("raw_sideslip",0).
        aoa_str:add("applied_sideslip",0).
        dap:add("aoa", aoa_str).
    }

    if not dap:haskey("handoff") {
        dap:add("handoff",lex("active",false,"protected",false,
            "pitch",0,"yaw",0,"bank",0,"raw_pitch",0,"raw_yaw",0,"raw_bank",0)).
    }

    if not (dap:haskey("vector")) {
        local vector_str is lexicon().
        vector_str:add("targetVector", ship:facing:vector).
        dap:add("vector", vector_str).
    }

    if not (dap:haskey("css")) {
        local css is lexicon().
        css:add("pitch_out", 0).
        css:add("yaw_out", 90).
        css:add("roll_out", 0).
        css:add("pitch_aoa_spd", 0.5).
        css:add("roll_aoa_spd", 1).
        css:add("pitch_aerostr_spd", 1).
        css:add("yaw_aerostr_spd", 0.8).
        css:add("roll_aerostr_spd", 0.7).
        css:add("last_roll",0).
        css:add("last_aoa",0).
        dap:add("css", css).

    }

    if not (dap:haskey("envelope")) {
        local envelope is lexicon().
        envelope:add("state", "normal").
        envelope:add("regime", "normal").
        envelope:add("max_aoa", 30).
        envelope:add("max_bank", 90).
        envelope:add("min_throttle", 0).
        envelope:add("last_aoa", calc_aoa()).
        envelope:add("last_speed", ship:airspeed).
        envelope:add("last_pitch_error", 0).
        envelope:add("pitchdown_timer", 0).
        envelope:add("authority_timer", 0).
        envelope:add("upset_timer", 0).
        envelope:add("stable_timer", 0).
        envelope:add("rcs_assist", false).
        envelope:add("restore_steering", false).
        envelope:add("last_control_log", -999999).
        envelope:add("control_log_header", false).
        // Terrain-protection state.  The Bounds object is intentionally
        // captured once: kOS keeps it live while avoiding the cost and noise
        // of constructing a new bounds structure each control tick.
        envelope:add("terrain_bounds", ship:bounds).
        envelope:add("terrain_state", "inhibited").
        envelope:add("terrain_worst_clearance", 999999).
        envelope:add("terrain_required_clearance", 0).
        envelope:add("terrain_clear_timer", 0).
        envelope:add("terrain_inhibit_reason", "not_armed").
        envelope:add("terrain_final_captured", false).
        envelope:add("terrain_glideslope_state", "off").
        dap:add("envelope", envelope).
    }
    // Permit a script reload during a flight: an envelope created by an
    // earlier GPWS version does not yet carry the approach-capture fields.
    if not dap["envelope"]:haskey("terrain_inhibit_reason") {
        dap["envelope"]:add("terrain_inhibit_reason", "not_armed").
    }
    if not dap["envelope"]:haskey("terrain_final_captured") {
        dap["envelope"]:add("terrain_final_captured", false).
    }
    if not dap["envelope"]:haskey("terrain_glideslope_state") {
        dap["envelope"]:add("terrain_glideslope_state", "off").
    }

    if not dap["envelope"]:haskey("terrain_navigation") {
        dap["envelope"]:add("terrain_navigation",terrain_scan_state()).
    }

    if not (dap:haskey("dap_mode")) {
        dap:add("dap_mode", "auto").
    }

    if not (dap:haskey("str_mode")) {
        dap:add("str_mode", "aerostr").
    }

    if not (dap:haskey("dap_mode_set")) {
        dap:add("dap_mode_set", lex("str_mode", "aerostr", "dapmode", "auto")).
    }

    if not (dap:haskey("l_t")) {
        dap:add("l_t",time:seconds).
    }
        if not (dap:haskey("dt")) {
        dap:add("dt",0.1).
    }
    set steeringmanager:pitchtorquefactor to 1.
    set steeringmanager:yawtorquefactor to 1.
    set steeringmanager:rollcontrolanglerange to 100.
    steeringManager:resetpids().
    
    lock dap_steering to heading(dap["aerostr"]["targetDirection"], dap["aerostr"]["targetPitch"], dap["aerostr"]["targetRoll"]).
    lock steering to dap_steering.
    if not(defined(dapthrottle)){
        global dapthrottle is 0.
    }
    lock throttle to recovery_throttle(dapthrottle,dap["envelope"]["min_throttle"]).

    set dap["setup_done"] to true.
}).
}

function envelope_clamp {
    parameter value, lower, upper.
    return max(lower,min(value,upper)).
}

// The baseline is an absolute pitch, just like aoa_bank_management's third
// argument. Slew it independently of AoA so an unsmoothed baseline cannot
// bypass the existing pitch-rate limit. Zero remains a valid explicit value.
function dap_smooth_baseline {
    parameter previous_pitch, requested_pitch, elapsed, pitch_rate.
    // A slow solve must not accumulate permission for a large catch-up step.
    return changeRate(previous_pitch,requested_pitch,max(0,min(0.5,elapsed)),pitch_rate).
}

// Bound the attitude TEAM really commands in fast flight. Its vertical law
// passes an absolute baseline (up to +-20 degrees) in place of the prograde
// pitch, and AoA*cos(bank) is added to that. max_aoa limits only the AoA part,
// so flights 601, 602 and 611 were told to fly 30 to 35 degrees off prograde
// after the entry handoff and departed. In a bank the excess baseline is also
// sideslip (excess*sin(bank)): 21 degrees of it departed flight 611 again.
// Returns the baseline to fly. Slower flight keeps the full baseline.
// Above FAST_SPEED the bound falls to FAST_INCIDENCE: held to 18 degrees at 1,400 m/s the craft still
// overshot to 20 (flights 615, 731), and departed when it was heavy or tail heavy (623, 625, 740).
// Flight 743 departed at 1,090 m/s when it rolled from -50 to 45 degrees of bank at 18 degrees.
function dap_team_fast_share {
    parameter airspeed_now, limits.
    return max(0,min(1,(airspeed_now-limits["taper_speed"])/max(1,limits["fast_speed"]-limits["taper_speed"]))).
}
function dap_limit_team_baseline {
    parameter baseline, commanded_aoa, commanded_bank, prograde_pitch, airspeed_now, limits, aoa_state.
    local lift_pitch is commanded_aoa*cos(commanded_bank).
    local side_angle is commanded_aoa*sin(commanded_bank).
    local bank_sine is abs(sin(commanded_bank)).
    local raw_offset is baseline+lift_pitch-prograde_pitch.
    local offset is raw_offset.
    local reason is "none".
    local weight is max(0,min(1,(airspeed_now-limits["fade_speed"])/
        max(1,limits["full_speed"]-limits["fade_speed"]))).
    if weight > 0 {
        // Sideslip first: the two incidence bounds have the last word.
        if abs(offset-lift_pitch)*bank_sine > limits["maximum_sideslip"] {
            local excess_limit is limits["maximum_sideslip"]/bank_sine.
            set offset to lift_pitch+max(-excess_limit,min(excess_limit,offset-lift_pitch)).
            set reason to "sideslip".
        }
        local incidence is limits["maximum_incidence"]-
            dap_team_fast_share(airspeed_now,limits)*(limits["maximum_incidence"]-limits["fast_incidence"]).
        local nose_up is sqrt(max(0,incidence^2-side_angle^2)).
        if offset > nose_up {
            set offset to nose_up.
            set reason to "nose_up".
        } else if offset < -limits["maximum_nose_down"] {
            set offset to -limits["maximum_nose_down"].
            set reason to "nose_down".
        }
        set offset to raw_offset+weight*(offset-raw_offset).
        // Grazing the bound, or almost faded out, is not worth an event.
        if abs(offset-raw_offset) < 0.25 { set reason to "none". }
    }
    set aoa_state["limit_reason"] to reason.
    set aoa_state["raw_incidence"] to sqrt(raw_offset^2+side_angle^2).
    set aoa_state["applied_incidence"] to sqrt(offset^2+side_angle^2).
    set aoa_state["raw_sideslip"] to (raw_offset-lift_pitch)*bank_sine.
    set aoa_state["applied_sideslip"] to (offset-lift_pitch)*bank_sine.
    return baseline+offset-raw_offset.
}

// One event per change of the active bound, held a second against chatter.
function dap_log_team_limit {
    parameter aoa_state, now_time.
    local reason is aoa_state["limit_reason"].
    if reason = aoa_state["limit_event_reason"] {
        set aoa_state["limit_changed_ut"] to now_time.
        return.
    }
    if aoa_state["limit_event_reason"] <> "none" and now_time-aoa_state["limit_changed_ut"] < 1 { return. }
    flight_log_event("team_attitude_limit","from="+aoa_state["limit_event_reason"]+"|to="+reason+
        "|raw_incidence="+round(aoa_state["raw_incidence"],2)+"|applied_incidence="+round(aoa_state["applied_incidence"],2)+
        "|raw_sideslip="+round(aoa_state["raw_sideslip"],2)+"|applied_sideslip="+round(aoa_state["applied_sideslip"],2)+
        "|aoa="+round(calc_aoa(),2)+"|bank="+round(roll_for(),2)+"|bank_command="+round(aoa_state["smooth_target_bank"],2)+
        "|requested_baseline="+round(aoa_state["requested_base_pitch"],2)+"|airspeed="+round(ship:airspeed,1)+
        "|vertical_speed="+round(ship:verticalspeed,1)+"|q_kpa="+round(ship:q*101.325,2)).
    set aoa_state["limit_event_reason"] to reason.
    set aoa_state["limit_changed_ut"] to now_time.
}

function dap_smooth_angle {
    parameter previous_angle, requested_angle, elapsed, angle_rate.
    local delta_angle is mod(requested_angle-previous_angle+540,360)-180.
    return previous_angle+changeRate(0,delta_angle,max(0,min(0.5,elapsed)),angle_rate).
}

function dap_handoff_step {
    parameter handoff, requested_pitch, requested_yaw, requested_bank, elapsed, pitch_rate, rotation_rate.
    set handoff["raw_pitch"] to requested_pitch.
    set handoff["raw_yaw"] to requested_yaw.
    set handoff["raw_bank"] to requested_bank.
    set handoff["pitch"] to dap_smooth_baseline(handoff["pitch"],requested_pitch,elapsed,pitch_rate).
    set handoff["yaw"] to dap_smooth_angle(handoff["yaw"],requested_yaw,elapsed,rotation_rate).
    set handoff["bank"] to dap_smooth_angle(handoff["bank"],requested_bank,elapsed,rotation_rate).
    set handoff["active"] to abs(handoff["pitch"]-requested_pitch) > 0.01 or
        abs(mod(handoff["yaw"]-requested_yaw+540,360)-180) > 0.01 or
        abs(mod(handoff["bank"]-requested_bank+540,360)-180) > 0.01.
}

// Called only after normal commands or protection have produced the final
// attitude. Emergency protection is immediate; only its return is damped.
function dap_protection_handoff {
    parameter protection_active.
    local handoff is dap["handoff"].
    if protection_active {
        set handoff["pitch"] to dap["aoa"]["aoa_pitch"].
        set handoff["yaw"] to dap["aoa"]["aoa_yaw"].
        set handoff["bank"] to dap["aoa"]["aoa_roll"].
        set handoff["protected"] to true. set handoff["active"] to false.
        return.
    }
    if dap["dap_mode"] = "off" or dap["str_mode"] = "vector" {
        set handoff["protected"] to false. set handoff["active"] to false.
        return.
    }
    if handoff["protected"] {
        set handoff["protected"] to false. set handoff["active"] to true.
        // The normal controller ran in the background during recovery.
        // Rebase its smoothing state on the command that really held STEERING.
        set dap["aoa"]["smooth_target_bank"] to handoff["bank"].
        set dap["aoa"]["smooth_target_aoa"] to min(dap["envelope"]["max_aoa"],
            max(0,handoff["pitch"]-pitch_for_prograde())).
        set dap["aoa"]["smooth_base_pitch"] to handoff["pitch"]-
            dap["aoa"]["smooth_target_aoa"]*cos(handoff["bank"]).
        flight_log_event("protection_handoff_start","mode="+dap["str_mode"]+
            "|pitch="+round(handoff["pitch"],2)+"|bank="+round(handoff["bank"],2)).
    }
    if not handoff["active"] { return. }
    local command_state is dap["aoa"].
    local pitch_key is "aoa_pitch". local yaw_key is "aoa_yaw". local bank_key is "aoa_roll".
    if dap["str_mode"] = "aerostr" {
        set command_state to dap["aerostr"].
        set pitch_key to "targetPitch". set yaw_key to "targetDirection". set bank_key to "targetRoll".
    }
    if dap["dap_mode"] = "css" {
        set command_state to dap["css"].
        set pitch_key to "pitch_out". set yaw_key to "yaw_out". set bank_key to "roll_out".
    }
    local rate_band is "low".
    if ship:altitude > AVES["TEAMAltitude"] { set rate_band to "high". }
    dap_handoff_step(handoff,command_state[pitch_key],command_state[yaw_key],command_state[bank_key],
        dap["dt"],AVES["Pitch_rate"][rate_band],AVES["Rotation_rate"][rate_band]).
    set command_state[pitch_key] to handoff["pitch"].
    set command_state[yaw_key] to handoff["yaw"].
    set command_state[bank_key] to handoff["bank"].
    if not handoff["active"] { flight_log_event("protection_handoff_complete","mode="+dap["str_mode"]). }
}

function envelope_terrain_reset {
    parameter envelope, terrain_state is "inhibited", inhibit_reason is "not_armed", final_captured is false,
        keep_glideslope_scan is false.
    set envelope["terrain_state"] to terrain_state.
    set envelope["terrain_worst_clearance"] to 999999.
    set envelope["terrain_required_clearance"] to 0.
    set envelope["terrain_clear_timer"] to 0.
    set envelope["terrain_inhibit_reason"] to inhibit_reason.
    set envelope["terrain_final_captured"] to final_captured.
    if keep_glideslope_scan { return. }
    if envelope:haskey("terrain_glideslope_state") { set envelope["terrain_glideslope_state"] to "off". }
    // Inhibited flight resets on every update; only a used scan needs replacing.
    if envelope:haskey("terrain_navigation") {
        local scan is envelope["terrain_navigation"].
        if scan["started_ut"] > -999999 or scan["completed_ut"] > -999999 {
            set envelope["terrain_navigation"] to terrain_scan_state().
        }
    }
}

// Only an established terminal final is permitted to own terrain protection.
// Merely selecting the final route phase is not enough: the aircraft must be
// on the localizer, glideslope, speed, descent, and bank limits that authorize
// the landing handoff.  The landing flare inherits that captured approach.
// The capture corridor must include normal tracking error around the final
// controller's most negative command. Otherwise GPWS repeatedly interrupts
// that same command as sink crosses -45 m/s (flight 417).
function envelope_terrain_final_sink_limit {
    parameter terrain_config, config_TR.
    local deepest_command is config_TR["final_profile_min_vertical_speed"].
    if defined terminal_route and terminal_route:haskey("glide_active") and terminal_route["glide_active"] and
       ship:altitude-runway_altitude > config_TR["GlideEnergy"]["final_catch_up_height"] {
        set deepest_command to config_TR["GlideEnergy"]["final_catch_up_vs"].
    }
    return min(terrain_config["final_inhibit_min_vertical_speed"],
        deepest_command-config_TR["GoAround"]["vertical_tracking_error"]).
}

function envelope_terrain_final_cross_track_limit {
    parameter distance_to_threshold, terrain_config, config_TR.
    local inner_distance is config_TR["PreflareCommit"]["distance"].
    local blend is max(0,min(1,(distance_to_threshold-inner_distance)/
        max(1,terrain_config["final_inhibit_alignment_distance"]-inner_distance))).
    local inner_limit is config_TR["LandingCommit"]["maximum_cross_track"].
    return inner_limit+blend*max(0,terrain_config["final_inhibit_outer_cross_track"]-inner_limit).
}

function envelope_terrain_landing_inhibit_reason {
    parameter envelope.
    if not (defined step) { return "". }
    if step = "landing" and envelope["terrain_final_captured"] {
        return "landing_final_captured".
    }
    if step = "TEAM" and defined terminal_route and
       terminal_route:haskey("phase") and terminal_route["phase"] = "final" {
        local terrain_config is AVES["Envelope"]["Terrain"].
        local planned_preflare_pullup is defined terminal_route_debug and
            terminal_route_debug:haskey("preflare_pullup_active") and
            terminal_route_debug["preflare_pullup_active"].
        local minimum_glideslope_error is terrain_config["final_inhibit_min_glideslope_error"].
        if planned_preflare_pullup {
            set minimum_glideslope_error to terrain_config["final_inhibit_preflare_min_glideslope_error"].
        }
        local final_geometry is terminal_route_geometry().
        local capture_cross_track is envelope_terrain_final_cross_track_limit(final_geometry["distance"],
            terrain_config,AVES["TerminalRoute"]).
        local final_capture is terminal_route_final_approach_capture(terminal_route,envelope_terrain_final_sink_limit(terrain_config,AVES["TerminalRoute"]),terrain_config["final_inhibit_max_vertical_speed"],minimum_glideslope_error,0,false,capture_cross_track,terrain_config["final_inhibit_max_speed"]).
        if final_capture["captured"] {
            if planned_preflare_pullup { return "terminal_preflare_pullup". }
            return "terminal_final_captured".
        }
    }
    return "".
}

function envelope_terrain_inhibit_reason {
    parameter envelope, terrain_config.
    // The vacuum landing controller owns its clearance, braking, and
    // translation solution.  GPWS is an aerodynamic-flight protection layer;
    // allowing it to seize a vector-guided NERV descent would discard the
    // landing controller's commanded thrust direction.  The dedicated script
    // logs this inhibit state and clears the flag on every exit path.
    if defined vacuum_landing_active and vacuum_landing_active {
        return "vacuum_landing".
    }
    // Vacuum ascent has its own low-altitude clearance controller and must
    // retain the RCS/vector command that lifts Poseidon from its tail support.
    if defined vacuum_ascent_active and vacuum_ascent_active {
        return "vacuum_ascent".
    }
    // A powered Duna landing is stopped by its braking burn. Duna's air never stops the glide:
    // 23 recorded pull-ups changed the sink by 0 to 2.5 m/s^2 (3.7 at best) and only disturbed
    // the levelling of the lander, which chooses the braking height itself.
    if envelope_duna_aero_coast() {
        return "duna_brake_descent".
    }
    if not terrain_config["enabled"] {
        return "disabled".
    }
    if ship:status <> "FLYING" {
        return "not_flying".
    }
    if defined step and (step = "launch" or step = "rotate") {
        return "launch_or_rotate".
    }
    local landing_inhibit_reason is envelope_terrain_landing_inhibit_reason(envelope).
    if landing_inhibit_reason <> "" {
        return landing_inhibit_reason.
    }

    if ship:groundspeed < terrain_config["arm_min_groundspeed"] {
        return "low_groundspeed".
    }
    if alt:radar > terrain_config["arm_max_radar_altitude"] {
        return "above_arm_altitude".
    }
    return "".
}

// Can the engines turn a pull-up into a climb? Fuel and thrust decide it, not the throttle.
function envelope_terrain_powered {
    parameter escape_config, local_gravity.
    return ship:liquidfuel >= escape_config["powered_minimum_fuel"] and
        ship:availablethrust >= escape_config["powered_thrust_weight"]*ship:mass*local_gravity.
}

// Seconds that remain before the escape must start. Only a pull-up clears the ground met before
// the descent ends. Higher ground farther on can also be passed by turning away, which needs the
// distance of the turn; protection waits for the later of the two.
function envelope_terrain_time_left {
    parameter scan, navigation_config, local_gravity.
    local scan_age is max(0,time:seconds-scan["central_ut"]).
    local turn_time is 999999.
    if scan["recovery_conflict_time"] < 999999 {
        local escape is scan["escape"].
        set turn_time to scan["recovery_conflict_time"]-escape["response"]-navigation_config["rollout_seconds"]-
            escape["speed"]/(local_gravity*tan(navigation_config["escape_bank"])).
    }
    if scan["safe_delay"] >= 0 { set turn_time to scan["safe_delay"]. }
    return min(scan["near_delay"],turn_time)-scan_age.
}

// The glideslope data the central scan needs, only while flying the final.
function envelope_terrain_final_approach {
    parameter terrain_config.
    if not (defined step and step = "TEAM" and defined terminal_route and defined runway_altitude) { return lex(). }
    if not terminal_route:haskey("phase") or terminal_route["phase"] <> "final" { return lex(). }
    local approach is lex("start",runway_start,"heading",runway_heading,"altitude",runway_altitude,
        "margin",terrain_config["final_descent_terrain_margin"],
        "clearance",terrain_config["final_descent_profile_clearance"],
        "steep_distance",AVES["glideslope"]["preflare_start"]).
    if terminal_route:haskey("final_intercept_active") and terminal_route["final_intercept_active"] {
        approach:add("intercept",AVES["TerminalRoute"]).
        approach:add("intercept_lookahead",terminal_route_debug["final_intercept_lookahead"]).
    }
    return approach.
}

// A captured final used to switch terrain protection off outright, so ground
// rising through the glideslope ahead was flown into. Keep scanning while
// captured: the steep segment ahead must stay this far under the glideslope,
// or protection stays armed. Blocked holds until the margin is regained.
function envelope_terrain_glideslope_state {
    parameter scan, terrain_config, previous_state.
    if not scan["glideslope_scanned"] { return "pending". }
    local required_clearance is terrain_config["final_captured_terrain_clearance"].
    if previous_state = "blocked" { set required_clearance to required_clearance+terrain_config["final_captured_terrain_release"]. }
    if scan["glideslope_clearance"] < required_clearance { return "blocked". }
    return "clear".
}

// The preflare ends its sink close to the ground on purpose. With the terrain
// ahead clear, the route's own check that it can be flown decides there.
// It must be fresh.
function envelope_terrain_final_preflare_sound {
    parameter scan, terrain_config.
    if not scan["central_approach_clear"] { return false. }
    if time:seconds-scan["central_ut"] > terrain_config["Navigation"]["maximum_age"] { return false. }
    if not (defined step and step = "TEAM" and defined terminal_route) { return false. }
    if not terminal_route:haskey("preflare_sound") { return false. }
    return terminal_route["phase"] = "final" and terminal_route["preflare_sound"] and
        time:seconds-terminal_route["preflare_sound_ut"] <= AVES["TerminalRoute"]["PreflareSound"]["maximum_age"].
}

// Room a pull-up must keep above the ground. It shrinks close to the ground, and more on a
// final that is on its glideslope over clear ground: the preflare starts there just after the
// usual floor is reached. A half-second pull-up 77 m high then floated past the runway end
// (simulator, final 154 m beside the centreline).
function envelope_terrain_escape_floor {
    parameter scan, terrain_config, height_above_ground.
    local escape_config is terrain_config["Escape"].
    local room is max(escape_config["minimum_floor"],min(escape_config["floor"],
        escape_config["floor_fraction"]*height_above_ground)).
    if scan["central_approach_clear"] and envelope_terrain_final_approach(terrain_config):length > 0 {
        local final_distance is terminal_route_geometry()["distance"].
        if ship:altitude-calculate_glideslope_alt(final_distance) >= terrain_config["final_inhibit_min_glideslope_error"] {
            set room to min(room,escape_config["final_floor"]).
        }
    }
    return room.
}

// Pull up only when waiting longer would make the ground unavoidable. Every scan
// flies the escape over the terrain ahead, started now and after a few delays. The
// result is the time left, and protection acts when that runs out. How far the
// craft is below a glideslope, or how fast it sinks high up, is not a reason.
function envelope_terrain_refresh {
    parameter envelope, terrain_config, dt.

    local inhibit_reason is envelope_terrain_inhibit_reason(envelope,terrain_config).
    local glideslope_watch is terrain_config["final_captured_terrain_watch"] and
        (inhibit_reason = "terminal_final_captured" or inhibit_reason = "terminal_preflare_pullup").
    if inhibit_reason <> "" and not glideslope_watch {
        local final_captured is inhibit_reason = "terminal_final_captured" or
            inhibit_reason = "terminal_preflare_pullup" or
            inhibit_reason = "landing_final_captured".
        envelope_terrain_reset(envelope,"inhibited",inhibit_reason,final_captured).
        if envelope["state"] = "terrain_pullup" {
            set envelope["state"] to "normal".
            set envelope["restore_steering"] to true.
        }
        return.
    }
    local navigation_config is terrain_config["Navigation"].
    local scan is envelope["terrain_navigation"].
    local scan_now is time:seconds.
    local escape_config is terrain_config["Escape"].
    local local_gravity is ship:body:mu/(ship:body:radius+ship:altitude)^2.
    if scan["paths"]:length = 0 and scan_now >= scan["next_start"] {
        local horizontal_velocity is ship:velocity:surface-ship:up:vector*vdot(ship:velocity:surface,ship:up:vector).
        local bottom_height is envelope["terrain_bounds"]:bottomalt.
        local ground_height is ship:geoposition:terrainheight.
        if ship:body:hasocean { set ground_height to max(ground_height,0). }
        local escape_floor is envelope_terrain_escape_floor(scan,terrain_config,bottom_height-ground_height).
        terrain_scan_start(scan,ship:geoposition,compass_for_prograde(),horizontal_velocity:mag,
            bottom_height,ship:verticalspeed,local_gravity,navigation_config,scan_now,roll_for(),
            terrain_escape_capability(ship:q*constant:atmtokpa,ship:mass,local_gravity,ship:velocity:surface:mag,
                ship:verticalspeed,roll_for(),envelope_terrain_powered(escape_config,local_gravity),escape_config),
            envelope_terrain_final_approach(terrain_config),escape_floor).
    }
    terrain_scan_advance(scan,navigation_config,scan_now).
    if glideslope_watch {
        set envelope["terrain_glideslope_state"] to envelope_terrain_glideslope_state(scan,terrain_config,
            envelope["terrain_glideslope_state"]).
        if envelope["terrain_glideslope_state"] <> "blocked" {
            envelope_terrain_reset(envelope,"inhibited",inhibit_reason,true,true).
            if envelope["state"] = "terrain_pullup" {
                set envelope["state"] to "normal".
                set envelope["restore_steering"] to true.
            }
            return.
        }
    } else {
        set envelope["terrain_glideslope_state"] to "off".
    }
    set envelope["terrain_inhibit_reason"] to "".
    set envelope["terrain_final_captured"] to false.
    // Nothing is known before the first scan is complete, a few updates after arming.
    if scan["central_ut"] = -999999 {
        set scan["trigger_reason"] to "not_scanned".
        return.
    }
    local time_left is envelope_terrain_time_left(scan,navigation_config,local_gravity).
    set scan["time_left"] to time_left.
    set envelope["terrain_required_clearance"] to scan["escape_floor"].
    set envelope["terrain_worst_clearance"] to scan["recovery_margin"]+scan["escape_floor"].
    local pull_up_works is scan["safe_delay"] >= 0.
    local threat is time_left <= escape_config["reserve_seconds"].
    set scan["trigger_reason"] to "clear".
    if threat {
        set scan["trigger_reason"] to choose "last_pull_up" if pull_up_works else "last_turn".
        if envelope["state"] <> "terrain_pullup" and envelope_terrain_final_preflare_sound(scan,terrain_config) {
            set scan["trigger_reason"] to "final_preflare_sound".
            set threat to false.
        }
    }
    local escape_fresh is scan["escape_valid"] and scan_now-scan["completed_ut"] <= navigation_config["maximum_age"] and
        abs(terrain_heading_delta(compass_for_prograde(),scan["escape_snapshot_course"])) <= 5.
    if not escape_fresh { set scan["escape_valid"] to false. }

    if envelope["state"] = "terrain_pullup" {
        // A turn once begun is finished: its new course clears before the old one would.
        set scan["mode"] to choose "turn" if escape_fresh and not pull_up_works else "climb".
        // Hand back as soon as there is time again. Waiting for a climb threw heavy
        // craft 250 m over the glideslope (flights 796, 797 and 800).
        local sink_arrested is ship:verticalspeed >= -escape_config["release_sink"].
        if time_left >= escape_config["release_seconds"] and
           (sink_arrested or time_left >= escape_config["release_sinking_seconds"]) {
            set envelope["terrain_clear_timer"] to envelope["terrain_clear_timer"] + dt.
            if envelope["terrain_clear_timer"] >= escape_config["release_stable_seconds"] {
                set envelope["state"] to "normal".
                set envelope["terrain_state"] to "normal".
                set envelope["terrain_clear_timer"] to 0.
                set envelope["restore_steering"] to true.
                set scan["mode"] to "monitor".
            }
        } else {
            set envelope["terrain_clear_timer"] to 0.
        }
        return.
    }

    set scan["mode"] to "monitor".
    if threat {
        set scan["mode"] to choose "turn" if escape_fresh and not pull_up_works else "climb".
        set envelope["state"] to "terrain_pullup".
        set envelope["terrain_state"] to "pullup".
        set envelope["terrain_clear_timer"] to 0.
    } else if time_left <= escape_config["caution_seconds"] {
        set envelope["terrain_state"] to "caution".
    } else {
        set envelope["terrain_state"] to "normal".
    }
}

// Entry recovery restores attitude, not a climb: an orbital descent may
// remain controllable with negative flight-path pitch throughout recovery.
// The Duna powered-landing glide is an entry too: it descends at 100-150 m/s
// and a 30 degree pull-up held until the pitch reached 30 degrees climbed from
// 10 to 18 km and flew past the pad (flights 132, 133, 136).
function envelope_in_atmospheric_entry {
    if not (defined step) { return false. }
    if step = "ATM_LAND" { return defined atm_land and atm_land:haskey("duna_profile") and
        atm_land["duna_profile"] and atm_land["phase"] = "glide". }
    return step:startswith("reentry_").
}

function envelope_upset_pullup_aoa {
    parameter envelope, recovery_config, entry_recovery.
    if entry_recovery {
        // Leave tracking margin below the release gate even at high speed.
        return max(0, min(recovery_config["recovery_safe_aoa"], envelope["max_aoa"]) - 2).
    }
    return envelope["max_aoa"].
}

function envelope_upset_release {
    parameter envelope, recovery_config, entry_recovery, recovery_aoa, recovery_rate, recovery_bank, recovery_pitch, recovery_dt.
    if defined step and step = "ascent_alignment" {
        // A nose-up attitude alone is not recovered forward flight. This
        // prevents the near-vertical roll ambiguity from repeatedly releasing
        // and retriggering recovery while the aircraft loses all its speed.
        if recovery_pitch >= 0 and recovery_pitch <= recovery_config["departure_recovery_max_pitch"] and
           abs(recovery_bank) <= recovery_config["departure_recovery_max_bank"] and
           abs(recovery_aoa) <= min(recovery_config["recovery_safe_aoa"],envelope["max_aoa"]) and
           abs(recovery_rate) <= recovery_config["entry_recovery_max_aoa_rate"] and
           ship:airspeed >= recovery_config["departure_recovery_min_speed"] {
            set envelope["stable_timer"] to envelope["stable_timer"]+recovery_dt.
        } else { set envelope["stable_timer"] to 0. }
        return envelope["stable_timer"] >= recovery_config["departure_recovery_stable_time"].
    }
    if not entry_recovery {
        return recovery_pitch >= recovery_config["recovery_exit_pitch"] and recovery_aoa <= envelope["max_aoa"].
    }
    if abs(recovery_aoa) <= min(recovery_config["recovery_safe_aoa"],envelope["max_aoa"]) and
       abs(recovery_rate) <= recovery_config["entry_recovery_max_aoa_rate"] and
       abs(recovery_bank) <= recovery_config["entry_recovery_max_bank"] {
        set envelope["stable_timer"] to envelope["stable_timer"] + recovery_dt.
    } else {
        set envelope["stable_timer"] to 0.
    }
    return envelope["stable_timer"] >= recovery_config["entry_recovery_stable_time"].
}

function vessel_monopropellant_amount {
    for resource in ship:resources {
        if resource:name = "MonoPropellant" { return resource:amount. }
    }
    return 0.
}

// The reaction wheels turn this craft at 2.4 deg/s. RCS held on all the time spent the 62 units left after
// an XLR ascent on the first node turns (flight 830). It helps only with a large error, and in a coast only
// when the wheels alone do not turn the craft. Used by the airless landing and by the ascent once in space.
function vacuum_rcs {
    parameter mission, pointing_error.
    if pointing_error < 3 { rcs off. set mission["rcs_error_since"] to -1. return. }
    if pointing_error < 10 { return. }
    // Nothing turns on rails, so the error grows with the orbit while the turn rate reads zero. Counting that
    // time switched RCS on in the coast and spent 17 units on the turn after the warp (flight 910).
    if kuniverse:timewarp:mode = "RAILS" and kuniverse:timewarp:rate > 1 { set mission["rcs_error_since"] to -1. return. }
    if mission["rcs_error_since"] < 0 { set mission["rcs_error_since"] to time:seconds. }
    local coasting is mission["phase"]:contains("coast") or mission["phase"]:contains("review").
    if not coasting or (time:seconds-mission["rcs_error_since"] > 30 and ship:angularvel:mag*constant:radtodeg < 0.3) {
        if not rcs {
            flight_log_event("vacuum_rcs_on","phase="+mission["phase"]+"|error="+round(pointing_error,1)+
                "|turn_rate="+round(ship:angularvel:mag*constant:radtodeg,2)+"|mono="+round(vessel_monopropellant_amount(),1)).
        }
        rcs on.
    }
}

function envelope_duna_aero_coast {
    if not body_profile_has("powered_landing") { return false. }
    return defined step and defined landing_method and landing_method = "powered" and
        not (defined abort_state and abort_state:haskey("managed") and abort_state["managed"]) and
        (step:startswith("reentry_") or (step = "ATM_LAND" and defined substep and
            (substep = "duna_glide" or substep = "duna_pitch_prep"))).
}

function envelope_refresh {
    local envelope is dap["envelope"].
    local live_step is "".
    if defined step { set live_step to step. }
    // Phase of an active contingency abort, otherwise empty.
    local contingency_phase is "".
    if defined abort_state and abort_state:haskey("active") and abort_state["active"] and
       abort_state["mode"] = "contingency_abort" { set contingency_phase to abort_state["phase"]. }
    // Once powered braking starts, the Duna controller owns attitude and
    // ground clearance, including the bounce after tail contact.
    if live_step = "ATM_LAND" and defined atm_land and
       atm_land:haskey("duna_profile") and atm_land["duna_profile"] and
       atm_land["phase"] <> "glide" and atm_land["phase"] <> "pitch_prep" {
        set envelope["restore_steering"] to envelope["restore_steering"] or envelope["state"] <> "normal".
        set envelope["state"] to "normal".
        set envelope["regime"] to "duna_powered".
        set envelope["min_throttle"] to 0.
        set envelope["rcs_assist"] to false.
        set envelope["pitchdown_timer"] to 0.
        set envelope["authority_timer"] to 0.
        set envelope["upset_timer"] to 0.
        set envelope["stable_timer"] to 0.
        envelope_terrain_reset(envelope,"inhibited","duna_powered_controller").
        return.
    }
    // A rendezvous launch-window wait is a braked ground hold. Near-zero
    // airspeed makes AoA meaningless; it must not trigger an airborne upset
    // recovery and its full-throttle floor while the pilot waits to depart.
    // Restrict this ownership to actual ground contact so an unexpected
    // airborne vessel still receives normal protection.
    if live_step = "rendezvous_window" and
       (ship:status = "PRELAUNCH" or ship:status = "LANDED") {
        if envelope["regime"] <> "rendezvous_hold" {
            flight_log_event("rendezvous_hold_protection",
                "from="+envelope["state"]+"|status="+ship:status+"|throttle_floor=0").
        }
        set envelope["restore_steering"] to envelope["restore_steering"] or
            envelope["state"] = "terrain_pullup" or
            envelope["state"] = "upset_zero_aoa" or envelope["state"] = "upset_pullup".
        set envelope["state"] to "normal".
        set envelope["regime"] to "rendezvous_hold".
        set envelope["max_aoa"] to AVES["Envelope"]["max_aoa_normal"].
        set envelope["max_bank"] to AVES["Envelope"]["max_bank_normal"].
        set envelope["min_throttle"] to 0.
        set envelope["rcs_assist"] to false.
        set envelope["pitchdown_timer"] to 0.
        set envelope["authority_timer"] to 0.
        set envelope["upset_timer"] to 0.
        set envelope["stable_timer"] to 0.
        set envelope["last_aoa"] to calc_aoa().
        set envelope["last_speed"] to ship:airspeed.
        set envelope["last_pitch_error"] to dap["aerostr"]["targetPitch"]-pitch_for().
        rcs off.
        envelope_terrain_reset(envelope,"inhibited","rendezvous_hold",true).
        return.
    }
    // Once the terminal controller commits the aircraft to its flare, it is
    // the sole owner of thrust and steering through touchdown and any brief
    // KSP wheel-contact bounce.  Previously a bounce changed SHIP:STATUS
    // from LANDED back to FLYING after the normal landing-final inhibit had
    // been cleared by the preceding ground frame.  GPWS then saw the runway
    // as terrain and commanded a full-power escape; the low-speed/upset
    // envelope could make the same throttle override independently.
    //
    // Keep the dedicated inhibited reason in flight logs: it is a state
    // transition that proves a landing run, rather than an accidental ground
    // state, owned the protection handoff.
    if live_step = "landing" or (contingency_phase <> "" and
        (contingency_phase = "final" or contingency_phase = "ground_stop" or
         contingency_phase = "ocean_ditch" or contingency_phase = "ocean_approach" or
         contingency_phase = "emergency_final")) {
        // Recovery modes replace STEERING's normal dap_steering lock with a
        // direct AoA lock.  Reclaim that lock before clearing the recovery
        // state; otherwise an aerostr-to-aerostr landing handoff never calls
        // set_aerostr_auto(), and the last GPWS pull-up attitude remains in
        // control even though the flare is producing new pitch commands.
        local landing_restore_steering is envelope["restore_steering"] or
            envelope["state"] = "terrain_pullup" or
            envelope["state"] = "upset_zero_aoa" or
            envelope["state"] = "upset_pullup".
        if landing_restore_steering {
            flight_log_event("landing_steering_handoff","from="+envelope["state"]+
                "|to="+dap["str_mode"]+"|target_pitch="+round(dap["aerostr"]["targetPitch"],2)).
        }
        set envelope["state"] to "normal".
        set envelope["regime"] to "landing".
        if contingency_phase = "ocean_ditch" or contingency_phase = "ocean_approach" {
            // Ditching deliberately decelerates below the normal stall gate.
            // Preserve clearance/AoA control until actual water contact.
            set envelope["max_aoa"] to contingency_config()["ditch_max_aoa"].
            set envelope["max_bank"] to 0.
        } else if contingency_phase = "emergency_final" {
            // This touchdown owns its bounded sink/AoA and speed-based power.
            // A GPWS escape or low-speed dive must not replace it at impact.
            set envelope["max_aoa"] to contingency_config()["emergency_land_max_aoa"].
            set envelope["max_bank"] to 0.
        }
        set envelope["min_throttle"] to 0.
        set envelope["rcs_assist"] to false.
        set envelope["restore_steering"] to landing_restore_steering.
        set envelope["pitchdown_timer"] to 0.
        set envelope["authority_timer"] to 0.
        set envelope["upset_timer"] to 0.
        set envelope["stable_timer"] to 0.
        // Over the water the elevons alone hold only about 14 degrees (flight 940): thrusters help the nose up.
        if contingency_phase = "ocean_ditch" and ship:airspeed < 115 { set envelope["rcs_assist"] to true. rcs on. }
        else { rcs off. }
        envelope_terrain_reset(envelope,"inhibited","landing_controller",true).
        return.
    }
    // Above the atmosphere the contingency insertion executive owns its
    // coast/burn timing. A stale atmospheric throttle floor must not burn
    // through the coast or override its alignment-gated insertion command.
    if contingency_phase <> "" and
       (contingency_phase = "orbit_coast" or contingency_phase = "orbit_insert") and
       ship:altitude >= ship:body:atm:height {
        set envelope["state"] to "normal".
        set envelope["regime"] to "contingency_orbit".
        set envelope["min_throttle"] to 0.
        set envelope["rcs_assist"] to false.
        set envelope["restore_steering"] to false.
        envelope_terrain_reset(envelope,"inhibited","orbital_insertion",true).
        return.
    }
    // PDI owns thrust, RCS and terrain protection throughout the airless
    // descent, including the engine-off pitch onto the wheels. Atmospheric
    // low-speed/upset logic must never restore throttle or take its steering.
    if defined vacuum_landing_active and vacuum_landing_active {
        set envelope["state"] to "normal".
        set envelope["regime"] to "vacuum_landing".
        set envelope["min_throttle"] to 0.
        set envelope["rcs_assist"] to false.
        set envelope["restore_steering"] to false.
        set envelope["pitchdown_timer"] to 0.
        set envelope["authority_timer"] to 0.
        set envelope["upset_timer"] to 0.
        set envelope["stable_timer"] to 0.
        envelope_terrain_reset(envelope,"inhibited","vacuum_landing").
        return.
    }
    // Like PDI, the airless ascent executive owns RCS, throttle, attitude,
    // and its clearance gate.  Atmospheric envelope logic must never turn
    // RCS off or replace the commanded vertical escape while it is active.
    if defined vacuum_ascent_active and vacuum_ascent_active {
        set envelope["state"] to "normal".
        set envelope["regime"] to "vacuum_ascent".
        set envelope["min_throttle"] to 0.
        set envelope["rcs_assist"] to false.
        set envelope["restore_steering"] to false.
        set envelope["pitchdown_timer"] to 0.
        set envelope["authority_timer"] to 0.
        set envelope["upset_timer"] to 0.
        set envelope["stable_timer"] to 0.
        envelope_terrain_reset(envelope,"inhibited","vacuum_ascent").
        return.
    }
    local config_envelope is AVES["Envelope"].
    local dt is max(dap["dt"],0.01).
    local actual_aoa is calc_aoa().
    local aoa_rate is (actual_aoa - envelope["last_aoa"]) / dt.
    local airspeed_now is ship:airspeed.
    local requested_aoa is dap["aoa"]["target_aoa"].
    local requested_pitch is dap["aerostr"]["targetPitch"].

    // Parked or taxiing, the angle of attack is noise. Read as an upset it ordered full throttle after a
    // landing, against the brakes, and the craft crept along the runway (flights 1015, 1018, 1057, 1058).
    if (ship:status = "LANDED" or ship:status = "PRELAUNCH") and ship:groundspeed < 20 {
        local interrupted_state is envelope["state"].
        if interrupted_state <> "normal" {
            flight_log_event("ground_protection_released","from="+interrupted_state+
                "|step="+live_step+"|ground_speed="+round(ship:groundspeed,2)+"|throttle_floor=0").
        }
        set envelope["restore_steering"] to envelope["restore_steering"] or interrupted_state = "terrain_pullup" or
            interrupted_state = "upset_zero_aoa" or interrupted_state = "upset_pullup".
        if envelope["rcs_assist"] { rcs off. }
        set envelope["state"] to "normal".
        set envelope["regime"] to "ground".
        set envelope["min_throttle"] to 0.
        set envelope["rcs_assist"] to false.
        set envelope["pitchdown_timer"] to 0.
        set envelope["authority_timer"] to 0.
        set envelope["upset_timer"] to 0.
        set envelope["stable_timer"] to 0.
        set envelope["last_aoa"] to actual_aoa.
        set envelope["last_speed"] to airspeed_now.
        set envelope["last_pitch_error"] to requested_pitch - pitch_for().
        envelope_terrain_reset(envelope,"inhibited","on_ground").
        return.
    }

    // During launch or rotate phases, disable envelope upset interventions
    // to avoid interfering with ascent/initial rotation maneuvers.
    if live_step = "launch" or live_step = "rotate" {
        envelope_terrain_reset(envelope).
        set envelope["rcs_assist"] to false.
        set envelope["pitchdown_timer"] to 0.
        set envelope["authority_timer"] to 0.
        set envelope["upset_timer"] to 0.
        set envelope["stable_timer"] to 0.
        set envelope["state"] to "normal".
        rcs off.
        return.
    }

    if dap["dap_mode"] = "css" {
        if dap["str_mode"] = "aoa" { set requested_aoa to dap["css"]["last_aoa"]. }
        if dap["str_mode"] = "aerostr" { set requested_pitch to dap["css"]["pitch_out"]. }
    }

    // Atmospheric envelope interventions are unnecessary above the body's
    // atmosphere and must also remain disabled on airless bodies.
    if not ship:body:atm:exists or ship:altitude > ship:body:atm:height {
        // Nothing below runs in space, so RCS that the protection switched on would stay on (flights 896, 906).
        // An abort that does not end in orbit keeps it: a lone NERV pulls to one side harder than the wheels hold.
        if envelope["rcs_assist"] and not (defined abort_state and abort_state["active"] and abort_state["mode"] <> "ato") {
            rcs off.
            flight_log_event("space_rcs_released","mono="+round(vessel_monopropellant_amount(),1)+"|altitude="+round(ship:altitude)).
        }
        envelope_terrain_reset(envelope).
        set envelope["max_aoa"] to config_envelope["max_aoa_normal"].
        set envelope["max_bank"] to config_envelope["max_bank_normal"].
        set envelope["regime"] to "normal".
        set envelope["min_throttle"] to 0.
        set envelope["state"] to "normal".
        set envelope["rcs_assist"] to false.
        set envelope["pitchdown_timer"] to 0.
        set envelope["authority_timer"] to 0.
        set envelope["upset_timer"] to 0.
        set envelope["stable_timer"] to 0.
        set envelope["last_aoa"] to actual_aoa.
        set envelope["last_speed"] to ship:airspeed.
        set envelope["last_pitch_error"] to (requested_pitch - pitch_for()).
        return.
    }

    local speed_regime is "normal".
    if airspeed_now < config_envelope["low_speed"] { set speed_regime to "low_speed". }
    else if airspeed_now >= config_envelope["entry_speed"] { set speed_regime to "entry". }
    else if airspeed_now >= config_envelope["high_speed"] { set speed_regime to "high_speed". }
    set envelope["max_aoa"] to config_envelope["max_aoa_"+speed_regime].
    set envelope["max_bank"] to config_envelope["max_bank_"+speed_regime].
    set envelope["regime"] to speed_regime.

    local throttle_floor is 0.
    if speed_regime = "low_speed" and ship:status = "FLYING" {
        local speed_deceleration is max((envelope["last_speed"] - airspeed_now) / dt,0).
        local speed_deficit is envelope_clamp((config_envelope["low_speed"] - airspeed_now) / max(config_envelope["low_speed"] - config_envelope["minimum_safe_speed"],1),0,1).
        local deceleration_demand is envelope_clamp(speed_deceleration / 10,0,1).
        set throttle_floor to min(1,config_envelope["low_speed_throttle"] + speed_deficit * 0.25 + deceleration_demand * 0.10).
    }
    set envelope["min_throttle"] to throttle_floor.

    envelope_terrain_refresh(envelope,config_envelope["Terrain"],dt).

    // RCS is reserved for the thin-atmosphere portion of flight.  The
    // pitch-down detector is deliberately very sensitive: a rising AoA while
    // the controller is commanding down can become unrecoverable quickly.
    // Airless flight returned above.
    local rcs_available is ship:altitude >= AVES["TEAMAltitude"] and not envelope_duna_aero_coast().
    local protection_state is envelope["state"].
    if protection_state = "terrain_pullup" {
        // GPWS is deliberately not routed through the upset recovery's
        // zero-AoA phase.  Terrain escape needs an immediate controlled pull-up.
        set envelope["max_aoa"] to config_envelope["Terrain"]["pullup_aoa"].
        set envelope["max_bank"] to config_envelope["max_bank_recovery"].
        if envelope["terrain_navigation"]["mode"] = "turn" {
            set envelope["max_bank"] to config_envelope["Terrain"]["Navigation"]["escape_bank"].
        }
        set envelope["min_throttle"] to 1.
        set envelope["rcs_assist"] to rcs_available.
        if envelope["rcs_assist"] {
            rcs on.
        } else {
            rcs off.
        }
        set envelope["last_aoa"] to actual_aoa.
        set envelope["last_speed"] to airspeed_now.
        set envelope["last_pitch_error"] to (requested_pitch - pitch_for()).
        return.
    }

    local aoa_error is actual_aoa - requested_aoa.
    local pitch_error is requested_pitch - pitch_for().
    // Without RCS neither assist can engage, so neither timer may accumulate.
    local pitchdown_seconds is 0.
    local authority_seconds is 0.
    if rcs_available {
        if aoa_rate > 0 and aoa_error > config_envelope["rcs_error_aoa"] {
            set pitchdown_seconds to envelope["pitchdown_timer"] + dt.
        }
        if dap["str_mode"] = "aerostr" and abs(pitch_error) > config_envelope["rcs_error_general"] and
           abs(pitch_error) >= abs(envelope["last_pitch_error"]) {
            set authority_seconds to envelope["authority_timer"] + dt.
        }
    }
    set envelope["pitchdown_timer"] to pitchdown_seconds.
    set envelope["authority_timer"] to authority_seconds.

    local upset_ready is protection_state = "normal" or protection_state = "authority_assist".
    if (actual_aoa > config_envelope["upset_aoa"] and aoa_error > config_envelope["rcs_error_aoa"]) or
       (envelope["max_bank"] < 135 and abs(roll_for()) > 135) {
        set envelope["upset_timer"] to envelope["upset_timer"] + dt.
        if upset_ready and envelope["upset_timer"] >= config_envelope["upset_confirm_time"] {
            set protection_state to "upset_zero_aoa".
            set envelope["state"] to protection_state.
            set envelope["stable_timer"] to 0.
            set envelope["rcs_assist"] to rcs_available.
        }
    } else if upset_ready {
        set envelope["upset_timer"] to 0.
    }

    if protection_state = "upset_zero_aoa" {
        set envelope["min_throttle"] to 1.
        set envelope["rcs_assist"] to rcs_available.
        if actual_aoa <= config_envelope["recovery_safe_aoa"] and aoa_rate <= 0 {
            set envelope["state"] to "upset_pullup".
            if envelope_in_atmospheric_entry() {
                flight_log_event("entry_upset_pullup","target_aoa="+
                    round(envelope_upset_pullup_aoa(envelope,config_envelope,true),2)+
                    "|release_aoa="+round(min(config_envelope["recovery_safe_aoa"],envelope["max_aoa"]),2)).
            }
        }
    } else if protection_state = "upset_pullup" {
        set envelope["min_throttle"] to 1.
        set envelope["rcs_assist"] to rcs_available.
        local entry_recovery is envelope_in_atmospheric_entry().
        if envelope_upset_release(envelope,config_envelope,entry_recovery,actual_aoa,aoa_rate,roll_for(),pitch_for(),dt) {
            flight_log_event("upset_recovered","entry="+entry_recovery+"|aoa="+round(actual_aoa,2)+
                "|aoa_rate="+round(aoa_rate,2)+"|bank="+round(roll_for(),2)+
                "|pitch="+round(pitch_for(),2)+"|stable_time="+round(envelope["stable_timer"],2)).
            set envelope["min_throttle"] to 0.
            set envelope["rcs_assist"] to false.
            set envelope["upset_timer"] to 0.
            set envelope["pitchdown_timer"] to 0.
            set envelope["authority_timer"] to 0.
            set envelope["state"] to "normal".
            set envelope["restore_steering"] to true.
            set envelope["stable_timer"] to 0.
        }
    } else {
        if rcs_available and (pitchdown_seconds >= config_envelope["rcs_pitchdown_confirm_time"] or
           authority_seconds >= config_envelope["rcs_general_confirm_time"]) {
            set envelope["rcs_assist"] to true.
            set envelope["state"] to "authority_assist".
        }

        if envelope["rcs_assist"] {
            if actual_aoa <= requested_aoa + 0.25 and aoa_rate <= 0 {
                set envelope["stable_timer"] to envelope["stable_timer"] + dt.
                if envelope["stable_timer"] >= config_envelope["rcs_release_time"] {
                    set envelope["rcs_assist"] to false.
                    set envelope["state"] to "normal".
                }
            } else {
                set envelope["stable_timer"] to 0.
            }
        }
    }

    if not rcs_available {
        set protection_state to envelope["state"].
        if protection_state <> "upset_zero_aoa" and protection_state <> "upset_pullup" {
            set envelope["rcs_assist"] to false.
            if protection_state = "authority_assist" { set envelope["state"] to "normal". }
        }
    }
    if envelope["rcs_assist"] {
        rcs on.
    } else {
        rcs off.
    }

    set envelope["last_aoa"] to actual_aoa.
    set envelope["last_speed"] to airspeed_now.
    set envelope["last_pitch_error"] to pitch_error.
}

function envelope_apply_aoa_limits {
    // Match envelope_clamp: max(lower,min(value,upper)).
    local command_state is dap["aoa"].
    local maximum_bank is dap["envelope"]["max_bank"].
    set command_state["target_aoa"] to min(command_state["target_aoa"],dap["envelope"]["max_aoa"]).
    set command_state["target_bank"] to max(-maximum_bank,min(command_state["target_bank"],maximum_bank)).
}

function envelope_apply_aerostr_limits {
    // Match envelope_clamp: max(lower,min(value,upper)).
    local command_state is dap["aerostr"].
    local maximum_bank is dap["envelope"]["max_bank"].
    set command_state["targetPitch"] to max(AVES["MinPitch"],min(command_state["targetPitch"],AVES["MaxPitch"])).
    set command_state["targetRoll"] to max(-maximum_bank,min(command_state["targetRoll"],maximum_bank)).
}

function envelope_run_recovery {
    if dap["envelope"]["state"] = "terrain_pullup" {
        local terrain_config is AVES["Envelope"]["Terrain"].
        // A terrain escape must command a real climb even when the velocity
        // vector is already pointed down.  The CSS or aerostr commands above
        // this function are intentionally ignored by this final steering lock.
        local terrain_base_pitch is max(pitch_for_prograde(),terrain_config["pullup_min_base_pitch"]).
        local escape_bank is 0.
        local scan is dap["envelope"]["terrain_navigation"].
        local navigation_config is terrain_config["Navigation"].
        if scan["mode"] = "turn" and scan["escape_valid"] and
           time:seconds-scan["completed_ut"] <= navigation_config["maximum_age"] {
            set escape_bank to max(-navigation_config["escape_bank"],min(navigation_config["escape_bank"],
                -terrain_heading_delta(scan["escape_course"],compass_for_prograde())*navigation_config["escape_heading_gain"])).
        }
        aoa_bank_management(terrain_config["pullup_aoa"],escape_bank,terrain_base_pitch).
    } else if dap["envelope"]["state"] = "upset_zero_aoa" {
        aoa_bank_management(0,0).
    } else {
        aoa_bank_management(envelope_upset_pullup_aoa(dap["envelope"],AVES["Envelope"],
            envelope_in_atmospheric_entry()),0).
        if defined step and step = "ascent_alignment" {
            // Upset recovery must restore forward flight, not another
            // vertical climb. Terrain escape above retains full authority.
            set dap["aoa"]["aoa_pitch"] to min(AVES["Ascent"]["alignment_max_pitch"],dap["aoa"]["aoa_pitch"]).
        }
    }
    lock steering to heading(dap["aoa"]["aoa_yaw"],dap["aoa"]["aoa_pitch"],dap["aoa"]["aoa_roll"]).
}

if not (dap:haskey("update")) {
    dap:add("update", {
    if not dap["setup_done"]{
        dap:setup().
    }
    local update_ut is time:seconds.
    set dap["dt"] to update_ut - dap["l_t"].
    set dap["l_t"] to update_ut.
    if defined abort_state and abort_state:haskey("managed") and abort_state["managed"] {
        recovery_apply_limits().
    }
    envelope_refresh().
    if envelope_duna_aero_coast() {
        rcs off.
        if dap["envelope"]["state"] <> "terrain_pullup" { set dap["envelope"]["min_throttle"] to 0. }
    }
    if defined abort_state and abort_state["active"] and abort_state["mode"] = "contingency_abort" and
       (abort_state["phase"] = "orbit_coast" or abort_state["phase"] = "orbit_insert") {
        // Retain atmospheric steering protection, while the executive owns
        // coast timing and permits thrust only after actual alignment.
        set dap["envelope"]["min_throttle"] to 0.
    }
    local mode_set is dap["dap_mode_set"].
    if mode_set["dapmode"] <> dap["dap_mode"] or mode_set["str_mode"] <> dap["str_mode"] {
        if dap["dap_mode"] = "auto" and dap["str_mode"] = "aerostr"{
            dap:set_aerostr_auto().
        }else if dap["dap_mode"] = "auto" and dap["str_mode"] = "aoa"{
            dap:set_aoa_auto().
        }else if dap["dap_mode"] = "auto" and dap["str_mode"] = "vector"{
            dap:set_vector_auto().
        }else if dap["dap_mode"] = "css"{
            dap:set_css().
        }else if dap["dap_mode"] = "off"{ 
            dap:set_off().
        }
    }
    if dap["dap_mode"] = "auto"{
        if SAS{
            sas off.
        }
        if dap["str_mode"] = "aerostr"{
            aerostr().
            local aero_state is dap["aerostr"].
            set aero_state["targetDirection"] to aero_state["turn_heading"].
            set aero_state["targetPitch"] to aero_state["turn_pitch"]+aero_state["distance_pitch"].
            set aero_state["targetRoll"] to aero_state["turn_roll"].
            envelope_apply_aerostr_limits().
        }
        if dap["str_mode"] = "aoa"{
            envelope_apply_aoa_limits().
            local aoa_state is dap["aoa"].
            local maximum_bank is dap["envelope"]["max_bank"].
            local rate_band is "low".
            if ship:altitude > AVES["TEAMAltitude"] { set rate_band to "high". }
            local pitch_rate is AVES["Pitch_rate"][rate_band].
            local highest_aoa is dap["envelope"]["max_aoa"].
            if aoa_state["base_pitch_override"] {
                local team_limits is AVES["Envelope"]["TeamAttitude"].
                set highest_aoa to highest_aoa-dap_team_fast_share(ship:airspeed,team_limits)*max(0,highest_aoa-team_limits["fast_incidence"]).
            }
            local smooth_aoa is min(highest_aoa,
                changeRate(aoa_state["smooth_target_aoa"],aoa_state["target_aoa"],dap["dt"],pitch_rate)).
            local smooth_bank is max(-maximum_bank,min(maximum_bank,
                changeRate(aoa_state["smooth_target_bank"],aoa_state["target_bank"],dap["dt"],AVES["Rotation_rate"][rate_band]))).
            set aoa_state["smooth_target_aoa"] to smooth_aoa.
            set aoa_state["smooth_target_bank"] to smooth_bank.
            local requested_baseline is aoa_state["base_pitch"].
            if requested_baseline = 0 and not aoa_state["base_pitch_override"] {
                set requested_baseline to pitch_for_prograde().
            }
            set aoa_state["requested_base_pitch"] to requested_baseline.
            local smooth_baseline is dap_smooth_baseline(aoa_state["smooth_base_pitch"],requested_baseline,dap["dt"],pitch_rate).
            // Only TEAM sets the override; the default baseline is prograde and
            // adds nothing to the AoA. Keeping the limited value stops windup.
            if aoa_state["base_pitch_override"] {
                set smooth_baseline to dap_limit_team_baseline(smooth_baseline,smooth_aoa,smooth_bank,
                    pitch_for_prograde(),ship:airspeed,AVES["Envelope"]["TeamAttitude"],aoa_state).
                dap_log_team_limit(aoa_state,update_ut).
            } else {
                set aoa_state["limit_reason"] to "none".
            }
            set aoa_state["smooth_base_pitch"] to smooth_baseline.
            aoa_bank_management(smooth_aoa,smooth_bank,smooth_baseline).
            set aoa_state["base_pitch"] to 0.
            set aoa_state["base_pitch_override"] to false.
            if defined ascent_alignment_debug and step = "ascent_alignment" {
                set dap["aoa"]["aoa_pitch"] to terrain_alignment_pitch(dap["aoa"]["aoa_pitch"],ascent_alignment_debug,AVES["Ascent"]).
            }
        }
        if dap["str_mode"] = "vector"{
            lock steering to dap["vector"]["targetVector"].
        }
    }
    if dap["dap_mode"] = "css"{
        if SAS{
            sas off.
        }
        local css_in is lex().
        css_in:add("pitch", SHIP:CONTROL:PILOTPITCH).
        css_in:add("yaw", SHIP:CONTROL:PILOTYAW).
        css_in:add("roll", SHIP:CONTROL:PILOTROLL).

        if dap["str_mode"] = "aoa"{
            if css_in["roll"] = 0{
                set css_in["roll"] to css_in["yaw"].
            }

            local aoa is dap["css"]["last_aoa"].
            local bank is dap["css"]["last_roll"].
            if css_in["pitch"] > 0.5{
                if ship:altitude > aves["teamALTITUDE"] {
                    set aoa to changeRate(dap["css"]["last_aoa"], dap["css"]["last_aoa"]+AVES["Pitch_rate"]["high"],dap["dt"], AVES["Pitch_rate"]["high"]).
                } else {
                    set aoa to changeRate(dap["css"]["last_aoa"], dap["css"]["last_aoa"]+AVES["Pitch_rate"]["low"],dap["dt"], AVES["Pitch_rate"]["low"]).
                }
            }else if css_in["pitch"] < -0.5{
                if ship:altitude > aves["teamALTITUDE"] {
                    set aoa to changeRate(dap["css"]["last_aoa"], dap["css"]["last_aoa"]-AVES["Pitch_rate"]["high"],dap["dt"], AVES["Pitch_rate"]["high"]).
                } else {
                    set aoa to changeRate(dap["css"]["last_aoa"], dap["css"]["last_aoa"]-AVES["Pitch_rate"]["low"],dap["dt"], AVES["Pitch_rate"]["low"]).
                }
            }else{
                set aoa to dap["css"]["last_aoa"].
            }
            if css_in["roll"] > 0.5{
                if ship:altitude > aves["teamALTITUDE"] {
                    set bank to changeRate(dap["css"]["last_roll"], dap["css"]["last_roll"]-AVES["Rotation_rate"]["high"],dap["dt"], AVES["Rotation_rate"]["high"]).
                } else {
                    set bank to changeRate(dap["css"]["last_roll"], dap["css"]["last_roll"]-AVES["Rotation_rate"]["low"],dap["dt"], AVES["Rotation_rate"]["low"]).
                }
            }else if css_in["roll"] < -0.5{
                if ship:altitude > aves["teamALTITUDE"] {
                    set bank to changeRate(dap["css"]["last_roll"], dap["css"]["last_roll"]+AVES["Rotation_rate"]["high"],dap["dt"], AVES["Rotation_rate"]["high"]).
                } else {
                    set bank to changeRate(dap["css"]["last_roll"], dap["css"]["last_roll"]+AVES["Rotation_rate"]["low"],dap["dt"], AVES["Rotation_rate"]["low"]).
                }
            }else{
                set bank to dap["css"]["last_roll"].
            }
            set aoa to min(aoa,dap["envelope"]["max_aoa"]).
            set bank to envelope_clamp(bank,-dap["envelope"]["max_bank"],dap["envelope"]["max_bank"]).
            set dap["css"]["last_roll"] to bank.
            set dap["css"]["last_aoa"] to aoa.
            aoa_bank_management(aoa,bank,0,true).

            
        }
        if dap["str_mode"] = "aerostr"{
            set css_in["pitch"] to css_in["pitch"] * dap["css"]["pitch_aerostr_spd"].
            set css_in["yaw"] to css_in["yaw"] * dap["css"]["yaw_aerostr_spd"].
            set css_in["roll"] to css_in["roll"] * dap["css"]["roll_aerostr_spd"].

            SET dap["css"]["pitch_out"] TO css_in["pitch"] * 5 + pitch_for().
            SET dap["css"]["YAW_out"] TO css_in["yaw"] * 5 + compass_for().
            SET dap["css"]["roll_out"] TO css_in["roll"] * 5 + roll_for().
            SET dap["css"]["pitch_out"] TO envelope_clamp(dap["css"]["pitch_out"],AVES["MinPitch"],AVES["MaxPitch"]).
            SET dap["css"]["roll_out"] TO envelope_clamp(dap["css"]["roll_out"],-dap["envelope"]["max_bank"],dap["envelope"]["max_bank"]).


        }
    }
    local protection_state is dap["envelope"]["state"].
    if protection_state = "terrain_pullup" or
       (dap["str_mode"] <> "vector" and (protection_state = "upset_zero_aoa" or protection_state = "upset_pullup")) {
        envelope_run_recovery().
        dap_protection_handoff(true).
    } else {
        dap_protection_handoff(false).
        if dap["envelope"]["restore_steering"] {
            if dap["dap_mode"] = "off" {
                // set_off() released STEERING to the pilot/SAS. A protection
                // takeover must not leave the stale dap_steering lock behind.
                unlock steering.
                sas on.
                flight_log_event("protection_steering_released","mode=off|sas=on").
            } else {
                lock steering to dap_steering.
            }
            set dap["envelope"]["restore_steering"] to false.
        }
    }
}).
}
if not (dap:haskey("set_aoa_auto")) {
    dap:add("set_aoa_auto", {
    if not dap["setup_done"]{
        dap:setup().
    }
    lock dap_steering to heading(dap["aoa"]["aoa_yaw"], dap["aoa"]["aoa_pitch"], dap["aoa"]["aoa_roll"]).
    set dap["aoa"]["smooth_base_pitch"] to pitch_for_prograde().
    lock steering to dap_steering.
    lock throttle to recovery_throttle(dapthrottle,dap["envelope"]["min_throttle"]).
    set dap["dap_mode"] to "auto".
    set dap["str_mode"] to "aoa".
    set dap["dap_mode_set"]["dapmode"] to "auto".
    set dap["dap_mode_set"]["str_mode"] to "aoa".


}).
}
if not (dap:haskey("set_aerostr_auto")) {
    dap:add("set_aerostr_auto", {
    if not dap["setup_done"]{
        dap:setup().
    }
    lock dap_steering to heading(dap["aerostr"]["targetDirection"], dap["aerostr"]["targetPitch"], dap["aerostr"]["targetRoll"]).
    lock steering to dap_steering.
    lock throttle to recovery_throttle(dapthrottle,dap["envelope"]["min_throttle"]).
    set dap["dap_mode"] to "auto".
    set dap["str_mode"] to "aerostr".
    set dap["dap_mode_set"]["dapmode"] to "auto".
    set dap["dap_mode_set"]["str_mode"] to "aerostr".

}).
}
if not (dap:haskey("set_vector_auto")) {
    dap:add("set_vector_auto", {
    if not dap["setup_done"]{
        dap:setup().
    }
    lock dap_steering to dap["vector"]["targetVector"].
    lock steering to dap_steering.
    lock throttle to recovery_throttle(dapthrottle,dap["envelope"]["min_throttle"]).
    set dap["dap_mode"] to "auto".
    set dap["str_mode"] to "vector".
    set dap["dap_mode_set"]["dapmode"] to "auto".
    set dap["dap_mode_set"]["str_mode"] to "vector".

}).
}
if not (dap:haskey("set_off")) {
    dap:add("set_off", {
    if not dap["setup_done"]{
        dap:setup().
    }
    set dap["dap_mode"] to "off".
    set dap["dap_mode_set"]["dapmode"] to "off".
    set dap["dap_mode_set"]["str_mode"] to dap["str_mode"].
    lock throttle to recovery_throttle(SHIP:CONTROL:PILOTMAINTHROTTLE,0).
    set dapthrottle to 0.
    unlock steering.
    sas on.

}).
}

if not(dap:haskey("set_css")) {
    dap:add("set_css", {
    if not dap["setup_done"]{
        dap:setup().
    }
    set dap["dap_mode"] to "css".
    set dap["css"]["yaw_out"] to compass_for().
    set dap["css"]["pitch_out"] to pitch_for().
    set dap["css"]["roll_out"] to roll_for().
    set dap["css"]["last_roll"] to -roll_for().
    set dap["css"]["last_aoa"] to calc_aoa().
    lock dap_steering to heading(dap["css"]["yaw_out"], dap["css"]["pitch_out"], dap["css"]["roll_out"]).
    // set_off() deliberately unlocks steering.  Every managed-mode setter
    // must reattach it so CSS/auto handoffs always regain control.
    lock steering to dap_steering.
    lock throttle to recovery_throttle(SHIP:CONTROL:PILOTMAINTHROTTLE,dap["envelope"]["min_throttle"]).
    set dap["dap_mode_set"]["dapmode"] to "css".
    set dap["dap_mode_set"]["str_mode"] to dap["str_mode"].
}).
}




function engine_blocked_by_abort {
    parameter engine_type, engine_part, check_reserves is true.
    local identity is "part_"+engine_part:uid.
    if defined recovery_engines and recovery_engines:haskey(identity) {
        local entry is recovery_engines[identity].
        if entry["failed"] or entry["isolated"] { return true. }
    }
    if check_reserves and defined abort_state and abort_state:haskey("managed") and abort_state["managed"] {
        if ship:liquidfuel <= abort_state["lf_reserve"] { return true. }
        if engine_type = "rapier" and engine_part:mode = "ClosedCycle" and
           ship:oxidizer <= abort_state["ox_reserve"] { return true. }
    }
    if not(defined abort_state) { return false. }
    if not abort_state:haskey("engines") { return false. }
    if not abort_state["engines"]:haskey(engine_type) { return false. }
    local family is abort_state["engines"][engine_type].
    return family:haskey("failed_ids") and family["failed_ids"]:haskey(identity).
}

function rapierson{
    for rapiers_ in ship:partstitledpattern("R.A.P.I.E.R"){
        if not engine_blocked_by_abort("rapier",rapiers_) {
            recovery_set_command(rapiers_,true).
            if not rapiers_:ignition { rapiers_:ACTIVATE. }
        }
    }
    set rapiers to true.

}
function rapiersoff{
    for rapiers_ in ship:partstitledpattern("R.A.P.I.E.R"){
        recovery_set_command(rapiers_,false).
        if rapiers_:ignition{
            rapiers_:SHUTDOWN.
        }
    }
     set rapiers to false.
}
function togglerapiermode{
    PARAMETER TGT_MODE IS "TOGGEL".
    // Only the script chooses the mode. An engine that the craft file leaves on
    // automatic goes to rocket mode by itself when its intake air runs short for
    // a moment and back again when it flames out there: on the runway of flight
    // 875 all four did so ten times a second until the spool wait timed out.
    local automatic_engines is 0.
    for rapiers_ in ship:partstitledpattern("R.A.P.I.E.R"){
        if rapiers_:autoswitch {
            set rapiers_:autoswitch to false.
            set automatic_engines to automatic_engines+1.
        }
    }
    if automatic_engines > 0 { flight_log_event("rapier_autoswitch_off","engines="+automatic_engines). }
    if TGT_MODE = "TOGGEL"{
        for rapiers_ in ship:partstitledpattern("R.A.P.I.E.R"){
            if not engine_blocked_by_abort("rapier",rapiers_,false) {
                rapiers_:TOGGLEMODE().
                SET rapier_mode to RAPIERS_:MODE.
            }
        }

    }ELSE IF TGT_MODE = "AIR"{
        
        for rapiers_ in ship:partstitledpattern("R.A.P.I.E.R"){
            IF NOT engine_blocked_by_abort("rapier",rapiers_,false) {
                IF NOT (rapiers_:MODE = "AirBreathing") { rapiers_:TOGGLEMODE(). }
                SET rapier_mode to "AirBreathing".
            }
        }
    }ELSE IF TGT_MODE = "CLOSED"{
        for rapiers_ in ship:partstitledpattern("R.A.P.I.E.R"){
            IF NOT engine_blocked_by_abort("rapier",rapiers_,false) {
                IF NOT (rapiers_:MODE = "ClosedCycle") { rapiers_:TOGGLEMODE(). }
                SET rapier_mode to "ClosedCycle".
            }
        }
    }
}   
function nervson{
    recovery_apply_limits().
    for nervs_ in  ship:partstitledpattern("LV-N"){
        if not engine_blocked_by_abort("nerv",nervs_) and nervs_:thrustlimit > 0 {
            recovery_set_command(nervs_,true).
            if not nervs_:ignition { nervs_:ACTIVATE. }
        }
    }
    set nervs to true.
}
function nervsoff{
    for nervs_ in  ship:partstitledpattern("LV-N"){
        recovery_set_command(nervs_,false).
        if nervs_:ignition{
            nervs_:SHUTDOWN.
        }
    }
    set nervs to false.
}
