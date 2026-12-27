// Transfer window (RSVP): the inputs, the search with progress and cancel, and
// the predicted transfer. Nodes are created only when the pilot asks for them;
// the caller reviews them like every other plan. The caller loads
// rsvp/main.ks.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/maneuver_windows.ks").

// ---- targets -------------------------------------------------------------

// RSVP reaches what orbits the same body as the ship, or what orbits the same
// body as that one does.
function pos_om_rsvp_reachable {
    parameter candidate.
    if not candidate:hasbody { return false. }
    if candidate:body = ship:body { return true. }
    if not ship:body:hasbody { return false. }
    return candidate:body = ship:body:body.
}

// Options of the target menu: list(text, body or vessel).
function pos_om_rsvp_targets {
    local found is list().
    for some_body in buildlist("bodies") {
        if some_body <> ship:body and pos_om_rsvp_reachable(some_body) {
            found:add(list(some_body:name,some_body)).
        }
    }
    local wanted_name is "".
    if hastarget { set wanted_name to target:name. }
    list targets in all_vessels.
    for craft in all_vessels {
        if craft <> ship and pos_om_rsvp_reachable(craft)
            and not list("LANDED","SPLASHED","PRELAUNCH"):contains(craft:status)
            and (craft:name = wanted_name or not list("Debris","Flag","SpaceObject","EVA"):contains(craft:type)) {
            found:add(list(craft:name+" (ship)",craft)).
        }
    }
    return found.
}

// ---- fields --------------------------------------------------------------

function pos_om_rsvp_fields {
    parameter targets.
    local day_length is pos_om_day_seconds().
    local target_field is pos_om_field("target","target","Target","",0,0).
    set target_field["options"] to targets.
    if hastarget {
        for option in targets { if option[1]:name = target:name { set target_field["initial"] to target:name. } }
    }
    return list(target_field,
        pos_om_choice("orbit","Arrival orbit",list(list("Circular","circular"),list("Elliptical","elliptical"),
            list("No capture","none")),"circular"),
        // The limits and the default follow the chosen body.
        pos_om_field("periapsis","km","Arrival periapsis",100000,1000,1e13),
        pos_om_choice("direction","Pass direction there",list(list("Prograde","prograde"),list("Polar","polar"),
            list("Retrograde","retrograde")),"prograde"),
        pos_om_choice("count_arrival","Search for",list(list("Cheapest overall",true),
            list("Cheapest departure",false)),true),
        pos_om_choice("nodes","Burns to plan",list(list("Departure and arrival","both"),
            list("Departure only","first")),"both"),
        pos_om_choice("leave","Earliest departure",list(list("Now","now"),list("Later","later")),"now"),
        pos_om_field("delay","time","Not before, from now",day_length*10,60,1e10),
        pos_om_choice("span","Departures searched",list(list("Automatic","auto"),list("Set a span","chosen")),"auto"),
        pos_om_field("span_length","time","Span after the earliest",day_length*100,600,1e10)).
}

function pos_om_rsvp_control {
    parameter controls, key.
    for control in controls { if control["field"]["key"] = key { return control. } }
    return 0.
}

// A list with the chosen body or vessel, empty when none is chosen.
function pos_om_rsvp_chosen {
    parameter controls.
    local control is pos_om_rsvp_control(controls,"target").
    local option_index is pos_om_control_text(control):tonumber(0).
    if option_index < 1 { return list(). }
    return list(control["field"]["options"][option_index-1][1]).
}

// Show the fields that mean something for the chosen target.
function pos_om_rsvp_visibility {
    parameter controls.
    local chosen is pos_om_rsvp_chosen(controls).
    local to_body is false.
    local to_air is false.
    for picked in chosen {
        if picked:istype("body") {
            set to_body to true.
            set to_air to picked:atm:exists.
        }
    }
    local captures is pos_om_control_choice(pos_om_rsvp_control(controls,"orbit")) <> "none".
    local shown is lex("target",true,"orbit",to_body,"periapsis",to_body,"direction",to_body,
        "count_arrival",to_air and captures,"nodes",captures or not to_body,"leave",true,
        "delay",pos_om_control_choice(pos_om_rsvp_control(controls,"leave")) = "later",
        "span",true,"span_length",pos_om_control_choice(pos_om_rsvp_control(controls,"span")) = "chosen").
    for control in controls {
        local applies is shown[control["field"]["key"]].
        if applies <> control["shown"] {
            set control["shown"] to applies.
            set control["row"]:visible to applies.
        }
    }
}

