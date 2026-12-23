RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").
// Libraries/Poseidon_SSTO/gui.ks
// Purpose: UI and HUD for the Poseidon reentry/landing assistant.
// - Provides GUI creation/update functions used by `Poseidon_SSTO_Reentry.ks`.
// - Contains logic for selecting landing location/runway and visual trajectory elements.
// The low-entry graph uses an offline nominal generated from successful flights.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/entry_nominal_profile.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/ascent_gui.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/return_gui.ks").

// Empirical KSP/Unity placement calibration for the five energy-versus-range
// pages. Shuttle offsets retain their console calibration. Prediction offsets
// refer to the fixed chart background. Their independent range scales match
// the calibration tool defaults between each page's numeric axis bounds.
global reentry_traj1_vsit_calibration is lex(
    "energy_px_per_km", 22.764,
    "range_px_per_km", 0.503,
    "pred_range_px_per_km", (220*539/457)/500,
    "ssto_x_offset", -4.2,
    "ssto_y_offset", -22.7,
    "pred_x_offset", 2.8,
    "pred_y_offset", 0
).
global reentry_traj2_vsit_calibration is lex(
    "energy_px_per_km", 13.658,
    "range_px_per_km", 0.706,
    "pred_range_px_per_km", (220*539/457)/350,
    "ssto_x_offset", -4.2,
    "ssto_y_offset", -17.7,
    "pred_x_offset", 2.8,
    "pred_y_offset", 0
).
global reentry_traj3_vsit_calibration is lex(
    "energy_px_per_km", 17.073,
    "range_px_per_km", 0.578,
    "pred_range_px_per_km", (220*539/457)/450,
    "ssto_x_offset", -4.2,
    "ssto_y_offset", -15.7,
    "pred_x_offset", 2.8,
    "pred_y_offset", 0
).
global reentry_traj4_vsit_calibration is lex(
    "energy_px_per_km", 22.946,
    "range_px_per_km", 1.061,
    "pred_range_px_per_km", (220*539/457)/250,
    "ssto_x_offset", -4.2,
    "ssto_y_offset", -9.9,
    "pred_x_offset", 2.8,
    "pred_y_offset", 0
).
global reentry_traj5_vsit_calibration is lex(
    "energy_px_per_km", 17.21,
    "range_px_per_km", 1.434,
    "pred_range_px_per_km", (220*539/457)/180,
    "ssto_x_offset", -4.2,
    "ssto_y_offset", -15.3,
    "pred_x_offset", 2.8,
    "pred_y_offset", 0
).

// The text display redraws at most five times a second; guidance loops call
// this on every pass. draw_now is for a caller that will not come back.
function update_readouts{
    parameter draw_now is false.
    if defined ascent_display_state { ascent_recovery_handoff_tick(). }
    if not draw_now and defined pos_hud_last_run and abs(time:seconds-pos_hud_last_run) < 0.2 { return. }
    runpath("0:/Poseidon_SSTO/Poseidon_SSTO_HUD.ks").

}

// Small live panel for the commands that DAP sends to the steering system
// during terminal (TEAM) guidance.  The source values differ by steering
// mode, so the panel always shows the final pitch/heading/roll command that
// the active DAP mode has produced.
// Telemetry panels sit beside the 680 px return display (x 620..1300 on a
// 1080p screen) so none of them covers another.
// Inactive: the flight loops' calls to this and update_terminal_route_gui are
// commented out, so neither panel is drawn or costs opcodes in flight.
// Uncomment the calls in Poseidon_SSTO_Reentry.ks (and Orbit_Main) to restore.
function update_team_dap_gui {
    if not(defined step) {
        if defined team_dap_gui { team_dap_gui:hide(). }
        return.
    }
    if step <> "TEAM" {
        if defined team_dap_gui { team_dap_gui:hide(). }
        return.
    }
    // Display formatting is independent of the faster steering loop.
    if not(defined team_dap_next_display) { global team_dap_next_display is -1. }
    if time:seconds < team_dap_next_display { return. }
    set team_dap_next_display to time:seconds+0.5.

    if not(defined team_dap_gui){
        global team_dap_gui to pos_gui_new(300,40).
        set team_dap_gui:x to 300.
        team_dap_gui:show().
        pos_gui_title(team_dap_gui,"TEAM DAP outputs",16).
        global team_dap_mode_label is team_dap_gui:addlabel().
        global team_dap_pitch_label is team_dap_gui:addlabel().
        global team_dap_heading_label is team_dap_gui:addlabel().
        global team_dap_roll_label is team_dap_gui:addlabel().
        global team_dap_aoa_label is team_dap_gui:addlabel().
        global team_dap_bank_label is team_dap_gui:addlabel().
        global team_dap_bias_label is team_dap_gui:addlabel().
        global team_dap_throttle_label is team_dap_gui:addlabel().
        global team_dap_envelope_label is team_dap_gui:addlabel().
        global team_dap_terrain_label is team_dap_gui:addlabel().
        // One line per value: wrapping would change the window height.
        for data_label in list(team_dap_mode_label,team_dap_pitch_label,team_dap_heading_label,
            team_dap_roll_label,team_dap_aoa_label,team_dap_bank_label,team_dap_bias_label,
            team_dap_throttle_label,team_dap_envelope_label,team_dap_terrain_label) {
            set data_label:style:wordwrap to false.
        }
    } else {
        team_dap_gui:show().
    }

    local output_pitch is 0.
    local output_heading is 0.
    local output_roll is 0.

    if dap["dap_mode"] = "css" {
        set output_pitch to dap["css"]["pitch_out"].
        set output_heading to dap["css"]["yaw_out"].
        set output_roll to dap["css"]["roll_out"].
    } else if dap["str_mode"] = "aoa" {
        set output_pitch to dap["aoa"]["aoa_pitch"].
        set output_heading to dap["aoa"]["aoa_yaw"].
        set output_roll to dap["aoa"]["aoa_roll"].
    } else if dap["str_mode"] = "aerostr" {
        set output_pitch to dap["aerostr"]["targetPitch"].
        set output_heading to dap["aerostr"]["targetDirection"].
        set output_roll to dap["aerostr"]["targetRoll"].
    }

    set team_dap_mode_label:text to ("Mode: " + dap["dap_mode"] + " / " + dap["str_mode"]).
    set team_dap_pitch_label:text to ("CMD pitch: " + round(output_pitch, 1) + " deg").
    set team_dap_heading_label:text to ("CMD heading: " + round(output_heading, 1) + " deg").
    set team_dap_roll_label:text to ("CMD roll: " + round(output_roll, 1) + " deg").
    if dap["dap_mode"] = "auto" and dap["str_mode"] = "aoa" {
        set team_dap_aoa_label:text to ("AoA: " + round(dap["aoa"]["target_aoa"], 1) + " / " + round(dap["aoa"]["smooth_target_aoa"], 1) + " deg").
        set team_dap_bank_label:text to ("Bank: " + round(dap["aoa"]["target_bank"], 1) + " / " + round(dap["aoa"]["smooth_target_bank"], 1) + " deg").
        set team_dap_bias_label:text to ("Pitch bias: " + round(dap["aoa"]["base_pitch"], 1) + " deg").
    } else {
        set team_dap_aoa_label:text to "AoA: n/a".
        set team_dap_bank_label:text to "Bank: n/a".
        set team_dap_bias_label:text to "Pitch bias: n/a".
    }
    set team_dap_throttle_label:text to ("CMD throttle: " + round(dapthrottle, 2)).
    set team_dap_envelope_label:text to ("Envelope: " + dap["envelope"]["state"]).
    // 999999 means no terrain scan yet; a distance is only meaningful below it.
    local clearance_text is "--".
    if dap["envelope"]["terrain_worst_clearance"] < 99999 { set clearance_text to round(dap["envelope"]["terrain_worst_clearance"]) + " m". }
    set team_dap_terrain_label:text to ("Terrain: " + dap["envelope"]["terrain_state"] + " / " + clearance_text).
}

