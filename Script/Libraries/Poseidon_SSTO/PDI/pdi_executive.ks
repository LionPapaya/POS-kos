RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_dialogs.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/node_executor.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/PDI/pdi_engine_loss.ks").
// Live Poseidon PDI mission, approvals, control handovers and telemetry.
// Pure guidance and prediction live in pdi_guidance.ks / pdi_terminal.ks.

global PDI_PLANNING_DISPLAY is false.
global PDI_PLANNING_STATUS_ACTIVE is false.
global PDI_PLANNING_NEXT_CONSOLE_TIME is -1.

function pdi_planning_status {
    parameter stage_label, detail.
    set Lastest_status to "PDI " + stage_label + ": " + detail.
    if PDI_PLANNING_STATUS_ACTIVE { set PDI_PLANNING_DISPLAY:text to Lastest_status. }
    if time:seconds >= PDI_PLANNING_NEXT_CONSOLE_TIME {
        print Lastest_status.
        set PDI_PLANNING_NEXT_CONSOLE_TIME to time:seconds+0.5.
    }
}

// Passive dialog moved to gui_dialogs.ks.


function vacuum_phase {
    parameter mission, phase, reason.
    set mission["phase"] to phase.
    set mission["reason"] to reason.
    set step to phase.
    set substep to reason.
    set Lastest_status to reason.
    flight_log_event("pdi_phase","phase="+phase+"|reason="+reason+
        "|mass="+round(ship:mass,2)+"|lf="+round(ship:liquidfuel,1)+"|mono="+round(ship:monopropellant,1)).
}

function vacuum_pad_detail {
    parameter pad, pad_config.
    if pad["reason"] = "vacuum_pad_water" { return "water on the landing pad". }
    if pad["reason"] = "vacuum_pad_slope" {
        return "slope "+round(pad["slope"],1)+" deg exceeds "+pad_config["pad_max_slope"]+" deg".
    }
    if pad["reason"] = "vacuum_pad_roughness" {
        return "roughness "+round(pad["roughness"],1)+" m exceeds "+pad_config["pad_max_roughness"]+" m".
    }
    return "no terrain sample; site rejected".
}

// Sample the pad under the current site. A repeated call for the same site
// reuses the accepted result. announce puts a rejection on the vacuum GUI.
function vacuum_screen_pad {
    parameter mission.
    parameter announce is true.
    // kOS evaluates both sides of AND. Do not read the cache keys until they exist.
    if mission:haskey("pad_clear") {
        if mission["pad_clear"] and mission["pad_lat"] = mission["site"]:lat and
            mission["pad_lng"] = mission["site"]:lng and mission["pad_heading"] = mission["heading"] {
            return lex("valid",true,"reason","vacuum_pad_clear","slope",mission["pad_slope"],"roughness",mission["pad_roughness"],
                "wet",mission["pad_wet"],"samples",mission["pad_samples"]).
        }
    }
    if announce { pdi_planning_status("pad","sampling slope, roughness, and water"). }
    local pad is pdi_measure_pad(mission["site"],mission["heading"],mission["config"]).
    flight_log_event("vacuum_pad_screen","valid="+pad["valid"]+"|reason="+pad["reason"]+
        "|slope="+round(pad["slope"],2)+"|roughness="+round(pad["roughness"],2)+
        "|wet="+pad["wet"]+"|samples="+pad["samples"]+"|lat="+mission["site"]:lat+"|lng="+mission["site"]:lng).
    if pad["valid"] {
        set mission["pad_clear"] to true.
        set mission["pad_lat"] to mission["site"]:lat.
        set mission["pad_lng"] to mission["site"]:lng.
        set mission["pad_heading"] to mission["heading"].
        set mission["pad_slope"] to pad["slope"].
        set mission["pad_roughness"] to pad["roughness"].
        set mission["pad_wet"] to pad["wet"].
        set mission["pad_samples"] to pad["samples"].
    } else if announce {
        local detail is vacuum_pad_detail(pad,mission["config"]).
        pdi_planning_status("pad",detail).
        set mission["display"]:text to "PDI pad: "+detail.
        set mission["reason"] to pad["reason"].
    }
    return pad.
}

function vacuum_phase_powered {
    parameter phase_name.
    return phase_name = "vacuum_pdi" or phase_name = "vacuum_emergency_brake" or phase_name = "vacuum_abort_orbit" or
        phase_name = "vacuum_terminal_align" or phase_name = "vacuum_translate".
}

function vacuum_command {
    parameter mission, thrust_direction, throttle_set.
    if thrust_direction:mag < 0.0001 { set thrust_direction to ship:up:vector. }
    set thrust_direction to thrust_direction:normalized.
    set dap["vector"]["targetVector"] to thrust_direction.
    // After an engine loss the vehicle's thrust is counted at this share, so the throttle is too.
    local share is mission["thrust_share"].
    if share < 1 { set share to pdi_lone_throttle(vang(thrust_direction,ship:facing:vector),mission["loss"]["config"]). }
    set dapthrottle to pdi_clamp(throttle_set,0,1)*share.
    // Every throttle cut costs a start, and Kerbalism allows a NERV 25 of them: over Gilly the hover needs 3 % and
    // cut the engines until neither lit any more, 385 m up (flight 863). Between the ignition and the pitch-over they stay lit.
    if dapthrottle < mission["config"]["idle_throttle"] and vacuum_phase_powered(mission["phase"]) {
        set dapthrottle to mission["config"]["idle_throttle"].
    }
    if mission["flip_committed"] { set dapthrottle to 0. }
    vacuum_rcs(mission,vang(thrust_direction,ship:facing:vector)).
    local telemetry is mission["telemetry"].
    set telemetry["steer_x"] to thrust_direction:x.
    set telemetry["steer_y"] to thrust_direction:y.
    set telemetry["steer_z"] to thrust_direction:z.
}

function vacuum_tick {
    parameter mission.
    local surface_up is ship:up:vector.
    local surface_velocity is ship:velocity:surface.
    local lateral_velocity is surface_velocity-surface_up*vdot(surface_velocity,surface_up).
    local radius is -ship:body:position.
    local target_radius is mission["site"]:altitudeposition(mission["altitude"])-ship:body:position.
    set mission["distance"] to vang(radius,target_radius)*constant:degtorad*ship:body:radius.
    set mission["clearance"] to pdi_ground_clearance(mission["bounds"]).
    local telemetry is mission["telemetry"].
    set telemetry["horizontal_speed"] to lateral_velocity:mag.
    set telemetry["flip_committed"] to mission["flip_committed"].
    // A solution's tgo is measured from the accepted command epoch.  Keep
    // the live value in telemetry instead of displaying the solver's
    // original duration throughout the powered descent.
    if mission["command"]:haskey("tgo") {
        local command_elapsed is max(0,time:seconds-mission["command"]["ut"]).
        set telemetry["tgo"] to max(0,mission["command"]["tgo"]-command_elapsed).
    }
    dap:update().
    flight_log_capture_pdi(telemetry,mission["solver_reason"]).
    flight_log_capture_vacuum_guidance(mission["phase"],mission["distance"],mission["clearance"],surface_velocity:mag,
        mission["desired_vs"],dapthrottle,mission["stopping_distance"],mission["vehicle"]["thrust"]/max(0.001,ship:mass),
        ship:status = "LANDED",mission["pitch_target"]).
    flight_log_tick("vacuum_landing",mission["phase"],mission["reason"]).
    if time:seconds >= mission["next_display"] {
        local ignition_status is "".
        local tgo_status is " | Tgo "+round(mission["telemetry"]["tgo"],1)+" s".
        if mission["phase"] = "vacuum_coast" and mission["telemetry"]["ignition_ut"] > time:seconds {
            set ignition_status to " | PDI ignition in "+round(mission["telemetry"]["ignition_ut"]-time:seconds,1)+" s".
        }else if mission["phase"] = "vacuum_pdi" {
            set ignition_status to " | PDI ignition: NOW".
        }else if mission["phase"] = "vacuum_terminal_align" or mission["phase"] = "vacuum_translate" or
            mission["phase"] = "vacuum_pitch_over" {
            // The tangent-burn command has completed; a numeric burn Tgo is
            // no longer meaningful, so never leave its last value on-screen.
            set tgo_status to " | Tgo terminal guidance".
        }
        set mission["display"]:text to mission["phase"]+" | "+mission["reason"]+
            " | Range "+round(mission["distance"],1)+" m | Clearance "+round(mission["clearance"],1)+" m"+
            " | H "+round(lateral_velocity:mag,2)+" m/s | V "+round(ship:verticalspeed,2)+" m/s"+
            " | PDI "+mission["solver_reason"]+tgo_status+ignition_status.
        set mission["next_display"] to time:seconds+0.5.
    }
}

function vacuum_stop {
    parameter mission, success, reason.
    local warp_before is warp.
    set warp to 0.
    set dapthrottle to 0.
    set ship:control:pilotmainthrottle to 0.
    nervsoff().
    vacuum_assist_stop(mission).
    flight_log_event("vacuum_landing_complete","success="+success+"|reason="+reason+"|target_distance="+mission["distance"]+
        "|phase="+mission["phase"]+"|warp_before="+warp_before).
    set recovery_result to lex("complete",true,"success",success,"reason",reason).
    dap:set_off().
    // PDI has finished: leave neither vector steering nor stock SAS holding
    // the vehicle after it has pitched down onto the gear.
    sas off.
    unlock throttle.
    set vacuum_landing_active to false.
    set PDI_PLANNING_STATUS_ACTIVE to false.
    rcs off.
    set mission["running"] to false.
    mission["gui"]:hide().
    print "Poseidon PDI: "+reason.
}

function vacuum_node_fingerprint {
    parameter maneuver.
    return list(maneuver:time,maneuver:radialout,maneuver:normal,maneuver:prograde).
}

