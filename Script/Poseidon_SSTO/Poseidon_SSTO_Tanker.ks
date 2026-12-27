// Tanker operations: fly to another craft, dock, move propellant, undock and
// back away; or receive a craft that does so; or only move propellant between
// two docked craft. The tanker's processor is in charge of the docked pair.
//
// TANKER_REQUEST starts without the window:
//   lex("role","tank"|"receive"|"give"|"take", "target",name, "depart",true,
//       "move",lex(resource,units), "keep",lex(resource,units))
// Missing keys take the defaults. In a request a negative amount moves all that fits;
// in the window only an empty field does.
// POS_TANKER_RESULT holds the outcome: lex("ok","text","moved").
parameter tanker_request is 0.
set CONFIG:IPU to 2000.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/flight_log.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/control.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/tanker.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/undock.ks").

global POS_TANKER_RESULT is lex("ok",false,"text","running","moved",lex()).
local tanker_unattended is tanker_request:istype("Lexicon").
local tanker_role is "".
local tanker_target is 0.
local tanker_move is lex("LiquidFuel",-1,"Oxidizer",-1,"MonoPropellant",-1).
local tanker_keep is tanker_default_keep:copy.
local tanker_depart is true.
local tanker_cancel is false.
local tanker_started is false.
local tanker_original_sas is SAS.
local tanker_original_rcs is RCS.

flight_log_begin("tanker").
local tanker_docked is docking_is_joined().
// Moons and planets can be a target too; only a craft or a part of one can be refuelled.
if hastarget {
    if target:istype("Vessel") { set tanker_target to target. }
    else if target:istype("Part") or target:istype("DockingPort") { set tanker_target to target:ship. }
}
if tanker_target:istype("Vessel") { if tanker_target = ship { set tanker_target to 0. } }

// ---- window -------------------------------------------------------------------

local tanker_gui is pos_gui_new(460,40).
set tanker_gui:x to 20.
pos_gui_title(tanker_gui,"TANKER OPERATIONS").
local tanker_status is tanker_gui:addlabel("").
set tanker_status:style:wordwrap to true.
pos_gui_label_style(tanker_status,14).
local tanker_detail is pos_gui_note(tanker_gui,"").
local tanker_form is tanker_gui:addvlayout().
local tanker_tasks is lex("Give propellant to this craft's partner","give","Take propellant from the partner","take").
if not tanker_docked {
    set tanker_tasks to lex("Receive a tanker: open the port and hold still","receive").
    if tanker_target <> 0 { set tanker_tasks to lex("Refuel "+tanker_target:name,"tank","Receive a tanker: open the port and hold still","receive"). }
}
local tanker_task_menu is pos_gui_popup(tanker_form,tanker_tasks:keys,430).
local tanker_fields is lex().
pos_gui_note(tanker_form,"Units to move (empty = all that fits), and units the giving craft keeps (empty = usual reserve)").
for resource_name in tanker_resources {
    local fuel_row is pos_gui_row(tanker_form,resource_name,150).
    local move_field is fuel_row["row"]:addtextfield(choose "" if tanker_move[resource_name] < 0 else tanker_move[resource_name]:tostring).
    local keep_field is fuel_row["row"]:addtextfield(tanker_keep[resource_name]:tostring).
    set move_field:style:width to 120.
    set keep_field:style:width to 120.
    tanker_fields:add(resource_name,lex("move",move_field,"keep",keep_field)).
}
local tanker_depart_box is pos_gui_checkbox(tanker_form,"Undock and back away when done",true).
local tanker_buttons is pos_gui_buttons(tanker_gui,"Start","Cancel / close").
set tanker_buttons["primary"]:onclick to { set tanker_started to true. }.
set tanker_buttons["secondary"]:onclick to { set tanker_cancel to true. }.

function tanker_say {
    parameter phase, detail is "".
    set tanker_status:text to phase.
    set tanker_detail:text to detail.
    flight_log_event("tanker_phase",phase+"|"+detail).
    print "Tanker: "+phase+" "+detail.
}

// Returns "" or which entry cannot be used. Nothing starts with a wrong entry.
function tanker_read_form {
    set tanker_role to tanker_tasks[tanker_task_menu:value].
    set tanker_depart to tanker_depart_box:pressed.
    // The receiving side moves nothing itself.
    if tanker_role = "receive" { return "". }
    for resource_name in tanker_resources {
        for column in list("move","keep") {
            local field_text is tanker_fields[resource_name][column]:text.
            local entry is tanker_read_amount(field_text,choose -1 if column = "move" else tanker_default_keep[resource_name]).
            if not entry["ok"] {
                flight_log_event("tanker_entry_rejected","resource="+resource_name+"|field="+column+"|text="+field_text+"|command=wait").
                return resource_name+", units to "+column+": '"+field_text+"' is not an amount.".
            }
            if column = "move" { set tanker_move[resource_name] to entry["value"]. }
            else { set tanker_keep[resource_name] to entry["value"]. }
        }
    }
    return "".
}

