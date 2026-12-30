RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/node_executor.ks").
// Live vacuum ascent support routines. The main flight loop lives in the program entry script.

// Supporting routines for the vacuum ascent entry script. Landing ends with
// the Poseidon on its gear; ascent first uses RCS to stand it onto its tail,
// applies a bounded RAPIER liftoff kick, then continues on NERVs alone.

function vacuum_ascent_target_input {
    parameter ascent_config.
    local result is lex("valid",false,"altitude",0,"inclination",0,"heading",0,"node",-1,"use_target",false).
    local dialog is pos_gui_new(520).
    pos_gui_title(dialog,"Vacuum ascent target orbit").
    local altitude_row is pos_gui_row(dialog,"Circular orbit altitude (m)",310).
    local altitude_field is altitude_row["row"]:addtextfield(ascent_config["default_orbit_altitude"]:tostring).
    local inclination_row is pos_gui_row(dialog,"Inclination (degrees, 0..180)",310).
    local inclination_field is inclination_row["row"]:addtextfield(ascent_config["default_inclination"]:tostring).
    // The orbital plane is flown in a closed loop, so it can be any plane: an inclination, an
    // inclination with a node (the launch waits for the site to pass under it) or the plane of
    // the current target.
    local node_row is pos_gui_row(dialog,"Ascending node (deg, blank = launch now)",310).
    local node_field is node_row["row"]:addtextfield("").
    local target_box is pos_gui_checkbox(dialog,"Match the plane of the current target",false).
    set target_box:style:width to 340.
    if not hastarget { set target_box:enabled to false. }
    pos_gui_note(dialog,"A node or a target plane makes the craft wait on the ground for the launch window.").
    local message is pos_gui_message(dialog).
    local done is false.
    local buttons is pos_gui_buttons(dialog,"Launch","Cancel").
    local launch is buttons["primary"].
    set launch:onclick to {
        // Every click starts from nothing. A node typed before a rejected
        // click must not turn a later "launch now" into a timed launch.
        local entry is lex("valid",false,"altitude",0,"inclination",0,"heading",0,"node",-1,"use_target",false).
        local requested_orbit_altitude is altitude_field:text:tonumber(-1).
        local requested_inclination is inclination_field:text:tonumber(-1).
        local maximum_orbit_altitude is ship:body:soiradius-ship:body:radius.
        local computed_launch_heading is vacuum_ascent_launch_heading(requested_inclination,ship:geoposition:lat).
        if requested_orbit_altitude >= ascent_config["minimum_orbit_altitude"] and requested_orbit_altitude < maximum_orbit_altitude and
           requested_inclination >= 0 and requested_inclination <= 180 and computed_launch_heading >= 0 {
            set entry["altitude"] to requested_orbit_altitude.
            set entry["inclination"] to requested_inclination.
            set entry["heading"] to computed_launch_heading.
            local node_text is node_field:text:trim.
            if node_text <> "" {
                local node_value is node_text:tonumber(-1).
                if node_value < 0 or node_value >= 360 {
                    set message:text to "The ascending node is 0 to 360 degrees, or blank.".
                    return.
                }
                set entry["node"] to node_value.
            }
            if target_box:pressed {
                if vacuum_plane_from_target():mag < 0.5 {
                    set message:text to "The target must orbit "+ship:body:name+".".
                    return.
                }
                set entry["use_target"] to true.
            }
            set entry["valid"] to true.
            set result to entry.
            flight_log_event("vacuum_ascent_target_input","altitude="+round(entry["altitude"])+"|inclination="+round(entry["inclination"],3)+
                "|heading="+round(entry["heading"],2)+"|node="+round(entry["node"],3)+"|use_target="+entry["use_target"]+
                "|timed="+(entry["node"] >= 0 or entry["use_target"])).
            set done to true.
        }else if computed_launch_heading < 0 {
            set message:text to "Enter an inclination from 0 to 180 degrees.".
        }else{ set message:text to "Enter an orbit above the minimum altitude ("+ascent_config["minimum_orbit_altitude"]+" m) and inside this body's SOI.". }
    }.
    set buttons["secondary"]:onclick to { set done to true. }.
    dialog:show().
    wait until done.
    dialog:dispose().
    return result.
}

// A thin-atmosphere body (profile rocket_ascent) copies the vacuum settings
// and applies AVES["ThinAtmosphereAscent"]. Orbit altitudes there are set
// above the atmosphere.
function vacuum_ascent_config_for_body {
    local base_config is AVES["VacuumAscent"].
    local result is lex("thin",false,"config",base_config,"thin_config",lex()).
    if not ship:body:atm:exists { return result. }
    local thin_config is AVES["ThinAtmosphereAscent"].
    local merged is base_config:copy.
    local atmosphere_top is ship:body:atm:height.
    set merged["default_orbit_altitude"] to atmosphere_top+thin_config["default_orbit_above_atm"].
    set merged["minimum_orbit_altitude"] to atmosphere_top+thin_config["minimum_orbit_above_atm"].
    for key in list("minimum_nerv_twr","vertical_timeout","prograde_blend_speed","maximum_ascent_duration",
        "initial_pitch","plane_gain_time","plane_max_yaw","plane_yaw_gain","plane_window_lead") {
        set merged[key] to thin_config[key].
    }
    set result["thin"] to true.
    set result["config"] to merged.
    set result["thin_config"] to thin_config.
    return result.
}

