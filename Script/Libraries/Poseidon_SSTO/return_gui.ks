// Passive return display. Never select a target, solve a trajectory or command controls.
// Entry retains the five pages and the original fixed 16-slot energy sampler.
//
// One fixed 738x460 page (gui_page.ks). The chart field is 446x312 at (12,36);
// its axes, gauges and range rings are drawn in the artwork, so a redraw only
// moves symbols and rewrites values. Work that is not needed at every redraw
// (the entry samples, the TEAM route and predicted path, the V/SIT reference)
// is kept until its inputs change, and the longer parts run a few steps at a
// time in return_display_work.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/ascent_recovery_gui.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/entry_charts.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_page.ks").

global return_field_x is 12.
global return_field_y is 36.
// Range of the innermost TEAM map ring, km. The rings stand 70 px apart.
global return_ring_km is list(2,3,5,8,12,20,30,50,80,120,200,300,500).

function return_get {
    parameter record, field, fallback.
    if record:haskey(field) { return record[field]. }
    return fallback.
}

// Caption, measured value and command. Rows that share a line belong to
// different pages; return_row_show shows one and hides the other.
function return_row {
    parameter caption, line_index.
    local group is pos_page_group(return_page).
    local line_y is 56+20*line_index.
    local caption_label is pos_page_text(group,472,line_y,50,20,14,"left","caption").
    set caption_label:text to caption.
    local now_label is pos_page_text(group,516,line_y,104,20,14,"right").
    local goal_label is pos_page_text(group,622,line_y,104,20,14,"right","command").
    return lex("caption",caption_label,"now",now_label,"goal",goal_label).
}

// Hides the labels and keeps the row's box: without its 1 px the page's later
// texts and symbols would move up.
function return_row_show {
    parameter field, row_shown.
    for row_label in return_rows[field]:values { set row_label:visible to row_shown. }
}

function return_value {
    parameter field, actual_value, command_value is "--".
    set return_rows[field]["now"]:text to ""+actual_value.
    set return_rows[field]["goal"]:text to ""+command_value.
}

function return_symbol {
    parameter image_name, image_width, image_height.
    return pos_page_sprite(return_page,"Libraries/gui_images/"+image_name+".png",image_width,image_height).
}

function return_symbols {
    parameter image_name, image_size, symbol_count.
    local symbols is list().
    for symbol_index in range(0,symbol_count) { symbols:add(return_symbol(image_name,image_size,image_size)). }
    return symbols.
}

function create_reentry_gui {
    pos_page_window(reentry_gui,750).
    global return_body is reentry_gui:addvlayout().
    pos_page_flat(return_body,738,0).
    global return_page_strip is pos_page_strip(return_body,list("ENTRY","TEAM","FINAL","ROLLOUT"),140).
    global return_team_view is "plan".
    global return_team_view_button is return_page_strip["row"]:addbutton("VERTICAL VIEW").
    pos_page_flat(return_team_view_button,178,24).
    set return_team_view_button:style:fontsize to 12.
    set return_team_view_button:visible to false.
    set return_team_view_button:onclick to {
        if return_team_view = "plan" {
            set return_team_view to "vertical".
            set return_team_view_button:text to "PLAN VIEW".
        } else {
            set return_team_view to "plan".
            set return_team_view_button:text to "VERTICAL VIEW".
        }
        set return_display_state["next_update"] to -1.
    }.
    global return_page is pos_page_new(return_body,738,460,"return").

    // Header. These come first: their flow offset must stay below their height.
    global return_site is pos_page_text(return_page,16,10,200,20).
    global console_titel is pos_page_text(return_page,220,10,298,20,14,"center","caption").
    global console_time is pos_page_text(return_page,522,10,200,20,14,"right").
    set console_titel:text to "SETUP". set console_time:text to "Select a runway".
    global console_mode is "SETUP".
    global return_chart is pos_page_text(return_page,return_field_x,return_field_y,446,312).
    global traj_disp_mainbox is return_chart.

    local actual_heading is pos_page_text(return_page,516,36,104,18,12,"right","caption").
    local command_heading is pos_page_text(return_page,622,36,104,18,12,"right","caption").
    set actual_heading:text to "ACT". set command_heading:text to "CMD".
    global return_title is pos_page_text(return_page,472,202,254,16,12,"left","caption").
    global return_state_label is pos_page_text(return_page,472,218,254,20,15).
    set return_title:text to "RETURN GUIDANCE". set return_state_label:text to "SETUP".
    global return_lower is pos_page_text(return_page,472,242,254,34,13,"left","command").
    global return_upper is pos_page_text(return_page,472,277,254,34,13,"left","command").
    global return_annunciators is lex(
        "gpws",pos_page_text(return_page,472,314,254,16,12),
        "protection",pos_page_text(return_page,472,331,254,16,12)).
    global return_detail is pos_page_text(return_page,56,357,666,34,13).
    set return_detail:text to "Select a landing site and runway above.".
    global return_legend is pos_page_text(return_page,56,391,666,30,12,"left","caption").
    global return_next is pos_page_text(return_page,56,421,560,32,12).
    global return_footer is pos_page_text(return_page,622,429,100,18,12,"right","caption").

    global return_rows is lex().
    for row_place in list(
        list("Altitude","ALT",0),list("Airspeed","SPD",1),list("Vertical speed","VS",2),
        list("AoA","AOA",3),list("Bank","BANK",4),list("Mach","MACH",5),list("Range","RNG",6),
        list("GL / centerline","GL",3),list("GS / glideslope","GS",4),
        list("Runway remaining","RWY",4),list("Est. stop distance","STOP",5)) {
        return_rows:add(row_place[0],return_row(row_place[1],row_place[2])).
    }

    // Symbols, back to front.
    global return_entry_dots is return_symbols("entry_dot_ok",4,16).
    global traj_disp_prediction_path is list().
    for prediction_dot in return_entry_dots { traj_disp_prediction_path:add(prediction_dot["label"]). }
    global return_track_dots is return_symbols("page_dot_trail",2,12).
    global return_path_dots is return_symbols("page_dot_path",2,48).
    global return_reference_dots is return_symbols("page_dot_reference",2,25).
    global return_fix_marks is return_symbols("ascent_target",12,7).
    global return_turn_marks is return_symbols("page_turn",7,3).
    global return_ring_labels is list().
    // Beside the extended centreline; the third ring is only seen in the corners.
    for ring_place in list(list(189,176),list(189,246),list(288,292)) {
        return_ring_labels:add(pos_page_text(return_page,return_field_x+ring_place[0],return_field_y+ring_place[1],60,14,11,"left","caption")).
    }
    global return_scale_labels is list().
    for scale_index in range(0,5) {
        return_scale_labels:add(pos_page_text(return_page,return_field_x+18+96.5*scale_index,return_field_y+270,60,14,11,"center","caption")).
    }
    for scale_index in range(0,5) {
        return_scale_labels:add(pos_page_text(return_page,return_field_x+2,return_field_y+255-59*scale_index,38,14,11,"right","caption")).
    }
    global return_gauge_aoa_cmd is return_symbol("ascent_target",12,12).
    global return_gauge_bank_cmd is return_symbol("ascent_target",12,12).
    global return_gauge_aoa is return_symbol("return_gauge_pointer",12,12).
    global return_gauge_bank is return_symbol("return_gauge_pointer",12,12).
    global return_target_mark is return_symbol("ascent_target",12,12).
    global return_gl_needle is return_symbol("return_gl_needle",3,150).
    global return_gs_needle is return_symbol("return_gs_needle",260,3).
    global return_stop_marker is return_symbol("return_stop_marker",3,44).
    global return_side_bug is return_symbol("poseidon_side",24,6).
    global traj_disp_ssto is return_side_bug["label"].
    global return_runway_bug is return_symbol("ssto_plan/90",32,32).
    global return_plan_bug is return_symbol("ssto_plan/0",32,32).

    global return_display_state is lex("next_update",-1,"mode","","track",list(),
        "track_ut",-1,"track_runway","","stop_sample_ut",-1,"stop_sample_speed",0,"stop_valid",false,
        "stop_deceleration",0,"stop_interval_deceleration",0,"stop_reason","not_on_ground","stop_distance",0,"stop_margin",0,
        "stop_model_valid",false,"stop_model_distance",0,
        "stop_shown_source","none","stop_shown_distance",0,"stop_shown_margin",0,
        "guidance_state","SETUP","cross_track",0,"glideslope_error",0,"runway_remaining",0,
        "angular_valid",false,"gl_angle",0,"gs_angle",0,"row_group","","alert",false,"field","","chart_follow_at",-1).
    // Kept between redraws. "energies" belongs to the entry dots now drawn.
    global return_entry_cache is lex("key","","energies",list(),"passed",0).
    for prediction_dot in return_entry_dots { prediction_dot:add("heat","ok"). }
    // "points" and "levels" are the last finished heat forecast, "trace" is the path being worked on.
    global return_entry_heat is lex("points",list(),"levels",list(),"trace",list(),"trace_key",0,"index",0,
        "new_levels",list(),"forecast",lex()).
    // Bank lines of the charts shown before a plan has picked its own.
    global return_entry_suffix is entry_chart_lines().
    global return_team_map is lex("ring",-1,"metres",1,"slot",0,"oldest",0).
    global return_team_path is lex("stage","idle","key","","next_start",-1,"next_step",-1,
        "fixes",list(),"leg",0,"dot",0,"along",0,"cross",0,"heading",0,"flown",0,
        "length",1,"spacing",150,"speed",0,"closest",0).
    global return_vertical_frame is lex("key","","next_dot",25,"distance",1,"low",0,"high",1).
    return_show_row_group("base").
}

