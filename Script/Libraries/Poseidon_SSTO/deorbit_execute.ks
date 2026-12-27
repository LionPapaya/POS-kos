// Caller loads lib_vacstr, selects NERV, and grants exclusive control ownership.
// No staging or engine selection. The coast is the shared pos_node_coast; the
// admission checks, guards and burn here are the deorbit's own. Failed nodes
// remain available for review.
function deorbit_execute_mode {
    if not (defined Reentry_mode) { return "unknown". }
    if Reentry_mode = "auto" { return "auto". }
    if Reentry_mode = "ex" { return "Ex". }
    if Reentry_mode = "man" { return "Man". }
    return "unknown".
}
function deorbit_execute_guard {
    parameter sample.
    if sample["cancelled"] { return "cancelled". }
    if not sample["owned"] { return "node_lost". }
    if sample["edited"] { return "node_edited". }
    if sample["available"] <= 0 { return "no_thrust". }
    if sample["fuel"] <= 0 { return "fuel_exhausted". }
    if sample["elapsed"] > sample["deadline"] { return "timeout". }
    if sample["burning"] and sample["stalled"] > 5 { return "no_progress". }
    if sample["burning"] and sample["unpowered"] > 2 { return "lost_thrust". }
    return "".
}

// Every way the pilot or another program can take the deorbit away.
function deorbit_execute_cancelled {
    parameter initial_step.
    if defined abort_flag { if abort_flag { return true. } }
    if defined running { if not running { return true. } }
    if defined step { if step <> initial_step { return true. } }
    if defined dap { if dap["dap_mode"] <> "auto" { return true. } }
    return false.
}