function vacuum_ascent_oxidizer_units {
    for resource_entry in ship:resources {
        if resource_entry:name = "Oxidizer" { return resource_entry:amount. }
    }
    return 0.
}

// Turn the sustained RAPIERs off at the first release condition. Logged once.
function vacuum_ascent_rapier_sustain_update {
    parameter mission.
    if not mission["rapier_sustain"] { return. }
    local nerv_twr is vacuum_ascent_nerv_thrust()/max(0.001,ship:mass*ship:body:mu/(ship:body:radius+ship:altitude)^2).
    local oxidizer_left is vacuum_ascent_oxidizer_units().
    local release_reason is vacuum_ascent_rapier_release_reason(oxidizer_left,nerv_twr,ship:apoapsis,
        mission["target_altitude"],mission["thin_config"]).
    if release_reason = "" { return. }
    rapiersoff().
    set mission["rapier_sustain"] to false.
    flight_log_event("vacuum_ascent_rapier_release","reason="+release_reason+"|oxidizer="+round(oxidizer_left,1)+
        "|nerv_twr="+round(nerv_twr,3)+"|altitude="+round(ship:altitude,1)+"|apoapsis="+round(ship:apoapsis,1)+
        "|vertical_speed="+round(ship:verticalspeed,2)+"|airspeed="+round(ship:airspeed,1)+"|mass="+round(ship:mass,3)).
}

// Thin atmosphere: once airborne and commanding thrust, no available thrust
// means the propellant or the engines are gone. Stop instead of looping
// to the timeout, and record where it happened.
function vacuum_ascent_thrust_lost {
    parameter mission.
    local powered_phases is list("vacuum_ascent_gear_retract","vacuum_ascent_nerv_climb","vacuum_ascent_pitch_and_accelerate").
    local insertion_burn is mission["phase"] = "vacuum_ascent_atmosphere_insertion" and mission["insertion_burning"].
    if not(powered_phases:contains(mission["phase"]) or insertion_burn) { return false. }
    if ship:availablethrust > 0.5 { return false. }
    flight_log_event("vacuum_ascent_thrust_lost","phase="+mission["phase"]+"|liquid_fuel="+round(ship:liquidfuel,1)+
        "|oxidizer="+round(vacuum_ascent_oxidizer_units(),1)+"|altitude="+round(ship:altitude,1)+
        "|apoapsis="+round(ship:apoapsis,1)+"|periapsis="+round(ship:periapsis,1)+"|vertical_speed="+round(ship:verticalspeed,2)).
    local stop_reason is "thrust_lost_below_orbit".
    if ship:periapsis > ship:body:atm:height { set stop_reason to "thrust_lost_in_orbit". }
    vacuum_ascent_stop(mission,false,stop_reason).
    return true.
}

// Airless moon: a NERV quits after the lift-off. The landing executive takes over (pdi_take_over): on to an
// orbit on what is left, or down again. True when it did; the ascent is then over.
function vacuum_ascent_airless_loss {
    parameter mission.
    if not list("vacuum_ascent_gear_retract","vacuum_ascent_nerv_climb","vacuum_ascent_pitch_and_accelerate"):contains(mission["phase"]) { return false. }
    local nerv_thrust is vacuum_ascent_engine_state()["nerv_thrust"].
    set mission["nerv_reference"] to max(mission["nerv_reference"],nerv_thrust).
    if not vacuum_ascent_thrust_dropped(nerv_thrust,mission["nerv_reference"],AVES["ThinAtmosphereAscent"]["engine_loss_fraction"]) {
        set mission["loss_since"] to -1.
        return false.
    }
    if mission["loss_since"] < 0 { set mission["loss_since"] to time:seconds. }
    if time:seconds-mission["loss_since"] < 0.5 { return false. }
    set dapthrottle to 0.
    rapiersoff().
    flight_log_event("vacuum_ascent_engine_out","kind=nerv|phase="+mission["phase"]+"|nerv_thrust="+round(nerv_thrust,1)+
        "|nerv_reference="+round(mission["nerv_reference"],1)+"|altitude="+round(ship:altitude,1)+
        "|radar_altitude="+round(alt:radar,1)+"|vertical_speed="+round(ship:verticalspeed,2)+
        "|apoapsis="+round(ship:apoapsis,1)+"|action=landing_executive").
    mission["gui"]:hide().
    set vacuum_ascent_active to false.
    pdi_take_over(mission["nerv_reference"]).
    return true.
}