// The big state label is styled once at creation. Only a negative stopping
// margin recolours it, so restore the base colour only after that happened.
function return_state_alert {
    parameter alert_on.
    if return_display_state["alert"] = alert_on { return. }
    set return_display_state["alert"] to alert_on.
    set return_state_label:style:textcolor to pos_gui_colour("live").
    if alert_on { set return_state_label:style:textcolor to pos_gui_colour("warning"). }
}

// Which readout rows each page shows. Rows are re-shown only when the group
// changes, not on every 2 Hz refresh.
function return_show_row_group {
    parameter row_group.
    if return_display_state["row_group"] = row_group { return. }
    set return_display_state["row_group"] to row_group.
    local final_rows is row_group = "final".
    local rollout_rows is row_group = "rollout".
    for field_name in list("AoA","Bank","Mach","Range") { return_row_show(field_name,not (final_rows or rollout_rows)). }
    return_row_show("GL / centerline",final_rows or rollout_rows).
    return_row_show("GS / glideslope",final_rows).
    return_row_show("Runway remaining",rollout_rows).
    return_row_show("Est. stop distance",rollout_rows).
}

// Full-brake stopping distance fitted to logged stops (Landing/StopModel).
// distance is the upper line that 95% of the logged stops stayed inside;
// typical is the middle of the fit.
function return_stop_model {
    parameter stop_model, body_name, ground_speed, craft_mass.
    local result is lex("valid",false,"distance",0,"typical",0).
    if body_name <> stop_model["body"] or craft_mass < stop_model["minimum_mass_t"] or
        craft_mass > stop_model["maximum_mass_t"] or ground_speed < 0 or
        ground_speed > stop_model["maximum_speed_mps"] { return result. }
    set result["valid"] to true.
    local drag_per_mass is stop_model["drag_t_per_m"]/craft_mass.
    set result["typical"] to ln(1+drag_per_mass*ground_speed^2/stop_model["brake_mps2"])/(2*drag_per_mass).
    set result["distance"] to result["typical"]*stop_model["upper_factor"].
    return result.
}

// Pick the distance to show. The longer of the two wins: the log model covers
// the seconds before a deceleration has been measured, and the measured trend
// reads short above about 80 m/s because drag fades as the craft slows. The
// measured trend takes over when this stop is weaker than the logged ones.
function return_stop_select {
    parameter state, stop_estimate, remaining_distance.
    local result is state:copy.
    set result["stop_model_valid"] to stop_estimate["valid"].
    set result["stop_model_distance"] to stop_estimate["distance"].
    set result["stop_shown_source"] to "none".
    set result["stop_shown_distance"] to 0.
    if stop_estimate["valid"] {
        set result["stop_shown_source"] to "log_model".
        set result["stop_shown_distance"] to stop_estimate["distance"].
    }
    if state["stop_valid"] and (state["stop_reason"] = "stopped" or
        state["stop_distance"] > result["stop_shown_distance"] or not stop_estimate["valid"]) {
        set result["stop_shown_source"] to "measured".
        set result["stop_shown_distance"] to state["stop_distance"].
    }
    set result["stop_shown_margin"] to remaining_distance-result["stop_shown_distance"].
    return result.
}

// Measured deceleration extrapolation only, with no fitted friction coefficient.
// Require continuous contact/braking and at least 1 s of speed history. No
// previous estimate survives a bounce, brake release, acceleration or long gap.
function return_stop_observe {
    parameter state, now_ut, ground_speed, on_ground, wheel_braking.
    local result is state:copy.
    set result["stop_valid"] to false.
    set result["stop_reason"] to "collecting_deceleration".
    if not on_ground or not wheel_braking {
        set result["stop_sample_ut"] to -1.
        set result["stop_deceleration"] to 0.
        set result["stop_interval_deceleration"] to 0.
        set result["stop_reason"] to "not_braking".
        if not on_ground { set result["stop_reason"] to "not_on_ground". }
        return result.
    }
    if ground_speed < 1 {
        set result["stop_valid"] to true. set result["stop_distance"] to 0.
        set result["stop_reason"] to "stopped".
        return result.
    }
    local sample_ut is result["stop_sample_ut"].
    if sample_ut < 0 or now_ut-sample_ut > 2.5 or now_ut < sample_ut {
        set result["stop_sample_ut"] to now_ut.
        set result["stop_sample_speed"] to ground_speed.
        set result["stop_deceleration"] to 0.
        set result["stop_interval_deceleration"] to 0.
        return result.
    }
    if ground_speed > result["stop_sample_speed"] {
        set result["stop_sample_ut"] to now_ut.
        set result["stop_sample_speed"] to ground_speed.
        set result["stop_deceleration"] to 0.
        set result["stop_interval_deceleration"] to 0.
        set result["stop_reason"] to "accelerating".
        return result.
    }
    local elapsed_seconds is now_ut-sample_ut.
    if elapsed_seconds < 1 {
        set result["stop_valid"] to result["stop_deceleration"] >= 0.2.
    } else {
        local deceleration is (result["stop_sample_speed"]-ground_speed)/elapsed_seconds.
        set result["stop_sample_ut"] to now_ut.
        set result["stop_sample_speed"] to ground_speed.
        // Use the weaker of two successive measured intervals, not optimistic
        // smoothing. Keep the interval itself for the next comparison: feeding
        // the minimum back held the first weak brake bite for the whole rollout
        // (flight 525 logged 9.46 m/s^2 from 116 m/s down to its stop).
        local previous_interval is result["stop_interval_deceleration"].
        set result["stop_interval_deceleration"] to deceleration.
        if previous_interval >= 0.2 { set deceleration to min(deceleration,previous_interval). }
        set result["stop_deceleration"] to deceleration.
        set result["stop_valid"] to deceleration >= 0.2.
    }
    if result["stop_valid"] {
        set result["stop_distance"] to ground_speed*ground_speed/(2*result["stop_deceleration"]).
        set result["stop_reason"] to "measured_deceleration".
    } else { set result["stop_reason"] to "insufficient_deceleration". }
    return result.
}

