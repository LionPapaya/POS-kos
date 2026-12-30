// Structured flight telemetry for POS-kOS.
//
// Configure this before starting POS:
//   global POS_LOGGING_MODE is "none" | "low" | "medium" | "high".
// This file assigns a mode only when the pilot has not set one.  That
// default is none.
//
// All normal-flight records use the same CSV schema so the local replay UI
// can replay either medium (one sample per second) or high (one sample per
// control tick) logs.  Deliberately do not call this library from aerodynamic
// trajectory simulations: simulations must remain free of logging overhead.

if not(defined POS_LOGGING_MODE) {
    global POS_LOGGING_MODE is "none".
}

global POS_LOG_LEVEL is 0.
if POS_LOGGING_MODE = "low" { set POS_LOG_LEVEL to 1. }
if POS_LOGGING_MODE = "medium" { set POS_LOG_LEVEL to 2. }
if POS_LOGGING_MODE = "high" { set POS_LOG_LEVEL to 3. }
global POS_LOG_ASCENT_DISPLAY_TRANSITION_READY is true.

global POS_LOG_DIRECTORY is "/POS_logs".
global POS_LOG_FLIGHT_FILE is "".
global POS_LOG_EVENT_FILE is "".
// Version 15 adds entry reference-segment telemetry so continuous energy
// interpolation and monotonic trajectory progress can be verified in flight.
// Version 16 adds live-state predictive entry-bank telemetry.
// Version 17 adds signed candidate range residuals and active authority.
// Version 18 adds prediction-freeze and post-handoff TEAM blend telemetry.
// Version 19 adds high-energy TEAM final guidance telemetry.
// Version 20 adds terminal route work, clean-loss learning and brake forecast.
// Version 21 adds current-turn extra distance and brake-protected energy.
// Version 22 adds below-glide-slope turn pitch and fast-turn diagnostics.
// Version 25 adds entry recovery clocks and completed-solve timing.
// Version 26 adds final descent recovery, mass speed scaling and fuel dump floors.
// Version 27 adds terrain corridors, escape selection and departure waypoints.
// Version 29 adds predictive preflare, sink-arrest margins and descent propulsion mode.
// Version 30 distinguishes profile deficit from absolute arrest and records paired-fuel floors.
// Version 31 records the predictive sink-guidance blend separately from its pitch floor.
// Version 32 records bounded profile preview, retained altitude correction and FAR pull-up capability.
// Version 34 records preflare commitment and landing-controller ownership.
// Version 35 records committed pull-up state and remaining response allowance.
// Version 36 records the actual steering-manager target during landing.
// Version 37 records live LF/Ox and the active abort oxidizer reserve.
// Version 38 records runway-relative flare reference, arrest margin and pitch trim.
// Return GUI observations use events only; flight CSV schema/cadence stays unchanged.
// Version 40 adds smoothed baseline and protection handback command samples.
// Aerobrake data is passive live-flight evidence. It is called only from the
// assistant loop, never from an aero predictor. Medium samples at 1 Hz and
// high once per control tick, matching the established logger cost model.
global POS_LOG_AEROBRAKE is lex(
    "active",false,"entry_ut",-1,"entry_ap",0,"entry_target_pe",-1,
    "entry_actual_pe",0,"entry_predicted_ap",-1,"min_altitude",0,"max_q",0,"max_heat_proxy",0,
    "last_predicted_ap",0,"last_predicted_pe",0,"next_sample_ut",-1
).
// Version 41 adds the captured-final glideslope terrain watch, the go-around
// count and the powered-circuit climb command and ceiling. Version 42 appends
// the TEAM glide energy columns (airbrake fraction and deploy angle, glide
// ranges, loss scale, S-turn, route candidate) at the end of the row.
// Version 43 appends to them: every measured loss sample with the loss the
// polar gives for it (used by the learned scale or not), the planned loss, the
// protected speeds, and the inputs and result of the engine decision.
// Version 44 appends why the sink protection on final acted or did not: its
// trigger, what held it back, the seconds of height left, whether the preflare
// ahead can be flown and why not, the cross-track expected at the landing gate,
// and how much of the absolute-pitch law steers.
// Version 45 appends the attitude TEAM commands off prograde before and after
// the fast-flight limit, its sideslip part, and the bound that acted.
// Version 46 appends the centreline intercept on final: its heading offset, the
// roll-out bank and the distance it aims ahead.
global POS_LOG_SCHEMA_VERSION is 47.
global POS_LOG_RETURN_KEY is "".
global POS_LOG_RETURN_NEXT_SAMPLE is -1.
global POS_LOG_FLARE_CORRIDOR_ACTIVE is false.
global POS_LOG_ENTRY_BASIC_UT is -1.
global POS_LOG_ENTRY_SOLVER_DURATION is 0.
global POS_LOG_HEADERS_WRITTEN is false.
global POS_LOG_SESSION is "".
global POS_LOG_PROGRAM is "".
global POS_LOG_NEXT_SAMPLE_TIME is -1.
global POS_LOG_SAMPLE_INDEX is 0.
global POS_LOG_LAST_STEP is "".
global POS_LOG_LAST_SUBSTEP is "".
global POS_LOG_LAST_DAP_MODE is "".
global POS_LOG_LAST_STEERING_MODE is "".
global POS_LOG_LAST_ENTRY_DISPLAY_MODE is "".
global POS_LOG_ENTRY_TARGET_RECORDED is false.
global POS_LOG_LAST_ENVELOPE_STATE is "".
global POS_LOG_LAST_GPWS_STATE is "".
global POS_LOG_LAST_GPWS_REASON is "".
global POS_LOG_LAST_GPWS_GLIDESLOPE is "".
global POS_LOG_LAST_LANDING_SPEED_ASSIST is false.
global POS_LOG_LANDING_CONTACT is lex("status","","confirmed",false,"rebound_seen",false,
    "previous_vs",0,"previous_ut",-1).
global POS_LOG_LAST_TERRAIN_CHOICE is "".
global POS_LOG_TERRAIN_IDLE is false.
global POS_LOG_LAST_FUEL_DUMP is "".
global POS_LOG_LAST_PDI_STATE is "".
global POS_LOG_LAST_PDI_SATURATED is "".
global POS_LOG_LAST_PDI_FLIP_READY is "".
global POS_LOG_LAST_PDI_TERMINAL_DESCENT is "".
global POS_LOG_LAST_RENDEZVOUS_STATE is "".
global POS_LOG_LAST_BODY is "".
global POS_LOG_PDI_FIELDS is list(
    "valid","converged","tgo","position_error","velocity_error","ignition_ut",
    "predicted_clearance","predicted_final_mass","iterations","solution_age",
    "vertical_margin","horizontal_speed","saturated","flip_ready","flip_committed",
    "plane_error","node_dv","node_approved","steer_x","steer_y","steer_z",
    "command_valid","command_age","guidance_failures","alignment_error",
    "terminal_hold_height","terminal_descent_committed"
).
global POS_LOG_PDI is lex().
for pdi_field in POS_LOG_PDI_FIELDS { POS_LOG_PDI:add(pdi_field,0). }
global POS_LOG_RENDEZVOUS_FIELDS is list("target_distance","relative_speed","plane_error","phase","docking_ready").
global POS_LOG_RENDEZVOUS is lex("target_distance",0,"relative_speed",0,"plane_error",0,"phase","inactive","docking_ready",false).
global POS_LOG_TERMINAL_PITCH_FEEDFORWARD is 0.
global POS_LOG_TERMINAL_PITCH_SATURATED is false.
global POS_LOG_TERMINAL_PREFLARE_PULLUP_ACTIVE is false.
global POS_LOG_TERMINAL_PREFLARE_PULLUP_FRACTION is 0.
global POS_LOG_TERMINAL_HANDOFF_BLEND_ACTIVE is false.
global POS_LOG_TERMINAL_HANDOFF_BLEND_ELAPSED is 0.
global POS_LOG_TERMINAL_HANDOFF_RAW_AOA is 0.
global POS_LOG_TERMINAL_HANDOFF_RAW_BANK is 0.
global POS_LOG_TERMINAL_HIGH_ENERGY_FINAL_ACTIVE is false.
global POS_LOG_TERMINAL_HIGH_ENERGY_DESIRED_VS is 0.
global POS_LOG_TERMINAL_HIGH_ENERGY_PITCH_COMMAND is 0.
global POS_LOG_TERMINAL_HIGH_ENERGY_PID_OUTPUT is 0.
global POS_LOG_TERMINAL_HIGH_ENERGY_TIME_TO_AIM is 0.

function flight_log_pdi_header {
    local columns is "".
    for field in POS_LOG_PDI_FIELDS { set columns to columns+",pdi_"+field. }
    return columns.
}

function flight_log_pdi_columns {
    local columns is "".
    for field in POS_LOG_PDI_FIELDS { set columns to columns+","+POS_LOG_PDI[field]. }
    return columns.
}

function flight_log_rendezvous_header {
    local columns is "".
    for field in POS_LOG_RENDEZVOUS_FIELDS { set columns to columns+",rendezvous_"+field. }
    return columns+",terminal_profile_pitch_feedforward,terminal_pitch_saturated,"+
        "terminal_preflare_pullup_active,terminal_preflare_pullup_fraction,"+
        "terminal_handoff_blend_active,terminal_handoff_blend_elapsed,"+
        "terminal_handoff_raw_aoa,terminal_handoff_raw_bank,"+
        "terminal_high_energy_final_active,terminal_high_energy_desired_vs,"+
        "terminal_high_energy_pitch_command,terminal_high_energy_pid_output,"+
        "terminal_high_energy_time_to_aim".
}

function flight_log_rendezvous_columns {
    local columns is "".
    for field in POS_LOG_RENDEZVOUS_FIELDS { set columns to columns+","+POS_LOG_RENDEZVOUS[field]. }
    return columns+","+POS_LOG_TERMINAL_PITCH_FEEDFORWARD+","+POS_LOG_TERMINAL_PITCH_SATURATED+","+
        POS_LOG_TERMINAL_PREFLARE_PULLUP_ACTIVE+","+POS_LOG_TERMINAL_PREFLARE_PULLUP_FRACTION+","+
        POS_LOG_TERMINAL_HANDOFF_BLEND_ACTIVE+","+POS_LOG_TERMINAL_HANDOFF_BLEND_ELAPSED+","+
        POS_LOG_TERMINAL_HANDOFF_RAW_AOA+","+POS_LOG_TERMINAL_HANDOFF_RAW_BANK+","+
        POS_LOG_TERMINAL_HIGH_ENERGY_FINAL_ACTIVE+","+POS_LOG_TERMINAL_HIGH_ENERGY_DESIRED_VS+","+
        POS_LOG_TERMINAL_HIGH_ENERGY_PITCH_COMMAND+","+POS_LOG_TERMINAL_HIGH_ENERGY_PID_OUTPUT+","+
        POS_LOG_TERMINAL_HIGH_ENERGY_TIME_TO_AIM.
}

// Appended only at the logger's existing sample cadence. The planner never
// consumes this observer and trajectories do not call the logger.
function flight_log_terminal_energy_header {
    return ",terminal_energy_capture,terminal_energy_drag_work,terminal_energy_turn_work,"+
        "terminal_energy_reserve,terminal_energy_clean_loss,terminal_energy_margin_rate,terminal_energy_brake_margin,"+
        "terminal_energy_turn_extra_distance,terminal_energy_turn_reserve,"+
        "terminal_turn_pitch_limit_active,terminal_turn_pitch_raw_bias,"+
        "terminal_turn_pitch_gs_altitude,terminal_turn_pitch_bank,terminal_fast_turn_active,"+
        "terminal_turn_model_mode,terminal_turn_model_rate,terminal_turn_model_radius,"+
        "terminal_turn_model_loss,terminal_turn_model_required_radius,"+
        "terminal_turn_sample_age,terminal_turn_sample_altitude,"+
        "terminal_turn_sample_speed,terminal_turn_sample_pending,"+
        "terminal_descent_recovery_active,terminal_descent_recovery_elapsed,"+
        "terminal_descent_tracking_error,terminal_recovery_throttle_floor,"+
        "terminal_mass_speed_scale,terminal_dump_lf_floor,terminal_dump_ox_floor,terminal_fuel_dump_active,"+
        "terminal_preflare_anticipation_active,terminal_preflare_predictive_fraction,"+
        "terminal_preflare_arrest_distance,terminal_preflare_profile_deficit_height,"+
        "terminal_preflare_absolute_arrest_height,terminal_preflare_clearance_used,"+
        "terminal_preflare_clearance_margin,terminal_preflare_target_vertical_speed,"+
        "terminal_preflare_response_delay,terminal_preflare_vertical_deceleration,"+
        "terminal_descent_arrest_margin,terminal_descent_arrest_height,"+
        "terminal_dump_lf_paired_floor,terminal_propulsion_mode,terminal_propulsion_throttle,"+
        "terminal_preflare_pitch_floor_fraction,"+
        "terminal_preflare_preview_seconds,terminal_preflare_preview_distance,"+
        "terminal_preflare_preview_feedforward_vs,terminal_preflare_altitude_correction,"+
        "terminal_pullup_far_valid,terminal_pullup_far_age,terminal_pullup_far_lift,"+
        "terminal_pullup_far_raw_accel,terminal_pullup_far_accel,"+
        "terminal_landing_handoff_kind,terminal_preflare_commit_stable,"+
        "terminal_preflare_commit_margin,terminal_landing_preflare_active,"+
        "terminal_landing_pullup_active,terminal_landing_pullup_margin,terminal_landing_pullup_response_delay,"+
        "steering_manager_enabled,steering_manager_target_pitch,steering_manager_pitch_error,"+
        "terminal_liquid_fuel,terminal_oxidizer,terminal_abort_ox_reserve,"+
        "terminal_go_around_count,terminal_circuit_climb_vs,terminal_circuit_throttle_scale,terminal_circuit_ceiling".
}

// Read the target actually consumed by cooked steering, not just the DAP
// request. This is a passive sample at the existing low/medium/high cadence.
function flight_log_landing_steering_columns {
    if not(defined steeringmanager) { return ",False,0,0". }
    if not steeringmanager:hassuffix("ENABLED") or not steeringmanager:hassuffix("TARGET") or
       not steeringmanager:hassuffix("PITCHERROR") { return ",False,0,0". }
    return ","+steeringmanager:enabled+","+(90-vang(ship:up:vector,steeringmanager:target:forevector))+","+steeringmanager:pitcherror.
}

function flight_log_terminal_energy_columns {
    local abort_ox_reserve is 0.
    if defined abort_state and abort_state:haskey("ox_reserve") {
        set abort_ox_reserve to abort_state["ox_reserve"].
    }
    if not(defined terminal_route_debug) {
        return ",0,0,0,0,0,0,0,0,0,0,0,0,0,0,-1,0,0,0,0,-1,0,0,0,0,0,0,0,1,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,idle,0,0,0,0,0,0,0,-1,0,0,0,none,False,0,False,False,0,0"+
            flight_log_landing_steering_columns()+","+ship:liquidfuel+","+ship:oxidizer+","+abort_ox_reserve+",0,0,1,0".
    }
    local turn_pitch_active is 0.
    if terminal_route_debug["turn_pitch_limit_active"] { set turn_pitch_active to 1. }
    local fast_turn_active is 0.
    if terminal_route_debug["fast_turn_active"] { set fast_turn_active to 1. }
    local descent_recovery_active is 0.
    if terminal_route_debug["descent_recovery_active"] { set descent_recovery_active to 1. }
    local fuel_dump_active is 0.
    if terminal_route_debug["fuel_dump_active"] { set fuel_dump_active to 1. }
    local preflare_anticipation_active is 0.
    if terminal_route_debug["preflare_anticipation_active"] { set preflare_anticipation_active to 1. }
    local pullup_far_valid is 0.
    if terminal_route_debug["pullup_far_valid"] { set pullup_far_valid to 1. }
    return ","+terminal_route_debug["energy_capture"]+","+terminal_route_debug["energy_drag_work"]+","+
        terminal_route_debug["energy_turn_work"]+","+terminal_route_debug["energy_reserve"]+","+
        terminal_route_debug["energy_clean_loss"]+","+terminal_route_debug["energy_margin_rate"]+","+
        terminal_route_debug["energy_brake_margin"]+","+
        terminal_route_debug["energy_turn_extra_distance"]+","+terminal_route_debug["energy_turn_reserve"]+","+
        turn_pitch_active+","+terminal_route_debug["turn_pitch_raw_bias"]+","+
        terminal_route_debug["turn_pitch_gs_altitude"]+","+terminal_route_debug["turn_pitch_bank"]+","+
        fast_turn_active+","+terminal_route_debug["turn_model_mode"]+","+
        terminal_route_debug["turn_model_rate"]+","+terminal_route_debug["turn_model_radius"]+","+
        terminal_route_debug["turn_model_loss"]+","+terminal_route_debug["turn_model_required_radius"]+","+
        terminal_route_debug["turn_sample_age"]+","+terminal_route_debug["turn_sample_altitude"]+","+
        terminal_route_debug["turn_sample_speed"]+","+terminal_route_debug["turn_sample_pending"]+","+
        descent_recovery_active+","+terminal_route_debug["descent_recovery_elapsed"]+","+
        terminal_route_debug["descent_tracking_error"]+","+terminal_route_debug["recovery_throttle_floor"]+","+
        terminal_route_debug["mass_speed_scale"]+","+terminal_route_debug["dump_lf_floor"]+","+
        terminal_route_debug["dump_ox_floor"]+","+fuel_dump_active+","+
        preflare_anticipation_active+","+
        terminal_route_debug["preflare_predictive_fraction"]+","+
        terminal_route_debug["preflare_arrest_distance"]+","+
        terminal_route_debug["preflare_profile_deficit_height"]+","+
        terminal_route_debug["preflare_absolute_arrest_height"]+","+
        terminal_route_debug["preflare_clearance_used"]+","+
        terminal_route_debug["preflare_clearance_margin"]+","+
        terminal_route_debug["preflare_target_vertical_speed"]+","+
        terminal_route_debug["preflare_response_delay"]+","+
        terminal_route_debug["preflare_vertical_deceleration"]+","+
        terminal_route_debug["descent_arrest_margin"]+","+
        terminal_route_debug["descent_arrest_height"]+","+
        terminal_route_debug["dump_lf_paired_floor"]+","+
        terminal_route_debug["propulsion_mode"]+","+
        terminal_route_debug["propulsion_throttle"]+","+
        terminal_route_debug["preflare_pitch_floor_fraction"]+","+
        terminal_route_debug["preflare_preview_seconds"]+","+
        terminal_route_debug["preflare_preview_distance"]+","+
        terminal_route_debug["preflare_preview_feedforward_vs"]+","+
        terminal_route_debug["preflare_altitude_correction"]+","+
        pullup_far_valid+","+terminal_route_debug["pullup_far_age"]+","+
        terminal_route_debug["pullup_far_lift"]+","+
        terminal_route_debug["pullup_far_raw_accel"]+","+terminal_route_debug["pullup_far_accel"]+","+
        terminal_route_debug["landing_handoff_kind"]+","+terminal_route_debug["preflare_commit_stable"]+","+
        terminal_route_debug["preflare_commit_margin"]+","+terminal_route_debug["landing_preflare_active"]+","+
        terminal_route_debug["landing_pullup_active"]+","+terminal_route_debug["landing_pullup_margin"]+","+
        terminal_route_debug["landing_pullup_response_delay"]+flight_log_landing_steering_columns()+","+
        ship:liquidfuel+","+ship:oxidizer+","+abort_ox_reserve+","+
        terminal_route_debug["go_around_count"]+","+terminal_route_debug["circuit_climb_vs"]+","+
        terminal_route_debug["circuit_throttle_scale"]+","+terminal_route_debug["circuit_ceiling"].
}

