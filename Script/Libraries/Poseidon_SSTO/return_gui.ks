// Passive return display. Never select a target, solve a trajectory or command controls.
// Entry retains the five pages and the original fixed 16-slot energy sampler.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/ascent_recovery_gui.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/entry_charts.ks").

function return_get {
    parameter record, field, fallback.
    if record:haskey(field) { return record[field]. }
    return fallback.
}

function return_row {
    parameter parent_box, caption.
    local row_group is parent_box:addhlayout().
    local caption_label is row_group:addlabel(caption).
    if caption = "Vertical speed" { set caption_label:text to "Vert spd". }
    if caption = "GL / centerline" { set caption_label:text to "GL". }
    if caption = "GS / glideslope" { set caption_label:text to "GS". }
    if caption = "Runway remaining" { set caption_label:text to "RWY left". }
    if caption = "Est. stop distance" { set caption_label:text to "Stop dist". }
    local now_label is row_group:addlabel("--").
    local goal_label is row_group:addlabel("--").
    set caption_label:style:width to 72.
    set now_label:style:width to 70.
    set goal_label:style:width to 70.
    ascent_display_label_style(caption_label,10,"left",true).
    ascent_display_label_style(now_label,10,"right").
    ascent_display_label_style(goal_label,10,"right").
    set goal_label:style:textcolor to pos_gui_colour("command").
    return lex("box",row_group,"caption",caption_label,"now",now_label,"goal",goal_label).
}

function return_value {
    parameter field, actual_value, command_value is "--".
    set return_rows[field]["now"]:text to ""+actual_value.
    set return_rows[field]["goal"]:text to ""+command_value.
}

function return_marker {
    parameter parent_box, image_name, marker_size.
    local marker_widget is parent_box:addlabel().
    set marker_widget:image to "Libraries/gui_images/"+image_name+".png".
    set marker_widget:style:width to marker_size.
    set marker_widget:style:height to marker_size.
    set marker_widget:style:hstretch to false. set marker_widget:style:vstretch to false.
    set marker_widget:style:padding:h to 0. set marker_widget:style:padding:v to 0.
    set marker_widget:visible to false.
    return marker_widget.
}

// Widget rectangle placement, including Unity's adjacent-margin MAX rule.
function return_place {
    parameter marker_widget, point_x, point_y, marker_width, marker_height.
    parameter previous_widget, previous_top, previous_height.
    local marker_top is floor(point_y-marker_height/2+0.5).
    local margin_delta is marker_top-previous_top-previous_height.
    set previous_widget:style:margin:bottom to min(0,margin_delta).
    set marker_widget:style:margin:top to margin_delta.
    set marker_widget:style:margin:bottom to 0.
    // All source plots use a 640px coordinate system; the live instrument
    // presents them beside the numerical readouts.
    set marker_widget:style:margin:left to floor(point_x*return_plot_width/640-marker_width/2+0.5).
    set marker_widget:style:margin:right to 0.
    set marker_widget:style:width to marker_width. set marker_widget:style:height to marker_height.
    set marker_widget:visible to true.
    // The next update hides only the markers that were actually shown.
    return_shown_markers:add(marker_widget).
    return marker_top.
}