function vacuum_ascent_resource_units {
    parameter resource_name.
    for resource_entry in ship:resources {
        if resource_entry:name = resource_name { return resource_entry:amount. }
    }
    return 0.
}

// Lit engines only (ignition on, no flameout): vacuum thrust with the
// limiter applied, and full-throttle mass flow in t/s.
function vacuum_ascent_engine_state {
    local result is lex("nerv_thrust",0,"nerv_flow",0,"nerv_count",0,"rapier_thrust",0,"rapier_flow",0,"rapier_count",0).
    for engine_part in ship:partstitledpattern("LV-N") {
        if engine_part:ignition and not engine_part:flameout {
            set result["nerv_thrust"] to result["nerv_thrust"]+engine_part:availablethrustat(0).
            set result["nerv_flow"] to result["nerv_flow"]+engine_part:maxmassflow*engine_part:thrustlimit/100.
            set result["nerv_count"] to result["nerv_count"]+1.
        }
    }
    for engine_part in ship:partstitledpattern("R.A.P.I.E.R") {
        if engine_part:ignition and not engine_part:flameout and engine_part:mode = "ClosedCycle" {
            set result["rapier_thrust"] to result["rapier_thrust"]+engine_part:availablethrustat(0).
            set result["rapier_flow"] to result["rapier_flow"]+engine_part:maxmassflow*engine_part:thrustlimit/100.
            set result["rapier_count"] to result["rapier_count"]+1.
        }
    }
    return result.
}

// Burn segments for the reach check: the sustained closed-cycle RAPIERs with
// the NERVs until the oxidizer is gone, then the NERVs until the liquid fuel
// is gone. Thrust and flow are scaled by the throttle the attitude guard
// delivered on average since the last check (its current cap before that).
function vacuum_ascent_burn_segments {
    parameter mission, engines.
    local thin_config is mission["thin_config"].
    local throttle_cap is mission["throttle_cap"].
    if mission["cap_seconds"] >= 5 { set throttle_cap to mission["cap_integral"]/mission["cap_seconds"]. }
    set throttle_cap to max(0.01,throttle_cap).
    set mission["reach_throttle"] to throttle_cap.
    local fuel_mass is vacuum_ascent_resource_units("LiquidFuel")*0.005.
    local oxidizer_mass is vacuum_ascent_resource_units("Oxidizer")*0.005.
    local burn_segments is list().
    if mission["rapier_sustain"] and engines["rapier_flow"] > 0 and oxidizer_mass > 0 {
        local fuel_flow is engines["rapier_flow"]*(1-thin_config["rapier_oxidizer_share"])+engines["nerv_flow"].
        local rapier_seconds is oxidizer_mass/(engines["rapier_flow"]*thin_config["rapier_oxidizer_share"]).
        if fuel_flow > 0 { set rapier_seconds to min(rapier_seconds,fuel_mass/fuel_flow). }
        burn_segments:add(lex("thrust",(engines["nerv_thrust"]+engines["rapier_thrust"])*throttle_cap,
            "flow",(engines["nerv_flow"]+engines["rapier_flow"])*throttle_cap,"duration",rapier_seconds/throttle_cap)).
        set fuel_mass to max(0,fuel_mass-fuel_flow*rapier_seconds).
    }
    if engines["nerv_flow"] > 0 and fuel_mass > 0 {
        burn_segments:add(lex("thrust",engines["nerv_thrust"]*throttle_cap,"flow",engines["nerv_flow"]*throttle_cap,
            "duration",fuel_mass/(engines["nerv_flow"]*throttle_cap))).
    }
    return burn_segments.
}

// Run the reach check for the current target and, when that fails, for the
// lowest safe orbit. Returns the decision and both predictions.
function vacuum_ascent_reach_evaluate {
    parameter mission, engines.
    local clock_start is time:seconds.
    local thin_config is mission["thin_config"].
    local minimum_orbit is mission["config"]["minimum_orbit_altitude"].
    local surface_up is ship:up:vector.
    local orbital_velocity is ship:velocity:orbit.
    local start_state is lex("radius",ship:body:radius+ship:altitude,"radial_speed",vdot(orbital_velocity,surface_up),
        "horizontal_speed",vxcl(surface_up,orbital_velocity):mag,"mass",ship:mass,"burning",mission["insertion_burning"]).
    local body_data is lex("mu",ship:body:mu,"radius",ship:body:radius,
        "surface_radius",ship:body:radius+mission["site_altitude"]).
    local burn_segments is vacuum_ascent_burn_segments(mission,engines).
    local target_goal is lex("target_altitude",mission["target_altitude"],"minimum_orbit_altitude",minimum_orbit,
        "success_periapsis",mission["target_altitude"]-thin_config["insertion_periapsis_tolerance"]).
    local target_check is vacuum_ascent_reach_predict(start_state,body_data,burn_segments,target_goal,thin_config).
    local lower_target is minimum_orbit+thin_config["insertion_periapsis_tolerance"].
    local lower_check is target_check.
    if not target_check["reachable"] and lower_target < mission["target_altitude"] {
        set lower_check to vacuum_ascent_reach_predict(start_state,body_data,burn_segments,
            lex("target_altitude",lower_target,"minimum_orbit_altitude",minimum_orbit,"success_periapsis",minimum_orbit),thin_config).
    }
    return lex("decision",vacuum_ascent_engine_out_decision(target_check,lower_check),"target",target_check,"lower",lower_check,
        "lower_target",lower_target,"segments",burn_segments,"engines",engines,"compute_s",time:seconds-clock_start).
}

