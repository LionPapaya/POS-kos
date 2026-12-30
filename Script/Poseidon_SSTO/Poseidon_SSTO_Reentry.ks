// Poseidon_SSTO/Poseidon_SSTO_Reentry.ks
// Purpose: main reentry orchestration script.
// - Invokes libraries and GUI, calculates deorbit nodes and entry guidance.
// - Coordinates `dap` and entry solver to guide the vehicle to a chosen runway.
set CONFIG:IPU to 2000.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/control.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/contingency.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/flight_log.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/heat.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/entry_guid.ks").
RUNONCEPATH("0:/Libraries/lib_vacstr.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/deorbit.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/deorbit_execute.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/deorbit_flow.ks").
RUNONCEPATH("0:/Libraries/lib_navigation.ks").
RUNONCEPATH("0:/Libraries/lib_navball.ks").
RUNONCEPATH("0:/Libraries/lib_math.ks").
RUNONCEPATH("0:/Libraries/lib_input_terminal.ks").
RUNONCEPATH("0:/Libraries/lib_aerostr.ks").
RUNONCEPATH("0:/Libraries/lib_location_constants.ks").
RUNONCEPATH("0:/Libraries/lib_aerosim.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/terminal_route.ks").
RUNONCEPATH("0:/Libraries/lib_landing_sites.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/atm_powered_landing.ks").

// The orbit executive transfers one recovery context; setup cannot reset its
// per-engine commands, authority restrictions, reserves or attempt history.
function reentry_recovery_context {
    parameter request.
    if request:haskey("context") { return request["context"]. }
    return lex("mission","normal","preserve_propulsion",false,"allow_go_around",true).
}

function reentry_recovery_preserved {
    parameter context.
    return context:haskey("mission") and context["mission"] = "abort" and
        context:haskey("preserve_propulsion") and context["preserve_propulsion"].
}

function reentry_apply_handoff {
    parameter context.
    if context:haskey("initial_phase") {
        set step to context["initial_phase"].
        set substep to "".
    }
    if context:haskey("capture_interface") {
        global Team_interface is context["capture_interface"].
        flight_log_set_entry_target(Team_interface).
    }
}

function reentry_recovery_fallback {
    parameter state, reason.
    if state["mode"] = "contingency_abort" { return state. }
    flight_log_event("recovery_fallback","from="+state["mode"]+"|to=contingency_abort|reason="+reason).
    set state["mode"] to "contingency_abort".
    set state["phase"] to "initialize".
    set state["phase_entered"] to time:seconds.
    set state["orbit_abandoned"] to true.
    set state["suppress_orbit"] to true.
    // Reinitialize all contingency service caches while preserving reserves
    // and the rejected maneuver history; its initialization honors this flag.
    if state:haskey("orbit_eligible") { state:remove("orbit_eligible"). }
    if defined recovery_engines { recovery_set_isolated("nerv",false). }
    set state["target"]["selected"] to false.
    set state["handoff"]["started"] to false.
    return state.
}

function reentry_recovery_monitor {
    parameter state, preserve_propulsion, current_phase.
    set state to abort_refresh_state(state).
    if preserve_propulsion {
        abort_set_fuel_dump(false).
        recovery_apply_limits().
        if state["scenario"]["rapiers_out"] >= AVES["Abort"]["contingency_rapiers_out"] {
            set state to reentry_recovery_fallback(state,"terminal_rapier_loss").
        }
        if state["mode"] <> "contingency_abort" and
           ship:liquidfuel <= state["lf_reserve"] and current_phase = "TEAM" {
            if ship:liquidfuel > 0 and state["engines"]["rapier"]["working"] > 0 {
                flight_log_event("recovery_reserve_released","reason=terminal_diversion|lf_reserve="+
                    state["lf_reserve"]+"|ox_reserve="+state["ox_reserve"]+"|lf="+ship:liquidfuel+
                    "|ox="+ship:oxidizer).
                set state["lf_reserve"] to 0.
                set state["ox_reserve"] to 0.
            } else {
                set state to reentry_recovery_fallback(state,"terminal_fuel_unavailable").
            }
        }
    }
    return state.
}

function reentry_ground_complete {
    parameter contact, ground_speed.
    return contact = "LANDED" and ground_speed < 1.
}

// Afloat never becomes LANDED. A skip or a wing in the water at speed does not
// count: the craft must lie in the water for a while.
function reentry_water_complete {
    parameter contact, ground_speed, afloat_s.
    return contact = "SPLASHED" and ground_speed < 5 and afloat_s >= 5.
}

// Powered arrivals hand over from entry directly to their landing profile.
function reentry_begin_terminal_phase {
    if defined landing_method and landing_method = "powered" {
        reset_sys().
        clearVecDraws().
        atm_powered_init().
        set step to "ATM_LAND".
        set Lastest_status to "ATM_LAND".
        return.
    }
    reset_sys().
    set step to "TEAM".
    set Lastest_status to "TEAM".
    rcs on.
    clearVecDraws().
    set dap["aoa"]["target_aoa"] to team_handoff_start_aoa.
    set dap["aoa"]["target_bank"] to team_handoff_start_bank.
    set dap["str_mode"] to "aoa".
}