function create_reentry_gui {
    pos_gui_window_style(reentry_gui,680).
    global return_body is reentry_gui:addvlayout().
    global return_page_strip is pos_gui_page_strip(return_body,list("ENTRY","TEAM","FINAL","ROLLOUT")).
    global return_marked_page is "".
    local phase_row is return_body:addhlayout().
    global console_titel is phase_row:addlabel("SETUP").
    ascent_display_label_style(console_titel,14).
    set console_titel:style:width to 208.
    global console_time is phase_row:addlabel("Select a runway").
    ascent_display_label_style(console_time,12,"right",true).
    set console_time:style:width to 270.
    global return_team_view is "plan".
    global return_team_view_button is phase_row:addbutton("VERTICAL VIEW").
    set return_team_view_button:style:width to 145.
    set return_team_view_button:style:margin:left to 8.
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
    global return_annunciators is pos_gui_annunciators(return_body).
    global console_mode is "SETUP".
    global return_hero is return_body:addvlayout().
    set return_hero:style:bg to "Libraries/gui_images/ascent_panel.png".
    set return_hero:style:padding:h to 8. set return_hero:style:padding:v to 3.
    local return_heading_row is return_hero:addhlayout().
    global return_title is return_heading_row:addlabel("RETURN GUIDANCE").
    global return_state_label is return_heading_row:addlabel("SETUP").
    set return_title:style:width to 300. set return_state_label:style:width to 300.
    global return_detail is return_hero:addlabel("Select a landing site and runway above.").
    ascent_display_label_style(return_title,12,"left",true).
    ascent_display_label_style(return_state_label,13,"right").
    ascent_display_label_style(return_detail,11,"left",true).
    global return_predictions is return_hero:addhlayout().
    global return_lower is return_predictions:addlabel("LOWER BANK --").
    global return_upper is return_predictions:addlabel("UPPER BANK --").
    for prediction_label in list(return_lower,return_upper) {
        set prediction_label:style:width to 300.
        ascent_display_label_style(prediction_label,14,"center").
        set prediction_label:style:textcolor to pos_gui_colour("command").
    }
    local instrument_row is return_body:addhlayout().
    global return_entry_gauges is instrument_row:addvlayout().
    set return_entry_gauges:style:width to 100. set return_entry_gauges:style:height to 280.
    set return_entry_gauges:style:padding:h to 0. set return_entry_gauges:style:padding:v to 0.
    set return_entry_gauges:style:bg to "Libraries/gui_images/return_entry_gauges.png".
    global return_gauge_origin is return_entry_gauges:addlabel("").
    set return_gauge_origin:style:height to 1. set return_gauge_origin:style:width to 1.
    set return_gauge_origin:style:padding:h to 0. set return_gauge_origin:style:padding:v to 0.
    global return_gauge_aoa is return_marker(return_entry_gauges,"ascent_vehicle",12).
    global return_gauge_bank is return_marker(return_entry_gauges,"ascent_vehicle",12).
    global return_gauge_aoa_cmd is return_marker(return_entry_gauges,"ascent_target",12).
    global return_gauge_bank_cmd is return_marker(return_entry_gauges,"ascent_target",12).
    global return_plot_width is 320.
    global return_chart is instrument_row:addvlayout().
    set return_chart:style:width to 320. set return_chart:style:height to 280.
    set return_chart:style:padding:h to 0. set return_chart:style:padding:v to 0.
    global traj_disp_mainbox is return_chart.
    global return_origin is return_chart:addlabel("").
    set return_origin:style:height to 1. set return_origin:style:width to 1.
    set return_origin:style:padding:h to 0. set return_origin:style:padding:v to 0.
    global traj_disp_prediction_origin is return_origin.
    global traj_disp_prediction_path is list().
    for prediction_dot_index in range(0,16) {
        traj_disp_prediction_path:add(return_marker(return_chart,"entry_path_dot",2)).
    }
    global traj_disp_ssto is return_marker(return_chart,"ascent_vehicle",12).
    global return_shown_markers is list().
    global return_spatial_markers is list().
    for spatial_index in range(0,36) {
        return_spatial_markers:add(return_marker(return_chart,"ascent_path_dot",12)).
    }
    global return_gl_needle is return_marker(return_chart,"return_gl_needle",2).
    global return_gs_needle is return_marker(return_chart,"return_gs_needle",2).
    global return_stop_marker is return_marker(return_chart,"return_stop_marker",2).
    local return_readouts is instrument_row:addvlayout().
    set return_readouts:style:width to 212.
    global return_columns is return_row(return_readouts,"FLIGHT").
    set return_columns["now"]:text to "NOW". set return_columns["goal"]:text to "COMMAND / REF".
    ascent_display_label_style(return_columns["now"],10,"right",true).
    ascent_display_label_style(return_columns["goal"],10,"right",true).
    set return_columns["goal"]:text to "CMD / REF".
    global return_rows is lex().
    for row_name in list("Altitude","Airspeed","Vertical speed","AoA","Bank","GL / centerline","GS / glideslope","Runway remaining","Est. stop distance") {
        return_rows:add(row_name,return_row(return_readouts,row_name)).
    }
    global return_legend is return_body:addlabel("").
    ascent_display_label_style(return_legend,11,"left",true).
    global return_next is return_body:addlabel("").
    global return_footer is return_body:addlabel("").
    ascent_display_label_style(return_next,13).
    ascent_display_label_style(return_footer,11,"left",true).
    global return_display_state is lex("next_update",-1,"mode","","track",list(),
        "track_ut",-1,"track_runway","","stop_sample_ut",-1,"stop_sample_speed",0,"stop_valid",false,
        "stop_deceleration",0,"stop_interval_deceleration",0,"stop_reason","not_on_ground","stop_distance",0,"stop_margin",0,
        "stop_model_valid",false,"stop_model_distance",0,
        "stop_shown_source","none","stop_shown_distance",0,"stop_shown_margin",0,
        "guidance_state","SETUP","cross_track",0,"glideslope_error",0,"runway_remaining",0,
        "angular_valid",false,"gl_angle",0,"gs_angle",0,"row_group","","alert",false).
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
    for field_name in list("AoA","Bank") { set return_rows[field_name]["box"]:visible to not (final_rows or rollout_rows). }
    set return_rows["GL / centerline"]["box"]:visible to final_rows or rollout_rows.
    set return_rows["GS / glideslope"]["box"]:visible to final_rows.
    set return_rows["Runway remaining"]["box"]:visible to rollout_rows.
    set return_rows["Est. stop distance"]["box"]:visible to rollout_rows.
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

// Green squares are commands; amber triangles are measured values.
function return_update_entry_gauges {
    parameter inputs.
    local aoa_now is max(0,min(60,return_get(inputs,"aoa",0))).
    local bank_now is max(-90,min(90,return_get(inputs,"roll",0))).
    local aoa_cmd is 0. local bank_cmd is 0.
    if defined dap {
        set aoa_cmd to max(0,min(60,dap["aoa"]["target_aoa"])).
        set bank_cmd to max(-90,min(90,dap["aoa"]["target_bank"])).
    }
    set return_gauge_origin:style:margin:bottom to 0.
    // return_place scales x for the plot; compensate for the separate gauge column.
    local previous_top is return_place(return_gauge_aoa,25*640/return_plot_width,240-210*aoa_now/60,12,12,return_gauge_origin,0,1).
    set previous_top to return_place(return_gauge_bank,75*640/return_plot_width,240-210*(bank_now+90)/180,12,12,return_gauge_aoa,previous_top,12).
    if defined dap {
        set previous_top to return_place(return_gauge_aoa_cmd,25*640/return_plot_width,240-210*aoa_cmd/60,12,12,return_gauge_bank,previous_top,12).
        return_place(return_gauge_bank_cmd,75*640/return_plot_width,240-210*(bank_cmd+90)/180,12,12,return_gauge_aoa_cmd,previous_top,12).
    }
}

function return_entry_xy {
    parameter energy_height, range_m, page.
    return lex("x",88+532*(energy_height-page["energy_min"])/(page["energy_max"]-page["energy_min"]),
        "y",232-208*(range_m-page["range_min"])/(page["range_max"]-page["range_min"])).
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
        set return_chart:style:bg to "Libraries/gui_images/ascent_panel.png".
        set return_title:text to "ENTRY GUIDANCE".
        set return_state_label:text to "NO BODY CHART".
        set return_detail:text to "No body chart is loaded".
        set return_lower:text to "LOWER BANK --". set return_upper:text to "UPPER BANK --".
        set return_legend:text to "No body chart is loaded".
        set return_next:text to "NEXT: TEAM interface / "+inputs["mode"].
        return.
    }
    local chart_image is "Libraries/gui_images/return_entry_"+page["number"]+".png".
    if page:haskey("image") { set chart_image to page["image"]. }
    set return_chart:style:bg to chart_image.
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
    local points is list().
    if return_get(inputs,"prediction_path_valid",false) and not basic_mode {
        set points to reentry_vsit_display_points(return_get(inputs,"prediction_path",list()),
            page["energy_min"],page["energy_max"],page["range_min"],page["range_max"],energy_height).
    }
    local previous_widget is return_origin. local previous_top is 0. local previous_height is 1.
    for marker_index in range(0,points:length) {
        local point_xy is return_entry_xy(points[marker_index]["energy"],points[marker_index]["range"],page).
        local marker_widget is traj_disp_prediction_path[marker_index].
        set previous_top to return_place(marker_widget,point_xy["x"],point_xy["y"],2,2,
            previous_widget,previous_top,previous_height).
        set previous_widget to marker_widget. set previous_height to 2.
    }
    local off_scale is energy_height < page["energy_min"] or energy_height > page["energy_max"] or
        inputs["range_remaining"] < page["range_min"] or inputs["range_remaining"] > page["range_max"].
    if not off_scale {
        local vehicle_xy is return_entry_xy(energy_height,inputs["range_remaining"],page).
        return_place(traj_disp_ssto,vehicle_xy["x"],vehicle_xy["y"],12,12,previous_widget,previous_top,previous_height).
    }
    set return_legend:text to "Historical reference and bounds / prediction dots / amber vehicle".
    if off_scale {
        set return_legend:text to "Vehicle off-scale / "+round(energy_height/1000,1)+" km energy height / "+
            round(inputs["range_remaining"]/1000,1)+" km to TEAM".
    } else if page:haskey("fits") and not page["fits"] {
        set return_legend:text to "Chart catalog exceeded / vehicle or prediction may be off-scale".
    }
    set return_next:text to "NEXT: TEAM interface / "+inputs["mode"].
    // No nominal-deviation number: this average is neither a command nor a safety envelope.
}