// After a NERV loss the rest of the ascent flies the insertion law the reach
// check predicted: burn on/off by the apoapsis, altitude hold toward the
// target, pitch up to engine_out_max_pitch.
function vacuum_ascent_enter_engine_out_insertion {
    parameter mission.
    local limits is mission["thin_config"]:copy.
    set limits["insertion_max_pitch"] to mission["thin_config"]["engine_out_max_pitch"].
    set mission["insertion_limits"] to limits.
    set mission["engine_out_law"] to true.
    if mission["phase"] <> "vacuum_ascent_atmosphere_insertion" {
        set mission["insertion_burning"] to false.
        vacuum_ascent_phase(mission,"vacuum_ascent_atmosphere_insertion","engine out: reduced-thrust insertion law").
    }
}

// Engine-out watch for the thin-atmosphere ascent, every loop tick. Detects a
// lost NERV or sustained RAPIER, runs the reach check at once and then every
// reach_check_interval. A NERV loss acts on the decision; a RAPIER-only loss
// keeps the nominal law (both NERVs remain) and only records the checks.
// Returns true when it ended the ascent.
function vacuum_ascent_engine_out_update {
    parameter mission.
    local watched is list("vacuum_ascent_rapier_kick","vacuum_ascent_gear_retract","vacuum_ascent_nerv_climb",
        "vacuum_ascent_pitch_and_accelerate","vacuum_ascent_atmosphere_insertion").
    if not watched:contains(mission["phase"]) { return false. }
    local thin_config is mission["thin_config"].
    local engines is vacuum_ascent_engine_state().
    local lost_kind is "".
    if not mission["nerv_lost"] {
        set mission["nerv_reference"] to max(mission["nerv_reference"],engines["nerv_thrust"]).
        if vacuum_ascent_thrust_dropped(engines["nerv_thrust"],mission["nerv_reference"],thin_config["engine_loss_fraction"]) {
            set mission["nerv_lost"] to true.
            set lost_kind to "nerv".
        }
    }
    if not mission["rapier_lost"] and (mission["rapier_sustain"] or mission["phase"] = "vacuum_ascent_rapier_kick") and
       vacuum_ascent_resource_units("Oxidizer") > 5 {
        set mission["rapier_reference"] to max(mission["rapier_reference"],engines["rapier_thrust"]).
        if vacuum_ascent_thrust_dropped(engines["rapier_thrust"],mission["rapier_reference"],thin_config["engine_loss_fraction"]) {
            set mission["rapier_lost"] to true.
            if lost_kind = "" { set lost_kind to "rapier". }
        }
    }
    if lost_kind <> "" {
        set mission["engine_out"] to true.
        flight_log_vacuum_ascent_engine_out("vacuum_ascent_engine_out","kind="+lost_kind+"|phase="+mission["phase"]+
            "|nerv_thrust="+round(engines["nerv_thrust"],1)+"|nerv_reference="+round(mission["nerv_reference"],1)+
            "|nerv_count="+engines["nerv_count"]+"|rapier_thrust="+round(engines["rapier_thrust"],1)+
            "|rapier_reference="+round(mission["rapier_reference"],1)+"|rapier_count="+engines["rapier_count"]+
            "|altitude="+round(ship:altitude,1)+"|vertical_speed="+round(ship:verticalspeed,2)+
            "|apoapsis="+round(ship:apoapsis,1)+"|periapsis="+round(ship:periapsis,1)+
            "|liquid_fuel="+round(vacuum_ascent_resource_units("LiquidFuel"),1)+
            "|oxidizer="+round(vacuum_ascent_resource_units("Oxidizer"),1)+"|mass="+round(ship:mass,3)).
        // Still on the ground: the safe outcome is to stay there.
        if mission["phase"] = "vacuum_ascent_rapier_kick" {
            vacuum_ascent_engine_out_stop(mission,lex(),engines,"engine_out_before_liftoff").
            return true.
        }
        set mission["next_reach_check"] to 0.
    }
    if not mission["engine_out"] or time:seconds < mission["next_reach_check"] { return false. }
    set mission["next_reach_check"] to time:seconds+thin_config["reach_check_interval"].
    local evaluation is vacuum_ascent_reach_evaluate(mission,engines).
    set mission["cap_integral"] to 0.
    set mission["cap_seconds"] to 0.
    flight_log_vacuum_ascent_reach_check(mission,evaluation).
    local decision is evaluation["decision"].
    if not mission["nerv_lost"] {
        if decision <> mission["reach_decision"] {
            flight_log_vacuum_ascent_reach_decision(mission,evaluation,decision,"monitor").
            set mission["reach_decision"] to decision.
        }
        return false.
    }
    if decision = "stop" {
        set mission["reach_stop_count"] to mission["reach_stop_count"]+1.
        // The first verdict after the NERV loss acts at once; after a
        // continue, a stop has to repeat before the burn is given up.
        if not mission["engine_out_law"] or mission["reach_stop_count"] >= thin_config["reach_stop_confirmations"] {
            flight_log_vacuum_ascent_reach_decision(mission,evaluation,decision,"stop_burning").
            vacuum_ascent_engine_out_stop(mission,evaluation,engines,"engine_out_orbit_unreachable").
            return true.
        }
        return false.
    }
    set mission["reach_stop_count"] to 0.
    local reach_check is evaluation["target"].
    if decision = "continue_lower" {
        set reach_check to evaluation["lower"].
        set mission["target_altitude"] to evaluation["lower_target"].
    }
    // Give the slower insertion the time the check needs.
    set mission["ascent_deadline"] to max(mission["ascent_deadline"],time:seconds+1.25*reach_check["time"]+120).
    if decision <> mission["reach_decision"] or not mission["engine_out_law"] {
        flight_log_vacuum_ascent_reach_decision(mission,evaluation,decision,"engine_out_insertion").
        set mission["reach_decision"] to decision.
    }
    if not mission["engine_out_law"] { vacuum_ascent_enter_engine_out_insertion(mission). }
    return false.
}