function vacuum_node_matches {
    parameter fingerprint.
    if allnodes:length <> 1 { return false. }
    return abs(nextnode:time-fingerprint[0]) < 0.01 and abs(nextnode:radialout-fingerprint[1]) < 0.001 and
        abs(nextnode:normal-fingerprint[2]) < 0.001 and abs(nextnode:prograde-fingerprint[3]) < 0.001.
}

function vacuum_approve_node {
    parameter mission, maneuver, purpose, details.
    set dapthrottle to 0.
    set warp to 0.
    local fingerprint is vacuum_node_fingerprint(maneuver).
    local decision is "pending".
    local dialog is pos_gui_new(500,20).
    pos_gui_title(dialog,"REVIEW "+purpose:toupper+" NODE").
    pos_gui_note(dialog,"Inspect the node in map view, then choose an action.").
    pos_gui_note(dialog,details).
    pos_gui_note(dialog,"Target: "+round(mission["site"]:lat,5)+", "+round(mission["site"]:lng,5)).
    local summary is dialog:addlabel("").
    set summary:style:wordwrap to true.
    pos_gui_label_style(summary,13).
    local approve is dialog:addbutton("Execute this node").
    set approve:style:margin:top to 6.
    set approve:onclick to { set decision to "execute". }.
    local node_buttons is pos_gui_buttons(dialog,"Replan","Cancel program (keep node)").
    set node_buttons["primary"]:onclick to { set decision to "replan". }.
    set node_buttons["secondary"]:onclick to { set decision to "cancel". }.
    dialog:show().
    set mission["display"]:text to "Node ready. Use the separate review window to Execute, Replan, or Cancel.".
    set mission["telemetry"]["node_approved"] to false.
    set mission["telemetry"]["node_dv"] to maneuver:deltav:mag.
    vacuum_phase(mission,"vacuum_node_review",purpose+" approval required").
    flight_log_event("pdi_node_review","purpose="+purpose+"|ut="+maneuver:time+"|dv="+maneuver:deltav:mag+
        "|periapsis="+maneuver:orbit:periapsis+"|inclination="+maneuver:orbit:inclination).
    local next_summary is 0.
    until decision <> "pending" {
        if mission["cancel"] { set decision to "cancel". }
        if not vacuum_node_matches(fingerprint) { set decision to "changed". }
        if maneuver:eta < pdi_node_duration(maneuver,mission["vehicle"])/2+45 { set decision to "expired". }
        if time:seconds >= next_summary {
            set next_summary to time:seconds+0.5.
            set summary:text to "ETA "+round(maneuver:eta,1)+" s | Delta-v "+round(maneuver:deltav:mag,1)+
                " m/s | Inclination "+round(maneuver:orbit:inclination,2)+" deg | Pe "+round(maneuver:orbit:periapsis,0)+" m".
        }
        vacuum_tick(mission).
        wait 0.1.
    }
    dialog:hide().
    if decision = "execute" and not vacuum_node_matches(fingerprint) { set decision to "changed". }
    if decision = "execute" and maneuver:eta < pdi_node_duration(maneuver,mission["vehicle"])/2+45 { set decision to "expired". }
    set mission["telemetry"]["node_approved"] to decision = "execute".
    flight_log_event("pdi_node_decision","purpose="+purpose+"|decision="+decision).
    return decision.
}

function vacuum_execute_node {
    parameter mission, maneuver, purpose.
    if not mission["telemetry"]["node_approved"] { return false. }
    local pdi_config is mission["config"].
    local duration is pdi_node_duration(maneuver,mission["vehicle"]).
    local completion_dv is pdi_config["node_completion_dv"].
    // The PDI plan is sensitive to a residual de-orbit impulse: in flight 59,
    // 0.283 m/s became a 670 m post-node predicted miss.  Keep the ordinary
    // node tolerance for plane changes, but finish the landing de-orbit burn
    // accurately enough for the measured-state UPFG handoff.
    // Around Gilly a plane change is 0.17 m/s: the ordinary tolerance ended it before it began (flight 839).
    set completion_dv to min(completion_dv,max(0.03,maneuver:deltav:mag*0.1)).
    if purpose = "deorbit" { set completion_dv to min(completion_dv,pdi_config["deorbit_completion_dv"]). }
    local fingerprint is vacuum_node_fingerprint(maneuver).
    vacuum_phase(mission,"vacuum_node_coast",purpose).
    vacuum_command(mission,maneuver:deltav,0).
    // The DAP steers in vector mode; the shared coast warps, realigns and waits.
    local coast_guard is {
        if mission["cancel"] { return "pilot_cancelled". }
        if not vacuum_node_matches(fingerprint) { return "node_changed". }
        return "".
    }.
    local coast_tick is {
        parameter coast_phase, pointing_error.
        vacuum_command(mission,maneuver:deltav,0).
        vacuum_tick(mission).
    }.
    local coast is pos_node_coast(maneuver,duration/2,lex("steer",false,"guard",coast_guard,"tick",coast_tick,
        "burn_s",duration,"title",purpose:toupper+" NODE")).
    local coast_reason is "alignment_ready".
    if not coast["ok"] { set coast_reason to coast["reason"]. }
    if coast_reason = "pilot_abort" {
        set coast_reason to "pilot_cancelled".
        set mission["cancel"] to true.
    }
    flight_log_event("pdi_node_coast_exit","purpose="+purpose+"|reason="+coast_reason+
        "|warp_before="+coast["warp_before"]+"|eta="+maneuver:eta).
    if not coast["ok"] { return false. }
    local ignition_ut is time:seconds.
    local completed is false.
    vacuum_phase(mission,"vacuum_node_burn",purpose).
    flight_log_event("pdi_node_ignition","purpose="+purpose+"|dv="+maneuver:deltav:mag+"|estimated_duration="+duration).
    until completed {
        if mission["cancel"] or time:seconds > ignition_ut+duration*2+15 { set dapthrottle to 0. return false. }
        local available is ship:availablethrust/max(0.001,ship:mass).
        if available < 0.01 { set dapthrottle to 0. return false. }
        local residual is maneuver:deltav.
        local throttle_set is min(1,residual:mag/available).
        local alignment_limit is 15.
        if residual:mag < 1 {
            // In the terminal correction, ask for no more than a half
            // metre-per-second-scale impulse over node_terminal_time.  This
            // avoids a late control tick consuming the old 0.3 m/s allowance.
            set throttle_set to min(throttle_set,residual:mag/(available*pdi_config["node_terminal_time"])).
            set alignment_limit to 3.
        }
        if vang(residual,ship:facing:vector) > alignment_limit { set throttle_set to 0. }
        vacuum_command(mission,residual,throttle_set).
        vacuum_tick(mission).
        // A residual that reverses direction is still correctable.  Continue
        // the closed loop instead of accepting an overshoot.
        if residual:mag < completion_dv { set completed to true. }
        wait 0.
    }
    set dapthrottle to 0.
    flight_log_event("pdi_node_complete","purpose="+purpose+"|residual="+maneuver:deltav:mag+"|target_residual="+completion_dv+"|duration="+(time:seconds-ignition_ut)).
    remove maneuver.
    set mission["telemetry"]["node_approved"] to false.
    set mission["vehicle"] to pdi_vehicle_snapshot(mission["engines"],mission["fuel_parts"],pdi_config).
    return true.
}

function vacuum_accept_solution {
    parameter mission, solution, epoch.
    set mission["command"] to vacuum_solution_command(solution,epoch).
    set mission["last_solution_ut"] to epoch.
}

function vacuum_solution_command {
    parameter solution, epoch.
    return lex("ut",epoch,"lambda",solution["lambda"],"lambda_dot",solution["lambda_dot"],
        "jol",solution["jol"],"tgo",solution["tgo"],"throttle",solution["command_throttle"]).
}

function vacuum_guidance_state {
    parameter mission, state_name, detail.
    if mission["guidance_state"] = state_name { return. }
    set mission["guidance_state"] to state_name.
    flight_log_event("pdi_guidance_state","state="+state_name+"|"+detail).
}

function vacuum_solver_telemetry {
    parameter mission, solution.
    local data is mission["telemetry"].
    set data["valid"] to solution["valid"].
    set data["converged"] to solution["converged"].
    set data["tgo"] to solution["tgo"].
    set data["position_error"] to solution["position_error"].
    set data["velocity_error"] to solution["velocity_error"].
    set data["iterations"] to solution["iterations"].
    if solution["prediction"]["valid"] { set data["predicted_final_mass"] to solution["prediction"]["mass"]. }
    set mission["solver_reason"] to solution["reason"].
}

function vacuum_emergency {
    parameter mission, reason.
    if mission["phase"] = "vacuum_emergency_brake" { return. }
    vacuum_phase(mission,"vacuum_emergency_brake",reason).
    set mission["solver_reason"] to reason.
    set mission["telemetry"]["valid"] to false.
    set mission["telemetry"]["converged"] to false.
    set mission["diverted"] to true.
    flight_log_event("pdi_fallback","reason="+reason+"|clearance="+mission["clearance"]+"|speed="+ship:velocity:surface:mag).
}

function pdi_is_suborbital {
    return ship:orbit:eccentricity >= 1 or ship:orbit:periapsis < ship:geoposition:terrainheight+500.
}