// Page bounds are identical to the existing five entry displays.
function return_entry_page {
    parameter display_mode.
    local pages is list(
        list(entry_nominal_traj1_energy_min,entry_nominal_traj1_energy_max,entry_nominal_traj1_range_min,entry_nominal_traj1_range_max),
        list(entry_nominal_traj2_energy_min,entry_nominal_traj2_energy_max,entry_nominal_traj2_range_min,entry_nominal_traj2_range_max),
        list(entry_nominal_traj3_energy_min,entry_nominal_traj3_energy_max,entry_nominal_traj3_range_min,entry_nominal_traj3_range_max),
        list(entry_nominal_traj4_energy_min,entry_nominal_traj4_energy_max,entry_nominal_traj4_range_min,entry_nominal_traj4_range_max),
        list(entry_nominal_traj5_energy_min,entry_nominal_traj5_energy_max,entry_nominal_traj5_range_min,entry_nominal_traj5_range_max)).
    for page_index in range(0,5) {
        if display_mode = "TRAJ "+(page_index+1)+" V/SIT" {
            // Nominal bounds and catalog PNGs are Kerbin axes. Do not map
            // another body's energy and range onto them.
            if not entry_charts_available() {
                return entry_chart_unloaded_page(page_index+1).
            }
            if defined entry_chart_selection and entry_chart_selection["ready"] {
                return entry_chart_selection["pages"][page_index].
            }
            return lex("number",page_index+1,"energy_min",pages[page_index][0],"energy_max",pages[page_index][1],
                "range_min",pages[page_index][2],"range_max",pages[page_index][3]).
        }
    }
    return lex("number",0).
}

// The autopilot's bank command has the opposite sign to roll_for(). Show the
// command in the measured sense, so a followed command reads the same.
function return_bank_command {
    return -dap["aoa"]["target_bank"].
}

// Change the chart field's artwork. The symbols of another page go with it.
function return_show_field {
    parameter image_name.
    if return_display_state["field"] = image_name { return. }
    // Another chart of the entry catalogue has the same symbols.
    local same_page is image_name:contains("_entry_") and return_display_state["field"]:contains("_entry_").
    if image_name:contains("entry_charts") and return_display_state["field"]:contains("entry_charts") { set same_page to true. }
    set return_display_state["field"] to image_name.
    if image_name:contains("/") { set return_chart:style:bg to image_name. }
    else if image_name = "none" { set return_chart:style:bg to "". }
    else { set return_chart:style:bg to "Libraries/gui_images/"+image_name+".png". }
    if not same_page {
        pos_page_hide_all(return_page).
        set return_entry_cache["key"] to "".
        set return_entry_heat["trace"] to list().
        set return_team_map["ring"] to -1.
        set return_team_path["stage"] to "idle". set return_team_path["key"] to "".
        set return_vertical_frame["key"] to "".
        for text_label in return_ring_labels { set text_label:text to "". }
        for text_label in return_scale_labels { set text_label:text to "". }
    }
    if image_name:contains("entry") { set return_side_bug["label"]:image to "Libraries/gui_images/poseidon_side.png". }
    if image_name = "page_team_vertical" { set return_side_bug["label"]:image to "Libraries/gui_images/poseidon_side_right.png". }
}

// Green squares are commands; amber triangles are measured values. The
// pointer's tip is its left edge, so its centre stands 6 px right of the line.
function return_update_entry_gauges {
    parameter inputs.
    local gauge_bottom is return_field_y+262.
    pos_page_move(return_gauge_aoa,return_field_x+46,gauge_bottom-3.7*max(0,min(60,return_get(inputs,"aoa",0)))).
    pos_page_move(return_gauge_bank,return_field_x+112,gauge_bottom-111*(max(-90,min(90,return_get(inputs,"roll",0)))+90)/90).
    if defined dap {
        pos_page_move(return_gauge_aoa_cmd,return_field_x+40,gauge_bottom-3.7*max(0,min(60,dap["aoa"]["target_aoa"]))).
        pos_page_move(return_gauge_bank_cmd,return_field_x+106,gauge_bottom-111*(max(-90,min(90,return_bank_command()))+90)/90).
    }
}

// Page pixels of the entry chart's plot: 172..434 by 26..262 in the field.
function return_entry_xy {
    parameter energy_height, range_m, page.
    return lex("x",return_field_x+172+262*(energy_height-page["energy_min"])/(page["energy_max"]-page["energy_min"]),
        "y",return_field_y+262-236*(range_m-page["range_min"])/(page["range_max"]-page["range_min"])).
}

// The prediction is solved every few seconds. Sample it once per solution and
// page; between solutions only drop the dots the vehicle has passed.
function return_entry_path {
    parameter inputs, page, energy_height, path_valid.
    local path_key is "none".
    local path_points is list().
    if path_valid {
        set path_points to return_get(inputs,"prediction_path",list()).
        if path_points:length > 1 {
            local first_point is path_points[0].
            set path_key to page["number"]+":"+page["energy_min"]+":"+page["range_min"]+":"+path_points:length+":"+
                first_point["energy"]+":"+first_point["range"]+":"+path_points[path_points:length-1]["range"].
        }
    }
    if path_key <> return_entry_cache["key"] {
        set return_entry_cache["key"] to path_key.
        local energies is list().
        if path_key <> "none" {
            for sample_point in reentry_vsit_display_points(path_points,page["energy_min"],page["energy_max"],
                page["range_min"],page["range_max"],path_points[0]["energy"]) {
                local point_xy is return_entry_xy(sample_point["energy"],sample_point["range"],page).
                pos_page_move(return_entry_dots[energies:length],point_xy["x"],point_xy["y"]).
                energies:add(sample_point["energy"]).
            }
        }
        for dot_index in range(energies:length,16) { pos_page_hide(return_entry_dots[dot_index]). }
        set return_entry_cache["energies"] to energies.
        set return_entry_cache["passed"] to 0.
        if path_valid { return_entry_heat_start(return_get(inputs,"prediction_trace",list())). }
        else { set return_entry_heat["levels"] to list(). set return_entry_heat["trace"] to list(). }
        return_entry_heat_paint().
    }
    local energies is return_entry_cache["energies"].
    until return_entry_cache["passed"] >= energies:length or
        energies[return_entry_cache["passed"]] <= energy_height {
        pos_page_hide(return_entry_dots[return_entry_cache["passed"]]).
        set return_entry_cache["passed"] to return_entry_cache["passed"]+1.
    }
}

// The heat of the dots. One sample of the predicted path at a time, between the paints: the 16 steps of a forecast
// take a fifth of a second of the processor. Until it is done, the dots keep the colours of the last one.
function return_entry_heat_start {
    parameter trace.
    if trace:length < 2 { return. }
    local trace_key is trace[0]["energy"]+trace[trace:length-1]["range"].
    if trace_key = return_entry_heat["trace_key"] and return_entry_heat["trace"]:length > 0 { return. }
    set return_entry_heat["trace_key"] to trace_key.
    set return_entry_heat["trace"] to trace.
    set return_entry_heat["index"] to 0.
}