// No orbit is reachable: stop burning, keep the propellant, hold attitude
// with SAS and tell the pilot why. There is no landing to fly instead: on
// Duna the oxidizer for a RAPIER arrest is spent within about 15 s of
// liftoff, and one NERV cannot hold the craft even dry (TWR under 1).
function vacuum_ascent_engine_out_stop {
    parameter mission, evaluation, engines, stop_reason.
    set dapthrottle to 0.
    local local_weight is ship:mass*ship:body:mu/(ship:body:radius+ship:altitude)^2.
    local nerv_twr is engines["nerv_thrust"]/max(0.001,local_weight).
    local oxidizer_left is vacuum_ascent_resource_units("Oxidizer").
    local summary is "".
    if evaluation:haskey("lower") {
        set summary to " Best case: "+evaluation["lower"]["reason"]+", periapsis "+round(evaluation["lower"]["periapsis"]/1000,1)+" km.".
    }
    vacuum_ascent_stop(mission,false,stop_reason).
    sas on.
    if stop_reason = "engine_out_before_liftoff" {
        print "ENGINE OUT before liftoff: launch aborted on the ground, engines off.".
    } else {
        print "ENGINE OUT: no orbit is reachable with the thrust left."+summary.
        print "Engines off, propellant kept, SAS on. Controls are yours.".
        if nerv_twr < 1 and oxidizer_left < mission["thin_config"]["minimum_liftoff_oxidizer"] {
            print "NERV TWR "+round(nerv_twr,2)+", oxidizer "+round(oxidizer_left,0)+" units: no powered landing is possible.".
        } else {
            print "NERV TWR "+round(nerv_twr,2)+", oxidizer "+round(oxidizer_left,0)+" units: POS has no landing for this state.".
        }
    }
}

function vacuum_ascent_phase {
    parameter mission, phase, reason.
    set mission["phase"] to phase.
    set mission["reason"] to reason.
    set mission["phase_started"] to time:seconds.
    set step to phase.
    set substep to reason.
    set Lastest_status to reason.
    flight_log_event("vacuum_ascent_phase","phase="+phase+"|reason="+reason).
}

function vacuum_ascent_nerv_thrust {
    local thrust_available is 0.
    for engine in ship:partstitledpattern("LV-N") {
        if engine:ignition and not engine:flameout { set thrust_available to thrust_available+engine:availablethrust. }
    }
    return thrust_available.
}