function tanker_read_request {
    set tanker_role to tanker_request["role"].
    if tanker_request:haskey("target") { set tanker_target to vessel(tanker_request["target"]). }
    if tanker_request:haskey("depart") { set tanker_depart to tanker_request["depart"]. }
    if tanker_request:haskey("move") { for key in tanker_request["move"]:keys { set tanker_move[key] to tanker_request["move"][key]. } }
    if tanker_request:haskey("keep") { for key in tanker_request["keep"]:keys { set tanker_keep[key] to tanker_request["keep"][key]. } }
}

// ---- the tasks ------------------------------------------------------------------
// Each returns "" or what went wrong.

function tanker_pump {
    local sides is docking_sides().
    if sides:length = 0 { return "No docked craft found, or more than one.". }
    SAS ON.
    tanker_say("Moving propellant",sides["own"]:name+" and "+sides["other"]:name).
    local giver is choose sides["own"] if tanker_role <> "take" else sides["other"].
    local receiver is choose sides["other"] if tanker_role <> "take" else sides["own"].
    local result is tanker_transfer(giver,receiver,tanker_move,tanker_keep,{
        parameter progress_text.
        pos_gui_write(tanker_detail,progress_text).
        return tanker_cancel.
    }).
    set POS_TANKER_RESULT["moved"] to result["moved"].
    return result["text"].
}

function tanker_leave {
    if tanker_cancel { return "cancelled". }
    tanker_say("Undocking").
    runpath("0:/Poseidon_SSTO/Poseidon_SSTO_Undock.ks",lex("standoff",100,"speed",0.6,"burn",1),{ return tanker_cancel. }).
    // The burn at the end keeps the two apart; close the port for the way home.
    if POS_UNDOCK_RESULT <> "separated" { return "Undocking: "+POS_UNDOCK_RESULT. }
    docking_close_ports().
    return "".
}

function tanker_refuel {
    if not tanker_target:istype("Vessel") { return "Select the craft to refuel as target first.". }
    if tanker_target = ship { return "The target is this craft.". }
    if tanker_target:body <> ship:body { return tanker_target:name+" does not orbit "+ship:body:name+".". }
    if tanker_docked { return "Something is docked already. Give or undock first.". }
    if tanker_target:position:mag > 900 or (ship:velocity:orbit-tanker_target:velocity:orbit):mag > 4 {
        tanker_say("Flying to "+tanker_target:name).
        rapiersoff().
        nervson().
        local problem is tanker_rendezvous(tanker_target,{ return tanker_cancel. }).
        unlock steering.
        unlock throttle.
        if problem <> "" { return problem. }
    }
    nervsoff().
    tanker_say("Docking with "+tanker_target:name).
    runpath("0:/Poseidon_SSTO/Poseidon_SSTO_Docking.ks",tanker_target,{ return tanker_cancel. }).
    if POS_DOCKING_RESULT <> "docked" { return "Docking: "+POS_DOCKING_RESULT. }
    wait 1.
    local problem is tanker_pump().
    // A cancelled transfer leaves the pair together for the pilot.
    if problem = "" and tanker_depart { set problem to tanker_leave(). }
    return problem.
}

