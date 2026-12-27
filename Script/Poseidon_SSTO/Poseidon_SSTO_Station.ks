// Station traffic: fly to a station on any closed orbit around the same body, fly around it,
// and dock at a port the pilot chooses.
//
// STATION_REQUEST starts without the window:
//   lex("target",name,"steps",list("fly","around","dock"),"laps",1,"radius",0,"speed",1,
//       "own_port",tag or title,"port",tag or title)
// Missing keys take the defaults. POS_STATION_RESULT holds the outcome: lex("ok","text").
parameter station_request is 0.
set CONFIG:IPU to 2000.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/flight_log.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/control.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/tanker.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/station.ks").

global POS_STATION_RESULT is lex("ok",false,"text","running").
local station_unattended is station_request:istype("Lexicon").
local station_craft is 0.
local station_original_sas is SAS.
local station_original_rcs is RCS.
local station_command is "".
local station_cancel is false.
local station_own_ports is list().
local station_goal_ports is list().
local station_options is lex("laps",1,"radius",0,"speed",1,"own_port","","port","","steps",list("fly","around","dock")).

flight_log_begin("station").
if station_unattended {
    for key in station_request:keys { if key <> "target" { set station_options[key] to station_request[key]. } }
    if station_request:haskey("target") { set station_craft to vessel(station_request["target"]). }
} else if hastarget {
    if target:istype("Vessel") { set station_craft to target. }
    else if target:istype("Part") or target:istype("DockingPort") { set station_craft to target:ship. }
}

// ---- window -------------------------------------------------------------------

local station_gui is pos_gui_new(460,40).
set station_gui:x to 20.
pos_gui_title(station_gui,"STATION TRAFFIC").
local station_status is station_gui:addlabel("").
set station_status:style:wordwrap to true.
pos_gui_label_style(station_status,14).
local station_detail is pos_gui_note(station_gui,"").
local station_form is station_gui:addvlayout().
pos_gui_note(station_form,"Port of this craft").
local station_own_menu is pos_gui_popup(station_form,list("none"),430).
pos_gui_note(station_form,"Port of the station").
local station_goal_menu is pos_gui_popup(station_form,list("none"),430).
local station_lap_row is pos_gui_row(station_form,"Fly-around: rounds, distance (m, 0 = closest safe), speed (m/s)",330).
local station_lap_fields is lex().
for key in list("laps","radius","speed") {
    local lap_field is station_lap_row["row"]:addtextfield(station_options[key]:tostring).
    set lap_field:style:width to 40.
    station_lap_fields:add(key,lap_field).
}
local station_message is pos_gui_message(station_form).
local station_fly_buttons is pos_gui_buttons(station_form,"Fly to the station","Fly around it").
set station_fly_buttons["primary"]:onclick to { set station_command to "fly". }.
set station_fly_buttons["secondary"]:onclick to { set station_command to "around". }.
local station_end_buttons is pos_gui_buttons(station_gui,"Dock at this port","Close").
set station_end_buttons["primary"]:onclick to { set station_command to "dock". }.
set station_end_buttons["secondary"]:onclick to { set station_cancel to true. }.

function station_say {
    parameter phase_text, detail_text is "".
    if station_status:text <> phase_text { flight_log_event("station_phase",phase_text+"|"+detail_text). }
    set station_status:text to phase_text.
    set station_detail:text to detail_text.
}