// The options lexicon of RSVP for the values of the visible fields.
function pos_om_rsvp_options {
    parameter values, progress.
    local options is lex("verbose",true,"create_maneuver_nodes","first","progress",progress).
    if values:haskey("nodes") { set options["create_maneuver_nodes"] to values["nodes"]. }
    if values:haskey("orbit") {
        set options["final_orbit_type"] to values["orbit"].
        set options["final_orbit_periapsis"] to values["periapsis"].
        set options["final_orbit_orientation"] to values["direction"].
    }
    if values:haskey("count_arrival") { set options["count_arrival"] to values["count_arrival"]. }
    if values:haskey("delay") { set options["earliest_departure"] to time:seconds+values["delay"]. }
    if values:haskey("span_length") { set options["search_duration"] to values["span_length"]. }
    return options.
}

// RSVP's problems, a lexicon of code and text, in words for the pilot.
function pos_om_rsvp_reason {
    parameter problems.
    if not problems:istype("lexicon") { return "RSVP gave no reason. Change the inputs and search again.". }
    local words is lex(102,"Delete the existing maneuver node first.",
        104,"Maneuver nodes need a better Mission Control building.",
        105,"Patched conics need a better Tracking Station.",
        305,"Reach a stable orbit first.",
        501,"Search cancelled.",
        502,"No transfer found in this search. Choose a later departure or a longer span.").
    local reason_text is "".
    for code in problems:keys {
        local line is ""+problems[code].
        if words:haskey(code) { set line to words[code]. }
        if reason_text <> "" { set reason_text to reason_text+char(10). }
        set reason_text to reason_text+line.
    }
    return reason_text.
}

// Estimate rows of a predicted transfer.
function pos_om_rsvp_lines {
    parameter predicted, options.
    local departure is predicted["departure"].
    local arrival is predicted["arrival"].
    local total is departure["deltav"].
    local arrival_text is "in "+pos_om_time_text(arrival["time"]-time:seconds).
    local no_capture is false.
    if options:haskey("final_orbit_type") { set no_capture to options["final_orbit_type"] = "none". }
    if no_capture { set arrival_text to arrival_text+"   no capture burn". }
    else {
        set arrival_text to arrival_text+"   "+pos_gui_fixed(arrival["deltav"],1)+" m/s".
        if options["create_maneuver_nodes"] = "both" { set total to total+arrival["deltav"]. }
        else { set arrival_text to arrival_text+" (not planned)". }
    }
    return list(
        list("Departure","in "+pos_om_time_text(departure["time"]-time:seconds)+"   "+
            pos_gui_fixed(departure["deltav"],1)+" m/s"),
        list("Arrival",arrival_text),
        list("Flight time",pos_om_time_text(arrival["time"]-departure["time"])),
        list("Delta-v",pos_gui_fixed(total,1)+" m/s of "+pos_gui_fixed(ship:deltav:current,0)+" m/s on board")).
}

// What the pilot should know before flying the burns of a found transfer.
// Measured in KSP on 2026-12-24 with transfers to Duna: planned from 120 km the
// arrival kept its 60 km, planned from 100 km the map moved it by up to 370 km
// when the second node was removed.
function pos_om_rsvp_notes {
    parameter destination, node_count.
    local notes is list().
    if not destination:istype("body") { return notes. }
    if destination:body = ship:body { return notes. }
    if node_count > 1 {
        notes:add("The arrival burn is a forecast. After the departure use Correct an encounter, then Capture into orbit.").
    }
    if ship:orbit:apoapsis < 1.02*pos_node_frame_top() {
        notes:add("Below "+round(pos_node_frame_top()/1000)+" km KSP's forecast of a far arrival jumps by hundreds of km. Plan from higher up to trust it.").
    }
    return notes.
}

// Keep every field, also the hidden ones, for the next time.
function pos_om_rsvp_remember {
    parameter controls, periapsis_for.
    local texts is lex("periapsis_for",periapsis_for,"map_target","").
    if hastarget { set texts["map_target"] to target:name. }
    for control in controls {
        local field is control["field"].
        if field["kind"] = "choice" { set texts[field["key"]] to pos_om_control_choice(control). }
        else if field["kind"] = "target" {
            for picked in pos_om_rsvp_chosen(controls) { set texts[field["key"]] to picked:name. }
        } else { set texts[field["key"]] to pos_om_control_text(control). }
    }
    set pos_om_memory["rsvp"] to texts.
}

// ---- window --------------------------------------------------------------