// The passive side. It holds its attitude for the docking and after it, and
// touches nothing while the two are one vessel.
function tanker_receive {
    local hold_attitude is ship:facing.
    local docked is false.
    local lonely_ut is time:seconds.
    local visitor_part is 0.
    local next_look_ut is 0.
    local visitor is docking_requester.   // who asked for this visit, 0 when started by hand
    set docking_requester to 0.
    SAS OFF.
    RCS OFF.
    lock steering to hold_attitude.
    docking_open_ports().
    if not docking_has_open_port(ship) { return "The docking port did not open.". }
    if visitor:istype("Vessel") { docking_send_message(visitor,docking_ready_text). }
    tanker_say("Ready to be docked with","Holding attitude. Port open.").
    until tanker_cancel {
        local joined is docking_is_joined().
        if joined and not docked { set joined to docking_sides():haskey("other"). }
        if joined and not docked {
            unlock steering.
            set ship:control:neutralize to true.
            set docked to true.
            set visitor_part to docking_sides()["other"]:parts[0].
            tanker_say("Docked","The other craft is in charge.").
        } else if docked and not joined {
            wait 0.5.   // KSP splits the vessel over a few ticks
            set visitor to visitor_part:ship.
            set hold_attitude to ship:facing.
            // This craft keeps the action groups of the docked pair, RCS on included.
            SAS OFF.
            RCS OFF.
            lock steering to hold_attitude.
            set docked to false.
            tanker_say("Undocked","Holding attitude until the other craft is 100 m away.").
            set POS_TANKER_RESULT["moved"] to lex("docked",true).
        }
        if not docked and time:seconds >= next_look_ut {
            set next_look_ut to time:seconds+1.
            // Only the craft that asked counts; without a request, the nearest one.
            // Started by hand, the first one that asks becomes the visitor.
            if docking_request_waiting() and docking_requester:istype("Vessel") {
                if visitor = 0 { set visitor to docking_requester. }
                if docking_requester = visitor { docking_send_message(visitor,docking_ready_text). }
                set docking_requester to 0.
            }
            local seen is visitor.
            if visitor = 0 { set seen to undock_nearest_vessel(2300). }
            else if visitor:isdead { set seen to 0. }
            else if visitor:position:mag > 2300 { set seen to 0. }
            if seen <> 0 { set lonely_ut to time:seconds. }
            if POS_TANKER_RESULT["moved"]:haskey("docked") {
                local away is true.
                if seen <> 0 { set away to seen:position:mag > 100. }
                if away { docking_close_ports(). return "". }
            }
            // Nobody comes (any more): back to the menu, after an hour when started by hand.
            if time:seconds-lonely_ut > (choose 600 if tanker_unattended else 3600) { docking_close_ports(). return "No craft came near.". }
        }
        wait 0.
    }
    if not docking_is_joined() { docking_close_ports(). }
    return "cancelled".
}

// ---- sequence ---------------------------------------------------------------------

if tanker_unattended {
    tanker_read_request().
} else {
    set tanker_status:text to choose "Docked." if tanker_docked else "Craft to refuel: "+(choose tanker_target:name if tanker_target <> 0 else "none selected").
    set tanker_detail:text to "The other craft answers by itself when its POS menu is open.".
}
tanker_gui:show().
local tanker_accepted is tanker_unattended.
until tanker_accepted or tanker_cancel {
    wait until tanker_started or tanker_cancel.
    if tanker_started {
        set tanker_started to false.
        local entry_problem is tanker_read_form().
        if entry_problem = "" { set tanker_accepted to true. }
        else {
            set tanker_status:text to entry_problem.
            set tanker_detail:text to "Nothing was moved. Type a number without a unit, 0 for none. Empty: move all that fits, keep the usual reserve.".
        }
    }
}
if tanker_accepted {
    tanker_form:hide().
    set tanker_buttons["primary"]:enabled to false.
    unlock steering.
    unlock throttle.
    set ship:control:pilotmainthrottle to 0.
    local problem is "".
    if tanker_role = "tank" { set problem to tanker_refuel(). }
    else if tanker_role = "receive" { set problem to tanker_receive(). }
    else {
        set problem to tanker_pump().
        if problem = "" and tanker_depart { set problem to tanker_leave(). }
    }
    set POS_TANKER_RESULT["ok"] to problem = "".
    set POS_TANKER_RESULT["text"] to choose "done" if problem = "" else problem.
    tanker_say(choose "Finished" if problem = "" else "Stopped",POS_TANKER_RESULT["text"]).
    unlock steering.
    set ship:control:neutralize to true.
    set SAS to tanker_original_sas.
    set RCS to tanker_end_rcs(tanker_original_rcs,tanker_unattended,ship:crew:length).
    if not tanker_unattended and not tanker_cancel {
        set tanker_buttons["secondary"]:text to "Close".
        wait until tanker_cancel.
    }
} else { set POS_TANKER_RESULT["text"] to "cancelled". }
flight_log_event("tanker_end","role="+tanker_role+"|ok="+POS_TANKER_RESULT["ok"]+"|text="+POS_TANKER_RESULT["text"]+
    "|lf="+round(ship:liquidfuel,1)+"|ox="+round(ship:oxidizer,1)+"|mono="+round(ship:monopropellant,1)+"|mass="+round(ship:mass,3)+
    "|rcs="+RCS+"|sas="+SAS+"|rcs_before="+tanker_original_rcs).
tanker_gui:dispose().