// Live state for the terminal-route planner.  The panel remains hidden until
// terminal_route_init/update/fly has populated terminal_route_debug.
// Inactive, see update_team_dap_gui. The main page (SETUP, runway, OK) now
// changes the runway during TEAM.
function update_terminal_route_gui {
    if not(defined terminal_route_debug) or not(defined terminal_route) {
        if defined terminal_route_gui { terminal_route_gui:hide(). }
        return.
    }
    if not(defined terminal_route_next_display) { global terminal_route_next_display is -1. }
    if time:seconds < terminal_route_next_display { return. }
    set terminal_route_next_display to time:seconds+0.5.
    if not (defined terminal_route_gui){
        global terminal_route_gui to pos_gui_new(380,40).
        set terminal_route_gui:x to 1320.
        terminal_route_gui:show().
        pos_gui_title(terminal_route_gui,"Terminal route telemetry",16).
        global terminal_route_phase_label is terminal_route_gui:addlabel().
        global terminal_route_distance_label is terminal_route_gui:addlabel().
        global terminal_route_altitude_label is terminal_route_gui:addlabel().
        global terminal_route_vs_label is terminal_route_gui:addlabel().
        global terminal_route_energy_label is terminal_route_gui:addlabel().
        global terminal_route_command_label is terminal_route_gui:addlabel().
        global terminal_route_controls_label is terminal_route_gui:addlabel().
        global terminal_route_pid_lable is terminal_route_gui:addlabel().
        for data_label in list(terminal_route_phase_label,terminal_route_distance_label,
            terminal_route_altitude_label,terminal_route_vs_label,terminal_route_energy_label,
            terminal_route_command_label,terminal_route_controls_label,terminal_route_pid_lable) {
            set data_label:style:wordwrap to false.
        }
        pos_gui_rule(terminal_route_gui).
        local runway_change_box is terminal_route_gui:addhlayout().
        global terminal_route_runway_popup is runway_change_box:addpopupmenu().
        set terminal_route_runway_popup:style:width to 80.
        for runway in terminal_route_available_runways(Location) {
            terminal_route_runway_popup:addoption(runway).
        }
        global terminal_route_runway_change_button is runway_change_box:addbutton("Change runway").
        global terminal_route_runway_change_label is terminal_route_gui:addlabel().
        set terminal_route_runway_change_label:style:wordwrap to false.
        set terminal_route_runway_change_button:onclick to {
            if terminal_route_runway_change_allowed(terminal_route) {
                set terminal_route_runway_change_request to terminal_route_runway_popup:value.
            }else{
                set Lastest_status to "Runway change locked: terminal approach is committed".
            }
        }.
    } else {
        terminal_route_gui:show().
    }

    // Booleans read as words, not True / False.
    local brake_text is "off".
    if terminal_route_debug["airbrake"] {
        set brake_text to "on".
        if terminal_route_debug["glide_active"] {
            set brake_text to round(100*terminal_route_debug["brake_fraction"]) + "% " +
                round(terminal_route_debug["brake_angle"]) + " deg".
        }
    }
    local gear_text is "up". if terminal_route_debug["gear"] { set gear_text to "down". }
    set terminal_route_phase_label:text to (terminal_route_debug["target_location"] + " runway " + terminal_route_debug["target_runway"] + " | " + terminal_route_debug["phase"] + " | " + terminal_route_debug["side"] + " | laps " + terminal_route_debug["hold_laps"]).
    set terminal_route_distance_label:text to ("Target / remaining: " + round(terminal_route_debug["target_distance"]) + " / " + round(terminal_route_debug["remaining_distance"]) + " m").
    set terminal_route_altitude_label:text to ("Altitude now / target: " + round(ship:altitude) + " / " + round(terminal_route_debug["target_altitude"]) + " m").
    set terminal_route_vs_label:text to ("Vertical speed now / target: " + round(ship:verticalspeed,1) + " / " + round(terminal_route_debug["desired_vertical_speed"],1) + " m/s").
    set terminal_route_energy_label:text to ("Energy margin / target: " + round(terminal_route_debug["energy_margin"]) + " / " + round(terminal_route_debug["target_energy"]) + " m").
    set terminal_route_command_label:text to ("AoA / bank / bias: " + round(terminal_route_debug["target_aoa"],1) + " / " + round(dap["aoa"]["target_bank"],1) + " / " + round(terminal_route_debug["pitch_bias"],1) + " deg").
    set terminal_route_controls_label:text to ("Throttle " + round(terminal_route_debug["throttle"],2) + " | airbrake " + brake_text + " | gear " + gear_text).
    set terminal_route_pid_lable:text to ("PID log: " + terminal_route_debug["Pid_log"]).
    if terminal_route_runway_change_allowed(terminal_route) {
        set terminal_route_runway_change_label:text to ("Runway " + runway_nr + " selected | change available").
    }else{
        set terminal_route_runway_change_label:text to ("Runway " + runway_nr + " selected | change locked").
    }
}
// Fast startup selection requires no impact prediction or trajectory solve.
// Prefer the nearest site; within 5 km choose the better landing direction.
function entry_initial_runway {
    parameter reference_position, arrival_heading.
    local best is lex("selected",false,"distance",9999999999,"heading_error",180).
    local nearest_distance is 9999999999.
    local candidates is list().
    local runway_table is landing_runway_table().
    local runway_altitudes is landing_altitude_table().
    for key in runway_table:keys {
        if key:endswith("_start") {
            local parts is key:split("_").
            if parts:length = 4 {
                local site_name is parts[0].
                local runway_id is parts[2].
                local end_key is site_name+"_runway_"+runway_id+"_end".
                if runway_table:haskey(end_key) and runway_altitudes:haskey(site_name+"_runway") {
                    local site_distance is calcdistance(reference_position,runway_table[key]).
                    local site_heading is heading_between(runway_table[key],runway_table[end_key]).
                    set nearest_distance to min(nearest_distance,site_distance).
                    candidates:add(lex("selected",true,"location",site_name,"runway",runway_id,
                        "distance",site_distance,
                        "heading_error",abs(normalized_heading_error(site_heading,arrival_heading)))).
                }
            }
        }
    }
    // Anchor the 5 km direction tie-break to the true nearest threshold;
    // updating the anchor with each winner could drift through distant sites.
    for candidate in candidates {
        if candidate["distance"] <= nearest_distance+5 {
            if not best["selected"] or candidate["heading_error"] < best["heading_error"] or
               (candidate["heading_error"] = best["heading_error"] and candidate["distance"] < best["distance"]) {
                set best to candidate.
            }
        }
    }
    return best.
}