function vacuum_ascent_tick {
    parameter mission, target_pitch is 90, attitude_error is 0, rapier_kick_active is false, node_dv is 0, node_eta is 0.
    local surface_up is ship:up:vector.
    local surface_velocity is ship:velocity:surface.
    local lateral_velocity is surface_velocity-surface_up*vdot(surface_velocity,surface_up).
    local nerv_twr is vacuum_ascent_nerv_thrust()/max(0.001,ship:mass*ship:body:mu/ship:body:radius^2).
    flight_log_capture_vacuum_ascent(mission["phase"],mission["target_altitude"],mission["target_inclination"],mission["launch_heading"],
        alt:radar,ship:verticalspeed,lateral_velocity:mag,target_pitch,attitude_error,nerv_twr,rapier_kick_active,
        ship:apoapsis,ship:periapsis,node_dv,node_eta).
    dap:update().
    flight_log_tick("vacuum_ascent",mission["phase"],mission["reason"]).
    if time:seconds >= mission["next_display"] {
        set mission["display"]:text to mission["phase"]+" | "+mission["reason"]+
            " | AP "+round(ship:apoapsis,0)+" m | PE "+round(ship:periapsis,0)+" m"+
            " | V "+round(ship:verticalspeed,1)+" m/s | H "+round(lateral_velocity:mag,1)+" m/s"+
            " | clearance "+round(alt:radar,1)+" m".
        set mission["next_display"] to time:seconds+0.5.
    }
}

function vacuum_ascent_stop {
    parameter mission, success, reason.
    local warp_before is warp.
    set warp to 0.
    set dapthrottle to 0.
    set ship:control:pilotmainthrottle to 0.
    nervsoff().
    rapiersoff().
    flight_log_event("vacuum_ascent_complete","success="+success+"|reason="+reason+"|apoapsis="+round(ship:apoapsis,1)+
        "|periapsis="+round(ship:periapsis,1)+"|inclination="+round(ship:orbit:inclination,3)+
        "|target_inclination="+mission["target_inclination"]+
        "|inclination_error="+abs(ship:orbit:inclination-mission["target_inclination"])+
        "|phase="+mission["phase"]+"|warp_before="+warp_before).
    set vacuum_ascent_result to lex("complete",true,"success",success,"reason",reason).
    set vacuum_ascent_active to false.
    dap:set_off().
    sas off.
    rcs off.
    unlock throttle.
    set mission["running"] to false.
    mission["gui"]:hide().
    print "Poseidon vacuum ascent: "+reason.
}

function vacuum_ascent_plan_circularization {
    parameter mission.
    local ascent_config is mission["config"].
    local node_ut is time:seconds+ship:orbit:eta:apoapsis.
    local result is lex("valid",false,"reason","apoapsis_unavailable","node",0,"dv",0).
    if node_ut <= time:seconds+ascent_config["node_minimum_lead_time"] { return result. }
    local maneuver is node(node_ut,0,0,0).
    add maneuver.
    local apoapsis_radius is ship:body:radius+ship:apoapsis.
    local desired_speed is vacuum_ascent_circular_speed(apoapsis_radius,ship:body:mu).
    local current_speed is velocityat(ship,node_ut):orbit:mag.
    set maneuver:prograde to max(0,desired_speed-current_speed).
    if mission["plane_valid"] {
        local plane_burn is vacuum_plane_apoapsis_burn(vacuum_plane_state(),mission["plane_normal"],ship:body:mu).
        if plane_burn["valid"] {
            set maneuver:prograde to max(0,plane_burn["prograde"]).
            set maneuver:normal to plane_burn["normal"].
        }
        flight_log_event("vacuum_ascent_plane_burn","valid="+plane_burn["valid"]+"|prograde="+round(plane_burn["prograde"],2)+
            "|normal="+round(plane_burn["normal"],2)+"|plane_change="+round(plane_burn["plane_change"],3)+
            "|inclination="+round(ship:orbit:inclination,3)+"|node_inclination="+round(maneuver:orbit:inclination,3)).
    }
    local node_adjustment_iteration is 0.
    // A fixed step per metre of error diverged around very small bodies.
    local periapsis_per_dv is vacuum_ascent_periapsis_per_dv(apoapsis_radius,ship:body:mu).
    until node_adjustment_iteration >= ascent_config["node_iterations"] or abs(maneuver:orbit:periapsis-mission["target_altitude"]) <= ascent_config["orbit_tolerance"] {
        local periapsis_error is mission["target_altitude"]-maneuver:orbit:periapsis.
        local correction is max(-ascent_config["node_max_adjustment"],min(ascent_config["node_max_adjustment"],periapsis_error/periapsis_per_dv)).
        set maneuver:prograde to max(0,maneuver:prograde+correction).
        set node_adjustment_iteration to node_adjustment_iteration+1.
    }
    if abs(maneuver:orbit:periapsis-mission["target_altitude"]) > ascent_config["orbit_tolerance"] {
        remove maneuver.
        set result["reason"] to "circularization_node_not_converged".
        return result.
    }
    set result["valid"] to true.
    set result["reason"] to "circularization_node_ready".
    set result["node"] to maneuver.
    set result["dv"] to maneuver:deltav:mag.
    return result.
}