function flight_log_entry_predictive_header {
    return ",entry_predictive_plan_bank,entry_predictive_bank,entry_predictive_lower_bank,"+
        "entry_predictive_lower_range_error,entry_predictive_lower_miss,entry_predictive_upper_bank,"+
        "entry_predictive_upper_range_error,entry_predictive_upper_miss,entry_predictive_authority,"+
        "entry_predictive_sensitivity,entry_predictive_valid,entry_predictive_frozen,entry_predictive_elapsed,"+
        "entry_predictive_next_update".
}

function flight_log_entry_predictive_columns {
    return ","+POS_LOG_ENTRY["predictive_plan_bank"]+","+POS_LOG_ENTRY["predictive_bank"]+","+
        POS_LOG_ENTRY["predictive_lower_bank"]+","+POS_LOG_ENTRY["predictive_lower_range_error"]+","+
        POS_LOG_ENTRY["predictive_lower_miss"]+","+POS_LOG_ENTRY["predictive_upper_bank"]+","+
        POS_LOG_ENTRY["predictive_upper_range_error"]+","+POS_LOG_ENTRY["predictive_upper_miss"]+","+
        POS_LOG_ENTRY["predictive_authority"]+","+
        POS_LOG_ENTRY["predictive_sensitivity"]+","+POS_LOG_ENTRY["predictive_valid"]+","+
        POS_LOG_ENTRY["predictive_frozen"]+","+
        POS_LOG_ENTRY["predictive_elapsed"]+","+POS_LOG_ENTRY["predictive_next_update"].
}

function flight_log_capture_rendezvous {
    parameter target_vessel, phase, planned_nodes, docking_ready.
    if POS_LOG_LEVEL < 1 { return. }
    local distance is (target_vessel:position-ship:position):mag.
    local relative_speed is (target_vessel:velocity:orbit-ship:velocity:orbit):mag.
    local plane_error is abs(target_vessel:orbit:inclination-ship:orbit:inclination).
    local state is phase+"|"+docking_ready.
    if state <> POS_LOG_LAST_RENDEZVOUS_STATE {
        flight_log_event("rendezvous_state","phase="+phase+"|planned_nodes="+planned_nodes+"|docking_ready="+docking_ready).
        set POS_LOG_LAST_RENDEZVOUS_STATE to state.
    }
    if POS_LOG_LEVEL < 2 { return. }
    if POS_LOG_LEVEL = 2 and time:seconds < POS_LOG_NEXT_SAMPLE_TIME { return. }
    set POS_LOG_RENDEZVOUS["target_distance"] to distance.
    set POS_LOG_RENDEZVOUS["relative_speed"] to relative_speed.
    set POS_LOG_RENDEZVOUS["plane_error"] to plane_error.
    set POS_LOG_RENDEZVOUS["phase"] to phase.
    set POS_LOG_RENDEZVOUS["docking_ready"] to docking_ready.
}

function flight_log_capture_pdi {
    parameter telemetry, reason.
    if POS_LOG_LEVEL < 1 { return. }
    local state is telemetry["valid"]+"|"+telemetry["converged"]+"|"+reason.
    if state <> POS_LOG_LAST_PDI_STATE {
        flight_log_event("pdi_solution_state","state="+state).
        set POS_LOG_LAST_PDI_STATE to state.
    }
    if telemetry["saturated"]:tostring <> POS_LOG_LAST_PDI_SATURATED {
        flight_log_event("pdi_thrust_saturation","active="+telemetry["saturated"]+"|vertical_margin="+telemetry["vertical_margin"]).
        set POS_LOG_LAST_PDI_SATURATED to telemetry["saturated"]:tostring.
    }
    if telemetry["flip_ready"]:tostring <> POS_LOG_LAST_PDI_FLIP_READY {
        flight_log_event("pdi_flip_gate","ready="+telemetry["flip_ready"]+"|horizontal_speed="+telemetry["horizontal_speed"]).
        set POS_LOG_LAST_PDI_FLIP_READY to telemetry["flip_ready"]:tostring.
    }
    if telemetry["terminal_descent_committed"]:tostring <> POS_LOG_LAST_PDI_TERMINAL_DESCENT {
        flight_log_event("pdi_terminal_descent_commit","active="+telemetry["terminal_descent_committed"]+
            "|hold_height="+telemetry["terminal_hold_height"]+"|horizontal_speed="+telemetry["horizontal_speed"]).
        set POS_LOG_LAST_PDI_TERMINAL_DESCENT to telemetry["terminal_descent_committed"]:tostring.
    }
    if POS_LOG_LEVEL < 2 { return. }
    if POS_LOG_LEVEL = 2 and time:seconds < POS_LOG_NEXT_SAMPLE_TIME { return. }
    for field in POS_LOG_PDI_FIELDS { set POS_LOG_PDI[field] to telemetry[field]. }
}
global POS_LOG_RUNWAY is lex(
    "location","unknown","number","unknown","start_lat",0,"start_lng",0,
    "end_lat",0,"end_lng",0,"heading",0,"altitude",0
).
global POS_LOG_TARGET is lex("lat",0,"lng",0,"altitude",0).
global POS_LOG_ENTRY is lex(
    "reference_lat",0,"reference_lng",0,"reference_altitude",0,"reference_speed",0,
    "energy_reference",0,"energy_actual",0,"energy_error",0,"heading_error",0,
    "bank_command",0,"time_to_interface",0,"turn_side","","lift_to_drag",0,
    "segment_start_time",0,"segment_end_time",0,"segment_fraction",0,"segment_cross_track",0,
    "predictive_plan_bank",0,"predictive_bank",0,"predictive_lower_bank",0,
    "predictive_lower_range_error",0,"predictive_lower_miss",0,"predictive_upper_bank",0,
    "predictive_upper_range_error",0,"predictive_upper_miss",0,"predictive_authority",0,
    "predictive_sensitivity",0,"predictive_valid",false,"predictive_frozen",false,"predictive_elapsed",0,
    "predictive_next_update",0
).
// Vacuum guidance is captured only by the live landing script.  Keeping this
// state in the logger (rather than in the guidance calculations) preserves the
// no-logging contract of simulations and lets medium/high logs explain a
// missed landing or an early/late braking burn.
global POS_LOG_VACUUM is lex(
    "phase","inactive","target_lat",0,"target_lng",0,"target_altitude",0,
    "target_distance",0,"surface_clearance",0,"surface_speed",0,
    "vertical_speed_target",0,"throttle_command",0,"stopping_distance",0,
    "available_acceleration",0,"tail_contact",false,"gear_pitch_target",0
).
global POS_LOG_VACUUM_ASCENT is lex(
    "phase","inactive","target_altitude",0,"target_inclination",0,"launch_heading",0,
    "surface_clearance",0,"vertical_speed",0,"horizontal_speed",0,"target_pitch",0,
    "attitude_error",0,"nerv_twr",0,"rapier_kick_active",false,
    "predicted_apoapsis",0,"predicted_periapsis",0,"node_dv",0,"node_eta",0
).

function flight_log_vacuum_ascent_header {
    return ",vacuum_ascent_phase,vacuum_ascent_target_altitude,vacuum_ascent_target_inclination,"+
        "vacuum_ascent_launch_heading,vacuum_ascent_surface_clearance,vacuum_ascent_vertical_speed,"+
        "vacuum_ascent_horizontal_speed,vacuum_ascent_target_pitch,vacuum_ascent_attitude_error,"+
        "vacuum_ascent_nerv_twr,vacuum_ascent_rapier_kick_active,vacuum_ascent_predicted_apoapsis,"+
        "vacuum_ascent_predicted_periapsis,vacuum_ascent_node_dv,vacuum_ascent_node_eta".
}

function flight_log_write_headers {
    if POS_LOG_HEADERS_WRITTEN { return. }
    log "schema,session,ut,mission_time,sample,program,body,step,substep,dap_mode,steering_mode,vessel_status,rapier_mode,rapiers_active,nervs_active,wheel_brakes,rcs_actual,sas_actual,latitude,longitude,altitude,radar_altitude,airspeed,surface_speed,vertical_speed,surface_velocity_x,surface_velocity_y,surface_velocity_z,acceleration_x,acceleration_y,acceleration_z,pitch,heading,roll,facing_x,facing_y,facing_z,mass,thrust,dynamic_pressure,mach,throttle_command,throttle_actual,aoa_actual,aoa_target,bank_target,smooth_aoa,smooth_bank,base_pitch,aerostr_target_pitch,aerostr_target_roll,aerostr_turn_pitch,aerostr_turn_heading,envelope_state,envelope_regime,envelope_max_aoa,envelope_max_bank,envelope_min_throttle,envelope_rcs_assist,gpws_state,gpws_worst_clearance,gpws_required_clearance,gpws_clearance_margin,gpws_clear_timer,gpws_next_scan_ut,gpws_pullup_active,terminal_phase,terminal_profile_region,terminal_profile_altitude,terminal_profile_gradient,terminal_profile_error,terminal_profile_feedforward_vs,terminal_side,terminal_hold_laps,terminal_target_distance,terminal_remaining_distance,terminal_target_altitude,terminal_along_track,terminal_cross_track,terminal_energy_margin,terminal_target_energy,terminal_runway_heading_error,terminal_target_vs,landing_target_vs,landing_flare_fraction,terminal_pitch_bias,terminal_target_aoa,terminal_throttle,terminal_airbrake,terminal_gear,terminal_landing_stable,terminal_go_around_reason,terminal_pid_output,target_latitude,target_longitude,target_altitude,entry_reference_latitude,entry_reference_longitude,entry_reference_altitude,entry_reference_speed,entry_energy_reference,entry_energy_actual,entry_energy_error,entry_heading_error,entry_bank_command,entry_time_to_interface,entry_turn_side,entry_lift_to_drag,entry_segment_start_time,entry_segment_end_time,entry_segment_fraction,entry_segment_cross_track,runway_start_latitude,runway_start_longitude,runway_end_latitude,runway_end_longitude,runway_heading,runway_altitude,dap_dt,aerostr_target_direction,aerostr_turn_roll,aerostr_distance_pitch,aerostr_pitch,aerostr_roll,aerostr_heading,aoa_pitch_command,aoa_yaw_command,aoa_roll_command,css_pitch_output,css_yaw_output,css_roll_output,css_last_roll,css_last_aoa,envelope_last_aoa,envelope_last_speed,envelope_last_pitch_error,envelope_pitchdown_timer,envelope_authority_timer,envelope_upset_timer,envelope_stable_timer,envelope_restore_steering,vacuum_phase,vacuum_target_latitude,vacuum_target_longitude,vacuum_target_altitude,vacuum_target_distance,vacuum_surface_clearance,vacuum_surface_speed,vacuum_target_vertical_speed,vacuum_throttle,vacuum_stopping_distance,vacuum_available_acceleration,vacuum_tail_contact,vacuum_gear_pitch_target" + flight_log_vacuum_ascent_header() + flight_log_pdi_header() + flight_log_rendezvous_header() + flight_log_entry_predictive_header() + flight_log_terminal_energy_header() + flight_log_flare_header() + flight_log_entry_recovery_header() + flight_log_terrain_header() + flight_log_dap_smoothing_header() + flight_log_glide_energy_header() + flight_log_team_attitude_header() + flight_log_final_intercept_header() + flight_log_heat_header() to POS_LOG_FLIGHT_FILE.
    log "schema,session,ut,mission_time,program,event,detail" to POS_LOG_EVENT_FILE.
    set POS_LOG_HEADERS_WRITTEN to true.
}

// Choose a brand-new directory before a flight starts.  Keeping each flight's
// two files together prevents accidental concatenation and makes the replay
// input unambiguous.  The current filesystem is always volume 0, so the
// calculation needs only the folder and file names.
function flight_log_choose_files {
    local log_root is "/POS_logs".
    if not exists(log_root) { createdir(log_root). }
    local sequence is 1.
    local relative_directory is log_root + "/flight_" + sequence.
    until not exists(relative_directory) {
        set sequence to sequence + 1.
        set relative_directory to log_root + "/flight_" + sequence.
    }
    createdir(relative_directory).
    set POS_LOG_DIRECTORY to relative_directory.
    set POS_LOG_FLIGHT_FILE to POS_LOG_DIRECTORY + "/flight.csv".
    set POS_LOG_EVENT_FILE to POS_LOG_DIRECTORY + "/events.csv".
    set POS_LOG_SESSION to "flight_" + sequence.
    set POS_LOG_HEADERS_WRITTEN to false.
}

// Events are intentionally a narrow, pipe-delimited detail field.  Do not put
// comma-separated free text here; these files are also valid CSV files.
// approach_brake events record mode, protection and command changes at every log
// level; existing airspeed, wheel_brakes, terminal_airbrake and energy samples
// provide the medium/high-rate trace without changing the sample schema.
// Observe every live landing tick, emitting only contact/rebound transitions.
// A low-height sink reversal is evidence, never permission to declare contact.
// Keep the preceding sample so impact sink is not replaced by post-impact VS.
// Passive samples use the existing performance-level cadence. Low mode
// additionally gets only corridor activation/threshold-crossing transitions.
function flight_log_flare_header {
    return ",landing_corridor_active,landing_reference_height,landing_corridor_vs,landing_clearance_margin,landing_trim_pitch,landing_position_vs,"+
        "landing_wheel_clearance,landing_trim_offset,landing_wanted_pitch".
}
function flight_log_flare_columns {
    if not (defined terminal_route_debug) { return ",False,0,0,0,0,0,-99,0,0". }
    return ","+terminal_route_debug["flare_corridor_active"]+","+
        terminal_route_debug["flare_reference_height"]+","+terminal_route_debug["flare_corridor_vs"]+","+
        terminal_route_debug["flare_clearance_margin"]+","+terminal_route_debug["flare_trim_pitch"]+","+
        terminal_route_debug["flare_position_vs"]+","+terminal_route_debug["wheel_clearance"]+","+
        terminal_route_debug["landing_trim_offset"]+","+terminal_route_debug["landing_wanted_pitch"].
}
function flight_log_flare_transition {
    if POS_LOG_LEVEL < 1 or not (defined terminal_route_debug) { return. }
    local active_corridor is terminal_route_debug["flare_corridor_active"].
    if active_corridor = POS_LOG_FLARE_CORRIDOR_ACTIVE { return. }
    flight_log_event("landing_corridor_state","active="+active_corridor+
        "|along_track="+terminal_route_debug["along_track"]+
        "|reference_height="+terminal_route_debug["flare_reference_height"]+
        "|desired_vs="+terminal_route_debug["landing_desired_vs"]+
        "|clearance_margin="+terminal_route_debug["flare_clearance_margin"]+
        "|trim_pitch="+terminal_route_debug["flare_trim_pitch"]).
    set POS_LOG_FLARE_CORRIDOR_ACTIVE to active_corridor.
}

// Low mode records the final selected command once per flare. Existing
// medium/high samples retain desired sink, position sink and corridor sink.
function flight_log_landing_flare_command {
    parameter flare_vs, selected_vs, runway_height, along_track.
    if POS_LOG_LEVEL < 1 { return. }
    flight_log_event("landing_flare_command","flare_vs="+round(flare_vs,3)+
        "|selected_vs="+round(selected_vs,3)+"|position_vs="+round(terminal_route_debug["flare_position_vs"],3)+
        "|corridor_vs="+round(terminal_route_debug["flare_corridor_vs"],3)+
        "|height="+round(runway_height,2)+"|along_track="+round(along_track,1)+
        "|wheel_clearance="+round(terminal_route_debug["wheel_clearance"],2)+
        "|trim_offset="+round(terminal_route_debug["landing_trim_offset"],2)+
        "|vertical_speed="+round(ship:verticalspeed,3)).
}

function flight_log_landing_contact {
    parameter confirmed_contact, runway_height, pitch_command.
    if POS_LOG_LEVEL < 1 { return. }
    flight_log_flare_transition().
    local observed_status is ship:status.
    local contact_state is "".
    if confirmed_contact and not POS_LOG_LANDING_CONTACT["confirmed"] { set contact_state to "touchdown". }
    if confirmed_contact and POS_LOG_LANDING_CONTACT["confirmed"] and
       observed_status <> POS_LOG_LANDING_CONTACT["status"] {
        set contact_state to "recontact".
        if observed_status = "FLYING" { set contact_state to "bounce". }
    }
    local sample_dt is time:seconds-POS_LOG_LANDING_CONTACT["previous_ut"].
    if not confirmed_contact and not POS_LOG_LANDING_CONTACT["rebound_seen"] and
       sample_dt > 0 and sample_dt <= 1 and runway_height <= AVES["Landing"]["wheel_brake_altitude"] and
       POS_LOG_LANDING_CONTACT["previous_vs"] < -2 and ship:verticalspeed > 1 {
        set contact_state to "unconfirmed_rebound".
        set POS_LOG_LANDING_CONTACT["rebound_seen"] to true.
    }
    if contact_state <> "" {
        flight_log_event("landing_contact_state","state="+contact_state+"|vessel_status="+observed_status+
            "|confirmed="+confirmed_contact+"|height="+round(runway_height,2)+
            "|previous_vertical_speed="+round(POS_LOG_LANDING_CONTACT["previous_vs"],2)+
            "|vertical_speed="+round(ship:verticalspeed,2)+"|sample_dt="+round(sample_dt,3)+
            "|airspeed="+round(ship:airspeed,2)+"|pitch="+round(pitch_for(),2)+
            "|pitch_command="+round(pitch_command,2)+"|thrust="+round(ship:thrust,2)+
            "|latitude="+ship:geoposition:lat+"|longitude="+ship:geoposition:lng).
    }
    set POS_LOG_LANDING_CONTACT["confirmed"] to confirmed_contact.
    set POS_LOG_LANDING_CONTACT["status"] to observed_status.
    set POS_LOG_LANDING_CONTACT["previous_vs"] to ship:verticalspeed.
    set POS_LOG_LANDING_CONTACT["previous_ut"] to time:seconds.
}

// Low mode records only assist transitions. Medium/high already sample
// actual/requested throttle, airspeed, clearance and brake state at cadence.
function flight_log_landing_speed {
    parameter assist, brake_command, runway_height.
    if POS_LOG_LEVEL < 1 { return. }
    local active_assist is assist["command"] > 0.
    if active_assist = POS_LOG_LAST_LANDING_SPEED_ASSIST { return. }
    set POS_LOG_LAST_LANDING_SPEED_ASSIST to active_assist.
    flight_log_event("landing_speed_assist","active="+active_assist+
        "|airspeed="+round(ship:airspeed,2)+"|target_speed="+round(assist["target"],2)+
        "|predicted_speed="+round(assist["predicted"],2)+"|throttle="+round(assist["command"],3)+
        "|brakes="+brake_command+"|height="+round(runway_height,1)+
        "|vertical_speed="+round(ship:verticalspeed,2)).
}

function flight_log_approach_brake {
    parameter control_mode, change_reason, brake_command, speed_reference,
        engage_speed, release_speed, energy_error, brake_margin is 0,
        required_energy is 0, turn_extra_distance is 0, turn_reserve is 0.
    if POS_LOG_LEVEL < 1 { return. }
    flight_log_event("approach_brake","mode="+control_mode+"|reason="+change_reason+
        "|command="+brake_command+"|airspeed="+round(ship:airspeed,2)+
        "|reference_speed="+speed_reference+"|engage_speed="+engage_speed+
        "|release_speed="+release_speed+"|energy_margin="+round(energy_error,2)+
        "|brake_margin="+round(brake_margin,2)+"|required_energy="+round(required_energy,2)+
        "|turn_extra_distance="+round(turn_extra_distance,2)+"|turn_reserve="+round(turn_reserve,2)+
        "|vertical_speed="+round(ship:verticalspeed,2)+"|vessel_status="+ship:status).
}

function flight_log_event {
    parameter event_name, detail is "".
    if POS_LOG_LEVEL < 1 or POS_LOG_SESSION = "" { return. }
    local csv_detail is detail:replace(",",";").
    log POS_LOG_SCHEMA_VERSION + "," + POS_LOG_SESSION + "," + time:seconds + "," + missiontime + "," + POS_LOG_PROGRAM + "," + event_name + "," + csv_detail to POS_LOG_EVENT_FILE.
}

