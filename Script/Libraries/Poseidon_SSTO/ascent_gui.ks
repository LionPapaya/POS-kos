RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_page.ks").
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

// Pixels of the page's chart field, shared with page_ascent_*.png. Off-chart
// markers are hidden, never pinned to an edge where they could look like a
// valid trajectory.
function ascent_display_point {
    parameter chart_altitude, chart_speed.
    return lex("visible",chart_altitude >= 0 and chart_altitude <= 30000 and
        chart_speed >= 0 and chart_speed <= 1800,
        "x",48+382*max(0,min(1800,chart_speed))/1800,
        "y",262-236*max(0,min(30000,chart_altitude))/30000).
}

// Closed-cycle ascent uses orbital speed and a higher altitude range.
function ascent_display_orbit_point {
    parameter chart_altitude, orbital_speed.
    return lex("visible",chart_altitude >= 20000 and chart_altitude <= 80000 and
        orbital_speed >= 1400 and orbital_speed <= 2400,
        "x",48+382*max(0,min(1000,orbital_speed-1400))/1000,
        "y",262-236*max(0,min(60000,chart_altitude-20000))/60000).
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

// Place on the takeoff speed scale: 0-160 m/s between x 36 and 410.
function ascent_display_speed_marker {
    parameter marker_speed, marker_y.
    return lex("visible",marker_speed >= 0 and marker_speed <= 160,
        "x",36+374*max(0,min(160,marker_speed))/160,"y",marker_y).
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
    parameter parent_box, row_name.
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
    return lex("box",row_group,"caption",caption,"now",now_label,"goal",goal_label).
}

function ascent_display_label_style {
    parameter label_widget, text_size is 14, text_align is "left", muted_text is false.
    pos_gui_label_style(label_widget,text_size,text_align,muted_text).
}

// ---- Window ----------------------------------------------------------------
// Normal ascent: one fixed 738x460 page (gui_page.ks) with the layout of the
// return display. The chart field is 446x312 at (12,36). Scales, runway, climb
// path and target marks are in the artwork, so a redraw moves a few symbols and
// writes numbers. Aborts use the panel of ascent_recovery_gui.ks instead.
global ascent_field_x is 12.
global ascent_field_y is 36.
// Row captions of each page. Units and commands are written with the values.
global ascent_row_captions is lex(
    "TAKEOFF",list("ALT","SPD","VS","PITCH","HDG","V1","STOP"),
    "ASCENT 1 / 2",list("ALT","SPD","VS","PITCH","HDG","AP","DIST"),
    "ASCENT 2 / 2",list("ALT","ORB","VS","PITCH","HDG","AP","PE"),
    "CIRC",list("ALT","ORB","VS","AP","PE","INC","T AP")).
global ascent_phase_names is lex("launch","TAKEOFF","rotate","ROTATE","ascent_alignment","ALIGN ASCENT HEADING",
    "speed_build","SPEED BUILD","high_altitude_climb","HIGH-ALTITUDE CLIMB","nerv_assist","NERV ASSIST",
    "closed_cycle_climb","CLOSED-CYCLE CLIMB","apoapsis_build","NERV APOAPSIS BUILD",
    "coast_align","COAST / ALIGN","insert","INSERTION BURN","complete","INSERTION COMPLETE",
    "rendezvous_window","RENDEZVOUS WINDOW").
global ascent_page_fields is lex("TAKEOFF","ascent_takeoff","ASCENT 1 / 2","ascent_air",
    "ASCENT 2 / 2","ascent_orbit","CIRC","ascent_circ").

function ascent_field_text {
    parameter field_x, field_y, field_width, field_height, text_size is 12, text_align is "center", colour_role is "caption".
    return pos_page_text(ascent_page,ascent_field_x+field_x,ascent_field_y+field_y,field_width,field_height,
        text_size,text_align,colour_role).
}

function ascent_field_symbol {
    parameter image_name, image_width, image_height.
    return pos_page_sprite(ascent_page,"Libraries/gui_images/"+image_name+".png",image_width,image_height).
}

function create_assent_gui {
    RUNONCEPATH("0:/Libraries/Poseidon_SSTO/ascent_recovery_gui.ks").
    if defined assent_gui { assent_gui:dispose(). } // the window of an earlier ascent may still be open
    global assent_gui is gui(750).
    pos_page_window(assent_gui,750).
    // Start near the top so the whole page stays on a 1080p display.
    set assent_gui:y to 40.
    local title_row is assent_gui:addhlayout().
    local title_label is title_row:addlabel("<b>POSEIDON ASCENT</b>").
    ascent_display_label_style(title_label,16).
    set title_label:style:width to 640.
    global assent_minb is title_row:addbutton("-").
    set assent_minb:toggle to true.
    global assent_quitb is title_row:addbutton("X").
    for corner_button in list(assent_minb,assent_quitb) {
        set corner_button:style:margin:h to 7. set corner_button:style:margin:v to 7.
        set corner_button:style:width to 20. set corner_button:style:height to 20.
    }
    global ascent_display_body is assent_gui:addvlayout().
    pos_page_flat(ascent_display_body,738,0).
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
    local mode_caption is mode_row:addlabel("<b>DAP</b>").
    set mode_caption:style:width to 40.
    set mode_caption:style:wordwrap to false.
    ascent_display_label_style(mode_caption,12).
    global assent_dap_mode_menu is mode_row:addpopupmenu().
    set assent_dap_mode_menu:style:width to 65. set assent_dap_mode_menu:style:height to 25.
    for mode_name in list("AUTO","CSS","OFF") { assent_dap_mode_menu:addoption(mode_name). }
    set assent_dap_mode_menu:index to 0.
    set assent_dap_mode_menu:onchange to {
        parameter selected_mode.
        set dap["dap_mode"] to selected_mode.
    }.

    global ascent_display_setup is ascent_display_body:addvlayout().
    local target_row is ascent_display_setup:addhlayout().
    function ascent_setup_field {
        parameter caption_text, caption_width, default_text.
        local caption_label is target_row:addlabel(caption_text).
        ascent_display_label_style(caption_label,12,"left",true).
        set caption_label:style:width to caption_width. set caption_label:style:wordwrap to false.
        local input_field is target_row:addtextfield(default_text).
        set input_field:style:width to 100.
        return input_field.
    }
    global assent_apoapsis_input is ascent_setup_field("Apoapsis (m)",100,"80000").
    global assent_periapsis_input is ascent_setup_field("Periapsis (m)",105,"80000").
    global assent_inclination_input is ascent_setup_field("Inclination (deg)",135,"0").
    local rendezvous_row is pos_gui_row(ascent_display_setup,"Rendezvous",100).
    global assent_rendezvous_menu is pos_gui_popup(rendezvous_row["row"],list("None"),325).
    list targets in all_vessels.
    for rendezvous_candidate in all_vessels {
        if rendezvous_candidate <> ship and rendezvous_candidate:body = ship:body {
            assent_rendezvous_menu:addoption(rendezvous_candidate:name).
        }
    }
    local start_button is ascent_display_setup:addbutton("Start ascent").
    global ascent_display_setup_message is ascent_display_setup:addlabel("Set the target orbit, then start.").
    ascent_display_label_style(ascent_display_setup_message,12,"left",true).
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

    // The flight page and the abort panel exist from the start, one of them shown.
    global ascent_display_flight is ascent_display_body:addvlayout().
    pos_page_flat(ascent_display_flight,738,0).
    ascent_display_flight:hide().
    global ascent_page_strip is pos_page_strip(ascent_display_flight,list("TAKEOFF","ASCENT 1","ASCENT 2","CIRC"),140).
    global ascent_page is pos_page_new(ascent_display_flight,738,460,"return").
    ascent_page_create().
    ascent_recovery_create(ascent_display_body).

    if not (defined confirm_in) { global confirm_in is false. }
    assent_gui:show().
    until confirm_in or step = "end" { wait 0.001. }
    ascent_display_setup:hide(). ascent_display_flight:show().
    set assent_rendezvous_menu:enabled to false.
    return lex("Apoapsis",assent_apoapsis_input:text:tonumber(-1),
        "Periapsis",assent_periapsis_input:text:tonumber(-1),
        "Inclination",assent_inclination_input:text:tonumber(-999),"RendezvousTarget",assent_rendezvous_menu:value).
}

function ascent_page_create {
    // Header first: these flow offsets must stay below their height.
    global ascent_display_target is pos_page_text(ascent_page,16,10,250,20).
    global ascent_display_heading is pos_page_text(ascent_page,270,10,198,20,14,"center","caption").
    global ascent_display_elapsed is pos_page_text(ascent_page,522,10,200,20,14,"right").
    global ascent_display_chart is pos_page_text(ascent_page,ascent_field_x,ascent_field_y,446,312).
    local actual_heading is pos_page_text(ascent_page,516,36,104,18,12,"right","caption").
    local command_heading is pos_page_text(ascent_page,622,36,104,18,12,"right","caption").
    set actual_heading:text to "ACT". set command_heading:text to "CMD".

    global ascent_display_rows is list().
    for line_index in range(0,7) {
        local line_y is 56+20*line_index.
        ascent_display_rows:add(lex(
            "caption",pos_page_text(ascent_page,472,line_y,50,20,14,"left","caption"),
            "now",pos_page_text(ascent_page,516,line_y,104,20,14,"right"),
            "goal",pos_page_text(ascent_page,622,line_y,104,20,14,"right","command"))).
    }
    local guidance_title is pos_page_text(ascent_page,472,202,254,16,12,"left","caption").
    set guidance_title:text to "ASCENT GUIDANCE".
    global ascent_display_phase is pos_page_text(ascent_page,472,218,254,20,15).
    global ascent_display_engines is pos_page_text(ascent_page,472,242,254,34,13,"left","command").
    global ascent_display_steering is pos_page_text(ascent_page,472,277,254,18,13).
    global ascent_display_annunciators is lex(
        "gpws",pos_page_text(ascent_page,472,314,254,16,12),
        "protection",pos_page_text(ascent_page,472,331,254,16,12)).
    global ascent_display_status is pos_page_text(ascent_page,56,357,666,34,13).
    global ascent_display_summary is pos_page_text(ascent_page,56,391,666,30,12,"left","caption").
    global ascent_display_next is pos_page_text(ascent_page,56,421,560,32,12).
    global ascent_display_footer is pos_page_text(ascent_page,622,429,100,18,12,"right","caption").

    // Takeoff: speed scale 0-160 m/s at x 36..410, runway strip at y 196..236.
    global ascent_display_speed is ascent_field_text(0,20,446,42,30,"center","live").
    global ascent_display_v1_label is ascent_field_text(0,71,150,16,12,"center","command").
    global ascent_display_vr_label is ascent_field_text(0,130,150,16,12,"center","live").
    global ascent_display_bar_fill is ascent_field_text(37,101,1,11).
    set ascent_display_bar_fill:style:bg to "Libraries/gui_images/ascent_fill.png".
    set ascent_display_bar_fill:visible to false.
    global ascent_takeoff_margin is ascent_field_text(0,268,446,18,14,"center","command").
    global ascent_display_field_note is ascent_field_text(0,290,446,16,12).
    global ascent_display_v1_tick is ascent_field_symbol("ascent_v1_tick",12,12).
    global ascent_display_vr_tick is ascent_field_symbol("ascent_vr_tick",12,12).
    global ascent_takeoff_stop is ascent_field_symbol("return_stop_marker",3,44).
    global ascent_takeoff_vehicle is ascent_field_symbol("ssto_plan/90",32,32).

    // Climb charts.
    global ascent_display_goal is ascent_field_symbol("ascent_target",12,12).
    global ascent_display_vehicle is ascent_field_symbol("poseidon_side_right",24,6).

    // Insertion: apsis gauges in percent of the target, and the burn clock.
    global ascent_gauge_ap is ascent_field_symbol("return_gauge_pointer",12,12).
    global ascent_gauge_pe is ascent_field_symbol("return_gauge_pointer",12,12).
    global ascent_display_hero_title is ascent_field_text(150,76,296,16).
    global ascent_display_hero_value is ascent_field_text(150,98,296,42,30,"center","live").
    global ascent_display_hero_detail is ascent_field_text(150,150,296,36,13,"center","live").
    global ascent_display_hero_note is ascent_field_text(150,190,296,36,12).
    global ascent_marked_page is "".
}

function ascent_page_row {
    parameter line_index, current_value, target_value is "--".
    local row_labels is ascent_display_rows[line_index].
    set row_labels["now"]:text to current_value.
    set row_labels["goal"]:text to target_value.
}

// Once per page change: artwork, captions, and nothing left of the last page.
function ascent_page_select {
    parameter page_name.
    set ascent_marked_page to page_name.
    set ascent_display_chart:style:bg to pos_page_art+ascent_page_fields[page_name]+".png".
    local strip_name is page_name.
    if page_name = "ASCENT 1 / 2" { set strip_name to "ASCENT 1". }
    if page_name = "ASCENT 2 / 2" { set strip_name to "ASCENT 2". }
    pos_page_strip_select(ascent_page_strip,strip_name).
    set ascent_display_heading:text to page_name.
    pos_page_hide_all(ascent_page).
    set ascent_display_bar_fill:visible to false.
    for field_label in list(ascent_display_speed,ascent_display_v1_label,ascent_display_vr_label,ascent_takeoff_margin,
        ascent_display_field_note,ascent_display_hero_title,ascent_display_hero_value,ascent_display_hero_detail,
        ascent_display_hero_note) { set field_label:text to "". }
    local captions is ascent_row_captions[page_name].
    for line_index in range(0,7) { set ascent_display_rows[line_index]["caption"]:text to captions[line_index]. }
}

// Centre a symbol on a pixel of the chart field, or hide it.
function ascent_display_place {
    parameter symbol, chart_point.
    if chart_point["visible"] { pos_page_move(symbol,ascent_field_x+chart_point["x"],ascent_field_y+chart_point["y"]). }
    else { pos_page_hide(symbol). }
}

// A label that follows its tick. 150 px wide, kept inside the field.
function ascent_display_follow {
    parameter tick_label, tick_x.
    set tick_label:style:margin:left to ascent_field_x+max(0,min(296,round(tick_x)-75)).
}

function ascent_render_takeoff {
    parameter sample.
    local prediction is sample["v1_prediction"].
    set ascent_display_speed:text to round(sample["surface_speed"],1)+" m/s".
    // The measured stopping distances are surface speeds. Keep the scale in
    // that frame and convert the airspeed-based VR to its present equivalent.
    local vr_surface_speed is max(0,sample["vr_speed"]+sample["surface_speed"]-sample["airspeed"]).
    local fill_width is floor(373*max(0,min(1,sample["surface_speed"]/160))).
    set ascent_display_bar_fill:visible to fill_width > 0.
    if fill_width > 0 { set ascent_display_bar_fill:style:width to fill_width. }

    local v1_caption is "V1 EST ".
    local v1_speed is sample["v1_estimate"].
    local v1_goal is "ESTIMATE".
    local v1_shown is prediction["valid"].
    local note_text is "".
    if sample["v1_called"] {
        set v1_caption to "V1 CALLED ".
        set v1_speed to sample["v1_actual_speed"].
        set v1_goal to "CALLED".
        set v1_shown to true.
        set note_text to "V1 CALLED / RTLS PREFERRED".
    } else {
        if prediction["limited"] { set v1_caption to "V1 >= ". }
        if prediction["reason"]:contains("extrapolated") { set note_text to "V1 "+prediction["reason"]:replace("_"," "). }
        if not v1_shown { set note_text to "V1 unavailable: "+prediction["reason"]:replace("_"," "). }
    }
    // The tick never passes VR; the number keeps the measured callout.
    local v1_marker is max(0,min(v1_speed,vr_surface_speed)).
    set sample["v1_marker_speed"] to v1_marker.
    local v1_point is ascent_display_speed_marker(v1_marker,95).
    local vr_point is ascent_display_speed_marker(vr_surface_speed,119).
    if v1_shown {
        if not sample["v1_called"] { set v1_speed to v1_marker. }
        set ascent_display_v1_label:text to v1_caption+round(v1_speed,1).
        ascent_display_follow(ascent_display_v1_label,v1_point["x"]).
        ascent_page_row(5,round(v1_speed,1)+" m/s",v1_goal).
    } else {
        set v1_point["visible"] to false.
        set ascent_display_v1_label:text to "".
        ascent_page_row(5,"--","UNAVAILABLE").
    }
    ascent_display_place(ascent_display_v1_tick,v1_point).
    ascent_display_place(ascent_display_vr_tick,vr_point).
    set ascent_display_vr_label:text to "VR "+round(sample["vr_speed"],1).
    ascent_display_follow(ascent_display_vr_label,vr_point["x"]).
    set ascent_display_field_note:text to note_text.

    if sample["stop_reference_valid"] { ascent_page_row(6,round(sample["stop_reference_m"])+" m","LOGGED STOPS"). }
    else { ascent_page_row(6,"--","OUT OF RANGE"). }
    ascent_display_takeoff_strip(sample).
}

// Available pavement measured from the roll start. The stop mark uses the same
// surface-speed reference as the readout and disappears beyond the strip.
function ascent_display_takeoff_strip {
    parameter sample.
    local run_span is -1.
    if sample:haskey("roll_start_remaining_m") { set run_span to sample["roll_start_remaining_m"]. }
    local run_remaining is sample["v1_prediction"]["remaining_m"].
    if run_span <= 0 or run_remaining < 0 or run_remaining > run_span {
        pos_page_hide(ascent_takeoff_vehicle). pos_page_hide(ascent_takeoff_stop).
        set ascent_takeoff_margin:text to "RUNWAY NOT KNOWN".
        return.
    }
    pos_page_move(ascent_takeoff_vehicle,ascent_field_x+36+374*(run_span-run_remaining)/run_span,ascent_field_y+216).
    local margin_text is round(run_remaining)+" m LEFT".
    local stop_margin is -1.
    if sample["stop_reference_valid"] {
        set stop_margin to run_remaining-sample["stop_reference_m"].
        local margin_sign is "". if stop_margin > 0 { set margin_sign to "+". }
        set margin_text to margin_text+" / "+margin_sign+round(stop_margin)+" m AFTER STOP".
    }
    set ascent_takeoff_margin:text to margin_text.
    if stop_margin >= 0 { pos_page_move(ascent_takeoff_stop,ascent_field_x+410-374*stop_margin/run_span,ascent_field_y+216). }
    else { pos_page_hide(ascent_takeoff_stop). }
}

// Percent-of-target gauge: 0 to 125 % between y 262 and 40.
function ascent_gauge_y {
    parameter current_value, target_value.
    return ascent_field_y+262-177.6*max(0,min(1.25,current_value/max(1,target_value))).
}

function ascent_render_insertion {
    parameter sample.
    local title_text is "TIME TO BURN WINDOW (EST.)".
    local value_text is "--:--".
    local detail_text is "dV LEFT --"+char(10)+"ALIGN ERROR --".
    local note_text is "Waiting for live insertion estimate".
    if sample["insertion_valid"] {
        set value_text to ascent_display_clock(sample["burn_window_seconds"]).
        set detail_text to "dV LEFT "+round(sample["remaining_dv"])+" m/s"+char(10)+
            "ALIGN ERROR "+round(sample["alignment"],1)+" deg".
        set note_text to "Burn estimate "+round(sample["burn_seconds"],1)+" s".
        if sample["burn_window_seconds"] <= 0 and not sample["insertion_altitude_ready"] {
            set value_text to "ALTITUDE HOLD".
            set note_text to "Waiting for safe insertion altitude".
        }
        if sample["phase"] = "insert" {
            set title_text to "INSERTION BURN".
            set value_text to "ALIGN / HOLD".
            if sample["throttle"] > 0 { set value_text to "BURN COMMANDED". }
        }
    }
    if sample["finished"] {
        set title_text to "INSERTION RESULT". set value_text to "FINISHED".
        set detail_text to sample["outcome"]. set note_text to "Compare the orbit with its target".
    }
    if not sample["orbit_valid"] {
        set value_text to "OPEN TRAJECTORY". set detail_text to "Apsis / timing data unavailable".
        pos_page_hide(ascent_gauge_ap). pos_page_hide(ascent_gauge_pe).
    } else {
        pos_page_move(ascent_gauge_ap,ascent_field_x+46,ascent_gauge_y(sample["apoapsis"],sample["target_ap"])).
        pos_page_move(ascent_gauge_pe,ascent_field_x+116,ascent_gauge_y(sample["periapsis"],sample["target_pe"])).
    }
    set ascent_display_hero_title:text to title_text.
    set ascent_display_hero_value:text to value_text.
    set ascent_display_hero_detail:text to detail_text.
    set ascent_display_hero_note:text to note_text.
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
    set inputs["v1_marker_speed"] to -1.
    local menu_index is 2.
    if inputs["dap_mode"] = "auto" { set menu_index to 0. }
    if inputs["dap_mode"] = "css" { set menu_index to 1. }
    if assent_dap_mode_menu:index <> menu_index { set assent_dap_mode_menu:index to menu_index. }
    if inputs:haskey("abort_display") { ascent_recovery_render(inputs). return. }
    if ascent_recovery_panel:visible { ascent_recovery_panel:hide(). ascent_display_flight:show(). }

    local page_name is inputs["page"].
    if page_name <> ascent_marked_page { ascent_page_select(page_name). }
    set ascent_display_elapsed:text to "T+ "+ascent_display_clock(inputs["elapsed"]).
    set ascent_display_target:text to round(inputs["target_ap"]/1000,1)+" x "+
        round(inputs["target_pe"]/1000,1)+" km / "+round(inputs["target_inc"],1)+" deg".
    pos_gui_update_annunciators(ascent_display_annunciators).
    if ascent_display_status:text <> inputs["health"] {
        set ascent_display_status:text to inputs["health"].
        local health_colour is "live".
        if inputs["health"]:startswith("CHECK") or inputs["health"]:startswith("PROTECTION") { set health_colour to "command". }
        set ascent_display_status:style:textcolor to pos_gui_colour(health_colour).
    }
    local phase_text is inputs["phase"].
    if ascent_phase_names:haskey(phase_text) { set phase_text to ascent_phase_names[phase_text]. }
    set ascent_display_phase:text to phase_text.
    local rapier_text is "OFF". if inputs["rapiers"] { set rapier_text to inputs["rapier_mode"]. }
    local nerv_text is "OFF". if inputs["nervs"] { set nerv_text to "ON". }
    set ascent_display_engines:text to "RAPIER "+rapier_text+" / NERV "+nerv_text+char(10)+
        "THROTTLE "+round(inputs["throttle"]*100)+" %".
    local steering_text is "STEER ERROR --".
    if inputs["command_valid"] { set steering_text to "STEER ERROR "+round(inputs["attitude_error"],1)+" deg". }
    set ascent_display_steering:text to steering_text.
    set ascent_display_footer:text to "DAP "+inputs["dap_mode"].

    local altitude_goal is "--".
    local speed_goal is "--".
    if inputs["phase"] = "high_altitude_climb" {
        set altitude_goal to round(inputs["climb_alt"]/1000,1)+" km".
        set speed_goal to round(inputs["climb_speed"])+" m/s".
    }
    if page_name = "TAKEOFF" { ascent_page_row(0,round(inputs["altitude"])+" m"). }
    else { ascent_page_row(0,round(inputs["altitude"]/1000,1)+" km",altitude_goal). }
    ascent_page_row(2,round(inputs["vertical_speed"],1)+" m/s").
    local ap_text is "OPEN".
    local pe_text is "OPEN".
    if inputs["orbit_valid"] {
        set ap_text to round(inputs["apoapsis"]/1000,1)+" km".
        set pe_text to round(inputs["periapsis"]/1000,1)+" km".
    }
    local summary_text is "".
    local next_text is "NEXT: ".
    if page_name = "CIRC" {
        ascent_page_row(1,ascent_orbit_speed_text(inputs)).
        ascent_page_row(3,ap_text,round(inputs["target_ap"]/1000,1)+" km").
        ascent_page_row(4,pe_text,round(inputs["target_pe"]/1000,1)+" km").
        ascent_page_row(5,round(inputs["inclination"],2)+" deg",round(inputs["target_inc"],2)+" deg").
        local eta_text is "--". if inputs["orbit_valid"] { set eta_text to round(inputs["eta_apoapsis"])+" s". }
        ascent_page_row(6,eta_text).
        ascent_render_insertion(inputs).
        set summary_text to "Amber pointer now / green square target / gauges in percent of the target".
        if inputs["phase"] = "insert" { set next_text to next_text+"Raise periapsis to the target". }
        else { set next_text to next_text+"Align and coast to the insertion window". }
    } else {
        local pitch_goal is "--".
        local heading_goal is "--".
        if inputs["command_kind"] = "angles" {
            set pitch_goal to round(inputs["pitch_command"],1)+" deg".
            set heading_goal to round(inputs["heading_command"],1)+" deg".
        }
        ascent_page_row(3,round(inputs["pitch"],1)+" deg",pitch_goal).
        ascent_page_row(4,round(inputs["heading"],1)+" deg",heading_goal).
        if page_name = "TAKEOFF" {
            ascent_page_row(1,round(inputs["airspeed"],1)+" m/s",round(inputs["vr_speed"])+" m/s").
            ascent_render_takeoff(inputs).
            set summary_text to "Bar surface speed / strip from the start of the roll / light mark predicted stop".
            if inputs["phase"] = "launch" { set next_text to next_text+"Rotate at "+round(inputs["vr_speed"])+" m/s airspeed". }
            if inputs["phase"] = "rotate" { set next_text to next_text+"Clear the runway, then align and build speed". }
            if inputs["phase"] = "rendezvous_window" { set next_text to next_text+"Wait for the rendezvous launch window". }
        } else {
            local vehicle_point is 0.
            local ap_goal is "--".
            if page_name = "ASCENT 1 / 2" {
                ascent_page_row(1,round(inputs["airspeed"])+" m/s",speed_goal).
                ascent_page_row(6,round(inputs["downrange"]/1000,1)+" km").
                set vehicle_point to ascent_display_point(inputs["altitude"],inputs["airspeed"]).
                // The climb aimpoint applies to one phase only.
                local goal_point is ascent_display_point(inputs["climb_alt"],inputs["climb_speed"]).
                set goal_point["visible"] to goal_point["visible"] and inputs["phase"] = "high_altitude_climb".
                ascent_display_place(ascent_display_goal,goal_point).
                set summary_text to "Green line logged climbs from KSC 09 / square climb aimpoint".
                if inputs["phase"] = "ascent_alignment" { set next_text to next_text+"Align the ascent heading, then build speed". }
                if inputs["phase"] = "speed_build" {
                    set next_text to next_text+"Climb at "+AVES["Ascent"]["speed_build_target"]+" m/s or "+round(inputs["climb_alt"]/1000,1)+" km".
                }
                if inputs["phase"] = "high_altitude_climb" {
                    set next_text to next_text+"NERV on at "+round(inputs["climb_alt"]/1000,1)+" km / "+
                        round(max(0,inputs["climb_alt"]-inputs["altitude"])/1000,1)+" km to go".
                }
                if inputs["phase"] = "nerv_assist" {
                    set next_text to next_text+"Closed cycle above "+round(AVES["Ascent"]["closed_cycle_min_altitude"]/1000,1)+
                        " km when speed gain falls".
                }
            } else {
                ascent_page_row(1,ascent_orbit_speed_text(inputs)).
                ascent_page_row(6,pe_text,round(inputs["target_pe"]/1000,1)+" km").
                local orbit_speed is -1. if inputs:haskey("orbit_speed") { set orbit_speed to inputs["orbit_speed"]. }
                set vehicle_point to ascent_display_orbit_point(inputs["altitude"],orbit_speed).
                set summary_text to "Green line logged climbs from KSC 09, due east".
                local cutoff_apoapsis is inputs["cutoff_ap"].
                if inputs["phase"] = "closed_cycle_climb" {
                    set cutoff_apoapsis to AVES["Ascent"]["rapier_cutoff_apoapsis"].
                    set next_text to next_text+"RAPIER cutoff".
                } else { set next_text to next_text+"Engine cutoff, then insertion". }
                set ap_goal to round(cutoff_apoapsis/1000,1)+" km".
                if inputs["orbit_valid"] {
                    set next_text to next_text+" / apoapsis "+round(max(0,cutoff_apoapsis-inputs["apoapsis"])/1000,1)+" km to go".
                }
            }
            ascent_page_row(5,ap_text,ap_goal).
            ascent_display_place(ascent_display_vehicle,vehicle_point).
            if not vehicle_point["visible"] { set summary_text to "Vehicle outside chart / use the numbers". }
        }
    }
    if inputs["recovery"] { set next_text to "RECOVERY: "+inputs["phase"]+" / "+Lastest_status. }
    if inputs["finished"] { set next_text to "OUTCOME: "+inputs["outcome"]. }
    set ascent_display_summary:text to summary_text.
    set ascent_display_next:text to next_text.
}

function ascent_orbit_speed_text {
    parameter sample.
    if sample:haskey("orbit_speed") { return round(sample["orbit_speed"])+" m/s". }
    return "--".
}