// Cut the burn, say why, and leave the node for the pilot to finish.
function vacuum_ascent_node_abort {
    parameter mission, maneuver, reason.
    set dapthrottle to 0.
    flight_log_event("vacuum_ascent_node_abort","reason="+reason+"|phase="+mission["phase"]+
        "|remaining_dv="+round(maneuver:deltav:mag,3)+
        "|attitude_error="+round(vang(maneuver:deltav,ship:facing:vector),2)+
        "|available_thrust="+round(ship:availablethrust,2)+"|eta="+round(maneuver:eta,1)).
    return false.
}

function vacuum_ascent_execute_node {
    parameter mission, maneuver, purpose is "circularization".
    local ascent_config is mission["config"].
    local estimated_acceleration is max(0.001,ship:availablethrust/max(0.001,ship:mass)).
    local duration is maneuver:deltav:mag/estimated_acceleration+0.1.
    local initial_dv is maneuver:deltav.
    local node_dv is initial_dv:mag.
    vacuum_ascent_phase(mission,"vacuum_ascent_coast","coasting to automatic "+purpose+" burn").
    // The DAP steers in vector mode; the shared coast warps, realigns and waits.
    local coast_guard is {
        if mission["cancel"] { return "pilot_cancelled". }
        return "".
    }.
    local coast_tick is {
        parameter coast_phase, pointing_error.
        set dap["vector"]["targetVector"] to maneuver:deltav.
        set dapthrottle to 0.
        vacuum_ascent_tick(mission,0,pointing_error,false,node_dv,maneuver:eta).
    }.
    local coast is pos_node_coast(maneuver,duration/2,lex("steer",false,"guard",coast_guard,"tick",coast_tick,
        "ignition_error",ascent_config["node_alignment_error"],"burn_s",duration,"title","Ascent "+purpose+" burn")).
    local coast_reason is "alignment_ready".
    if not coast["ok"] { set coast_reason to coast["reason"]. }
    if coast_reason = "pilot_abort" { set coast_reason to "pilot_cancelled". }
    if coast_reason = "not_aligned" { set coast_reason to "alignment_timeout". }
    flight_log_event("vacuum_ascent_node_coast_exit","reason="+coast_reason+"|warp_before="+
        coast["warp_before"]+"|eta="+maneuver:eta).
    if not coast["ok"] { return vacuum_ascent_node_abort(mission,maneuver,coast_reason). }
    vacuum_ascent_phase(mission,"vacuum_ascent_circularize","executing automatic "+purpose+" node").
    // Flights 85, 136 and 170 stopped 0.25 m/s short on Minmus, which left the
    // periapsis 350-500 m low and outside the orbit tolerance.
    local completion_dv is vacuum_ascent_node_completion_dv(ship:body:radius+ship:apoapsis,ship:body:mu,
        ascent_config["orbit_tolerance"],ascent_config["node_completion_dv"]).
    // Without thrust the remaining delta-v never falls, so the loop needs its
    // own exits. Three times the planned burn covers a lost NERV. NOT FLOWN.
    local burn_deadline is time:seconds+3*duration+30.
    local thrust_seen_ut is time:seconds.
    until maneuver:deltav:mag <= completion_dv or vdot(initial_dv,maneuver:deltav) <= 0 {
        if mission["cancel"] { return vacuum_ascent_node_abort(mission,maneuver,"pilot_cancelled"). }
        if ship:availablethrust > 0.5 { set thrust_seen_ut to time:seconds. }
        if time:seconds-thrust_seen_ut >= ascent_config["node_thrust_loss_time"] {
            return vacuum_ascent_node_abort(mission,maneuver,"thrust_lost").
        }
        if time:seconds >= burn_deadline { return vacuum_ascent_node_abort(mission,maneuver,"burn_timeout"). }
        local current_acceleration is max(0.001,ship:availablethrust/max(0.001,ship:mass)).
        set dap["vector"]["targetVector"] to maneuver:deltav.
        set dapthrottle to min(1,maneuver:deltav:mag/current_acceleration).
        vacuum_ascent_tick(mission,0,vang(maneuver:deltav,ship:facing:vector),false,node_dv,maneuver:eta).
        wait 0.
    }
    set dapthrottle to 0.
    flight_log_event("vacuum_ascent_node_cut","remaining_dv="+round(maneuver:deltav:mag,3)+
        "|completion_dv="+round(completion_dv,3)+"|periapsis="+round(ship:periapsis,1)+
        "|apoapsis="+round(ship:apoapsis,1)).
    remove maneuver.
    return true.
}