function setup_reentry_script{
    parameter Location_ is "".
    parameter runway_nr_ is "".
    parameter preserve_propulsion is false.
    if not preserve_propulsion {
        set steeringManager:ROLLCONTROLANGLERANGE to 180.
        steeringManager:resetpids().
    }
    set step to "Deorbit".
    set substep to "findStep".
    set running to true.
    clearScreen.  
    if not preserve_propulsion {
    if maxThrust > 110{
        set nervs to true.
    } 
    else{
        set nervs to false.
    }

    set rapier_mode to "air".
    set rapiers to false.
    }
    set Lastest_status to "Inizializing Script".
    set deorbit_start to false.
    set deorbit_calc to false.
    global duna_auto_site_selected is false.
    if not preserve_propulsion { dap:setup(). }

    if Location_ = "" or runway_nr_ = ""{
        create_reentry_display().
    }else{
        create_reentry_display(false,Location_,runway_nr_).
        set Reentry_mode to "Auto".
        set confirm_in to true.
    }
    // The display can close before it assigns a mode or target.
    if not confirm_in { return. }
   if Reentry_mode = "Man" or Reentry_mode = "Auto" or Reentry_mode = "Ex"{
    local a is Location+"_runway".
    local b is Location+"_runway_"+runway_nr+"_start".
    local c is Location+"_runway_"+runway_nr+"_end".
    local site_altitudes is landing_altitude_table().
    local site_runways is landing_runway_table().
    if site_altitudes:HASKEY(a) {
        set runway_altitude to site_altitudes[a].
    } else {
        flight_log_event("runway_lookup_failed","key=" + a).
    }
    if site_runways:HASKEY(b) {
        set runway_start to site_runways[b].
    } else {
        flight_log_event("runway_lookup_failed","key=" + b).
    }
    if site_runways:HASKEY(c) {
        set runway_end to site_runways[c].
    } else {
        flight_log_event("runway_lookup_failed","key=" + c).
    }
}
set runway_heading to heading_between(runway_start, runway_end).
flight_log_set_runway(Location,runway_nr,runway_start,runway_end,runway_heading,runway_altitude).


   
    // SETTARGET is only safe after Trajectories has an impact prediction.
    // The reentry loop retries this pending setup after the deorbit node
    // produces one.
    set reentry_tr_target_pending to true.
    if ADDONS:TR:available {
        if ADDONS:TR:isvertwofour {
            ADDONS:TR:RESETDESCENTPROFILE(20).
        }
        if ADDONS:TR:hasimpact {
            ADDONS:TR:SETTARGET(runway_start).
            set reentry_tr_target_pending to false.
            flight_log_event("trajectories_target_armed","runway="+Location+"_"+runway_nr+"|phase=setup").
        }
    }
    reset_sys().                                                                             
   
}