parameter force_tgt is lex("force",false,"Location","","Runway","").
global reentry_context is reentry_recovery_context(force_tgt).
global reentry_preserve_propulsion is reentry_recovery_preserved(reentry_context).
if not SHIP:BODY:atm:exists {
    // Airless operations are intentionally not an alternate branch of entry
    // guidance.  The dedicated program owns its NERV-only deorbit, powered
    // descent, coordinate target, and tail-to-gear touchdown sequence.
    clearScreen.
    print "Reentry requires an atmosphere.".
    print "For an airless body run 0:/Poseidon_SSTO/Poseidon_SSTO_Vacuum_Landing.ks.".
}else{
flight_log_begin("reentry").
heat_start().
heat_entry_mass_check().
// Flight-test hook: inert unless 0:/POS_engine_faults.txt exists. Here its times count from the entry interface.
local entry_fault_origin is -1.
if not(reentry_preserve_propulsion) { engine_fault_test_load(). }
if not(defined recovery_result) {
    global recovery_result is lex("complete",false,"success",false,"reason","running").
}else{
    set recovery_result to lex("complete",false,"success",false,"reason","running").
}
//if ship:periapsis > 70000{
if not(force_tgt["force"]){
    setup_reentry_script("","",reentry_preserve_propulsion).
}ELSE{
    setup_reentry_script(force_tgt["Location"],force_tgt["Runway"],reentry_preserve_propulsion).
}
if not confirm_in {
    set running to false.
    set recovery_result to lex("complete",true,"success",false,"reason","return_setup_cancelled").
    flight_log_event("return_setup_cancelled","reason=unconfirmed_target").
    clearGuis().
} else {
//}
// Discard plans retained by a previous run; every entry starts from live state.
if defined entry_traj { unset entry_traj. }
if defined Team_interface { unset Team_interface. }
if defined reentry_target { unset reentry_target. }
if defined terminal_route { unset terminal_route. }
reentry_apply_handoff(reentry_context).
if reentry_preserve_propulsion {
    abort_set_fuel_dump(false).
    recovery_apply_limits().
    flight_log_event("recovery_handoff_received","mode="+abort_state["mode"]+
        "|source_step="+abort_state["source_step"]+"|phase="+step+
        "|lf_reserve="+abort_state["lf_reserve"]+"|ox_reserve="+abort_state["ox_reserve"]).
}
global basice_reentry_guidance is false.
global entry_attitude_initialized is false.
global entry_rejected_runways is lexicon().
global deorbit_scan_active is false.
global deorbit_low_fuel is false.
global entry_trim_done is false.
global reentry_selected_site_locked is false.
// Kerbin may still search for a better runway until the deorbit burn locks
// the site. Other bodies keep the site selected in the return GUI.
if not body_is_kerbin() { set reentry_selected_site_locked to true. }
global landing_admission_done is false.
global deorbit_scan is lexicon().
set landing_flare_started to false.
global landing_preflare_active is false.
global landing_preflare_escape_since is -1.
global landing_ground_contact_seen is false.
global landing_wheel_heading is 0.
global landing_wheel_steering is false.
global landing_roll_settling is false.
global landing_contact_time is -1.
global landing_water_since is -1.
global landing_committed_once is false.
global landing_preflare_brakes is false.
global entry_reference_time is -1.
global entry_predictive_bank is 0.
global entry_predictive_plan_bank is 0.
global entry_predictive_next_update is -1.
global entry_predictive_lower_bank is 0.
global entry_predictive_upper_bank is 0.
global entry_predictive_lower_miss is 0.
global entry_predictive_upper_miss is 0.
global entry_predictive_lower_range_error is 0.
global entry_predictive_upper_range_error is 0.
global entry_predictive_sensitivity is 0.
global entry_predictive_valid is false.
global entry_predictive_frozen is false.
global entry_display_prediction_path is entry_display_empty_path("not_ready").
global entry_chart_selection is lex("ready",false,"pages",list()).
global entry_team_closest_distance is 999999999.
global entry_team_gate_since is -1.
global entry_solver_next_retry_time is -1.
global entry_basic_next_update is -1.
global entry_duna_interface_active is false.
global entry_turnside is "".
global entry_last_turnside_log is "".
global val_tgt is false.
global team_handoff_transition_active is false.
global team_handoff_transition_start is 0.
global team_handoff_start_aoa is 0.
global team_handoff_start_bank is 0.
if not reentry_preserve_propulsion {
    dap:setup().
    // An ascent ends with the DAP off, and the main menu may leave it off or in CSS. Starting this
    // program asks it to fly: without this the deorbit counted as cancelled (flight 803).
    if dap["dap_mode"] <> "auto" {
        flight_log_event("entry_dap_armed","previous="+dap["dap_mode"]).
        set dap["dap_mode"] to "auto".
    }
}
if reentry_preserve_propulsion and step = "TEAM" {
    set team_handoff_start_aoa to dap["aoa"]["smooth_target_aoa"].
    set team_handoff_start_bank to dap["aoa"]["smooth_target_bank"].
    set team_handoff_transition_start to time:seconds.
    set team_handoff_transition_active to true.
    set dap["str_mode"] to "aoa".
    flight_log_event("team_handoff","reason=aed_capture|start_aoa="+team_handoff_start_aoa+
        "|start_bank="+team_handoff_start_bank+"|target_altitude="+Team_interface["target_altitude"]).
}
if reentry_tr_target_pending {
    local target_wait_reason is "impact_pending".
    if not ADDONS:TR:available { set target_wait_reason to "addon_unavailable". }
    flight_log_event("trajectories_target_deferred","reason="+target_wait_reason+
        "|runway="+Location+"_"+runway_nr).
}
reentry_start_control_heartbeat().
set console_mode to "DATA".
// Position along the planned entry, kept between passes. Only the HUD and the
// flight log read it, so it is refreshed twice a second and for each sample.
local entry_reference_next_update is -1.
local entry_reference_segment is lex().
local entry_reference_step is lex().
local entry_reference_energy is 0.
local entry_live_energy is 0.
until running = false{
    // An RTLS/ATR can lose additional engines after its recovery handoff.
    if defined abort_state and abort_state["active"] {
        set abort_state to reentry_recovery_monitor(abort_state,reentry_preserve_propulsion,step).
        if abort_state["mode"] = "contingency_abort" {
            set step to "contingency_abort".
            contingency_update(abort_state).
            set Lastest_status to "Contingency: "+abort_state["phase"].
            if not abort_state["active"] {
                set recovery_result to lex("complete",true,"success",abort_state["result"]["success"],
                    "reason",abort_state["result"]["reason"]).
                set step to "end".
            }
        }
    }
    // Non-Kerbin flights admit once, including a handoff that skipped Deorbit.
    // Kerbin keeps its own deorbit-time check and is not judged here.
    if not body_is_kerbin() and not landing_admission_done and step <> "end" and step <> "contingency_abort" {
        if reentry_deorbit_admit() and defined landing_method and landing_method = "powered" and (step = "TEAM" or step = "landing") {
            atm_powered_init().
            set step to "ATM_LAND".
            set Lastest_status to "ATM_LAND".
        }
    }
    // A failed escape can still touch down on the landing run. Reclaim
    // rollout before DAP/GPWS applies another powered flight command.
    // The first approach can be rejected before any landing was committed, so
    // a go-around counts too: its climbout throttle would hold on the ground.
    if (landing_committed_once or (step = "TEAM" and defined terminal_route and terminal_route["phase"] = "go_around")) and
       dap["dap_mode"] = "auto" and step <> "end" and
       (landing_ground_contact_seen or ship:status = "LANDED" or ship:status = "SPLASHED") {
        if step <> "landing" {
            flight_log_event("landing_contact_after_escape","from="+step+
                "|phase="+terminal_route["phase"]+"|reason="+terminal_route["go_around_reason"]+
                "|committed="+landing_committed_once+"|status="+ship:status+
                "|runway_height="+round(ship:altitude-runway_altitude,1)+
                "|cross_track="+round(terminal_route["geometry"]["cross_track"],1)+
                "|throttle_from="+round(dapthrottle,2)+"|throttle_to=0"+
                "|vertical_speed="+round(ship:verticalspeed,2)+"|airspeed="+round(ship:airspeed,1)).
        }
        if not landing_committed_once {
            // The landing handoff never ran: do its latch and its valve cutoff here.
            set landing_committed_once to true.
            abort_set_fuel_dump(false).
        }
        set step to "landing".
        if defined terminal_airbrake_actuator { glide_airbrake_restore_full(terminal_airbrake_actuator). }
        set landing_ground_contact_seen to true.
        set landing_preflare_active to false.
        set terminal_route_debug["landing_preflare_active"] to false.
        set terminal_route_debug["landing_pullup_active"] to false.
        set dapthrottle to 0.
        brakes on.
    }
    // After the landing the bay belongs to the pilot again.
    if step <> "end" and ship:status <> "LANDED" and ship:status <> "SPLASHED" {
        cargo_bays_close(step).
        // In orbit the panels keep their sun until the deorbit burn is done.
        if step <> "Deorbit" or ship:altitude < ship:body:atm:height+10000 { deployables_fold("return"). }
        fuel_feed_update(step).
        // The other bodies size their approach speed themselves (landing_speed_scale).
        if body_breathable() { elevon_limit_update(AVES["TerminalRoute"]["ElevonLimit"]). }
    }
    update_readouts().
    if entry_attitude_initialized and step:startswith("reentry_") {
        reentry_live_control_update().
    } else if step <> "end" { dap:update(). }
    if reentry_tr_target_pending and ADDONS:TR:available and ADDONS:TR:hasimpact {
        ADDONS:TR:SETTARGET(runway_start).
        set reentry_tr_target_pending to false.
        flight_log_event("trajectories_target_armed","runway="+Location+"_"+runway_nr+
            "|altitude="+round(ship:altitude,1)).
    }

    //if not (step = "Deorbit") and ship:altitude <70000{
    //    logTelemetry().
    //}
    if step = "Deorbit" {
        reentry_deorbit_update().
    }
    if step:startswith("reentry_") {
        // Kerbin returns the historical literals. Other atmospheres straddle
        // the local atmosphere height so the solver actually runs.
        local entry_gates is body_entry_gates().
        local gate_high is entry_gates["solver_high"].
        local gate_status is entry_gates["solver_status"].
        local gate_low is entry_gates["solver_low"].
        local gate_display is entry_gates["display"].
        local gate_ref is entry_gates["entry_ref"].
        local gate_rcs is entry_gates["rcs_aoa"].
       
        if not entry_attitude_initialized and ship:altitude <= gate_high {
            reset_sys().
            if not reentry_preserve_propulsion {
                nervsoff().
                rapierson().
            } else { recovery_apply_limits(). }
            set dap["str_mode"] to "aoa".
            set dap["aoa"]["target_aoa"] to AVES["EGAOA"](ship:altitude).
            set dap["aoa"]["target_bank"] to 0.
            set entry_attitude_initialized to true.
            set entry_control_next_update to -1.
            reentry_live_control_update().
        }
        if ship:altitude > gate_high{
            // Deorbit targeting already uses a two-body interface projection.
            // Do not run the old full atmospheric reachability square in orbit.
            set Lastest_status to "coasting".
        }
        if ship:altitude < gate_high and ship:altitude > gate_status{
            set Lastest_status to "reentry guidance".
            clearVecDraws().
        }
        if ship:altitude < gate_high and ship:altitude > gate_low{
            if not(defined entry_traj){
                update_readouts(true).
               
                // Prepare the TEAM interface and attempt to compute an entry trajectory.
                // - `define_TEAM_interface` builds the target box (altitude band, lat/lng center, tolerances).
                // - We record the target outside the solver, then call `calc_entry_traj` with the
                //   current simulated state to search for a bank profile that will guide the vehicle
                //   into the TEAM box. If this succeeds, the returned `entry_traj` lexicon contains
                //   the converged simulation plan and bank angle.
                Global Team_interface  to define_TEAM_interface(runway_start,runway_heading,runway_altitude).
                flight_log_set_entry_target(Team_interface).
                set entry_traj to calc_entry_traj(current_simstate(),Team_interface["target_altitude"],Team_interface["target_latlng"],Team_interface["team_interface_box"]).
                flight_log_entry_solver_result(entry_traj).
                set entry_reference_time to -1.

                if entry_traj:converged{
                    reentry_select_entry_charts(entry_traj).
                    // Entry solver converged: configure guidance to follow the planned bank profile.
                    // - Provide user feedback via Lastest_status and logs.
                    // - Disable the basic reentry fallback and initialize the live-state
                    //   two-candidate predictive bank controller from the computed bank.
                    // - Determine which side (left/right) the initial entry turn should use by comparing
                    //   the heading-to-target and prograde directions.
                    set Lastest_status to "Guidance Converged in "+entry_traj["iterations"]+" iterations".
                    update_readouts(true).
                    set Lastest_status to "bank is "+entry_traj["bank"].
                    set basice_reentry_guidance to false.
                    set val_tgt to true.
                    set entry_predictive_plan_bank to entry_traj["bank"].
                    set entry_predictive_bank to entry_traj["bank"].
                    set entry_predictive_next_update to time:seconds+10.
                    flight_log_event("entry_guidance_mode","from=planning|to=predictive|bank="+
                        round(entry_predictive_bank,2)).
                    local heading_error is normalized_heading_error(heading_to_target(Team_interface["target_latlng"]),compass_for_prograde()).
                    if heading_error > 0{
                        set entry_turnside to "right".
                    }else{
                        set entry_turnside to "left".
                    }

                }else{
                    set Lastest_status to "Guidance algorithm failed to converge.".
                    update_readouts(true).
                    set Lastest_status to "Switching to basic reentry guidance protocol".
                    update_readouts(true).
                    set basice_reentry_guidance to true.
                    set entry_display_prediction_path to entry_display_empty_path("basic_guidance").
                    set entry_rejected_runways[Location+"_"+runway_nr] to true.
                    set entry_solver_next_retry_time to time:seconds.
                    flight_log_event("entry_guidance_mode","from=planning|to=basic|reason=initial_solver_failed").
                }
            }
            
            

        }
        // The five energy phases use backgrounds selected once from the
        // initial usable prediction. No chart search/rescaling on this path.
        if ship:altitude < gate_display {
            local entry_display_energy_height is entry_nominal_energy_height(
                ship:altitude, ship:airspeed
            ).
            if entry_display_energy_height >= 260000 {
                set console_mode to "TRAJ 1 V/SIT".
            } else if entry_display_energy_height >= 210000 {
                set console_mode to "TRAJ 2 V/SIT".
            } else if entry_display_energy_height >= 170000 {
                set console_mode to "TRAJ 3 V/SIT".
            } else if entry_display_energy_height >= 140000 {
                set console_mode to "TRAJ 4 V/SIT".
            } else {
                set console_mode to "TRAJ 5 V/SIT".
            }
        }
        if reentry_in_duna_interface_descent() and not entry_duna_interface_active {
            set entry_duna_interface_active to true.
            set entry_basic_next_update to -1.
            flight_log_event("duna_interface_capture","altitude="+round(ship:altitude,1)+
                "|vertical_speed="+round(ship:verticalspeed,1)+"|airspeed="+round(ship:airspeed,1)+
                "|basic_guidance="+basice_reentry_guidance).
        }
        if entry_duna_interface_active or ship:altitude < gate_ref or basice_reentry_guidance or
           (not(defined entry_traj) and ship:altitude < gate_high) {
            set Lastest_status to "reentering".
            set dap["str_mode"] to "aoa".   
            if not (defined basice_reentry_guidance) {
                global basice_reentry_guidance is false.
            }
            
            // Retry and basic-control clocks are independent. Failed candidates
            // are reconsidered after alternatives, never latched as valid targets.
            if entry_duna_interface_active or basice_reentry_guidance or not(defined entry_traj) {
                reentry_recovery_update().
            }else{
                if time:seconds >= entry_reference_next_update or flight_log_sample_due() {
                    set entry_reference_next_update to time:seconds+0.5.
                    local planned_states is entry_traj["converged_sim"]["controll_inputs"].
                    set entry_reference_segment to find_entry_reference_segment(planned_states,ship:geoposition,entry_reference_time).
                    if not entry_reference_segment["valid"] {
                        set entry_reference_time to -1.
                        set entry_reference_segment to find_entry_reference_segment(planned_states,ship:geoposition).
                    }
                    local reference_fraction is entry_reference_segment["fraction"].
                    set entry_reference_time to entry_reference_segment["start_time"].
                    local s_step1 is planned_states[entry_reference_time]["simstate"].
                    local s_step2 is planned_states[entry_reference_segment["end_time"]]["simstate"].
                    local latlong1 is s_step1["latlong"].
                    local latlong2 is s_step2["latlong"].

                    // Blend continuously along the selected adjacent path segment.
                    set entry_reference_step to lex(
                        "surfvel", s_step1["surfvel"]+(s_step2["surfvel"]-s_step1["surfvel"])*reference_fraction,
                        "altitude", s_step1["altitude"]+(s_step2["altitude"]-s_step1["altitude"])*reference_fraction,
                        "latlong", latlng(latlong1:lat+(latlong2:lat-latlong1:lat)*reference_fraction,
                            latlong1:lng+(latlong2:lng-latlong1:lng)*reference_fraction)
                    ).

                    // Interpolate the two nearest reference energies directly.
                    // Energy is quadratic in speed, so calculating it from the
                    // blended state creates a non-linear target and visible d_e
                    // changes as the selected trajectory samples advance.
                    local e_ref1 is calculate_spacecraft_energy(s_step1["altitude"], s_step1["surfvel"]:mag).
                    local e_ref2 is calculate_spacecraft_energy(s_step2["altitude"], s_step2["surfvel"]:mag).
                    set entry_reference_energy to e_ref1+(e_ref2-e_ref1)*reference_fraction.
                    set entry_live_energy to calculate_spacecraft_energy(ship:altitude,ship:airspeed).

                    //set d_e to the % difference between the current energy and the reference energy.
                    Global d_e to (entry_reference_energy - entry_live_energy) / entry_reference_energy.
                }

                set dap["aoa"]["target_aoa"]  to AVES["EGAOA"](ship:altitude).
                //local d_dot is 0.
                //local cur_d_dot is cur_aeroforce_ld()["drag"].         
                //set d_dot to aeroforce_ld(s_step["position"],s_step["surfvel"],list(AVES["EGAOA"],ba))["drag"].
                //set alpha_md_pid:setpoint to d_dot.

                local heading_error is normalized_heading_error(
                    heading_to_target(Team_interface["target_latlng"]),compass_for_prograde()).
                if heading_error > AVES["EG_reversal_degrees"]{
                    set entry_turnside to "right".
                }else if heading_error < -AVES["EG_reversal_degrees"]{
                    set entry_turnside to "left".
                }
                // Every ten seconds, simulate two complete trajectories from one
                // snapshot of the current live state. Their TEAM-box miss
                // distances choose the better candidate. The initial trajectory bank
                // remains the center of the overall authority envelope.
                if time:seconds >= entry_predictive_next_update {
                    local prediction_start_time is time:seconds.
                    local prediction_deadline is prediction_start_time+2.
                    flight_log_event("entry_prediction_started","altitude="+round(ship:altitude,1)+
                        "|bank="+entry_predictive_bank+"|budget_s=2|arrival_speed="+AVES["EntryHandoff"]["arrival_airspeed"]).
                    // Apply the converged command before any yielding calculation.
                    if entry_turnside = "right" {
                        set dap["aoa"]["target_bank"] to -entry_predictive_bank.
                    } else {
                        set dap["aoa"]["target_bank"] to entry_predictive_bank.
                    }
                    local prediction_start is current_simstate().
                    // Keep the body/model scalars consistent between candidates.
                    // Do not freeze SHIP:FACING: sim_aeroaccel_load deliberately
                    // samples the latest live vessel axes on every integration
                    // step for FAR and the Rodrigues force transformations.
                    local prediction_mu is BODY:mu.
                    local prediction_radius is BODY:radius.
                    local prediction_angularvel is BODY:angularvel.
                    local prediction_mass is SHIP:MASS.
                    // Range at the target altitude alone let fast entries over the gate at 1580 m/s (flight 1128).
                    local prediction_arrival_speed is entry_arrival_speed().
                    local prediction_authority is AVES["EG_am_range"].
                    local prediction_minimum_bank is max(0,entry_predictive_plan_bank-prediction_authority).
                    local prediction_maximum_bank is min(90,entry_predictive_plan_bank+prediction_authority).
                    set entry_predictive_lower_bank to max(prediction_minimum_bank,entry_predictive_bank-3).
                    set entry_predictive_upper_bank to min(prediction_maximum_bank,entry_predictive_bank+3).

                    local prediction_low is sim_with_bank(
                        clone_simstate(prediction_start),entry_predictive_lower_bank,
                        Team_interface["target_altitude"],Team_interface["target_latlng"],AVES["simulation"]["timestep"],
                        prediction_mu,prediction_radius,prediction_angularvel,prediction_mass,
                        SHIP:FACING:FOREVECTOR:NORMALIZED,SHIP:FACING:TOPVECTOR:NORMALIZED,
                        VCRS(SHIP:FACING:TOPVECTOR:NORMALIZED,SHIP:FACING:FOREVECTOR:NORMALIZED):NORMALIZED,true,prediction_deadline,prediction_arrival_speed
                    ).
                    local prediction_high is sim_with_bank(
                        clone_simstate(prediction_start),entry_predictive_upper_bank,
                        Team_interface["target_altitude"],Team_interface["target_latlng"],AVES["simulation"]["timestep"],
                        prediction_mu,prediction_radius,prediction_angularvel,prediction_mass,
                        SHIP:FACING:FOREVECTOR:NORMALIZED,SHIP:FACING:TOPVECTOR:NORMALIZED,
                        VCRS(SHIP:FACING:TOPVECTOR:NORMALIZED,SHIP:FACING:FOREVECTOR:NORMALIZED):NORMALIZED,true,prediction_deadline,prediction_arrival_speed
                    ).
                    set entry_predictive_lower_miss to entry_team_box_miss(
                        prediction_low["final_state"],Team_interface["target_latlng"],Team_interface["team_interface_box"]
                    ).
                    set entry_predictive_upper_miss to entry_team_box_miss(
                        prediction_high["final_state"],Team_interface["target_latlng"],Team_interface["team_interface_box"]
                    ).
                    set entry_predictive_lower_range_error to entry_arrival_range_error(
                        prediction_start["latlong"],prediction_low,Team_interface["target_latlng"],
                        Team_interface["target_altitude"],prediction_arrival_speed
                    ).
                    set entry_predictive_upper_range_error to entry_arrival_range_error(
                        prediction_start["latlong"],prediction_high,Team_interface["target_latlng"],
                        Team_interface["target_altitude"],prediction_arrival_speed
                    ).
                    local prediction_command is entry_predictive_bank_command(
                        entry_predictive_bank,entry_predictive_lower_bank,entry_predictive_lower_range_error,
                        entry_predictive_lower_miss,entry_predictive_upper_bank,entry_predictive_upper_range_error,
                        entry_predictive_upper_miss,prediction_minimum_bank,prediction_maximum_bank,3
                    ).
                    set entry_predictive_valid to prediction_command["valid"] and
                        prediction_low["valid"] and prediction_high["valid"].
                    set entry_predictive_next_update to time:seconds+10.
                    flight_log_event("entry_prediction_completed","valid="+entry_predictive_valid+
                        "|low_reason="+prediction_low["reason"]+"|high_reason="+prediction_high["reason"]+
                        "|end_altitude="+round(prediction_low["final_state"]["altitude"])+
                        "|end_speed="+round(prediction_low["final_state"]["surfvel"]:mag)+
                        "|elapsed_s="+round(time:seconds-prediction_start_time,3)).
                    set entry_predictive_sensitivity to prediction_command["sensitivity"].
                    local prediction_was_frozen is entry_predictive_frozen.
                    set entry_predictive_frozen to entry_predictive_valid and
                        abs(entry_predictive_sensitivity) < AVES["EntryHandoff"]["predictive_minimum_sensitivity"].
                    if entry_predictive_frozen <> prediction_was_frozen {
                        flight_log_event("entry_prediction_freeze","active="+entry_predictive_frozen+
                            "|sensitivity="+round(entry_predictive_sensitivity,3)+
                            "|threshold="+AVES["EntryHandoff"]["predictive_minimum_sensitivity"]+
                            "|held_bank="+round(entry_predictive_bank,3)).
                    }
                    if entry_predictive_frozen {
                        set entry_predictive_valid to false.
                    }
                    if entry_predictive_valid {
                        set entry_predictive_bank to prediction_command["bank"].
                    }
                    flight_log_entry_prediction(
                        entry_predictive_plan_bank,entry_predictive_bank,entry_predictive_lower_bank,
                        entry_predictive_lower_range_error,entry_predictive_lower_miss,entry_predictive_upper_bank,
                        entry_predictive_upper_range_error,entry_predictive_upper_miss,prediction_authority,
                        entry_predictive_sensitivity,entry_predictive_valid,entry_predictive_frozen,time:seconds-prediction_start_time,
                        entry_predictive_next_update
                    ).
                    local display_path_result is entry_display_empty_path("invalid_prediction").
                    // Low bank sensitivity freezes the guidance command, but
                    // the latest simulations still describe the remaining
                    // descent. Refresh the display using those two traces and
                    // the held bank, independently of command validity.
                    if entry_predictive_valid or entry_predictive_frozen {
                        local display_low_samples is entry_display_prediction_samples(
                            prediction_low,Team_interface["target_latlng"]
                        ).
                        local display_high_samples is entry_display_prediction_samples(
                            prediction_high,Team_interface["target_latlng"]
                        ).
                        set display_path_result to entry_display_blend_path(
                            display_low_samples,display_high_samples,
                            entry_predictive_lower_bank,entry_predictive_upper_bank,
                            entry_predictive_bank,16
                        ).
                        // The flatter of the two paths, the hotter one: heat for the dots.
                        set display_path_result["trace"] to display_low_samples.
                        if entry_predictive_frozen and display_path_result["valid"] {
                            // The existing display-path logger records this
                            // reason alongside the guidance freeze event.
                            set display_path_result["reason"] to "ok_held_bank".
                        }
                    }
                    set entry_display_prediction_path to display_path_result.
                    flight_log_entry_display_path(
                        display_path_result,entry_predictive_lower_bank,
                        entry_predictive_upper_bank,entry_predictive_bank
                    ).
                }
                local bank_out is entry_predictive_bank.

                if entry_turnside = "right"{
                    set dap["aoa"]["target_bank"] to -bank_out.
                }else{
                    set dap["aoa"]["target_bank"] to bank_out.
                }
                if flight_log_sample_due() {
                    flight_log_capture_entry_guidance(entry_reference_step,entry_reference_energy,entry_live_energy,d_e,
                        heading_error,dap["aoa"]["target_bank"],
                        time_to_alt(ship:altitude,ship:verticalspeed,Team_interface["target_altitude"]),
                        entry_turnside,cur_lift_to_drag(),
                        entry_reference_segment["start_time"],entry_reference_segment["end_time"],
                        entry_reference_segment["fraction"],entry_reference_segment["cross_track"]).
                }

                //log ("target_aoa"+dap["aoa"]["target_bank"]) to log.txt.
                //log(s_step["altitude"]+","+s_step["latlong"]:lat+","+s_step["latlong"]:lng) to log_sim.txt.
                //log(ship:altitude+","+ship:geoposition:lat+","+ship:geoposition:lng) to log_ship.txt.
                //log("vel "+s_step["surfvel"]:mag) to log_sim.txt.
                //log("vel "+ship:VELOCITY:SURFACE:mag) to log_ship.txt.
                //log heading_error to log.txt.
                //log entry_turnside to log.txt.
                //clearVecDraws().
                //draw_vector(s_step["latlong"],s_step["altitude"],ship:geoposition,ship:altitude,RGB(1,1,0),"Prediction").
                //arrow_ship(s_step["position"],"Prediction").

            }
          
           
        }
        if not envelope_duna_aero_coast() and calc_aoa() > dap["aoa"]["smooth_target_aoa"]+1 and ship:altitude < gate_rcs{
            rcs on.
        }else{
            rcs off.
            
        }
        if defined landing_method and landing_method = "powered" and landing_uses_duna_profile() and
            alt:radar <= 12000 and ship:verticalspeed <= 0 {
            flight_log_event("team_handoff","reason=duna_glide_entry|agl="+round(alt:radar,1)+
                "|airspeed="+round(ship:airspeed,1)+"|vertical_speed="+round(ship:verticalspeed,1)).
            set entry_display_prediction_path to entry_display_empty_path("target_reset").
            reentry_begin_terminal_phase().
        } else if defined Team_interface {
            local handoff_config is AVES["EntryHandoff"].
            local team_target_distance is calcdistance_m(ship:geoposition,Team_interface["target_latlng"]).
            set entry_team_closest_distance to min(entry_team_closest_distance,team_target_distance).
            local inside_team_gate is
                team_target_distance <= handoff_config["distance_tolerance"] and
                ship:altitude >= Team_interface["target_altitude"] + handoff_config["minimum_altitude_offset"] and
                ship:altitude <= Team_interface["target_altitude"] + handoff_config["maximum_altitude_offset"] and
                ship:airspeed <= handoff_config["maximum_airspeed"] and
                ship:verticalspeed <= handoff_config["maximum_climb_rate"].
            if inside_team_gate {
                if entry_team_gate_since < 0 { set entry_team_gate_since to time:seconds. }
            } else {
                set entry_team_gate_since to -1.
            }
            local team_gate_elapsed is 0.
            if entry_team_gate_since >= 0 { set team_gate_elapsed to time:seconds-entry_team_gate_since. }
            local team_handoff_reason is entry_team_handoff_reason(
                team_target_distance,entry_team_closest_distance,ship:altitude,
                Team_interface["target_altitude"],ship:airspeed,ship:verticalspeed,
                team_gate_elapsed,handoff_config
            ).
            if team_handoff_reason <> "" and (not entry_duna_interface_active or ship:verticalspeed <= 0) {
                set team_handoff_start_aoa to dap["aoa"]["smooth_target_aoa"].
                set team_handoff_start_bank to dap["aoa"]["smooth_target_bank"].
                set team_handoff_transition_start to time:seconds.
                set team_handoff_transition_active to true.
                local handoff_reason is team_handoff_reason.
                if handoff_reason = "" { set handoff_reason to "below_runway_altitude_gate". }
                flight_log_event("team_handoff","reason="+handoff_reason+
                    "|distance="+round(team_target_distance,1)+"|closest_distance="+round(entry_team_closest_distance,1)+
                    "|altitude="+round(ship:altitude,1)+"|target_altitude="+round(Team_interface["target_altitude"],1)+
                    "|airspeed="+round(ship:airspeed,1)+"|vertical_speed="+round(ship:verticalspeed,2)+
                    "|start_aoa="+round(team_handoff_start_aoa,2)+"|start_bank="+round(team_handoff_start_bank,2)+
                    "|root_ahead_m="+round(vdot(ship:rootpart:position,ship:facing:vector),3)).
                set entry_display_prediction_path to entry_display_empty_path("team_handoff").
                reentry_begin_terminal_phase().
            }
        } else if ship:altitude < runway_altitude + body_team_agl() - 1000 {
            set team_handoff_start_aoa to dap["aoa"]["smooth_target_aoa"].
            set team_handoff_start_bank to dap["aoa"]["smooth_target_bank"].
            set team_handoff_transition_start to time:seconds.
            set team_handoff_transition_active to true.
            flight_log_event("team_handoff","reason=below_runway_altitude_without_interface"+
                "|altitude="+round(ship:altitude,1)+"|runway_altitude="+round(runway_altitude,1)+
                "|start_aoa="+round(team_handoff_start_aoa,2)+"|start_bank="+round(team_handoff_start_bank,2)).
            set entry_display_prediction_path to entry_display_empty_path("team_handoff").
            reentry_begin_terminal_phase().
        }
        if entry_turnside <> entry_last_turnside_log {
            local entry_turn_mode is "predictive".
            if basice_reentry_guidance { set entry_turn_mode to "basic". }
            local turn_log_target is runway_start.
            if defined reentry_target { set turn_log_target to reentry_target. }
            if not basice_reentry_guidance and defined Team_interface {
                set turn_log_target to Team_interface["target_latlng"].
            }
            flight_log_event("entry_turn_side","from="+entry_last_turnside_log+
                "|to="+entry_turnside+"|mode="+entry_turn_mode+
                "|heading_error="+round(normalized_heading_error(
                    heading_to_target(turn_log_target),compass_for_prograde()),2)).
            set entry_last_turnside_log to entry_turnside.
        }
    }
    if step = "TEAM"{
        if not(defined terminal_route){
            set terminal_route to terminal_route_init().
            clearVecDraws().
        }
        // Variable airbrake deploy angle, probed once for a settable field.
        if terminal_route:haskey("glide_active") and terminal_route["glide_active"] and
           not(defined terminal_airbrake_actuator) {
            global terminal_airbrake_actuator is glide_airbrake_actuator_init().
        }
        if terminal_route_runway_change_request <> "" {
            local requested_runway is terminal_route_runway_change_request.
            set terminal_route_runway_change_request to "".
            if terminal_route_runway_change_allowed(terminal_route) and
               (not reentry_preserve_propulsion or not abort_state["committed"]) {
                local runway_change is terminal_route_change_runway(requested_runway).
                set Lastest_status to runway_change["message"].
                if runway_change["success"] {
                    // Recreate every waypoint and energy target for the new
                    // threshold before terminal guidance resumes.
                    set terminal_route to terminal_route_init().
                }
            }else{
                set Lastest_status to "Runway change locked: terminal approach is committed".
            }
        }
        set terminal_route to terminal_route_update(terminal_route).
        // Thin air can fail the wheeled assumption after the deorbit. Divert
        // while there is still height, and do not fly the runway route after.
        if terminal_route["laythe_handoff"] = "" and not body_is_kerbin() and defined landing_sites_loaded {
            local divert_phase is terminal_route["phase"].
            if divert_phase <> "final" and divert_phase <> "go_around" {
                local divert_agl is alt:radar.
                if divert_agl > 1800 and ship:airspeed < 320 and not landing_can_fly_now() and landing_can_thrust_now() {
                    set landing_method to "powered".
                    flight_log_event("landing_method_divert","from=wheeled|to=powered|agl="+round(divert_agl,1)+
                        "|airspeed="+round(ship:airspeed,1)).
                    set step to "ATM_LAND".
                    atm_powered_init().
                }
            }
        }
        if reentry_preserve_propulsion {
            if terminal_route["phase"] = "base" or terminal_route["phase"] = "final" {
                set abort_state["committed"] to true.
            }
            if reentry_context:haskey("allow_go_around") and not reentry_context["allow_go_around"] and
               terminal_route["phase"] = "go_around" {
                set abort_state to reentry_recovery_fallback(abort_state,"go_around_unavailable").
                set step to "contingency_abort".
            }
        }
        // A capability transfer commits before another terminal command.
        if step = "TEAM" and terminal_route["laythe_handoff"] = "" {
        terminal_route_fly(terminal_route).
        if team_handoff_transition_active {
            local transition_elapsed is time:seconds-team_handoff_transition_start.
            local raw_team_aoa is dap["aoa"]["target_aoa"].
            local raw_team_bank is dap["aoa"]["target_bank"].
            if dap["str_mode"] = "aoa" {
                set dap["aoa"]["target_aoa"] to entry_handoff_rate_limit(
                    team_handoff_start_aoa,raw_team_aoa,transition_elapsed,
                    AVES["EntryHandoff"]["transition_aoa_rate"]
                ).
                set dap["aoa"]["target_bank"] to entry_handoff_rate_limit(
                    team_handoff_start_bank,raw_team_bank,transition_elapsed,
                    AVES["EntryHandoff"]["transition_bank_rate"]
                ).
                if abs(dap["aoa"]["target_aoa"]-raw_team_aoa) <= AVES["EntryHandoff"]["transition_capture_tolerance"] and
                   abs(dap["aoa"]["target_bank"]-raw_team_bank) <= AVES["EntryHandoff"]["transition_capture_tolerance"] {
                    set team_handoff_transition_active to false.
                    flight_log_event("team_handoff_blend_complete","elapsed="+round(transition_elapsed,2)+
                        "|aoa="+round(raw_team_aoa,2)+"|bank="+round(raw_team_bank,2)).
                }
            } else {
                set team_handoff_transition_active to false.
                flight_log_event("team_handoff_blend_complete","elapsed="+round(transition_elapsed,2)+"|reason=steering_mode_changed").
            }
            set terminal_route_debug["handoff_blend_active"] to team_handoff_transition_active.
            set terminal_route_debug["handoff_blend_elapsed"] to transition_elapsed.
            set terminal_route_debug["handoff_raw_target_aoa"] to raw_team_aoa.
            set terminal_route_debug["handoff_raw_target_bank"] to raw_team_bank.
        }
        //update_team_dap_gui().
        //update_terminal_route_gui().
        local team_rcs_altitude is 22000.
        if defined body_environment_loaded { set team_rcs_altitude to body_entry_gate("team_rcs"). }
        if ship:altitude > team_rcs_altitude{
            rcs on.
        }
        if terminal_route["gear"]{
            gear on.
        }else{
            gear off.
        }
        if terminal_route["airbrake"]{
            // Set the partial deploy angle before the airbrakes open.
            if defined terminal_airbrake_actuator {
                glide_airbrake_set_angle(terminal_airbrake_actuator,terminal_route["airbrake_angle"]).
            }
            brakes on.
        }else{
            brakes off.
        }

        if terminal_route["landing_ready"]{
            // LandingGate has already been stable for its configured time.
            // Make one final LOC/GS/approach check here, without another timer.
            local landing_commit is terminal_route_landing_commit_check(terminal_route).
            // With go-arounds disabled, retain the landing handoff even if
            // the last commit check would normally reject this approach.
            if landing_commit["stable"] or not terminal_route_go_around_allowed(terminal_route,"landing_commit_unstable") {
                if defined abort_state and abort_state:haskey("active") and abort_state["active"] { abort_set_fuel_dump(false). }
                abort_set_fuel_dump(false).
                set landing_committed_once to true.
                set landing_preflare_brakes to brakes.
                set landing_preflare_active to terminal_route["landing_handoff_kind"] = "preflare".
                set landing_preflare_escape_since to -1.
                set terminal_route["landing_pullup_since"] to -1.
                set landing_flare_started to false.
                set terminal_route["landing_corridor_since"] to -1.
                set terminal_route["landing_arrest_request_vs"] to 0.
                set terminal_route["landing_flare_trim"] to max(0,min(AVES["Landing"]["maximum_flare_trim"],
                    pitch_for()-arcsin(max(-1,min(1,ship:verticalspeed/max(1,ship:velocity:surface:mag)))))).
                set terminal_route["landing_pitch_time"] to time:seconds.
                set terminal_route["landing_pitch_vs"] to ship:verticalspeed.
                set terminal_route["landing_pitch_command"] to dap["aerostr"]["targetPitch"].
                set terminal_route["landing_pitch_acceleration"] to 0.
                set terminal_route["landing_last_flare_vs"] to 0.
                set terminal_route_debug["flare_corridor_active"] to false.
                set terminal_route_debug["flare_trim_pitch"] to terminal_route["landing_flare_trim"].
                set terminal_route_debug["landing_preflare_active"] to landing_preflare_active.
                local handoff_exit_margin is 0.
                if landing_commit:haskey("exit_margin") { set handoff_exit_margin to landing_commit["exit_margin"]. }
                flight_log_event("landing_handoff","distance="+round(terminal_route["remaining_distance"],1)+
                    "|altitude="+round(ship:altitude-runway_altitude,1)+"|vertical_speed="+round(ship:verticalspeed,2)+
                    "|target_vertical_speed="+round(terminal_route_debug["desired_vertical_speed"],2)+
                    "|profile_region="+terminal_route["profile_region"]+"|glideslope_error="+round(landing_commit["glideslope_error"],1)+
                    "|kind="+terminal_route["landing_handoff_kind"]+"|exit_margin="+round(handoff_exit_margin,1)+
                    "|ground_brakes=confirmed_contact|speed_support=until_contact").
                set terminal_route_debug["preflare_pullup_active"] to false.
                set terminal_route_debug["preflare_pullup_fraction"] to 0.
                // Landing and rollout braking use the full stock deploy.
                if defined terminal_airbrake_actuator { glide_airbrake_restore_full(terminal_airbrake_actuator). }
                set step to "landing".
                set dap["str_mode"] to "aerostr".
            }else{
                flight_log_event("landing_commit_rejected","distance="+round(terminal_route["remaining_distance"],1)+
                    "|altitude="+round(ship:altitude-runway_altitude,1)+"|vertical_speed="+round(ship:verticalspeed,2)+
                    "|airspeed="+round(ship:airspeed,2)+"|glideslope_error="+round(landing_commit["glideslope_error"],1)+
                    "|cross_track="+round(terminal_route["geometry"]["cross_track"],1)+
                    "|heading_error="+round(terminal_route["geometry"]["heading_error"],1)+
                    "|gpws_state="+dap["envelope"]["terrain_state"]).
                if terminal_laythe_retry_allowed(terminal_route,"landing_commit_unstable") {
                    set terminal_route["go_around_count"] to terminal_route["go_around_count"] + 1.
                    set terminal_route["go_around_reason"] to "landing_commit_unstable".
                    terminal_route_change_phase(terminal_route,"go_around").
                    set Lastest_status to "Go around: landing commit unstable (GS error " + round(landing_commit["glideslope_error"],1) + "m)".
                }
            }
        }
        }
    }

      
     if step = "landing"{
        terminal_route_apply_threshold_altitude().
        set alt_ovr_runway to ship:altitude - runway_altitude.
        local landing_config is AVES["Landing"].
        set dapthrottle to 0.
        gear on.
        if ship:status = "LANDED" or ship:status = "SPLASHED" {
            set landing_ground_contact_seen to true.
        } else if landing_flare_started and alt:radar <= landing_config["runway_contact_height"] {
            // A one-tick bounce can miss SHIP:STATUS. Radar over the pavement
            // is the same contact for the thrust cutoff.
            local contact_geometry is terminal_route_geometry().
            if contact_geometry["along_track"] <= 0 and
               abs(contact_geometry["cross_track"]) <= landing_config["pavement_half_width"] {
                set landing_ground_contact_seen to true.
            }
        }
        if landing_ground_contact_seen {
            set terminal_route_debug["flare_corridor_active"] to false.
            set landing_preflare_active to false.
            set terminal_route_debug["landing_preflare_active"] to false.
            set terminal_route_debug["landing_pullup_active"] to false.
        }
        //update_team_dap_gui().
        // The final flare deliberately remains a descent.  Interpolating the
        // desired sink rate by height produces a smooth flare without holding
        // the craft level over the runway.
        local desired_vs is landing_config["approach_vertical_speed"].
        local landing_corridor_floor is -999.
        local preflare_command is lex("runway_flare_vs",landing_config["touchdown_vertical_speed"],
            "touchdown_aim",0,"touchdown_time",0,"safe_sink",0,"flare_acceleration",0).
        if not landing_ground_contact_seen and ship:status = "FLYING" {
            if landing_preflare_active and not landing_flare_started and
               alt_ovr_runway > landing_config["flare_start_altitude"] {
                set preflare_command to terminal_landing_preflare_guidance(terminal_route).
            } else {
                set preflare_command to terminal_landing_flare_guidance(terminal_route).
                if terminal_route_debug["flare_corridor_active"] {
                    set landing_corridor_floor to preflare_command["desired_vs"].
                }
            }
            set desired_vs to preflare_command["desired_vs"].
            if preflare_command["unsafe"] {
                if landing_preflare_escape_since < 0 { set landing_preflare_escape_since to time:seconds. }
            } else { set landing_preflare_escape_since to -1. }
            if landing_preflare_escape_since >= 0 and time:seconds-landing_preflare_escape_since >=
               AVES["TerminalRoute"]["PreflareCommit"]["escape_persistence"] {
                local landing_escape_reason is "committed_preflare_unstable".
                if landing_flare_started or alt_ovr_runway <= landing_config["flare_start_altitude"] {
                    set landing_escape_reason to "landing_flare_unstable".
                }
                if terminal_route_go_around_allowed(terminal_route,landing_escape_reason) and
                   terminal_laythe_retry_allowed(terminal_route,landing_escape_reason) {
                    set landing_preflare_active to false.
                    set terminal_route_debug["landing_preflare_active"] to false.
                    set terminal_route_debug["landing_pullup_active"] to false.
                    set terminal_route["go_around_reason"] to landing_escape_reason.
                    set terminal_route["go_around_count"] to terminal_route["go_around_count"]+1.
                    flight_log_event("terminal_go_around","reason="+landing_escape_reason+"|altitude="+round(alt_ovr_runway,1)+
                        "|vertical_speed="+round(ship:verticalspeed,2)+"|profile_error="+round(preflare_command["profile_error"],1)+
                        "|exit_margin="+round(preflare_command["exit_margin"],1)+
                        "|escape_reason="+preflare_command["escape_reason"]+"|pullup_margin="+round(preflare_command["pullup_margin"],1)+
                        "|remaining_response_delay="+round(preflare_command["response_delay"],2)+
                        "|along_track="+round(terminal_route_debug["along_track"],1)+
                        "|cross_track="+round(terminal_route_debug["cross_track"],1)).
                    terminal_route_change_phase(terminal_route,"go_around").
                    set terminal_route["recovery_throttle_floor"] to AVES["TerminalRoute"]["GoAround"]["climbout_throttle"].
                    set terminal_route["propulsion_mode"] to "air".
                    set step to "TEAM".
                    terminal_route_fly(terminal_route).
                }
            }
        }
        // An escape has already transferred control back to TEAM; do not
        // overwrite its commands with a final-flare command in the same tick.
        if step = "landing" and terminal_route["laythe_handoff"] = "" {
        local flare_fraction is 0.
        local flare_started_now is false.
        if alt_ovr_runway <= landing_config["flare_start_altitude"] or landing_flare_started {
            if not landing_flare_started {
                set landing_flare_started to true.
                // Estimate supporting pitch from the incoming flight path once,
                // rather than making sink error supply all of the lift trim.
                set terminal_route["landing_flare_trim"] to max(0,min(landing_config["maximum_flare_trim"],
                    pitch_for()-arcsin(max(-1,min(1,ship:verticalspeed/max(1,ship:velocity:surface:mag)))))).
                set terminal_route_debug["flare_trim_pitch"] to terminal_route["landing_flare_trim"].
                set flare_started_now to true.
                // Use achieved sink at the boundary. Clearance guidance can
                // still request a stronger arrest; pitch changes remain smooth.
                local entry_vs is min(0,ship:verticalspeed).
                set terminal_route["landing_flare_entry_vs"] to entry_vs.
            }
            set landing_preflare_active to false.
            set terminal_route_debug["landing_preflare_active"] to false.
            set terminal_route_debug["landing_pullup_active"] to false.
            local flare_command is terminal_landing_flare_command(alt_ovr_runway,
                terminal_route["landing_flare_entry_vs"],terminal_route["landing_last_flare_vs"],landing_config).
            // Keep the height fraction for display, but use the runway
            // contact plan for the actual sink command (flight 492).
            set desired_vs to preflare_command["runway_flare_vs"].
            if terminal_route["landing_last_flare_vs"] < 0 {
                set desired_vs to max(desired_vs,terminal_route["landing_last_flare_vs"]).
            }
            set terminal_route["landing_last_flare_vs"] to desired_vs.
            if flare_started_now {
                flight_log_event("landing_flare_start","altitude="+round(alt_ovr_runway,1)+
                    "|distance="+round(calcdistance_m(ship:geoposition,runway_start),1)+
                    "|vertical_speed="+round(ship:verticalspeed,2)+
                    "|entry_vertical_speed="+round(terminal_route["landing_flare_entry_vs"],2)+
                    "|target_vertical_speed="+round(desired_vs,2)+
                    "|touchdown_aim="+round(preflare_command["touchdown_aim"],1)+
                    "|touchdown_time="+round(preflare_command["touchdown_time"],2)+
                    "|safe_sink="+round(preflare_command["safe_sink"],2)+
                    "|flare_acceleration="+round(preflare_command["flare_acceleration"],2)).
            }
            set flare_fraction to max(terminal_route_debug["landing_flare_fraction"],flare_command["fraction"]).
        }
        if not landing_ground_contact_seen {
            // Before the threshold, preserve the clearance floor. The runway
            // flare plan owns descent over the runway; the old unbounded
            // position request must not override that plan.
            set desired_vs to terminal_landing_descent_command(desired_vs,landing_corridor_floor).
        }
        set terminal_route["landing_last_desired_vs"] to desired_vs.
        set terminal_route_debug["landing_desired_vs"] to desired_vs.
        set terminal_route_debug["landing_flare_fraction"] to flare_fraction.
        if flare_started_now {
            flight_log_landing_flare_command(terminal_route["landing_last_flare_vs"],desired_vs,
                alt_ovr_runway,terminal_route_debug["along_track"]).
        }

        // Keep aerostr control for final alignment.  Drive turn_pitch directly
        // so the flare has pitch authority without using distance_pitch.
        local flare_pitch is terminal_landing_pitch_command(desired_vs,ship:verticalspeed,landing_config,
            terminal_route["landing_flare_trim"]).
        if not landing_ground_contact_seen {
            local landing_minimum_pitch is landing_config["minimum_turn_pitch"].
            if landing_preflare_active { set landing_minimum_pitch to landing_config["preflare_minimum_pitch"]. }
            if landing_flare_started {
                if flare_started_now or not terminal_route:haskey("landing_round_out") {
                    set terminal_route["landing_round_out"] to terminal_landing_round_out_state(time:seconds,ship:verticalspeed,
                        ship:velocity:surface:mag,terminal_route["landing_flare_trim"],terminal_route["landing_pitch_command"]).
                }
                set flare_pitch to terminal_landing_round_out_pitch(terminal_route["landing_round_out"],time:seconds,desired_vs,
                    ship:verticalspeed,ship:velocity:surface:mag,landing_config,landing_minimum_pitch,true,pitch_for(),
                    landing_config["round_out_pitch_gain"],landing_config["round_out_response_lead"],terminal_route_debug["wheel_clearance"]).
                if terminal_route["landing_round_out"]["settling"] and not terminal_route:haskey("landing_settle_logged") {
                    set terminal_route["landing_settle_logged"] to true.
                    flight_log_event("landing_settle","clearance="+round(terminal_route_debug["wheel_clearance"],2)+
                        "|vertical_speed="+round(ship:verticalspeed,2)+"|wanted_vs="+round(desired_vs,2)+
                        "|along_track="+round(terminal_route_debug["along_track"],1)).
                }
                set terminal_route_debug["landing_trim_offset"] to terminal_route["landing_round_out"]["offset"].
                set terminal_route_debug["landing_wanted_pitch"] to terminal_route["landing_round_out"]["wanted"].
                set terminal_route["landing_pitch_acceleration"] to terminal_route["landing_round_out"]["acceleration"].
            } else {
                local pitch_control is terminal_landing_pitch_control(desired_vs,ship:verticalspeed,
                    ship:velocity:surface:mag,terminal_route["landing_flare_trim"],
                    terminal_route["landing_pitch_vs"],terminal_route["landing_pitch_command"],
                    terminal_route["landing_pitch_acceleration"],time:seconds-terminal_route["landing_pitch_time"],landing_config,
                    landing_minimum_pitch).
                set flare_pitch to pitch_control["command"].
                set terminal_route["landing_pitch_acceleration"] to pitch_control["acceleration"].
            }
            set terminal_route["landing_pitch_time"] to time:seconds.
            set terminal_route["landing_pitch_vs"] to ship:verticalspeed.
            set terminal_route["landing_pitch_command"] to flare_pitch.
        }
        if landing_ground_contact_seen {
            if landing_contact_time < 0 { set landing_contact_time to time:seconds. }
            if terminal_route["landing_rollout_time"] < 0 {
                set terminal_route["landing_rollout_pitch"] to max(landing_config["rollout_pitch"],
                    min(landing_config["maximum_turn_pitch"],pitch_for())).
                set terminal_route["landing_rollout_time"] to time:seconds.
            }
            set flare_pitch to terminal_landing_rollout_pitch(terminal_route["landing_rollout_pitch"],
                time:seconds-terminal_route["landing_rollout_time"],landing_config).
            local bounce_clearance is -99.
            if ship:status <> "LANDED" and ship:airspeed > landing_config["bounce_minimum_speed"] and
               terminal_route:haskey("landing_round_out") and terminal_route:haskey("landing_gear_legs") {
                set bounce_clearance to terminal_landing_wheel_clearance(alt:radar,terminal_route["landing_gear_legs"],
                    ship:up:vector,ship:facing:topvector).
                set terminal_route_debug["wheel_clearance"] to bounce_clearance.
            }
            if bounce_clearance > landing_config["bounce_clearance"] {
                set flare_pitch to terminal_landing_bounce_pitch(terminal_route["landing_round_out"],time:seconds,bounce_clearance,
                    ship:verticalspeed,ship:velocity:surface:mag,landing_config,pitch_for()).
                set terminal_route_debug["landing_trim_offset"] to terminal_route["landing_round_out"]["offset"].
            }
            set terminal_route["landing_rollout_pitch"] to flare_pitch.
            set terminal_route["landing_rollout_time"] to time:seconds.
        }
        flight_log_landing_contact(landing_ground_contact_seen,alt_ovr_runway,flare_pitch).
        // Keep approach geometry live through flare, contact, and rollout.
        if not landing_preflare_active {
            local landing_geometry is terminal_route_geometry().
            set terminal_route_debug["remaining_distance"] to landing_geometry["distance"].
            set terminal_route_debug["along_track"] to landing_geometry["along_track"].
            set terminal_route_debug["cross_track"] to landing_geometry["cross_track"].
            set terminal_route_debug["runway_heading_error"] to landing_geometry["heading_error"].
        }
        set dap["str_mode"] to "aerostr".
        set dap["aerostr"]["turn_pitch"] to flare_pitch.
        set dap["aerostr"]["distance_pitch"] to 0.
        // Follow the centreline rather than a runway-end point that moves
        // behind the aircraft. Bounded bank corrects drift during the flare.
        local centreline_course is terminal_centreline_course(runway_heading,runway_start,ship:geoposition,
            AVES["TerminalRoute"]).
        local centreline_track_error is normalized_heading_error(compass_for_prograde(),centreline_course).
        local centreline_command is terminal_landing_centreline_command(terminal_route_debug["cross_track"],
            centreline_track_error,alt_ovr_runway,ship:groundspeed,landing_ground_contact_seen,landing_config).
        local centreline_heading is centreline_course+centreline_command["heading_offset"].
        set dap["aerostr"]["turn_roll"] to centreline_command["bank"].
        set dap["aerostr"]["turn_heading"] to centreline_heading.
        // Rudder authority fades with speed: with nothing driving the nose
        // wheel the rollout drifted up to 10 m off centre (flights 357, 382).
        set landing_wheel_heading to centreline_heading.
        local wheel_steering_wanted is landing_ground_contact_seen and dap["dap_mode"] = "auto".
        if wheel_steering_wanted <> landing_wheel_steering {
            set landing_wheel_steering to wheel_steering_wanted.
            if wheel_steering_wanted { lock wheelsteering to landing_wheel_heading. }
            else { unlock wheelsteering. }
            flight_log_event("landing_wheel_steering","active="+wheel_steering_wanted+
                "|airspeed="+round(ship:airspeed,1)+
                "|cross_track="+round(terminal_route_debug["cross_track"],2)+
                "|heading="+round(centreline_heading,2)).
        }
        local landing_speed_scale is terminal_mass_speed_scale(ship:mass,AVES["TerminalRoute"]).
        local speed_assist is terminal_landing_speed_command(ship:airspeed,
            terminal_route["landing_speed_previous"],time:seconds-terminal_route["landing_speed_time"],
            landing_speed_scale,landing_ground_contact_seen,alt_ovr_runway,landing_config,
            AVES["TerminalRoute"]["ApproachSpeed"]["target_speed"],ship:verticalspeed).
        set terminal_route["landing_speed_previous"] to ship:airspeed.
        set terminal_route["landing_speed_time"] to time:seconds.
        // Hanging centimetres over the runway: thrust would only keep it there.
        if terminal_route:haskey("landing_settle_logged") { set speed_assist["command"] to 0. }
        set dapthrottle to speed_assist["command"].
        if dapthrottle > 0 {
            rapierson().
            togglerapiermode(body_landing_rapier_command("AIR")).
        } else if speed_assist["thrust_cutoff"] {
            rapiersoff().
        }
        set terminal_route_debug["throttle"] to dapthrottle.
        local landing_brake_command is landing_brake_decision(brakes,ship:airspeed,
            landing_ground_contact_seen,alt_ovr_runway,landing_config,landing_speed_scale).
        if landing_preflare_active {
            // The commit margin was validated with this configuration. Do
            // not retract a lift-producing brake/flap while arresting sink.
            set landing_brake_command to terminal_landing_config_brake(landing_preflare_brakes,
                ship:airspeed,landing_speed_scale,AVES["TerminalRoute"]).
            if not landing_brake_command { set landing_preflare_brakes to false. }
        }
        local roll_settling is false.
        if landing_ground_contact_seen {
            set roll_settling to terminal_rollout_roll_settling(landing_roll_settling,roll_for(),
                time:seconds-landing_contact_time,ship:groundspeed,
                calcdistance_m(runway_start,runway_end)+terminal_route_debug["along_track"],landing_config).
            if roll_settling { set landing_brake_command to false. }
        }
        if roll_settling <> landing_roll_settling {
            set landing_roll_settling to roll_settling.
            flight_log_event("landing_roll_settling","active="+roll_settling+
                "|roll="+round(roll_for(),2)+"|ground_speed="+round(ship:groundspeed,1)+
                "|cross_track="+round(terminal_route_debug["cross_track"],2)).
        }
        // Speed support and drag must not fight each other. A release stays
        // latched during committed preflare, so FAR can refresh the new state.
        if dapthrottle > 0 {
            set landing_brake_command to false.
            set landing_preflare_brakes to false.
        }
        flight_log_landing_speed(speed_assist,landing_brake_command,alt_ovr_runway).
        local brake_on_threshold is landing_config["brake_on_speed"]*landing_speed_scale.
        local brake_off_threshold is landing_config["brake_off_speed"]*landing_speed_scale.
        if landing_preflare_active {
            set brake_on_threshold to 0.
            set brake_off_threshold to (AVES["TerminalRoute"]["LandingCommit"]["minimum_speed"]+
                AVES["TerminalRoute"]["PreflareCommit"]["brake_release_speed_margin"])*landing_speed_scale.
        }
        local brake_reason is "speed_band".
        if landing_preflare_active { set brake_reason to "landing_config_hold". }
        if landing_ground_contact_seen {
            set brake_reason to "wheel_contact".
            if landing_roll_settling { set brake_reason to "roll_settling". }
        }
        if landing_brake_command <> brakes or terminal_route_debug["brake_mode"] <> "landing" or
           terminal_route_debug["brake_reason"] <> brake_reason {
            flight_log_approach_brake("landing",brake_reason,landing_brake_command,
                AVES["TerminalRoute"]["ApproachSpeed"]["target_speed"]*landing_speed_scale,
                brake_on_threshold,brake_off_threshold,terminal_route["energy_margin"]).
        }
        set terminal_route_debug["brake_mode"] to "landing".
        set terminal_route_debug["brake_reason"] to brake_reason.
        set terminal_route_debug["airbrake"] to landing_brake_command.
        if landing_brake_command { brakes on. } else { brakes off. }
        if ship:status = "SPLASHED" {
            if landing_water_since < 0 {
                set landing_water_since to time:seconds.
                flight_log_event("landing_water_contact","ground_speed="+round(ship:groundspeed,1)+
                    "|vertical_speed="+round(ship:verticalspeed,2)+
                    "|along_track="+round(terminal_route_debug["along_track"],1)+
                    "|cross_track="+round(terminal_route_debug["cross_track"],1)+"|throttle="+round(dapthrottle,2)).
            }
            local afloat_s is time:seconds-landing_water_since.
            if reentry_water_complete(ship:status,ship:groundspeed,afloat_s) {
                set recovery_result to lex("complete",true,"success",false,"reason","water_landing").
                flight_log_event("landing_outcome","success=False|reason=water_landing|along_track="+
                    round(terminal_route_debug["along_track"],1)+
                    "|cross_track="+round(terminal_route_debug["cross_track"],1)+
                    "|height="+round(alt_ovr_runway,1)+"|afloat_s="+round(afloat_s,1)+
                    "|ground_speed="+round(ship:groundspeed,1)).
                if reentry_preserve_propulsion {
                    set abort_state["active"] to false.
                    set abort_state["result"] to lex("success",false,"reason","water_landing").
                    flight_log_event("recovery_outcome","mode="+abort_state["mode"]+"|success=False|reason=water_landing").
                }
                set step to "end".
                log_status("Runway landing failed: in the water").
            }
        } else { set landing_water_since to -1. }
        // A momentary stall or a bounce can have near-zero airspeed while
        // still airborne.  Only wheel contact is a valid terminal condition.
        if reentry_ground_complete(ship:status,ship:groundspeed) {
            local stop_geometry is terminal_route_geometry().
            local stop_runway_length is calcdistance_m(runway_start,runway_end).
            local stop_cross_track is abs(stop_geometry["cross_track"]).
            // The 15 m speed-gate band is not the pavement. A stop on the
            // runway outside that band is off centerline, not off the runway.
            local on_pavement is stop_geometry["along_track"] <= 0 and
                stop_geometry["along_track"] >= -stop_runway_length and
                stop_cross_track <= landing_config["pavement_half_width"] and
                abs(stop_geometry["altitude"]) <= landing_config["touchdown_speed_gate_height"].
            local centered_stop is stop_cross_track <= landing_config["stop_cross_track"].
            local runway_stop_valid is on_pavement and centered_stop.
            local landing_result_reason is "landing_complete".
            if not on_pavement { set landing_result_reason to "off_runway_stop". }
            else if not centered_stop { set landing_result_reason to "off_centerline_stop". }
            set recovery_result to lex("complete",true,"success",runway_stop_valid,"reason",landing_result_reason).
            flight_log_event("landing_outcome","success="+runway_stop_valid+"|reason="+landing_result_reason+
                "|along_track="+round(stop_geometry["along_track"],1)+
                "|cross_track="+round(stop_geometry["cross_track"],1)+
                "|height="+round(stop_geometry["altitude"],1)).
            if reentry_preserve_propulsion {
                set abort_state["active"] to false.
                set abort_state["result"] to lex("success",runway_stop_valid,"reason",landing_result_reason).
                flight_log_event("recovery_outcome","mode="+abort_state["mode"]+
                    "|success="+runway_stop_valid+"|reason="+landing_result_reason).
            }
            set step to "end".
            if body_profile_has("wheeled_circuit") { terminal_route_park(). }
            if runway_stop_valid { log_status("Runway landing completed"). }
            else if on_pavement { log_status("Runway landing failed: stopped off centerline"). }
            else { log_status("Runway landing failed: stopped outside runway"). }
        }
        } // end landing owner guard
    }
    if defined terminal_route and terminal_route["laythe_handoff"] <> "" and
       (step = "TEAM" or step = "landing") {
        abort_set_fuel_dump(false).
        set dapthrottle to 0.
        dap:set_off().
        set recovery_result to lex("complete",true,"success",false,"reason",terminal_route["laythe_handoff"]).
        flight_log_event("laythe_pilot_handoff","phase="+terminal_route["phase"]+
            "|liquid_fuel="+round(ship:liquidfuel,1)+"|altitude="+round(ship:altitude,1)+
            "|along_track="+round(terminal_route["geometry"]["along_track"],1)+
            "|cross_track="+round(terminal_route["geometry"]["cross_track"],1)).
        set step to "end".
    }
    if step = "ATM_LAND" {
        if atm_powered_update() {
            if atm_land["duna_profile"] and recovery_result["reason"] <> "pilot_handoff" { dap:set_off(). }
            set step to "end".
        }
    }
    if step = "end" {
        if landing_wheel_steering {
            unlock wheelsteering.
            set landing_wheel_steering to false.
        }
        atm_duna_restore_roll_control().
        if not recovery_result["complete"] {
            set recovery_result to lex("complete",true,"success",false,"reason","recovery_ended_before_landing").
        }
        set running to false.
        local recovery_owns_cleanup is false.
        if defined abort_state {
            set recovery_owns_cleanup to abort_state:haskey("managed") and abort_state["managed"].
            if abort_state:haskey("mode") and abort_state["mode"] = "contingency_abort" {
                set recovery_owns_cleanup to true.
            }
        }
        // The Duna controller already cut thrust and restored engine limits.
        // A generic reset would re-enable the RAPIERs or relock pilot throttle.
        local laythe_runway_stopped is body_profile_has("wheeled_circuit") and landing_ground_contact_seen and
            reentry_ground_complete(ship:status,ship:groundspeed).
        if not recovery_owns_cleanup and not substep:startswith("duna_") and not laythe_runway_stopped and
           recovery_result["reason"] <> "laythe_fuel_handoff" and
           recovery_result["reason"] <> "pilot_handoff" { reset_sys(). }
        if reentry_preserve_propulsion and abort_state["result"]["reason"] <> "pilot_handoff" {
            set dapthrottle to 0.
            dap:set_off().
        }
        // The launcher keeps updating the DAP after this program. Hand a stopped craft over with the DAP off,
        // the throttle at zero and the brakes on. The abort and Duna controllers do this themselves.
        if not recovery_owns_cleanup and not substep:startswith("duna_") and not laythe_runway_stopped and
           recovery_result["reason"] <> "pilot_handoff" and
           reentry_ground_complete(ship:status,ship:groundspeed) { terminal_route_park(). }
        set warp to 0.
        update_readouts(true).
        if recovery_result["reason"] = "laythe_fuel_handoff" {
            log_status("Laythe: pilot control. Fuel below retry budget").
        } else {
            log_status("Recovery script ended").
        }
        clearGuis().
    }
    update_readouts().
    // Inputs of the return display, collected only when it paints.
    local display_page is return_display_due(console_mode).
    if display_page <> "" {
        // The TEAM interface is created only after the entry target is planned.
        // Keep the display input harmless during earlier deorbit/setup ticks.
        local entry_display_range_remaining is 0.
        if defined Team_interface {
            if Team_interface:haskey("target_latlng") {
                set entry_display_range_remaining to calcdistance_m(
                    ship:geoposition, Team_interface["target_latlng"]
                ).
            }
        }
        update_reentry_gui(lex(
            "mode", console_mode,
            "alt", ship:altitude,
            "spd", ship:airspeed,
            "prediction_path", entry_display_prediction_path["points"],
            "prediction_trace", entry_display_prediction_path["trace"],
            "prediction_path_valid", entry_display_prediction_path["valid"] and
                not basice_reentry_guidance,
            "range_remaining", entry_display_range_remaining,
            "roll", roll_for(),
            "mach", ADDONS:FAR:mach,
            "aoa", calc_aoa(),
            "l/d", cur_lift_to_drag()
        ),display_page).
        flight_log_return_display(return_display_state).
        flight_log_entry_display_mode(
            reentry_display_active_mode,
            entry_nominal_energy_height(ship:altitude,ship:airspeed),
            entry_display_range_remaining
        ).
    } else { return_display_work(). }
    if reentry_preserve_propulsion and abort_state["mode"] <> "contingency_abort" and
       abort_state["phase"] <> step {
        flight_log_event("recovery_phase","mode="+abort_state["mode"]+
            "|from="+abort_state["phase"]+"|to="+step).
        set abort_state["phase"] to step.
        set abort_state["phase_entered"] to time:seconds.
    }
    if not reentry_preserve_propulsion {
        if entry_fault_origin < 0 and ship:altitude < ship:body:atm:height { set entry_fault_origin to time:seconds. }
        engine_fault_test_tick(entry_fault_origin).
        engine_fault_test_mark().
    }
    heat_update().
    flight_log_tick("reentry",step,substep).
    wait 0.
}
}
}
