@lazyglobal off.
// Docking ports of craft in space: opening them, and which way round two hulls meet.

// Ready to catch another port. "PreAttached" is a port joined in the editor that is free now.
function docking_port_usable {
    parameter port.
    return port:state = "Ready" or port:state = "PreAttached".
}

// Open or close the covers of this craft's own ports and wait until they moved.
// Other craft open their own: kOS does not operate parts of another vessel.
// NODE_TYPE limits it to the ports of one size, "" takes all.
function docking_set_covers {
    parameter event_name, wanted_ready, node_type is "".
    local moved is list().
    for port in ship:dockingports {
        if (node_type = "" or port:nodetype = node_type) and port:hasmodule("ModuleAnimateGeneric") {
            local cover is port:getmodule("ModuleAnimateGeneric").
            if cover:hasevent(event_name) { cover:doevent(event_name). moved:add(port). }
        }
    }
    local give_up_ut is time:seconds+15.
    for port in moved { wait until docking_port_usable(port) = wanted_ready or time:seconds > give_up_ut. }
    if moved:length > 0 { flight_log_event("docking_covers",event_name+"|ports="+moved:length). }
}
function docking_open_ports { parameter node_type is "". docking_set_covers("open",true,node_type). }
function docking_close_ports { docking_set_covers("close",false). }

// Frame with the port axis (times AXIS_SIGN) ahead and the hull of the craft, as
// seen from its port, up (own craft) or down (target). Two craft whose frames
// agree face each other with their ports and lie nose to tail on both sides of
// them, so wings and fins keep clear: Poseidon's port sits on its back near the
// nose, and with both noses the same way the fins would meet before the ports.
function docking_hull_frame {
    parameter craft, port, axis_sign.
    local port_axis is port:portfacing:vector*axis_sign.
    local hull_side is vxcl(port_axis,craft:position-port:nodeposition).
    // A port on the long axis of the craft: any roll is clear.
    if hull_side:mag < 1 { return lookdirup(port_axis,port:portfacing:topvector). }
    return lookdirup(port_axis,hull_side*axis_sign).
}

// Keep both craft in full physics out to REACH metres. The order matters: KSP
// needs unpack below pack below load at every moment. Returns what it changed,
// for docking_restore_physics.
function docking_extend_physics {
    parameter other_craft, reach is 1100.
    local changed is list().
    for craft in list(ship,other_craft) {
        local limits is craft:loaddistance:orbit.
        if limits:unpack < reach {
            changed:add(lex("craft",craft,"unpack",limits:unpack,"pack",limits:pack,"load",limits:load,"unload",limits:unload)).
            set limits:unload to max(limits:unload,reach+1000).
            set limits:load to max(limits:load,reach+500).
            wait 0.
            set limits:pack to reach+100.
            wait 0.
            set limits:unpack to reach.
        }
    }
    wait 0.
    local give_up_ut is time:seconds+5.
    wait until other_craft:unpacked or time:seconds > give_up_ut or other_craft:position:mag > reach.
    return changed.
}

// Put the distances back, inside out. After docking only one of the two is left.
function docking_restore_physics {
    parameter changed.
    for entry in changed {
        if not entry["craft"]:isdead {
            local limits is entry["craft"]:loaddistance:orbit.
            set limits:unpack to entry["unpack"].
            wait 0.
            set limits:pack to entry["pack"].
            wait 0.
            set limits:load to entry["load"].
            set limits:unload to entry["unload"].
        }
    }
}

// Something is docked to this vessel now.
function docking_is_joined {
    for port in ship:dockingports { if port:state:contains("Docked") { return true. } }
    return false.
}

// KSP names a partner while the magnets pull already, so this alone is not "docked".
function docking_has_partner {
    parameter port.
    if port:hassuffix("haspartner") { return port:haspartner. }
    return false.
}

function docking_part_of {
    parameter half, part_uid.
    for item in half:parts { if item:uid = part_uid { return true. } }
    return false.
}

// The two halves of a docked pair, seen from this processor.
// lex("own",element,"other",element), empty when nothing is docked, or when more than
// one craft is docked to the own half: then nobody can tell which one is meant.
function docking_sides {
    local own is 0.
    local others is list().
    for half in ship:elements {
        if docking_part_of(half,core:part:uid) { set own to half. } else { others:add(half). }
    }
    if own = 0 or others:length = 0 { return lex(). }
    local other is others[0].
    if others:length > 1 {
        local partners is list().
        for port in own:dockingports {
            if port:state:contains("Docked") and docking_has_partner(port) {
                for half in others { if docking_part_of(half,port:partner:uid) { partners:add(half). } }
            }
        }
        if partners:length <> 1 {
            flight_log_event("docking_sides_unclear","elements="+(others:length+1)+"|partners="+partners:length).
            return lex().
        }
        set other to partners[0].
    }
    return lex("own",own,"other",other).
}