// What the FTE-1 valves did with a dump command, as opposed to the guidance
// decision in terminal_fuel_dump and contingency_fuel_dump. The command repeats
// every control tick, so log only a changed command, valve count or failure.
// Events only, at every level above none; the flight CSV schema is unchanged.
function flight_log_fuel_dump {
    parameter enabled, applied_count, valve_count, dump_failure.
    if POS_LOG_LEVEL < 1 { return. }
    local dump_state is "enabled="+enabled+"|applied="+applied_count+"|valves="+valve_count.
    if dump_failure <> "" { set dump_state to "reason="+dump_failure+"|"+dump_state. }
    if dump_state = POS_LOG_LAST_FUEL_DUMP { return. }
    set POS_LOG_LAST_FUEL_DUMP to dump_state.
    local event_name is "fuel_dump_set".
    if dump_failure <> "" { set event_name to "fuel_dump_unavailable". }
    flight_log_event(event_name,dump_state+"|lf="+round(ship:liquidfuel,1)+
        "|ox="+round(ship:oxidizer,1)+"|mass="+round(ship:mass,2)).
}

// Once per selected entry/target, never in a predictor or GUI refresh loop.
function flight_log_entry_charts {
    parameter pages.
    if POS_LOG_LEVEL < 1 { return. }
    for page in pages {
        flight_log_event("entry_chart_selected","page="+page["number"]+
            "|image="+page["image"]+"|energy_min="+page["energy_min"]+
            "|energy_max="+page["energy_max"]+"|range_min="+page["range_min"]+
            "|range_max="+page["range_max"]+"|fits="+page["fits"]).
    }
}

// TEAM glide energy management. Passive: read from terminal_route_debug at
// the existing sample cadence; the planner never reads the logger.
function flight_log_glide_energy_header {
    return ",terminal_glide_active,terminal_glide_class,terminal_brake_fraction,terminal_brake_request,"+
        "terminal_brake_angle,terminal_brake_angle_applied,terminal_brake_variable,terminal_brake_authority,"+
        "terminal_glide_loss_scale,terminal_glide_range_clean,terminal_glide_range_nominal,terminal_glide_range_full,"+
        "terminal_glide_route_distance,terminal_glide_target_energy,terminal_glide_nominal_error,"+
        "terminal_glide_excess_energy,terminal_glide_natural_altitude,terminal_glide_vs_command,"+
        "terminal_glide_vertical_reference,terminal_glide_measured_loss,terminal_glide_predicted_loss,"+
        "terminal_s_turn_active,terminal_s_turn_offset,terminal_route_extension,terminal_route_candidate,"+
        "terminal_shortest_glide_margin,terminal_shortest_glide_distance,"+
        "terminal_glide_sample_loss,terminal_glide_sample_model,terminal_glide_sample_used,"+
        "terminal_glide_planned_loss,terminal_glide_turn_reserve,terminal_glide_level_aoa,"+
        "terminal_glide_guard_speed,terminal_glide_floor_speed,terminal_assist_margin,terminal_assist_deadband,"+
        "terminal_assist_energy_request,terminal_assist_speed_request,terminal_assist_reason,"+
        "terminal_descent_trigger,terminal_descent_held,terminal_descent_reserve_seconds,terminal_preflare_sound,"+
        "terminal_preflare_sound_reason,terminal_preflare_gate_cross_track,terminal_level_pitch_fraction".
}

function flight_log_glide_energy_columns {
    if not(defined terminal_route_debug) or not terminal_route_debug:haskey("glide_active") {
        return ",False,inactive,0,0,0,-1,False,0,1,0,0,0,0,0,0,0,0,0,none,0,0,False,0,0,none,0,0,0,0,False,0,0,0,0,0,0,0,0,0,idle,none,none,0,False,not_on_preflare_final,0,0".
    }
    local applied_angle is -1.
    if defined terminal_airbrake_actuator { set applied_angle to terminal_airbrake_actuator["angle"]. }
    local d is terminal_route_debug.
    return ","+d["glide_active"]+","+d["glide_class"]+","+d["brake_fraction"]+","+d["brake_request"]+","+
        d["brake_angle"]+","+applied_angle+","+d["brake_variable"]+","+d["brake_authority"]+","+
        d["glide_loss_scale"]+","+d["glide_range_clean"]+","+d["glide_range_nominal"]+","+d["glide_range_full"]+","+
        d["glide_route_distance"]+","+d["glide_target_energy"]+","+d["glide_nominal_error"]+","+
        d["glide_excess_energy"]+","+d["glide_natural_altitude"]+","+d["glide_vs_command"]+","+
        d["glide_vertical_reference"]+","+d["glide_measured_loss"]+","+d["glide_predicted_loss"]+","+
        d["s_turn_active"]+","+d["s_turn_offset"]+","+d["route_extension"]+","+d["route_candidate"]+","+
        d["shortest_glide_margin"]+","+d["shortest_glide_distance"]+","+
        d["glide_sample_loss"]+","+d["glide_sample_model"]+","+d["glide_sample_used"]+","+
        d["glide_planned_loss"]+","+d["glide_turn_reserve"]+","+d["glide_level_aoa"]+","+
        d["glide_guard_speed"]+","+d["glide_floor_speed"]+","+d["assist_margin"]+","+d["assist_deadband"]+","+
        d["assist_energy"]+","+d["assist_speed"]+","+d["assist_reason"]+","+
        d["descent_recovery_trigger"]+","+d["descent_recovery_held"]+","+d["descent_reserve_seconds"]+","+
        d["preflare_sound"]+","+d["preflare_sound_reason"]+","+d["preflare_gate_cross_track"]+","+d["level_pitch_fraction"].
}

// Meaningful while TEAM steers in the aoa mode; angles in degrees off prograde.
function flight_log_team_attitude_header {
    return ",dap_team_limit_reason,dap_team_raw_incidence,dap_team_applied_incidence,dap_team_raw_sideslip,dap_team_applied_sideslip".
}

function flight_log_team_attitude_columns {
    local aoa_state is dap["aoa"].
    return ","+aoa_state["limit_reason"]+","+aoa_state["raw_incidence"]+","+aoa_state["applied_incidence"]+
        ","+aoa_state["raw_sideslip"]+","+aoa_state["applied_sideslip"].
}

// The heat model of heat.ks, which not every program loads.
function flight_log_heat_header {
    return ",heat_level,heat_part,heat_cockpit_skin,heat_cockpit_core,heat_airbrake_skin,heat_airbrake_core,"+
        "heat_airbrake_level,heat_airbrake_ahead,heat_airbrake_ok,heat_panel_skin".
}
function flight_log_heat_columns {
    if not (defined heat_state) or not heat_state["ready"] { return ",0,none,0,0,0,0,0,0,true,0". }
    local parts is heat_state["parts"].
    local row is ","+round(heat_state["level"],3)+","+heat_state["worst"].
    if parts:haskey("cockpit") { set row to row+","+round(parts["cockpit"]["skin"])+","+round(parts["cockpit"]["core"]). }
    else { set row to row+",0,0". }
    if parts:haskey("airbrake") {
        set row to row+","+round(parts["airbrake"]["skin"])+","+round(parts["airbrake"]["core"])+
            ","+round(parts["airbrake"]["level"],3).
    } else { set row to row+",0,0,0". }
    set row to row+","+round(heat_state["brake_ahead"],3)+","+heat_state["brake_ok"].
    if parts:haskey("panel") { return row+","+round(parts["panel"]["skin"]). }
    return row+",0".
}

// The centreline intercept on a gliding final: heading offset from the
// centreline, roll-out bank added to the heading-error bank, distance aimed
// ahead. Zero outside it; the aerostr final ignores the bank.
function flight_log_final_intercept_header {
    return ",terminal_final_intercept_offset,terminal_final_intercept_bank,terminal_final_intercept_lookahead".
}

function flight_log_final_intercept_columns {
    if not(defined terminal_route_debug) or not terminal_route_debug:haskey("final_intercept_offset") { return ",0,0,0". }
    return ","+terminal_route_debug["final_intercept_offset"]+","+terminal_route_debug["final_intercept_bank"]+
        ","+terminal_route_debug["final_intercept_lookahead"].
}

function flight_log_dap_smoothing_header {
    return ",dap_requested_baseline,dap_smoothed_baseline,protection_handback_active,protection_owns_steering,handback_raw_pitch,handback_raw_yaw,handback_raw_bank,handback_applied_pitch,handback_applied_yaw,handback_applied_bank".
}

// Called only by the existing medium/high flight sampler, preserving cadence.
// Applied fields are meaningful while protection or handback owns steering.
function flight_log_dap_smoothing_columns {
    local handoff is dap["handoff"].
    return ","+dap["aoa"]["requested_base_pitch"]+","+dap["aoa"]["smooth_base_pitch"]+
        ","+handoff["active"]+","+handoff["protected"]+","+handoff["raw_pitch"]+
        ","+handoff["raw_yaw"]+","+handoff["raw_bank"]+","+handoff["pitch"]+
        ","+handoff["yaw"]+","+handoff["bank"].
}

function flight_log_begin {
    parameter program_name.
    set POS_LOG_PROGRAM to program_name.
    set POS_LOG_RETURN_KEY to "".
    set POS_LOG_RETURN_NEXT_SAMPLE to -1.
    set POS_LOG_ENTRY_BASIC_UT to -1.
    set POS_LOG_ENTRY_SOLVER_DURATION to 0.
    set POS_LOG_FLARE_CORRIDOR_ACTIVE to false.
    if POS_LOG_LEVEL = 0 { return. }
    flight_log_choose_files().
    set POS_LOG_RUNWAY to lex(
        "location","unknown","number","unknown","start_lat",0,"start_lng",0,
        "end_lat",0,"end_lng",0,"heading",0,"altitude",0
    ).
    set POS_LOG_TARGET to lex("lat",0,"lng",0,"altitude",0).
    set POS_LOG_ENTRY_TARGET_RECORDED to false.
    set POS_LOG_ENTRY to lex(
        "reference_lat",0,"reference_lng",0,"reference_altitude",0,"reference_speed",0,
        "energy_reference",0,"energy_actual",0,"energy_error",0,"heading_error",0,
        "bank_command",0,"time_to_interface",0,"turn_side","","lift_to_drag",0,
        "segment_start_time",0,"segment_end_time",0,"segment_fraction",0,"segment_cross_track",0,
        "predictive_plan_bank",0,"predictive_bank",0,"predictive_lower_bank",0,
        "predictive_lower_range_error",0,"predictive_lower_miss",0,"predictive_upper_bank",0,
        "predictive_upper_range_error",0,"predictive_upper_miss",0,"predictive_authority",0,
        "predictive_sensitivity",0,"predictive_valid",false,"predictive_frozen",false,"predictive_elapsed",0,
        "predictive_next_update",0
    ).
    set POS_LOG_VACUUM to lex(
        "phase","inactive","target_lat",0,"target_lng",0,"target_altitude",0,
        "target_distance",0,"surface_clearance",0,"surface_speed",0,
        "vertical_speed_target",0,"throttle_command",0,"stopping_distance",0,
        "available_acceleration",0,"tail_contact",false,"gear_pitch_target",0
    ).
    set POS_LOG_VACUUM_ASCENT to lex(
        "phase","inactive","target_altitude",0,"target_inclination",0,"launch_heading",0,
        "surface_clearance",0,"vertical_speed",0,"horizontal_speed",0,"target_pitch",0,
        "attitude_error",0,"nerv_twr",0,"rapier_kick_active",false,
        "predicted_apoapsis",0,"predicted_periapsis",0,"node_dv",0,"node_eta",0
    ).
    flight_log_write_headers().
    set POS_LOG_NEXT_SAMPLE_TIME to time:seconds.
    set POS_LOG_SAMPLE_INDEX to 0.
    set POS_LOG_LAST_STEP to "".
    set POS_LOG_LAST_SUBSTEP to "".
    set POS_LOG_LAST_DAP_MODE to "".
    set POS_LOG_LAST_STEERING_MODE to "".
    set POS_LOG_LAST_ENTRY_DISPLAY_MODE to "".
    set POS_LOG_LAST_ENVELOPE_STATE to "".
    set POS_LOG_LAST_GPWS_STATE to "".
    set POS_LOG_LAST_GPWS_REASON to "".
    set POS_LOG_LAST_GPWS_GLIDESLOPE to "".
    set POS_LOG_LAST_LANDING_SPEED_ASSIST to false.
    set POS_LOG_LANDING_CONTACT to lex("status","","confirmed",false,"rebound_seen",false,
        "previous_vs",0,"previous_ut",-1).
    set POS_LOG_LAST_TERRAIN_CHOICE to "".
    set POS_LOG_TERRAIN_IDLE to false.
    set POS_LOG_LAST_FUEL_DUMP to "".
    set POS_LOG_LAST_PDI_STATE to "".
    set POS_LOG_LAST_PDI_SATURATED to "".
    set POS_LOG_LAST_PDI_FLIP_READY to "".
    set POS_LOG_LAST_PDI_TERMINAL_DESCENT to "".
    set POS_LOG_LAST_RENDEZVOUS_STATE to "".
    set POS_LOG_LAST_BODY to ship:body:name.
    for field in POS_LOG_PDI_FIELDS { set POS_LOG_PDI[field] to 0. }
    set POS_LOG_RENDEZVOUS to lex("target_distance",0,"relative_speed",0,"plane_error",0,"phase","inactive","docking_ready",false).
    // Record the configured VM budget once at low cost. This lets a later
    // replay distinguish guidance behavior from a differently configured CPU.
    flight_log_event("flight_start","mode=" + POS_LOGGING_MODE + "|body=" + POS_LOG_LAST_BODY +
        "|directory=" + POS_LOG_DIRECTORY + "|ipu=" + CONFIG:IPU +
        "|glideslope_alt=scalar_profile|glideslope_powers=cached|navball_frame=local_axes" +
        "|dap_commands=local_maps|dap_clamp=inline_bounds|slew=direct_return|nominal_lookup=lower_bound").
}

// Recovery state is sampled only at the logger's existing medium/high cadence.
// Low mode records basic prediction start/completion, interface holds and completed solves.
function flight_log_entry_recovery_header {
    return ",entry_recovery_mode,entry_target_converged,entry_solver_retry_ut,"+
        "entry_basic_update_ut,entry_solver_duration,entry_basic_update_age,entry_rejected_candidates".
}

function flight_log_entry_recovery_columns {
    local recovery_mode is "inactive".
    local target_converged is false.
    local retry_ut is -1.
    local basic_ut is -1.
    local rejected_count is 0.
    if POS_LOG_PROGRAM = "reentry" {
        set recovery_mode to "planning".
        if defined basice_reentry_guidance {
            if basice_reentry_guidance { set recovery_mode to "basic". }
            else if defined entry_traj { set recovery_mode to "predictive". }
        }
        if defined val_tgt { set target_converged to val_tgt. }
        if defined entry_solver_next_retry_time { set retry_ut to entry_solver_next_retry_time. }
        if defined entry_basic_next_update { set basic_ut to entry_basic_next_update. }
        if defined entry_rejected_runways { set rejected_count to entry_rejected_runways:keys:length. }
    }
    local basic_age is -1.
    if POS_LOG_ENTRY_BASIC_UT >= 0 { set basic_age to time:seconds-POS_LOG_ENTRY_BASIC_UT. }
    return ","+recovery_mode+","+target_converged+","+retry_ut+","+basic_ut+","+
        POS_LOG_ENTRY_SOLVER_DURATION+","+basic_age+","+rejected_count.
}

function flight_log_entry_recovery {
    parameter recovery_phase_name, solve_duration.
    parameter target_sink_speed is 0, pad_range is 0.
    if POS_LOG_LEVEL < 1 { return. }
    if recovery_phase_name = "basic_update" or recovery_phase_name = "below_interface_hold" or
        recovery_phase_name = "duna_interface_descent" { set POS_LOG_ENTRY_BASIC_UT to time:seconds. }
    if recovery_phase_name = "solver_complete" { set POS_LOG_ENTRY_SOLVER_DURATION to solve_duration. }
    local descent_detail is "".
    if recovery_phase_name = "duna_interface_descent" {
        if POS_LOG_LEVEL < 3 { return. }
        set descent_detail to "|target_vs="+round(target_sink_speed,1)+"|vs="+round(ship:verticalspeed,1)+
            "|altitude="+round(ship:altitude,1)+"|pad_range="+round(pad_range,1)+"|airspeed="+round(ship:airspeed,1).
    }
    flight_log_event("entry_recovery_update","phase="+recovery_phase_name+
        "|runway="+Location+"_"+runway_nr+"|duration="+round(solve_duration,2)+"|solver_duration="+round(solve_duration,2)+
        "|aoa="+round(dap["aoa"]["target_aoa"],2)+
        "|bank="+round(dap["aoa"]["target_bank"],2)+descent_detail).
}

function flight_log_set_runway {
    parameter location_name, runway_number, start_position, end_position, heading_value, altitude_value.
    if POS_LOG_LEVEL < 1 { return. }
    set POS_LOG_RUNWAY["location"] to location_name.
    set POS_LOG_RUNWAY["number"] to runway_number.
    set POS_LOG_RUNWAY["start_lat"] to start_position:lat.
    set POS_LOG_RUNWAY["start_lng"] to start_position:lng.
    set POS_LOG_RUNWAY["end_lat"] to end_position:lat.
    set POS_LOG_RUNWAY["end_lng"] to end_position:lng.
    set POS_LOG_RUNWAY["heading"] to heading_value.
    set POS_LOG_RUNWAY["altitude"] to altitude_value.
    flight_log_event("runway_selected","location=" + location_name + "|runway=" + runway_number + "|heading=" + round(heading_value,2) + "|altitude=" + round(altitude_value,1)).
}

function flight_log_set_entry_target {
    parameter team_interface.
    if POS_LOG_LEVEL < 1 { return. }
    local target_changed is POS_LOG_TARGET["lat"] <> team_interface["target_latlng"]:lat or
        POS_LOG_TARGET["lng"] <> team_interface["target_latlng"]:lng or
        POS_LOG_TARGET["altitude"] <> team_interface["target_altitude"].
    if POS_LOG_ENTRY_TARGET_RECORDED and not target_changed { return. }
    set POS_LOG_TARGET["lat"] to team_interface["target_latlng"]:lat.
    set POS_LOG_TARGET["lng"] to team_interface["target_latlng"]:lng.
    set POS_LOG_TARGET["altitude"] to team_interface["target_altitude"].
    set POS_LOG_ENTRY_TARGET_RECORDED to true.
    // Both courses are measured at the ERCL point. AED has no separate one.
    local centreline_course is team_interface["approach_bearing"].
    if team_interface:haskey("centreline_course") { set centreline_course to team_interface["centreline_course"]. }
    flight_log_event("entry_target","latitude=" + round(POS_LOG_TARGET["lat"],6) +
        "|longitude=" + round(POS_LOG_TARGET["lng"],6) +
        "|altitude=" + round(POS_LOG_TARGET["altitude"],1) +
        "|ercl_latitude=" + round(team_interface["ercl_target"]:lat,6) +
        "|ercl_longitude=" + round(team_interface["ercl_target"]:lng,6) +
        "|ercl_distance=" + round(team_interface["ercl_distance"],1) +
        "|approach_bearing=" + round(team_interface["approach_bearing"],2) +
        "|centreline_course=" + round(centreline_course,2) +
        "|lateral_offset=" + round(team_interface["lateral_offset"],1) +
        "|overflies=" + (team_interface:haskey("overflies") and team_interface["overflies"]) +
        "|box_tolerance=" + round(team_interface["team_interface_box"]["dist_tolerance"],1)).
}

