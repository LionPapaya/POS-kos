RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").
// Passive takeoff/rotate display, two ascent pages, then an insertion page.
// No steering, throttle, engine or abort decisions belong in this library.

function ascent_display_page {
    parameter flight_phase, recovery_phase_name is "", nominal_insertion is false.
    if flight_phase = "launch" or flight_phase = "rotate" or flight_phase = "rendezvous_window" {
        return "TAKEOFF".
    }
    if flight_phase = "circ" or
       (flight_phase = "ato" and (recovery_phase_name = "coast_align" or recovery_phase_name = "insert" or
        (recovery_phase_name = "complete" and nominal_insertion))) { return "CIRC". }
    if flight_phase = "closed_cycle_climb" or flight_phase = "apoapsis_build" or
       flight_phase = "ato" { return "ASCENT 2 / 2". }
    return "ASCENT 1 / 2".
}

// Pixel coordinates match ascent_climb.png. Off-chart markers are hidden,
// never pinned to an edge where they could look like a valid trajectory.
function ascent_display_point {
    parameter chart_altitude, chart_speed.
    return lex("visible",chart_altitude >= 0 and chart_altitude <= 30000 and
        chart_speed >= 0 and chart_speed <= 1800,
        "x",52+568*max(0,min(1800,chart_speed))/1800,
        "y",192-168*max(0,min(30000,chart_altitude))/30000).
}

// Closed-cycle ascent uses orbital speed and a higher altitude range.
function ascent_display_orbit_point {
    parameter chart_altitude, orbital_speed.
    return lex("visible",chart_altitude >= 20000 and chart_altitude <= 80000 and
        orbital_speed >= 1400 and orbital_speed <= 2300,
        "x",52+568*max(0,min(900,orbital_speed-1400))/900,
        "y",192-168*max(0,min(60000,chart_altitude-20000))/60000).
}

function ascent_display_health {
    parameter sample.
    if sample["finished"] { return "FINISHED - inspect final orbit / outcome". }
    if sample["recovery"] { return "RECOVERY - "+sample["phase"]. }
    if not sample["orbit_valid"] { return "CHECK - open trajectory / apsis data unavailable". }
    if sample["dap_mode"] <> "auto" and sample["dap_mode"] <> "AUTO" { return "MANUAL - DAP "+sample["dap_mode"]. }
    if sample["protection"] <> "normal" { return "PROTECTION - "+sample["protection"]. }
    if sample["phase"] = "rendezvous_window" { return "WAITING - rendezvous launch window". }
    if not sample["command_valid"] { return "MONITORING - steering command unavailable". }
    if sample["attitude_error"] > 5 { return "CHECK - steering error > 5 deg". }
    if sample["phase"] = "rotate" { return "ROTATING - waiting for liftoff / clearance". }
    if sample["page"] = "CIRC" and sample["phase"] = "coast_align" {
        return "COAST / ALIGN - waiting for insertion window".
    }
    if not sample["progress_valid"] { return "MONITORING - measuring phase progress". }
    if sample["page"] = "ASCENT 2 / 2" and sample["apo_rate"] <= 0 {
        return "CHECK - apoapsis not increasing".
    }
    if sample["page"] = "CIRC" and sample["throttle"] > 0 and sample["peri_rate"] <= 0 {
        return "CHECK - periapsis not increasing".
    }
    if sample["page"] = "ASCENT 1 / 2" or sample["page"] = "TAKEOFF" {
        if sample["phase"] = "launch" or sample["phase"] = "speed_build" {
            if sample["speed_rate"] <= 0 { return "CHECK - airspeed not increasing". }
        } else if sample["phase"] <> "rendezvous_window" and sample["vertical_speed"] <= 0 {
            return "CHECK - vehicle not climbing".
        }
        if sample["phase"] = "high_altitude_climb" and sample["speed_rate"] <= 0 {
            return "CHECK - climb is not gaining speed".
        }
    }
    return "TRACKING - steering within 5 deg / progress observed".
}

function ascent_display_onoff {
    parameter engine_state.
    if engine_state { return "on". }
    return "off".
}

function ascent_display_clock {
    parameter display_seconds.
    local whole_seconds is floor(max(0,display_seconds)).
    local clock_minutes is floor(whole_seconds/60).
    local clock_seconds is whole_seconds-clock_minutes*60.
    local minute_text is ""+clock_minutes.
    local second_text is ""+clock_seconds.
    if clock_minutes < 10 { set minute_text to "0"+minute_text. }
    if clock_seconds < 10 { set second_text to "0"+second_text. }
    return minute_text+":"+second_text.
}

function ascent_display_fraction {
    parameter current_apoapsis, cutoff_apoapsis.
    if cutoff_apoapsis <= 0 { return 0. }
    return max(0,min(1,current_apoapsis/cutoff_apoapsis)).
}

function ascent_display_speed_marker {
    parameter marker_speed, bar_max_speed.
    return lex("visible",bar_max_speed > 0 and marker_speed >= 0 and marker_speed <= bar_max_speed,
        "x",max(6,min(594,600*marker_speed/max(1,bar_max_speed))),"y",6).
}

// Surface-speed reference only. Uses the existing conservative calibration;
// never substitute this speed curve for the actual runway-stop decision.
function ascent_display_stop_reference {
    parameter reference_speed, stop_config.
    parameter mass_scale is 1.
    return lex("valid",reference_speed >= stop_config["minimum_stop_reference_speed_mps"] and
        reference_speed <= stop_config["maximum_stop_reference_speed_mps"],
        "distance",stop_config["stop_reference_slope"]*max(1,mass_scale)*max(0,reference_speed)^2+stop_config["stop_reference_margin_m"]).
}

// Passive accelerate-stop estimate. Solve remaining = k*(V1^2-v^2)
// + b*V1^2 + margin. k comes from logged takeoffs; b envelopes the twelve
// takeoff-weight aborts. Fixed wheel brake force motivates linear mass
// scaling; do not credit improved braking below the reference mass.
// This does not replace the executive's empirical runway-abort decision.
function ascent_display_v1_prediction {
    parameter remaining_m, current_speed_mps, mass_t, vr_surface_mps, model.
    parameter field_altitude_m is 72.68, runway_key is "".
    local result is lex("valid",false,"speed",0,"limited",false,"remaining_m",remaining_m,
        "mass_t",mass_t,"roll_coefficient",0,"stop_coefficient",0,
        "roll_model","three_field_v2","runway_key",runway_key,"runway_factor",1,
        "reason","runway_unavailable").
    if remaining_m < 0 or current_speed_mps < 0 or mass_t <= 0 or vr_surface_mps <= 0 { return result. }
    local mass_scale is mass_t/model["reference_mass_t"].
    // Use the same field/altitude ground-roll evidence as runway preflight,
    // while preserving the separate historical stopping envelope.
    local roll_fit is takeoff_roll_calibration(mass_t,field_altitude_m,runway_key,
        vr_surface_mps,"acceleration",model).
    set result["roll_model"] to roll_fit["model"].
    set result["runway_factor"] to roll_fit["runway_factor"].
    local roll_k is roll_fit["coefficient"]*roll_fit["mass_scale"].
    local stop_k is model["stop_reference_slope"]*max(1,mass_scale).
    local predicted_speed is sqrt(max(0,(remaining_m-model["stop_reference_margin_m"]+
        roll_k*current_speed_mps^2)/(roll_k+stop_k))).
    local speed_limit is min(vr_surface_mps,model["maximum_stop_reference_speed_mps"]).
    set result["valid"] to true.
    set result["speed"] to min(predicted_speed,speed_limit).
    set result["limited"] to predicted_speed > speed_limit.
    set result["roll_coefficient"] to roll_k.
    set result["stop_coefficient"] to stop_k.
    set result["reason"] to "accelerate_stop_estimate".
    if mass_t < model["minimum_mass_t"] or mass_t > model["maximum_mass_t"] {
        set result["reason"] to "mass_extrapolated".
    }
    if predicted_speed < model["minimum_stop_reference_speed_mps"] {
        set result["valid"] to false.
        set result["reason"] to "below_stop_calibration".
    }
    return result.
}