function return_entry_heat_step {
    local trace is return_entry_heat["trace"].
    local sample_index is return_entry_heat["index"].
    set return_entry_heat["index"] to sample_index+1.
    if sample_index = 0 {
        // From the temperatures of this moment. Shut airbrakes never lead: leave them out.
        local forecast is heat_forecast_new().
        if forecast["temps"]:haskey("airbrake") { forecast["temps"]:remove("airbrake"). }
        set return_entry_heat["forecast"] to forecast.
        set return_entry_heat["new_levels"] to list(heat_state["level"]).
        return.
    }
    local sample is trace[sample_index].
    heat_forecast_add(return_entry_heat["forecast"],sample["height"],sample["speed"],AVES["EGAOA"](sample["height"]),
        max(0.1,sample["time"]-trace[sample_index-1]["time"])).
    return_entry_heat["new_levels"]:add(return_entry_heat["forecast"]["level"]).
    if sample_index < trace:length-1 { return. }
    set return_entry_heat["points"] to trace.
    set return_entry_heat["levels"] to return_entry_heat["new_levels"].
    return_entry_heat_paint().
    flight_log_entry_heat_path(return_entry_heat["forecast"]).
}

// Colour the dots still ahead. Both lists run down in energy, so one pass is enough.
function return_entry_heat_paint {
    local points is return_entry_heat["points"].
    local levels is return_entry_heat["levels"].
    local energies is return_entry_cache["energies"].
    local cursor is 1.
    for dot_index in range(return_entry_cache["passed"],energies:length) {
        local heat_name is "ok".
        if levels:length > 1 {
            local dot_energy is energies[dot_index].
            until cursor >= levels:length-1 or points[cursor]["energy"] <= dot_energy { set cursor to cursor+1. }
            local energy_above is points[cursor-1]["energy"].
            local fraction is max(0,min(1,(energy_above-dot_energy)/max(1,energy_above-points[cursor]["energy"]))).
            local level is levels[cursor-1]+(levels[cursor]-levels[cursor-1])*fraction.
            if level >= heat_config["warn"] { set heat_name to "hot". }
            else if level >= heat_config["watch"] { set heat_name to "warm". }
        }
        local prediction_dot is return_entry_dots[dot_index].
        if prediction_dot["heat"] <> heat_name {
            set prediction_dot["heat"] to heat_name.
            set prediction_dot["label"]:image to "Libraries/gui_images/entry_dot_"+heat_name+".png".
        }
    }
}

function return_signed_range {
    parameter residual.
    local sign_text is "+". if residual < 0 { set sign_text to "". }
    return sign_text+round(residual/1000,2)+" km".
}

function return_render_entry {
    parameter inputs, page.
    local chart_loaded is true.
    if page:haskey("loaded") { set chart_loaded to page["loaded"]. }
    if not chart_loaded {
        return_show_field("ascent_panel").
        return_entry_path(inputs,page,0,false).
        pos_page_hide(return_side_bug).
        set return_title:text to "ENTRY GUIDANCE".
        set return_state_label:text to "NO BODY CHART".
        set return_detail:text to "No body chart is loaded".
        set return_lower:text to "LOWER BANK --". set return_upper:text to "UPPER BANK --".
        set return_legend:text to "No body chart is loaded".
        set return_next:text to "NEXT: TEAM interface / "+inputs["mode"].
        return.
    }
    if page:haskey("image") { return_show_field(page["image"]). }
    else { return_show_field("return_entry_"+page["number"]+return_entry_suffix). }
    set return_title:text to "ENTRY GUIDANCE".
    set return_state_label:text to "PLANNING / WAITING".
    set return_detail:text to "Waiting for a converged entry plan".
    set return_lower:text to "LOWER BANK --". set return_upper:text to "UPPER BANK --".
    local basic_mode is false.
    if defined basice_reentry_guidance { set basic_mode to basice_reentry_guidance. }
    if basic_mode {
        set return_state_label:text to "BASIC FALLBACK".
        set return_detail:text to "Basic guidance active / predictive candidates unavailable".
    } else if defined entry_traj and entry_traj:haskey("converged") and entry_traj["converged"] {
        set return_state_label:text to "CONVERGED / PREDICTIVE".
        set return_detail:text to "Plan converged / waiting for predictive update".
        if defined entry_predictive_frozen and entry_predictive_frozen {
            set return_state_label:text to "PREDICTIVE / BANK HELD".
            set return_detail:text to "Low sensitivity / last candidate snapshot / bank update frozen".
        } else if defined entry_predictive_valid and entry_predictive_valid {
            set return_detail:text to "Predictive update valid / signed range error to TEAM target".
        }
        if defined entry_predictive_next_update and entry_predictive_next_update > 0 and
           (entry_predictive_valid or entry_predictive_frozen) {
            set return_lower:text to "LOWER BANK "+round(entry_predictive_lower_bank,1)+" deg"+char(10)+
                return_signed_range(entry_predictive_lower_range_error).
            set return_upper:text to "UPPER BANK "+round(entry_predictive_upper_bank,1)+" deg"+char(10)+
                return_signed_range(entry_predictive_upper_range_error).
        }
    }
    local energy_height is entry_nominal_energy_height(inputs["alt"],inputs["spd"]).
    return_entry_path(inputs,page,energy_height,return_get(inputs,"prediction_path_valid",false) and not basic_mode).
    local off_scale is energy_height < page["energy_min"] or energy_height > page["energy_max"] or
        inputs["range_remaining"] < page["range_min"] or inputs["range_remaining"] > page["range_max"].
    if not off_scale {
        local vehicle_xy is return_entry_xy(energy_height,inputs["range_remaining"],page).
        // The bug is 24 px wide; the plot leaves room for half of it at either end.
        pos_page_move(return_side_bug,vehicle_xy["x"],vehicle_xy["y"]).
    } else { pos_page_hide(return_side_bug). }
    local lines_name is "Eastbound".
    if return_display_state["field"]:contains("_polar") { set lines_name to "Polar". }
    else if return_display_state["field"]:contains("_west") { set lines_name to "Westbound". }
    if return_display_state["field"]:contains("_high") { set lines_name to lines_name+" high-orbit". }
    set lines_name to lines_name+" bank lines".
    if page["energy_min"] < 210000 and lines_name:contains("high-orbit") { set lines_name to "High orbit, no bank lines". }
    set return_legend:text to lines_name+" / dots amber above 80 %, red above 90 % of a heat limit".
    if off_scale {
        set return_legend:text to "Vehicle off-scale / "+round(energy_height/1000,1)+" km energy height / "+
            round(inputs["range_remaining"]/1000,1)+" km to TEAM".
        if defined entry_chart_selection and time:seconds >= return_display_state["chart_follow_at"] {
            set return_display_state["chart_follow_at"] to time:seconds+10.
            if entry_chart_follow(entry_chart_selection,page["number"]-1,energy_height,inputs["range_remaining"]) {
                flight_log_entry_charts(entry_chart_selection["pages"]).
            }
        }
    } else if page:haskey("fits") and not page["fits"] {
        set return_legend:text to "Chart catalog exceeded / vehicle or prediction may be off-scale".
    }
    set return_next:text to "NEXT: TEAM interface / "+inputs["mode"].
    // No nominal-deviation number: this average is neither a command nor a safety envelope.
}

// A position in the runway frame: metres along the landing direction and
// right of it, seen from the threshold.
function return_runway_frame {
    parameter position.
    return ascent_recovery_xy(calcdistance_m(runway_start,position),heading_between(runway_start,position),runway_heading).
}

// Course on the runway-up map, degrees clockwise from up.
// Take it from two points on the map: near a pole the compass course at the
// vehicle and the runway heading are measured from different norths.
function return_map_course {
    parameter here_xy is return_runway_frame(ship:geoposition).
    local ahead_xy is return_runway_frame(get_geoposition_along_heading(ship:geoposition,compass_for_prograde(),200)).
    return mod(arctan2(ahead_xy["cross"]-here_xy["cross"],ahead_xy["along"]-here_xy["along"])+360,360).
}