// ---- asking the other craft --------------------------------------------------
// A craft that wants to dock sends a request to the processor of the other one. Its
// POS menu answers with the receiving side of Tanker Operations: it opens the port,
// holds its attitude, replies, and lets go of the controls once docked.
global docking_request_text is "POS_DOCKING_REQUEST".
global docking_ready_text is "POS_DOCKING_READY".
global docking_requester is 0.   // the craft behind the last request

function docking_send_message {
    parameter other_craft, text.
    local sent is false.
    if other_craft:connection:isconnected { set sent to other_craft:connection:sendmessage(text). }
    flight_log_event("docking_message_sent","text="+text+"|to="+other_craft:name+"|sent="+sent).
    return sent.
}

// The first message TEXT of the last five minutes, as a list with one entry. All of
// that text are taken out, with KEEP only the old ones. Messages of other scripts stay. With
// FROM_CRAFT only a message that craft sent counts.
function docking_take_message {
    parameter text, keep is false, from_craft is 0.
    local found is list().
    if ship:messages:empty { return found. }
    // kOS sorts the queue by the time of receipt: a message put back at once is the next one again.
    local put_back is list().
    for index in range(0,ship:messages:length) {
        local message is ship:messages:pop().
        local content is message:content.
        local ours is false.
        if content:istype("String") { set ours to content = text. }
        if not ours { put_back:add(message). }
        else if time:seconds-message:receivedat:seconds < 300 {
            local meant is from_craft = 0.
            if not meant and message:hassender { set meant to message:sender = from_craft. }
            if meant and found:length = 0 { found:add(message). }
            if keep { put_back:add(message). }
        }
    }
    for message in put_back { ship:messages:push(message). }
    return found.
}

// Name of the craft that asks to dock, "" without a request. The request stays.
function docking_request_name {
    local request is docking_take_message(docking_request_text,true).
    if request:length = 0 { return "". }
    if request[0]:hassender { return request[0]:sender:name. }
    return "Another craft".
}

// True once for a request. Remembers who asked.
function docking_request_waiting {
    local request is docking_take_message(docking_request_text).
    if request:length = 0 { return false. }
    set docking_requester to 0.
    if request[0]:hassender { set docking_requester to request[0]:sender. }
    return true.
}

// Without NODE_TYPE the small ports do not count: Poseidon has one inside its cargo bay.
function docking_has_open_port {
    parameter craft, node_type is "".
    for port in craft:dockingports {
        if docking_port_usable(port) and (choose port:nodetype <> "size0" if node_type = "" else port:nodetype = node_type) { return true. }
    }
    return false.
}

// Ask until the other craft says it is ready, or for PATIENCE_S: its processor may
// still be starting up. An open port is enough when the craft has no processor, or
// when a pilot flies (NEED_ANSWER false), and after the wait when nobody is aboard who could
// have refused. MEANWHILE is called every tick, CANCELLED too.
function docking_ask_for_port {
    parameter other_craft, patience_s, meanwhile, cancelled, need_answer is true, node_type is "".
    if other_craft:modulesnamed("kOSProcessor"):length = 0 { set need_answer to false. }
    local give_up_ut is time:seconds+patience_s.
    local ask_ut is 0.
    // An answer to an earlier request says nothing about this one.
    docking_take_message(docking_ready_text).
    local answered is not need_answer and docking_has_open_port(other_craft,node_type).
    until answered or cancelled:call() or time:seconds > give_up_ut {
        if time:seconds >= ask_ut { docking_send_message(other_craft,docking_request_text). set ask_ut to time:seconds+30. }
        meanwhile:call().
        wait 0.
        set answered to docking_take_message(docking_ready_text,false,other_craft):length > 0 or (not need_answer and docking_has_open_port(other_craft,node_type)).
    }
    local crew_silent is need_answer and not answered and other_craft:crew:length > 0.
    flight_log_event("docking_port_answer","answered="+answered+"|open="+docking_has_open_port(other_craft,node_type)+"|crew_silent="+crew_silent).
    if crew_silent { return false. }
    return docking_has_open_port(other_craft,node_type).
}