function ascent_display_init {
    global ascent_display_state is lex("next_update",0,"origin",ship:geoposition,
        "recovery_display_closed",false,
        "trend_ut",-1,"trend_phase","","speed",0,"apo",0,"peri",0,
        "progress_valid",false,"speed_rate",0,"apo_rate",0,"peri_rate",0,
        "v1_called",false,"v1_actual_speed",-1,
        "takeoff_estimate",lex("reason","unknown_runway_or_body","remaining_runway_m",-1,"geometry_valid",false),
        "takeoff_start_position",ship:geoposition).
    global ascent_display_log is lex("page","","phase","","health","","next_sample",0,"last_ut",-1).
}

function ascent_display_collect {
    local cfg is AVES["Ascent"].
    local display_phase is step.
    local recovery_phase_name is "".
    local nominal_insert is false.
    local recovering is false.
    local finished is step = "end".
    local display_outcome is "".
    if defined abort_state and abort_state:haskey("mode") {
        set recovery_phase_name to abort_state["phase"].
        set recovering to abort_state["active"].
        if abort_state:haskey("nominal_insertion") { set nominal_insert to abort_state["nominal_insertion"]. }
        if nominal_insert { set recovering to false. }
        if abort_state["mode"] = "ato" and (step = "ato" or finished) {
            set display_phase to "ato".
        }
        if finished and abort_state:haskey("result") { set display_outcome to abort_state["result"]["reason"]. }
    }
    local page_name is ascent_display_page(display_phase,recovery_phase_name,nominal_insert).
    if display_phase = "ato" { set display_phase to recovery_phase_name. }
    local sample is lex("ut",time:seconds,"phase",display_phase,"page",page_name,
        "finished",finished,"recovery",recovering,"outcome",display_outcome,
        "dap_mode",dap["dap_mode"],"protection",dap["envelope"]["state"],
        "altitude",ship:altitude,"airspeed",ship:airspeed,"surface_speed",ship:velocity:surface:mag,
        "orbit_speed",ship:velocity:orbit:mag,
        "vertical_speed",ship:verticalspeed,"apoapsis",0,"periapsis",0,
        "orbit_valid",ship:orbit:eccentricity < 1,
        "inclination",ship:orbit:inclination,"eta_apoapsis",0,
        "target_ap",TargetApoapsis,"target_pe",TargetPeriapsis,"target_inc",TargetInclination,
        "climb_alt",cfg["climb_altitude"],"climb_speed",cfg["climb_target_speed"],
        "cutoff_ap",TargetApoapsis+cfg["apoapsis_margin"],
        "pitch",pitch_for(),"heading",compass_for(),"command_valid",false,
        "pitch_command",0,"heading_command",0,"attitude_error",0,"command_kind","none",
        "throttle",dapthrottle,"rapier_mode",rapier_mode,"rapiers",rapiers,"nervs",nervs,
        "downrange",calcdistance_m(ascent_display_state["origin"],ship:geoposition),
        "elapsed",0,"burn_seconds",-1,"alignment",-1,"remaining_dv",-1,
        "insertion_valid",false,"burn_window_seconds",-1,"insertion_altitude_ready",false).
    set sample["vr_speed"] to AVES["Speed"]["Rotate"].
    local remaining_for_v1 is -1.
    set sample["roll_start_remaining_m"] to -1.
    local display_takeoff is ascent_display_state["takeoff_estimate"].
    // Geometry determines runway availability. An atmosphere outside the takeoff
    // calibration makes this passive estimate extrapolated, not unavailable.
    if display_takeoff["geometry_valid"] and
       display_takeoff["reason"] <> "unknown_runway_or_body" and
       display_takeoff["reason"] <> "not_aligned_on_runway" {
        set remaining_for_v1 to display_takeoff["remaining_runway_m"].
        set sample["roll_start_remaining_m"] to remaining_for_v1.
        if defined t0 and t0 >= 0 {
            set remaining_for_v1 to max(0,remaining_for_v1-calcdistance_m(ascent_display_state["takeoff_start_position"],ship:geoposition)).
        }
    }
    // Keep field elevation fixed while climbing; this is a runway estimate.
    local field_takeoff_altitude is ship:altitude.
    if display_takeoff:haskey("field_altitude_m") { set field_takeoff_altitude to display_takeoff["field_altitude_m"]. }
    local field_runway_key is "".
    if display_takeoff:haskey("runway_key") { set field_runway_key to display_takeoff["runway_key"]. }
    local v1_prediction is ascent_display_v1_prediction(remaining_for_v1,sample["surface_speed"],ship:mass,
        max(0,sample["vr_speed"]+sample["surface_speed"]-sample["airspeed"]),AVES["Takeoff"],
        field_takeoff_altitude,field_runway_key).
    if v1_prediction["valid"] and display_takeoff["reason"] = "unvalidated_atmosphere" {
        set v1_prediction["reason"] to "atmosphere_extrapolated".
        if ship:mass < AVES["Takeoff"]["minimum_mass_t"] or ship:mass > AVES["Takeoff"]["maximum_mass_t"] {
            set v1_prediction["reason"] to "mass_and_atmosphere_extrapolated".
        }
    }
    set sample["v1_estimate"] to v1_prediction["speed"].
    set sample["v1_prediction"] to v1_prediction.
    set sample["v1_called"] to ascent_display_state["v1_called"].
    set sample["v1_actual_speed"] to ascent_display_state["v1_actual_speed"].
    local stopping_reference is ascent_display_stop_reference(sample["surface_speed"],AVES["Takeoff"],
        ship:mass/AVES["Takeoff"]["reference_mass_t"]).
    set sample["stop_reference_valid"] to stopping_reference["valid"].
    set sample["stop_reference_m"] to stopping_reference["distance"].
    // kOS can throw while pushing an infinite apsis suffix onto its stack.
    // Avoid reading those suffixes at all on an escape trajectory.
    if sample["orbit_valid"] {
        set sample["apoapsis"] to ship:apoapsis.
        set sample["periapsis"] to ship:periapsis.
        set sample["eta_apoapsis"] to ship:orbit:eta:apoapsis.
    }
    if defined t0 and t0 >= 0 { set sample["elapsed"] to max(0,time:seconds-t0). }
    if dap["dap_mode"] = "auto" or dap["dap_mode"] = "AUTO" {
        if dap["str_mode"] = "aerostr" or dap["str_mode"] = "aoa" {
            local command_group is dap["aerostr"].
            local pitch_key is "targetPitch".
            local heading_key is "targetDirection".
            if dap["str_mode"] = "aoa" {
                set command_group to dap["aoa"].
                set pitch_key to "aoa_pitch". set heading_key to "aoa_yaw".
            }
            set sample["pitch_command"] to command_group[pitch_key].
            set sample["heading_command"] to command_group[heading_key].
            set sample["attitude_error"] to max(abs(sample["pitch"]-sample["pitch_command"]),
                abs(normalized_heading_error(sample["heading"],sample["heading_command"]))).
            set sample["command_kind"] to "angles".
            set sample["command_valid"] to true.
        } else if dap["str_mode"] = "vector" {
            set sample["command_kind"] to "vector".
            set sample["command_valid"] to dap["vector"]["targetVector"]:mag > 0.
            if sample["command_valid"] {
                set sample["attitude_error"] to vang(ship:facing:vector,dap["vector"]["targetVector"]).
            }
        }
        // The ascent executive directly locks dap_steering to prograde here.
        if ship:altitude > cfg["space_altitude"] and
           (step = "apoapsis_build" or step = "closed_cycle_climb") {
            set sample["command_kind"] to "prograde".
            set sample["command_valid"] to ship:velocity:orbit:mag > 0.
            if sample["command_valid"] {
                set sample["attitude_error"] to vang(ship:facing:vector,ship:velocity:orbit).
            }
        }
    }
    if defined abort_state and page_name = "CIRC" and not finished {
        if abort_state:haskey("burn_seconds") { set sample["burn_seconds"] to abort_state["burn_seconds"]. }
        if abort_state:haskey("alignment") { set sample["alignment"] to abort_state["alignment"]. }
        if abort_state:haskey("display_insertion_ut") and sample["orbit_valid"] {
            local insertion_age is time:seconds-abort_state["display_insertion_ut"].
            if insertion_age >= 0 and insertion_age <= 3 {
                set sample["insertion_valid"] to true.
                set sample["remaining_dv"] to abort_state["display_remaining_dv"].
                set sample["burn_window_seconds"] to max(0,abort_state["display_window_ut"]-time:seconds).
                set sample["insertion_altitude_ready"] to abort_state["display_altitude_ready"].
            }
        }
    }
    // Measure progress over elapsed seconds, never per control-loop iteration.
    local trend_dt is time:seconds-ascent_display_state["trend_ut"].
    if display_phase <> ascent_display_state["trend_phase"] or trend_dt > 3 or trend_dt < 0 {
        set ascent_display_state["trend_ut"] to -1.
        set ascent_display_state["progress_valid"] to false.
    }
    if ascent_display_state["trend_ut"] < 0 or trend_dt >= 2 {
        if ascent_display_state["trend_ut"] >= 0 {
            set ascent_display_state["speed_rate"] to (ship:airspeed-ascent_display_state["speed"])/trend_dt.
            set ascent_display_state["apo_rate"] to (sample["apoapsis"]-ascent_display_state["apo"])/trend_dt.
            set ascent_display_state["peri_rate"] to (sample["periapsis"]-ascent_display_state["peri"])/trend_dt.
            set ascent_display_state["progress_valid"] to true.
        }
        set ascent_display_state["trend_ut"] to time:seconds.
        set ascent_display_state["trend_phase"] to display_phase.
        set ascent_display_state["speed"] to ship:airspeed.
        set ascent_display_state["apo"] to sample["apoapsis"].
        set ascent_display_state["peri"] to sample["periapsis"].
    }
    for trend_key in list("progress_valid","speed_rate","apo_rate","peri_rate") {
        set sample[trend_key] to ascent_display_state[trend_key].
    }
    set sample["health"] to ascent_display_health(sample).
    if defined abort_state and abort_state:haskey("mode") { ascent_recovery_collect(sample,abort_state). }
    return sample.
}