// Draw a symbol on the TEAM map, or hide it when it is off the map. The
// runway stands at (185,120) of the field; both axes have the same scale.
function return_map_place {
    parameter sprite, along, cross, edge is 4.
    local map_x is 185+cross/return_team_map["metres"].
    local map_y is 120-along/return_team_map["metres"].
    if map_x < edge or map_x > 370-edge or map_y < edge or map_y > 312-edge {
        pos_page_hide(sprite).
        return false.
    }
    pos_page_move(sprite,return_field_x+map_x,return_field_y+map_y).
    return true.
}

// The smallest map that holds the vehicle and the route. A smaller one must
// leave 15% of room, so the scale does not flip back and forth.
function return_map_scale {
    parameter points.
    local needed is 0.
    for map_point in points {
        set needed to max(needed,abs(map_point["cross"])/165).
        set needed to max(needed,max(map_point["along"]/104,-map_point["along"]/176)).
    }
    local ring_index is 0.
    until ring_index >= return_ring_km:length-1 or return_ring_km[ring_index]*1000/70 >= needed {
        set ring_index to ring_index+1.
    }
    local ring_now is return_team_map["ring"].
    if ring_index = ring_now { return. }
    if ring_now > ring_index and return_ring_km[ring_index]*1000/70 < needed*1.15 {
        if ring_index+1 = ring_now { return. }
        set ring_index to ring_index+1.
    }
    set return_team_map["ring"] to ring_index.
    set return_team_map["metres"] to return_ring_km[ring_index]*1000/70.
    for label_index in range(0,3) {
        set return_ring_labels[label_index]:text to ""+return_ring_km[ring_index]*(label_index+1).
    }
    // The path is drawn again on the new scale by its next steps.
    for path_dot in return_path_dots { pos_page_hide(path_dot). }
    local track_samples is return_display_state["track"].
    for dot_index in range(0,track_samples:length) {
        return_map_place(return_track_dots[dot_index],track_samples[dot_index]["along"],track_samples[dot_index]["cross"]).
    }
}

// Put the remaining fixes on the map and start a new predicted path from here.
function return_path_start {
    parameter here_xy, map_course.
    local plan_state is return_team_path.
    local fixes is list().
    for route_position in reentry_lsit_terminal_path() { fixes:add(return_runway_frame(route_position)). }
    local map_points is fixes:copy.
    map_points:add(here_xy).
    return_map_scale(map_points).
    // The last point is the threshold, which the artwork shows as the runway.
    for mark_index in range(0,return_fix_marks:length) {
        if mark_index < fixes:length-1 {
            return_map_place(return_fix_marks[mark_index],fixes[mark_index]["along"],fixes[mark_index]["cross"],7).
        } else { pos_page_hide(return_fix_marks[mark_index]). }
    }
    local path_length is 0.
    local last_xy is here_xy.
    for fix_xy in fixes {
        set path_length to path_length+sqrt((fix_xy["along"]-last_xy["along"])^2+(fix_xy["cross"]-last_xy["cross"])^2).
        set last_xy to fix_xy.
    }
    set plan_state["fixes"] to fixes.
    set plan_state["leg"] to 0. set plan_state["dot"] to 0.
    set plan_state["along"] to here_xy["along"]. set plan_state["cross"] to here_xy["cross"].
    set plan_state["heading"] to map_course.
    set plan_state["speed"] to max(60,ship:groundspeed).
    set plan_state["flown"] to 0.
    set plan_state["length"] to max(1,path_length).
    set plan_state["spacing"] to max(150,path_length/34).
    set plan_state["closest"] to 1e9.
    set plan_state["key"] to return_path_key().
    set plan_state["next_start"] to time:seconds+8.
    set plan_state["stage"] to "fly".
}

// Changes when guidance picks another leg or moves a fix.
function return_path_key {
    return terminal_route["phase"]+terminal_route["hold_index"]+":"+terminal_route["downwind_fix"]:lat+":"+
        terminal_route["base_fix"]:lat+":"+terminal_route["final_fix"]:lat.
}

// Fly a few steps of the predicted ground track. It uses the route's own
// rules: a fix counts as reached at the guidance's capture distances, bank
// follows its heading-error law, and past the final fix it steers for a point
// ahead on the extended centreline. The speed falls evenly to the approach
// speed. No wind, no energy S-turns: it shows where the route leads, and
// guidance never reads it.
function return_path_steps {
    parameter step_count.
    local plan_state is return_team_path.
    local route_config is AVES["TerminalRoute"].
    local capture_config is route_config["Geometry"].
    local fixes is plan_state["fixes"].
    local final_leg is fixes:length-1.
    local approach_speed is route_config["target_speed"].
    local along is plan_state["along"]. local cross is plan_state["cross"].
    local map_heading is plan_state["heading"]. local flown is plan_state["flown"].
    local dot_index is plan_state["dot"].
    until step_count <= 0 or plan_state["stage"] <> "fly" {
        set step_count to step_count-1.
        local aim_along is 0. local aim_cross is 0.
        if plan_state["leg"] < final_leg {
            local fix_xy is fixes[plan_state["leg"]].
            set aim_along to fix_xy["along"]. set aim_cross to fix_xy["cross"].
        } else { set aim_along to min(0,along+max(500,min(route_config["final_lead_max"],-along*0.5))). }
        local gap_along is aim_along-along. local gap_cross is aim_cross-cross.
        local gap is sqrt(gap_along^2+gap_cross^2).
        if plan_state["leg"] < final_leg {
            set plan_state["closest"] to min(plan_state["closest"],gap).
            if gap < capture_config["waypoint_capture_distance"] or
               (plan_state["closest"] < capture_config["overshoot_eligible_distance"] and
                gap > plan_state["closest"]+capture_config["waypoint_overshoot_distance"]) {
                set plan_state["leg"] to plan_state["leg"]+1.
                set plan_state["closest"] to 1e9.
            }
        }
        local heading_error is mod(arctan2(gap_cross,gap_along)-map_heading+900,360)-180.
        local path_speed is approach_speed+(plan_state["speed"]-approach_speed)*max(0,1-flown/plan_state["length"]).
        local bank is route_config["bank_max"]*min(1,abs(heading_error)/route_config["bank_full_error"]).
        local turn_radius is path_speed^2/(9.81*max(0.02,tan(bank))).
        local step_length is plan_state["spacing"].
        if abs(heading_error) > 8 { set step_length to max(150,min(step_length,turn_radius*0.4)). }
        local turn_angle is min(abs(heading_error),step_length/turn_radius*constant:radtodeg).
        if heading_error < 0 { set turn_angle to -turn_angle. }
        set along to along+step_length*cos(map_heading+turn_angle/2).
        set cross to cross+step_length*sin(map_heading+turn_angle/2).
        set map_heading to map_heading+turn_angle.
        set flown to flown+step_length.
        if plan_state["leg"] >= final_leg and along > -300 and abs(cross) < 2000 { set plan_state["stage"] to "clear". }
        else {
            return_map_place(return_path_dots[dot_index],along,cross).
            set dot_index to dot_index+1.
            if dot_index >= return_path_dots:length { set plan_state["stage"] to "idle". }
        }
    }
    set plan_state["along"] to along. set plan_state["cross"] to cross.
    set plan_state["heading"] to map_heading. set plan_state["flown"] to flown.
    set plan_state["dot"] to dot_index.
    if plan_state["stage"] = "clear" {
        for spare_index in range(dot_index,return_path_dots:length) { pos_page_hide(return_path_dots[spare_index]). }
        set plan_state["stage"] to "idle".
    }
}