// Runway-up map, preserving the same metres per displayed pixel on both
// axes even though the chart is a 420px view of a 640px logical surface.
function return_team_map {
    parameter points.
    local min_along is -1000. local max_along is 1000.
    local min_cross is -1000. local max_cross is 1000.
    for map_point in points {
        set min_along to min(min_along,map_point["along"]).
        set max_along to max(max_along,map_point["along"]).
        set min_cross to min(min_cross,map_point["cross"]).
        set max_cross to max(max_cross,map_point["cross"]).
    }
    local metres_per_pixel is max((max_along-min_along)/150,(max_cross-min_cross)/360).
    local mapped is list().
    for map_point in points {
        local display_x is 210+(map_point["cross"]-(min_cross+max_cross)/2)/metres_per_pixel.
        mapped:add(lex("kind",map_point["kind"],"x",display_x*640/420,
            "y",100-(map_point["along"]-(min_along+max_along)/2)/metres_per_pixel)).
    }
    return lex("points",mapped,"scale_m",360*metres_per_pixel).
}

function return_render_team {
    parameter inputs.
    set return_title:text to "TERMINAL GUIDANCE".
    set return_state_label:text to Location+" RWY "+runway_nr.
    local route_phase is return_get(terminal_route,"phase","waiting").
    set return_detail:text to "TEAM / "+route_phase+" / runway-relative view".
    set return_chart:style:height to 200.
    set return_chart:style:bg to "Libraries/gui_images/ascent_panel.png".
    local debug_live is false.
    if defined terminal_route_debug {
        set debug_live to return_get(terminal_route_debug,"active",false) and
            return_get(terminal_route_debug,"phase","") = route_phase.
    }
    if debug_live {
        if terminal_route_debug:haskey("target_altitude") {
            return_value("Altitude",round(inputs["alt"])+" m ASL",round(terminal_route_debug["target_altitude"])+" m ASL").
        }
        if terminal_route_debug:haskey("desired_vertical_speed") {
            return_value("Vertical speed",round(ship:verticalspeed,1)+" m/s",
                round(terminal_route_debug["desired_vertical_speed"],1)+" m/s").
        }
    }
    if debug_live and terminal_route_debug:haskey("energy_margin") {
        local margin_height is terminal_route_debug["energy_margin"].
        local margin_sign is "".
        if margin_height > 0 { set margin_sign to "+". }
        set return_detail:text to return_detail:text+" / ENERGY "+margin_sign+round(margin_height)+" m".
    }
    if return_team_view = "vertical" {
        return_render_team_vertical(inputs,debug_live).
        return.
    }
    // A sample is projected once when recorded, not once per display refresh.
    // A changed runway invalidates the frame and therefore the stored trail.
    local runway_frame is ""+runway_start:lat+":"+runway_start:lng+":"+runway_heading.
    if runway_frame <> return_display_state["track_runway"] {
        set return_display_state["track"] to list().
        set return_display_state["track_ut"] to -1.
        set return_display_state["track_runway"] to runway_frame.
    }
    local track_samples is return_display_state["track"].
    local current_position is ship:geoposition.
    local current_frame is ascent_recovery_xy(calcdistance_m(runway_start,current_position),
        heading_between(runway_start,current_position),runway_heading).
    if time:seconds-return_display_state["track_ut"] >= 2 {
        local trail_point is current_frame:copy.
        set trail_point["kind"] to "track".
        track_samples:add(trail_point).
        if track_samples:length > 12 { track_samples:remove(0). }
        set return_display_state["track_ut"] to time:seconds.
    }
    local raw_points is list(lex("along",0,"cross",0,"kind","runway")).
    for track_point in track_samples { raw_points:add(track_point). }
    local route_positions is reentry_lsit_terminal_path().
    for route_position in route_positions {
        local frame_point is ascent_recovery_xy(calcdistance_m(runway_start,route_position),
            heading_between(runway_start,route_position),runway_heading).
        set frame_point["kind"] to "fix". raw_points:add(frame_point).
    }
    set current_frame["kind"] to "vehicle". raw_points:add(current_frame).
    local mapped is return_team_map(raw_points).
    local previous_widget is return_origin. local previous_top is 0. local previous_height is 1.
    local visible_count is min(mapped["points"]:length,return_spatial_markers:length).
    for point_index in range(0,visible_count) {
        local point_xy is mapped["points"][point_index].
        local marker_widget is return_spatial_markers[point_index].
        local image_name is "ascent_path_dot".
        if point_xy["kind"] = "runway" { set image_name to "return_runway_vertical". }
        if point_xy["kind"] = "fix" { set image_name to "ascent_target". }
        if point_xy["kind"] = "vehicle" { set image_name to "ascent_vehicle". }
        set marker_widget:image to "Libraries/gui_images/"+image_name+".png".
        set previous_top to return_place(marker_widget,point_xy["x"],point_xy["y"],12,12,
            previous_widget,previous_top,previous_height).
        set previous_widget to marker_widget. set previous_height to 12.
    }
    // A bounded set of small dots joins the actual route fixes. No prediction
    // or extra geospatial calculations are introduced by the display.
    local route_first is 1+track_samples:length.
    local route_last is route_first+route_positions:length-1.
    local route_marker_index is visible_count.
    for route_index in range(route_first,route_last) {
        if route_marker_index < return_spatial_markers:length {
            local from_point is mapped["points"][route_index].
            local to_point is mapped["points"][route_index+1].
            for fraction in list(0.33,0.67) {
                if route_marker_index < return_spatial_markers:length {
                    local route_marker is return_spatial_markers[route_marker_index].
                    set route_marker:image to "Libraries/gui_images/entry_path_dot.png".
                    set previous_top to return_place(route_marker,
                        from_point["x"]+(to_point["x"]-from_point["x"])*fraction,
                        from_point["y"]+(to_point["y"]-from_point["y"])*fraction,
                        3,3,previous_widget,previous_top,previous_height).
                    set previous_widget to route_marker. set previous_height to 3.
                    set route_marker_index to route_marker_index+1.
                }
            }
        }
    }
    set return_legend:text to "Runway / flown track / route dots and fixes / amber vehicle"+char(10)+
        "Map width "+round(mapped["scale_m"]/1000,1)+" km / runway up / symbols not to scale".
    set return_next:text to "NEXT: Final intercept / GL and GS capture".
}