function vacuum_suborbital_brake_plan {
    parameter mission.
    local pdi_config is mission["config"].
    local started_ut is time:seconds.
    local next_replan is started_ut.
    vacuum_phase(mission,"vacuum_suborbital_brake","braking while updating the reachable terrain intercept").
    flight_log_event("pdi_suborbital_brake_start","ut="+started_ut+"|timeout="+pdi_config["suborbital_brake_timeout"]).
    until time:seconds-started_ut >= pdi_config["suborbital_brake_timeout"] {
        if mission["cancel"] { return lex("valid",false,"reason","pilot_cancelled"). }
        local surface_up is ship:up:vector.
        local surface_velocity is ship:velocity:surface.
        local vertical_speed is vdot(surface_velocity,surface_up).
        local gravity is ship:body:mu/(ship:body:radius+ship:altitude)^2.
        local available is mission["vehicle"]["thrust"]/max(0.001,ship:mass).
        // Hold orbital retrograde while a target solution is unavailable. It
        // is normally close to the first powered-descent attitude, and the
        // added vertical term keeps the craft from trading braking attitude
        // for an unsafe downward acceleration.
        local retrograde_ is ship:velocity:orbit*-1.
        local requested is retrograde_:normalized*available+surface_up*(gravity+max(0,-vertical_speed)*0.3).
        local acceleration is pdi_vertical_priority(surface_up,requested,available,70).
        vacuum_command(mission,acceleration,acceleration:mag/max(0.001,available)).
        set mission["desired_vs"] to min(-1,vertical_speed).
        if time:seconds >= next_replan {
            // Keep the inexpensive, familiar retrograde attitude while the
            // terrain search and bounded numerical solve occupy kOS.
            vacuum_command(mission,retrograde_,0).
            local selection is pdi_suborbital_landing_site().
            if selection["valid"] {
                set mission["site"] to selection["site"].
                set mission["altitude"] to selection["altitude"].
                local target_ is pdi_live_target(mission["site"],mission["altitude"],pdi_config).
                local plan is pdi_suborbital_plan(target_,mission["vehicle"],pdi_config).
                if plan["valid"] {
                    flight_log_set_vacuum_target(mission["site"],mission["altitude"],mission["heading"]).
                    flight_log_event("pdi_suborbital_brake_plan","impact_ut="+selection["impact_ut"]+
                        "|lat="+mission["site"]:lat+"|lng="+mission["site"]:lng+"|tgo="+
                        plan["solution"]["tgo"]+"|clearance="+plan["clearance"]).
                    return lex("valid",true,"reason","suborbital_brake_plan_ready","plan",plan).
                }
                vacuum_solver_telemetry(mission,plan["solution"]).
            }
            set next_replan to time:seconds+pdi_config["suborbital_replan_interval"].
        }
        vacuum_tick(mission).
        wait 0.
    }
    flight_log_event("pdi_suborbital_brake_timeout","duration="+(time:seconds-started_ut)).
    return lex("valid",false,"reason","suborbital_brake_plan_unavailable").
}

// One tick of the quadratic law: thrust for the measured state and the time left.
function vacuum_quadratic_command {
    parameter mission.
    local frame is pdi_frame().
    local state is pdi_live_state(frame).
    local landing_target is pdi_live_target(mission["site"],mission["altitude"],mission["config"]).
    local tgo is max(mission["config"]["quadratic_hold"],mission["arrival_ut"]-state["ut"]).
    local wanted is pdi_to_raw(pdi_quadratic_acceleration(state,landing_target,tgo,mission["vehicle"]["mu"]),frame).
    local throttle_set is min(1,wanted:mag*ship:mass/max(0.001,mission["vehicle"]["thrust"])).
    if vang(wanted,ship:facing:vector) > mission["config"]["quadratic_pointing_limit"] { set throttle_set to 0. }
    set mission["telemetry"]["tgo"] to tgo.
    set mission["telemetry"]["command_age"] to 0.
    set mission["last_solution_ut"] to state["ut"].
    vacuum_command(mission,wanted,throttle_set).
}

// Looks ahead from the measured state: later arrival when the thrust no longer suffices, terrain, timeout.
function vacuum_quadratic_check {
    parameter mission, clearance.
    local pdi_config is mission["config"].
    local telemetry is mission["telemetry"].
    local state is pdi_live_state(pdi_frame()).
    local tgo is mission["arrival_ut"]-state["ut"].
    if tgo < -pdi_config["quadratic_timeout"] { vacuum_emergency(mission,"arrival_not_captured"). return. }
    if tgo < pdi_config["quadratic_hold"]*2 { return. }
    local landing_target is pdi_live_target(mission["site"],mission["altitude"],pdi_config).
    local flight is pdi_quadratic_flight(state,landing_target,mission["vehicle"],tgo,pdi_config).
    if not flight["valid"] or flight["peak"] > 1 {
        local solution is pdi_quadratic_solve(state,landing_target,mission["vehicle"],pdi_config).
        flight_log_event("pdi_quadratic_replan","valid="+solution["valid"]+"|reason="+flight["reason"]+"|peak="+round(flight["peak"],2)+
            "|old_tgo="+round(tgo,1)+"|tgo="+round(solution["tgo"],1)+"|clearance="+round(clearance,1)).
        if solution["valid"] {
            set mission["arrival_ut"] to state["ut"]+solution["tgo"].
            set flight to solution["prediction"].
        }else {
            set telemetry["guidance_failures"] to telemetry["guidance_failures"]+1.
            if clearance <= mission["stopping_distance"]+pdi_config["guidance_fallback_margin"] {
                vacuum_emergency(mission,"guidance_recovery_brake_gate"). return.
            }
        }
    }
    set telemetry["valid"] to flight["valid"].
    set telemetry["converged"] to flight["valid"].
    set telemetry["command_valid"] to flight["valid"].
    if not flight["valid"] { return. }
    set telemetry["position_error"] to flight["position_error"].
    set telemetry["velocity_error"] to flight["velocity_error"].
    set telemetry["predicted_final_mass"] to flight["mass"].
    set mission["solver_reason"] to "quadratic_law".
    vacuum_guidance_state(mission,"quadratic","tgo="+round(tgo,1)+"|peak="+round(flight["peak"],3)).
    // The path ends at the handover height; what counts is the way there.
    set telemetry["predicted_clearance"] to pdi_path_clearance(flight["path"],state["ut"],pdi_config,pdi_config["live_terrain_samples"]).
    if telemetry["predicted_clearance"] < pdi_config["terrain_margin"] { vacuum_emergency(mission,"predicted_terrain_conflict"). }
}

// Engines, thrust and the share of it that the reaction wheels can hold.
function vacuum_vehicle_update {
    parameter mission.
    local vehicle is pdi_vehicle_snapshot(mission["engines"],mission["fuel_parts"],mission["config"]).
    if mission["loss"]["count"] > 0 {
        local rapier_thrust is 0.
        for engine in mission["loss"]["rapiers"] {
            if engine:ignition and not engine:flameout { set rapier_thrust to rapier_thrust+engine:availablethrust. }
        }
        set mission["thrust_share"] to choose 1 if rapier_thrust > 1 else mission["loss"]["config"]["lone_share"].
        set vehicle["thrust"] to vehicle["thrust"]*mission["thrust_share"].
    }
    set mission["vehicle"] to vehicle.
}

// The ground under the predicted way back, from here along the horizontal orbital velocity.
function vacuum_abort_clearance {
    parameter way_back, forward.
    local up_now is ship:up:vector.
    local lowest is 1e9.
    local stride is max(1,floor(way_back:length/25)).
    local index is 0.
    until index >= way_back:length {
        local entry is way_back[index].
        local spot is ship:body:geopositionof(ship:body:position+(up_now*cos(entry["angle"])+forward*sin(entry["angle"]))*ship:body:radius).
        set lowest to min(lowest,entry["height"]-max(0,spot:terrainheight)).
        set index to index+stride.
    }
    return lowest.
}

function vacuum_oxidizer_units {
    for resource in ship:resources { if resource:name = "Oxidizer" { return resource:amount. } }
    return 0.
}

// Limits the closed-cycle RAPIERs to this thrust (kN) and lights them.
function vacuum_assist_start {
    parameter mission, assist_thrust.
    local loss is mission["loss"].
    set loss["rapiers"] to ship:partstitledpattern("R.A.P.I.E.R").
    if loss["rapiers"]:length = 0 or assist_thrust <= 0 { return. }
    togglerapiermode("CLOSED").
    local starboard is ship:facing:starvector.
    local nerv_moment is 0.
    local engines_used is list().
    for engine in ship:partstitledpattern("LV-N") {
        engines_used:add(engine).
        if engine:ignition and not engine:flameout { set nerv_moment to nerv_moment+engine:availablethrust*vdot(engine:position,starboard). }
    }
    local arms is list().
    for engine in loss["rapiers"] { arms:add(vdot(engine:position,starboard)). }
    local full_thrust is loss["config"]["rapier_thrust"].
    local pushes is pdi_assist_split(arms,assist_thrust,nerv_moment,full_thrust).
    local index is 0.
    local limits_text is "".
    until index >= arms:length {
        set loss["rapiers"][index]:thrustlimit to max(0.5,100*pushes[index]/full_thrust).
        set limits_text to limits_text+round(arms[index],2)+"m:"+round(pushes[index],1)+"kN ".
        set index to index+1.
    }
    flight_log_event("pdi_assist_split","assist_kn="+round(assist_thrust,1)+"|nerv_moment="+round(nerv_moment,1)+"|rapiers="+limits_text:trim).
    rapierson().
    // They light a moment later. Without thrust the descent loop would end itself (flight 863).
    local lit_by is time:seconds+loss["config"]["assist_light_time"].
    local lit is false.
    until lit or time:seconds >= lit_by {
        for engine in loss["rapiers"] { if engine:availablethrust > 0.1 { set lit to true. } }
        if not lit { vacuum_tick(mission). wait 0. }
    }
    for engine in loss["rapiers"] { engines_used:add(engine). }
    set mission["engines"] to engines_used.
}

function vacuum_assist_stop {
    parameter mission.
    rapiersoff().
    for engine in mission["loss"]["rapiers"] { set engine:thrustlimit to 100. }
}