// The unfinished part of the TEAM pictures, a small piece per call and at most
// five a second. The guidance loop calls this in passes that do not redraw.
function return_display_work {
    if not (defined return_team_path) or time:seconds < return_team_path["next_step"] { return. }
    if return_display_state["field"] = "page_team_plan" and return_team_path["stage"] = "fly" {
        set return_team_path["next_step"] to time:seconds+0.2.
        return_path_steps(3).
    } else if return_display_state["field"] = "page_team_vertical" and return_vertical_frame["next_dot"] < 25 {
        set return_team_path["next_step"] to time:seconds+0.2.
        return_vertical_reference(5).
    } else if return_entry_heat["index"] < return_entry_heat["trace"]:length {
        set return_team_path["next_step"] to time:seconds+0.2.
        return_entry_heat_step().
    }
}

// Where the present bank and speed lead in 20, 40 and 60 s.
function return_turn_marks_place {
    parameter here_xy, map_course, bank_angle.
    local ground_speed is max(1,ship:groundspeed).
    local turn_rate is 9.81*tan(max(-70,min(70,bank_angle)))/ground_speed*constant:radtodeg.
    for mark_index in range(0,3) {
        local turn_angle is turn_rate*20*(mark_index+1).
        if abs(turn_angle) > 270 { pos_page_hide(return_turn_marks[mark_index]). }
        else {
            // Chord of the arc: its length and its mean course.
            local chord is ground_speed*20*(mark_index+1).
            if abs(turn_angle) > 1 { set chord to chord*sin(turn_angle/2)/(turn_angle/2*constant:degtorad). }
            local chord_course is map_course+turn_angle/2.
            return_map_place(return_turn_marks[mark_index],here_xy["along"]+chord*cos(chord_course),
                here_xy["cross"]+chord*sin(chord_course)).
        }
    }
}

function return_render_team {
    parameter inputs.
    set return_title:text to "TERMINAL GUIDANCE".
    set return_state_label:text to Location+" RWY "+runway_nr.
    local route_phase is return_get(terminal_route,"phase","waiting").
    local detail_text is "TEAM / "+route_phase.
    local debug_live is false.
    if defined terminal_route_debug {
        set debug_live to return_get(terminal_route_debug,"active",false) and
            return_get(terminal_route_debug,"phase","") = route_phase.
    }
    local energy_live is false.
    if debug_live {
        if terminal_route_debug:haskey("target_altitude") {
            return_value("Altitude",round(inputs["alt"])+" m ASL",round(terminal_route_debug["target_altitude"])+" m ASL").
        }
        if terminal_route_debug:haskey("desired_vertical_speed") {
            return_value("Vertical speed",round(ship:verticalspeed,1)+" m/s",
                round(terminal_route_debug["desired_vertical_speed"],1)+" m/s").
        }
        if terminal_route_debug:haskey("remaining_distance") {
            return_value("Range",round(terminal_route_debug["remaining_distance"]/1000,1)+" km").
        }
        if terminal_route_debug:haskey("energy_margin") {
            set energy_live to true.
            local margin_height is terminal_route_debug["energy_margin"].
            local margin_sign is "".
            if margin_height > 0 { set margin_sign to "+". }
            set detail_text to detail_text+" / ENERGY "+margin_sign+round(margin_height)+" m".
            set return_team_map["slot"] to 155-115*max(-1,min(1,margin_height/2000)).
        }
    }
    set return_detail:text to detail_text.
    set return_next:text to "NEXT: Final intercept / GL and GS capture".
    if return_team_view = "vertical" {
        return_show_field("page_team_vertical").
        return_render_team_vertical(inputs,debug_live).
        return.
    }
    return_show_field("page_team_plan").
    if energy_live { pos_page_move(return_gauge_aoa,return_field_x+414,return_field_y+return_team_map["slot"]). }
    else { pos_page_hide(return_gauge_aoa). }
    // A sample is projected once when recorded, not once per display refresh.
    // A changed runway invalidates the frame and therefore the stored trail.
    local runway_frame is ""+runway_start:lat+":"+runway_start:lng+":"+runway_heading.
    if runway_frame <> return_display_state["track_runway"] {
        set return_display_state["track"] to list().
        set return_display_state["track_ut"] to -1.
        set return_display_state["track_runway"] to runway_frame.
        set return_team_path["key"] to "".
        for track_dot in return_track_dots { pos_page_hide(track_dot). }
    }
    local here_xy is return_runway_frame(ship:geoposition).
    local map_course is return_map_course(here_xy).
    // The route and its predicted path: again every 8 s, at a changed route,
    // and when the vehicle leaves the map. return_display_work finishes them.
    if return_team_path["key"] <> return_path_key() or
       (return_team_path["stage"] = "idle" and time:seconds >= return_team_path["next_start"]) {
        return_path_start(here_xy,map_course).
    }
    local vehicle_shown is return_map_place(return_plan_bug,here_xy["along"],here_xy["cross"],16).
    if not vehicle_shown { set return_team_path["next_start"] to -1. }
    set return_plan_bug["label"]:image to "Libraries/gui_images/ssto_plan/"+mod(round(map_course),360)+".png".
    return_turn_marks_place(here_xy,map_course,return_get(inputs,"roll",0)).
    if time:seconds-return_display_state["track_ut"] >= 5 {
        set return_display_state["track_ut"] to time:seconds.
        local track_samples is return_display_state["track"].
        if track_samples:length < return_track_dots:length {
            return_map_place(return_track_dots[track_samples:length],here_xy["along"],here_xy["cross"]).
            track_samples:add(here_xy).
            set return_team_map["oldest"] to 0.
        } else {
            // Overwrite the oldest sample and its dot; the others stay put.
            local oldest_index is return_team_map["oldest"].
            set track_samples[oldest_index] to here_xy.
            return_map_place(return_track_dots[oldest_index],here_xy["along"],here_xy["cross"]).
            set return_team_map["oldest"] to mod(oldest_index+1,track_samples:length).
        }
    }
    set return_legend:text to "Runway up / rings in km / white dots predicted path / circles 20 40 60 s".
}

// Page pixels of the V/SIT plot: 48..434 by 26..262 in the field.
function return_vertical_place {
    parameter sprite, distance_left, runway_height.
    local frame is return_vertical_frame.
    local plot_x is 434-386*distance_left/frame["distance"].
    local plot_y is 262-236*(runway_height-frame["low"])/(frame["high"]-frame["low"]).
    if plot_x < 48 or plot_x > 434 or plot_y < 20 or plot_y > 264 { pos_page_hide(sprite). return. }
    pos_page_move(sprite,return_field_x+plot_x,return_field_y+plot_y).
}

function return_vertical_reference {
    parameter dot_count.
    local frame is return_vertical_frame.
    local first_dot is frame["next_dot"].
    set frame["next_dot"] to min(25,first_dot+dot_count).
    for dot_index in range(first_dot,frame["next_dot"]) {
        local reference_distance is dot_index/24*frame["distance"].
        return_vertical_place(return_reference_dots[dot_index],reference_distance,
            calculate_glideslope_alt(reference_distance)-runway_altitude).
    }
}

