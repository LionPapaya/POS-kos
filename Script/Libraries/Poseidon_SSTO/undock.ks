// Libraries/Poseidon_SSTO/undock.ks
// Helpers for the undock-and-depart program (Poseidon_SSTO_Undock.ks).
// RCS translation only; the main engines are never commanded here.

function undock_limit {
    parameter value, limit.
    return max(-limit,min(limit,value)).
}

function undock_port_is_docked {
    parameter port.
    if port:hassuffix("haspartner") and port:haspartner { return true. }
    // "Acquire" is the magnet-capture state before docking, not a docked port.
    return port:state:contains("Docked").
}

// First docked port on this vessel, or 0.
function undock_find_docked_port {
    for port in ship:dockingports {
        if undock_port_is_docked(port) { return port. }
    }
    return 0.
}

// Prefer the inline Mk2 port, as the docking program does.
function undock_find_ready_port {
    local fallback is 0.
    for port in ship:dockingports {
        local description is (port:name + " " + port:title):tolower.
        if description:contains("mk2") or description:contains("inline") { return port. }
        if fallback = 0 { set fallback to port. }
    }
    return fallback.
}

// Release a docked port. kOS 1.4 has DockingPort:UNDOCK; the module event is
// a fallback for other builds. DOEVENT aborts the program when the event is
// missing or inactive, so check first. Returns the method used, or "" if none.
function undock_release_port {
    parameter port.
    if port:hassuffix("undock") {
        port:undock().
        return "port_undock".
    }
    local release_failure is "no_module".
    if port:hassuffix("getmodule") and port:hasmodule("ModuleDockingNode") {
        local node_module is port:getmodule("ModuleDockingNode").
        if node_module:hasevent("undock") {
            node_module:doevent("undock").
            return "module_event".
        }
        set release_failure to "no_event".
    }
    flight_log_event("undock_command_unavailable","reason="+release_failure+"|port="+port:title).
    return "".
}

// Closest other vessel within max_range metres, or 0.
function undock_nearest_vessel {
    parameter max_range.
    local best is 0.
    local best_range is max_range.
    list targets in undock_candidates.
    for candidate in undock_candidates {
        if candidate <> ship {
            local port_range is candidate:position:mag.
            if port_range < best_range {
                set best to candidate.
                set best_range to port_range.
            }
        }
    }
    return best.
}

// Proportional RCS translation on the ship axes (velocity error in m/s).
function undock_apply_translation {
    parameter velocity_error, gain is 2, control_limit is 1, deadband is 0.02.
    local fore is vdot(velocity_error,ship:facing:forevector)*gain.
    local starboard is vdot(velocity_error,ship:facing:starvector)*gain.
    local top is vdot(velocity_error,ship:facing:topvector)*gain.
    if abs(fore) < deadband { set fore to 0. }
    if abs(starboard) < deadband { set starboard to 0. }
    if abs(top) < deadband { set top to 0. }
    set ship:control:fore to undock_limit(fore,control_limit).
    set ship:control:starboard to undock_limit(starboard,control_limit).
    set ship:control:top to undock_limit(top,control_limit).
}

function undock_zero_translation {
    set ship:control:fore to 0.
    set ship:control:starboard to 0.
    set ship:control:top to 0.
}
