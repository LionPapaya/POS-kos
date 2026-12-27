@lazyglobal off.
// Payload in the cargo bays: what is there, opening the doors, letting one go and
// moving Poseidon away from it. The window and the sequence are in
// Poseidon_SSTO_Payload.ks. Design: docs/design/payload-operations.md.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/undock.ks").

// Metres and m/s of the departure. The bays open to the back of the craft, so Poseidon
// sinks away belly first and the payload keeps its orbit.
global payload_flight is lex(
    "clear_distance",6,         // the doors and fins are behind the payload from here on
    "clear_speed",0.25,
    "away_speed",1.0,
    "side_gain",0.15,           // m/s against each metre beside the way out
    "side_speed",0.15,
    "settle_rate",0.4,          // deg/s: no release while the craft turns faster
    "stuck_seconds",60,
    "minimum_mono",15,
    "short_bay",1.1,            // half the length inside, with a decoupler on the end wall
    "long_bay",2.05,
    "bay_radius",0.9).

// Parts hanging on PART_ROOT, itself included.
function payload_branch {
    parameter part_root.
    local branch is list(part_root).
    local index is 0.
    until index >= branch:length {
        for next_part in branch[index]:children { branch:add(next_part). }
        set index to index+1.
    }
    return branch.
}

function payload_bay_parts {
    local bay_parts is list().
    for bay_part in ship:partstitledpattern("Cargo Bay") {
        if bay_part:hasmodule("ModuleAnimateGeneric") { bay_parts:add(bay_part). }
    }
    return bay_parts.
}

// The bay a part sits in, as a list with one entry. By place and not by the part tree: the
// whole tail of the craft hangs on the bay too.
function payload_bay_of {
    parameter inner_part, bay_parts.
    local nose_axis is ship:facing:forevector.
    for bay_part in bay_parts {
        local from_centre is inner_part:position-bay_part:position.
        local along is abs(vdot(from_centre,nose_axis)).
        local half_length is choose payload_flight["long_bay"] if bay_part:name:contains("CargoBayL") else payload_flight["short_bay"].
        if along < half_length and vxcl(nose_axis,from_centre):mag < payload_flight["bay_radius"] { return list(bay_part). }
    }
    return list().
}

// The event that lets a decoupler or a port joined in the editor go, "" when it has none.
function payload_release_event {
    parameter item.
    for module_name in list("ModuleDecouple","ModuleAnchoredDecoupler") {
        if item:hasmodule(module_name) {
            local release_module is item:getmodule(module_name).
            if release_module:hasevent("decouple") { return list(release_module,"decouple"). }
        }
    }
    if item:hasmodule("ModuleDockingNode") {
        local port_module is item:getmodule("ModuleDockingNode").
        for event_name in list("undock","decouple node") {
            if port_module:hasevent(event_name) { return list(port_module,event_name). }
        }
    }
    return list().
}

// Everything in a bay that can be let go, the outermost of a stack first:
// lex("release",part,"root",part that leaves,"bay",part,"name","mass" (t),"parts","depth").
// The branch with this processor never counts as payload.
function payload_list {
    local found is list().
    local bay_parts is payload_bay_parts().
    if bay_parts:length = 0 { return found. }
    for item in ship:parts {
        if item:children:length > 0 and payload_release_event(item):length > 0 {
            local bay_found is payload_bay_of(item,bay_parts).
            if bay_found:length > 0 {
                local branch is payload_branch(item).
                local mass_sum is 0.
                local own_craft is false.
                for member in branch {
                    set mass_sum to mass_sum+member:mass.
                    if member:uid = core:part:uid { set own_craft to true. }
                }
                if not own_craft {
                    local depth is 0.
                    local seek is item.
                    until not seek:hasparent { set seek to seek:parent. set depth to depth+1. }
                    local entry is lex("release",item,"root",item:children[0],"bay",bay_found[0],
                        "name",payload_name(branch),"mass",mass_sum,"parts",branch:length,"depth",depth).
                    local place is 0.
                    until place >= found:length or found[place]["depth"] < depth { set place to place+1. }
                    found:insert(place,entry).
                }
            }
        }
    }
    return found.
}

// A probe core names the payload, else its heaviest part.
function payload_name {
    parameter branch.
    local best is branch[0].
    for member in branch {
        if member:hasmodule("ModuleCommand") { return member:title. }
        if member:mass > best:mass { set best to member. }
    }
    return best:title.
}

