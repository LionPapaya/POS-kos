// Payload operations: opens the cargo bay, lets a payload go, moves away belly first,
// closes the bay again, and can spread several payloads around the orbit.
//
// PAYLOAD_REQUEST starts without the window:
//   lex("pick",0 (the outermost) or list index,"count",how many (0 = all),"spacing",degrees along the
//       orbit between two (0 = same place),"orbits",phasing orbits (0 = the cheapest),"standoff",metres)
// Missing keys take the defaults. POS_PAYLOAD_RESULT holds the outcome:
// lex("ok","text","released" (list of craft names)).
parameter payload_request is 0.
set CONFIG:IPU to 2000.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/flight_log.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/control.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/tanker.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/payload.ks").

global POS_PAYLOAD_RESULT is lex("ok",false,"text","running","released",list()).
local payload_unattended is payload_request:istype("Lexicon").
local payload_original_sas is SAS.
local payload_original_rcs is RCS.
local payload_started is false.
local payload_stop is false.
local payload_found is list().
local payload_pick is 0.
local payload_count is 0.
local payload_spacing is 0.
local payload_orbits is 0.
local payload_standoff is 50.

flight_log_begin("payload").

// ---- window -------------------------------------------------------------------

local payload_gui is pos_gui_new(460,40).
set payload_gui:x to 20.
pos_gui_title(payload_gui,"PAYLOAD OPERATIONS").
local payload_status is payload_gui:addlabel("").
set payload_status:style:wordwrap to true.
pos_gui_label_style(payload_status,14).
local payload_detail is pos_gui_note(payload_gui,"").
local payload_form is payload_gui:addvlayout().
local payload_menu is pos_gui_popup(payload_form,list("No payload"),430).

function payload_field {
    parameter caption, initial_text.
    local row_parts is pos_gui_row(payload_form,caption,300).
    local field is row_parts["row"]:addtextfield(initial_text).
    set field:style:width to 100.
    return field.
}
local payload_spacing_field is payload_field("Spread along the orbit, degrees between two (0 = no)","0").
local payload_orbits_field is payload_field("Phasing orbits per step (0 = cheapest)","0").
local payload_standoff_field is payload_field("Stand-off distance (m)","50").
local payload_message is pos_gui_message(payload_form).
local payload_buttons is pos_gui_buttons(payload_gui,"Release","Close").
set payload_buttons["primary"]:onclick to { set payload_started to true. }.
set payload_buttons["secondary"]:onclick to { set payload_stop to true. }.

function payload_say {
    parameter phase_text, detail_text is "".
    if payload_status:text <> phase_text { flight_log_event("payload_phase",phase_text+"|"+detail_text). }
    set payload_status:text to phase_text.
    set payload_detail:text to detail_text.
}

function payload_refresh {
    set payload_found to payload_list().
    payload_menu:clear().
    if payload_found:length > 1 { payload_menu:addoption("All "+payload_found:length+" payloads"). }
    for entry in payload_found {
        payload_menu:addoption(entry["name"]+", "+round(entry["mass"],2)+" t in "+entry["bay"]:title).
    }
    if payload_found:length = 0 { payload_menu:addoption("No payload"). }
    set payload_menu:index to 0.
    local problem is payload_problem().
    if payload_found:length = 0 { set problem to "Nothing in a cargo bay can be released. A payload needs a decoupler or a docking port.". }
    set payload_buttons["primary"]:enabled to problem = "".
    payload_say(choose payload_found:length+" payload"+(choose "" if payload_found:length = 1 else "s")+" aboard" if payload_found:length > 0 else "No payload aboard",problem).
}

// Returns "" or which entry cannot be used.
function payload_read_form {
    local spacing_value is payload_spacing_field:text:tonumber(-1).
    local orbits_value is payload_orbits_field:text:tonumber(-1).
    local standoff_value is payload_standoff_field:text:tonumber(-1).
    if spacing_value < 0 or spacing_value > 180 { return "The spacing must be 0 to 180 degrees.". }
    if orbits_value < 0 or orbits_value > 50 or orbits_value <> round(orbits_value) { return "Phasing orbits must be a whole number from 0 to 50.". }
    if standoff_value < 20 or standoff_value > 300 { return "The stand-off distance must be 20 to 300 m.". }
    set payload_spacing to spacing_value.
    set payload_orbits to orbits_value.
    set payload_standoff to standoff_value.
    local picks_all is payload_found:length > 1 and payload_menu:index = 0.
    set payload_count to choose payload_found:length if picks_all else 1.
    set payload_pick to choose 0 if picks_all or payload_found:length < 2 else payload_menu:index-1.
    return "".
}

function payload_read_request {
    local defaults is lex("pick",0,"count",0,"spacing",0,"orbits",0,"standoff",50).
    for key in payload_request:keys { set defaults[key] to payload_request[key]. }
    set payload_pick to defaults["pick"].
    set payload_count to choose payload_found:length if defaults["count"] = 0 else min(defaults["count"],payload_found:length).
    set payload_spacing to defaults["spacing"].
    set payload_orbits to defaults["orbits"].
    set payload_standoff to defaults["standoff"].
}