// Ordinary labels in horizontal rows. Fixed column widths keep changing
// values aligned without relying on tabs or a platform-specific font.
function ascent_display_row {
    parameter parent_box, row_name, compact_row is false.
    local row_group is parent_box:addvlayout().
    local row_box is row_group:addhlayout().
    local caption is row_box:addlabel(row_name).
    set caption:style:width to 220.
    local now_label is row_box:addlabel("--").
    set now_label:style:width to 205. set now_label:style:align to "right".
    local goal_label is row_box:addlabel("--").
    set goal_label:style:width to 205. set goal_label:style:align to "right".
    ascent_display_label_style(caption,12,"left",true).
    ascent_display_label_style(now_label,14,"right").
    ascent_display_label_style(goal_label,14,"right").
    set goal_label:style:textcolor to pos_gui_colour("command").
    local row_rule is row_group:addvlayout().
    set row_rule:style:width to 630. set row_rule:style:height to 1.
    set row_rule:style:bg to "Libraries/gui_images/ascent_track.png".
    set row_rule:style:margin:v to 0. set row_rule:style:padding:v to 0.
    if compact_row {
        // Nominal readouts: seven visible rows at most, 26px each.
        for row_layout in list(row_group,row_box,row_rule) {
            set row_layout:style:padding:v to 0. set row_layout:style:margin:v to 0.
            set row_layout:style:padding:h to 0. set row_layout:style:margin:h to 0.
            set row_layout:style:vstretch to false.
        }
        set row_group:style:height to 26. set row_box:style:height to 25.
        for cell_label in list(caption,now_label,goal_label) {
            set cell_label:style:height to 25. set cell_label:style:vstretch to false.
            set cell_label:style:wordwrap to false.
            set cell_label:style:padding:v to 2. set cell_label:style:margin:v to 0.
            set cell_label:style:margin:h to 0.
        }
    }
    return lex("box",row_group,"caption",caption,"now",now_label,"goal",goal_label).
}

function ascent_display_label_style {
    parameter label_widget, text_size is 14, text_align is "left", muted_text is false.
    pos_gui_label_style(label_widget,text_size,text_align,muted_text).
}

// Switch existing widget groups only; never collect a sample or replay guidance.
function ascent_display_select_view {
    set ascent_display_overview:visible to ascent_display_view = "overview".
    set ascent_display_readouts:visible to ascent_display_view = "readouts".
    if ascent_display_marked_view = ascent_display_view { return. }
    set ascent_display_marked_view to ascent_display_view.
    if ascent_display_view = "overview" {
        set ascent_display_overview_button:text to "[Overview]".
        set ascent_display_readouts_button:text to "Readouts".
        set ascent_display_overview_button:style:bg to "Libraries/gui_images/ascent_track.png".
        set ascent_display_readouts_button:style:bg to "Libraries/gui_images/ascent_panel.png".
    } else {
        set ascent_display_overview_button:text to "Overview".
        set ascent_display_readouts_button:text to "[Readouts]".
        set ascent_display_overview_button:style:bg to "Libraries/gui_images/ascent_panel.png".
        set ascent_display_readouts_button:style:bg to "Libraries/gui_images/ascent_track.png".
    }
}