function flight_log_set_vacuum_target {
    parameter target_position, terrain_altitude, landing_heading.
    if POS_LOG_LEVEL < 1 { return. }
    set POS_LOG_TARGET["lat"] to target_position:lat.
    set POS_LOG_TARGET["lng"] to target_position:lng.
    set POS_LOG_TARGET["altitude"] to terrain_altitude.
    set POS_LOG_VACUUM["target_lat"] to target_position:lat.
    set POS_LOG_VACUUM["target_lng"] to target_position:lng.
    set POS_LOG_VACUUM["target_altitude"] to terrain_altitude.
    flight_log_event("vacuum_target","latitude=" + round(target_position:lat,6) + "|longitude=" + round(target_position:lng,6) + "|altitude=" + round(terrain_altitude,1) + "|heading=" + round(landing_heading,1)).
}

function flight_log_set_vacuum_ascent_target {
    parameter target_altitude, target_inclination, launch_heading.
    if POS_LOG_LEVEL < 1 { return. }
    set POS_LOG_VACUUM_ASCENT["target_altitude"] to target_altitude.
    set POS_LOG_VACUUM_ASCENT["target_inclination"] to target_inclination.
    set POS_LOG_VACUUM_ASCENT["launch_heading"] to launch_heading.
    flight_log_event("vacuum_ascent_target","altitude="+round(target_altitude,1)+"|inclination="+
        round(target_inclination,3)+"|heading="+round(launch_heading,3)).
}

// This is called only after calc_entry_traj has returned.  The solver and every
// function it calls remain completely independent of the logging system.
function flight_log_entry_solver_result {
    parameter result.
    if POS_LOG_LEVEL < 1 { return. }
    local detail is "converged=" + result["converged"] + "|iterations=" + result["iterations"] + "|reason=" + result["error"]["str"] + "|simstate_integrator=velocity_cached|rodrigues=quaternion|geoframe=local|gravity=direct|aerosampler=shared_quaternion|heading_sampler=load_only".
    if result["converged"] { set detail to detail + "|bank=" + round(result["bank"],3). }
    if result["error"]:haskey("min_bank") { set detail to detail + "|min_bank=" + round(result["error"]["min_bank"],3). }
    if result:haskey("best_endpoint_miss") {
        set detail to detail + "|best_endpoint_miss_m=" + round(result["best_endpoint_miss"],1) +
            "|best_endpoint_bank=" + round(result["best_endpoint_bank"],2).
    }
    if result:haskey("final_state") {
        set detail to detail + "|end_altitude=" + round(result["final_state"]["altitude"]) +
            "|end_speed=" + round(result["final_state"]["surfvel"]:mag).
    }
    flight_log_event("entry_solver",detail).
}

// Observe only actual GUI page transitions from the live reentry loop.  Low
// logging pays one string comparison per tick and one event per transition;
// medium/high retain their existing sample cadence.  This is never called by
// the entry trajectory solver or any offline trajectory simulation.
function flight_log_entry_display_mode {
    parameter display_mode, energy_height, range_remaining.
    if POS_LOG_LEVEL < 1 { return. }
    if display_mode = POS_LOG_LAST_ENTRY_DISPLAY_MODE { return. }
    flight_log_event("entry_display_mode","value="+display_mode+
        "|altitude="+round(ship:altitude,1)+"|airspeed="+round(ship:airspeed,1)+
        "|energy_height="+round(energy_height,1)+"|range_remaining="+round(range_remaining,1)).
    set POS_LOG_LAST_ENTRY_DISPLAY_MODE to display_mode.
}

// Record only completed live guidance predictions.  This observer is called
// outside sim_with_bank so logging remains absent from all trajectory models.
function flight_log_entry_prediction {
    parameter plan_bank, command_bank, lower_bank, lower_range_error, lower_miss.
    parameter upper_bank, upper_range_error, upper_miss, authority.
    parameter sensitivity, valid_solution, frozen, elapsed_time, next_update.
    if POS_LOG_LEVEL < 1 { return. }
    set POS_LOG_ENTRY["predictive_plan_bank"] to plan_bank.
    set POS_LOG_ENTRY["predictive_bank"] to command_bank.
    set POS_LOG_ENTRY["predictive_lower_bank"] to lower_bank.
    set POS_LOG_ENTRY["predictive_lower_range_error"] to lower_range_error.
    set POS_LOG_ENTRY["predictive_lower_miss"] to lower_miss.
    set POS_LOG_ENTRY["predictive_upper_bank"] to upper_bank.
    set POS_LOG_ENTRY["predictive_upper_range_error"] to upper_range_error.
    set POS_LOG_ENTRY["predictive_upper_miss"] to upper_miss.
    set POS_LOG_ENTRY["predictive_authority"] to authority.
    set POS_LOG_ENTRY["predictive_sensitivity"] to sensitivity.
    set POS_LOG_ENTRY["predictive_valid"] to valid_solution.
    set POS_LOG_ENTRY["predictive_frozen"] to frozen.
    set POS_LOG_ENTRY["predictive_elapsed"] to elapsed_time.
    set POS_LOG_ENTRY["predictive_next_update"] to next_update.
    flight_log_event("entry_bank_prediction","valid="+valid_solution+"|frozen="+frozen+"|plan_bank="+round(plan_bank,3)+
        "|command_bank="+round(command_bank,3)+"|lower_bank="+round(lower_bank,3)+
        "|lower_range_error="+round(lower_range_error,1)+"|lower_miss="+round(lower_miss,1)+
        "|upper_bank="+round(upper_bank,3)+"|upper_range_error="+round(upper_range_error,1)+
        "|upper_miss="+round(upper_miss,1)+"|authority="+round(authority,3)+
        "|sensitivity="+round(sensitivity,3)+
        "|elapsed="+round(elapsed_time,3)).
}

// Record the compact V/SIT path result once per ordinary two-bank prediction
// update. This observer runs after sim_with_bank returns and is never called
// from a trajectory simulation.
function flight_log_entry_display_path {
    parameter path_result.
    parameter lower_bank.
    parameter upper_bank.
    parameter selected_bank.
    if POS_LOG_LEVEL < 1 { return. }
    local detail is "valid="+path_result["valid"]+"|reason="+path_result["reason"]+
        "|points="+path_result["points"]:length+"|lower_bank="+round(lower_bank,3)+
        "|upper_bank="+round(upper_bank,3)+"|selected_bank="+round(selected_bank,3).
    if path_result["valid"] {
        set detail to detail+"|weight="+round(path_result["weight"],4)+
            "|energy_min="+round(path_result["energy_min"],1)+
            "|energy_max="+round(path_result["energy_max"],1).
    }
    flight_log_event("entry_display_path",detail).
}

// The heat behind the coloured dots: once per finished forecast, to compare with the heat model on the same flight.
function flight_log_entry_heat_path {
    parameter forecast.
    if POS_LOG_LEVEL < 1 { return. }
    flight_log_event("entry_heat_path","peak="+round(forecast["peak"],3)+"|part="+forecast["part"]+
        "|height="+round(forecast["height"])+"|seconds="+round(forecast["seconds"])+"|now="+round(heat_state["level"],3)).
}

// Capture values produced by the live entry controller.  For medium this runs
// only on the tick that will write the next one-second sample; high captures
// each real control tick.  It is never called by the entry trajectory solver.
// Whether the next flight_log_tick writes a flight sample. Callers use it to
// skip work that only a sample reads.
function flight_log_sample_due {
    return POS_LOG_LEVEL > 2 or (POS_LOG_LEVEL = 2 and time:seconds >= POS_LOG_NEXT_SAMPLE_TIME).
}

function flight_log_capture_entry_guidance {
    parameter reference_state, energy_reference, energy_actual, energy_error, heading_error, bank_command, time_to_interface, turn_side, lift_to_drag, segment_start_time, segment_end_time, segment_fraction, segment_cross_track.
    if POS_LOG_LEVEL < 2 { return. }
    if POS_LOG_LEVEL = 2 and time:seconds < POS_LOG_NEXT_SAMPLE_TIME { return. }
    set POS_LOG_ENTRY["reference_lat"] to reference_state["latlong"]:lat.
    set POS_LOG_ENTRY["reference_lng"] to reference_state["latlong"]:lng.
    set POS_LOG_ENTRY["reference_altitude"] to reference_state["altitude"].
    set POS_LOG_ENTRY["reference_speed"] to reference_state["surfvel"]:mag.
    set POS_LOG_ENTRY["energy_reference"] to energy_reference.
    set POS_LOG_ENTRY["energy_actual"] to energy_actual.
    set POS_LOG_ENTRY["energy_error"] to energy_error.
    set POS_LOG_ENTRY["heading_error"] to heading_error.
    set POS_LOG_ENTRY["bank_command"] to bank_command.
    set POS_LOG_ENTRY["time_to_interface"] to time_to_interface.
    set POS_LOG_ENTRY["turn_side"] to turn_side.
    set POS_LOG_ENTRY["lift_to_drag"] to lift_to_drag.
    set POS_LOG_ENTRY["segment_start_time"] to segment_start_time.
    set POS_LOG_ENTRY["segment_end_time"] to segment_end_time.
    set POS_LOG_ENTRY["segment_fraction"] to segment_fraction.
    set POS_LOG_ENTRY["segment_cross_track"] to segment_cross_track.
}

// Called exclusively from the live vacuum landing loop.  The same rate gate
// as entry guidance keeps medium logs to one capture per second and high logs
// at one capture per control tick.
function flight_log_capture_vacuum_guidance {
    parameter phase, target_distance, surface_clearance, surface_speed, vertical_speed_target, throttle_command, stopping_distance, available_acceleration, tail_contact, gear_pitch_target.
    if POS_LOG_LEVEL < 2 { return. }
    if POS_LOG_LEVEL = 2 and time:seconds < POS_LOG_NEXT_SAMPLE_TIME { return. }
    set POS_LOG_VACUUM["phase"] to phase.
    set POS_LOG_VACUUM["target_distance"] to target_distance.
    set POS_LOG_VACUUM["surface_clearance"] to surface_clearance.
    set POS_LOG_VACUUM["surface_speed"] to surface_speed.
    set POS_LOG_VACUUM["vertical_speed_target"] to vertical_speed_target.
    set POS_LOG_VACUUM["throttle_command"] to throttle_command.
    set POS_LOG_VACUUM["stopping_distance"] to stopping_distance.
    set POS_LOG_VACUUM["available_acceleration"] to available_acceleration.
    set POS_LOG_VACUUM["tail_contact"] to tail_contact.
    set POS_LOG_VACUUM["gear_pitch_target"] to gear_pitch_target.
}

// Called only from the live vacuum-ascent loop.  The rate gate preserves the
// established low/medium/high cost model: no samples at low, one per second
// at medium, and one per control tick at high.
function flight_log_capture_vacuum_ascent {
    parameter phase, target_altitude, target_inclination, launch_heading, surface_clearance, vertical_speed, horizontal_speed, target_pitch, attitude_error, nerv_twr, rapier_kick_active, predicted_apoapsis, predicted_periapsis, node_dv, node_eta.
    if POS_LOG_LEVEL < 2 { return. }
    if POS_LOG_LEVEL = 2 and time:seconds < POS_LOG_NEXT_SAMPLE_TIME { return. }
    set POS_LOG_VACUUM_ASCENT["phase"] to phase.
    set POS_LOG_VACUUM_ASCENT["target_altitude"] to target_altitude.
    set POS_LOG_VACUUM_ASCENT["target_inclination"] to target_inclination.
    set POS_LOG_VACUUM_ASCENT["launch_heading"] to launch_heading.
    set POS_LOG_VACUUM_ASCENT["surface_clearance"] to surface_clearance.
    set POS_LOG_VACUUM_ASCENT["vertical_speed"] to vertical_speed.
    set POS_LOG_VACUUM_ASCENT["horizontal_speed"] to horizontal_speed.
    set POS_LOG_VACUUM_ASCENT["target_pitch"] to target_pitch.
    set POS_LOG_VACUUM_ASCENT["attitude_error"] to attitude_error.
    set POS_LOG_VACUUM_ASCENT["nerv_twr"] to nerv_twr.
    set POS_LOG_VACUUM_ASCENT["rapier_kick_active"] to rapier_kick_active.
    set POS_LOG_VACUUM_ASCENT["predicted_apoapsis"] to predicted_apoapsis.
    set POS_LOG_VACUUM_ASCENT["predicted_periapsis"] to predicted_periapsis.
    set POS_LOG_VACUUM_ASCENT["node_dv"] to node_dv.
    set POS_LOG_VACUUM_ASCENT["node_eta"] to node_eta.
}

// Thin-atmosphere (Duna) ascent engine-out evidence. Called only from the
// live ascent loop, never from the reach predictor. Detection, decisions,
// insertion coast/burn switches, throttle cuts and guard trips are state
// transitions and log at low and above. Each reach check is a sample: medium
// and high log every check (one per reach_check_interval), low does not.
// The attitude-throttle sample is 1 Hz at high only.
function flight_log_vacuum_ascent_engine_out {
    parameter event_name, detail.
    if POS_LOG_LEVEL < 1 { return. }
    flight_log_event(event_name,detail).
}

function flight_log_vacuum_ascent_reach_detail {
    parameter mission, evaluation.
    local target_check is evaluation["target"].
    local lower_check is evaluation["lower"].
    local engines is evaluation["engines"].
    local segment_text is "".
    for burn_segment in evaluation["segments"] {
        set segment_text to segment_text+round(burn_segment["thrust"],1)+"kN/"+round(burn_segment["duration"],0)+"s ".
    }
    return "decision="+evaluation["decision"]+"|target_altitude="+round(mission["target_altitude"],0)+
        "|target_reachable="+target_check["reachable"]+"|target_reason="+target_check["reason"]+
        "|target_time="+round(target_check["time"],0)+"|target_periapsis="+round(target_check["periapsis"],0)+
        "|target_apoapsis="+round(target_check["apoapsis"],0)+"|target_dv_left="+round(target_check["dv_left"],1)+
        "|lower_altitude="+round(evaluation["lower_target"],0)+"|lower_reachable="+lower_check["reachable"]+
        "|lower_reason="+lower_check["reason"]+"|lower_periapsis="+round(lower_check["periapsis"],0)+
        "|lower_dv_left="+round(lower_check["dv_left"],1)+"|segments="+segment_text:trim+
        "|nerv_thrust="+round(engines["nerv_thrust"],1)+"|rapier_thrust="+round(engines["rapier_thrust"],1)+
        "|throttle_cap="+round(mission["throttle_cap"],3)+"|reach_throttle="+round(mission["reach_throttle"],3)+
        "|altitude="+round(ship:altitude,1)+
        "|vertical_speed="+round(ship:verticalspeed,2)+"|apoapsis="+round(ship:apoapsis,1)+
        "|periapsis="+round(ship:periapsis,1)+"|mass="+round(ship:mass,3)+"|compute_s="+round(evaluation["compute_s"],2).
}

function flight_log_vacuum_ascent_reach_check {
    parameter mission, evaluation.
    if POS_LOG_LEVEL < 2 { return. }
    flight_log_event("vacuum_ascent_reach_check",flight_log_vacuum_ascent_reach_detail(mission,evaluation)).
}

function flight_log_vacuum_ascent_reach_decision {
    parameter mission, evaluation, decision, action.
    if POS_LOG_LEVEL < 1 { return. }
    flight_log_event("vacuum_ascent_reach_decision","action="+action+"|previous="+mission["reach_decision"]+"|"+
        flight_log_vacuum_ascent_reach_detail(mission,evaluation)).
}

function flight_log_vacuum_ascent_attitude_throttle {
    parameter mission, attitude_error, throttle_command.
    if POS_LOG_LEVEL < 3 or time:seconds < mission["next_throttle_sample"] { return. }
    set mission["next_throttle_sample"] to time:seconds+1.
    flight_log_event("vacuum_ascent_attitude_throttle_sample","attitude_error="+round(attitude_error,2)+
        "|throttle_cap="+round(mission["throttle_cap"],3)+"|throttle_ceiling="+round(mission["throttle_ceiling"],3)+
        "|throttle="+round(throttle_command,3)+
        "|burning="+mission["insertion_burning"]+"|thrust="+round(ship:thrust,1)+"|heading_command="+round(mission["launch_heading"],2)).
}