// Compare the measured and commanded altitudes at the same route distance.
// The dots sample POS's geometric profile, which can differ from the live
// target due to phase-specific descent limits and the energy plan.
function return_render_team_vertical {
    parameter inputs, debug_live.
    if not debug_live or not terminal_route_debug:haskey("remaining_distance") or
       not terminal_route_debug:haskey("target_altitude") {
        set return_legend:text to "Waiting for current route distance and vertical guidance".
        pos_page_hide(return_side_bug). pos_page_hide(return_target_mark).
        for turn_mark in return_turn_marks { pos_page_hide(turn_mark). }
        return.
    }
    local distance_left is max(0,terminal_route_debug["remaining_distance"]).
    local height_now is inputs["alt"]-runway_altitude.
    local height_target is terminal_route_debug["target_altitude"]-runway_altitude.
    local distance_max is max(20000,ceiling(distance_left/20000)*20000).
    local height_min is min(0,floor(min(height_now,height_target)/2000)*2000).
    // 5% of room keeps the vehicle clear of the axis title.
    local height_max is max(2000,ceiling(max(height_now,height_target)*1.05/2000)*2000).
    local frame is return_vertical_frame.
    local frame_key is distance_max+":"+height_min+":"+height_max.
    if frame_key <> frame["key"] {
        set frame["key"] to frame_key.
        set frame["distance"] to distance_max. set frame["low"] to height_min. set frame["high"] to height_max.
        set frame["next_dot"] to 0.
        for scale_index in range(0,5) {
            set return_scale_labels[scale_index]:text to ""+round(distance_max/1000*(1-scale_index/4),1).
            set return_scale_labels[5+scale_index]:text to ""+round((height_min+(height_max-height_min)*scale_index/4)/1000,1).
        }
        return_vertical_reference(6).
    }
    return_vertical_place(return_target_mark,distance_left,height_target).
    return_vertical_place(return_side_bug,distance_left,height_now).
    // The present descent, held for 20, 40 and 60 s.
    for mark_index in range(0,3) {
        local ahead_seconds is 20*(mark_index+1).
        return_vertical_place(return_turn_marks[mark_index],distance_left-ship:groundspeed*ahead_seconds,
            height_now+ship:verticalspeed*ahead_seconds).
    }
    set return_legend:text to "Square commanded / green dots profile / circles 20 40 60 s ahead / "+
        round(distance_left/1000,1)+" km to go".
}

// Angular AIRCRAFT deviation, not fly-to commands. kOS trig uses degrees.
// GS compares elevation angles to the current profile point; this preserves
// the steep/preflare/shallow profile rather than assuming a fixed 3deg slope.
function return_final_needles {
    parameter cross_track, along_track, horizontal_range, height_above_runway, reference_height.
    local result is lex("valid",false,"gl_angle",0,"gs_angle",0,"gl_x",320,"gs_y",140).
    // There is no forward approach reference at or beyond the threshold.
    if along_track <= 0 or horizontal_range <= 0 { return result. }
    local gl_angle is arctan2(-cross_track,along_track).
    local gs_angle is arctan2(height_above_runway,horizontal_range)-
        arctan2(reference_height,horizontal_range).
    set result["valid"] to true.
    set result["gl_angle"] to gl_angle. set result["gs_angle"] to gs_angle.
    set result["gl_x"] to 320+max(-1,min(1,gl_angle/2.5))*150.
    set result["gs_y"] to 140-max(-1,min(1,gs_angle/0.7))*85.
    return result.
}

function return_render_final {
    parameter inputs, geometry.
    set return_title:text to "FINAL APPROACH".
    set return_state_label:text to "GL / GS".
    local reference_altitude is calculate_glideslope_alt(geometry["distance"]).
    local gs_error is inputs["alt"]-reference_altitude.
    set return_display_state["cross_track"] to geometry["cross_track"].
    set return_display_state["glideslope_error"] to gs_error.
    // reentry_lsit_geometry uses outward heading: negative XTK is runway-right.
    local lateral_text is "RIGHT". if geometry["cross_track"] > 0 { set lateral_text to "LEFT". }
    local vertical_text is "HIGH". if gs_error < 0 { set vertical_text to "LOW". }
    set return_detail:text to "GL "+round(abs(geometry["cross_track"]),1)+" m "+lateral_text+
        " / GS "+round(abs(gs_error),1)+" m "+vertical_text.
    return_show_field("page_final").
    local needles is return_final_needles(geometry["cross_track"],geometry["along_track"],geometry["distance"],
        inputs["alt"]-runway_altitude,reference_altitude-runway_altitude).
    set return_display_state["angular_valid"] to needles["valid"].
    set return_display_state["gl_angle"] to needles["gl_angle"].
    set return_display_state["gs_angle"] to needles["gs_angle"].
    if needles["valid"] {
        // The needles' 640x280 logic, centred on the field.
        pos_page_move(return_gl_needle,return_field_x+needles["gl_x"]-97,return_field_y+156).
        pos_page_move(return_gs_needle,return_field_x+223,return_field_y+16+needles["gs_y"]).
        set return_detail:text to return_detail:text+char(10)+"GL "+round(needles["gl_angle"],2)+" deg / GS "+round(needles["gs_angle"],2)+" deg".
    }
    set return_legend:text to "Aircraft angular deviation / GL scale +/-2.5 deg / GS +/-0.7 deg".
    if not needles["valid"] {
        pos_page_hide(return_gl_needle). pos_page_hide(return_gs_needle).
        set return_legend:text to "Threshold passed / angular reference unavailable / metre offsets retained".
    }
    return_value("GL / centerline",round(abs(geometry["cross_track"]),1)+"m "+lateral_text:substring(0,1),"0 m").
    return_value("GS / glideslope",round(abs(gs_error),1)+"m "+vertical_text:substring(0,1),"0 m").
    set return_next:text to "NEXT: Preflare / flare / "+round(geometry["distance"]/1000,2)+" km to threshold".
    // Planned stop from the touchdown target at the present ground speed.
    local landing_config is AVES["Landing"].
    local stop_estimate is return_stop_model(landing_config["StopModel"],ship:body:name,ship:groundspeed,ship:mass).
    if stop_estimate["valid"] {
        local touchdown_remaining is calcdistance_m(runway_start,runway_end)-landing_config["runway_touchdown_distance"].
        set return_next:text to return_next:text+char(10)+"STOP "+round(stop_estimate["distance"])+
            " m after touchdown / "+round(touchdown_remaining-stop_estimate["distance"])+" m margin / log model".
    }
}