function create_assent_gui {
    RUNONCEPATH("0:/Libraries/Poseidon_SSTO/ascent_recovery_gui.ks").
    if defined assent_gui { assent_gui:dispose(). } // the window of an earlier ascent may still be open
    global assent_gui is gui(680).
    pos_gui_window_style(assent_gui,680).
    // Flight content grows downward after setup; start near the top so the
    // expanded panel stays accessible on a 1080p display.
    set assent_gui:y to 40.
    local title_row is assent_gui:addhlayout().
    local title_label is title_row:addlabel("<b>POSEIDON ASCENT</b>").
    set title_label:style:width to 370.
    ascent_display_label_style(title_label,16).
    global ascent_display_heading is title_row:addlabel("SETUP").
    set ascent_display_heading:style:width to 170.
    ascent_display_label_style(ascent_display_heading,12,"right",true).
    global assent_minb is title_row:addbutton("-").
    set assent_minb:style:width to 24. set assent_minb:style:height to 24.
    set assent_minb:toggle to true.
    global assent_quitb is title_row:addbutton("X").
    set assent_quitb:style:width to 24. set assent_quitb:style:height to 24.
    global ascent_display_body is assent_gui:addvlayout().
    set assent_minb:onclick to {
        set ascent_display_body:visible to not assent_minb:pressed.
    }.
    set assent_quitb:onclick to {
        // Recovery close is display-only: landing may own the global step.
        local recovery_close is false.
        if defined abort_state and abort_state:haskey("mode") {
            set recovery_close to not ascent_recovery_get(abort_state,"nominal_insertion",false).
        }
        if not recovery_close { set step to "end". }
        assent_gui:hide().
    }.
    local mode_row is ascent_display_body:addhlayout().
    local mode_caption is mode_row:addlabel("DAP").
    set mode_caption:style:width to 44.
    set mode_caption:style:wordwrap to false.
    ascent_display_label_style(mode_caption,12,"left",true).
    global assent_dap_mode_menu is mode_row:addpopupmenu().
    set assent_dap_mode_menu:style:width to 80.
    for mode_name in list("AUTO","CSS","OFF") { assent_dap_mode_menu:addoption(mode_name). }
    set assent_dap_mode_menu:index to 0.
    set assent_dap_mode_menu:onchange to {
        parameter selected_mode.
        set dap["dap_mode"] to selected_mode.
    }.
    global ascent_display_target is mode_row:addlabel("Target orbit: setup").
    set ascent_display_target:style:width to 360.
    ascent_display_label_style(ascent_display_target,12,"left",true).
    global ascent_display_elapsed is mode_row:addlabel().
    set ascent_display_elapsed:style:width to 100.
    ascent_display_label_style(ascent_display_elapsed,12,"right",true).
    global ascent_display_setup is ascent_display_body:addvbox().
    local target_row is ascent_display_setup:addhlayout().
    target_row:addlabel("Ap (m)").
    global assent_apoapsis_input is target_row:addtextfield("80000").
    set assent_apoapsis_input:style:width to 100.
    target_row:addlabel("Pe (m)").
    global assent_periapsis_input is target_row:addtextfield("80000").
    set assent_periapsis_input:style:width to 100.
    target_row:addlabel("Inc (deg)").
    global assent_inclination_input is target_row:addtextfield("0").
    set assent_inclination_input:style:width to 70.
    local rendezvous_row is ascent_display_setup:addhlayout().
    rendezvous_row:addlabel("Rendezvous").
    global assent_rendezvous_menu is rendezvous_row:addpopupmenu().
    assent_rendezvous_menu:addoption("None").
    set assent_rendezvous_menu:index to 0.
    list targets in all_vessels.
    for rendezvous_candidate in all_vessels {
        if rendezvous_candidate <> ship and rendezvous_candidate:body = ship:body {
            assent_rendezvous_menu:addoption(rendezvous_candidate:name).
        }
    }
    local start_button is ascent_display_setup:addbutton("Start ascent").
    global ascent_display_setup_message is ascent_display_setup:addlabel("Set the target orbit, then start.").
    set start_button:onclick to {
        local input_ap is assent_apoapsis_input:text:tonumber(-1).
        local input_pe is assent_periapsis_input:text:tonumber(-1).
        local input_inc is assent_inclination_input:text:tonumber(-999).
        if input_pe > ship:body:atm:height and input_ap >= input_pe and input_inc >= 0 and input_inc <= 180 {
            set confirm_in to true.
        } else {
            set ascent_display_setup_message:text to "Use Ap >= Pe, Pe above atmosphere, inclination 0..180 deg.".
        }
    }.
    global ascent_display_flight is ascent_display_body:addvlayout().
    ascent_display_flight:hide().
    global ascent_page_strip is pos_gui_page_strip(ascent_display_flight,list("TAKEOFF","ASCENT 1","ASCENT 2","CIRC")).
    global ascent_marked_page is "".
    global ascent_display_annunciators is pos_gui_annunciators(ascent_display_flight).
    global ascent_display_status is ascent_display_flight:addlabel().
    ascent_display_label_style(ascent_display_status,13).
    set ascent_display_status:style:bg to "Libraries/gui_images/ascent_panel.png".
    set ascent_display_status:style:padding:h to 12. set ascent_display_status:style:padding:v to 8.
    local phase_row is ascent_display_flight:addhlayout().
    global ascent_display_phase is phase_row:addlabel().
    set ascent_display_phase:style:width to 320.
    ascent_display_label_style(ascent_display_phase,14).
    global ascent_display_engines is phase_row:addlabel().
    set ascent_display_engines:style:width to 310.
    ascent_display_label_style(ascent_display_engines,12,"right",true).
    // Keep the calibrated 640px chart intact. Pages reduce vertical footprint
    // instead of scaling chart coordinates or removing numeric readouts.
    global ascent_display_view is "overview".
    global ascent_display_marked_view is "".
    global ascent_display_view_row is ascent_display_flight:addhlayout().
    global ascent_display_overview_button is ascent_display_view_row:addbutton("Overview").
    global ascent_display_readouts_button is ascent_display_view_row:addbutton("Readouts").
    for view_button in list(ascent_display_overview_button,ascent_display_readouts_button) {
        set view_button:style:height to 26. set view_button:style:vstretch to false.
    }
    set ascent_display_overview_button:onclick to {
        set ascent_display_view to "overview". ascent_display_select_view().
    }.
    set ascent_display_readouts_button:onclick to {
        set ascent_display_view to "readouts". ascent_display_select_view().
    }.
    // A bounded page slot keeps the footer at the same Y when switching views.
    // 264px fits the unscaled 230px chart + caption, or seven 26px table rows.
    global ascent_display_pages is ascent_display_flight:addvlayout().
    set ascent_display_pages:style:height to 264.
    set ascent_display_pages:style:vstretch to false.
    set ascent_display_pages:style:padding:v to 0. set ascent_display_pages:style:margin:v to 0.
    global ascent_display_overview is ascent_display_pages:addvlayout().
    set ascent_display_overview:style:vstretch to false.
    set ascent_display_overview:style:padding:v to 0. set ascent_display_overview:style:margin:v to 0.
    global ascent_display_hero is ascent_display_overview:addvlayout().
    set ascent_display_hero:style:width to 640.
    set ascent_display_hero:style:bg to "Libraries/gui_images/ascent_panel.png".
    set ascent_display_hero:style:padding:h to 16. set ascent_display_hero:style:padding:v to 16.
    global ascent_display_hero_title is ascent_display_hero:addlabel().
    global ascent_display_hero_value is ascent_display_hero:addlabel().
    global ascent_display_hero_detail is ascent_display_hero:addlabel().
    ascent_display_label_style(ascent_display_hero_title,12,"center",true).
    ascent_display_label_style(ascent_display_hero_value,32,"center").
    ascent_display_label_style(ascent_display_hero_detail,14,"center").
    for hero_label in list(ascent_display_hero_title,ascent_display_hero_value,ascent_display_hero_detail) {
        set hero_label:style:width to 608.
    }
    set ascent_display_hero_value:style:height to 48.
    global ascent_display_bar is ascent_display_hero:addvlayout().
    set ascent_display_bar:style:width to 600. set ascent_display_bar:style:height to 8.
    set ascent_display_bar:style:bg to "Libraries/gui_images/ascent_track.png".
    set ascent_display_bar:style:padding:h to 0. set ascent_display_bar:style:padding:v to 0.
    set ascent_display_bar:style:hstretch to false. set ascent_display_bar:style:vstretch to false.
    global ascent_display_bar_fill is ascent_display_bar:addvlayout().
    set ascent_display_bar_fill:style:height to 8.
    set ascent_display_bar_fill:style:hstretch to false.
    set ascent_display_bar_fill:style:vstretch to false.
    set ascent_display_bar_fill:style:padding:h to 0. set ascent_display_bar_fill:style:padding:v to 0.
    set ascent_display_bar_fill:style:bg to "Libraries/gui_images/ascent_fill.png".
    set ascent_display_bar_fill:style:margin:h to 0. set ascent_display_bar_fill:style:margin:v to 0.
    // A transparent layer overlaps the 8px fill using the same calibrated
    // paired-margin placement as the ascent chart markers.
    global ascent_display_speed_ticks is ascent_display_bar:addvlayout().
    set ascent_display_speed_ticks:style:width to 600. set ascent_display_speed_ticks:style:height to 12.
    set ascent_display_speed_ticks:style:padding:h to 0. set ascent_display_speed_ticks:style:padding:v to 0.
    set ascent_display_speed_ticks:style:margin:h to 0. set ascent_display_speed_ticks:style:margin:top to -8.
    global ascent_display_v1_tick is ascent_display_speed_ticks:addlabel().
    set ascent_display_v1_tick:image to "Libraries/gui_images/ascent_v1_tick.png".
    global ascent_display_vr_tick is ascent_display_speed_ticks:addlabel().
    set ascent_display_vr_tick:image to "Libraries/gui_images/ascent_vr_tick.png".
    for speed_tick in list(ascent_display_v1_tick,ascent_display_vr_tick) {
        set speed_tick:style:width to 12. set speed_tick:style:height to 12.
        set speed_tick:style:hstretch to false. set speed_tick:style:vstretch to false.
        set speed_tick:style:padding:h to 0. set speed_tick:style:padding:v to 0.
        set speed_tick:style:margin:h to 0. set speed_tick:style:margin:v to 0.
    }
    global ascent_display_speed_legend is ascent_display_hero:addhlayout().
    set ascent_display_speed_legend:style:margin:top to 8.
    global ascent_display_v1_label is ascent_display_speed_legend:addlabel().
    global ascent_display_vr_label is ascent_display_speed_legend:addlabel().
    set ascent_display_v1_label:style:width to 304. set ascent_display_vr_label:style:width to 304.
    ascent_display_label_style(ascent_display_v1_label,12).
    set ascent_display_v1_label:style:textcolor to pos_gui_colour("command").
    ascent_display_label_style(ascent_display_vr_label,12,"right").
    global ascent_display_hero_note is ascent_display_hero:addlabel().
    set ascent_display_hero_note:style:width to 608.
    ascent_display_label_style(ascent_display_hero_note,12,"center",true).
    global ascent_takeoff_strip is ascent_display_hero:addvlayout().
    set ascent_takeoff_strip:style:width to 600. set ascent_takeoff_strip:style:height to 36.
    set ascent_takeoff_strip:style:padding:h to 0. set ascent_takeoff_strip:style:padding:v to 0.
    set ascent_takeoff_strip:style:bg to "Libraries/gui_images/ascent_runway_scale.png".
    ascent_takeoff_strip:hide().
    global ascent_takeoff_vehicle is ascent_takeoff_strip:addlabel().
    set ascent_takeoff_vehicle:image to "Libraries/gui_images/ascent_vehicle.png".
    global ascent_takeoff_stop is ascent_takeoff_strip:addlabel().
    set ascent_takeoff_stop:image to "Libraries/gui_images/ascent_vr_tick.png".
    for strip_marker in list(ascent_takeoff_vehicle,ascent_takeoff_stop) {
        set strip_marker:style:width to 12. set strip_marker:style:height to 12.
        set strip_marker:style:padding:h to 0. set strip_marker:style:padding:v to 0.
        set strip_marker:style:margin:h to 0. set strip_marker:style:margin:v to 0.
        set strip_marker:style:hstretch to false. set strip_marker:style:vstretch to false.
    }
    global ascent_takeoff_margin is ascent_display_hero:addlabel().
    ascent_display_label_style(ascent_takeoff_margin,12,"center",true).
    ascent_takeoff_margin:hide().
    local ascent_chart_row is ascent_display_overview:addhlayout().
    global ascent_display_chart is ascent_chart_row:addvlayout().
    set ascent_display_chart:style:width to 420. set ascent_display_chart:style:height to 230.
    set ascent_display_chart:style:bg to "Libraries/gui_images/ascent_climb_compact.png".
    global ascent_display_chart_kind is "air".
    set ascent_display_chart:style:padding:h to 0. set ascent_display_chart:style:padding:v to 0.
    global ascent_display_vehicle is ascent_display_chart:addlabel().
    set ascent_display_vehicle:image to "Libraries/gui_images/ascent_vehicle.png".
    global ascent_display_goal is ascent_display_chart:addlabel().
    set ascent_display_goal:image to "Libraries/gui_images/ascent_target.png".
    for chart_marker in list(ascent_display_vehicle,ascent_display_goal) {
        set chart_marker:style:width to 12. set chart_marker:style:height to 12.
        set chart_marker:style:hstretch to false. set chart_marker:style:vstretch to false.
        set chart_marker:style:padding:h to 0. set chart_marker:style:padding:v to 0.
        set chart_marker:style:margin:h to 0. set chart_marker:style:margin:v to 0.
    }
    global ascent_display_overview_data is ascent_chart_row:addlabel("").
    set ascent_display_overview_data:style:width to 210.
    ascent_display_label_style(ascent_display_overview_data,12,"left",true).
    global ascent_display_summary is ascent_display_overview:addlabel().
    ascent_display_label_style(ascent_display_summary,12,"left",true).
    set ascent_display_summary:style:height to 24.
    set ascent_display_summary:style:margin:v to 0. set ascent_display_summary:style:padding:v to 0.
    global ascent_display_readouts is ascent_display_pages:addvlayout().
    set ascent_display_readouts:style:vstretch to false.
    set ascent_display_readouts:style:padding:v to 0. set ascent_display_readouts:style:margin:v to 0.
    global ascent_display_columns is ascent_display_row(ascent_display_readouts,"FLIGHT",true).
    ascent_display_label_style(ascent_display_columns["now"],12,"right",true).
    ascent_display_label_style(ascent_display_columns["goal"],12,"right",true).
    global ascent_display_rows is lex().
    for field_name in list("Altitude / ASL","Speed","Vertical speed","Pitch","Heading","Est. stop distance","Apoapsis","Periapsis","Inclination") {
        set ascent_display_rows[field_name] to ascent_display_row(ascent_display_readouts,field_name,true).
    }
    ascent_display_select_view().
    ascent_recovery_create(ascent_display_flight).
    global ascent_display_next is ascent_display_flight:addlabel().
    global ascent_display_footer is ascent_display_flight:addlabel().
    ascent_display_label_style(ascent_display_next,13).
    ascent_display_label_style(ascent_display_footer,11,"left",true).
    set ascent_display_footer:style:width to 640.
    set ascent_display_footer:style:vstretch to false.
    set ascent_display_footer:style:padding:v to 0. set ascent_display_footer:style:margin:v to 0.
    if not (defined confirm_in) { global confirm_in is false. }
    assent_gui:show().
    until confirm_in or step = "end" { wait 0.001. }
    ascent_display_setup:hide(). ascent_display_flight:show().
    set assent_rendezvous_menu:enabled to false.
    return lex("Apoapsis",assent_apoapsis_input:text:tonumber(-1),
        "Periapsis",assent_periapsis_input:text:tonumber(-1),
        "Inclination",assent_inclination_input:text:tonumber(-999),"RendezvousTarget",assent_rendezvous_menu:value).
}