function flight_log_write_sample {
    parameter program_name, current_step, current_substep.
    local terminal_phase is "inactive".
    local terminal_profile_region is "inactive".
    local terminal_profile_altitude is 0.
    local terminal_profile_gradient is 0.
    local terminal_profile_error is 0.
    local terminal_profile_feedforward_vs is 0.
    local terminal_profile_pitch_feedforward is 0.
    local terminal_pitch_saturated is false.
    local terminal_preflare_pullup_active is false.
    local terminal_preflare_pullup_fraction is 0.
    local terminal_handoff_blend_active is false.
    local terminal_handoff_blend_elapsed is 0.
    local terminal_handoff_raw_aoa is 0.
    local terminal_handoff_raw_bank is 0.
    local terminal_high_energy_final_active is false.
    local terminal_high_energy_desired_vs is 0.
    local terminal_high_energy_pitch_command is 0.
    local terminal_high_energy_pid_output is 0.
    local terminal_high_energy_time_to_aim is 0.
    local terminal_side is "".
    local terminal_hold_laps is 0.
    local terminal_target_distance is 0.
    local terminal_remaining_distance is 0.
    local terminal_target_altitude is 0.
    local terminal_along_track is 0.
    local terminal_cross_track is 0.
    local terminal_energy_margin is 0.
    local terminal_target_energy is 0.
    local terminal_runway_heading_error is 0.
    local terminal_target_vs is 0.
    local landing_target_vs is 0.
    local landing_flare_fraction is 0.
    local terminal_pitch_bias is 0.
    local terminal_target_aoa is 0.
    local terminal_throttle is 0.
    local terminal_airbrake is false.
    local terminal_gear is false.
    local terminal_landing_stable is false.
    local terminal_go_around_reason is "".
    local terminal_pid_output is "none".
    local vacuum_phase is "inactive".
    local vacuum_target_latitude is 0.
    local vacuum_target_longitude is 0.
    local vacuum_target_altitude is 0.
    local vacuum_target_distance is 0.
    local vacuum_surface_clearance is 0.
    local vacuum_surface_speed is 0.
    local vacuum_target_vertical_speed is 0.
    local vacuum_throttle is 0.
    local vacuum_stopping_distance is 0.
    local vacuum_available_acceleration is 0.
    local vacuum_tail_contact is false.
    local vacuum_gear_pitch_target is 0.
    local vacuum_ascent_phase is "inactive".
    local vacuum_ascent_target_altitude is 0.
    local vacuum_ascent_target_inclination is 0.
    local vacuum_ascent_launch_heading is 0.
    local vacuum_ascent_surface_clearance is 0.
    local vacuum_ascent_vertical_speed is 0.
    local vacuum_ascent_horizontal_speed is 0.
    local vacuum_ascent_target_pitch is 0.
    local vacuum_ascent_attitude_error is 0.
    local vacuum_ascent_nerv_twr is 0.
    local vacuum_ascent_rapier_kick_active is false.
    local vacuum_ascent_predicted_apoapsis is 0.
    local vacuum_ascent_predicted_periapsis is 0.
    local vacuum_ascent_node_dv is 0.
    local vacuum_ascent_node_eta is 0.
    if defined terminal_route_debug {
        set terminal_phase to terminal_route_debug["phase"].
        set terminal_profile_region to terminal_route_debug["profile_region"].
        set terminal_profile_altitude to terminal_route_debug["profile_altitude"].
        set terminal_profile_gradient to terminal_route_debug["profile_gradient"].
        set terminal_profile_error to terminal_route_debug["profile_error"].
        set terminal_profile_feedforward_vs to terminal_route_debug["profile_feedforward_vs"].
        set terminal_profile_pitch_feedforward to terminal_route_debug["profile_pitch_feedforward"].
        set terminal_pitch_saturated to terminal_route_debug["pitch_saturated"].
        set terminal_preflare_pullup_active to terminal_route_debug["preflare_pullup_active"].
        set terminal_preflare_pullup_fraction to terminal_route_debug["preflare_pullup_fraction"].
        set terminal_handoff_blend_active to terminal_route_debug["handoff_blend_active"].
        set terminal_handoff_blend_elapsed to terminal_route_debug["handoff_blend_elapsed"].
        set terminal_handoff_raw_aoa to terminal_route_debug["handoff_raw_target_aoa"].
        set terminal_handoff_raw_bank to terminal_route_debug["handoff_raw_target_bank"].
        set terminal_high_energy_final_active to terminal_route_debug["high_energy_final_active"].
        set terminal_high_energy_desired_vs to terminal_route_debug["high_energy_desired_vs"].
        set terminal_high_energy_pitch_command to terminal_route_debug["high_energy_pitch_command"].
        set terminal_high_energy_pid_output to terminal_route_debug["high_energy_pid_output"].
        set terminal_high_energy_time_to_aim to terminal_route_debug["high_energy_time_to_aim"].
        set terminal_side to terminal_route_debug["side"].
        set terminal_hold_laps to terminal_route_debug["hold_laps"].
        set terminal_target_distance to terminal_route_debug["target_distance"].
        set terminal_remaining_distance to terminal_route_debug["remaining_distance"].
        set terminal_target_altitude to terminal_route_debug["target_altitude"].
        set terminal_along_track to terminal_route_debug["along_track"].
        set terminal_cross_track to terminal_route_debug["cross_track"].
        set terminal_energy_margin to terminal_route_debug["energy_margin"].
        set terminal_target_energy to terminal_route_debug["target_energy"].
        set terminal_runway_heading_error to terminal_route_debug["runway_heading_error"].
        set terminal_target_vs to terminal_route_debug["desired_vertical_speed"].
        set landing_target_vs to terminal_route_debug["landing_desired_vs"].
        set landing_flare_fraction to terminal_route_debug["landing_flare_fraction"].
        set terminal_pitch_bias to terminal_route_debug["pitch_bias"].
        set terminal_target_aoa to terminal_route_debug["target_aoa"].
        set terminal_throttle to terminal_route_debug["throttle"].
        set terminal_airbrake to terminal_route_debug["airbrake"].
        set terminal_gear to terminal_route_debug["gear"].
        set terminal_landing_stable to terminal_route_debug["landing_stable"].
        set terminal_go_around_reason to terminal_route_debug["go_around_reason"].
        set terminal_pid_output to terminal_route_debug["Pid_log"].
    }
    if defined POS_LOG_VACUUM {
        set vacuum_phase to POS_LOG_VACUUM["phase"].
        set vacuum_target_latitude to POS_LOG_VACUUM["target_lat"].
        set vacuum_target_longitude to POS_LOG_VACUUM["target_lng"].
        set vacuum_target_altitude to POS_LOG_VACUUM["target_altitude"].
        set vacuum_target_distance to POS_LOG_VACUUM["target_distance"].
        set vacuum_surface_clearance to POS_LOG_VACUUM["surface_clearance"].
        set vacuum_surface_speed to POS_LOG_VACUUM["surface_speed"].
        set vacuum_target_vertical_speed to POS_LOG_VACUUM["vertical_speed_target"].
        set vacuum_throttle to POS_LOG_VACUUM["throttle_command"].
        set vacuum_stopping_distance to POS_LOG_VACUUM["stopping_distance"].
        set vacuum_available_acceleration to POS_LOG_VACUUM["available_acceleration"].
        set vacuum_tail_contact to POS_LOG_VACUUM["tail_contact"].
        set vacuum_gear_pitch_target to POS_LOG_VACUUM["gear_pitch_target"].
    }
    if defined POS_LOG_VACUUM_ASCENT {
        set vacuum_ascent_phase to POS_LOG_VACUUM_ASCENT["phase"].
        set vacuum_ascent_target_altitude to POS_LOG_VACUUM_ASCENT["target_altitude"].
        set vacuum_ascent_target_inclination to POS_LOG_VACUUM_ASCENT["target_inclination"].
        set vacuum_ascent_launch_heading to POS_LOG_VACUUM_ASCENT["launch_heading"].
        set vacuum_ascent_surface_clearance to POS_LOG_VACUUM_ASCENT["surface_clearance"].
        set vacuum_ascent_vertical_speed to POS_LOG_VACUUM_ASCENT["vertical_speed"].
        set vacuum_ascent_horizontal_speed to POS_LOG_VACUUM_ASCENT["horizontal_speed"].
        set vacuum_ascent_target_pitch to POS_LOG_VACUUM_ASCENT["target_pitch"].
        set vacuum_ascent_attitude_error to POS_LOG_VACUUM_ASCENT["attitude_error"].
        set vacuum_ascent_nerv_twr to POS_LOG_VACUUM_ASCENT["nerv_twr"].
        set vacuum_ascent_rapier_kick_active to POS_LOG_VACUUM_ASCENT["rapier_kick_active"].
        set vacuum_ascent_predicted_apoapsis to POS_LOG_VACUUM_ASCENT["predicted_apoapsis"].
        set vacuum_ascent_predicted_periapsis to POS_LOG_VACUUM_ASCENT["predicted_periapsis"].
        set vacuum_ascent_node_dv to POS_LOG_VACUUM_ASCENT["node_dv"].
        set vacuum_ascent_node_eta to POS_LOG_VACUUM_ASCENT["node_eta"].
    }
    local surface_velocity is ship:velocity:surface.
    local acceleration is craft_acceleration().
    local facing_vec is ship:facing:vector.
    local envelope is dap["envelope"].
    local gpws_clearance_margin is envelope["terrain_worst_clearance"] - envelope["terrain_required_clearance"].
    local gpws_pullup_active is envelope["state"] = "terrain_pullup".
    set POS_LOG_TERMINAL_PITCH_FEEDFORWARD to terminal_profile_pitch_feedforward.
    set POS_LOG_TERMINAL_PITCH_SATURATED to terminal_pitch_saturated.
    set POS_LOG_TERMINAL_PREFLARE_PULLUP_ACTIVE to terminal_preflare_pullup_active.
    set POS_LOG_TERMINAL_PREFLARE_PULLUP_FRACTION to terminal_preflare_pullup_fraction.
    set POS_LOG_TERMINAL_HANDOFF_BLEND_ACTIVE to terminal_handoff_blend_active.
    set POS_LOG_TERMINAL_HANDOFF_BLEND_ELAPSED to terminal_handoff_blend_elapsed.
    set POS_LOG_TERMINAL_HANDOFF_RAW_AOA to terminal_handoff_raw_aoa.
    set POS_LOG_TERMINAL_HANDOFF_RAW_BANK to terminal_handoff_raw_bank.
    set POS_LOG_TERMINAL_HIGH_ENERGY_FINAL_ACTIVE to terminal_high_energy_final_active.
    set POS_LOG_TERMINAL_HIGH_ENERGY_DESIRED_VS to terminal_high_energy_desired_vs.
    set POS_LOG_TERMINAL_HIGH_ENERGY_PITCH_COMMAND to terminal_high_energy_pitch_command.
    set POS_LOG_TERMINAL_HIGH_ENERGY_PID_OUTPUT to terminal_high_energy_pid_output.
    set POS_LOG_TERMINAL_HIGH_ENERGY_TIME_TO_AIM to terminal_high_energy_time_to_aim.
    log POS_LOG_SCHEMA_VERSION + "," + POS_LOG_SESSION + "," + time:seconds + "," + missiontime + "," + POS_LOG_SAMPLE_INDEX + "," + program_name + "," + ship:body:name + "," + current_step + "," + current_substep + "," + dap["dap_mode"] + "," + dap["str_mode"] + "," + ship:status + "," + rapier_mode + "," + rapiers + "," + nervs + "," + brakes + "," + RCS + "," + SAS + "," + ship:geoposition:lat + "," + ship:geoposition:lng + "," + ship:altitude + "," + alt:radar + "," + ship:airspeed + "," + surface_velocity:mag + "," + ship:verticalspeed + "," + surface_velocity:x + "," + surface_velocity:y + "," + surface_velocity:z + "," + acceleration:x + "," + acceleration:y + "," + acceleration:z + "," + pitch_for() + "," + compass_for() + "," + roll_for() + "," + facing_vec:x + "," + facing_vec:y + "," + facing_vec:z + "," + ship:mass + "," + ship:thrust + "," + ship:q + "," + ADDONS:FAR:mach + "," + dapthrottle + "," + throttle + "," + calc_aoa() + "," + dap["aoa"]["target_aoa"] + "," + dap["aoa"]["target_bank"] + "," + dap["aoa"]["smooth_target_aoa"] + "," + dap["aoa"]["smooth_target_bank"] + "," + dap["aoa"]["base_pitch"] + "," + dap["aerostr"]["targetPitch"] + "," + dap["aerostr"]["targetRoll"] + "," + dap["aerostr"]["turn_pitch"] + "," + dap["aerostr"]["turn_heading"] + "," + envelope["state"] + "," + envelope["regime"] + "," + envelope["max_aoa"] + "," + envelope["max_bank"] + "," + envelope["min_throttle"] + "," + envelope["rcs_assist"] + "," + envelope["terrain_state"] + "," + envelope["terrain_worst_clearance"] + "," + envelope["terrain_required_clearance"] + "," + gpws_clearance_margin + "," + envelope["terrain_clear_timer"] + "," + envelope["terrain_navigation"]["next_start"] + "," + gpws_pullup_active + "," + terminal_phase + "," + terminal_profile_region + "," + terminal_profile_altitude + "," + terminal_profile_gradient + "," + terminal_profile_error + "," + terminal_profile_feedforward_vs + "," + terminal_side + "," + terminal_hold_laps + "," + terminal_target_distance + "," + terminal_remaining_distance + "," + terminal_target_altitude + "," + terminal_along_track + "," + terminal_cross_track + "," + terminal_energy_margin + "," + terminal_target_energy + "," + terminal_runway_heading_error + "," + terminal_target_vs + "," + landing_target_vs + "," + landing_flare_fraction + "," + terminal_pitch_bias + "," + terminal_target_aoa + "," + terminal_throttle + "," + terminal_airbrake + "," + terminal_gear + "," + terminal_landing_stable + "," + terminal_go_around_reason + "," + terminal_pid_output + "," + POS_LOG_TARGET["lat"] + "," + POS_LOG_TARGET["lng"] + "," + POS_LOG_TARGET["altitude"] + "," + POS_LOG_ENTRY["reference_lat"] + "," + POS_LOG_ENTRY["reference_lng"] + "," + POS_LOG_ENTRY["reference_altitude"] + "," + POS_LOG_ENTRY["reference_speed"] + "," + POS_LOG_ENTRY["energy_reference"] + "," + POS_LOG_ENTRY["energy_actual"] + "," + POS_LOG_ENTRY["energy_error"] + "," + POS_LOG_ENTRY["heading_error"] + "," + POS_LOG_ENTRY["bank_command"] + "," + POS_LOG_ENTRY["time_to_interface"] + "," + POS_LOG_ENTRY["turn_side"] + "," + POS_LOG_ENTRY["lift_to_drag"] + "," + POS_LOG_ENTRY["segment_start_time"] + "," + POS_LOG_ENTRY["segment_end_time"] + "," + POS_LOG_ENTRY["segment_fraction"] + "," + POS_LOG_ENTRY["segment_cross_track"] + "," + POS_LOG_RUNWAY["start_lat"] + "," + POS_LOG_RUNWAY["start_lng"] + "," + POS_LOG_RUNWAY["end_lat"] + "," + POS_LOG_RUNWAY["end_lng"] + "," + POS_LOG_RUNWAY["heading"] + "," + POS_LOG_RUNWAY["altitude"] + "," + dap["dt"] + "," + dap["aerostr"]["targetDirection"] + "," + dap["aerostr"]["turn_roll"] + "," + dap["aerostr"]["distance_pitch"] + "," + dap["aerostr"]["aerostr_pitch"] + "," + dap["aerostr"]["aerostr_roll"] + "," + dap["aerostr"]["aerostr_heading"] + "," + dap["aoa"]["aoa_pitch"] + "," + dap["aoa"]["aoa_yaw"] + "," + dap["aoa"]["aoa_roll"] + "," + dap["css"]["pitch_out"] + "," + dap["css"]["yaw_out"] + "," + dap["css"]["roll_out"] + "," + dap["css"]["last_roll"] + "," + dap["css"]["last_aoa"] + "," + envelope["last_aoa"] + "," + envelope["last_speed"] + "," + envelope["last_pitch_error"] + "," + envelope["pitchdown_timer"] + "," + envelope["authority_timer"] + "," + envelope["upset_timer"] + "," + envelope["stable_timer"] + "," + envelope["restore_steering"] + "," + vacuum_phase + "," + vacuum_target_latitude + "," + vacuum_target_longitude + "," + vacuum_target_altitude + "," + vacuum_target_distance + "," + vacuum_surface_clearance + "," + vacuum_surface_speed + "," + vacuum_target_vertical_speed + "," + vacuum_throttle + "," + vacuum_stopping_distance + "," + vacuum_available_acceleration + "," + vacuum_tail_contact + "," + vacuum_gear_pitch_target + "," + vacuum_ascent_phase + "," + vacuum_ascent_target_altitude + "," + vacuum_ascent_target_inclination + "," + vacuum_ascent_launch_heading + "," + vacuum_ascent_surface_clearance + "," + vacuum_ascent_vertical_speed + "," + vacuum_ascent_horizontal_speed + "," + vacuum_ascent_target_pitch + "," + vacuum_ascent_attitude_error + "," + vacuum_ascent_nerv_twr + "," + vacuum_ascent_rapier_kick_active + "," + vacuum_ascent_predicted_apoapsis + "," + vacuum_ascent_predicted_periapsis + "," + vacuum_ascent_node_dv + "," + vacuum_ascent_node_eta + flight_log_pdi_columns() + flight_log_rendezvous_columns() + flight_log_entry_predictive_columns() + flight_log_terminal_energy_columns() + flight_log_flare_columns() + flight_log_entry_recovery_columns() + flight_log_terrain_columns() + flight_log_dap_smoothing_columns() + flight_log_glide_energy_columns() + flight_log_team_attitude_columns() + flight_log_final_intercept_columns() + flight_log_heat_columns() to POS_LOG_FLIGHT_FILE.
    set POS_LOG_SAMPLE_INDEX to POS_LOG_SAMPLE_INDEX + 1.
}

// One lightweight hook per real-flight loop.  At none it returns immediately;
// at low it only compares the four state strings; medium writes once a second;
// high writes every tick.  Expensive ship/DAP values are read only by
// flight_log_write_sample after a sample is actually due.
// Only GPWS transitions on live final pay for fresh alignment diagnostics.
// This observer never changes capture or recovery decisions.
// Captured-final terrain watch: off (not captured), pending (no scan yet),
// clear (protection stays off) or blocked (protection re-armed on final).
function flight_log_gpws_glideslope_event {
    local detail is "value="+dap["envelope"]["terrain_glideslope_state"]+
        "|reason="+dap["envelope"]["terrain_inhibit_reason"]+
        "|required="+AVES["Envelope"]["Terrain"]["final_captured_terrain_clearance"].
    if dap["envelope"]:haskey("terrain_navigation") {
        local scan is dap["envelope"]["terrain_navigation"].
        set detail to detail+"|glideslope_clearance="+round(scan["glideslope_clearance"],1)+
            "|threat_distance="+round(scan["glideslope_distance"],1)+
            "|threat_lat="+scan["glideslope_threat_lat"]+"|threat_lng="+scan["glideslope_threat_lng"]+
            "|threat_height="+round(scan["glideslope_threat_height"],1)+
            "|scan_age="+round(time:seconds-scan["central_ut"],2).
    }
    flight_log_event("gpws_final_glideslope",detail+"|altitude="+round(ship:altitude,1)+
        "|vertical_speed="+round(ship:verticalspeed,2)+flight_log_gpws_final_detail()).
}

function flight_log_gpws_final_detail {
    if not (defined terminal_route) { return "". }
    if terminal_route["phase"] <> "final" { return "". }
    local final_geometry is terminal_route_geometry().
    return "|glideslope_error="+round(ship:altitude-calculate_glideslope_alt(final_geometry["distance"]),1)+
        "|final_distance="+round(final_geometry["distance"],1)+
        "|cross_track="+round(final_geometry["cross_track"],1)+
        "|cross_track_limit="+round(envelope_terrain_final_cross_track_limit(final_geometry["distance"],
            AVES["Envelope"]["Terrain"],AVES["TerminalRoute"]),1)+
        "|heading_error="+round(final_geometry["heading_error"],2)+
        "|speed_limit="+round(AVES["Envelope"]["Terrain"]["final_inhibit_max_speed"]*terminal_mass_speed_scale(ship:mass,AVES["TerminalRoute"]),1).
}

// The main CSV already records actual attitude, thrust, fuel and velocity.
// Log the Duna controller's requested values once per second alongside it.
function flight_log_duna_rcs_policy {
    if POS_LOG_LEVEL < 1 { return. }
    flight_log_event("duna_rcs_policy", "aero_rcs=off|powered_rcs=alignment_with_reserve|mono=" + round(vessel_monopropellant_amount(),2)).
}

function flight_log_duna_sample {
    parameter state, clearance, pad_range, brake_gate, target_vs, alignment_error, thrust_fraction.
    parameter facing_up is -1, target_aoa is -1, pad_along is 0, pad_cross is 0, pitch_up_command is -1.
    parameter target_groundspeed is -1, tilt_limit is -1.
    if POS_LOG_LEVEL < 2 or time:seconds < state["log_next_ut"] { return. }
    set state["log_next_ut"] to time:seconds + 1.
    local nerv_thrust is 0.
    local rapier_thrust is 0.
    if POS_LOG_LEVEL >= 3 {
        for item in state["engines"] {
            if item["rapier"] { set rapier_thrust to rapier_thrust + item["engine"]:thrust. }
            else { set nerv_thrust to nerv_thrust + item["engine"]:thrust. }
        }
    }
    local engine_detail is "".
    if POS_LOG_LEVEL >= 3 {
        set engine_detail to "|nerv_actual_kn=" + round(nerv_thrust,1) + "|rapier_actual_kn=" + round(rapier_thrust,1) +
            "|facing_up=" + round(facing_up,3) + "|target_aoa=" + round(target_aoa,1).
        if state["phase"] = "glide" or state["phase"] = "pitch_prep" {
            set engine_detail to engine_detail + "|pad_along_m=" + round(pad_along,1) + "|pad_cross_m=" + round(pad_cross,1) +
                "|target_bank=" + round(dap["aoa"]["target_bank"],1).
        }
        if pitch_up_command >= 0 {
            set engine_detail to engine_detail + "|pitch_up_command=" + round(pitch_up_command,1) + "|actual_pitch=" + round(pitch_for(),1).
        }
        if tilt_limit >= 0 {
            set engine_detail to engine_detail + "|target_groundspeed=" + round(target_groundspeed,1) +
                "|groundspeed=" + round(ship:groundspeed,1) + "|tilt_limit=" + round(tilt_limit,1) +
                "|steering_roll_error=" + round(steeringmanager:rollerror,1).
        }
    }
    flight_log_event("duna_landing_sample", "phase=" + state["phase"] +
        "|clearance=" + round(clearance,1) + "|pad_range=" + round(pad_range,1) +
        "|brake_gate=" + round(brake_gate,1) + "|stop_range_m=" + round(state["stop_range"],1) +
        "|radar_agl=" + round(alt:radar,1) + "|actual_vs=" + round(ship:verticalspeed,1) +
        "|target_vs=" + round(target_vs,1) + "|rapier_assist=" + state["rapier_braking"] +
        "|alignment=" + round(alignment_error,1) + "|thrust_fraction=" + round(thrust_fraction,3) +
        "|force_kn=" + round(state["force_applied"],1) + "|available_kn=" + round(state["thrust_available"],1) +
        "|actual_kn=" + round(ship:thrust,1) + "|rcs_error=" + round(state["rcs_error"],1) +
        "|rcs=" + rcs + "|mono=" + round(vessel_monopropellant_amount(),2) + engine_detail).
}