function create_reentry_display {
    parameter wait_for_confirm is true.
    parameter force_loaction is "".
    parameter force_runway is "".
    local location_to_runways is lexicon().

    // A quickloaded kOS session can retain a partially initialized constants
    // lexicon while RUNONCEPATH skips this library.  Rebuild it before the
    // automatic target selector relies on its runway keys.
    local location_constants_ready is defined location_constants.
    if location_constants_ready {
        if not location_constants:haskey("kerbin") {
            set location_constants_ready to false.
        } else if not location_constants["kerbin"]:haskey("KSC_runway_09_start") or not location_constants["kerbin"]:haskey("KSC_runway_09_end") {
            set location_constants_ready to false.
        }
    }
    if not(defined KerbinRunwayalt) {
        set location_constants_ready to false.
    } else if not KerbinRunwayalt:haskey("KSC_runway") {
        set location_constants_ready to false.
    }
    if not location_constants_ready {
        if defined location_constants {
            unset location_constants.
        }
        if defined KerbinRunwayalt {
            unset KerbinRunwayalt.
        }
        runpath("0:/Libraries/lib_location_constants.ks").
    }
    landing_prepare_body().

    // A forced re-entry target does not enter the confirmation loop below.  Copy
    // it into the selections before building the display so setup_reentry_script
    // can use it as soon as this function returns.
    if not wait_for_confirm {
        set Location to force_loaction.
        set runway_nr to force_runway.
    }
    
    
        set confirm_in to false.
    
    

    local kerbin_runways is landing_runway_table().
    for key in kerbin_runways:keys {
        

        // Only process keys that end with "_start"
        if key:endswith("_start") {
            // Split the key by underscores
            local split_key is key:split("_").

            // Check if the split key has at least 3 parts (location, "runway", and number)
            if split_key:length >= 3 {
                // Extract location name and runway number
                local location_name is split_key[0].  // First part before the underscore is the location name
                local runway_number is split_key[2].  // Runway number after the second underscore

                // Add the location to the lexicon if it doesn't already exist
                if not location_to_runways:haskey(location_name) {
                    location_to_runways:add(location_name, list()).
                    
                }

                // Add the runway number to the list of runways for this location
                location_to_runways[location_name]:add(runway_number).
                
            } else {
                // Debugging: Log a warning if the key does not have the expected format
                flight_log_event("runway_key_invalid","key=" + key).
            }
        }
    }



    set abort_flag to false.
    set end to false.
    
    // Top-anchored like the ascent display: the setup rows plus the chart are
    // 940 px tall, which runs off a 1080p screen from the default mid-screen top.
    global reentry_gui to pos_gui_new(680,40).
    global return_setup_rows is list().
    global return_setup_expanded is true.
    function return_setup_apply {
        for setup_widget in return_setup_rows { set setup_widget:visible to return_setup_expanded. }
    }

    reentry_gui:show().
    // GUI Setup
    local Title_BOX is reentry_gui:addhlayout().
    set reentry_gui:style:hstretch to true.
    set gui_titel to "POSEIDON RETURN".
    set titel to Title_BOX:addlabel(gui_titel).
    set titel:style:align to ("LEFT").
    set titel:text to "<size=16><b>"+gui_titel+"</b></size>".
    ascent_display_label_style(titel,16).
    set titel:style:width to 560.

    GLOBAL minb IS title_box:ADDBUTTON("-").
    set minb:style:margin:h to 7.
    set minb:style:margin:v to 7.
    set minb:style:width to 20.
    set minb:style:height to 20.
    set minb:TOGGLE to TRUE.

    function minimizecheck {
        set pressed to minb:pressed.

        IF pressed {
            reentry_gui:SHOWONLY(title_box).
            SET reentry_gui:STYLE:HEIGHT TO 50.
        } ELSE {
            SET reentry_gui:STYLE:HEIGHT TO 0.
            for w in reentry_gui:WIDGETS {
                w:SHOW().
            }
            return_setup_apply().
        }
    }
    set minb:onclick to minimizecheck@.

    GLOBAL quitb IS title_box:ADDBUTTON("X").
    set quitb:style:margin:h to 7.
    set quitb:style:margin:v to 7.
    set quitb:style:width to 20.
    set quitb:style:height to 20.
    SET quit_program TO false.

    function quitcheck {
        SET step to "end".
        
    }
    SET quitb:ONCLICK TO quitcheck@.

    GLOBAL toggels_box IS reentry_gui:ADDHLAYOUT().
    SET toggels_box:STYLE:WIDTH TO 640.

    GLOBAL dap_mode_box IS toggels_box:ADDHLAYOUT().
    SET dap_mode_box:STYLE:WIDTH TO 125.
    GLOBAL dap_mode_text IS dap_mode_box:ADDLABEL("<b>DAP</b>"). 
    set dap_mode_text:style:margin:v to -3.
    set dap_mode_text:style:width to 40.
    set dap_mode_text:style:wordwrap to false.
    ascent_display_label_style(dap_mode_text,12).
    GLOBAL dap_mode_menu IS dap_mode_box:addpopupmenu().
    set dap_mode_menu:style:margin:v to -3.
    SET dap_mode_menu:STYLE:WIDTH TO 65.
    SET dap_mode_menu:STYLE:HEIGHT TO 25.
    SET dap_mode_menu:STYLE:ALIGN TO "center".
    dap_mode_menu:addoption("AUTO").
    dap_mode_menu:addoption("CSS").
    dap_mode_menu:addoption("OFF").
    toggels_box:addspacing(8).
    set dap_mode_menu:onchange to update_dap@.
    
    function update_dap {
        parameter decoy is 1.
        set dap["dap_mode"] to dap_mode_menu:value.
        if (dap["dap_mode"] = "OFF") {
			set dap_mode_menu:STYLE:BG to "Libraries/gui_images/abort_btn.png".
		} else {
			set dap_mode_menu:STYLE:BG to "Libraries/gui_images/default_btn.png". 
		}
    }

GLOBAL Reentry_mode_box IS toggels_box:ADDHLAYOUT().
    SET Reentry_mode_box:STYLE:WIDTH TO 125.
    GLOBAL Reentry_mode_text IS Reentry_mode_box:ADDLABEL("<b>Mode</b>"). 
    set Reentry_mode_text:style:margin:v to -3.
    set Reentry_mode_text:style:width to 40.
    set Reentry_mode_text:style:wordwrap to false.
    ascent_display_label_style(Reentry_mode_text,12).
    GLOBAL Reentry_mode_menu IS Reentry_mode_box:addpopupmenu().
    set Reentry_mode_menu:style:margin:v to -3.
    SET Reentry_mode_menu:STYLE:WIDTH TO 65.
    SET Reentry_mode_menu:STYLE:HEIGHT TO 25.
    SET Reentry_mode_menu:STYLE:ALIGN TO "center".
    Reentry_mode_menu:addoption("AUTO").
    Reentry_mode_menu:addoption("Man").
    Reentry_mode_menu:addoption("Ex").
    set Reentry_mode_menu:index to 0.
    local return_setup_button is toggels_box:addbutton("SETUP").
    set return_setup_button:style:width to 90.
    set return_setup_button:onclick to {
        set return_setup_expanded to not return_setup_expanded.
        return_setup_apply().
        if return_setup_expanded { return_setup_show_selection(). }
    }.
    local deorbit_help is reentry_gui:addlabel("AUTO: plan + execute | Ex: execute next node | Man: pilot deorbit").
    return_setup_rows:add(deorbit_help).
    set deorbit_help:style:wordwrap to true.
    set deorbit_help:style:width to 640.
    if hasnode {
        local next_node_label is reentry_gui:addlabel("Next node: " + round(nextnode:deltav:mag,1) + " m/s; UT " + round(nextnode:time,1)).
        return_setup_rows:add(next_node_label).
    }

    toggels_box:addspacing(8).
    



    // Target setup occupies its own row in the 680px ascent-sized window.
    local return_target_setup is reentry_gui:addhlayout().
    return_setup_rows:add(return_target_setup).
    set return_target_setup:style:width to 640.
    // Location Selection Popup Menu
    local location_box is return_target_setup:addhlayout().
    local location_label is location_box:addlabel("<b>Location:</b> ").
    ascent_display_label_style(location_label,12).
    local location_popup is location_box:addpopupmenu().
    SET location_popup:STYLE:HEIGHT TO 25.
    set location_popup:style:width to 230.

    // Add unique locations to the popup menu
    local location_option_index is 0.
    local preferred_location_index is 0.
    for loc in location_to_runways:keys {
        location_popup:addoption(loc).
        if defined landing_preferred_site and loc = landing_preferred_site {
            set preferred_location_index to location_option_index.
        }
        set location_option_index to location_option_index + 1.
    }
    // kOS popup menus can begin without a selected value. Select a valid
    // entry before the runway callback indexes the location table.
    if location_option_index > 0 {
        set location_popup:index to preferred_location_index.
    }
    location_box:show().

    // Runway Selection Popup Menu (dynamically updated)
    local runway_box is return_target_setup:addhlayout().
    local runway_label is runway_box:addlabel("<b>Runway:</b> ").
    ascent_display_label_style(runway_label,12).
    local runway_popup is runway_box:addpopupmenu().
    SET runway_popup:STYLE:HEIGHT TO 25.
    set runway_popup:style:width to 70.
    runway_box:show().

    // Declared before the nested updater so it can fill them after the widgets exist.
    local lat_field is 0.
    local lng_field is 0.
    local hdg_field is 0.

    // Function to update runways based on location selection
    function update_runway_options {
        parameter dummy is "lol".
        local selected_location is location_popup:value.
        if not location_to_runways:haskey(selected_location) { return. }
        local available_runways is location_to_runways[selected_location].

        // Clear current runway options
        runway_popup:clear().
        
        // Add available runways for the selected location
        for runway in available_runways {
            runway_popup:addoption(runway).
        }
        if available_runways:length > 0 {
            set runway_popup:index to 0.
            // Once flying, open on the runway in use, not the first in the list.
            if confirm_in and selected_location = Location {
                local current_index is available_runways:indexof(runway_nr).
                if current_index > 0 { set runway_popup:index to current_index. }
            }
        }
        if not body_is_kerbin() and defined landing_catalog and landing_catalog:haskey(selected_location) {
            local record is landing_catalog[selected_location].
            set lat_field:text to "" + round(record["lat"], 4).
            set lng_field:text to "" + round(record["lng"], 4).
            set hdg_field:text to "" + round(record["heading"], 1).
        }
    }

    if not body_is_kerbin() {
        local coordinate_row is reentry_gui:addhlayout().
        return_setup_rows:add(coordinate_row).
        set coordinate_row:style:width to 640.
        local lat_label is coordinate_row:addlabel("Lat").
        ascent_display_label_style(lat_label, 12).
        set lat_field to coordinate_row:addtextfield("0").
        set lat_field:style:width to 90.
        local lng_label is coordinate_row:addlabel("Lng").
        ascent_display_label_style(lng_label, 12).
        set lng_field to coordinate_row:addtextfield("0").
        set lng_field:style:width to 90.
        local hdg_label is coordinate_row:addlabel("Hdg").
        ascent_display_label_style(hdg_label, 12).
        set hdg_field to coordinate_row:addtextfield("90").
        set hdg_field:style:width to 70.
    }

    // Trigger runway update when the location is changed
    set location_popup:onchange to update_runway_options@.
    
    update_runway_options().

    // OK button to finalize the inputs
    local ok_box is return_target_setup:addhlayout().
    local ok_button is ok_box:addbutton("OK").
    ok_box:show().

    // The automatic target search can change the site after confirmation.
    function return_setup_show_selection {
        if not confirm_in or not location_to_runways:haskey(Location) { return. }
        set location_popup:index to location_to_runways:keys:indexof(Location).
        update_runway_options().
    }

    // OK during TEAM: hand the selected runway to the guidance loop, which
    // applies its own commit lock and rebuilds the route.
    function return_request_runway_change {
        if step <> "TEAM" or not (defined terminal_route) { return. }
        if location_popup:value <> Location {
            set Lastest_status to "Runway change: only runways at " + Location + " during TEAM".
            return.
        }
        set terminal_route_runway_change_request to runway_popup:value.
        flight_log_event("terminal_runway_change_request","from="+runway_nr+"|to="+runway_popup:value+"|source=main_page").
    }

    // Function to confirm and capture the inputs
    function confirm_inputs {
        // Confirmation commits this run's site and mode. Start a new POS3 run
        // to select another site; DAP manual/ABORT remain available in flight.
        // During TEAM another runway at the same site can still be chosen.
        if confirm_in {
            return_request_runway_change().
            return.
        }
        if not location_to_runways:haskey(location_popup:value) or runway_popup:value = "" { return. }
        set Location to location_popup:value.
        set runway_nr to runway_popup:value.
        if not body_is_kerbin() {
            local lat_ is lat_field:text:toscalar(-999).
            local lng_ is lng_field:text:toscalar(-999).
            local hdg_ is hdg_field:text:toscalar(90).
            local use_surveyed is false.
            if landing_catalog:haskey(location_popup:value) {
                local record is landing_catalog[location_popup:value].
                local lng_gap is lng_ - record["lng"].
                until lng_gap >= -180 and lng_gap <= 180 {
                    if lng_gap > 180 { set lng_gap to lng_gap - 360. }
                    if lng_gap < -180 { set lng_gap to lng_gap + 360. }
                }
                local coordinate_tolerance is 0.02.
                local heading_tolerance is 8.
                if landing_uses_duna_profile() {
                    // Match the displayed precision so small edits still
                    // select the actual touchdown point the pilot entered.
                    set coordinate_tolerance to 0.00006.
                    set heading_tolerance to 0.06.
                }
                if abs(lat_ - record["lat"]) < coordinate_tolerance and abs(lng_gap) < coordinate_tolerance and
                   abs(hdg_ - record["heading"]) < heading_tolerance {
                    set use_surveyed to true.
                }
            }
            if not use_surveyed {
                local committed is landing_commit_coordinates(lat_, lng_, hdg_).
                if not committed["ok"] {
                    set Lastest_status to "Landing site rejected: " + committed["reason"].
                    return.
                }
                set Location to committed["location"].
                set runway_nr to committed["runway"].
                location_popup:addoption("Custom").
                if not location_to_runways:haskey("Custom") {
                    location_to_runways:add("Custom", list(committed["runway"])).
                }
            }
        }
        set Reentry_mode to Reentry_mode_menu:value.
        set confirm_in to true.
    }
    set ok_button:onclick to confirm_inputs@.

    // A Duna craft already in the atmosphere searches for a pad at once. It
    // does not wait for the Auto site button, which used to leave it without
    // a target until the altitude gate passed.
    local auto_site_requested is landing_uses_duna_profile() and landing_duna_auto_eligible().
    local auto_site_attempted is false.
    local auto_site_deadline is 0.
    // Game seconds the pad survey may run. Past this the fallback runway
    // takes over, so the control loop starts instead of drifting uncontrolled.
    local auto_site_search_seconds is 30.
    function auto_site_keep_searching {
        return auto_site_requested and not confirm_in and step <> "end" and not abort_flag and
            dap["dap_mode"] = "auto" and landing_duna_auto_eligible() and alt:radar > 3500 and
            time:seconds < auto_site_deadline.
    }
    if wait_for_confirm and landing_uses_duna_profile() {
        local auto_site_button is ok_box:addbutton("Auto site").
        // The button only requests a search. A toggle let an early click
        // cancel the automatic search before its first pass, leaving the
        // craft without a target or fallback until it hit the ground.
        set auto_site_button:onclick to {
            if not confirm_in {
                flight_log_event("duna_auto_site","result=requested|source=button|pending="+auto_site_requested+
                    "|attempted="+auto_site_attempted+"|agl="+round(alt:radar)).
                set auto_site_requested to true.
            }
        }.
    }

  create_reentry_gui().
    


    
    until confirm_in or step = "end" or not(wait_for_confirm) {
        wait 0.0001.
        update_reentry_gui().

        if auto_site_requested and not confirm_in {
            set auto_site_attempted to true.
            set auto_site_deadline to time:seconds + auto_site_search_seconds.
            flight_log_event("duna_auto_site","result=started|agl="+round(alt:radar)+"|budget_s="+auto_site_search_seconds).
            local search_reason is "no_atmospheric_trajectory".
            if landing_duna_auto_eligible() {
                set search_reason to "altitude_or_dap_unavailable".
                if auto_site_keep_searching() {
                    if ADDONS:TR:available and ADDONS:TR:isvertwofour { ADDONS:TR:resetdescentprofile(20). }
                    local seed is landing_duna_impact_seed().
                    set search_reason to "no_impact_prediction".
                    if seed["valid"] {
                        set Lastest_status to "Surveying Duna pads near predicted impact".
                        local footprint is seed["site"].
                        local inbound_heading is compass_for_prograde().
                        if calcdistance_m(ship:geoposition,footprint) > 1000 {
                            set inbound_heading to heading_between(ship:geoposition,footprint).
                        }
                        // The unpowered impact point says nothing about where the burn
                        // starts. Plan the commit point along the glide and search for a
                        // pad one stop distance beyond it.
                        local plan is landing_duna_plan_range(inbound_heading).
                        local target_m is -1.
                        if plan["valid"] {
                            set target_m to plan["target_m"].
                            set footprint to get_geoposition_along_heading(ship:geoposition,inbound_heading,target_m).
                        }
                        local plan_text is "|plan=none".
                        if plan["valid"] {
                            set plan_text to "|plan_commit_m="+round(plan["commit_m"])+"|plan_stop_m="+round(plan["stop_m"])+
                                "|plan_gate_m="+round(plan["gate_m"])+"|plan_target_m="+round(target_m).
                        }
                        local survey is landing_duna_survey_impact(footprint,inbound_heading,alt:radar,auto_site_keep_searching@,false,target_m).
                        if not survey["valid"] and auto_site_keep_searching() and alt:radar > 15000 {
                            set Lastest_status to "Extending Duna pad survey".
                            local searched is survey["surveyed"].
                            set survey to landing_duna_survey_impact(footprint,inbound_heading,alt:radar,auto_site_keep_searching@,true,target_m).
                            set survey["surveyed"] to survey["surveyed"] + searched.
                        }
                        set search_reason to "no_suitable_pad".
                        if survey:haskey("cancelled") {
                            set search_reason to "search_interrupted".
                            if time:seconds >= auto_site_deadline { set search_reason to "search_time_budget". }
                        }
                        else if survey["valid"] {
                            local record is landing_install_strip("AutoPad", survey["strip"]).
                            local auto_site_index is location_to_runways:keys:length.
                            location_to_runways:add(record["name"],list(record["runway"])).
                            location_popup:addoption(record["name"]).
                            set location_popup:index to auto_site_index.
                            update_runway_options().
                            set Location to record["name"].
                            set runway_nr to record["runway"].
                            set Reentry_mode_menu:index to 0.
                            set Reentry_mode to "Auto".
                            set duna_auto_site_selected to true.
                            set confirm_in to true.
                            set Lastest_status to "Duna pad selected".
                            flight_log_event("duna_auto_site","result=selected|source="+seed["source"]+
                                "|surveyed="+survey["surveyed"]+"|offset_m="+round(survey["footprint_miss"])+
                                "|seed_lat="+footprint:lat+"|seed_lng="+footprint:lng+
                                "|site_lat="+record["lat"]+"|site_lng="+record["lng"]+
                                "|heading="+record["heading"]+"|slope="+round(record["slope"],2)+
                                "|roughness="+round(record["roughness"],2)+
                                "|pad_length="+record["length"]+"|pad_half_width="+record["half_width"]+
                                "|craft_range_m="+round(survey["craft_range"])+plan_text).
                        } else {
                            flight_log_event("duna_pad_survey_failed","source="+seed["source"]+
                                "|surveyed="+survey["surveyed"]+plan_text+
                                "|seed_lat="+footprint:lat+"|seed_lng="+footprint:lng).
                        }
                    }
                }
            }
            if not confirm_in {
                set Lastest_status to "Duna auto site: " + search_reason.
                print Lastest_status.
                flight_log_event("duna_auto_site","result=unavailable|reason="+search_reason+"|agl="+round(alt:radar)).
            }
            set auto_site_requested to false.
        }
        
        // A late start must enter the control loop even while TR has no impact.
        local auto_target_altitude is 72000.
        if defined body_environment_loaded { set auto_target_altitude to body_entry_gate("auto_target"). }
        // A Duna craft still in the atmosphere takes the fallback target once
        // its automatic search has run and found no pad.
        if not confirm_in and ship:altitude < auto_target_altitude and
            (not landing_duna_auto_eligible() or auto_site_attempted) {
            local initial_reference is ship:geoposition.
            local initial_reason is "position_without_impact".
            if ADDONS:TR:available and ADDONS:TR:hasimpact {
                set initial_reference to ADDONS:TR:IMPACTPOS.
                set initial_reason to "trajectories_impact".
            }
            local initial_selection is entry_initial_runway(initial_reference,compass_for_prograde()).
            if initial_selection["selected"] {
                set Location to initial_selection["location"].
                set runway_nr to initial_selection["runway"].
                set Reentry_mode to "Auto".
                set confirm_in to true.
                flight_log_event("entry_automatic_target","reason="+initial_reason+
                    "|runway="+Location+"_"+runway_nr+
                    "|distance_km="+round(initial_selection["distance"],2)).
            }
        }
    }
    set return_setup_expanded to false.
    return_setup_apply().
    
}

