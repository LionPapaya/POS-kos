@lazyglobal off.
// Traffic around a station: which ports fit, and flying around it on a ring.
// The window and the sequence are in Poseidon_SSTO_Station.ks. Design:
// docs/design/station-traffic.md.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/docking_port.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/undock.ks").

global station_flight is lex(
    "margin",15,                // m between the two hulls on the ring, at the least
    "maximum_speed",2,
    "place_gain",0.08,          // m/s against each metre beside the ring
    "place_speed",0.8,
    "join_error",4,             // the lap counts from here on
    "minimum_mono",30).

// ---- ports --------------------------------------------------------------------

function station_port_name {
    parameter port.
    local size_names is lex("size0","small","size1","medium","size2","large").
    local size_name is choose size_names[port:nodetype] if size_names:haskey(port:nodetype) else port:nodetype.
    return (choose port:title if port:tag = "" else port:tag+" ("+port:title+")")+", "+size_name+
        (choose "" if docking_port_usable(port) else ", "+port:state:tolower).
}

// Ports of a craft for the choice in a window. A port that holds another craft is left out;
// a closed one stays, because its cover can be opened. A port that looks at its own hull is left out too.
function station_free_ports {
    parameter craft.
    local found is list().
    for port in craft:dockingports {
        if not port:state:contains("Docked") and not station_port_blocked(craft,port) { found:add(port). }
    }
    return found.
}

// Does something of the craft itself stand in front of the port? The small port of the Block 2 sits in the cargo bay
// and looks along the hull: flights 960, 970 and 972 pressed the two craft together trying to reach it.
function station_port_blocked {
    parameter craft, port.
    local ahead is port:portfacing:vector.
    local mouth is port:nodeposition.
    for piece in craft:parts {
        local offset is piece:position-mouth.
        local along is vdot(offset,ahead).
        if along > 0.6 and (offset-ahead*along):mag < 1 { return true. }
    }
    return false.
}

// "" or why these two do not go together.
function station_pair_problem {
    parameter own_port, goal_port.
    if own_port:nodetype <> goal_port:nodetype {
        return "The two ports differ in size: "+station_port_name(own_port)+" and "+station_port_name(goal_port)+".".
    }
    return "".
}

// The first pair that fits, as two places in the lists: open ports before closed ones.
function station_default_pair {
    parameter own_ports, goal_ports.
    local best is list(0,0).
    local best_score is -1.
    for own_index in range(0,own_ports:length) {
        for goal_index in range(0,goal_ports:length) {
            local own_port is own_ports[own_index].
            local goal_port is goal_ports[goal_index].
            if own_port:nodetype = goal_port:nodetype {
                local score is 0.
                if docking_port_usable(goal_port) { set score to score+2. }
                // The inline port on the back is the one made for it.
                if own_port:name:contains("mk2DockingPort") { set score to score+1. }
                if score > best_score { set best to list(own_index,goal_index). set best_score to score. }
            }
        }
    }
    return best.
}

// ---- the ring -----------------------------------------------------------------

// Radius of the sphere around the centre of mass that holds the whole craft.
function station_craft_radius {
    parameter craft.
    local box is craft:bounds.
    return max(5,(box:abscenter-craft:position):mag+box:extents:mag).
}

// Speed on the ring that is wanted now. OFFSET is the own place as seen from the station,
// RING_NORMAL the axis of the ring. Inside the ring the way leads straight out first.
function station_ring_velocity {
    parameter offset, ring_normal, radius, speed.
    local limits is station_flight.
    local in_plane is vxcl(ring_normal,offset).
    if in_plane:mag < 1 { set in_plane to vcrs(ring_normal,v(0,1,0)). }
    if in_plane:mag < 0.01 { set in_plane to vcrs(ring_normal,v(1,0,0)). }
    local place_error is in_plane:normalized*radius-offset.
    if offset:mag < radius-limits["join_error"]*2 {
        // Straight out: aiming at the ring could cut through the station.
        local outward is choose offset:normalized if offset:mag > 0.1 else in_plane:normalized.
        return outward*limits["place_speed"].
    }
    local place_velocity is place_error*limits["place_gain"].
    if place_velocity:mag > limits["place_speed"] { set place_velocity to place_velocity:normalized*limits["place_speed"]. }
    // Along the ring only as fast as the place on it is held.
    local share is max(0,1-place_error:mag/(limits["join_error"]*2)).
    return place_velocity+vcrs(ring_normal,in_plane):normalized*speed*share.
}

