RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_dialogs.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").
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
    flight_log_event("pdi_phase","phase="+phase+"|reason="+reason).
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

function vacuum_command {
    parameter mission, thrust_direction, throttle_set.
    if thrust_direction:mag < 0.0001 { set thrust_direction to ship:up:vector. }
    set thrust_direction to thrust_direction:normalized.
    set dap["vector"]["targetVector"] to thrust_direction.
    set dapthrottle to pdi_clamp(throttle_set,0,1).
    if mission["flip_committed"] { set dapthrottle to 0. }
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
    rapiersoff().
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
    if purpose = "deorbit" { set completion_dv to min(completion_dv,pdi_config["deorbit_completion_dv"]). }
    local fingerprint is vacuum_node_fingerprint(maneuver).
    vacuum_phase(mission,"vacuum_node_coast",purpose).
    vacuum_command(mission,maneuver:deltav,0).
    until maneuver:eta <= duration/2+60 {
        if mission["cancel"] or not vacuum_node_matches(fingerprint) {
            local coast_exit_reason is "node_changed".
            if mission["cancel"] { set coast_exit_reason to "pilot_cancelled". }
            local abort_warp is warp.
            set warp to 0.
            flight_log_event("pdi_node_coast_exit","purpose="+purpose+"|reason="+coast_exit_reason+
                "|warp_before="+abort_warp+"|eta="+maneuver:eta).
            return false.
        }
        if maneuver:eta > duration/2+90 { warpto(maneuver:time-duration/2-60). }
        vacuum_tick(mission).
        wait 0.
    }
    local coast_warp is warp.
    set warp to 0.
    flight_log_event("pdi_node_coast_exit","purpose="+purpose+"|reason=alignment_ready|warp_before="+
        coast_warp+"|eta="+maneuver:eta).
    local alignment_deadline is min(time:seconds+40,maneuver:time-duration/2).
    until vang(maneuver:deltav,ship:facing:vector) < 2 {
        if mission["cancel"] or time:seconds >= alignment_deadline { return false. }
        vacuum_command(mission,maneuver:deltav,0).
        vacuum_tick(mission).
        wait 0.
    }
    until maneuver:eta <= duration/2 {
        if mission["cancel"] or not vacuum_node_matches(fingerprint) { return false. }
        vacuum_command(mission,maneuver:deltav,0).
        vacuum_tick(mission).
        wait 0.
    }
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
        pdi_planning_status("post-node","revalidating the actual post-burn trajectory").
        set solution to pdi_solve(pdi_future_state(max(time:seconds+1,ignition_ut),ship:mass),landing_target,mission["vehicle"],pdi_config).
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
    local next_guidance is ignition_ut.
    local next_vehicle is time:seconds.
    local next_terrain is time:seconds.
    local flip_since is -1.
    local landed_since is -1.
    local ignition_alignment_wait_logged is false.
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
            set mission["vehicle"] to pdi_vehicle_snapshot(mission["engines"],mission["fuel_parts"],pdi_config).
            set next_vehicle to now+1.
        }
        local available is mission["vehicle"]["thrust"]/max(0.001,ship:mass).
        local vertical_reserve is max(0,available-gravity).
        set mission["stopping_distance"] to max(0,-vertical_speed)^2/max(0.02,2*vertical_reserve).
        set mission["telemetry"]["vertical_margin"] to available-gravity.
        set mission["telemetry"]["solution_age"] to max(0,now-mission["last_solution_ut"]).
        // Outside the explicit alignment phase this records upright error.
        // The translation controller may store a roll-aware Direction in the
        // DAP target, so do not assume that suffix is always a raw vector.
        set mission["telemetry"]["alignment_error"] to vang(ship:facing:vector,surface_up).
        if not mission["flip_committed"] and available < 0.01 {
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
            if now >= ignition_ut {
                local ignition_alignment_error is vang(coast_direction,ship:facing:vector).
                if ignition_alignment_error > 8 {
                    if not ignition_alignment_wait_logged {
                        flight_log_event("pdi_ignition_alignment_wait","planned_ut="+ignition_ut+
                            "|actual_ut="+now+"|error_deg="+ignition_alignment_error).
                        set ignition_alignment_wait_logged to true.
                    }
                }else {
                    if ignition_alignment_wait_logged {
                        flight_log_event("pdi_ignition_alignment_ready","actual_ut="+now+
                            "|delay="+(now-ignition_ut)+"|error_deg="+ignition_alignment_error).
                    }
                    vacuum_phase(mission,"vacuum_pdi","guided NERV powered descent").
                    flight_log_event("pdi_ignition","planned_ut="+ignition_ut+"|actual_ut="+now).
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
                horizontal_speed < pdi_config["handover_horizontal_speed"] {
                flight_log_event("pdi_terminal_capture","clearance="+clearance+"|distance="+range_to_tgt+
                    "|horizontal_speed="+horizontal_speed+"|vertical_speed="+vertical_speed+
                    "|facing_up_error="+vang(ship:facing:vector,surface_up)).
                vacuum_phase(mission,"vacuum_terminal_align","terminal position and velocity capture").
                gear on. brakes on.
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
            if mission["phase"] = "vacuum_pdi" {
                local command is mission["command"].
                local elapsed is time:seconds-command["ut"].
                set mission["telemetry"]["command_age"] to max(0,elapsed).
                local thrust_direction is command["lambda"]+command["lambda_dot"]*(elapsed-command["jol"]).
                vacuum_command(mission,pdi_to_raw(thrust_direction,pdi_frame()),command["throttle"]).
            }
        }
        if mission["phase"] = "vacuum_emergency_brake" {
            local requested is surface_up*(gravity+max(0,-vertical_speed)*0.8)-(surface_velocity-surface_up*vertical_speed)*0.25.
            local acceleration is pdi_vertical_priority(surface_up,requested,available,70).
            vacuum_command(mission,acceleration,acceleration:mag/max(0.001,available)).
            if horizontal_speed < 20 and abs(vertical_speed) < 10 {
                set mission["site"] to latlng(ship:geoposition:lat,ship:geoposition:lng).
                set mission["altitude"] to mission["site"]:terrainheight.
                local emergency_pad is vacuum_screen_pad(mission).
                if not emergency_pad["valid"] { vacuum_stop(mission,false,emergency_pad["reason"]). return. }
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
            local settled is ship:status = "LANDED" and surface_velocity:mag < 0.8 and clearance < 1.5 and
                abs(pitch_for()-pdi_config["gear_pitch"]) < pdi_config["landed_pitch_tolerance"] and abs(roll_for()) < 8.
            if settled { if landed_since < 0 { set landed_since to now. } }
            else { set landed_since to -1. }
            if landed_since >= 0 and now-landed_since >= pdi_config["landed_dwell"] {
                vacuum_tick(mission).
                local success is not mission["diverted"].
                local reason is "gear_touchdown".
                if not success { set reason to "emergency_site_touchdown". }
                flight_log_event("pdi_pitchdown_complete","pitch="+pitch_for()+"|roll="+roll_for()+
                    "|surface_speed="+surface_velocity:mag+"|target_distance="+mission["distance"]+"|controls=released").
                vacuum_stop(mission,success,reason).
                return.
            }
        }
        vacuum_tick(mission).
        wait 0.
    }
}