// "" or why nothing may be let go here and now.
function payload_problem {
    if not list("ORBITING","SUB_ORBITAL","ESCAPING"):contains(ship:status) { return "Payload can only be released in space.". }
    if ship:body:atm:exists and ship:altitude < ship:body:atm:height { return "Payload can only be released above the atmosphere.". }
    if ship:periapsis < (choose ship:body:atm:height if ship:body:atm:exists else 0) {
        return "This orbit does not stay in space: the payload would fall. Raise the periapsis first.".
    }
    if ship:monopropellant < payload_flight["minimum_mono"] {
        return "Only "+round(ship:monopropellant)+" units of monopropellant: "+payload_flight["minimum_mono"]+" are needed to move away.".
    }
    return "".
}

// Opens or closes one bay and waits for its doors. True when the doors stand as asked.
function payload_doors {
    parameter bay_part, wanted_open.
    local doors is bay_part:getmodule("ModuleAnimateGeneric").
    // An open bay offers "close" and a closed one "open"; while they move, neither counts.
    local wanted_event is choose "open" if wanted_open else "close".
    local done_event is choose "close" if wanted_open else "open".
    if doors:hasevent(wanted_event) {
        doors:doevent(wanted_event).
        flight_log_event("payload_doors",wanted_event+"|bay="+bay_part:title).
        wait AVES["Takeoff"]["bay_door_seconds"].
    }
    return doors:hasevent(done_event).
}

// Speed of Poseidon against the payload that is wanted now. OFFSET is where the payload is
// from the place it was let go, as seen from Poseidon; OUT_AXIS is the way out of the bay.
function payload_departure_velocity {
    parameter offset, out_axis, standoff.
    local out_distance is vdot(offset,out_axis).
    local beside is offset-out_axis*out_distance.
    local limits is payload_flight.
    local out_speed is limits["clear_speed"].
    if out_distance > limits["clear_distance"] {
        set out_speed to max(0.05,min(limits["away_speed"],0.05*(standoff-out_distance)+0.05)).
        // Beside the way out nothing is in the way any more, and the correction costs fuel.
        return -out_axis*out_speed.
    }
    local side_velocity is beside*limits["side_gain"].
    if side_velocity:mag > limits["side_speed"] { set side_velocity to side_velocity:normalized*limits["side_speed"]. }
    // Following the payload sideways: Poseidon moves to where the payload is above the bay again.
    return side_velocity-out_axis*out_speed.
}