function deorbit_execute {
    parameter maneuver.
    lock throttle to 0.
    set warp to 0.
    set ship:control:pilotmainthrottle to 0.
    local remaining_dv is -1.
    local reason is "node_lost".
    local owned is false.
    if hasnode { set owned to nextnode = maneuver. }
    if not owned {
        flight_log_event("deorbit_execute_return","success=false|reason=node_lost|remaining_dv=-1|burn_seen=false|mode="+deorbit_execute_mode()).
        return lex("success",false,"reason",reason,"remaining_dv",remaining_dv,"burn_seen",false).
    }
    set remaining_dv to maneuver:deltav:mag.
    local node_ut is maneuver:time.
    local node_prograde is maneuver:prograde.
    local node_normal is maneuver:normal.
    local node_radial is maneuver:radialout.
    local started_ut is time:seconds.
    local steering_vector is maneuver:deltav.
    local initial_step is "".
    if defined step { set initial_step to step. }
    local half_time is 0.
    local duration is 0.
    set reason to "".
    if ship:availablethrust <= 0 or ship_isp() <= 0 { set reason to "no_thrust". }
    if reason = "" {
        // half_burn_time uses maxThrust; these are the lit, thrust-limited engines.
        set half_time to calculate_burn_time(remaining_dv/2,ship_isp(),ship:availablethrust).
        set duration to calculate_burn_time(remaining_dv,ship_isp(),ship:availablethrust).
        // First failed admission sticks. A later fuel check must not hide it.
        if reason = "" and (duration <= 0 or duration > 600) { set reason to "invalid_duration". }
        if reason = "" and maneuver:eta > 86400 { set reason to "excessive_coast". }
        if reason = "" and maneuver:eta < half_time+10 { set reason to "insufficient_lead_time". }
        // NERV consumes LF only; resource mass is 0.005 tonnes per unit.
        if reason = "" {
            local required_fuel is ship:availablethrust/(ship_isp()*constant:g0)*duration/0.005.
            if ship:liquidfuel < required_fuel*1.02 { set reason to "insufficient_fuel". }
        }
    }
    local evidence is lex("phase","aligning","next_sample",0,"remaining_dv",remaining_dv,"burn_seen",false).
    local next_ui_real is 0.
    local burning is false.
    local burn_started is -1.
    local progress_ut is time:seconds.
    local best_dv is remaining_dv.
    local powered_ut is time:seconds.
    local burn_command is 0.
    // Room for one engine of two and a reduced throttle.
    local deadline is maneuver:eta+duration*5+60.
    local thrust_seen is ship:availablethrust.
    flight_log_event("deorbit_execute_start","dv="+remaining_dv+"|half_burn_s="+half_time+"|duration_s="+duration+"|mode="+deorbit_execute_mode()).
    // UI work never owns flight controls. Keep orbital waiting visible.
    local refresh_ui is {
        if defined Lastest_status {
            set Lastest_status to "Deorbit ETA "+round(maneuver:eta,1)+" s; remaining "+round(remaining_dv,1)+" m/s".
        }
        update_readouts().
        update_reentry_gui().
        flight_log_tick("reentry","Deorbit",evidence["phase"]).
        // Real time: under warp a game second passes in every loop.
        set next_ui_real to kuniverse:realtime+1.
    }.
    if reason = "" {
        local coast_guard is {
            return deorbit_execute_guard(lex("cancelled",deorbit_execute_cancelled(initial_step),"owned",true,"edited",false,
                "available",ship:availablethrust,"fuel",ship:liquidfuel,"elapsed",time:seconds-started_ut,
                "deadline",deadline,"burning",false,"stalled",0,"unpowered",0)).
        }.
        local coast_tick is {
            parameter coast_phase, pointing_error.
            flight_log_maneuver_observe(maneuver,half_time,evidence,true).
            if kuniverse:realtime >= next_ui_real { refresh_ui:call(). }
        }.
        local coast is pos_node_coast(maneuver,half_time,lex("guard",coast_guard,"tick",coast_tick,
            "burn_s",duration,"title","Deorbit burn")).
        set reason to coast["reason"].
        if reason = "pilot_abort" { set reason to "cancelled". }
        if coast["ok"] {
            set burning to true.
            set burn_started to time:seconds.
            set progress_ut to time:seconds.
            set powered_ut to time:seconds.
            lock steering to steering_vector.
        }
    }
    until reason <> "" {
        set owned to false.
        if hasnode { set owned to nextnode = maneuver. }
        local cancelled is deorbit_execute_cancelled(initial_step).
        local edited is false.
        if owned {
            set edited to abs(maneuver:time-node_ut) > 0.01 or abs(maneuver:prograde-node_prograde) > 0.01 or
                abs(maneuver:normal-node_normal) > 0.01 or abs(maneuver:radialout-node_radial) > 0.01.
        }
        set reason to deorbit_execute_guard(lex("cancelled",cancelled,"owned",owned,"edited",edited,
            "available",ship:availablethrust,"fuel",ship:liquidfuel,"elapsed",time:seconds-started_ut,
            "deadline",deadline,"burning",burning,"stalled",time:seconds-progress_ut,"unpowered",time:seconds-powered_ut)).
        if reason = "" {
            set remaining_dv to maneuver:deltav:mag.
            set steering_vector to maneuver:deltav.
            if remaining_dv <= 0.2 { set reason to "complete". }
            else {
                local alignment_error is vang(ship:facing:vector,maneuver:deltav).
                set burn_command to 0.
                if warp > 0 { set warp to 0. }
                if alignment_error > 10 { set reason to "alignment_lost". }
                else { set burn_command to min(1,remaining_dv*ship:mass/ship:availablethrust/0.5)*pos_node_thrust_share(alignment_error). }
                set thrust_seen to pos_node_watch_thrust(thrust_seen,remaining_dv).
                if remaining_dv < best_dv-0.05 { set best_dv to remaining_dv. set progress_ut to time:seconds. }
                if ship:thrust > ship:availablethrust*burn_command*0.1 { set powered_ut to time:seconds. }
                if time:seconds-burn_started > duration*5+40 { set reason to "burn_timeout". }
                set evidence["burn_seen"] to true.
                if reason = "" { lock throttle to burn_command. }
            }
            flight_log_maneuver_observe(maneuver,half_time,evidence,true).
            if kuniverse:realtime >= next_ui_real { refresh_ui:call(). }
        }
        if reason = "" { wait 0.05. }
    }
    lock throttle to 0.
    set warp to 0.
    set ship:control:pilotmainthrottle to 0.
    unlock steering.
    local success is reason = "complete".
    // Remove only the node this burn still owns. A swapped plan stays for review.
    if success and hasnode {
        if nextnode = maneuver { remove maneuver. }
    }
    flight_log_event("deorbit_execute_return","success="+success+"|reason="+reason+"|remaining_dv="+remaining_dv+"|burn_seen="+evidence["burn_seen"]+"|mode="+deorbit_execute_mode()).
    return lex("success",success,"reason",reason,"remaining_dv",remaining_dv,"burn_seen",evidence["burn_seen"]).
}