// Convert a geoposition to runway-relative coordinates.  Positive along-track
// is on the approach side of the threshold; cross-track is signed.
function reentry_lsit_geometry {
    parameter position.
    local distance is calcdistance_m(runway_start, position).
    local outward_heading is runway_heading + 180.
    local bearing_from_threshold is heading_between(runway_start, position).
    local bearing_error is normalized_heading_error(bearing_from_threshold, outward_heading).
    return lex(
        "distance", distance,
        "along_track", distance * cos(bearing_error),
        "cross_track", distance * sin(bearing_error)
    ).
}

function hide_reentry_vsit_prediction_path {
    // Keep the chart origin visible on V/SIT even with no prediction. An
    // empty Unity layout ignores its fixed height, changing console flow.
    for prediction_dot in traj_disp_prediction_path {
        set prediction_dot:visible to false.
    }
}

// Chart-local axis positions from support/build_entry_nominal.py. The source
// image is 539px tall, cropped by 82px, then drawn at 380px GUI height.
function reentry_vsit_chart_plot_top {
    return (94*539-82*380)/457.
}

function reentry_vsit_chart_plot_bottom {
    return (314*539-82*380)/457.
}

function place_reentry_vsit_prediction_dot {
    parameter marker_index, point_x, point_y, marker_size.
    parameter previous_rect_y, previous_rect_height.
    local marker is traj_disp_prediction_path[marker_index].
    local previous_widget is traj_disp_prediction_origin.
    if marker_index > 0 {
        set previous_widget to traj_disp_prediction_path[marker_index-1].
    } else {
        set traj_disp_prediction_origin:visible to true.
        set traj_disp_mainbox:style:padding:left to 0.
    }
    local marker_top is round(point_y-marker_size/2).
    local marker_left is round(point_x-marker_size/2).
    local margin_delta is marker_top-previous_rect_y-previous_rect_height.
    // Unity collapses adjacent vertical margins with MAX. A negative top
    // margin alone is suppressed by a zero bottom margin on the earlier
    // widget. Pair both margins to move the entire rectangle upward.
    set previous_widget:style:margin:bottom to min(0,margin_delta).
    set marker:style:margin:top to margin_delta.
    set marker:style:margin:bottom to 0.
    set marker:style:margin:left to marker_left.
    set marker:style:margin:right to 0.
    set traj_disp_mainbox:style:padding:left to min(
        traj_disp_mainbox:style:padding:left,marker_left
    ).
    set marker:style:padding:v to 0.
    set marker:style:padding:h to 0.
    set marker:style:width to marker_size.
    set marker:style:height to marker_size.
    set marker:style:hstretch to false.
    set marker:style:vstretch to false.
    set marker:visible to true.
    return marker_top.
}