// Turn the finished orbit into the plane asked for when it is still off and the turn is cheap.
// The orbit already counts as reached: a trim that does not work out only leaves it as it is.
function vacuum_ascent_trim_plane {
    parameter mission.
    if not mission["plane_valid"] { return false. }
    local ascent_config is mission["config"].
    local trim is vacuum_plane_trim_burn(vacuum_plane_state(),mission["plane_normal"],ship:orbit:period,ascent_config["plane_trim_wait"]).
    local decision is "burn".
    if trim["angle"] <= ascent_config["plane_trim_angle"] { set decision to "in_plane". }
    else if not trim["valid"] { set decision to "no_crossing". }
    else if trim["dv"] > ascent_config["plane_trim_dv"] { set decision to "too_expensive". }
    flight_log_event("vacuum_ascent_plane_trim","decision="+decision+"|angle="+round(trim["angle"],3)+"|dv="+round(trim["dv"],2)+
        "|wait_s="+round(trim["wait"],0)+"|inclination="+round(ship:orbit:inclination,3)).
    if decision <> "burn" { return false. }
    local maneuver is node(time:seconds+trim["wait"],0,trim["normal"],trim["prograde"]).
    add maneuver.
    wait 0.
    local done is vacuum_ascent_execute_node(mission,maneuver,"plane trim").
    flight_log_event("vacuum_ascent_plane_trimmed","done="+done+"|angle="+
        round(vang(vacuum_plane_ship_normal(vacuum_plane_state()),mission["plane_normal"]),3)+
        "|inclination="+round(ship:orbit:inclination,3)+"|periapsis="+round(ship:periapsis,1)+"|apoapsis="+round(ship:apoapsis,1)).
    return done.
}

// Thrust direction for a pitch above the horizon. With a target plane the azimuth follows the
// closed-loop plane law; otherwise it is the fixed launch heading.
function vacuum_ascent_aim {
    parameter mission, pitch_value.
    if not mission["plane_valid"] { return heading(mission["launch_heading"],pitch_value,0):vector. }
    local ascent_config is mission["config"].
    local state is vacuum_plane_state().
    local horizontal is vacuum_plane_aim(state,mission["plane_normal"],
        ascent_config["plane_gain_time"],ascent_config["plane_max_yaw"],ascent_config["plane_yaw_gain"]).
    set mission["launch_heading"] to vacuum_plane_heading(state,horizontal).
    if time:seconds >= mission["next_plane_log"] {
        set mission["next_plane_log"] to time:seconds+10.
        local current_normal is vacuum_plane_ship_normal(state).
        flight_log_event("vacuum_ascent_plane_state","heading="+round(mission["launch_heading"],1)+
            "|cross_speed="+round(vdot(state["velocity"],mission["plane_normal"]),1)+
            "|offset_m="+round(state["radius"]*vdot(state["up"],mission["plane_normal"]),0)+
            "|plane_error_deg="+round(vang(current_normal,mission["plane_normal"]),2)+
            "|inclination="+round(ship:orbit:inclination,3)+"|altitude="+round(ship:altitude,0)).
    }
    local up_part is vacuum_plane_raw_direction(state,state["up"]).
    local horizontal_raw is vacuum_plane_raw_direction(state,horizontal).
    return (horizontal_raw*cos(pitch_value)+up_part*sin(pitch_value)):normalized.
}

// Wait on the ground, on rails, until the target plane passes under the site (less the climb
// time). Returns false if the pilot cancelled.
function vacuum_ascent_wait_for_window {
    parameter mission.
    local lead_time is mission["config"]["plane_window_lead"].
    if lead_time < 0 {
        // The NERVs may be off on the ground: count what they would give.
        local ready_thrust is 0.
        for nerv in ship:partstitledpattern("LV-N") { set ready_thrust to ready_thrust+nerv:possiblethrustat(0). }
        set lead_time to vacuum_plane_lead(sqrt(ship:body:mu/ship:body:radius),ready_thrust/max(0.001,ship:mass)).
    }
    local window is vacuum_plane_window(vacuum_plane_state(),mission["plane_normal"],lead_time).
    if not window["valid"] { return true. }
    local launch_ut is time:seconds+window["wait"].
    flight_log_event("vacuum_ascent_window","wait_s="+round(window["wait"],0)+"|plane_spread_deg="+round(window["spread"],2)+
        "|lead_s="+round(lead_time,1)).
    vacuum_ascent_phase(mission,"vacuum_ascent_window","waiting on the ground for the launch window").
    until time:seconds >= launch_ut {
        if mission["cancel"] { set warp to 0. return false. }
        local remaining is launch_ut-time:seconds.
        set mission["display"]:text to "Launch window in "+round(remaining/60,1)+" min (plane "+mission["plane_mode"]+")".
        if remaining > 30 and warp = 0 { warpto(launch_ut-20). }
        wait 0.5.
    }
    set warp to 0.
    return true.
}