function ascent_display_place {
    parameter marker_widget, chart_point, previous_widget is "none", previous_y is 0, x_scale is 1.
    set marker_widget:visible to chart_point["visible"].
    local marker_top is chart_point["y"]-6.
    local margin_delta is marker_top.
    if previous_widget <> "none" {
        set margin_delta to marker_top-(previous_y-6)-12.
        // Unity collapses adjacent vertical margins with MAX. Pair negative
        // margins on both widgets so the target remains at its chart Y.
        set previous_widget:style:margin:bottom to min(0,margin_delta).
    }
    set marker_widget:style:margin:left to chart_point["x"]*x_scale-6.
    set marker_widget:style:margin:top to margin_delta.
    set marker_widget:style:margin:bottom to 0.
}

function ascent_display_value {
    parameter field_name, current_value, target_value is "--".
    // All flight readout rows live in the Readouts panel. Skip hidden-panel
    // property writes; the next normal sample repaints them after a view switch.
    if not ascent_display_readouts:visible { return. }
    if ascent_display_rows[field_name]["now"]:text <> current_value {
        set ascent_display_rows[field_name]["now"]:text to current_value.
    }
    if ascent_display_rows[field_name]["goal"]:text <> target_value {
        set ascent_display_rows[field_name]["goal"]:text to target_value.
    }
}