function flight_log_tick {
    parameter program_name, current_step, current_substep.
    if POS_LOG_LEVEL = 0 { return. }
    if POS_LOG_LAST_BODY <> ship:body:name {
        flight_log_event("body_changed","from=" + POS_LOG_LAST_BODY + "|to=" + ship:body:name).
        set POS_LOG_LAST_BODY to ship:body:name.
    }
    if POS_LOG_LAST_STEP <> current_step {
        set POS_LOG_LAST_STEP to current_step.
        flight_log_event("step","value=" + current_step).
    }
    if POS_LOG_LAST_SUBSTEP <> current_substep {
        set POS_LOG_LAST_SUBSTEP to current_substep.
        flight_log_event("substep","value=" + current_substep).
    }
    if POS_LOG_LAST_DAP_MODE <> dap["dap_mode"] {
        set POS_LOG_LAST_DAP_MODE to dap["dap_mode"].
        flight_log_event("dap_mode","value=" + dap["dap_mode"]).
    }
    if POS_LOG_LAST_STEERING_MODE <> dap["str_mode"] {
        set POS_LOG_LAST_STEERING_MODE to dap["str_mode"].
        flight_log_event("steering_mode","value=" + dap["str_mode"]).
    }
    local envelope is dap["envelope"].
    if POS_LOG_LAST_ENVELOPE_STATE <> envelope["state"] {
        set POS_LOG_LAST_ENVELOPE_STATE to envelope["state"].
        flight_log_event("envelope_state","value="+POS_LOG_LAST_ENVELOPE_STATE+
            "|regime="+envelope["regime"]+"|aoa="+round(calc_aoa(),2)+
            "|bank="+round(roll_for(),2)+"|pitch="+round(pitch_for(),2)+
            "|altitude="+round(ship:altitude,1)).
    }
    if POS_LOG_LAST_GPWS_STATE <> envelope["terrain_state"] or POS_LOG_LAST_GPWS_REASON <> envelope["terrain_inhibit_reason"] {
        set POS_LOG_LAST_GPWS_STATE to envelope["terrain_state"].
        set POS_LOG_LAST_GPWS_REASON to envelope["terrain_inhibit_reason"].
        flight_log_event("gpws_state","value=" + envelope["terrain_state"] + "|reason=" + envelope["terrain_inhibit_reason"] + "|trigger=" + envelope["terrain_navigation"]["trigger_reason"] + "|time_left=" + round(envelope["terrain_navigation"]["time_left"],2) + "|clearance=" + round(envelope["terrain_worst_clearance"],1) + "|required=" + round(envelope["terrain_required_clearance"],1)+
            "|vertical_speed="+round(ship:verticalspeed,2)+"|airspeed="+round(ship:airspeed,2)+
            "|final_sink_limit="+envelope_terrain_final_sink_limit(AVES["Envelope"]["Terrain"],AVES["TerminalRoute"])+flight_log_gpws_final_detail()).
    }
    if envelope:haskey("terrain_glideslope_state") and
       POS_LOG_LAST_GPWS_GLIDESLOPE <> envelope["terrain_glideslope_state"] {
        set POS_LOG_LAST_GPWS_GLIDESLOPE to envelope["terrain_glideslope_state"].
        flight_log_gpws_glideslope_event().
    }
    if envelope:haskey("terrain_navigation") { flight_log_terrain_observe(). }
    if POS_LOG_LEVEL < 2 { return. }
    if POS_LOG_LEVEL = 2 and time:seconds < POS_LOG_NEXT_SAMPLE_TIME { return. }
    if POS_LOG_LEVEL = 2 { set POS_LOG_NEXT_SAMPLE_TIME to time:seconds + 1. }
    flight_log_write_sample(program_name,current_step,current_substep).
    if defined abort_state and abort_state:haskey("managed") and abort_state["managed"] {
        flight_log_recovery_sample(abort_state).
    }
    if defined abort_state and abort_state:haskey("active") and abort_state["active"] and
       abort_state["mode"] = "contingency_abort" {
        flight_log_contingency_sample(abort_state).
    }
}

// Observed maneuver phases (not private upstream state names). Runs only in
// real-flight execution. Low logs transitions; medium samples at 1 Hz; high
// samples once per physics tick. Samples share events.csv for schema stability.
// Passive docking observer. Low logs transitions; medium samples at 1 Hz;
// high samples each controller update. No guidance reads logger state.
function flight_log_docking_observe {
    parameter evidence, phase, paused, capture_active, axial_distance, lateral_error,
        alignment_error, relative_speed, closing_speed, lateral_speed, own_state, target_state, detail.
    if POS_LOG_LEVEL = 0 { return. }
    local observed_state is phase+"|"+paused+"|"+capture_active+"|"+own_state+"|"+target_state+"|"+detail.
    if observed_state <> evidence["state"] {
        flight_log_event("docking_state","phase="+phase+"|paused="+paused+
            "|capture="+capture_active+"|own_port="+own_state+"|target_port="+target_state+
            "|axial_m="+axial_distance+"|lateral_m="+lateral_error+
            "|face_angle_deg="+alignment_error+"|detail="+detail).
        set evidence["state"] to observed_state.
    }
    if POS_LOG_LEVEL < 2 { return. }
    if time:seconds < evidence["next_sample"] { return. }
    local requested_translation is v(0,0,0).
    if evidence:haskey("requested_translation") {
        set requested_translation to evidence["requested_translation"].
    }
    local sample_period is 0.02.
    if POS_LOG_LEVEL = 2 { set sample_period to 1. }
    set evidence["next_sample"] to time:seconds+sample_period.
    flight_log_event("docking_sample","phase="+phase+"|axial_m="+axial_distance+
        "|lateral_m="+lateral_error+"|face_angle_deg="+alignment_error+
        "|relative_mps="+relative_speed+"|closing_mps="+closing_speed+
        "|lateral_mps="+lateral_speed+"|fore="+ship:control:fore+
        "|starboard="+ship:control:starboard+"|top="+ship:control:top+
        "|requested_fore="+requested_translation:x+"|requested_starboard="+requested_translation:y+
        "|requested_top="+requested_translation:z+"|detail="+detail).
}

function flight_log_maneuver_observe {
    parameter maneuver, half_time, evidence.
    parameter deorbit_sample is false.
    if POS_LOG_LEVEL = 0 { return. }
    local phase is "aligning".
    if ship:thrust > 0 { set phase to "burning". }
    else if evidence["burn_seen"] { set phase to "cutoff". }
    else if warp > 0 { set phase to "coasting". }
    else if vang(ship:facing:vector,maneuver:deltav) <= 0.5 { set phase to "waiting". }
    if phase <> evidence["phase"] {
        flight_log_event("maneuver_phase","from="+evidence["phase"]+"|to="+phase+"|eta="+maneuver:eta+"|dv="+maneuver:deltav:mag).
        set evidence["phase"] to phase.
        set evidence["next_sample"] to 0.
    }
    if POS_LOG_LEVEL < 2 { return. }
    if time:seconds < evidence["next_sample"] { return. }
    // Every physics step only around the cut-off, the part that decides the
    // residual; a long burn would otherwise write tens of thousands of rows.
    local sample_period is 0.5.
    if phase = "cutoff" or (phase = "burning" and maneuver:deltav:mag < 5) { set sample_period to 0.02. }
    if POS_LOG_LEVEL = 2 { set sample_period to 1. }
    set evidence["next_sample"] to time:seconds+sample_period.
    local deorbit_fields is "".
    if deorbit_sample {
        set deorbit_fields to "|actual_thrust="+ship:thrust+"|lf="+ship:liquidfuel+"|altitude="+ship:altitude.
    }
    flight_log_event("maneuver_sample","phase="+phase+"|eta="+maneuver:eta+"|dv="+maneuver:deltav:mag+"|alignment_deg="+vang(ship:facing:vector,maneuver:deltav)+"|throttle="+(choose ship:thrust/ship:availablethrust if ship:availablethrust > 0 else 0)+"|warp="+kuniverse:timewarp:rate+"|actual_thrust_kn="+ship:thrust+"|mass="+ship:mass+"|available_thrust="+ship:availablethrust+deorbit_fields+"|half_burn_s="+half_time+"|apoapsis="+ship:apoapsis+"|periapsis="+ship:periapsis+"|inclination="+ship:orbit:inclination).
}

// Passive brake-release evidence. Low records state/reason transitions;
// medium samples at 1 Hz, high at 5 Hz. Never call from a predictor.
function flight_log_takeoff_spool_observe {
    parameter spool_state, evidence.
    if POS_LOG_LEVEL = 0 { return. }
    local changed is spool_state["status"] <> evidence["status"] or
        spool_state["reason"] <> evidence["reason"] or
        spool_state["blocked_engine"] <> evidence["blocked_engine"].
    local sample_due is POS_LOG_LEVEL >= 2 and time:seconds >= evidence["next_sample"].
    if not changed and not sample_due { return. }
    local detail is "status="+spool_state["status"]+"|reason="+spool_state["reason"]+
        "|blocked_engine="+spool_state["blocked_engine"]+"|elapsed_s="+spool_state["elapsed"]+
        "|throttle_actual="+spool_state["throttle_actual"]+
        "|throttle_source=cooked_lock"+
        "|expected_count="+spool_state["expected_ids"]:length+
        "|ready_fraction="+spool_state["config"]["ready_fraction"]+
        "|timeout_s="+spool_state["config"]["timeout_seconds"].
    for engine_id in spool_state["samples"]:keys {
        local sample is spool_state["samples"][engine_id].
        set detail to detail+"|"+engine_id+"_thrust_kn="+sample["thrust_kn"]+
            "|"+engine_id+"_available_kn="+sample["available_kn"]+
            "|"+engine_id+"_ignition="+sample["ignition"]+
            "|"+engine_id+"_flameout="+sample["flameout"]+
            "|"+engine_id+"_mode="+sample["mode"]+
            "|"+engine_id+"_limit="+sample["thrust_limit"].
    }
    if changed {
        flight_log_event("takeoff_spool_state",detail).
        set evidence["status"] to spool_state["status"].
        set evidence["reason"] to spool_state["reason"].
        set evidence["blocked_engine"] to spool_state["blocked_engine"].
    }
    if sample_due {
        flight_log_event("takeoff_spool_sample",detail).
        local sample_period is 0.2.
        if POS_LOG_LEVEL = 2 { set sample_period to 1. }
        set evidence["next_sample"] to time:seconds+sample_period.
    }
}

// Passive live-ascent observer. Low records dogleg/direct and branch changes;
// medium samples at 1 Hz, high at 5 Hz. Never call from a predictor.
function flight_log_inclination_observe {
    parameter command, requested_inclination, current_latitude, evidence.
    if POS_LOG_LEVEL = 0 { return. }
    local changed is command["mode"] <> evidence["mode"] or
        command["northbound"] <> evidence["northbound"].
    local sample_due is POS_LOG_LEVEL >= 2 and time:seconds >= evidence["next_sample"].
    if not changed and not sample_due { return. }
    local detail is "mode="+command["mode"]+"|northbound="+command["northbound"]+
        "|target_inclination="+requested_inclination+"|inclination="+ship:orbit:inclination+
        "|inclination_error="+abs(ship:orbit:inclination-requested_inclination)+
        "|latitude="+current_latitude+"|latitude_excess="+command["latitude_error"]+
        "|heading_command="+command["heading"].
    if command:haskey("southward_track") { set detail to detail+"|southward_track="+round(command["southward_track"],2). }
    if changed {
        flight_log_event("ascent_inclination_state",detail).
        set evidence["mode"] to command["mode"].
        set evidence["northbound"] to command["northbound"].
    }
    if sample_due {
        flight_log_event("ascent_inclination_sample",detail).
        local sample_period is 0.2.
        if POS_LOG_LEVEL = 2 { set sample_period to 1. }
        set evidence["next_sample"] to time:seconds+sample_period.
    }
}

// Ascent GUI evidence is a passive copy of the displayed snapshot. Low emits
// page/phase/health transitions, medium samples at 1 Hz, high on each fresh
// display snapshot (2 Hz). The normal flight.csv high-rate stream is unchanged.
// Never call this observer from trajectory predictors or GUI rendering itself.
function flight_log_ascent_display_observe {
    parameter snapshot, evidence.
    if POS_LOG_LEVEL = 0 { return. }
    local recovery_key is "".
    if snapshot:haskey("abort_display") {
        set recovery_key to snapshot["abort_display"]["mode"]+"|"+snapshot["abort_display"]["owner"]+
            "|"+snapshot["abort_snapshot"]["receiver_phase"]+"|"+snapshot["abort_display"]["target"].
    }
    local changed is snapshot["page"] <> evidence["page"] or snapshot["phase"] <> evidence["phase"] or
        snapshot["health"] <> evidence["health"].
    if evidence:haskey("recovery_key") {
        if recovery_key <> evidence["recovery_key"] { set changed to true. }
    } else if recovery_key <> "" { set changed to true. }
    // Include prediction availability / extrapolation changes at low level too.
    if not evidence:haskey("v1_reason") { set changed to true. }
    else if snapshot["v1_prediction"]["reason"] <> evidence["v1_reason"] or
        snapshot["v1_prediction"]["limited"] <> evidence["v1_limited"] { set changed to true. }
    if snapshot["ut"] = evidence["last_ut"] and not changed { return. }
    set evidence["last_ut"] to snapshot["ut"].
    local sample_due is POS_LOG_LEVEL >= 2 and time:seconds >= evidence["next_sample"].
    if not changed and not sample_due { return. }
    local detail is "page="+snapshot["page"]+"|phase="+snapshot["phase"]+"|health="+snapshot["health"]+
        "|sample_ut="+snapshot["ut"]+"|command_kind="+snapshot["command_kind"]+
        "|command_valid="+snapshot["command_valid"]+"|steering_error_deg="+snapshot["attitude_error"]+
        "|pitch_command_deg="+snapshot["pitch_command"]+"|heading_command_deg="+snapshot["heading_command"]+
        "|progress_valid="+snapshot["progress_valid"]+"|speed_rate_mps2="+snapshot["speed_rate"]+
        "|apo_rate_mps="+snapshot["apo_rate"]+"|peri_rate_mps="+snapshot["peri_rate"]+
        "|altitude_m="+snapshot["altitude"]+"|airspeed_mps="+snapshot["airspeed"]+
        "|surface_speed_mps="+snapshot["surface_speed"]+"|vs_mps="+snapshot["vertical_speed"]+
        "|pitch_deg="+snapshot["pitch"]+"|heading_deg="+snapshot["heading"]+
        "|inclination_deg="+snapshot["inclination"]+"|downrange_m="+snapshot["downrange"]+
        "|throttle_command="+snapshot["throttle"]+"|dap_mode="+snapshot["dap_mode"]+
        "|protection="+snapshot["protection"]+"|rapier_mode="+snapshot["rapier_mode"]+
        "|rapiers="+snapshot["rapiers"]+"|nervs="+snapshot["nervs"]+
        "|orbit_valid="+snapshot["orbit_valid"]+"|apoapsis_m="+snapshot["apoapsis"]+"|periapsis_m="+snapshot["periapsis"]+
        "|target_ap_m="+snapshot["target_ap"]+"|target_pe_m="+snapshot["target_pe"]+
        "|target_inc_deg="+snapshot["target_inc"]+"|climb_alt_m="+snapshot["climb_alt"]+
        "|climb_speed_mps="+snapshot["climb_speed"]+"|cutoff_ap_m="+snapshot["cutoff_ap"]+
        "|eta_apoapsis_s="+snapshot["eta_apoapsis"]+"|burn_seconds="+snapshot["burn_seconds"]+
        "|insertion_valid="+snapshot["insertion_valid"]+"|remaining_dv_mps="+snapshot["remaining_dv"]+
        "|burn_window_seconds="+snapshot["burn_window_seconds"]+
        "|insertion_altitude_ready="+snapshot["insertion_altitude_ready"]+
        "|v1_estimate_surface_mps="+snapshot["v1_estimate"]+"|v1_called="+snapshot["v1_called"]+
        "|v1_actual_surface_mps="+snapshot["v1_actual_speed"]+"|vr_airspeed_mps="+snapshot["vr_speed"]+
        "|v1_prediction_valid="+snapshot["v1_prediction"]["valid"]+
        "|v1_prediction_reason="+snapshot["v1_prediction"]["reason"]+
        "|v1_prediction_limited="+snapshot["v1_prediction"]["limited"]+
        "|v1_runway_remaining_m="+snapshot["v1_prediction"]["remaining_m"]+
        "|v1_mass_t="+snapshot["v1_prediction"]["mass_t"]+
        "|v1_roll_model="+snapshot["v1_prediction"]["roll_model"]+
        "|v1_runway_key="+snapshot["v1_prediction"]["runway_key"]+
        "|v1_runway_factor="+snapshot["v1_prediction"]["runway_factor"]+
        "|v1_roll_coefficient="+snapshot["v1_prediction"]["roll_coefficient"]+
        "|v1_stop_coefficient="+snapshot["v1_prediction"]["stop_coefficient"]+
        "|v1_marker_surface_mps="+snapshot["v1_marker_speed"]+
        "|stop_reference_valid="+snapshot["stop_reference_valid"]+"|stop_reference_m="+snapshot["stop_reference_m"]+
        "|alignment_deg="+snapshot["alignment"]+"|outcome="+snapshot["outcome"].
    if snapshot:haskey("abort_display") {
        local display_record is snapshot["abort_display"].
        local recovery_snapshot is snapshot["abort_snapshot"].
        set detail to detail+"|recovery_mode="+display_record["mode"]+"|recovery_owner="+display_record["owner"]+
            "|receiver_phase="+recovery_snapshot["receiver_phase"]+"|recovery_target="+display_record["target"]+
            "|recovery_clearance="+display_record["clearance"]+"|candidate_count="+display_record["candidate_count"]+
            "|recovery_decision="+display_record["decision"]+
            "|recovery_fraction="+display_record["fraction"]+"|recovery_next="+display_record["next"]+
            "|reciprocal_error="+recovery_snapshot["reciprocal_error"]+
            "|handoff_altitude="+recovery_snapshot["handoff_altitude"].
        local recovery_state is recovery_snapshot["state"].
        if recovery_state:haskey("display_handoff_position") {
            set detail to detail+"|handoff_lat="+recovery_state["display_handoff_position"]:lat+
                "|handoff_lng="+recovery_state["display_handoff_position"]:lng+
                "|handoff_ut="+recovery_state["display_handoff_ut"].
        }
    }
    if changed {
        flight_log_event("ascent_display_state",detail).
        set evidence["page"] to snapshot["page"].
        set evidence["phase"] to snapshot["phase"].
        set evidence["health"] to snapshot["health"].
        set evidence["v1_reason"] to snapshot["v1_prediction"]["reason"].
        set evidence["v1_limited"] to snapshot["v1_prediction"]["limited"].
        set evidence["recovery_key"] to recovery_key.
    }
    if sample_due {
        set evidence["next_sample"] to time:seconds.
        if POS_LOG_LEVEL = 2 { set evidence["next_sample"] to time:seconds+1. }
        flight_log_event("ascent_display_sample",detail).
    }
}

// Record the one-time display owner handoff without adding UI work or changing
// medium/high sample cadence. Called only by the live recovery display lifecycle.
function flight_log_ascent_display_transition {
    parameter recovery_mode, recovery_phase, terminal_phase, flight_step.
    if POS_LOG_LEVEL < 1 { return. }
    flight_log_event("ascent_display_transition","action=close|display=ascent_recovery|owner=landing_reentry"+
        "|mode="+recovery_mode+"|recovery_phase="+recovery_phase+
        "|terminal_phase="+terminal_phase+"|step="+flight_step).
}