// Around STATION_CRAFT for LAPS rounds at RADIUS metres (0 = as close as is safe) with the nose at it, and stop.
// RING_AXIS is the axis of the ring; the orbit normal gives a ring in the orbit plane.
// Returns lex("ok","text","turned" (degrees),"closest" (m between the centres of mass)).
function station_fly_around {
    parameter station_craft, laps, radius, speed, report is { parameter phase_text, detail_text. }, cancelled is { return false. }.
    local result is lex("ok",false,"text","","turned",0,"closest",1e9).
    local least is station_craft_radius(station_craft)+station_craft_radius(ship)+station_flight["margin"].
    if radius < least { set radius to least. }
    if radius > 900 { set result["text"] to station_craft:name+" is too large to fly around in full physics range.". return result. }
    if ship:monopropellant < station_flight["minimum_mono"] {
        set result["text"] to "Only "+round(ship:monopropellant)+" units of monopropellant.".
        return result.
    }
    set speed to max(0.2,min(station_flight["maximum_speed"],speed)).
    local physics_limits is docking_extend_physics(station_craft).
    set ship:control:pilotmainthrottle to 0.
    SAS OFF.
    RCS ON.
    local nose is ship:facing.
    lock steering to nose.
    local ring_axis is vcrs(ship:velocity:orbit,ship:position-ship:body:position):normalized.
    local offset is -station_craft:position.
    local last_offset is offset.
    local joined is false.
    local started_ut is time:seconds.
    local next_log is 0.
    local time_limit is 600+offset:mag/station_flight["place_speed"]*1.5+laps*2*constant:pi*radius/speed*1.5.
    flight_log_event("station_flyaround_start","target="+station_craft:name+"|radius="+round(radius,1)+"|least="+round(least,1)+
        "|speed="+speed+"|laps="+laps+"|range="+round(offset:mag,1)+"|mono="+round(ship:monopropellant,1)).
    until result["turned"] >= laps*360 {
        if cancelled:call() { set result["text"] to "stopped by the pilot". break. }
        if station_craft:isdead or not station_craft:unpacked { set result["text"] to station_craft:name+" left the physics range". break. }
        // Enough must be left to stop and to leave.
        if ship:monopropellant < station_flight["minimum_mono"]/2 { set result["text"] to "stopped: only "+round(ship:monopropellant)+" units of monopropellant left". break. }
        if time:seconds > started_ut+time_limit { set result["text"] to "the round took too long; check the RCS". break. }
        set offset to -station_craft:position.
        local approach_velocity is ship:velocity:orbit-station_craft:velocity:orbit.
        set nose to lookdirup(-offset,ring_axis).
        set result["closest"] to min(result["closest"],offset:mag).
        if not joined and abs(offset:mag-radius) < station_flight["join_error"] and abs(vdot(offset,ring_axis)) < station_flight["join_error"] {
            set joined to true.
            flight_log_event("station_ring_joined","seconds="+round(time:seconds-started_ut,1)+"|range="+round(offset:mag,1)).
        }
        if joined {
            // Signed, so that a drift back takes the angle away again.
            local step_angle is vang(vxcl(ring_axis,last_offset),vxcl(ring_axis,offset)).
            if vdot(vcrs(last_offset,offset),ring_axis) < 0 { set step_angle to -step_angle. }
            set result["turned"] to result["turned"]+step_angle.
        }
        set last_offset to offset.
        undock_apply_translation(station_ring_velocity(offset,ring_axis,radius,speed)-approach_velocity).
        if time:seconds > next_log {
            set next_log to time:seconds+5.
            flight_log_event("station_ring","turned="+round(result["turned"],1)+"|range="+round(offset:mag,1)+
                "|beside="+round(vdot(offset,ring_axis),2)+"|speed="+round(approach_velocity:mag,3)+
                "|nose_error="+round(vang(ship:facing:forevector,-offset),1)+"|mono="+round(ship:monopropellant,1)).
            report:call(choose "Flying around "+station_craft:name if joined else "Flying to the ring",
                round(max(0,result["turned"]))+" of "+round(laps*360)+" degrees, "+round(offset:mag)+" m away, "+round(ship:monopropellant)+" mono").
        }
        wait 0.
    }
    set result["ok"] to result["text"] = "".
    // Stop next to it whatever ended the round.
    local stop_ut is time:seconds+60.
    until station_craft:isdead or (ship:velocity:orbit-station_craft:velocity:orbit):mag < 0.05 or time:seconds > stop_ut {
        undock_apply_translation(station_craft:velocity:orbit-ship:velocity:orbit).
        wait 0.
    }
    undock_zero_translation().
    unlock steering.
    docking_restore_physics(physics_limits).
    if result["ok"] { set result["text"] to "Flew around "+station_craft:name+", closest "+round(result["closest"])+" m". }
    flight_log_event("station_flyaround_end","ok="+result["ok"]+"|text="+result["text"]+"|turned="+round(result["turned"],1)+
        "|closest="+round(result["closest"],1)+"|seconds="+round(time:seconds-started_ut)+"|mono="+round(ship:monopropellant,1)).
    return result.
}