function ascent_display_update_hero {
    parameter sample.
    local is_circ is sample["page"] = "CIRC".
    local is_takeoff is sample["page"] = "TAKEOFF".
    set ascent_display_speed_ticks:visible to is_takeoff.
    ascent_takeoff_strip:hide(). ascent_takeoff_margin:hide().
    set ascent_display_speed_legend:visible to is_takeoff.
    set ascent_display_bar_fill:style:margin:bottom to 0.
    if is_takeoff { ascent_display_update_takeoff(sample). return. }
    set ascent_display_bar:visible to not is_circ.
    set ascent_display_hero_detail:style:textcolor to pos_gui_colour("command").
    if not is_circ {
        local active_cutoff is sample["cutoff_ap"].
        local cutoff_title is "APOAPSIS / ASCENT CUTOFF".
        local cutoff_note is "Orbit target "+round(sample["target_ap"]/1000,1)+" km + ascent margin "+
            round((sample["cutoff_ap"]-sample["target_ap"])/1000,1)+" km".
        if sample["phase"] = "closed_cycle_climb" {
            set active_cutoff to AVES["Ascent"]["rapier_cutoff_apoapsis"].
            set cutoff_title to "APOAPSIS / RAPIER CUTOFF".
            set cutoff_note to "RAPIER cutoff, then NERV apoapsis build toward "+round(sample["cutoff_ap"]/1000,1)+" km".
        }
        set ascent_display_hero_title:text to cutoff_title.
        set ascent_display_hero_value:text to round(sample["apoapsis"]/1000,1)+" / "+round(active_cutoff/1000,1)+" km".
        set ascent_display_hero_detail:text to round(max(0,active_cutoff-sample["apoapsis"])/1000,1)+" km TO CUTOFF".
        set ascent_display_hero_note:text to cutoff_note.
        local progress_fraction is ascent_display_fraction(sample["apoapsis"],active_cutoff).
        set ascent_display_bar_fill:visible to progress_fraction > 0.
        set ascent_display_bar_fill:style:width to max(1,round(600*progress_fraction)).
        if sample["recovery"] {
            set ascent_display_hero_title:text to "RECOVERY GUIDANCE".
            set ascent_display_hero_value:text to "RECOVERY ACTIVE".
            set ascent_display_hero_detail:text to sample["phase"].
            set ascent_display_hero_note:text to "Follow the recovery status; nominal cutoff target is suspended.".
            ascent_display_bar:hide().
        }
    } else {
        set ascent_display_hero_title:text to "TIME TO BURN WINDOW (EST.)".
        set ascent_display_hero_value:text to "--:--".
        set ascent_display_hero_detail:style:textcolor to pos_gui_colour("live").
        set ascent_display_hero_detail:text to "Remaining dV -- | alignment --".
        set ascent_display_hero_note:text to "Waiting for live insertion estimate".
        if sample["insertion_valid"] {
            set ascent_display_hero_value:text to ascent_display_clock(sample["burn_window_seconds"]).
            set ascent_display_hero_detail:text to "Remaining dV "+round(sample["remaining_dv"])+
                " m/s | alignment error "+round(sample["alignment"],1)+" deg".
            set ascent_display_hero_note:text to "Burn estimate "+round(sample["burn_seconds"],1)+
                " s | ETA apoapsis "+round(sample["eta_apoapsis"],1)+" s".
            if sample["burn_window_seconds"] <= 0 and not sample["insertion_altitude_ready"] {
                set ascent_display_hero_value:text to "ALTITUDE HOLD".
                set ascent_display_hero_note:text to "Time window reached; waiting for safe insertion altitude".
            }
            if sample["phase"] = "insert" {
                set ascent_display_hero_title:text to "INSERTION BURN".
                set ascent_display_hero_value:text to "ALIGN / HOLD".
                if sample["throttle"] > 0 { set ascent_display_hero_value:text to "BURN COMMANDED". }
            }
        }
        if sample["finished"] {
            set ascent_display_hero_title:text to "INSERTION RESULT".
            set ascent_display_hero_value:text to "FINISHED".
            set ascent_display_hero_detail:text to sample["outcome"].
            set ascent_display_hero_note:text to "Compare the final orbit with the requested target below".
        }
    }
    if not sample["orbit_valid"] {
        set ascent_display_hero_value:text to "OPEN TRAJECTORY".
        set ascent_display_hero_detail:text to "Apsis / timing data unavailable".
        ascent_display_bar:hide().
    }
}

// Available pavement measured from the roll start. The stop tick uses the
// same surface-speed reference as the readout and disappears beyond the strip.
function ascent_display_takeoff_strip {
    parameter sample.
    if not sample:haskey("roll_start_remaining_m") { return. }
    local run_span is sample["roll_start_remaining_m"].
    local run_remaining is sample["v1_prediction"]["remaining_m"].
    if run_span <= 0 or run_remaining < 0 or run_remaining > run_span { return. }
    ascent_takeoff_strip:show(). ascent_takeoff_margin:show().
    local vehicle_x is 28+544*(run_span-run_remaining)/run_span.
    local vehicle_point is lex("x",vehicle_x,"y",16,"visible",true).
    ascent_display_place(ascent_takeoff_vehicle,vehicle_point).
    ascent_takeoff_stop:hide().
    set ascent_takeoff_margin:style:textcolor to pos_gui_colour("caption").
    local run_text is round(run_remaining)+" m LEFT".
    set ascent_takeoff_margin:text to run_text+" / STOP REF --".
    if sample["stop_reference_valid"] {
        local stop_margin is run_remaining-sample["stop_reference_m"].
        local margin_sign is "".
        if stop_margin > 0 { set margin_sign to "+". }
        set ascent_takeoff_margin:text to run_text+" / "+margin_sign+round(stop_margin)+" m STOP REF MARGIN".
        set ascent_takeoff_margin:style:textcolor to pos_gui_colour("command").
        local stop_point is lex("x",572-544*stop_margin/run_span,"y",16,"visible",stop_margin >= 0).
        ascent_display_place(ascent_takeoff_stop,stop_point,ascent_takeoff_vehicle,16).
    }
}

function ascent_display_update_takeoff {
    parameter sample.
    ascent_display_takeoff_strip(sample).
    // The supplied stopping measurements are surface speeds. Keep the bar
    // in that frame; convert the airspeed-based VR to its current equivalent.
    local vr_surface_speed is max(0,sample["vr_speed"]+sample["surface_speed"]-sample["airspeed"]).
    local bar_max_speed is 1.5*max(1,max(sample["vr_speed"],sample["v1_estimate"])).
    local displayed_v1 is sample["v1_estimate"].
    local v1_caption is "V1 EST ".
    if sample["v1_called"] {
        set displayed_v1 to sample["v1_actual_speed"].
        set v1_caption to "V1 CALLED ".
    }
    local uncapped_v1 is displayed_v1.
    set displayed_v1 to max(0,min(displayed_v1,vr_surface_speed)).
    set sample["v1_marker_speed"] to displayed_v1.
    set ascent_display_bar:visible to true.
    local speed_fraction is ascent_display_fraction(sample["surface_speed"],bar_max_speed).
    set ascent_display_bar_fill:visible to speed_fraction > 0.
    set ascent_display_bar_fill:style:width to max(1,round(600*speed_fraction)).
    // Both margins are needed because Unity collapses adjacent margins.
    set ascent_display_speed_ticks:style:margin:top to 0.
    if speed_fraction > 0 {
        set ascent_display_bar_fill:style:margin:bottom to -8.
        set ascent_display_speed_ticks:style:margin:top to -8.
    }
    set ascent_display_hero_title:text to "TAKEOFF SURFACE SPEED".
    set ascent_display_hero_value:text to round(sample["surface_speed"],1)+" m/s".
    set ascent_display_hero_detail:text to "V1 accelerate-stop estimate | runway left "+round(sample["v1_prediction"]["remaining_m"])+" m".
    set ascent_display_hero_detail:style:textcolor to pos_gui_colour("caption").
    if sample["v1_called"] { set ascent_display_hero_detail:text to "V1 CALLED - RTLS preferred". }
    if sample["phase"] = "rotate" { set ascent_display_hero_title:text to "ROTATION IN PROGRESS / SURFACE SPEED". }
    set ascent_display_v1_label:text to v1_caption+round(displayed_v1,1)+" m/s surface".
    if sample["v1_called"] {
        set ascent_display_v1_label:text to v1_caption+round(uncapped_v1,1)+" m/s surface".
    }
    set ascent_display_vr_label:text to "VR "+round(sample["vr_speed"],1)+" m/s air".
    set ascent_display_hero_note:text to "Surface-speed scale 0-"+round(bar_max_speed,1)+" m/s | VR tick is airspeed-equivalent".
    local v1_point is ascent_display_speed_marker(displayed_v1,bar_max_speed).
    local vr_point is ascent_display_speed_marker(vr_surface_speed,bar_max_speed).
    if not sample["v1_called"] {
        if sample["v1_prediction"]["limited"] {
            set ascent_display_v1_label:text to "V1 >= "+round(displayed_v1,1)+" m/s surface".
            set ascent_display_hero_note:text to "Runway permits stop at tick; VR / measured speed limit".
        }
        if sample["v1_prediction"]["reason"] = "mass_extrapolated" or
           sample["v1_prediction"]["reason"] = "mass_and_atmosphere_extrapolated" {
            set ascent_display_hero_detail:text to ascent_display_hero_detail:text+" | mass extrapolated".
        }
        if sample["v1_prediction"]["reason"] = "atmosphere_extrapolated" or
           sample["v1_prediction"]["reason"] = "mass_and_atmosphere_extrapolated" {
            set ascent_display_hero_detail:text to ascent_display_hero_detail:text+" | atmosphere extrapolated".
        }
        if not sample["v1_prediction"]["valid"] {
            set v1_point["visible"] to false.
            set ascent_display_v1_label:text to "V1 EST unavailable".
            set ascent_display_hero_detail:text to "V1: "+sample["v1_prediction"]["reason"].
        }
    }
    // Coincident thresholds share a single tick rather than hiding each other.
    if abs(v1_point["x"]-vr_point["x"]) < 3 and v1_point["visible"] and vr_point["visible"] {
        set v1_point["visible"] to false.
        set ascent_display_hero_note:text to "Shared V1 / VR tick | surface-speed scale 0-"+round(bar_max_speed,1)+" m/s".
    }
    ascent_display_place(ascent_display_v1_tick,v1_point).
    if v1_point["visible"] {
        ascent_display_place(ascent_display_vr_tick,vr_point,ascent_display_v1_tick,v1_point["y"]).
    } else { ascent_display_place(ascent_display_vr_tick,vr_point). }
    if not v1_point["visible"] and displayed_v1 > bar_max_speed {
        set ascent_display_hero_note:text to "V1 marker outside scale - use the recorded numeric callout".
    }
    if uncapped_v1 > vr_surface_speed {
        set ascent_display_hero_note:text to "V1 estimate capped at VR".
        if sample["v1_called"] {
            set ascent_display_hero_note:text to "V1 tick capped at VR; measured callout speed is retained".
        }
    }
}