function station_fill_ports {
    set station_own_ports to station_free_ports(ship).
    // The parts of a craft that is not loaded cannot be read.
    set station_goal_ports to choose station_free_ports(station_craft) if station_craft <> 0 and station_craft:loaded else list().
    local pair is station_default_pair(station_own_ports,station_goal_ports).
    station_own_menu:clear().
    station_goal_menu:clear().
    for port in station_own_ports { station_own_menu:addoption(station_port_name(port)). }
    for port in station_goal_ports { station_goal_menu:addoption(station_port_name(port)). }
    if station_own_ports:length = 0 { station_own_menu:addoption("none"). }
    if station_goal_ports:length = 0 { station_goal_menu:addoption("shown within 2 km"). }
    set station_own_menu:index to pair[0].
    set station_goal_menu:index to pair[1].
    local near is station_craft <> 0 and station_craft:loaded and station_craft:position:mag < 1000.
    set station_fly_buttons["primary"]:enabled to station_craft <> 0.
    set station_fly_buttons["secondary"]:enabled to near.
    set station_end_buttons["primary"]:enabled to near and station_own_ports:length > 0 and station_goal_ports:length > 0.
}

function station_show {
    if station_craft = 0 { station_say("No station","Select it as the target in KSP and start this program again."). }
    else {
        station_say(station_craft:name,round(station_craft:position:mag/1000,2)+" km away, "+
            round((ship:velocity:orbit-station_craft:velocity:orbit):mag,1)+" m/s. Orbit "+
            round(station_craft:orbit:periapsis/1000)+" x "+round(station_craft:orbit:apoapsis/1000)+" km, "+
            round(station_craft:orbit:inclination,1)+" degrees.").
    }
}

// Returns "" or which entry cannot be used.
function station_read_laps {
    local laps_value is station_lap_fields["laps"]:text:tonumber(-1).
    local radius_value is station_lap_fields["radius"]:text:tonumber(-1).
    local speed_value is station_lap_fields["speed"]:text:tonumber(-1).
    if laps_value < 0.1 or laps_value > 5 { return "Rounds must be 0.1 to 5.". }
    if radius_value < 0 or radius_value > 900 { return "The distance must be 0 to 900 m.". }
    if speed_value < 0.2 or speed_value > station_flight["maximum_speed"] { return "The speed must be 0.2 to "+station_flight["maximum_speed"]+" m/s.". }
    set station_options["laps"] to laps_value.
    set station_options["radius"] to radius_value.
    set station_options["speed"] to speed_value.
    return "".
}

// The place of a port by its tag or title, -1 when there is none.
function station_find_port {
    parameter ports, wanted.
    for index in range(0,ports:length) { if ports[index]:tag = wanted or ports[index]:title = wanted { return index. } }
    return -1.
}

// ---- the steps ----------------------------------------------------------------
// Each returns "" or what went wrong.

function station_step_fly {
    if ship:periapsis < (choose ship:body:atm:height if ship:body:atm:exists else 0) { return "Poseidon must be in orbit first.". }
    if ship:orbit:eccentricity >= 1 or station_craft:orbit:eccentricity >= 1 { return "Both craft must be on closed orbits.". }
    nervson().
    rapiersoff().
    station_say("Flying to "+station_craft:name,"").
    local problem is tanker_rendezvous(station_craft,{ return station_cancel. }).
    // The node executor hands the controls to the DAP; nothing may turn or push the craft here.
    unlock steering.
    unlock throttle.
    nervsoff().
    return problem.
}

function station_step_around {
    if station_craft:position:mag > 1000 { return "The station is farther than 1 km.". }
    local outcome is station_fly_around(station_craft,station_options["laps"],station_options["radius"],station_options["speed"],
        station_say@,{ return station_cancel. }).
    return choose "" if outcome["ok"] else outcome["text"].
}