// A NERV has quit. Says what is left, decides once, and prepares the engines for it.
function vacuum_engine_loss {
    parameter mission.
    local loss is mission["loss"].
    local loss_config is loss["config"].
    local pdi_config is mission["config"].
    set dapthrottle to 0.
    set warp to 0.
    set loss["count"] to loss["count"]+1.
    local surface_up is ship:up:vector.
    local orbital_velocity is ship:velocity:orbit.
    local level_velocity is vxcl(surface_up,orbital_velocity).
    local forward is level_velocity:normalized.
    local lost_thrust is loss["reference"]-loss["measured"].
    vacuum_vehicle_update(mission).
    local lone is mission["vehicle"]["thrust"].
    local weight is ship:mass*ship:body:mu/ship:body:radius^2.
    local near_the_pad is mission["phase"] = "vacuum_terminal_align" or mission["phase"] = "vacuum_translate".
    local oxidizer is vacuum_oxidizer_units().
    local rapier_total is ship:partstitledpattern("R.A.P.I.E.R"):length*loss_config["rapier_thrust"].
    flight_log_event("pdi_engine_lost","count="+loss["count"]+"|phase="+mission["phase"]+"|thrust_before="+round(loss["reference"],1)+
        "|thrust_now="+round(loss["measured"],1)+"|mass="+round(ship:mass,2)+"|clearance="+round(mission["clearance"],1)+
        "|vertical_speed="+round(ship:verticalspeed,2)+"|orbital_horizontal_speed="+round(level_velocity:mag,2)+
        "|oxidizer="+round(oxidizer,1)+"|lf="+round(ship:liquidfuel,1)).
    local abort_lone is false.
    local abort_assisted is false.
    local assist_thrust is min(lost_thrust,rapier_total).
    local best is lex("reason","not_tried","lowest",0,"seconds",0,"mass",0).
    local clearance_ahead is 0.
    if not near_the_pad {
        local tries is list(0).
        for level in loss_config["assist_levels"] { tries:add(min(rapier_total,level*lost_thrust)). }
        for try_thrust in tries { if not abort_lone and not abort_assisted and (try_thrust = 0 or oxidizer > 1) {
            local command is pdi_abort_command(ship:altitude,ship:verticalspeed,level_velocity:mag,
                max(0.01,(loss["measured"]+try_thrust)/ship:mass),ship:body:mu,ship:body:radius,loss_config).
            local turn_time is pos_node_turn_time(vang(ship:facing:vector,surface_up*command["up"]+forward*command["forward"])).
            set best to pdi_abort_predict(ship:altitude,ship:verticalspeed,level_velocity:mag,ship:mass,mission["vehicle"]["fuel_mass"],
                loss["measured"],mission["vehicle"]["ve"],turn_time,try_thrust,pdi_assist_seconds(oxidizer,try_thrust,loss_config),
                ship:body:mu,ship:body:radius,loss_config).
            set clearance_ahead to vacuum_abort_clearance(best["path"],forward).
            // Close to the ground already, right after a lift-off: only not much closer.
            local usable is best["valid"] and clearance_ahead >= min(loss_config["abort_terrain_margin"],mission["clearance"]/2).
            flight_log_event("pdi_abort_forecast","assist_kn="+round(try_thrust,1)+"|usable="+usable+"|reason="+best["reason"]+
                "|clearance_ahead="+round(clearance_ahead,0)+"|lowest="+round(best["lowest"],0)+"|seconds="+round(best["seconds"],0)+
                "|turn_s="+round(turn_time,1)+"|mass="+round(best["mass"],2)+"|periapsis="+round(best["periapsis"],0)).
            if usable {
                if try_thrust = 0 { set abort_lone to true. }
                else { set abort_assisted to true. set assist_thrust to try_thrust. }
            }
            // The predictor takes about a second: keep the craft steered.
            vacuum_tick(mission).
            wait 0.
        } }
    }
    local lone_landing is false.
    if lone/weight >= loss_config["landing_twr"] and mission["phase"] = "vacuum_pdi" and
        not abort_lone and not abort_assisted {
        local solution is pdi_quadratic_solve(pdi_live_state(pdi_frame()),
            pdi_live_target(mission["site"],mission["altitude"],pdi_config),mission["vehicle"],pdi_config).
        set lone_landing to solution["valid"].
        if lone_landing {
            set mission["arrival_ut"] to time:seconds+solution["tgo"].
        }
    }
    local seconds_left is pdi_assist_seconds(oxidizer,assist_thrust,loss_config).
    local decision is pdi_loss_decide(lone/weight,lone_landing,near_the_pad,abort_lone,abort_assisted,seconds_left,loss_config).
    flight_log_event("pdi_engine_loss_decision","decision="+decision+"|lone_twr="+round(lone/weight,2)+"|lone_landing="+lone_landing+
        "|abort_lone="+abort_lone+"|abort_assisted="+abort_assisted+"|assist_kn="+round(assist_thrust,1)+
        "|assist_s="+round(seconds_left,0)).
    if decision = "orbit_assisted" or decision = "land_assisted" { vacuum_assist_start(mission,assist_thrust). wait 0. }
    if decision = "orbit" or decision = "orbit_assisted" {
        set mission["diverted"] to true.
        gear off.
        vacuum_phase(mission,"vacuum_abort_orbit","engine lost: returning to orbit").
    }else {
        set mission["reason"] to "engine lost: "+decision.
    }
    vacuum_vehicle_update(mission).
    // The next loss (or the end of the oxidizer) is measured against what is left now.
    set loss["reference"] to loss["measured"].
    if decision = "orbit_assisted" or decision = "land_assisted" { set loss["reference"] to loss["measured"]+assist_thrust. }
    set loss["low_since"] to -1.
    // The oxidizer may last only a minute: sink faster over the pad.
    if decision = "land_assisted" { set pdi_config["terminal_descent_rate"] to loss_config["assisted_descent_rate"]. }
    if decision = "land_assisted" and mission["phase"] = "vacuum_pdi" and mission:haskey("arrival_ut") {
        vacuum_quadratic_check(mission,mission["clearance"]).
    }
    return decision.
}

// Watches the thrust from the coast to the pitch-over. Not in time warp, where engines report nothing useful.
function vacuum_engine_watch {
    parameter mission.
    local loss is mission["loss"].
    if mission["flip_committed"] { return. }
    if warp > 0 { set loss["low_since"] to -1. return. }
    local measured is 0.
    for engine in mission["engines"] {
        if engine:ignition and not engine:flameout { set measured to measured+engine:availablethrust. }
    }
    set loss["measured"] to measured.
    if loss["reference"] <= 0 { set loss["reference"] to measured. return. }
    if not pdi_nerv_lost(measured,loss["reference"],loss["config"]) { set loss["low_since"] to -1. return. }
    if loss["low_since"] < 0 { set loss["low_since"] to time:seconds. }
    if time:seconds-loss["low_since"] < loss["config"]["confirm_time"] or loss["count"] >= 4 { return. }
    if mission["phase"] = "vacuum_abort_orbit" and vacuum_oxidizer_units() < 5 {
        // Still the way up: the oxidizer is gone, as planned. With oxidizer left another NERV has quit: decide again.
        flight_log_event("pdi_abort_thrust_change","thrust_before="+round(loss["reference"],1)+"|thrust_now="+round(measured,1)+
            "|oxidizer="+round(vacuum_oxidizer_units(),1)).
        set loss["count"] to loss["count"]+1.
        set loss["reference"] to measured.
        set loss["low_since"] to -1.
        vacuum_vehicle_update(mission).
        return.
    }
    vacuum_engine_loss(mission).
}

// One tick of the way back to orbit. Ends with the periapsis clear of the ground.
function vacuum_abort_tick {
    parameter mission, surface_up, available.
    local loss is mission["loss"].
    local loss_config is loss["config"].
    local level_velocity is vxcl(surface_up,ship:velocity:orbit).
    local command is pdi_abort_command(ship:altitude,ship:verticalspeed,level_velocity:mag,available,ship:body:mu,ship:body:radius,loss_config).
    local wanted is surface_up*command["up"]+level_velocity:normalized*command["forward"].
    local throttle_set is pdi_clamp(wanted:mag/max(0.001,available),0,1).
    if wanted:mag < 0.0001 { set wanted to level_velocity. }
    local error is vang(wanted,ship:facing:vector).
    // While the nose comes round, thrust with the nose up still slows the fall.
    if error > mission["config"]["quadratic_pointing_limit"] and
        (ship:verticalspeed > 0 or vang(surface_up,ship:facing:vector) > 45) { set throttle_set to 0. }
    set mission["desired_vs"] to command["wanted_speed"].
    set mission["telemetry"]["alignment_error"] to error.
    vacuum_command(mission,wanted,throttle_set).
    if time:seconds >= loss["next_state"] {
        set loss["next_state"] to time:seconds+loss_config["state_interval"].
        flight_log_event("pdi_abort_state","altitude="+round(ship:altitude,0)+"|clearance="+round(mission["clearance"],0)+
            "|vertical_speed="+round(ship:verticalspeed,1)+"|orbital_horizontal_speed="+round(level_velocity:mag,1)+
            "|periapsis="+round(ship:orbit:periapsis,0)+"|apoapsis="+round(ship:orbit:apoapsis,0)+"|error_deg="+round(error,1)+
            "|thrust_share="+mission["thrust_share"]+"|throttle="+round(dapthrottle,2)+"|mono="+round(ship:monopropellant,1)+"|oxidizer="+round(vacuum_oxidizer_units(),1)+"|lf="+round(ship:liquidfuel,1)).
    }
    if ship:orbit:periapsis >= pdi_abort_goal(ship:body:radius,loss_config) {
        flight_log_event("pdi_abort_complete","periapsis="+round(ship:orbit:periapsis,0)+"|apoapsis="+round(ship:orbit:apoapsis,0)+
            "|oxidizer="+round(vacuum_oxidizer_units(),1)+"|lf="+round(ship:liquidfuel,1)+"|mass="+round(ship:mass,2)).
        vacuum_stop(mission,false,"engine_lost_returned_to_orbit").
    }
}