// ---- the task -----------------------------------------------------------------
// Returns "" or what went wrong.

function payload_space_out {
    payload_say("Planning the way to the next place",round(payload_spacing,1)+" degrees").
    local plan is payload_spacing_plan(payload_spacing,payload_orbits).
    if not plan["ok"] { return plan["reason"]. }
    flight_log_event("payload_spacing_plan","angle="+plan["angle"]+"|dv="+round(plan["total_dv"],2)+"|period="+round(ship:orbit:period,2)+
        "|end_ut="+plan["burns"][1]["node"][0]+"|"+plan["notes"]:join(" ")).
    local start_period is ship:orbit:period.
    nervson().
    rapiersoff().
    local burn_index is 0.
    for burn in plan["burns"] {
        set burn_index to burn_index+1.
        payload_say("Phasing burn "+burn_index+" of 2",round(burn["dv"],1)+" m/s. "+plan["notes"]:join(" ")).
        if not tanker_fly_burn(burn,{ return payload_stop. }) {
            unlock steering.
            unlock throttle.
            nervsoff().
            return "Phasing burn "+burn_index+": "+POS_NODE_LAST_REASON.
        }
    }
    // The next payload is let go with cold engines and nothing else at the controls.
    unlock steering.
    unlock throttle.
    nervsoff().
    flight_log_event("payload_spacing_done","period="+round(ship:orbit:period,2)+"|wanted_period="+round(start_period,2)+
        "|apoapsis="+round(ship:apoapsis)+"|periapsis="+round(ship:periapsis)+"|lf="+round(ship:liquidfuel,1)).
    return "".
}

function payload_run {
    local done_count is 0.
    until done_count >= payload_count {
        if payload_stop { return "Stopped by the pilot.". }
        local problem is payload_problem().
        if problem <> "" { return problem. }
        // The parts and the order change with every release.
        set payload_found to payload_list().
        if payload_pick >= payload_found:length { return "This payload is not aboard any more.". }
        local outcome is payload_release(payload_found[payload_pick],payload_standoff,payload_spacing > 0,payload_say@,{ return payload_stop. }).
        for free_craft in outcome["craft"] { POS_PAYLOAD_RESULT["released"]:add(free_craft:name). }
        if not outcome["ok"] { return outcome["text"]. }
        payload_say("Closing the cargo bay").
        if not payload_doors(payload_found[payload_pick]["bay"],false) { return "The cargo bay does not close.". }
        set done_count to done_count+1.
        flight_log_event("payload_done","number="+done_count+"|of="+payload_count+"|craft="+outcome["craft"][0]:name+
            "|ship_mass="+round(ship:mass,3)+"|apoapsis="+round(outcome["craft"][0]:apoapsis)+"|periapsis="+round(outcome["craft"][0]:periapsis)).
        if done_count < payload_count and payload_spacing > 0 {
            set problem to payload_space_out().
            if problem <> "" { return problem. }
        }
    }
    return "".
}

payload_refresh().
if payload_unattended {
    payload_read_request().
    set payload_started to true.
    if payload_found:length = 0 or payload_problem() <> "" { set payload_started to false. set payload_stop to true. }
}
payload_gui:show().

local payload_finished is false.
until payload_finished {
    wait until payload_started or payload_stop.
    if not payload_started {
        set payload_finished to true.
        if POS_PAYLOAD_RESULT["text"] = "running" {
            set POS_PAYLOAD_RESULT["text"] to choose payload_detail:text if payload_unattended else "closed".
        }
    } else {
        set payload_started to false.
        local entry_problem is choose "" if payload_unattended else payload_read_form().
        set payload_message:text to entry_problem.
        if entry_problem = "" {
            payload_form:hide().
            set payload_buttons["primary"]:enabled to false.
            set payload_buttons["secondary"]:text to "Stop".
            local run_problem is payload_run().
            undock_zero_translation().
            unlock steering.
            set POS_PAYLOAD_RESULT["ok"] to run_problem = "".
            set POS_PAYLOAD_RESULT["text"] to choose POS_PAYLOAD_RESULT["released"]:length+" released" if run_problem = "" else run_problem.
            flight_log_event("payload_result","ok="+POS_PAYLOAD_RESULT["ok"]+"|text="+POS_PAYLOAD_RESULT["text"]+
                "|released="+POS_PAYLOAD_RESULT["released"]:join(",")+"|mono="+round(ship:monopropellant,1)+"|lf="+round(ship:liquidfuel,1)).
            if payload_unattended { set payload_finished to true. }
            else {
                payload_refresh().
                payload_say(POS_PAYLOAD_RESULT["text"],choose "" if payload_found:length = 0 else payload_found:length+" still aboard").
                payload_form:show().
                set payload_buttons["secondary"]:text to "Close".
                set payload_stop to false.
            }
        }
    }
}

payload_gui:dispose().
if payload_original_sas { SAS ON. } else { SAS OFF. }
if tanker_end_rcs(payload_original_rcs,payload_unattended,ship:crew:length) { RCS ON. } else { RCS OFF. }
flight_log_event("payload_end",POS_PAYLOAD_RESULT["text"]).
print "Payload program ended: "+POS_PAYLOAD_RESULT["text"].