// Returns lex("action","back") or lex("action","planned","notes",list()), the
// latter with the nodes created. allow_nodes false creates none (GUI gallery).
function pos_om_rsvp_window {
    parameter allow_nodes is true.
    local result is lex("action","back","notes",list()).
    local panel is pos_gui_new(592,120).
    pos_gui_title(panel,"Transfer window (RSVP)").
    local orbit_label is panel:addlabel(pos_om_orbit_line()).
    set orbit_label:style:wordwrap to false.
    pos_gui_label_style(orbit_label,12).
    pos_gui_note(panel,"Searches departure times for a cheap transfer from "+ship:body:name+
        ". You see the prediction first; the burns are reviewed before anything is flown.").
    local targets is pos_om_rsvp_targets().
    if pos_om_is_moon() {
        pos_gui_note(panel,"Planets cannot be reached from around "+ship:body:name+
            ": use Return from a moon first.").
    }
    local remembered is pos_om_recall("rsvp"):copy.
    // A target picked on the map since the last visit wins over the old choice.
    if hastarget and remembered:haskey("map_target") {
        if remembered["map_target"] <> target:name {
            for option in targets { if option[1]:name = target:name { set remembered["target"] to target:name. } }
        }
    }
    local controls is list().
    for field in pos_om_rsvp_fields(targets) { controls:add(pos_om_add_field(panel,field,remembered)). }
    local periapsis_for is "".
    if remembered:haskey("periapsis_for") { set periapsis_for to remembered["periapsis_for"]. }

    local estimate_box is panel:addvlayout().
    pos_gui_section(estimate_box,"Estimate").
    local estimate_rows is list().
    for row_index in range(0,4) {
        estimate_rows:add(pos_gui_table_row(estimate_box,list("",""),list(110,440))).
    }
    set estimate_box:visible to false.
    local message is pos_gui_message(panel).
    local button_row is panel:addhlayout().
    set button_row:style:margin:top to 8.
    local review_button is button_row:addbutton("Create burns and review").
    local search_button is button_row:addbutton("Search transfer").
    local cancel_button is button_row:addbutton("Cancel search").
    local reset_button is button_row:addbutton("Reset values").
    local back_button is button_row:addbutton("Back to menu").
    set review_button:visible to false.
    set cancel_button:visible to false.
    local pressed is "".
    local searching is lex("running",false,"cancel",false,"fraction",0,"text","","next",0,"since",0).
    set review_button:onclick to { set pressed to "review". }.
    set search_button:onclick to { set pressed to "search". }.
    set cancel_button:onclick to { set searching["cancel"] to true. }.
    set reset_button:onclick to { set pressed to "reset". }.
    set back_button:onclick to { set pressed to "back". }.

    function say_message {
        parameter message_text, role is "warning".
        set message:style:textcolor to pos_gui_colour(role).
        pos_gui_write(message,message_text).
    }
    function show_buttons {
        parameter in_search, has_result.
        set review_button:visible to has_result.
        set search_button:visible to not in_search.
        set cancel_button:visible to in_search.
        set reset_button:visible to not in_search.
        set back_button:visible to not in_search.
    }
    function typed_content {
        local content is "".
        for control in controls { set content to content+pos_om_control_text(control)+"|". }
        return content.
    }
    if targets:length = 0 {
        say_message("Nothing that RSVP can reach orbits here: no other body or ship around "+ship:body:name+
            " or beside it.").
        set search_button:enabled to false.
    }

    local seen is "".
    local found is 0.
    local next_orbit is time:seconds+1.
    local finished is false.
    panel:show().
    until finished {
        local content is typed_content().
        if content <> seen {
            local first_pass is seen = "".
            set seen to content.
            for chosen in pos_om_rsvp_chosen(controls) {
                if chosen:istype("body") {
                    local periapsis_row is pos_om_rsvp_control(controls,"periapsis").
                    set periapsis_row["field"]["high"] to floor(chosen:soiradius-chosen:radius)-2.
                    if periapsis_for <> chosen:name {
                        set periapsis_for to chosen:name.
                        set periapsis_row["widget"]:text to ""+round(rsvp:default_periapsis(chosen)/1000,3).
                        // The default is not a change of the pilot's.
                        set seen to typed_content().
                    }
                }
            }
            pos_om_rsvp_visibility(controls).
            // A prediction belongs to the inputs it was searched with.
            if not first_pass {
                set found to 0.
                set estimate_box:visible to false.
                set review_button:visible to false.
                if targets:length > 0 { say_message(""). }
            }
        }
        if pressed = "back" { set finished to true. }
        else if pressed = "reset" {
            if pos_om_memory:haskey("rsvp") { pos_om_memory:remove("rsvp"). }
            set result["action"] to "reset".
            set finished to true.
        }
        else if pressed = "search" {
            set pressed to "".
            local reading is pos_om_read_fields(controls).
            if reading["error"] <> "" { say_message(reading["error"]). }
            else {
                local destination is reading["values"]["target"].
                set target to destination.
                pos_om_rsvp_remember(controls,periapsis_for).
                set found to 0.
                set estimate_box:visible to false.
                show_buttons(true,false).
                local search is lex("running",true,"cancel",false,"fraction",0,
                    "text","Preparing the search","next",0,"since",kuniverse:realtime).
                set searching to search.
                // The search blocks this loop. A trigger repaints the line, at
                // most four times a second so that the search keeps the CPU.
                when kuniverse:realtime >= search["next"] then {
                    if not search["running"] { return false. }
                    set search["next"] to kuniverse:realtime+0.25.
                    local line is search["text"]+"   "+round(100*search["fraction"])+" %   "+
                        round(kuniverse:realtime-search["since"])+" s".
                    if search["cancel"] { set line to "Cancelling...". }
                    say_message(line,"command").
                    return true.
                }
                local options is pos_om_rsvp_options(reading["values"],{
                    parameter fraction, message_text.
                    set search["fraction"] to fraction.
                    set search["text"] to message_text.
                    return search["cancel"].
                }).
                flight_log_event("rsvp_search","state=start|target="+destination:name+
                    "|nodes="+options["create_maneuver_nodes"]).
                wait 0.
                local answer is rsvp:plan(destination,options).
                set search["running"] to false.
                wait 0.
                local elapsed is round(kuniverse:realtime-search["since"]).
                if answer["success"] and not search["cancel"] {
                    set found to answer.
                    local lines is pos_om_rsvp_lines(answer["predicted"],options).
                    for row_index in range(0,lines:length) {
                        pos_gui_write(estimate_rows[row_index]["cells"][0],lines[row_index][0]).
                        pos_gui_write(estimate_rows[row_index]["cells"][1],lines[row_index][1]).
                    }
                    set estimate_box:visible to true.
                    say_message("Search finished after "+elapsed+" s.","live").
                    flight_log_event("rsvp_search","state=found|elapsed_s="+elapsed+
                        "|departure_ut="+round(answer["predicted"]["departure"]["time"])+
                        "|arrival_ut="+round(answer["predicted"]["arrival"]["time"])+
                        "|departure_dv="+round(answer["predicted"]["departure"]["deltav"],1)+
                        "|arrival_dv="+round(answer["predicted"]["arrival"]["deltav"],1)).
                } else {
                    local reason is "Search cancelled.".
                    if not search["cancel"] { set reason to pos_om_rsvp_reason(answer["problems"]). }
                    say_message(reason).
                    flight_log_event("rsvp_search","state=failed|elapsed_s="+elapsed+"|reason="+reason).
                }
                show_buttons(false,found:istype("lexicon")).
                // Clicks made on hidden buttons meanwhile do not count.
                set pressed to "".
            }
        }
        else if pressed = "review" and found:istype("lexicon") {
            set pressed to "".
            if found["predicted"]["departure"]["time"] < time:seconds+30 {
                say_message("The departure time has passed. Search again.").
                set review_button:visible to false.
            }
            else if not allow_nodes {
                set result["action"] to "planned".
                set finished to true.
            } else {
                for button_widget in list(review_button,search_button,reset_button,back_button) {
                    set button_widget:enabled to false.
                }
                say_message("Creating the burns...","command").
                wait 0.05.
                local made is rsvp:create_nodes(found).
                wait 0.
                if made["success"] and hasnode {
                    set result["action"] to "planned".
                    set result["notes"] to pos_om_rsvp_notes(found["destination"],allnodes:length).
                    local late is made["predicted"]["departure"]["time"]-found["predicted"]["departure"]["time"].
                    if late > 60 {
                        result["notes"]:add("A moon was in the way: departure is "+pos_om_time_text(late)+
                            " later than predicted.").
                    }
                    flight_log_event("rsvp_nodes","state=created|nodes="+allnodes:length+"|late_s="+round(late)).
                    set finished to true.
                } else {
                    local reason is "KSP did not accept the maneuver node.".
                    if not made["success"] { set reason to pos_om_rsvp_reason(made["problems"]). }
                    say_message(reason).
                    flight_log_event("rsvp_nodes","state=failed|reason="+reason).
                    set found to 0.
                    set estimate_box:visible to false.
                    for button_widget in list(review_button,search_button,reset_button,back_button) {
                        set button_widget:enabled to true.
                    }
                    set review_button:visible to false.
                }
            }
        }
        if time:seconds >= next_orbit {
            set next_orbit to time:seconds+1.
            pos_gui_write(orbit_label,pos_om_orbit_line()).
        }
        if not finished { wait 0.1. }
    }
    if result["action"] <> "reset" { pos_om_rsvp_remember(controls,periapsis_for). }
    panel:dispose().
    if result["action"] = "reset" { return pos_om_rsvp_window(allow_nodes). }
    return result.
}