// Selection-time cached evidence only. Never called from trajectory predictors.
// Low records the decision snapshot; medium/high retain their normal sample cadence.
function flight_log_runway_candidates {
    parameter selection, selection_mode.
    if POS_LOG_LEVEL = 0 { return. }
    flight_log_event("recovery_runway_screen","mode="+selection_mode+
        "|rule="+selection["selection_rule"]+"|assessment_ut="+selection["assessment_ut"]+
        "|complete="+selection["search_complete"]+"|evaluated="+selection["candidates"]:length+
        "|selected="+selection["selected"]).
    for candidate_record in selection["candidates"] {
        local chosen is false.
        if selection["selected"] {
            set chosen to candidate_record["location"] = selection["location"] and
                candidate_record["runway_num"] = selection["runway_num"].
        }
        local candidate_detail is "mode="+selection_mode+"|location="+candidate_record["location"]+
            "|runway="+candidate_record["runway_num"]+"|range_m="+candidate_record["distance_m"]+
            "|score="+candidate_record["score"]+"|eligible="+candidate_record["eligible"]+"|chosen="+chosen.
        if candidate_record:haskey("heading_error") {
            set candidate_detail to candidate_detail+"|heading_error="+candidate_record["heading_error"]+
                "|penalty_m="+candidate_record["penalty_m"].
        }
        if candidate_record:haskey("length_m") {
            set candidate_detail to candidate_detail+"|length_m="+round(candidate_record["length_m"]).
        }
        flight_log_event("recovery_runway_candidate",candidate_detail).
    }
}

// Takeoff evidence uses events.csv without changing the flight.csv schema.
// Low: predictions and transitions. Medium: 1 Hz. High: each physics tick.
// Called only from the real ascent executive, never aerodynamic predictors.
function flight_log_takeoff_prediction {
    parameter estimate, prediction_phase.
    if POS_LOG_LEVEL = 0 { return. }
    flight_log_event("takeoff_prediction","phase="+prediction_phase+
        "|reason="+estimate["reason"]+"|model_valid="+estimate["model_valid"]+
        "|sufficient="+estimate["sufficient"]+"|mass_t="+estimate["mass_t"]+
        "|nominal_propulsion_assumed="+estimate["nominal_propulsion_assumed"]+
        "|roll_coefficient="+estimate["roll_coefficient"]+"|roll_model="+estimate["roll_model"]+
        "|roll_within_fit_bounds="+estimate["roll_within_fit_bounds"]+"|roll_evidence="+estimate["roll_evidence"]+
        "|rotate_mps="+AVES["Speed"]["Rotate"]+"|liftoff_mps="+estimate["liftoff_speed_mps"]+
        "|rotation_m="+estimate["rotation_distance_m"]+"|liftoff_m="+estimate["liftoff_distance_m"]+
        "|climb_m="+estimate["climb_distance_m"]+"|screen_height_m="+estimate["screen_height_m"]+
        "|required_m="+estimate["required_runway_m"]+"|required_departure_m="+estimate["required_departure_m"]+
        "|departure_status="+estimate["departure_status"]+"|departure_evidence="+estimate["departure_evidence"]+
        "|liftoff_fits="+estimate["liftoff_fits"]+"|screen_fits="+estimate["screen_fits"]+
        "|estimated_feasible="+estimate["estimated_feasible"]+"|screen_beyond_runway_m="+estimate["screen_beyond_runway_m"]+
        "|remaining_m="+estimate["remaining_runway_m"]+
        "|field_altitude_m="+estimate["field_altitude_m"]+
        "|geometry_valid="+estimate["geometry_valid"]+"|along_track_m="+estimate["along_track_m"]+
        "|cross_track_m="+estimate["cross_track_m"]+"|facing_error_deg="+estimate["facing_error_deg"]+
        "|margin_m="+estimate["runway_margin_m"]+"|distance_margin_fraction="+estimate["distance_margin_fraction"]+
        "|reference_stop_at_rotation_m="+estimate["reference_stop_at_rotation_m"]+
        "|stop_reference_valid="+estimate["stop_reference_valid"]).
}

function flight_log_takeoff_observe {
    parameter evidence, estimate, roll_start_position, release_ut, ascent_phase.
    if POS_LOG_LEVEL = 0 { return. }
    local transition is "".
    if not evidence["released"] {
        set evidence["released"] to true.
        set transition to "brake_release".
    } else if not evidence["rotated"] and ascent_phase = "rotate" {
        set evidence["rotated"] to true.
        set transition to "rotation".
    } else if not evidence["airborne"] and ship:status = "FLYING" and ship:verticalspeed > 0.3 {
        set evidence["airborne"] to true.
        set transition to "liftoff".
    } else if evidence["airborne"] and ship:altitude - evidence["base_altitude_m"] >= estimate["screen_height_m"] {
        set evidence["screen_reached"] to true.
        set transition to "screen_height".
    }
    local sample_due is POS_LOG_LEVEL >= 2 and time:seconds >= evidence["next_sample"].
    if transition = "" and not sample_due { return. }
    local detail is "phase="+ascent_phase+"|elapsed_s="+(time:seconds-release_ut)+
        "|roll_m="+calcdistance_m(roll_start_position,ship:geoposition)+
        "|speed_mps="+ship:airspeed+"|vs_mps="+ship:verticalspeed+
        "|height_m="+(ship:altitude-evidence["base_altitude_m"])+
        "|pitch_deg="+pitch_for()+"|mass_t="+ship:mass+"|thrust_kn="+ship:thrust+
        "|status="+ship:status+"|predicted_liftoff_m="+estimate["liftoff_distance_m"]+
        "|predicted_required_m="+estimate["required_runway_m"]+
        "|predicted_departure_m="+estimate["required_departure_m"]+
        "|departure_status="+estimate["departure_status"]+"|departure_evidence="+estimate["departure_evidence"].
    if transition <> "" { flight_log_event("takeoff_"+transition,detail). }
    if sample_due {
        set evidence["next_sample"] to time:seconds+0.02.
        if POS_LOG_LEVEL = 2 { set evidence["next_sample"] to time:seconds+1. }
        flight_log_event("takeoff_sample",detail).
    }
}

function flight_log_rcs_observe {
    parameter apsis, target_altitude, evidence.
    if POS_LOG_LEVEL < 2 { return. }
    if time:seconds < evidence["next_sample"] { return. }
    local sample_period is 0.02.
    if POS_LOG_LEVEL = 2 { set sample_period to 1. }
    set evidence["next_sample"] to time:seconds+sample_period.
    local actual is ship:apoapsis.
    if apsis = "periapsis" { set actual to ship:periapsis. }
    flight_log_event("rcs_correction_sample","apsis="+apsis+"|target_m="+target_altitude+"|actual_m="+actual+"|error_m="+(actual-target_altitude)+"|fore="+ship:control:fore+"|mass="+ship:mass).
}

// Called only behind flight_log_tick's existing medium/high cadence gate.
// No terrain queries or predictions: observe the executive's cached decision.
function flight_log_contingency_sample {
    parameter state.
    local detail is "phase="+state["phase"]+"|altitude="+ship:altitude+
        "|speed="+ship:airspeed+"|vs="+ship:verticalspeed+
        "|mass="+ship:mass+"|lf="+ship:liquidfuel+"|ox="+ship:oxidizer+
        "|rapiers_out="+state["scenario"]["rapiers_out"]+
        "|nervs_out="+state["scenario"]["nervs_out"]+
        "|throttle="+ship:control:mainthrottle+"|throttle_command="+dapthrottle+
        "|aoa_actual="+calc_aoa()+
        "|gpws="+dap["envelope"]["terrain_state"]+
        "|bottom_height="+ship:bounds:bottomalt+"|bank="+roll_for().
    if state:haskey("recovery_reason") {
        set detail to detail+"|recovery_reason="+state["recovery_reason"].
    }
    if state:haskey("local_terrain_height") {
        set detail to detail+"|local_terrain_height="+state["local_terrain_height"].
    }
    if state:haskey("released_lf_reserve") {
        set detail to detail+"|released_lf_reserve="+state["released_lf_reserve"].
    }
    if state:haskey("emergency_aoa") {
        set detail to detail+"|emergency_aoa="+state["emergency_aoa"].
        if state:haskey("emergency_desired_vs") {
            set detail to detail+"|emergency_desired_vs="+state["emergency_desired_vs"]+
                "|emergency_bottom_clearance="+state["emergency_bottom_clearance"].
        }
        if state:haskey("emergency_predicted_vs") {
            set detail to detail+"|emergency_predicted_vs="+state["emergency_predicted_vs"]+
                "|emergency_vertical_acceleration="+state["emergency_vertical_acceleration"].
        }
        set detail to detail+"|emergency_replan_ut="+state["emergency_replan_ut"].
    }
    if state["target"]["selected"] {
        set detail to detail+"|kind="+state["target"]["kind"]+
            "|range="+state["target"]["distance_m"]+"|energy_margin="+state["target"]["margin"].
        if state["target"]:haskey("emergency") {
            set detail to detail+"|emergency="+state["target"]["emergency"]+
                "|risk_score="+state["target"]["score"]+"|relief="+state["target"]["relief"]+
                "|ridge="+state["target"]["ridge"]+"|water_fraction="+state["target"]["water_fraction"].
        }
    }
    if state:haskey("nerv_power") {
        set detail to detail+"|nerv_available_thrust_kn="+state["nerv_power"]["thrust_kn"]+
            "|nerv_acceleration="+state["nerv_power"]["acceleration"]+
            "|nerv_isp="+state["nerv_power"]["isp"]+"|nerv_dv="+state["nerv_power"]["dv"]+
            "|nerv_vacuum_dv="+state["nerv_power"]["vacuum_dv"]+
            "|lf_reserve="+state["lf_reserve"]+"|assist_height="+state["assist_height"]+
            "|apoapsis="+ship:apoapsis+"|periapsis="+ship:periapsis.
        if state["target"]["selected"] and state["target"]:haskey("unpowered_margin") {
            set detail to detail+"|unpowered_margin="+state["target"]["unpowered_margin"].
        }
        if state["entry_target"]["selected"] {
            set detail to detail+"|entry_range="+state["entry_target"]["distance_m"]+
                "|entry_margin="+state["entry_target"]["margin"].
        }
        if state:haskey("orbit_budget") {
            set detail to detail+"|orbit_required_dv="+state["orbit_budget"]["required_dv"]+
                "|orbit_dv_margin="+state["orbit_budget"]["margin"].
        }
        if state:haskey("orbit_pitch") { set detail to detail+"|orbit_pitch="+state["orbit_pitch"]. }
        if state:haskey("orbit_alignment") { set detail to detail+"|orbit_alignment="+state["orbit_alignment"]. }
    }
    if state:haskey("ditch_aoa") {
        set detail to detail+"|ditch_aoa="+state["ditch_aoa"]+"|bottom_height="+ship:bounds:bottomalt.
    }
    if state:haskey("water_desired_vs") {
        set detail to detail+"|water_desired_vs="+state["water_desired_vs"]+
            "|water_throttle="+state["water_throttle"]+"|water_brakes="+state["water_brakes"]+
            "|water_entry_height="+state["water_entry_height"]+
            "|water_expected_settle_speed="+state["water_expected_settle_speed"].
        if state:haskey("water_clearance_target") {
            if state:haskey("water_level_aoa") { set detail to detail+"|water_level_aoa="+state["water_level_aoa"]+"|water_rcs="+rcs. }
            set detail to detail+"|water_clearance_target="+state["water_clearance_target"]+
                "|water_predicted_height="+state["water_predicted_height"]+
                "|water_hold_gate="+state["water_hold_gate"]+
                "|water_aoa_saturated="+state["water_aoa_saturated"]+
                "|water_aoa_tracking_error="+state["water_aoa_tracking_error"].
        }
    }
    if state:haskey("water_predicted_vs") {
        set detail to detail+"|water_predicted_vs="+state["water_predicted_vs"]+
            "|water_vertical_acceleration="+state["water_vertical_acceleration"].
    }
    if state:haskey("dump_lf_floor") {
        set detail to detail+"|dump_lf_floor="+state["dump_lf_floor"]+
            "|fuel_dump_active="+state["fuel_dump_active"].
    }
    if state:haskey("contact_observed") {
        set detail to detail+"|contact_observed="+state["contact_observed"].
    }
    flight_log_event("contingency_sample",detail).
}

// Passive RTLS evidence. Low records state transitions; medium samples at
// 1 Hz and high once per control tick. Never called from a predictor.
function flight_log_rtls_observe {
    parameter state, evidence.
    if POS_LOG_LEVEL = 0 { return. }
    if evidence["phase"] <> state["phase"] or evidence["active"] <> state["active"] {
        flight_log_event("rtls_phase","from="+evidence["phase"]+"|to="+state["phase"]+
            "|source_step="+state["source_step"]+"|submode="+state["submode"]+
            "|active="+state["active"]+"|success="+state["result"]["success"]+
            "|reason="+state["result"]["reason"]).
        set evidence["phase"] to state["phase"].
        set evidence["active"] to state["active"].
    }
    if POS_LOG_LEVEL < 2 or not state["active"] { return. }
    if POS_LOG_LEVEL = 2 and time:seconds < evidence["next_sample"] { return. }
    if POS_LOG_LEVEL = 2 { set evidence["next_sample"] to time:seconds+1. }
    flight_log_event("rtls_sample","phase="+state["phase"]+"|source_step="+state["source_step"]+
        "|submode="+state["submode"]+"|rapiers_out="+state["scenario"]["rapiers_out"]+
        "|nervs_out="+state["scenario"]["nervs_out"]+"|altitude="+ship:altitude+
        "|speed="+ship:airspeed+"|vs="+ship:verticalspeed+"|mass="+ship:mass+
        "|lf="+ship:liquidfuel+"|ox="+ship:oxidizer+"|throttle_command="+dapthrottle+
        "|throttle_actual="+ship:control:mainthrottle+"|heading="+compass_for_prograde()+
        "|bank_target="+dap["aoa"]["target_bank"]+"|aoa_target="+dap["aoa"]["target_aoa"]+
        "|location="+state["target"]["location"]+"|runway="+state["target"]["runway_num"]+
        "|handoff_started="+state["handoff"]["started"]).
}

// Cached executive fields only. This helper does not query parts, terrain,
// aerodynamic addons or predictors; the caller owns the sample cadence.
function flight_log_recovery_fields {
    parameter cached, prefix, names.
    local detail is "".
    for field_name in names {
        if cached:haskey(field_name) {
            set detail to detail+"|"+prefix+field_name+"="+cached[field_name].
        }
    }
    return detail.
}

function flight_log_recovery_sample {
    parameter state.
    if POS_LOG_LEVEL < 2 { return. }
    local detail is "mode="+state["mode"]+"|phase="+state["phase"]+
        "|source_step="+state["source_step"]+"|active="+state["active"]+
        "|lf="+ship:liquidfuel+"|ox="+ship:oxidizer+
        "|altitude="+ship:altitude+"|speed="+ship:airspeed+"|vs="+ship:verticalspeed+
        "|apoapsis="+ship:apoapsis+"|periapsis="+ship:periapsis+
        "|thrust="+ship:thrust+"|throttle_command="+dapthrottle+
        "|throttle_actual="+ship:control:mainthrottle+
        "|aoa_command="+dap["aoa"]["target_aoa"]+"|bank_command="+dap["aoa"]["target_bank"].
    set detail to detail+flight_log_recovery_fields(state,"",list(
        "current_step","ascent_phase","current_ascent_phase","nominal_cutoff","lf_reserve","ox_reserve",
        "orbit_attempted","orbit_abandoned","suppress_orbit","committed",
        "assist_acceleration","alignment","orbit_alignment","orbit_pitch","burn_started","burn_deadline",
        "return_burn_started","return_burn_deadline","capture_gate_since",
        "burn_seconds","burn_started_ut","return_started_ut","return_deadline_ut","return_ready_ut","orbit_started_ut","escape_pitch",
        "energy_height","energy_margin","progress_speed","progress_climb","pitch","entry_verified",
        "aed_intent","aed_energy","aed_energy_margin","aed_distance","aed_heading_error",
        "aed_assist_time","aed_assist_dv","aed_assist_lf","aed_assist_ox",
        "aed_capture_since","aed_committed","aed_powered","aed_candidate","aed_search_cycles",
        "aed_turn_distance","aed_turn_ready","aed_deadline_logged","aed_desired_vs","aed_airbrake",
        "aed_capture_valid","aed_capture_reason","aed_propulsion_mode","aed_power_retry_until",
        "aed_air_retry_after","aed_bank_limit","aed_steep_bank","aed_runway_distance",
        "aed_terminal_required","aed_capture_height" )).
    if state:haskey("aed_search") {
        set detail to detail+flight_log_recovery_fields(state["aed_search"],"aed_search_",list(
            "index","family","started","complete","reason" )).
    }
    for cache_name in list("power","nerv_power","orbit_budget","ato_budget","edr_budget","budget","aed","capture","gates","orbit_prediction","return_plan") {
        if state:haskey(cache_name) {
            set detail to detail+flight_log_recovery_fields(state[cache_name],cache_name+"_",list(
                "thrust","thrust_kn","acceleration","dv","mass_flow","lf_flow","ox_flow",
                "healthy_rapiers","healthy_nervs","burn_time","isp","vacuum_isp",
                "required_dv","margin","possible","reason","predicted_apoapsis","predicted_periapsis",
                "apoapsis","periapsis","duration","elapsed","time_to_entry","time_to_apoapsis",
                "energy_height","energy_margin","position","heading","altitude","speed","sink",
                "capture_altitude","capture_speed","capture_distance","stable_since","valid",
                "predicted_ap","predicted_pe","burn_seconds","pitch","window_ut","entry_speed",
                "entry_slope","footprint","vacuum_dv","vacuum_thrust" )).
        }
    }
    if state:haskey("target") {
        set detail to detail+flight_log_recovery_fields(state["target"],"target_",list(
            "selected","location","runway_num","heading","altitude","distance_m","margin","reason","provisional" )).
        if state["target"]:haskey("capture_interface") {
            set detail to detail+flight_log_recovery_fields(state["target"]["capture_interface"],"target_capture_",list(
                "target_altitude","target_speed","altitude_tolerance","speed_tolerance","heading_tolerance" )).
        }
        if state["target"]:haskey("screen") {
            set detail to detail+flight_log_recovery_fields(state["target"]["screen"],"target_screen_",list(
                "energy_margin","shortage_margin","excess_margin","turn_cost","range_margin","possible","reason" )).
        }
    }
    if state:haskey("capture_interface") {
        set detail to detail+flight_log_recovery_fields(state["capture_interface"],"capture_",list(
            "target_altitude","target_speed","altitude_tolerance","speed_tolerance","heading_tolerance" )).
    }
    if state:haskey("result") {
        set detail to detail+flight_log_recovery_fields(state["result"],"outcome_",list("success","reason" )).
    }
    if state:haskey("engines") {
        for family_name in list("rapier","nerv") {
            if state["engines"]:haskey(family_name) {
                local family is state["engines"][family_name].
                set detail to detail+flight_log_recovery_fields(family,family_name+"_",list("installed","working","failed" )).
                if family:haskey("failed_ids") {
                    for failed_id in family["failed_ids"]:keys {
                        set detail to detail+"|failed_"+family_name+"_"+failed_id+"=true".
                    }
                }
            }
        }
    }
    if defined recovery_engines {
        for engine_id in recovery_engines:keys {
            set detail to detail+flight_log_recovery_fields(recovery_engines[engine_id],"engine_"+engine_id+"_",list(
                "kind","failed","isolated","desired","original_limit","limit","side" )).
        }
    }
    flight_log_event("recovery_sample",detail).
}


function flight_log_terrain_header {
    return ",gpws_escape_mode,gpws_long_margin,gpws_time_to_conflict,gpws_long_range,gpws_scan_age,gpws_escape_heading,gpws_escape_offset,gpws_escape_margin,gpws_escape_valid,gpws_threat_latitude,gpws_threat_longitude,gpws_threat_height,departure_route_valid,departure_route_index,departure_route_count,departure_route_margin,alignment_pitch_floor,alignment_bank,alignment_aoa,alignment_pitch_limit,gpws_trigger_reason,gpws_time_left,gpws_recovery_margin,gpws_safe_delay,gpws_recovery_acceleration,gpws_recovery_threat_latitude,gpws_recovery_threat_longitude,gpws_recovery_threat_height,gpws_glideslope_state,gpws_glideslope_clearance,gpws_glideslope_distance".
}