// The state that the descent loop works on, with its window.
function pdi_mission_new {
    parameter site, terrain_altitude, landing_heading, landing_target_mode, first_text.
    local pdi_config is pdi_defaults().
    local nerv_engines is ship:partstitledpattern("LV-N").
    local fuel_parts is list().
    for part in ship:parts {
        local contains_fuel is false.
        for resource in part:resources { if resource:name = "LiquidFuel" { set contains_fuel to true. } }
        if contains_fuel { fuel_parts:add(part). }
    }
    local gui_ is pos_gui_new(500,20).
    pos_gui_title(gui_,"POSEIDON POWERED DESCENT").
    local display is gui_:addlabel(first_text).
    set display:style:wordwrap to true.
    pos_gui_label_style(display,13).
    local cancel is gui_:addbutton("Abort PDI / release controls").
    set cancel:style:margin:top to 6.
    local data is lex().
    for field in POS_LOG_PDI_FIELDS { data:add(field,0). }
    local mission is lex("config",pdi_config,"site",site,"altitude",terrain_altitude,"heading",landing_heading,"target_mode",landing_target_mode,
        "engines",nerv_engines,"fuel_parts",fuel_parts,"vehicle",pdi_vehicle_snapshot(nerv_engines,fuel_parts,pdi_config),
        "bounds",ship:bounds,"running",true,"cancel",false,"diverted",false,"flip_committed",false,
        "phase","vacuum_plan","reason","planning","solver_reason","not_started","guidance_state","not_started","telemetry",data,
        "distance",0,"clearance",0,"desired_vs",0,"stopping_distance",0,"pitch_target",90,
        "ground_commit_logged",false,"rcs_error_since",-1,
        "thrust_share",1,"pdi_ignition_ut",-1,"loss",lex("config",pdi_loss_config(),"count",0,"reference",0,"measured",0,
            "low_since",-1,"next_state",0,"rapiers",list()),
        "last_solution_ut",time:seconds,"command",lex(),"next_display",0,"gui",gui_,"display",display).
    set cancel:onclick to { set mission["cancel"] to true. }.
    gui_:show().
    return mission.
}

// A NERV quit during the ascent from an airless moon (reference_thrust: all NERVs before that, kN). The ascent
// hands over here: on to an orbit if one can be reached, otherwise down again where the craft is.
function pdi_take_over {
    parameter reference_thrust.
    if not (defined vacuum_landing_active) { global vacuum_landing_active is true. }
    else { set vacuum_landing_active to true. }
    local site is latlng(ship:geoposition:lat,ship:geoposition:lng).
    local mission is pdi_mission_new(site,site:terrainheight,90,"suborbital","Engine lost during the ascent").
    flight_log_set_vacuum_target(site,site:terrainheight,90).
    set mission["diverted"] to true.
    set mission["loss"]["reference"] to reference_thrust.
    set mission["loss"]["measured"] to mission["vehicle"]["thrust"].
    set mission["clearance"] to pdi_ground_clearance(mission["bounds"]).
    vacuum_phase(mission,"vacuum_emergency_brake","engine lost during the ascent").
    vacuum_engine_loss(mission).
    vacuum_descent(mission,lex("immediate",true,"taken_over",true,"solution",lex("valid",false),"ignition_ut",time:seconds,
        "clearance",mission["clearance"])).
}