function ascent_display_close {
    parameter close_reason.
    if defined assent_gui { assent_gui:hide(). }
    flight_log_event("ascent_display_closed","reason="+close_reason).
}

function update_assent_gui {
    parameter inputs is "auto".
    if defined ascent_display_state and ascent_display_state:haskey("recovery_display_closed") and
       ascent_display_state["recovery_display_closed"] {
        if defined assent_gui { assent_gui:hide(). }
        return.
    }
    if inputs = "auto" {
        if time:seconds < ascent_display_state["next_update"] and step <> "end" { return. }
        set ascent_display_state["next_update"] to time:seconds+0.5.
        set inputs to ascent_display_collect().
    }
    global ascent_display_data is inputs.
    local page_indicator is inputs["page"].
    if page_indicator = "ASCENT 1 / 2" { set page_indicator to "ASCENT 1". }
    if page_indicator = "ASCENT 2 / 2" { set page_indicator to "ASCENT 2". }
    if page_indicator <> ascent_marked_page {
        pos_gui_select_page(ascent_page_strip,page_indicator).
        set ascent_marked_page to page_indicator.
    }
    set inputs["v1_marker_speed"] to -1.
    set ascent_display_heading:text to "<b>"+inputs["page"]+"</b>".
    set ascent_display_elapsed:text to "T+ "+ascent_display_clock(inputs["elapsed"]).
    pos_gui_update_annunciators(ascent_display_annunciators).
    set ascent_display_status:text to inputs["health"].
    set ascent_display_status:style:textcolor to pos_gui_colour("live").
    if inputs["health"] = "TRACKING - steering within 5 deg / progress observed" or
       inputs["health"] = "COAST / ALIGN - waiting for insertion window" {
        set ascent_display_status:style:textcolor to pos_gui_colour("caption").
    }
    local phase_names is lex("launch","TAKEOFF","rotate","ROTATE","ascent_alignment","ALIGN ASCENT HEADING",
        "speed_build","SPEED BUILD","high_altitude_climb","HIGH-ALTITUDE CLIMB","nerv_assist","NERV ASSIST",
        "closed_cycle_climb","CLOSED-CYCLE CLIMB","apoapsis_build","NERV APOAPSIS BUILD",
        "coast_align","COAST / ALIGN","insert","INSERTION BURN","complete","INSERTION COMPLETE").
    local phase_text is inputs["phase"].
    if phase_names:haskey(inputs["phase"]) { set phase_text to phase_names[inputs["phase"]]. }
    set ascent_display_phase:text to "<b>"+phase_text+"</b>".
    local rapier_text is "OFF".
    local nerv_text is "OFF".
    if inputs["rapiers"] { set rapier_text to inputs["rapier_mode"]. }
    if inputs["nervs"] { set nerv_text to "ON". }
    set ascent_display_engines:text to "RAPIER: "+rapier_text+" / NERV: "+nerv_text.
    set ascent_display_target:text to "Target: "+round(inputs["target_ap"]/1000,1)+" x "+
        round(inputs["target_pe"]/1000,1)+" km / "+round(inputs["target_inc"],1)+" deg".
    local menu_mode is "OFF".
    if inputs["dap_mode"] = "auto" or inputs["dap_mode"] = "AUTO" { set menu_mode to "AUTO". }
    if inputs["dap_mode"] = "css" or inputs["dap_mode"] = "CSS" { set menu_mode to "CSS". }
    if menu_mode = "AUTO" { set assent_dap_mode_menu:index to 0. }
    if menu_mode = "CSS" { set assent_dap_mode_menu:index to 1. }
    if menu_mode = "OFF" { set assent_dap_mode_menu:index to 2. }
    set ascent_display_view_row:visible to not inputs:haskey("abort_display").
    set ascent_display_pages:visible to not inputs:haskey("abort_display").
    if inputs:haskey("abort_display") {
        ascent_display_overview:hide(). ascent_display_readouts:hide().
        // Recovery has its own longer footer; retain its natural wrapping.
        set ascent_display_footer:style:height to 0.
        set ascent_display_footer:style:wordwrap to true.
        ascent_recovery_render(inputs). return.
    }
    ascent_display_select_view().
    set ascent_recovery_panel:visible to false.
    set ascent_display_columns["box"]:visible to true.
    local air_page is inputs["page"] = "ASCENT 1 / 2".
    local orbit_page is inputs["page"] = "ASCENT 2 / 2".
    local plot_page is air_page or orbit_page.
    local circ_page is inputs["page"] = "CIRC".
    local takeoff_page is inputs["page"] = "TAKEOFF".
    // The takeoff overview includes the runway strip below the speed bar.
    // Reserve enough room for it and the data lines before the footer.
    set ascent_display_pages:style:height to 264.
    if takeoff_page { set ascent_display_pages:style:height to 330. }
    set ascent_display_chart:visible to plot_page.
    set ascent_display_overview_data:visible to true.
    set ascent_display_overview_data:style:width to 640.
    if plot_page { set ascent_display_overview_data:style:width to 210. }
    set ascent_display_hero:visible to not plot_page.
    set ascent_display_summary:visible to plot_page.
    local chart_kind is "air". if orbit_page { set chart_kind to "orbit". }
    if chart_kind <> ascent_display_chart_kind {
        if chart_kind = "orbit" { set ascent_display_chart:style:bg to "Libraries/gui_images/ascent_orbit_compact.png". }
        else { set ascent_display_chart:style:bg to "Libraries/gui_images/ascent_climb_compact.png". }
        set ascent_display_chart_kind to chart_kind.
    }
    for orbit_field in list("Apoapsis","Periapsis","Inclination") {
        set ascent_display_rows[orbit_field]["box"]:visible to circ_page.
    }
    for flight_field in list("Altitude / ASL","Speed","Vertical speed","Pitch","Heading") {
        set ascent_display_rows[flight_field]["box"]:visible to not circ_page.
    }
    set ascent_display_rows["Est. stop distance"]["box"]:visible to takeoff_page.
    ascent_display_value("Est. stop distance","-- (outside calibration)").
    if inputs["stop_reference_valid"] {
        ascent_display_value("Est. stop distance",round(inputs["stop_reference_m"])+" m","Surface-speed reference").
    }
    set ascent_display_columns["now"]:text to "NOW".
    set ascent_display_columns["caption"]:text to "FLIGHT".
    set ascent_display_columns["goal"]:text to "COMMAND".
    if air_page { set ascent_display_columns["goal"]:text to "PLAN / COMMAND". }
    if circ_page {
        set ascent_display_columns["caption"]:text to "ORBIT".
        set ascent_display_columns["goal"]:text to "TARGET".
    }
    local vehicle_point is ascent_display_point(inputs["altitude"],inputs["airspeed"]).
    if orbit_page {
        set vehicle_point to ascent_display_orbit_point(inputs["altitude"],0).
        if inputs:haskey("orbit_speed") { set vehicle_point to ascent_display_orbit_point(inputs["altitude"],inputs["orbit_speed"]). }
    }
    local goal_point is ascent_display_point(inputs["climb_alt"],inputs["climb_speed"]).
    ascent_display_place(ascent_display_vehicle,vehicle_point,"none",0,420/640).
    // The climb aimpoint does not apply during takeoff or NERV assist.
    set goal_point["visible"] to goal_point["visible"] and air_page and inputs["phase"] = "high_altitude_climb".
    ascent_display_place(ascent_display_goal,goal_point,ascent_display_vehicle,vehicle_point["y"],420/640).
    if ascent_display_overview:visible {
        local overview_apoapsis is "OPEN".
        if inputs["orbit_valid"] { set overview_apoapsis to round(inputs["apoapsis"]/1000,1)+" km". }
        local overview_separator is "  |  ".
        if plot_page { set overview_separator to char(10). }
        local overview_speed is "SPD  "+round(inputs["airspeed"])+" m/s".
        if orbit_page {
            set overview_speed to "ORB  --".
            if inputs:haskey("orbit_speed") { set overview_speed to "ORB  "+round(inputs["orbit_speed"])+" m/s". }
        }
        set ascent_display_overview_data:text to "ALT  "+round(inputs["altitude"]/1000,1)+" km"+overview_separator+
            overview_speed+overview_separator+
            "V/S  "+round(inputs["vertical_speed"],1)+" m/s"+char(10)+
            "PITCH  "+round(inputs["pitch"],1)+" deg"+overview_separator+
            "HDG  "+round(inputs["heading"],1)+" deg"+overview_separator+
            "AP  "+overview_apoapsis.
    }
    ascent_display_value("Altitude / ASL",round(inputs["altitude"]/1000,1)+" km").
    set ascent_display_rows["Speed"]["caption"]:text to "Surface speed".
    ascent_display_value("Speed",round(inputs["surface_speed"])+" m/s").
    if air_page or takeoff_page {
        set ascent_display_rows["Speed"]["caption"]:text to "Airspeed".
        ascent_display_value("Speed",round(inputs["airspeed"])+" m/s").
    }
    ascent_display_value("Vertical speed",round(inputs["vertical_speed"],1)+" m/s").
    ascent_display_value("Pitch",round(inputs["pitch"],1)+" deg").
    ascent_display_value("Heading",round(inputs["heading"],1)+" deg").
    if inputs["command_kind"] = "angles" {
        ascent_display_value("Pitch",round(inputs["pitch"],1)+" deg",round(inputs["pitch_command"],1)+" deg").
        ascent_display_value("Heading",round(inputs["heading"],1)+" deg",round(inputs["heading_command"],1)+" deg").
    }
    ascent_display_value("Apoapsis",round(inputs["apoapsis"]/1000,1)+" km",round(inputs["target_ap"]/1000,1)+" km").
    ascent_display_value("Periapsis",round(inputs["periapsis"]/1000,1)+" km",round(inputs["target_pe"]/1000,1)+" km").
    ascent_display_value("Inclination",round(inputs["inclination"],1)+" deg",round(inputs["target_inc"],1)+" deg").
    local next_text is "Next: follow active recovery guidance".
    local summary_text is "Apoapsis cutoff: "+round(inputs["cutoff_ap"]/1000,1)+" km | remaining "+
        round(max(0,inputs["cutoff_ap"]-inputs["apoapsis"])/1000,1)+" km".
    if air_page or takeoff_page {
        set summary_text to "Amber triangle: vehicle / green square: climb aimpoint".
        if not vehicle_point["visible"] { set summary_text to "Vehicle outside chart - use numeric readouts". }
        if inputs["phase"] = "launch" { set next_text to "Next: rotate at "+AVES["Speed"]["Rotate"]+" m/s airspeed". }
        if inputs["phase"] = "rotate" { set next_text to "Next: clear runway, then align / build speed". }
        if inputs["phase"] = "ascent_alignment" { set next_text to "Next: align ascent heading, then build speed". }
        if inputs["phase"] = "speed_build" { set next_text to "Next: climb at "+AVES["Ascent"]["speed_build_target"]+" m/s OR "+round(inputs["climb_alt"]/1000,1)+" km". }
        if inputs["phase"] = "high_altitude_climb" {
            set next_text to "Next: NERV on at "+round(inputs["climb_alt"]/1000,1)+" km ("+
                round(max(0,inputs["climb_alt"]-inputs["altitude"])/1000,1)+" km remaining)".
            ascent_display_value("Altitude / ASL",round(inputs["altitude"]/1000,1)+" km","PLAN: "+round(inputs["climb_alt"]/1000,1)+" km").
            ascent_display_value("Speed",round(inputs["airspeed"])+" m/s air","PLAN: "+round(inputs["climb_speed"])+" m/s").
        }
        if inputs["phase"] = "nerv_assist" { set next_text to "Next: closed cycle above "+round(AVES["Ascent"]["closed_cycle_min_altitude"]/1000,1)+" km when speed gain falls". }
        if inputs["phase"] = "rendezvous_window" { set next_text to "Next: wait for rendezvous launch window". }
    } else {
        if orbit_page and not vehicle_point["visible"] { set summary_text to "Vehicle outside chart - use numeric readouts". }
        if inputs["phase"] = "closed_cycle_climb" {
            set next_text to "Next: RAPIER cutoff above "+round(AVES["Ascent"]["rapier_cutoff_apoapsis"]/1000,1)+" km apoapsis".
        }
        if inputs["phase"] = "apoapsis_build" { set next_text to "Next: cutoff above "+round(inputs["cutoff_ap"]/1000,1)+" km apoapsis, then insertion". }
    }
    if circ_page {
        set summary_text to "ETA apoapsis: "+round(inputs["eta_apoapsis"],1)+" s | burn estimate: --".
        if inputs["burn_seconds"] >= 0 {
            set summary_text to "ETA apoapsis: "+round(inputs["eta_apoapsis"],1)+" s | burn estimate: "+round(inputs["burn_seconds"],1)+" s".
        }
        set next_text to "Next: align and coast to the insertion window".
        if inputs["phase"] = "insert" { set next_text to "Next: raise periapsis; monitor actual versus requested orbit". }
    }
    if not inputs["orbit_valid"] {
        set summary_text to "Open trajectory - apoapsis, periapsis and ETA unavailable".
        ascent_display_value("Apoapsis","OPEN","GOAL: "+round(inputs["target_ap"]/1000,1)+" km").
        ascent_display_value("Periapsis","OPEN","GOAL: "+round(inputs["target_pe"]/1000,1)+" km").
    }
    if inputs["recovery"] { set next_text to "Recovery: "+inputs["phase"]+" | "+Lastest_status. }
    if inputs["finished"] { set next_text to "Outcome: "+inputs["outcome"]+" | inspect final orbit errors above". }
    ascent_display_update_hero(inputs).
    set ascent_display_summary:text to summary_text.
    set ascent_display_next:text to next_text.
    // Reserve two explicit lines rather than relying on Unity's auto-height.
    set ascent_display_footer:style:height to 34.
    set ascent_display_footer:style:wordwrap to false.
    local error_text is "--".
    if inputs["command_valid"] { set error_text to round(inputs["attitude_error"],1)+" deg ("+inputs["command_kind"]+")". }
    set ascent_display_footer:text to "THR "+round(inputs["throttle"]*100)+"% | RAPIER "+inputs["rapier_mode"]+
        " "+ascent_display_onoff(inputs["rapiers"])+" | NERV "+ascent_display_onoff(inputs["nervs"])+
        " | downrange "+round(inputs["downrange"]/1000,1)+" km"+char(10)+"steering error "+error_text+
        " | sample UT "+round(inputs["ut"],1).
}