// Compare the measured and commanded altitudes at the same route distance.
// The dots sample POS's geometric profile, which can differ from the live
// target due to phase-specific descent limits and the energy plan.
function return_render_team_vertical {
    parameter inputs, debug_live.
    set return_chart:style:bg to "Libraries/gui_images/return_team_vertical_compact.png".
    set return_legend:text to "Waiting for current route distance and vertical guidance".
    set return_next:text to "NEXT: Final intercept / GL and GS capture".
    if not debug_live { return. }
    if not terminal_route_debug:haskey("remaining_distance") or not terminal_route_debug:haskey("target_altitude") { return. }

    local distance_left is max(0,terminal_route_debug["remaining_distance"]).
    local height_now is inputs["alt"]-runway_altitude.
    local height_target is terminal_route_debug["target_altitude"]-runway_altitude.
    local distance_max is max(20000,ceiling(distance_left/20000)*20000).
    local height_min is min(0,floor(min(height_now,height_target)/2000)*2000).
    local height_max is max(2000,ceiling(max(height_now,height_target)/2000)*2000).
    local chart_x is 620-568*distance_left/distance_max.
    local actual_y is 156-128*(height_now-height_min)/(height_max-height_min).
    local target_y is 156-128*(height_target-height_min)/(height_max-height_min).
    local target_marker is return_spatial_markers[0].
    set target_marker:image to "Libraries/gui_images/ascent_target.png".
    local actual_top is return_place(traj_disp_ssto,chart_x,actual_y,12,12,return_origin,0,1).
    local previous_top is return_place(target_marker,chart_x,target_y,12,12,traj_disp_ssto,actual_top,12).
    local previous_marker is target_marker.
    for reference_index in range(1,26) {
        local reference_fraction is (reference_index-1)/24.
        local reference_height is calculate_glideslope_alt(reference_fraction*distance_max)-runway_altitude.
        if reference_height >= height_min and reference_height <= height_max {
            local reference_marker is return_spatial_markers[reference_index].
            set reference_marker:image to "Libraries/gui_images/ascent_path_dot.png".
            local reference_x is 620-568*reference_fraction.
            local reference_y is 156-128*(reference_height-height_min)/(height_max-height_min).
            set previous_top to return_place(reference_marker,reference_x,reference_y,12,12,
                previous_marker,previous_top,12).
            set previous_marker to reference_marker.
        }
    }
    set return_legend:text to "Scale: "+round(distance_max/1000)+" to 0 km / "+round(height_min/1000)+" to "+
        round(height_max/1000)+" km above runway"+char(10)+"Amber vehicle / square target / dots reference / "+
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
    set return_chart:style:bg to "Libraries/gui_images/return_final_compact.png".
    local needles is return_final_needles(geometry["cross_track"],geometry["along_track"],geometry["distance"],
        inputs["alt"]-runway_altitude,reference_altitude-runway_altitude).
    set return_display_state["angular_valid"] to needles["valid"].
    set return_display_state["gl_angle"] to needles["gl_angle"].
    set return_display_state["gs_angle"] to needles["gs_angle"].
    if needles["valid"] {
        local first_top is return_place(return_gl_needle,needles["gl_x"],140,3,150,return_origin,0,1).
        return_place(return_gs_needle,320,needles["gs_y"],171,3,return_gl_needle,first_top,150).
        set return_detail:text to return_detail:text+char(10)+"GL "+round(needles["gl_angle"],2)+" deg / GS "+round(needles["gs_angle"],2)+" deg".
    }
    set return_legend:text to "Aircraft angular deviation / GL scale +/-2.5 deg / GS +/-0.7 deg".
    if not needles["valid"] { set return_legend:text to "Threshold passed / angular reference unavailable / metre offsets retained". }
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
    local previous_widget is return_origin. local previous_top is 0. local previous_height is 1.
    set return_chart:style:bg to "Libraries/gui_images/return_rollout_compact.png".
    return_state_alert(return_display_state["stop_shown_source"] <> "none" and return_display_state["stop_shown_margin"] < 0).
    local runway_scale is max(1,runway_length).
    local vehicle_x is 52+min(1.15,max(-0.05,-geometry["along_track"]/runway_scale))*500.
    set previous_top to return_place(traj_disp_ssto,vehicle_x,140,12,12,previous_widget,previous_top,previous_height).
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
        local stop_x is vehicle_x+return_display_state["stop_shown_distance"]/runway_scale*500.
        // Out-of-strip predictions stay off the strip; the number retains the full margin.
        if stop_x >= 35 and stop_x <= 625 {
            return_place(return_stop_marker,stop_x,140,3,44,traj_disp_ssto,previous_top,12).
        } else { set return_detail:text to "Predicted stop off strip / full margin shown above". }
    }
    local side_text is "RIGHT". if geometry["cross_track"] > 0 { set side_text to "LEFT". }
    return_value("GL / centerline",round(abs(geometry["cross_track"]),1)+"m "+side_text:substring(0,1),"0 m").
    set return_rows["Airspeed"]["caption"]:text to "Gnd spd".
    return_value("Airspeed",round(ship:groundspeed,1)+" m/s","STOP").
    return_value("Runway remaining",round(remaining_distance)+" m","Runway end").
    return_value("Est. stop distance","--","Unavailable").
    if return_display_state["stop_shown_source"] = "measured" {
        return_value("Est. stop distance",round(return_display_state["stop_shown_distance"])+" m","MEASURED").
    }
    if return_display_state["stop_shown_source"] = "log_model" {
        return_value("Est. stop distance",round(return_display_state["stop_shown_distance"])+" m","LOGGED STOPS").
    }
    set return_legend:text to "Amber vehicle / light green stop marker / full strip = "+round(runway_length)+" m".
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
    local return_clock is "T+ "+ascent_display_clock(max(0,missiontime)).
    if defined Location and defined runway_nr {
        set return_clock to Location+" RWY "+runway_nr+"   "+return_clock.
    }
    set console_time:text to return_clock.
    set return_origin:style:margin:bottom to 0.
    for marker_widget in return_shown_markers { set marker_widget:visible to false. }
    return_shown_markers:clear().
    pos_gui_update_annunciators(return_annunciators).
    set return_chart:style:height to 280.
    set return_display_state["angular_valid"] to false.
    local page is return_entry_page(display_mode).
    local is_entry is page["number"] > 0.
    set return_entry_gauges:visible to is_entry.
    set return_plot_width to 420.
    if is_entry { set return_plot_width to 320. }
    set return_chart:style:width to return_plot_width.
    local is_team is (display_mode = "L/SIT 1" or display_mode = "L/SIT 2") and defined terminal_route.
    local page_indicator is "".
    if is_entry { set page_indicator to "ENTRY". }
    if is_team { set page_indicator to "TEAM". }
    if display_mode = "FINAL" { set page_indicator to "FINAL". }
    if display_mode = "ROLLOUT" { set page_indicator to "ROLLOUT". }
    if page_indicator <> return_marked_page {
        pos_gui_select_page(return_page_strip,page_indicator).
        set return_marked_page to page_indicator.
    }
    set return_team_view_button:visible to is_team.
    if display_mode <> "ROLLOUT" { return_state_alert(false). }
    set return_predictions:visible to is_entry.
    set return_chart:visible to is_entry or display_mode = "L/SIT 1" or display_mode = "L/SIT 2" or
        display_mode = "FINAL" or display_mode = "ROLLOUT".
    local row_group is "base".
    if display_mode = "FINAL" { set row_group to "final". }
    if display_mode = "ROLLOUT" { set row_group to "rollout". }
    return_show_row_group(row_group).
    return_value("Altitude",round(inputs["alt"])+" m ASL").
    set return_rows["Airspeed"]["caption"]:text to "Airspeed".
    return_value("Airspeed",round(inputs["spd"],1)+" m/s").
    return_value("Vertical speed",round(ship:verticalspeed,1)+" m/s").
    return_value("AoA",round(return_get(inputs,"aoa",0),1)+" deg").
    return_value("Bank",round(return_get(inputs,"roll",0),1)+" deg").
    if defined dap {
        return_value("AoA",round(return_get(inputs,"aoa",0),1)+" deg",round(dap["aoa"]["target_aoa"],1)+" deg").
        return_value("Bank",round(return_get(inputs,"roll",0),1)+" deg",round(dap["aoa"]["target_bank"],1)+" deg").
    }
    set return_legend:text to "". set return_next:text to "".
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