function station_step_dock {
    // The pilot's window already shows the ports this choice belongs to.
    if station_unattended { station_fill_ports(). }
    if station_own_ports:length = 0 or station_goal_ports:length = 0 { return "No free docking port on one of the two craft.". }
    local own_index is station_own_menu:index.
    local goal_index is station_goal_menu:index.
    if station_options["own_port"] <> "" { set own_index to station_find_port(station_own_ports,station_options["own_port"]). }
    if station_options["port"] <> "" { set goal_index to station_find_port(station_goal_ports,station_options["port"]). }
    if own_index < 0 or goal_index < 0 { return "The chosen port is not there or not free.". }
    local own_port is station_own_ports[own_index].
    local goal_port is station_goal_ports[goal_index].
    local problem is station_pair_problem(own_port,goal_port).
    if problem <> "" { return problem. }
    station_say("Docking with "+station_craft:name,station_port_name(goal_port)).
    flight_log_event("station_dock","own="+station_port_name(own_port)+"|goal="+station_port_name(goal_port)).
    runpath("0:/Poseidon_SSTO/Poseidon_SSTO_Docking.ks",station_craft,{ return station_cancel. },lex("own",own_port,"goal",goal_port)).
    return choose "" if POS_DOCKING_RESULT = "docked" else "Docking: "+POS_DOCKING_RESULT+".".
}

function station_step {
    parameter step_name.
    if step_name = "fly" { return station_step_fly(). }
    if step_name = "around" { return station_step_around(). }
    if step_name = "dock" { return station_step_dock(). }
    return "Unknown step "+step_name+".".
}

station_fill_ports().
station_show().
station_gui:show().

if station_unattended {
    station_form:hide().
    local station_problem is choose "No station with this name." if station_craft = 0 else "".
    for step_name in station_options["steps"] {
        if station_problem = "" { set station_problem to station_step(step_name). }
    }
    set POS_STATION_RESULT["ok"] to station_problem = "".
    set POS_STATION_RESULT["text"] to choose station_options["steps"]:join(", ")+" done" if station_problem = "" else station_problem.
} else {
    local station_docked is false.
    until station_docked or (station_cancel and station_command = "") {
        if station_command <> "" {
            local step_name is station_command.
            // The pilot's choice of ports survives only as text: the lists are read again.
            if step_name = "dock" {
                set station_options["own_port"] to "".
                set station_options["port"] to "".
                local chosen is list(station_own_menu:index,station_goal_menu:index).
                station_fill_ports().
                set station_own_menu:index to min(chosen[0],max(0,station_own_ports:length-1)).
                set station_goal_menu:index to min(chosen[1],max(0,station_goal_ports:length-1)).
            }
            local station_problem is choose station_read_laps() if step_name = "around" else "".
            if station_problem = "" {
                set station_message:text to "".
                station_form:hide().
                set station_end_buttons["primary"]:enabled to false.
                set station_end_buttons["secondary"]:text to "Stop".
                set station_problem to station_step(step_name).
                station_form:show().
                set station_end_buttons["secondary"]:text to "Close".
                set station_cancel to false.
                set station_docked to step_name = "dock" and station_problem = "".
                set POS_STATION_RESULT["ok"] to station_problem = "".
                set POS_STATION_RESULT["text"] to choose step_name+" done" if station_problem = "" else station_problem.
            }
            if not station_docked {
                local chosen is list(station_own_menu:index,station_goal_menu:index,station_goal_ports:length).
                station_fill_ports().
                // Keep the pilot's pair unless other ports are listed now.
                if chosen[2] > 0 and chosen[2] = station_goal_ports:length and chosen[0] < station_own_ports:length {
                    set station_own_menu:index to chosen[0].
                    set station_goal_menu:index to chosen[1].
                }
                station_show().
                set station_message:text to station_problem.
            }
            set station_command to "".
        }
        wait 0.
    }
    if POS_STATION_RESULT["text"] = "running" { set POS_STATION_RESULT["text"] to "closed". }
}

station_gui:dispose().
undock_zero_translation().
unlock steering.
if station_original_sas { SAS ON. } else { SAS OFF. }
if tanker_end_rcs(station_original_rcs,station_unattended,ship:crew:length) { RCS ON. } else { RCS OFF. }
flight_log_event("station_end","ok="+POS_STATION_RESULT["ok"]+"|text="+POS_STATION_RESULT["text"]+"|mono="+round(ship:monopropellant,1)+
    "|lf="+round(ship:liquidfuel,1)).
print "Station program ended: "+POS_STATION_RESULT["text"].