// Sample the latest path at the 16 fixed energy positions spanning this
// display. Only retain the remaining path ahead of the live shuttle and
// inside both displayed axes. Never clamp off-page points onto an edge or
// extrapolate beyond the simulated TEAM endpoint.
function reentry_vsit_display_points {
    parameter points, page_energy_min, page_energy_max.
    parameter page_range_min, page_range_max, current_energy.
    local displayed_points is list().
    if points:length < 2 { return displayed_points. }
    local segment_index is 0.
    local path_energy_max is points[0]["energy"].
    local path_energy_min is points[points:length-1]["energy"].
    for display_slot in range(0,16) {
        local sample_energy is page_energy_max -
            (page_energy_max-page_energy_min)*display_slot/15.
        if sample_energy <= current_energy and
           sample_energy <= path_energy_max and sample_energy >= path_energy_min {
            // Energy decreases along the prediction. Advance this cursor once
            // through the path while sampling the display from right to left.
            until segment_index >= points:length-2 or
                  points[segment_index+1]["energy"] <= sample_energy {
                set segment_index to segment_index+1.
            }
            local high_point is points[segment_index].
            local low_point is points[segment_index+1].
            local energy_span is high_point["energy"]-low_point["energy"].
            if energy_span > 0 {
                local fraction is (high_point["energy"]-sample_energy)/energy_span.
                local sample_range is high_point["range"] +
                    (low_point["range"]-high_point["range"])*fraction.
                if sample_range >= page_range_min and sample_range <= page_range_max {
                    displayed_points:add(lex("energy",sample_energy,"range",sample_range)).
                }
            }
        }
    }
    return displayed_points.
}