function return_render_rollout {
    parameter inputs, geometry.
    local runway_length is calcdistance_m(runway_start,runway_end).
    local remaining_distance is runway_length+geometry["along_track"].
    set return_display_state["cross_track"] to geometry["cross_track"].
    set return_display_state["runway_remaining"] to remaining_distance.
    set return_display_state to return_stop_observe(return_display_state,time:seconds,ship:groundspeed,
        ship:status = "LANDED",brakes).
    set return_display_state["stop_margin"] to remaining_distance-return_display_state["stop_distance"].
    set return_display_state to return_stop_select(return_display_state,return_stop_model(
        AVES["Landing"]["StopModel"],ship:body:name,ship:groundspeed,ship:mass),remaining_distance).
    set return_title:text to "PREDICTED STOPPING MARGIN".
    set return_state_label:text to "-- / UNAVAILABLE".
    set return_detail:text to "Collecting measured ground deceleration / "+return_display_state["stop_reason"].
    return_show_field("page_rollout").
    return_state_alert(return_display_state["stop_shown_source"] <> "none" and return_display_state["stop_shown_margin"] < 0).
    local runway_scale is max(1,runway_length).
    // The strip runs from 36 to 410 px in the field.
    local vehicle_x is 36+min(1.05,max(-0.05,-geometry["along_track"]/runway_scale))*374.
    pos_page_move(return_runway_bug,return_field_x+vehicle_x,return_field_y+146).
    local stop_drawn is false.
    if return_display_state["stop_shown_source"] <> "none" {
        set return_state_label:text to round(return_display_state["stop_shown_margin"])+" m".
        if return_display_state["stop_shown_margin"] >= 0 {
            set return_state_label:text to "+"+round(return_display_state["stop_shown_margin"])+" m".
        }
        set return_detail:text to "Measured deceleration extrapolation / braking must continue".
        if return_display_state["stop_shown_source"] = "log_model" {
            set return_detail:text to "From logged stops / full braking assumed".
            if return_display_state["stop_reason"] = "not_braking" {
                set return_detail:text to "From logged stops / BRAKES ARE OFF".
            }
        }
        local stop_x is vehicle_x+return_display_state["stop_shown_distance"]/runway_scale*374.
        // Out-of-strip predictions stay off the strip; the number retains the full margin.
        if stop_x >= 18 and stop_x <= 428 {
            pos_page_move(return_stop_marker,return_field_x+stop_x,return_field_y+146).
            set stop_drawn to true.
        } else { set return_detail:text to "Predicted stop off strip / full margin shown above". }
    }
    if not stop_drawn { pos_page_hide(return_stop_marker). }
    local side_text is "RIGHT". if geometry["cross_track"] > 0 { set side_text to "LEFT". }
    return_value("GL / centerline",round(abs(geometry["cross_track"]),1)+"m "+side_text:substring(0,1),"0 m").
    set return_rows["Airspeed"]["caption"]:text to "GSPD".
    return_value("Airspeed",round(ship:groundspeed,1)+" m/s","STOP").
    return_value("Runway remaining",round(remaining_distance)+" m","Runway end").
    return_value("Est. stop distance","--","Unavailable").
    if return_display_state["stop_shown_source"] = "measured" {
        return_value("Est. stop distance",round(return_display_state["stop_shown_distance"])+" m","MEASURED").
    }
    if return_display_state["stop_shown_source"] = "log_model" {
        return_value("Est. stop distance",round(return_display_state["stop_shown_distance"])+" m","LOGGED STOPS").
    }
    set return_legend:text to "Aircraft on the runway / light green stop marker / full strip = "+round(runway_length)+" m".
    set return_next:text to "NEXT: Full stop".
}

// The page to paint now, or "" while the current picture is still fresh.
// Callers check this before they collect the inputs of a page.
function return_display_due {
    parameter display_mode.
    if not (defined return_display_state) { return "". }
    if defined step and (step = "TEAM" or step = "landing") and defined terminal_route {
        local route_phase is terminal_route["phase"].
        set display_mode to "L/SIT 1".
        if route_phase = "base" { set display_mode to "L/SIT 2". }
        if route_phase = "final" or step = "landing" {
            // A straight-in arrival can enter final well outside the pattern.
            // Retain TEAM until within the live base waypoint's threshold range.
            local base_range is calcdistance_m(runway_start,terminal_route["base_fix"]).
            local threshold_range is calcdistance_m(runway_start,ship:geoposition).
            if threshold_range <= base_range { set display_mode to "FINAL". }
        }
        if ship:status = "LANDED" or (defined landing_ground_contact_seen and landing_ground_contact_seen) {
            set display_mode to "ROLLOUT".
        }
    }
    // Entry and TEAM plots are relatively expensive in kOS. Update those at
    // 1 Hz; final and rollout keep 2 Hz. Phase changes repaint immediately.
    if time:seconds < return_display_state["next_update"] and display_mode = return_display_state["mode"] { return "". }
    return display_mode.
}

function update_reentry_gui {
    parameter inputs is lex("mode",console_mode,"alt",ship:altitude,"spd",ship:airspeed,
        "range_remaining",0,"aoa",calc_aoa(),"roll",roll_for(),"mach",ADDONS:FAR:mach,"l/d",0).
    parameter display_mode is return_display_due(inputs["mode"]).
    if display_mode = "" { return. }
    if display_mode <> return_display_state["mode"] and
       not ((display_mode = "L/SIT 1" or display_mode = "L/SIT 2") and
            (return_display_state["mode"] = "L/SIT 1" or return_display_state["mode"] = "L/SIT 2")) {
        set return_display_state["track"] to list().
        set return_display_state["track_ut"] to -1.
    }
    set return_display_state["mode"] to display_mode.
    local display_interval is 0.5.
    if display_mode:startswith("TRAJ ") or display_mode:startswith("L/SIT") { set display_interval to 1. }
    set return_display_state["next_update"] to time:seconds+display_interval.
    global reentry_display_active_mode is display_mode.
    set console_titel:text to display_mode.
    set console_time:text to "T+ "+ascent_display_clock(max(0,missiontime)).
    if defined Location and defined runway_nr { set return_site:text to Location+" RWY "+runway_nr. }
    pos_gui_update_annunciators(return_annunciators).
    set return_display_state["angular_valid"] to false.
    local page is return_entry_page(display_mode).
    local is_entry is page["number"] > 0.
    local is_team is (display_mode = "L/SIT 1" or display_mode = "L/SIT 2") and defined terminal_route.
    local page_indicator is "".
    if is_entry { set page_indicator to "ENTRY". }
    if is_team { set page_indicator to "TEAM". }
    if display_mode = "FINAL" { set page_indicator to "FINAL". }
    if display_mode = "ROLLOUT" { set page_indicator to "ROLLOUT". }
    if page_indicator = "" { return_show_field("none"). }
    pos_page_strip_select(return_page_strip,page_indicator).
    set return_team_view_button:visible to is_team.
    if display_mode <> "ROLLOUT" { return_state_alert(false). }
    local row_group is "base".
    if display_mode = "FINAL" { set row_group to "final". }
    if display_mode = "ROLLOUT" { set row_group to "rollout". }
    return_show_row_group(row_group).
    return_value("Altitude",round(inputs["alt"])+" m ASL").
    set return_rows["Airspeed"]["caption"]:text to "SPD".
    return_value("Airspeed",round(inputs["spd"],1)+" m/s").
    return_value("Vertical speed",round(ship:verticalspeed,1)+" m/s").
    return_value("AoA",round(return_get(inputs,"aoa",0),1)+" deg").
    return_value("Bank",round(return_get(inputs,"roll",0),1)+" deg").
    if defined dap {
        return_value("AoA",round(return_get(inputs,"aoa",0),1)+" deg",round(dap["aoa"]["target_aoa"],1)+" deg").
        return_value("Bank",round(return_get(inputs,"roll",0),1)+" deg",round(return_bank_command(),1)+" deg").
    }
    if row_group = "base" {
        return_value("Mach",round(return_get(inputs,"mach",0),2)).
        return_value("Range",round(return_get(inputs,"range_remaining",0)/1000,1)+" km").
    }
    set return_legend:text to "". set return_next:text to "".
    if not is_entry { set return_lower:text to "". set return_upper:text to "". }
    if is_entry { return_render_entry(inputs,page). return_update_entry_gauges(inputs). }
    else if is_team {
        return_render_team(inputs).
    } else if display_mode = "FINAL" or display_mode = "ROLLOUT" {
        local geometry is reentry_lsit_geometry(ship:geoposition).
        if display_mode = "FINAL" { return_render_final(inputs,geometry). }
        else { return_render_rollout(inputs,geometry). }
    } else {
        set return_title:text to "RETURN GUIDANCE".
        set return_state_label:text to display_mode.
        set return_detail:text to "Select target / monitor current flight state".
    }
    if display_mode <> "ROLLOUT" {
        set return_display_state["stop_sample_ut"] to -1.
        set return_display_state["stop_valid"] to false.
        set return_display_state["stop_deceleration"] to 0.
        set return_display_state["stop_interval_deceleration"] to 0.
    }
    set return_display_state["guidance_state"] to return_state_label:text.
    if display_mode = "ROLLOUT" { set return_display_state["guidance_state"] to "ROLLOUT". }
    set return_footer:text to "DAP "+dap["dap_mode"].
}
