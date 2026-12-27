// Poseidon maneuver-node adapter used by all flight programs. Planning lives in
// lib_orbital_nodes.ks; the coast, the warp and the burn in node_executor.ks.
RUNONCEPATH("0:/Libraries/lib_orbital_nodes.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/flight_log.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/node_executor.ks").

// Why the last node was not flown, "" after a finished burn.
global POS_NODE_LAST_REASON is "".
// A smaller burn (m/s) is dropped, not flown. Planners must not call it done.
global POS_NODE_MINIMUM_DV is 0.1.

function pos_node_reject {
    parameter reason, detail, advice.
    set POS_NODE_LAST_REASON to reason.
    flight_log_event("maneuver_rejected","reason="+reason+detail).
    print "Maneuver retained: "+advice.
    return false.
}

// Executes the next node with the engines the caller has lit. True only when
// the burn was flown to its residual; every other end keeps the node.
// GUARD is a delegate that returns "" or a reason to stop, asked every loop.
function pos_execute_node {
    parameter warp_to_node is true, guard is { return "". }.
    set POS_NODE_LAST_REASON to "no_node".
    lock throttle to 0.
    set ship:control:pilotmainthrottle to 0.
    if not hasnode {
        flight_log_event("maneuver_rejected","reason=no_node").
        return false.
    }
    local maneuver is nextnode.
    local node_dv is maneuver:deltav:mag.
    if node_dv < POS_NODE_MINIMUM_DV {
        flight_log_event("maneuver_no_burn_needed","dv="+node_dv).
        remove maneuver.
        set POS_NODE_LAST_REASON to "".
        // Callers read HASNODE/NEXTNODE next; both stay cached for this tick.
        wait 0.
        return true.
    }
    // Poseidon activates its selected engines before reaching this adapter.
    local engine_data is pos_node_engines().
    local burn_plan is pos_node_burn_plan(node_dv,ship:mass,engine_data).
    if ship:availablethrust <= 0 or not burn_plan["ok"] {
        return pos_node_reject("no_active_engine_thrust","","activate engines before execution.").
    }
    if engine_data["only_nerv"] and ship:liquidfuel*0.005 < burn_plan["fuel_mass"]*0.98 {
        return pos_node_reject("insufficient_fuel","|needed_t="+round(burn_plan["fuel_mass"],3)+"|liquid_fuel="+round(ship:liquidfuel,1),
            "not enough liquid fuel for this burn.").
    }
    if maneuver:eta <= burn_plan["lead"]+10 {
        return pos_node_reject("insufficient_lead_time","|eta="+maneuver:eta+"|half_burn_s="+burn_plan["lead"],
            "insufficient time to start this burn.").
    }
    local before is lex("apoapsis",ship:apoapsis,"periapsis",ship:periapsis,"inclination",ship:orbit:inclination).
    local predicted is pos_node_predicted_orbit(maneuver).
    local evidence is lex("phase","aligning","next_sample",0,"remaining_dv",node_dv,"burn_seen",false).
    flight_log_event("maneuver_execute_requested","ut="+maneuver:time+"|dv="+node_dv+"|half_burn_s="+burn_plan["lead"]+
        "|burn_s="+burn_plan["duration"]+"|thrust="+engine_data["thrust"]+"|mass="+ship:mass+"|warp="+warp_to_node+"|executor=pos").
    local observe is {
        parameter phase, pointing_error.
        if ship:thrust > 0 { set evidence["burn_seen"] to true. }
        set evidence["remaining_dv"] to maneuver:deltav:mag.
        flight_log_maneuver_observe(maneuver,burn_plan["lead"],evidence).
    }.
    rcs off.
    local coast is pos_node_coast(maneuver,burn_plan["lead"],
        lex("warp",warp_to_node,"tick",observe,"guard",guard,"burn_s",burn_plan["duration"],"keep_window",true)).
    local completed is false.
    local reason is coast["reason"].
    if coast["ok"] {
        local burn is pos_node_burn(maneuver,burn_plan,lex("tick",observe,"guard",guard)).
        set completed to burn["ok"].
        set reason to burn["reason"].
        set evidence["remaining_dv"] to burn["residual"].
        if completed {
            remove maneuver.
            wait 0.
        }
        pos_node_log_result(before,predicted,burn).
    }
    pos_node_ui_close().
    lock throttle to 0.
    set ship:control:pilotmainthrottle to 0.
    unlock steering.
    sas off.
    if defined dap { dap:setup(). }
    set POS_NODE_LAST_REASON to choose "" if completed else reason.
    if not completed { print "Maneuver not completed. "+pos_node_reason_text(reason)+". The node is kept.". }
    flight_log_event("maneuver_execution_returned","completed="+completed+"|reason="+reason+"|warp_segments="+coast["segments"]+
        "|burn_seen="+evidence["burn_seen"]+"|last_remaining_dv="+evidence["remaining_dv"]+"|apoapsis="+ship:apoapsis+
        "|periapsis="+ship:periapsis+"|inclination="+ship:orbit:inclination).
    return completed.
}