// The path keeps fixed chart coordinates between solver updates. Resampling
// uses this page's full-width spacing; advancing the shuttle only removes
// passed samples, without moving the remaining dots or stretching their gaps.
function update_reentry_vsit_prediction_path {
    parameter points.
    parameter page_energy_min.
    parameter page_energy_max.
    parameter page_range_min.
    parameter page_range_max.
    parameter current_energy.
    parameter calibration.
    local display_points is reentry_vsit_display_points(
        points,page_energy_min,page_energy_max,
        page_range_min,page_range_max,current_energy
    ).
    local visible_count is display_points:length.
    if visible_count = 0 {
        hide_reentry_vsit_prediction_path().
        return 0.
    }
    local previous_rect_y is 0.
    local previous_rect_height is 1.
    for marker_index in range(0,traj_disp_prediction_path:length) {
        local marker is traj_disp_prediction_path[marker_index].
        if marker_index < visible_count {
            local path_point is display_points[marker_index].
            local energy_from_left_km is (path_point["energy"]-page_energy_min)/1000.
            local point_x is 50 + energy_from_left_km*calibration["energy_px_per_km"]+
                calibration["pred_x_offset"].
            local point_y is reentry_vsit_chart_plot_bottom() -
                (path_point["range"]-page_range_min)/1000*calibration["pred_range_px_per_km"]+
                calibration["pred_y_offset"].
            set previous_rect_y to place_reentry_vsit_prediction_dot(
                marker_index,point_x,point_y,2,previous_rect_y,previous_rect_height
            ).
            set previous_rect_height to 2.
        } else {
            set marker:visible to false.
            set marker:style:width to 2.
            set marker:style:height to 2.
        }
    }
    return visible_count.
}

// Build the remaining terminal route in flight order.  These are real route
// vertices from terminal_route, not a decorative static line.
function reentry_lsit_terminal_path {
    local result is list().
    if not(defined terminal_route) { return result. }
    local phase is terminal_route["phase"].

    if phase = "intercept" or phase = "hold" {
        local first_hold_index is terminal_route["hold_index"].
        for hold_offset in range(0, 4) {
            result:add(terminal_route["hold_points"][mod(first_hold_index + hold_offset, 4)]).
        }
        result:add(terminal_route["downwind_fix"]).
    } else if phase = "reposition" or phase = "go_around" or phase = "downwind" {
        result:add(terminal_route["downwind_fix"]).
    }

    if phase <> "final" {
        result:add(terminal_route["base_fix"]).
        result:add(terminal_route["final_fix"]).
    } else {
        result:add(terminal_route_current_target(terminal_route)).
    }
    result:add(runway_start).
    return result.
}

function create_main_gui{
    global poseidon_gui_main to pos_gui_new(440).
    set poseidon_gui_main:skin:popupmenuitem:wordwrap to false.
    pos_gui_title(poseidon_gui_main,"POSEIDON OPERATING SYSTEM").
    poseidon_gui_main:show().

    local dap_row is pos_gui_row(poseidon_gui_main,"DAP",70).
    GLOBAL main_dap_mode_menu IS pos_gui_popup(dap_row["row"],list("AUTO","CSS","OFF"),110).
    set main_dap_mode_menu:onchange to main_update_dap@.

    function main_update_dap {
        parameter decoy is 1.
        if main_step = "manual_log" {
            if main_dap_mode_menu:value = "CSS" {
                set dap["str_mode"] to "aerostr".
                set dap["l_t"] to time:seconds.
                dap:set_css().
            } else {
                dap:set_off().
                if main_dap_mode_menu:index <> 2 { set main_dap_mode_menu:index to 2. }
            }
        } else { set dap["dap_mode"] to main_dap_mode_menu:value. }
        if dap["dap_mode"] = "off" {
            set main_dap_mode_menu:style:bg to "Libraries/gui_images/abort_btn.png".
        } else {
            set main_dap_mode_menu:style:bg to "Libraries/gui_images/default_btn.png".
        }
    }

    // Program names get their own row, wide enough for the longest entry.
    local program_row is pos_gui_row(poseidon_gui_main,"Program",70).
    local program_names is pos_program_names().
    local program_steps is lex("Select program","ask_Step","Manual Flight Logging","manual_log","Launch","POS1",
        "Aerobraking","Aerobrake","Landing","POS3","Vacuum Landing (Suborbital)","POS4",
        "Vacuum Landing (Convenient)","POS5","Vacuum Ascent","POS6","Rocket Ascent","POS6","Orbital Maneuvering","OM1",
        "Docking","POS2","Undock and Depart","Undock","Delta-v Budget","Budget").
    local Programm_popup is pos_gui_popup(program_row["row"],program_names,350).
    global pos_program_menu_state is lex("popup",Programm_popup,"body",ship:body:name).
    set Programm_popup:onchange to {
        parameter selected_program.
        set main_step to program_steps[selected_program].
    }.
    global manual_log_status is pos_gui_note(poseidon_gui_main,"Manual flight: select Manual Flight Logging").
    global manual_log_stop is poseidon_gui_main:addbutton("Stop manual recording").
    set manual_log_stop:visible to false.
    set manual_log_stop:onclick to {
        set main_step to "ask_Step".
        set Programm_popup:index to 0.
    }.
}