// Lets PAYLOAD go and moves away from it to STANDOFF metres. CANCELLED is asked until the
// release; after it the craft always moves away. Returns
// lex("ok","text","craft" (list with the new vessel)). ALONG_NORMAL turns the bay to the orbit normal
// first: a later burn along the orbit then neither meets the payload nor blows at it.
function payload_release {
    parameter payload, standoff, along_normal, report is { parameter phase_text, detail_text. }, cancelled is { return false. }.
    local item is payload["release"].
    local payload_root is payload["root"].
    local mass_before is ship:mass.
    local result is lex("ok",false,"text","","craft",list()).
    report:call("Opening the cargo bay",payload["bay"]:title).
    if not payload_doors(payload["bay"],true) { set result["text"] to "The cargo bay does not open.". return result. }

    set ship:control:pilotmainthrottle to 0.
    SAS OFF.
    RCS ON.
    local give_up_s is 90.
    local hold_direction is ship:facing.
    if along_normal {
        set hold_direction to lookdirup(ship:velocity:orbit,vcrs(ship:velocity:orbit,ship:position-ship:body:position)).
        set give_up_s to 300.
    }
    lock steering to hold_direction.
    report:call("Holding still","Waiting until the craft does not turn").
    local still_since is time:seconds.
    local give_up_ut is time:seconds+give_up_s.
    until time:seconds-still_since > 3 {
        if cancelled:call() { set result["text"] to "cancelled". unlock steering. return result. }
        if ship:angularvel:mag*constant:radtodeg > payload_flight["settle_rate"] or
            vang(ship:facing:forevector,hold_direction:forevector)+vang(ship:facing:topvector,hold_direction:topvector) > 4 { set still_since to time:seconds. }
        if time:seconds > give_up_ut {
            set result["text"] to "The craft does not come to rest.".
            unlock steering.
            return result.
        }
        wait 0.
    }

    local release_event is payload_release_event(item).
    if release_event:length = 0 { set result["text"] to "The payload has no release any more.". unlock steering. return result. }
    flight_log_event("payload_release_command","name="+payload["name"]+"|by="+release_event[1]+"|mass_t="+round(payload["mass"],3)+
        "|rate_deg_s="+round(ship:angularvel:mag*constant:radtodeg,3)+"|mono="+round(ship:monopropellant,1)+"|ship_mass="+round(mass_before,3)).
    release_event[0]:doevent(release_event[1]).
    local released_ut is time:seconds.
    wait until payload_root:ship <> ship or time:seconds > released_ut+5.
    if payload_root:ship = ship { set result["text"] to "The payload did not come loose.". unlock steering. return result. }
    wait 0.
    local free_craft is payload_root:ship.
    result["craft"]:add(free_craft).
    // The centre of mass of Poseidon jumped with the release: everything is measured from here.
    local out_axis is ship:facing:topvector.
    local start_place is ship:facing:inverse*payload_root:position.
    flight_log_event("payload_released","craft="+free_craft:name+"|mass_t="+round(free_craft:mass,3)+"|ship_mass="+round(ship:mass,3)+
        "|speed="+round((free_craft:velocity:orbit-ship:velocity:orbit):mag,3)).

    local phase is "clear".
    local phase_ut is time:seconds.
    local next_log is 0.
    local offset is v(0,0,0).
    until phase = "done" {
        set offset to payload_root:position-ship:facing*start_place.
        local approach_velocity is ship:velocity:orbit-free_craft:velocity:orbit.
        local out_distance is vdot(offset,out_axis).
        local wanted is payload_departure_velocity(offset,out_axis,standoff).
        if phase = "clear" and out_distance > payload_flight["clear_distance"] {
            set phase to "away".
            flight_log_event("payload_clear","seconds="+round(time:seconds-released_ut,1)+"|out="+round(out_distance,2)+
                "|beside="+round(vxcl(out_axis,offset):mag,2)).
        }
        if phase = "away" and out_distance > standoff-2 { set phase to "stop". set phase_ut to time:seconds. }
        if phase = "stop" {
            set wanted to v(0,0,0).
            if approach_velocity:mag < 0.05 or time:seconds > phase_ut+60 { set phase to "done". }
        }
        // It hangs in the bay, or on a door: pushing on would only drag it along.
        if phase = "clear" and time:seconds > released_ut+payload_flight["stuck_seconds"] and out_distance < 1.5 {
            undock_zero_translation().
            flight_log_event("payload_stuck","out="+round(out_distance,2)+"|beside="+round(vxcl(out_axis,offset):mag,2)).
            set result["text"] to "The payload is loose but does not leave the bay. The doors stay open.".
            unlock steering.
            return result.
        }
        if time:seconds > released_ut+600 { set phase to "done". }
        undock_apply_translation(choose v(0,0,0) if phase = "done" else wanted-approach_velocity).
        if time:seconds > next_log {
            set next_log to time:seconds+(choose 1 if phase = "clear" else 5).
            flight_log_event("payload_departure","phase="+phase+"|out="+round(out_distance,2)+"|beside="+round(vxcl(out_axis,offset):mag,2)+
                "|speed="+round(approach_velocity:mag,3)+"|mono="+round(ship:monopropellant,1)+
                "|pointing_error="+round(vang(ship:facing:forevector,hold_direction:forevector),2)).
            report:call(choose "Leaving the payload" if phase <> "stop" else "Stopping",
                round(out_distance,1)+" of "+round(standoff)+" m, "+round(approach_velocity:mag,2)+" m/s").
        }
        wait 0.
    }
    undock_zero_translation().
    unlock steering.
    set result["ok"] to vdot(offset,out_axis) > standoff-5.
    set result["text"] to choose free_craft:name+" released" if result["ok"] else "Released, but the distance was not reached.".
    return result.
}

// The cheaper way round to a place ANGLE degrees along the same orbit: ahead or behind.
// Released craft stay where they are, so both directions fill the ring.
function payload_spacing_plan {
    parameter angle, orbits.
    local best is lex("ok",false,"reason","No phasing orbit fits.").
    local best_dv is 1e30.
    for signed_angle in list(angle,-angle) {
        local plan is plan_phase_orbit(lex("angle",signed_angle,"orbits",orbits)).
        if plan["ok"] {
            local dv is 0.
            for burn in plan["burns"] { set dv to dv+burn["dv"]. }
            if dv < best_dv { set best to plan. set best_dv to dv. set best["angle"] to signed_angle. set best["total_dv"] to dv. }
        } else if not best["ok"] { set best["reason"] to plan["reason"]. }
    }
    return best.
}