function flight_log_terrain_columns {
    local columns is ",idle,999999,999999,0,-1,0,0,-999999,False,0,0,0".
    if dap["envelope"]:haskey("terrain_navigation") {
        local scan is dap["envelope"]["terrain_navigation"].
        set columns to ","+scan["mode"]+","+scan["central_margin"]+","+
            max(0,scan["conflict_ut"]-time:seconds)+","+scan["range"]+","+
            (time:seconds-scan["central_ut"])+","+scan["escape_course"]+","+
            scan["escape_offset"]+","+scan["escape_margin"]+","+scan["escape_valid"]+","+
            scan["threat_lat"]+","+scan["threat_lng"]+","+scan["threat_height"].
    }
    if defined departure_route {
        set columns to columns+","+departure_route["valid"]+","+departure_route["index"]+","+
            departure_route["waypoints"]:length+","+departure_route["margin"].
    } else { set columns to columns+",False,0,0,0". }
    if defined ascent_alignment_debug {
        set columns to columns+","+ascent_alignment_debug["pitch_floor"]+","+
            ascent_alignment_debug["bank"]+","+ascent_alignment_debug["aoa"].
    } else { set columns to columns+",0,0,0". }
    if defined ascent_alignment_debug {
        set columns to columns+","+AVES["Ascent"]["alignment_max_pitch"].
    } else { set columns to columns+",0". }
    if dap["envelope"]:haskey("terrain_navigation") {
        local scan is dap["envelope"]["terrain_navigation"].
        set columns to columns+","+scan["trigger_reason"]+","+scan["time_left"]+","+
            scan["recovery_margin"]+","+max(-1,scan["safe_delay"]-max(0,time:seconds-scan["central_ut"]))+","+
            (choose scan["escape"]["acceleration"] if scan["escape"]["valid"] else 0)+","+scan["recovery_threat_lat"]+","+
            scan["recovery_threat_lng"]+","+scan["recovery_threat_height"].
    } else { set columns to columns+",not_scanned,999999,-999999,-1,0,0,0,0". }
    if dap["envelope"]:haskey("terrain_glideslope_state") and dap["envelope"]:haskey("terrain_navigation") {
        local scan is dap["envelope"]["terrain_navigation"].
        set columns to columns+","+dap["envelope"]["terrain_glideslope_state"]+","+
            scan["glideslope_clearance"]+","+scan["glideslope_distance"].
    } else { set columns to columns+",off,999999,0". }
    return columns.
}

function flight_log_terrain_observe {
    if POS_LOG_LEVEL < 1 { return. }
    local scan is dap["envelope"]["terrain_navigation"].
    // A scan that never ran keeps its initial choice.
    local never_started is scan["started_ut"] = -999999 and scan["mode"] = "idle".
    if never_started and POS_LOG_TERRAIN_IDLE { return. }
    set POS_LOG_TERRAIN_IDLE to never_started.
    local choice_key is scan["mode"]+"|"+scan["escape_offset"]+"|"+scan["escape_valid"]+
        "|"+scan["trigger_reason"].
    if choice_key = POS_LOG_LAST_TERRAIN_CHOICE { return. }
    set POS_LOG_LAST_TERRAIN_CHOICE to choice_key.
    local recovery_detail is "".
    local escape is scan["escape"].
    if escape["valid"] {
        set recovery_detail to "|escape_acceleration="+round(escape["acceleration"],2)+"|escape_response="+round(escape["response"],2)+
            "|escape_climb="+round(escape["climb"],1)+"|escape_powered="+escape["powered"]+"|escape_floor="+round(scan["escape_floor"],1)+
            "|pressure_kpa="+round(escape["pressure"],2)+"|source_speed="+round(escape["speed"],1)+"|source_mass="+round(escape["mass"],2)+
            "|source_vs="+round(escape["vs"],1).
    }
    flight_log_event("gpws_escape","mode="+scan["mode"]+"|course="+scan["escape_course"]+
        "|offset="+scan["escape_offset"]+"|margin="+scan["escape_margin"]+
        "|central_margin="+scan["central_margin"]+"|scan_age="+(time:seconds-scan["completed_ut"])+
        "|time_to_conflict="+max(0,scan["conflict_ut"]-time:seconds)+
        "|threat_lat="+scan["threat_lat"]+"|threat_lng="+scan["threat_lng"]+
        "|threat_height="+scan["threat_height"]+"|approach_clear="+scan["central_approach_clear"]+
        "|range="+scan["range"]+
        "|trigger="+scan["trigger_reason"]+"|time_left="+round(scan["time_left"],2)+
        "|recovery_margin="+scan["recovery_margin"]+
        "|safe_delay="+max(-1,scan["safe_delay"]-max(0,time:seconds-scan["central_ut"]))+
        "|recovery_threat_lat="+scan["recovery_threat_lat"]+"|recovery_threat_lng="+scan["recovery_threat_lng"]+
        "|recovery_threat_height="+scan["recovery_threat_height"]+recovery_detail).
}

function flight_log_departure_plan {
    parameter route_plan.
    if POS_LOG_LEVEL < 1 { return. }
    flight_log_event("departure_plan","valid="+route_plan["valid"]+"|reason="+route_plan["reason"]+
        "|first_course="+route_plan["first_course"]+"|margin="+route_plan["margin"]+
        "|mass="+route_plan["mass"]+"|waypoints="+route_plan["waypoints"]:length).
    if route_plan:haskey("model_gradient") {
        flight_log_event("departure_model","gradient="+route_plan["model_gradient"]+
            "|speed="+route_plan["model_speed"]+"|sample_spacing="+route_plan["sample_spacing"]+
            "|model_valid="+route_plan["model_valid"]).
    }
    if route_plan:haskey("model_initial_gradient") {
        flight_log_event("departure_climb_model","initial_gradient="+route_plan["model_initial_gradient"]+
            "|established_gradient="+route_plan["model_gradient"]+
            "|delay_distance="+route_plan["model_climb_delay"]+"|ramp_distance="+route_plan["model_climb_ramp"]+
            "|alignment_pitch_limit="+AVES["Ascent"]["alignment_max_pitch"]+
            "|evidence=flight_405|model_valid="+route_plan["model_valid"]).
    }
    if route_plan:haskey("candidates") {
        local candidate_index is 0.
        for route_candidate in route_plan["candidates"] {
            flight_log_event("departure_candidate","index="+candidate_index+
                "|course="+route_candidate["course"]+"|offset="+route_candidate["offset"]+
                "|valid="+route_candidate["valid"]+"|margin="+route_candidate["margin"]+
                "|clearance="+route_candidate["clearance"]+"|distance="+route_candidate["distance"]+
                "|predicted_bottom="+route_candidate["predicted_bottom"]+
                "|required_clearance="+route_candidate["required_clearance"]+
                "|terrain_height="+route_candidate["terrain_height"]+
                "|lat="+route_candidate["latitude"]+"|lng="+route_candidate["longitude"]+
                "|first_conflict_seconds="+route_candidate["first_conflict_seconds"]+
                "|required_gradient="+route_candidate["required_gradient"]+
                "|turn_distance="+route_candidate["turn_distance"]+"|final_course="+route_candidate["final_course"]).
            set candidate_index to candidate_index+1.
        }
        if route_plan["best_rejected"]:length > 0 {
            local rejected_candidate is route_plan["best_rejected"].
            flight_log_event("departure_best_rejected","course="+rejected_candidate["course"]+
                "|margin="+rejected_candidate["margin"]+"|distance="+rejected_candidate["distance"]+
                "|required_gradient="+rejected_candidate["required_gradient"]+
                "|lat="+rejected_candidate["latitude"]+"|lng="+rejected_candidate["longitude"]).
        }
    }
    local waypoint_index is 0.
    for route_waypoint in route_plan["waypoints"] {
        flight_log_event("departure_plan_waypoint","index="+waypoint_index+
            "|lat="+route_waypoint:lat+"|lng="+route_waypoint:lng).
        set waypoint_index to waypoint_index+1.
    }
}

// Passive display evidence, called only from the live entry executive. Low:
// transitions only. Medium: <=1 Hz rollout samples. High: <=2 Hz GUI samples.
// No logger or display code is invoked by sim_with_bank / trajectory predictors.
function flight_log_return_display {
    parameter snapshot.
    if POS_LOG_LEVEL < 1 { return. }
    local display_mode is snapshot["mode"].
    local state_key is display_mode+"|"+snapshot["guidance_state"].
    if display_mode = "ROLLOUT" {
        set state_key to state_key+"|"+snapshot["stop_valid"]+"|"+snapshot["stop_reason"]+
            "|overrun="+(snapshot["stop_valid"] and snapshot["stop_margin"] < 0)+
            "|shown="+snapshot["stop_shown_source"]+
            "|shown_overrun="+(snapshot["stop_shown_source"] <> "none" and snapshot["stop_shown_margin"] < 0).
    }
    if display_mode = "FINAL" and snapshot:haskey("angular_valid") {
        set state_key to state_key+"|angular_valid="+snapshot["angular_valid"].
    }
    if state_key <> POS_LOG_RETURN_KEY {
        local angular_detail is "".
        if display_mode = "FINAL" and snapshot:haskey("angular_valid") {
            set angular_detail to "|angular_valid="+snapshot["angular_valid"]+
                "|gl_angle_deg="+snapshot["gl_angle"]+"|gs_angle_deg="+snapshot["gs_angle"].
        }
        flight_log_event("return_display_state","mode="+display_mode+
            "|state="+snapshot["guidance_state"]+"|stop_valid="+snapshot["stop_valid"]+
            "|stop_reason="+snapshot["stop_reason"]+"|cross_track="+snapshot["cross_track"]+
            "|glideslope_error="+snapshot["glideslope_error"]+"|stop_margin="+snapshot["stop_margin"]+
            "|shown_source="+snapshot["stop_shown_source"]+"|shown_margin="+snapshot["stop_shown_margin"]+angular_detail).
        set POS_LOG_RETURN_KEY to state_key.
    }
    if POS_LOG_LEVEL < 2 or display_mode <> "ROLLOUT" or time:seconds < POS_LOG_RETURN_NEXT_SAMPLE { return. }
    local sample_period is 0.5.
    if POS_LOG_LEVEL = 2 { set sample_period to 1. }
    set POS_LOG_RETURN_NEXT_SAMPLE to time:seconds+sample_period.
    flight_log_event("landing_rollout_estimate","valid="+snapshot["stop_valid"]+
        "|reason="+snapshot["stop_reason"]+"|ground_speed="+ship:groundspeed+
        "|wheel_brakes="+brakes+"|vessel_status="+ship:status+
        "|deceleration="+snapshot["stop_deceleration"]+
        "|distance="+snapshot["stop_distance"]+"|margin="+snapshot["stop_margin"]+
        "|runway_remaining="+snapshot["runway_remaining"]+"|cross_track="+snapshot["cross_track"]+
        "|model_valid="+snapshot["stop_model_valid"]+"|model_distance="+snapshot["stop_model_distance"]+
        "|shown_source="+snapshot["stop_shown_source"]+"|shown_distance="+snapshot["stop_shown_distance"]+
        "|shown_margin="+snapshot["stop_shown_margin"]+"|mass="+ship:mass).
}

// A prediction job lexicon holds apoapsis/periapsis only once it has been
// started; a "waiting" placeholder has only a status. kOS stops the script on
// a missing key, so the observer reads through this.
function flight_log_lex_number {
    parameter source, key_name, fallback.
    if source:istype("Lexicon") and source:haskey(key_name) { return source[key_name]. }
    return fallback.
}

// Auto guidance keeps its own predicted apoapsis; a manual pass has only the
// preview job. A running job holds apoapsis 0, which reads as unavailable.
function flight_log_aerobrake_predicted_ap {
    parameter guidance_state, prediction_job.
    local guided_ap is flight_log_lex_number(guidance_state,"predicted_ap",-1).
    if guided_ap > 0 { return guided_ap. }
    if flight_log_lex_number(prediction_job,"status","") = "complete" {
        return flight_log_lex_number(prediction_job,"apoapsis",-1).
    }
    return -1.
}

function flight_log_aerobrake_begin {
    parameter mode, pass_number, target_pe, target_ap, pass_target_ap,
        predicted_ap, predicted_pe, commanded_bank, commanded_aoa.
    if POS_LOG_LEVEL = 0 { return. }
    if predicted_ap <= 0 { set predicted_ap to -1. }
    if predicted_pe <= 0 { set predicted_pe to -1. }
    local current_ap is ship:apoapsis.
    if ship:orbit:eccentricity >= 1 { set current_ap to -1. }
    set POS_LOG_AEROBRAKE["active"] to true.
    set POS_LOG_AEROBRAKE["entry_ut"] to time:seconds.
    set POS_LOG_AEROBRAKE["entry_ap"] to current_ap.
    set POS_LOG_AEROBRAKE["entry_target_pe"] to target_pe.
    set POS_LOG_AEROBRAKE["entry_actual_pe"] to ship:periapsis.
    set POS_LOG_AEROBRAKE["min_altitude"] to ship:altitude.
    set POS_LOG_AEROBRAKE["max_q"] to flight_log_aerobrake_q_kpa().
    set POS_LOG_AEROBRAKE["max_heat_proxy"] to flight_log_aerobrake_heat_flux().
    set POS_LOG_AEROBRAKE["entry_predicted_ap"] to predicted_ap.
    set POS_LOG_AEROBRAKE["last_predicted_ap"] to predicted_ap.
    set POS_LOG_AEROBRAKE["last_predicted_pe"] to predicted_pe.
    set POS_LOG_AEROBRAKE["next_sample_ut"] to -1.
    flight_log_event("aerobrake_pass_entry","mode="+mode+"|pass="+pass_number+
        "|ut="+round(time:seconds,2)+"|ap_before="+round(current_ap,1)+
        "|entry_pe_target="+round(target_pe,1)+"|entry_pe_actual="+round(ship:periapsis,1)+
        "|target_ap="+round(target_ap,1)+"|pass_target_ap="+round(pass_target_ap,1)+
        "|predicted_exit_ap="+round(predicted_ap,1)+"|predicted_exit_pe="+round(predicted_pe,1)+
        "|bank_command="+round(commanded_bank,1)+"|aoa_command="+round(commanded_aoa,1)).
}

// kOS SHIP:Q and SHIP:DYNAMICPRESSURE are both in atmospheres (flight 658:
// 0.00293 at 54.6 km and 2,396 m/s, i.e. 0.297 kPa). Log kPa from SHIP:Q.
function flight_log_aerobrake_q_kpa {
    return ship:q*101.325.
}

// Convective heating scales with rho*v^3; 0.5*rho*v^3 = q*v in W/m^2.
function flight_log_aerobrake_heat_flux {
    return flight_log_aerobrake_q_kpa()*1000*ship:airspeed.
}

function flight_log_aerobrake_sample {
    parameter mode, phase, pass_number, pass_target_ap, predicted_ap, predicted_pe,
        prediction_status, commanded_bank, commanded_aoa.
    if POS_LOG_LEVEL = 0 or not POS_LOG_AEROBRAKE["active"] { return. }
    // Extremes and the latest finished prediction are tracked every tick, so
    // the pass summary is exact at low and medium too; only output is paced.
    local q_kpa is flight_log_aerobrake_q_kpa().
    local heat_flux is q_kpa*1000*ship:airspeed.
    set POS_LOG_AEROBRAKE["min_altitude"] to min(POS_LOG_AEROBRAKE["min_altitude"],ship:altitude).
    set POS_LOG_AEROBRAKE["max_q"] to max(POS_LOG_AEROBRAKE["max_q"],q_kpa).
    set POS_LOG_AEROBRAKE["max_heat_proxy"] to max(POS_LOG_AEROBRAKE["max_heat_proxy"],heat_flux).
    if prediction_status = "complete" {
        set POS_LOG_AEROBRAKE["last_predicted_ap"] to predicted_ap.
        set POS_LOG_AEROBRAKE["last_predicted_pe"] to predicted_pe.
    }
    if POS_LOG_LEVEL < 2 { return. }
    if POS_LOG_LEVEL = 2 and time:seconds < POS_LOG_AEROBRAKE["next_sample_ut"] { return. }
    if POS_LOG_LEVEL = 2 { set POS_LOG_AEROBRAKE["next_sample_ut"] to time:seconds+1. }
    local current_ap is ship:apoapsis.
    if ship:orbit:eccentricity >= 1 { set current_ap to -1. }
    flight_log_event("aerobrake_sample","mode="+mode+"|phase="+phase+"|pass="+pass_number+
        "|ut="+round(time:seconds,2)+"|altitude="+round(ship:altitude,1)+
        "|airspeed="+round(ship:airspeed,1)+
        "|ap_actual="+round(current_ap,1)+"|pe_actual="+round(ship:periapsis,1)+
        "|pass_target_ap="+round(pass_target_ap,1)+"|predicted_status="+prediction_status+
        "|predicted_exit_ap="+round(POS_LOG_AEROBRAKE["last_predicted_ap"],1)+
        "|predicted_exit_pe="+round(POS_LOG_AEROBRAKE["last_predicted_pe"],1)+
        "|bank_command="+round(commanded_bank,1)+"|bank_actual="+round(roll_for(),1)+
        "|aoa_command="+round(commanded_aoa,1)+"|aoa_actual="+round(calc_aoa(),1)+
        "|q_kpa="+round(q_kpa,4)+"|heat_flux_w_m2="+round(heat_flux,1)).
}

function flight_log_aerobrake_exit {
    parameter mode, pass_number, target_ap, pass_target_ap, predicted_ap, predicted_pe.
    if POS_LOG_LEVEL = 0 or not POS_LOG_AEROBRAKE["active"] { return. }
    local predicted_final_ap is POS_LOG_AEROBRAKE["last_predicted_ap"].
    local predicted_final_pe is POS_LOG_AEROBRAKE["last_predicted_pe"].
    local current_ap is ship:apoapsis.
    if ship:orbit:eccentricity >= 1 { set current_ap to -1. }
    if predicted_ap > 0 { set predicted_final_ap to predicted_ap. }
    if predicted_pe > 0 { set predicted_final_pe to predicted_pe. }
    local predicted_ap_error is "unavailable".
    if predicted_final_ap >= 0 and current_ap >= 0 {
        set predicted_ap_error to round(predicted_final_ap-current_ap,1)+"".
    } else if predicted_final_ap < 0 and current_ap < 0 {
        set predicted_ap_error to "unbound".
    }
    flight_log_event("aerobrake_pass_summary","mode="+mode+"|pass="+pass_number+
        "|entry_ut="+round(POS_LOG_AEROBRAKE["entry_ut"],2)+"|exit_ut="+round(time:seconds,2)+
        "|duration_s="+round(time:seconds-POS_LOG_AEROBRAKE["entry_ut"],2)+
        "|entry_ap="+round(POS_LOG_AEROBRAKE["entry_ap"],1)+
        "|exit_ap="+round(current_ap,1)+"|exit_pe="+round(ship:periapsis,1)+
        "|target_ap="+round(target_ap,1)+"|pass_target_ap="+round(pass_target_ap,1)+
        "|entry_predicted_ap="+round(POS_LOG_AEROBRAKE["entry_predicted_ap"],1)+
        "|predicted_exit_ap="+round(predicted_final_ap,1)+
        "|predicted_exit_pe="+round(predicted_final_pe,1)+
        "|predicted_ap_error="+predicted_ap_error+
        "|entry_pe_target="+round(POS_LOG_AEROBRAKE["entry_target_pe"],1)+
        "|entry_pe_actual="+round(POS_LOG_AEROBRAKE["entry_actual_pe"],1)+
        "|min_altitude="+round(POS_LOG_AEROBRAKE["min_altitude"],1)+
        "|max_q_kpa="+round(POS_LOG_AEROBRAKE["max_q"],4)+
        "|max_heat_flux_w_m2="+round(POS_LOG_AEROBRAKE["max_heat_proxy"],1)).
    set POS_LOG_AEROBRAKE["active"] to false.
}