// The POS6 entry is a vacuum ascent on an airless body and a rocket ascent
// where there is air (Duna), so name it for what it does there.
function pos_ascent_program_name {
    if ship:body:atm:exists { return "Rocket Ascent". }
    return "Vacuum Ascent".
}

function pos_program_names {
    return list("Select program","Manual Flight Logging","Launch","Aerobraking","Landing",
        "Vacuum Landing (Suborbital)","Vacuum Landing (Convenient)",pos_ascent_program_name(),
        "Orbital Maneuvering","Docking","Undock and Depart","Delta-v Budget").
}

// Rebuild the program menu only after a change of body.
function pos_program_menu_sync {
    if not(defined pos_program_menu_state) { return. }
    if pos_program_menu_state["body"] = ship:body:name { return. }
    set pos_program_menu_state["body"] to ship:body:name.
    local program_menu is pos_program_menu_state["popup"].
    program_menu:clear().
    for program_name in pos_program_names() { program_menu:addoption(program_name). }
    set program_menu:index to 0.
}

function get_inputs_rsvp {
    local rsvp_gui is pos_gui_new(440,240).
    local confirm_in is false.
    local cancel_in is false.
    pos_gui_title(rsvp_gui,"Orbital maneuvering: RSVP").
    // Every row uses the same caption and popup widths so the menus line up.
    local target_type_row is pos_gui_row(rsvp_gui,"Target type",140).
    local target_type_menu is pos_gui_popup(target_type_row["row"],list("Body","Vessel"),260).
    local target_row is pos_gui_row(rsvp_gui,"Target",140).
    local target_menu is target_row["row"]:addpopupmenu().
    set target_menu:style:width to 260.
    set target_menu:style:wordwrap to false.
    local nodes_row is pos_gui_row(rsvp_gui,"Nodes",140).
    local nodes_menu is pos_gui_popup(nodes_row["row"],list("both","first"),260).
    local orbit_type_row is pos_gui_row(rsvp_gui,"Final orbit",140).
    local orbit_type_menu is pos_gui_popup(orbit_type_row["row"],list("circular","elliptical","none"),260).
    local orientation_row is pos_gui_row(rsvp_gui,"Orbit direction",140).
    local orientation_menu is pos_gui_popup(orientation_row["row"],list("prograde","retrograde"),260).
    local rsvp_message is pos_gui_message(rsvp_gui).
    local rsvp_buttons is pos_gui_buttons(rsvp_gui,"OK","Cancel").
    local ok_button is rsvp_buttons["primary"].

    // Refill the target list when the target type changes.
    function update_target_options {
        parameter target_type.
        target_menu:clear().
        if target_type = "Body" {
            for body_entry in buildlist("bodies") { target_menu:addoption(body_entry:name). }
        } else {
            list targets in all_vessels.
            for listed_vessel in all_vessels { target_menu:addoption(listed_vessel:name). }
        }
        if target_menu:options:length > 0 {
            set target_menu:index to 0.
            set rsvp_message:text to "".
            set ok_button:enabled to true.
        } else {
            set rsvp_message:text to "No "+target_type:tolower+" is available as a target.".
            set ok_button:enabled to false.
        }
    }
    update_target_options("Body").
    set target_type_menu:onchange to { parameter new_value. update_target_options(new_value). }.
    set ok_button:onclick to { set confirm_in to true. }.
    set rsvp_buttons["secondary"]:onclick to { set cancel_in to true. }.
    rsvp_gui:show().
    wait until confirm_in or cancel_in.
    if cancel_in {
        rsvp_gui:dispose().
        return false.
    }
    set OM_Target to target_menu:value.
    set OM_Target_type to remove_spaces(target_type_menu:value).
    set OM_Nodes to remove_spaces(nodes_menu:value).
    set OM_Orbit_Type to remove_spaces(orbit_type_menu:value).
    set OM_Orbit_Orientation to remove_spaces(orientation_menu:value).
    rsvp_gui:dispose().
    return true.
}

// Returns the chosen command label, or "Cancel".
function get_om_mode {
    local mode_gui is pos_gui_new(460,260).
    local confirm_in is false.
    local cancelled is false.
    pos_gui_title(mode_gui,"Orbital maneuvering").
    pos_gui_note(mode_gui,"Choose a maneuver. The next window asks for its inputs.").
    local mode_row is pos_gui_row(mode_gui,"Maneuver",80).
    local mode_names is list("RSVP","Rendezvous","Execute node").
    for command in pos_om_catalog() { mode_names:add(command["label"]). }
    set mode_gui:skin:popupmenuitem:wordwrap to false.
    local mode_menu is pos_gui_popup(mode_row["row"],mode_names,340).
    local mode_buttons is pos_gui_buttons(mode_gui,"OK","Cancel").
    set mode_buttons["primary"]:onclick to { set confirm_in to true. }.
    set mode_buttons["secondary"]:onclick to { set cancelled to true. }.
    mode_gui:show().
    wait until confirm_in or cancelled.
    local chosen_mode is mode_menu:value.
    if cancelled { set chosen_mode to "Cancel". }
    mode_gui:dispose().
    return chosen_mode.
}

function get_rendezvous_target {
    local rendezvous_gui is pos_gui_new(440,220).
    local confirmed is false.
    local was_cancelled is false.
    pos_gui_title(rendezvous_gui,"Same-body rendezvous").
    local target_row is pos_gui_row(rendezvous_gui,"Vessel",80).
    local target_names is list("None").
    list targets in all_vessels.
    for rendezvous_candidate in all_vessels {
        if rendezvous_candidate <> ship and rendezvous_candidate:body = ship:body {
            target_names:add(rendezvous_candidate:name).
        }
    }
    local target_menu is pos_gui_popup(target_row["row"],target_names,340).
    if target_names:length = 1 { pos_gui_note(rendezvous_gui,"No other vessel is orbiting "+ship:body:name+"."). }
    local rendezvous_buttons is pos_gui_buttons(rendezvous_gui,"Select a vessel first","Cancel").
    local ok_button is rendezvous_buttons["primary"].
    // The primary action stays unavailable until a real vessel is selected.
    set ok_button:enabled to false.
    set target_menu:onchange to {
        parameter selected_vessel_name.
        set ok_button:enabled to selected_vessel_name <> "None".
        set ok_button:text to choose "Plan and execute" if selected_vessel_name <> "None" else "Select a vessel first".
    }.
    set ok_button:onclick to { set confirmed to true. }.
    set rendezvous_buttons["secondary"]:onclick to { set was_cancelled to true. set confirmed to true. }.
    rendezvous_gui:show().
    wait until confirmed.
    local chosen_vessel is target_menu:value.
    rendezvous_gui:dispose().
    if was_cancelled { return "CANCELLED". }
    return chosen_vessel.
}