function vacuum_descent {
    parameter mission, plan.
    local pdi_config is mission["config"].
    local ignition_ut is plan["ignition_ut"].
    set mission["telemetry"]["ignition_ut"] to ignition_ut.
    set mission["telemetry"]["predicted_clearance"] to plan["clearance"].
    local landing_target is pdi_live_target(mission["site"],mission["altitude"],pdi_config).
    local planned_solution is plan["solution"].
    local solution is planned_solution.
    local post_node_within_live_limits is false.
    // Re-converge against the actual post-node orbit: a finite burn does not
    // reproduce KSP's instantaneous maneuver prediction exactly.  A POS4
    // suborbital plan is already based on the live state and must ignite now.
    if not plan:haskey("immediate") {
        // Candidate planning is deliberately bounded for kOS responsiveness.
        // This one correction occurs only after the approved node has been
        // executed and has ample coast time, so retain the original solver
        // budget to avoid rejecting a sound plan at its 36-iteration cutoff.
        local planning_iterations is pdi_config["planning_iterations"].
        set pdi_config["planning_iterations"] to pdi_config["post_node_iterations"].
        // Keep the planned time between the ignition and the impact: on Gilly a deorbit burn that ends 0.05 m/s
        // short already comes down 44 s later.
        if plan:haskey("impact_ut") {
            local measured is pdi_live_state(pdi_frame()).
            local fall_time is pdi_time_to_radius(measured["r"],measured["v"],ship:body:radius+mission["altitude"],ship:body:mu).
            local shift is measured["ut"]+fall_time-plan["impact_ut"].
            local retimed is fall_time > 0 and abs(shift) > 5 and ignition_ut+shift > time:seconds+60.
            flight_log_event("pdi_ignition_retimed","applied="+retimed+"|shift_s="+round(shift,1)+
                "|planned_ut="+round(ignition_ut,1)+"|impact_ut="+round(measured["ut"]+fall_time,1)).
            if retimed {
                set ignition_ut to ignition_ut+shift.
                set mission["telemetry"]["ignition_ut"] to ignition_ut.
            }
        }
        pdi_planning_status("post-node","revalidating the actual post-burn trajectory").
        set solution to pdi_descent_solve(pdi_future_state(max(time:seconds+1,ignition_ut),ship:mass),landing_target,mission["vehicle"],pdi_config).
        set pdi_config["planning_iterations"] to planning_iterations.
        local post_node_position_error is -1.
        local post_node_velocity_error is -1.
        if solution:haskey("position_error") { set post_node_position_error to solution["position_error"]. }
        if solution:haskey("velocity_error") { set post_node_velocity_error to solution["velocity_error"]. }
        if solution["valid"] {
            set post_node_within_live_limits to post_node_position_error <= pdi_config["post_node_position_tolerance"] and
                post_node_velocity_error <= pdi_config["live_velocity_tolerance"].
        }
        // Convenient mode has no user-selected coordinates to preserve.  If
        // the measured post-node state cannot support the provisional site,
        // reselect the first reachable terrain intercept and solve it before
        // committing to the coast.  This preserves the mode's original
        // ability to pick a more suitable landing location after the node.
        if mission["target_mode"] = "convenient" and (not solution["valid"] or
            (not solution["converged"] and not post_node_within_live_limits)) {
            local alternate is pdi_suborbital_landing_site().
            if alternate["valid"] {
                local alternate_target is pdi_live_target(alternate["site"],alternate["altitude"],pdi_config).
                set pdi_config["planning_iterations"] to pdi_config["post_node_iterations"].
                local alternate_solution is pdi_solve(pdi_future_state(max(time:seconds+1,ignition_ut),ship:mass),alternate_target,mission["vehicle"],pdi_config).
                set pdi_config["planning_iterations"] to planning_iterations.
                local alternate_position_error is alternate_solution["position_error"].
                local alternate_velocity_error is alternate_solution["velocity_error"].
                local alternate_within_live_limits is alternate_solution["valid"] and
                    alternate_position_error <= pdi_config["post_node_position_tolerance"] and
                    alternate_velocity_error <= pdi_config["live_velocity_tolerance"].
                local alternate_prediction is pdi_predict_powered(pdi_future_state(max(time:seconds+1,ignition_ut),ship:mass),
                    mission["vehicle"],alternate_solution["tgo"],alternate_solution["command_throttle"],alternate_solution["lambda"],
                    alternate_solution["lambda_dot"],alternate_solution["jol"],pdi_config["predictor_steps"]*3).
                local alternate_clearance is -1.
                local alternate_validated is false.
                if alternate_prediction["valid"] {
                    set alternate_clearance to pdi_path_clearance(alternate_prediction["path"],max(time:seconds+1,ignition_ut),pdi_config).
                    local alternate_arrival is pdi_target_at(alternate_target,max(time:seconds+1,ignition_ut)+alternate_solution["tgo"]).
                    set alternate_validated to alternate_clearance >= pdi_config["terrain_margin"] and
                        (alternate_prediction["r"]-alternate_arrival["r"]):mag < 100 and
                        (alternate_prediction["v"]-alternate_arrival["v"]):mag < 2.
                }
                flight_log_event("pdi_convenient_post_node_candidate","valid="+alternate_solution["valid"]+
                    "|converged="+alternate_solution["converged"]+"|reason="+alternate_solution["reason"]+
                    "|position_error="+alternate_position_error+"|velocity_error="+alternate_velocity_error+
                    "|clearance="+alternate_clearance+"|validated="+alternate_validated+"|lat="+alternate["site"]:lat+
                    "|lng="+alternate["site"]:lng+"|altitude="+alternate["altitude"]).
                if alternate_solution["valid"] and alternate_validated and
                    (alternate_solution["converged"] or alternate_within_live_limits) {
                    local previous_site is mission["site"].
                    local previous_altitude is mission["altitude"].
                    set mission["site"] to alternate["site"].
                    set mission["altitude"] to alternate["altitude"].
                    // Keep the screened provisional site when the new pad is
                    // water, too steep, too rough, or unsampled.
                    local alternate_pad is vacuum_screen_pad(mission,false).
                    if not alternate_pad["valid"] {
                        set mission["site"] to previous_site.
                        set mission["altitude"] to previous_altitude.
                        flight_log_event("pdi_convenient_post_node_retarget_rejected","reason="+alternate_pad["reason"]+
                            "|slope="+round(alternate_pad["slope"],2)+"|roughness="+round(alternate_pad["roughness"],2)+
                            "|wet="+alternate_pad["wet"]).
                    } else {
                        set landing_target to alternate_target.
                        set solution to alternate_solution.
                        set post_node_position_error to alternate_position_error.
                        set post_node_velocity_error to alternate_velocity_error.
                        set post_node_within_live_limits to alternate_within_live_limits.
                        flight_log_set_vacuum_target(mission["site"],mission["altitude"],mission["heading"]).
                        flight_log_event("pdi_convenient_post_node_retarget","reason=provisional_site_unreachable|lat="+
                            mission["site"]:lat+"|lng="+mission["site"]:lng+"|altitude="+mission["altitude"]+
                            "|position_error="+post_node_position_error+"|velocity_error="+post_node_velocity_error).
                    }
                }
            }else{
                flight_log_event("pdi_convenient_post_node_retarget_unavailable","reason="+alternate["reason"]).
            }
        }
        flight_log_event("pdi_post_node_solution","valid="+solution["valid"]+"|converged="+solution["converged"]+
            "|reason="+solution["reason"]+"|iterations="+solution["iterations"]+"|position_error="+post_node_position_error+
            "|velocity_error="+post_node_velocity_error+"|within_live_limits="+post_node_within_live_limits+
            "|position_limit="+pdi_config["post_node_position_tolerance"]+"|budget="+pdi_config["post_node_iterations"]).
        if not solution["valid"] or (not solution["converged"] and not post_node_within_live_limits) {
            // A finite node burn can make the first revalidation miss its
            // numerical budget.  Keep the already reviewed, converged plan
            // for attitude preparation; never install an iteration-limit
            // result as a burn or steering command.
            flight_log_event("pdi_post_node_rejected","reason="+solution["reason"]+"|position_error="+
                post_node_position_error+"|velocity_error="+post_node_velocity_error).
            set solution to planned_solution.
        }
    }
    // The engine loss of an ascent has chosen its phase already and has no site or plan yet.
    if not plan:haskey("taken_over") {
        // Landing commit: the site about to be flown, including a suborbital
        // impact site that never had a deorbit burn. A repeated clear sample
        // for the site accepted before deorbit is reused.
        local commit_pad is vacuum_screen_pad(mission).
        if not commit_pad["valid"] { vacuum_stop(mission,false,commit_pad["reason"]). return. }
        vacuum_solver_telemetry(mission,solution).
        if solution["valid"] and (solution["converged"] or post_node_within_live_limits) and
            (plan:haskey("immediate") or time:seconds < ignition_ut-10) {
            vacuum_accept_solution(mission,solution,ignition_ut).
            set mission["pdi_internal"] to solution.
            set mission["telemetry"]["command_valid"] to true.
            set mission["telemetry"]["command_age"] to 0.
            vacuum_guidance_state(mission,"prepared","planned command accepted").
            if post_node_within_live_limits and not solution["converged"] {
                set mission["solver_reason"] to "post_node_command_within_live_limits".
                flight_log_event("pdi_post_node_fallback","reason=within_live_limits|position_error="+solution["position_error"]+
                    "|velocity_error="+solution["velocity_error"]+"|ignition_ut="+ignition_ut).
            }
            if plan:haskey("immediate") {
                vacuum_phase(mission,"vacuum_pdi","suborbital guided NERV powered descent").
                flight_log_event("pdi_ignition","planned_ut="+ignition_ut+"|actual_ut="+time:seconds+"|mode=suborbital").
            }else{ vacuum_phase(mission,"vacuum_coast","coast to predicted PDI ignition"). }
        }else{ vacuum_emergency(mission,"post_deorbit_solution_unavailable"). }
        if solution:haskey("law") {
            mission:add("arrival_ut",ignition_ut+solution["tgo"]).
            flight_log_event("pdi_quadratic_plan","ignition_ut="+ignition_ut+"|tgo="+round(solution["tgo"],1)+
                "|peak_throttle="+round(solution["command_throttle"],3)+"|elevation="+round(solution["prediction"]["elevation"],1)+
                "|position_error="+round(solution["position_error"],1)+"|velocity_error="+round(solution["velocity_error"],2)+
                "|mass="+round(ship:mass,2)+"|final_mass="+round(solution["prediction"]["mass"],2)).
        }
    }
    local next_guidance is ignition_ut.
    local coast_warp_phase is "aim".
    local coast_warp is lex().
    local next_vehicle is time:seconds.
    local next_terrain is time:seconds.
    local flip_since is -1.
    local landed_since is -1.
    local resting_since is -1.
    local still_since is -1.
    local least_drift is 1e9.
    local ignition_alignment_wait_logged is false.
    local emergency_thrust_held is false.
    local emergency_mode is "".
    local live_reset_pending is not plan:haskey("immediate").
    local next_guidance_reseed is ignition_ut.
    until not mission["running"] {
        if mission["cancel"] { vacuum_stop(mission,false,"pilot_cancelled"). return. }
        local now is time:seconds.
        local surface_up is ship:up:vector.
        local surface_velocity is ship:velocity:surface.
        local vertical_speed is vdot(surface_velocity,surface_up).
        local horizontal_speed is (surface_velocity-surface_up*vertical_speed):mag.
        local clearance is pdi_ground_clearance(mission["bounds"]).
        local gravity is ship:body:mu/(ship:body:radius+ship:altitude)^2.
        if now >= next_vehicle and not mission["flip_committed"] {
            vacuum_vehicle_update(mission).
            set next_vehicle to now+1.
        }
        engine_fault_test_tick(mission["pdi_ignition_ut"]).
        vacuum_engine_watch(mission).
        // The orbital speed carries part of the weight.
        local orbital_velocity is ship:velocity:orbit.
        local sink_acceleration is gravity-(orbital_velocity:mag^2-vdot(orbital_velocity,surface_up)^2)/
            (ship:body:radius+ship:altitude).
        local available is mission["vehicle"]["thrust"]/max(0.001,ship:mass).
        local vertical_reserve is max(0,available-gravity).
        set mission["stopping_distance"] to max(0,-vertical_speed)^2/max(0.02,2*vertical_reserve).
        set mission["telemetry"]["vertical_margin"] to available-gravity.
        set mission["telemetry"]["solution_age"] to max(0,now-mission["last_solution_ut"]).
        // Outside the explicit alignment phase this records upright error.
        // The translation controller may store a roll-aware Direction in the
        // DAP target, so do not assume that suffix is always a raw vector.
        set mission["telemetry"]["alignment_error"] to vang(ship:facing:vector,surface_up).
        if not mission["flip_committed"] and available < 0.01 and mission["loss"]["low_since"] < 0 {
            vacuum_stop(mission,false,"no_nerv_thrust_manual_control"). return.
        }
        if mission["phase"] = "vacuum_coast" {
            local command is mission["command"].
            // Track the tangent steering law at the current coast time.  The
            // previous implementation held the t=0 vector for the entire
            // coast, so the vessel could reach ignition pointing at a stale
            // direction while UPFG immediately requested a large reversal.
            local command_elapsed is max(0,now-command["ut"]).
            local thrust_direction is command["lambda"]+command["lambda_dot"]*(command_elapsed-command["jol"]).
            local coast_direction is pdi_to_raw(thrust_direction,pdi_frame()).
            vacuum_command(mission,coast_direction,0).
            // The burn starts minutes after the deorbit burn. The direction is inertial: aim, warp once, aim again.
            local coast_error is vang(coast_direction,ship:facing:vector).
            local coast_exit_ut is ignition_ut-30-pos_node_turn_time(coast_error+5).
            if coast_warp_phase = "aim" and coast_error < 1 and coast_exit_ut-now > 60 and
                ship:angularvel:mag*constant:radtodeg < 0.1 {
                set coast_warp to pos_warp_new(coast_exit_ut).
                set coast_warp_phase to "warp".
            }
            if coast_warp_phase = "warp" {
                set coast_warp["exit_ut"] to coast_exit_ut.
                if pos_warp_update(coast_warp) = "done" {
                    pos_warp_release(coast_warp).
                    set coast_warp_phase to "done".
                    flight_log_event("pdi_coast_warp","game_s="+round(now-coast_warp["start_ut"],1)+"|real_s="+round(coast_warp["real_s"],1)+
                        "|max_rate="+round(coast_warp["max_rate"])+"|error_deg="+round(coast_error,2)+
                        "|to_ignition="+round(ignition_ut-now,1)+"|clearance="+round(clearance)).
                }
            }
            if now >= ignition_ut {
                local ignition_alignment_error is vang(coast_direction,ship:facing:vector).
                if ignition_alignment_error > 8 {
                    if not ignition_alignment_wait_logged {
                        flight_log_event("pdi_ignition_alignment_wait","planned_ut="+ignition_ut+
                            "|actual_ut="+now+"|error_deg="+ignition_alignment_error).
                        set ignition_alignment_wait_logged to true.
                    }
                    // Nothing else watches the ground during the coast. The
                    // turn that counts is the one to a full vertical stop.
                    local escape_turn_s is pos_node_turn_time(vang(ship:facing:vector,surface_up)).
                    local wait_gate is pdi_ignition_wait_gate(clearance,vertical_speed,sink_acceleration,
                        vertical_reserve,escape_turn_s,pdi_config).
                    if wait_gate["divert"] {
                        flight_log_event("pdi_ignition_brake_gate","planned_ut="+ignition_ut+"|actual_ut="+now+
                            "|error_deg="+round(ignition_alignment_error,2)+"|clearance="+round(clearance,1)+
                            "|margin="+round(wait_gate["margin"],1)+"|turn_s="+round(escape_turn_s,1)+
                            "|turn_loss="+round(wait_gate["turn_loss"],1)+
                            "|stopping_height="+round(wait_gate["stopping_height"],1)+
                            "|vertical_speed="+round(vertical_speed,2)+"|horizontal_speed="+round(horizontal_speed,2)+
                            "|command=emergency_brake").
                        vacuum_emergency(mission,"ignition_alignment_brake_gate").
                    }
                }else {
                    if ignition_alignment_wait_logged {
                        flight_log_event("pdi_ignition_alignment_ready","actual_ut="+now+
                            "|delay="+(now-ignition_ut)+"|error_deg="+ignition_alignment_error).
                    }
                    vacuum_phase(mission,"vacuum_pdi","guided NERV powered descent").
                    flight_log_event("pdi_ignition","planned_ut="+ignition_ut+"|actual_ut="+now).
                    set mission["pdi_ignition_ut"] to now.
                    // Like the reference UPFG PDI implementation, the
                    // pre-converged command gets us lit and pointed, but the
                    // live corrector starts from the measured ignition state.
                    // Retain the accepted command until a replacement passes
                    // predictor validation.
                    if live_reset_pending {
                        local ignition_frame is pdi_frame().
                        local ignition_state is pdi_live_state(ignition_frame).
                        set landing_target to pdi_live_target(mission["site"],mission["altitude"],pdi_config).
                        set mission["pdi_internal"] to pdi_seed(ignition_state,landing_target,mission["vehicle"],pdi_config).
                        set live_reset_pending to false.
                        set next_guidance_reseed to now+pdi_config["guidance_reseed_interval"].
                        flight_log_event("pdi_live_reset","reason=measured_ignition_state|planned_ut="+ignition_ut+
                            "|actual_ut="+now+"|planned_node_dv="+mission["telemetry"]["node_dv"]).
                    }
                }
            }
        }
        if mission["phase"] = "vacuum_pdi" {
            local target_offset is mission["site"]:altitudeposition(mission["altitude"])-ship:position.
            local range_to_tgt is (target_offset-surface_up*vdot(target_offset,surface_up)):mag.
            // Position, velocity and altitude establish terminal capture.
            // Attitude is acquired under continuous terminal control in a
            // separate phase; requiring it here can strand a valid tangent
            // descent until its last command expires.
            if clearance < pdi_config["handover_altitude"]+pdi_config["handover_altitude_margin"] and
                range_to_tgt < pdi_config["handover_distance"] and
                surface_velocity:mag < pdi_config["handover_speed"] and
                horizontal_speed < pdi_handover_drift(gravity,horizontal_speed,least_drift,
                    choose mission["arrival_ut"]-now if mission:haskey("arrival_ut") else 0,pdi_config) {
                flight_log_event("pdi_terminal_capture","clearance="+clearance+"|distance="+range_to_tgt+
                    "|horizontal_speed="+horizontal_speed+"|vertical_speed="+vertical_speed+
                    "|facing_up_error="+vang(ship:facing:vector,surface_up)).
                vacuum_phase(mission,"vacuum_terminal_align","terminal position and velocity capture").
                gear on. brakes on.
            }else if mission:haskey("arrival_ut") {
                set least_drift to min(least_drift,horizontal_speed).
                if now >= next_guidance {
                    vacuum_quadratic_check(mission,clearance).
                    set next_guidance to time:seconds+pdi_config["quadratic_check_interval"].
                }
            }else if now >= next_guidance {
                local frame is pdi_frame().
                local state is pdi_live_state(frame).
                set landing_target to pdi_live_target(mission["site"],mission["altitude"],pdi_config).
                // Rebase and iterate the UPFG state against the measured
                // vehicle, as in Dondi's live landing loop.  The pre-node
                // command remains the seed, while each update corrects for
                // finite node-burn timing, mass flow and state drift.
                local internal is mission["pdi_internal"].
                pdi_rebase(internal,state).
                local live_iteration is 0.
                until live_iteration >= pdi_config["live_iterations"] or not internal["valid"] {
                    pdi_iterate(state,landing_target,mission["vehicle"],internal,pdi_config).
                    set live_iteration to live_iteration+1.
                }
                set mission["pdi_internal"] to internal.
                local accepted_command is mission["command"].
                local candidate_command is accepted_command.
                if internal["valid"] {
                    // Do not install a partially converged tangent law before
                    // the measured-state prediction agrees with the landing
                    // target.  Flight 59 overwrote its safe planned command
                    // with an unvalidated one, then waited unpowered while
                    // trying to recover it.
                    set candidate_command to vacuum_solution_command(internal,state["ut"]).
                }
                // UPFG's linear tangent law is one continuous burn. Validate
                // a candidate using measured mass/state before replacing the
                // command currently driving the engines.
                local prediction is pdi_command_predict(state,mission["vehicle"],candidate_command,pdi_config["predictor_steps"]*2).
                local acceptable is internal["valid"] and prediction["valid"].
                local position_error is 1e9.
                local velocity_error is 1e9.
                if acceptable {
                    local arrival is pdi_target_at(landing_target,state["ut"]+candidate_command["tgo"]-(state["ut"]-candidate_command["ut"])).
                    set position_error to (prediction["r"]-arrival["r"]):mag.
                    set velocity_error to (prediction["v"]-arrival["v"]):mag.
                    set acceptable to position_error < pdi_config["live_position_tolerance"] and velocity_error < pdi_config["live_velocity_tolerance"].
                    set mission["telemetry"]["position_error"] to position_error.
                    set mission["telemetry"]["velocity_error"] to velocity_error.
                    set mission["telemetry"]["predicted_final_mass"] to prediction["mass"].
                    set mission["telemetry"]["iterations"] to internal["iterations"].
                }
                set mission["telemetry"]["valid"] to acceptable.
                set mission["telemetry"]["converged"] to acceptable.
                set mission["telemetry"]["command_valid"] to acceptable.
                if acceptable {
                    vacuum_accept_solution(mission,internal,state["ut"]).
                    set mission["solver_reason"] to "command_validated".
                    vacuum_guidance_state(mission,"validated","position_error="+position_error+"|velocity_error="+velocity_error).
                }else{
                    set mission["telemetry"]["guidance_failures"] to mission["telemetry"]["guidance_failures"]+1.
                    if internal["valid"] { set mission["solver_reason"] to "command_validation_failed". }
                    else { set mission["solver_reason"] to internal["reason"]. }
                    vacuum_guidance_state(mission,"holding_last_valid_command","reason="+mission["solver_reason"]+
                        "|position_error="+position_error+"|velocity_error="+velocity_error).
                }
                if acceptable and now >= next_terrain {
                    local terrain_scan_started is time:seconds.
                    local predicted_clearance is pdi_path_clearance(prediction["path"],state["ut"],pdi_config,pdi_config["live_terrain_samples"]).
                    set mission["telemetry"]["predicted_clearance"] to predicted_clearance.
                    if predicted_clearance < pdi_config["terrain_margin"] { set acceptable to false. vacuum_emergency(mission,"predicted_terrain_conflict"). }
                    local terrain_scan_duration is time:seconds-terrain_scan_started.
                    if terrain_scan_duration > pdi_config["guidance_interval"] {
                        flight_log_event("pdi_terrain_scan_slow","duration="+terrain_scan_duration+"|samples="+pdi_config["live_terrain_samples"]+"|clearance="+predicted_clearance).
                    }
                    set next_terrain to time:seconds+2.
                }
                // Record the completed validation time.  The former state
                // timestamp could be several seconds old after terrain API
                // calls, falsely tripping stale guidance immediately after
                // ignition even though the command had validated correctly.
                if acceptable { set mission["last_solution_ut"] to time:seconds. }
                // A full pdi_suborbital_plan can take tens of real-time
                // seconds in kOS.  Never invoke it here: retain thrust on the
                // last accepted command, re-seed cheaply from navigation, and
                // reserve the braking fallback for when that command expires
                // or the remaining distance is no longer adequate.
                if not internal["valid"] and now >= next_guidance_reseed {
                    local failed_reason is internal["reason"].
                    set mission["pdi_internal"] to pdi_seed(state,landing_target,mission["vehicle"],pdi_config).
                    set next_guidance_reseed to now+pdi_config["guidance_reseed_interval"].
                    flight_log_event("pdi_live_reseed","reason="+failed_reason+"|command_age="+
                        (now-accepted_command["ut"])+"|failures="+mission["telemetry"]["guidance_failures"]).
                    vacuum_guidance_state(mission,"reseeded","reason="+failed_reason).
                }
                local command_remaining is accepted_command["tgo"]-(now-accepted_command["ut"]).
                // Clearance is a vertical quantity.  Comparing it with a
                // stopping distance made from total surface speed treats the
                // planned horizontal braking as downward motion and can trip
                // the fallback on the first live iteration after ignition.
                // The vertical stopping distance is already refreshed from
                // measured vertical speed above.
                local brake_distance is mission["stopping_distance"].
                if command_remaining <= 0 {
                    vacuum_emergency(mission,"last_valid_command_expired").
                }else if not acceptable and clearance <= brake_distance+pdi_config["guidance_fallback_margin"] {
                    flight_log_event("pdi_guidance_brake_gate","clearance="+clearance+"|vertical_stopping_distance="+
                        brake_distance+"|horizontal_speed="+horizontal_speed+"|command_remaining="+command_remaining).
                    vacuum_emergency(mission,"guidance_recovery_brake_gate").
                }
                set next_guidance to time:seconds+pdi_config["guidance_interval"].
            }
            if mission["phase"] = "vacuum_pdi" and mission:haskey("arrival_ut") {
                vacuum_quadratic_command(mission).
            }else if mission["phase"] = "vacuum_pdi" {
                local command is mission["command"].
                local elapsed is time:seconds-command["ut"].
                set mission["telemetry"]["command_age"] to max(0,elapsed).
                local thrust_direction is command["lambda"]+command["lambda_dot"]*(elapsed-command["jol"]).
                vacuum_command(mission,pdi_to_raw(thrust_direction,pdi_frame()),command["throttle"]).
            }
        }
        if mission["phase"] = "vacuum_abort_orbit" {
            vacuum_abort_tick(mission,surface_up,available).
            if not mission["running"] { return. }
        }
        if mission["phase"] = "vacuum_emergency_brake" {
            local emergency is pdi_emergency_command(surface_up,surface_velocity,sink_acceleration,gravity,
                available,clearance,POS_NODE_SLEW["rate"],pdi_config).
            local acceleration is emergency["acceleration"].
            // Falling freely towards the wanted sink: wait with the nose up.
            local emergency_steering is acceleration.
            if emergency_steering:mag < 0.0001 { set emergency_steering to surface_up. }
            local emergency_error is vang(ship:facing:vector,emergency_steering).
            local emergency_throttle is pdi_emergency_throttle(emergency,available,ship:facing:vector,surface_up,pdi_config).
            set mission["telemetry"]["alignment_error"] to emergency_error.
            set mission["desired_vs"] to emergency["desired_vs"].
            if emergency["mode"] <> emergency_mode {
                set emergency_mode to emergency["mode"].
                flight_log_event("pdi_emergency_mode","mode="+emergency_mode+"|clearance="+round(clearance,1)+
                    "|stopping_margin="+round(clearance-mission["stopping_distance"],1)+
                    "|vertical_speed="+round(vertical_speed,2)+"|desired_vs="+round(emergency["desired_vs"],2)+
                    "|horizontal_speed="+round(horizontal_speed,2)+"|carried_gravity="+round(sink_acceleration,3)+
                    "|available="+round(available,3)+"|throttle="+round(emergency_throttle,3)+
                    "|error_deg="+round(emergency_error,2)+"|lf="+round(ship:liquidfuel,1)).
            }
            // Held back by the attitude, not by a command without thrust.
            local thrust_held is emergency_throttle = 0 and emergency["vertical"] > 0.
            if thrust_held <> emergency_thrust_held {
                set emergency_thrust_held to thrust_held.
                flight_log_event("pdi_emergency_thrust","held="+emergency_thrust_held+"|error_deg="+round(emergency_error,2)+
                    "|throttle="+round(emergency_throttle,3)+"|clearance="+round(clearance,1)+
                    "|vertical_speed="+round(vertical_speed,2)).
            }
            vacuum_command(mission,emergency_steering,emergency_throttle).
            if pdi_emergency_handover(clearance,horizontal_speed,vertical_speed,pdi_config) {
                // Not the ground below but the spot where the drift ends, or the craft would fly back to it.
                local drift is surface_velocity-surface_up*vertical_speed.
                local stopping_room is pdi_drift_stop(drift:mag,gravity,pdi_config).
                set mission["site"] to ship:body:geopositionof(ship:position+drift:normalized*stopping_room).
                set mission["altitude"] to mission["site"]:terrainheight.
                local emergency_pad is vacuum_screen_pad(mission).
                // Stopping here would cut the engines some hundred metres up. A
                // slow landing on a bad pad is the better end of an emergency.
                if not emergency_pad["valid"] {
                    flight_log_event("pdi_emergency_pad_rejected","reason="+emergency_pad["reason"]+
                        "|slope="+round(emergency_pad["slope"],2)+"|roughness="+round(emergency_pad["roughness"],2)+
                        "|clearance="+round(clearance,1)+"|action=land_anyway").
                }
                flight_log_set_vacuum_target(mission["site"],mission["altitude"],mission["heading"]).
                flight_log_event("pdi_emergency_site","reason="+mission["reason"]+"|lat="+mission["site"]:lat+"|lng="+mission["site"]:lng).
                vacuum_phase(mission,"vacuum_translate","emergency landing at current site").
            }
        }
        if mission["phase"] = "vacuum_terminal_align" {
            gear on. brakes on.
            // Acquire one invariant attitude before asking the terminal
            // position loop to translate.  Chasing its changing lateral
            // vector here can prevent alignment from ever completing.
            set mission["desired_vs"] to -2.
            local vertical_command is pdi_clamp(gravity+(mission["desired_vs"]-vertical_speed)*0.9,0,available).
            local alignment_error is vang(ship:facing:vector,surface_up).
            set mission["telemetry"]["alignment_error"] to alignment_error.
            set mission["telemetry"]["saturated"] to vertical_command >= available.
            local terminal_throttle is pdi_terminal_aligned_throttle(vertical_command/max(0.001,available),alignment_error,pdi_config).
            vacuum_command(mission,surface_up,terminal_throttle).
            if alignment_error <= pdi_config["handover_alignment_error"] and ship:angularvel:mag*constant:radtodeg < 2 {
                flight_log_event("pdi_terminal_alignment_ready","error_deg="+alignment_error+
                    "|angular_rate_deg_s="+ship:angularvel:mag*constant:radtodeg+"|clearance="+clearance+
                    "|horizontal_speed="+horizontal_speed+"|vertical_speed="+vertical_speed).
                vacuum_phase(mission,"vacuum_translate","terminal thrust alignment acquired").
            }
        }
        if mission["phase"] = "vacuum_translate" {
            gear on. brakes on.
            local offset is mission["site"]:altitudeposition(mission["altitude"])-ship:position.
            local terminal_command is pdi_terminal_command(offset,surface_velocity,surface_up,clearance,gravity,available,pdi_config).
            set mission["desired_vs"] to terminal_command["desired_vs"].
            set mission["telemetry"]["saturated"] to terminal_command["saturated"].
            set mission["telemetry"]["terminal_hold_height"] to terminal_command["hold_height"].
            set mission["telemetry"]["terminal_descent_committed"] to terminal_command["descent_committed"].
            local thrust_command is terminal_command["acceleration"].
            local steering_command is thrust_command.
            if steering_command:mag < 0.01 { set steering_command to surface_up. }
            local alignment_error is vang(ship:facing:vector,steering_command).
            set mission["telemetry"]["alignment_error"] to alignment_error.
            local terminal_throttle is pdi_terminal_aligned_throttle(thrust_command:mag/max(0.001,available),alignment_error,pdi_config).
            vacuum_command(mission,steering_command,terminal_throttle).
            // Establish wheel heading and roll before committing engine cutoff.
            if thrust_command:mag > 0.01 {
                local wheel_top is heading(mission["heading"],0):vector*-1.
                set dap["vector"]["targetVector"] to lookdirup(thrust_command:normalized,wheel_top).
            }
            local ready is pdi_flip_gate(clearance,horizontal_speed,vertical_speed,terminal_command["distance"],
                vang(ship:facing:vector,surface_up),ship:angularvel:mag*constant:radtodeg,ship:status = "LANDED",pdi_config).
            local ground_commit is pdi_ground_commit_gate(clearance,horizontal_speed,vertical_speed,terminal_command["distance"],
                ship:angularvel:mag*constant:radtodeg,pdi_config).
            if ground_commit and not mission["ground_commit_logged"] {
                set mission["ground_commit_logged"] to true.
                flight_log_event("pdi_ground_commit","clearance="+clearance+"|horizontal_speed="+horizontal_speed+
                    "|vertical_speed="+vertical_speed+"|distance="+terminal_command["distance"]+
                    "|angular_rate="+ship:angularvel:mag*constant:radtodeg).
            }
            if ground_commit { set ready to true. }
            set mission["telemetry"]["flip_ready"] to ready.
            if ground_commit { set flip_since to now-pdi_config["flip_stable_time"]. }
            else if ready { if flip_since < 0 { set flip_since to now. } }
            else { set flip_since to -1. }
            if flip_since >= 0 and now-flip_since >= pdi_config["flip_stable_time"] {
                set mission["flip_committed"] to true.
                set mission["pitch_target"] to pitch_for().
                set dapthrottle to 0.
                nervsoff().
                vacuum_assist_stop(mission).
                vacuum_phase(mission,"vacuum_pitch_over","engines off; pitch onto wheels").
                flight_log_event("pdi_flip_commit","clearance="+clearance+"|horizontal_speed="+horizontal_speed+
                    "|vertical_speed="+vertical_speed+"|tail_contact="+(ship:status = "LANDED")+"|pitch="+pitch_for()).
            }
        }
        if mission["phase"] = "vacuum_pitch_over" {
            // Latched cutoff: no solver or protection may re-ignite during tip.
            set dapthrottle to 0.
            nervsoff().
            gear on. brakes on.
            set mission["pitch_target"] to changeRate(mission["pitch_target"],pdi_config["gear_pitch"],min(0.1,max(0.01,dap["dt"])),pdi_config["flip_pitch_rate"]).
            set dap["vector"]["targetVector"] to heading(mission["heading"],mission["pitch_target"],0):vector.
            vacuum_rcs(mission,vang(dap["vector"]["targetVector"],ship:facing:vector)).
            local settled is ship:status = "LANDED" and surface_velocity:mag < 0.8 and clearance < 1.5 and
                abs(pitch_for()-pdi_config["gear_pitch"]) < pdi_config["landed_pitch_tolerance"] and abs(roll_for()) < 8.
            if settled { if landed_since < 0 { set landed_since to now. } }
            else { set landed_since to -1. }
            // A craft with much fuel in the tail rests on it: 18.6 degrees nose up at 60 t (flight 838). It stands
            // as safely as on its nose wheel and lifts off from there.
            if ship:status = "LANDED" and surface_velocity:mag < 0.3 and abs(roll_for()) < 8 and pitch_for() < 30 and
                ship:angularvel:mag*constant:radtodeg < 0.5 {
                if resting_since < 0 { set resting_since to now. }
            }else { set resting_since to -1. }
            // Come to rest any other way, the program is over too.
            if ship:status = "LANDED" and surface_velocity:mag < 0.1 {
                if still_since < 0 { set still_since to now. }
                if now-still_since >= pdi_config["resting_time"]*4 { vacuum_stop(mission,false,"at_rest_not_on_the_wheels"). return. }
            }else { set still_since to -1. }
            local tail_down is not settled and resting_since >= 0 and now-resting_since >= pdi_config["resting_time"].
            if tail_down or (landed_since >= 0 and now-landed_since >= pdi_config["landed_dwell"]) {
                vacuum_tick(mission).
                local success is not mission["diverted"].
                local reason is "gear_touchdown".
                if not success { set reason to "emergency_site_touchdown". }
                flight_log_event("pdi_pitchdown_complete","pitch="+pitch_for()+"|roll="+roll_for()+
                    "|tail_down="+tail_down+"|surface_speed="+surface_velocity:mag+"|target_distance="+mission["distance"]+"|controls=released").
                vacuum_stop(mission,success,reason).
                return.
            }
        }
        vacuum_tick(mission).
        wait 0.
    }
}
