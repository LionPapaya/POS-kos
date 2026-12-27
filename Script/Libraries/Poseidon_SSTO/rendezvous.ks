// Same-body orbital rendezvous for Poseidon.
//
// This is deliberately a live-flight adapter around RSVP's Lambert planner:
// RSVP owns the transfer mathematics, while this file owns the operational
// checks, burn execution, logging, and the docking handoff contract.
RUNONCEPATH("0:/Libraries/rsvp/main.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/flight_log.ks").
RUNONCEPATH("0:/Libraries/lib_vacstr.ks").

// Direct-ascent insertion model: where the vehicle is when its insertion burn
// starts, as measured from KSP flights. A table of lists (apoapsis altitude m,
// seconds after the launch command, degrees flown in the orbit plane) in
// ascending altitude; values between rows are interpolated and values outside
// are extrapolated along the nearest segment.
function rendezvous_insertion_model {
    parameter table, insertion_altitude.
    if table:length = 1 { return lex("seconds",table[0][1],"degrees",table[0][2]). }
    local low is 0.
    for index in range(0,table:length-1) {
        if insertion_altitude >= table[index][0] { set low to min(index,table:length-2). }
    }
    local row_a is table[low].
    local row_b is table[low+1].
    local fraction is (insertion_altitude-row_a[0])/max(1,row_b[0]-row_a[0]).
    return lex("seconds",row_a[1]+fraction*(row_b[1]-row_a[1]),
        "degrees",row_a[2]+fraction*(row_b[2]-row_a[2])).
}

// Launch-window geometry for a direct ascent. All vectors are measured from
// the body centre in the same frame. site_vector is the launch site now,
// target_vector/target_velocity the target now, target_at_insertion the target
// where it will be when the vehicle reaches insertion, and insertion_degrees
// the angle the vehicle flies in its orbit plane before insertion.
//   plane_error: degrees the site lies above (+) or below (-) the target plane.
//   phase_error: degrees the target is ahead (+) of the vehicle's expected
//                insertion point; zero is a coorbital arrival.
// Extra seconds before insertion when the climb-out must first turn toward the
// orbit heading: scales with the heading change up to a full reversal, and only
// applies when the ascent will run its alignment step.
function rendezvous_alignment_delay {
    parameter heading_error, alignment_threshold, route_valid, full_turn_seconds.
    if not route_valid and heading_error <= alignment_threshold { return 0. }
    return full_turn_seconds*min(1,max(0,heading_error)/180).
}

function rendezvous_gate_state {
    parameter site_vector, target_vector, target_velocity, target_at_insertion, insertion_degrees.
    local plane_normal is vcrs(target_vector,target_velocity):normalized.
    local site_height is vdot(site_vector,plane_normal)/max(1,site_vector:mag).
    local plane_error is arcsin(max(-1,min(1,site_height))).
    local flat_site is vxcl(plane_normal,site_vector).
    local flat_target is vxcl(plane_normal,target_at_insertion).
    local lead is arctan2(vdot(vcrs(flat_site,flat_target),plane_normal),vdot(flat_site,flat_target)).
    local phase_error is lead-insertion_degrees.
    until phase_error <= 180 { set phase_error to phase_error-360. }
    until phase_error > -180 { set phase_error to phase_error+360. }
    return lex("plane_error",plane_error,"phase_error",phase_error).
}

// Conservative seconds until the launch gate can open: the site reaches the
// target plane no faster than the body spins, and the phase closes no faster
// than the target's fastest angular rate plus the body spin. Zero when open.
function rendezvous_window_margin {
    parameter plane_error, phase_error, plane_limit, phase_limit, phase_rate, body_rate.
    if abs(plane_error) > plane_limit { return (abs(plane_error)-plane_limit)/max(0.00001,body_rate). }
    return max(0,abs(phase_error)-phase_limit)/max(0.00001,phase_rate).
}

// Rails warp rate while holding on the ground for the window. KSP takes a
// second or two of real time to bring the rate back to 1x (flight 53 sailed
// through a 1 degree gate at 50x), so a rate is used only while the margin
// holds three real seconds of that rate. The window is then entered at 1x.
function rendezvous_window_warp_rate {
    parameter margin_seconds, ground_hold.
    if not ground_hold { return 1. }
    local rate is 1.
    for candidate in list(5,10,50,100,1000,10000,100000) {
        if margin_seconds >= candidate*3 { set rate to candidate. }
    }
    return rate.
}

// Signed in-plane angle (degrees) from the ship's burn point r1 to the target's
// position at time t, positive when the target is ahead along the ship's motion.
function rendezvous_lead_angle {
    parameter target_vessel, r1, plane_normal, at_time.
    local flat_target is vxcl(plane_normal,positionat(target_vessel,at_time)-ship:body:position).
    return arctan2(vdot(vcrs(r1,flat_target),plane_normal),vdot(r1,flat_target)).
}

// Phasing plan for two vessels that already share (nearly) one orbit, which is
// what a direct ascent delivers. One burn along the velocity at burn_ut changes
// the period so that the ship is back at the burn point after N revolutions at
// the moment the target passes it; a second burn there matches velocities.
// Lambert/RSVP is degenerate for this geometry (a one-orbit transfer between
// almost the same point picks an arbitrary plane and wastes tens of m/s on a
// plane change), so near-coorbital cases use this instead.
// floor_radius is the lowest radius the phasing orbit may reach; the plan is
// rejected when the target's orbit is not close enough to the ship's for the
// arrival burn to be small (miss_limit m of position, dv_limit m/s total).
function rendezvous_phasing_plan {
    parameter target_vessel, burn_ut, floor_radius, maximum_revolutions, miss_limit, dv_limit.
    local result is lex("valid",false,"reason","no_revolution_count_fits").
    local mu is ship:body:mu.
    local r1 is positionat(ship,burn_ut)-ship:body:position.
    local v1 is velocityat(ship,burn_ut):orbit.
    local plane_normal is vcrs(r1,v1):normalized.
    local target_period is target_vessel:orbit:period.
    local lead_now is rendezvous_lead_angle(target_vessel,r1,plane_normal,burn_ut).
    local best_cost is 1e9.
    for revolutions in range(1,maximum_revolutions+1) {
        // Two ways to meet: close the gap forwards, or let the target come round.
        for lead_choice in list(lead_now,lead_now-360) {
            local phasing_period is target_period*(revolutions-lead_choice/360)/revolutions.
            // Refine the closed-form guess against the target's real position.
            for pass in range(0,3) {
                local remaining is rendezvous_lead_angle(target_vessel,r1,plane_normal,burn_ut+revolutions*phasing_period).
                if remaining > 180 { set remaining to remaining-360. }
                if remaining < -180 { set remaining to remaining+360. }
                set phasing_period to phasing_period-remaining/360*target_period/revolutions.
            }
            local semi_major is (mu*(phasing_period/(2*constant:pi))^2)^(1/3).
            local radius_here is r1:mag.
            local speed_squared is mu*(2/radius_here-1/semi_major).
            if speed_squared > 0 and phasing_period > 0 {
                // The burn keeps the direction of flight. Away from an apsis that direction climbs or
                // falls, and the periapsis lies below both the burn point and the far side.
                local angular_momentum is vcrs(r1,v1:normalized*sqrt(speed_squared)):mag.
                local lowest is semi_major*(1-sqrt(max(0,1-angular_momentum^2/(mu*semi_major)))).
                if lowest >= floor_radius {
                    local burn_dv is v1:normalized*(sqrt(speed_squared)-v1:mag).
                    local arrival_ut is burn_ut+revolutions*phasing_period.
                    local arrival_velocity is v1+burn_dv.
                    local arrival_gap is (r1-(positionat(target_vessel,arrival_ut)-ship:body:position)):mag.
                    local match_dv is (velocityat(target_vessel,arrival_ut):orbit-arrival_velocity):mag.
                    local cost is burn_dv:mag+match_dv.
                    // Prefer the cheapest plan; each extra revolution is worth ~4 m/s
                    // of patience (about 90 game minutes at low orbit).
                    if arrival_gap <= miss_limit and cost <= dv_limit and cost+revolutions*4 < best_cost {
                        set best_cost to cost+revolutions*4.
                        set result to lex("valid",true,"reason","ok","burn_ut",burn_ut,"burn_dv",burn_dv,
                            "arrival_ut",arrival_ut,"revolutions",revolutions,"period",phasing_period,
                            "gap",arrival_gap,"cost",cost,"lead",lead_now,"lowest_radius",lowest).
                    }
                }
            }
        }
    }
    return result.
}

// Try a phasing plan for a near-coorbital target and, when one fits, create the
// departure node plus a placeholder arrival node (rendezvous_midcourse rebuilds
// the arrival burn from the real post-departure orbit). Returns the plan lexicon;
// "valid" is false (and no node exists) when RSVP/Lambert should be used instead.
function rendezvous_phasing_nodes {
    parameter target_vessel.
    local plan is lex("valid",false,"reason","not_coorbital").
    local ship_normal is vcrs(ship:position-ship:body:position,ship:velocity:orbit):normalized.
    local target_normal is vcrs(target_vessel:position-ship:body:position,target_vessel:velocity:orbit):normalized.
    local plane_angle is vang(ship_normal,target_normal).
    local semi_major_gap is abs(ship:orbit:semimajoraxis-target_vessel:orbit:semimajoraxis).
    if plane_angle <= 3 and semi_major_gap <= 30000 {
        local burn_ut is time:seconds+180.
        local floor_radius is ship:body:radius+ship:body:atm:height+10000.
        set plan to rendezvous_phasing_plan(target_vessel,burn_ut,floor_radius,6,30000,80).
        if plan["valid"] {
            local prograde_dv is plan["burn_dv"]:mag.
            if vdot(plan["burn_dv"],velocityat(ship,burn_ut):orbit) < 0 { set prograde_dv to -prograde_dv. }
            for old_node in allnodes { remove old_node. }
            add node(plan["burn_ut"],0,0,prograde_dv).
            add node(plan["arrival_ut"],0,0,0).
        }
    }
    local detail is "valid="+plan["valid"]+"|reason="+plan["reason"]+"|plane_angle_deg="+round(plane_angle,2)+
        "|sma_gap_m="+round(semi_major_gap,0).
    if plan["valid"] {
        set detail to detail+"|lead_deg="+round(plan["lead"],2)+"|revolutions="+plan["revolutions"]+
            "|burn_dv="+round(plan["burn_dv"]:mag,3)+"|cost="+round(plan["cost"],3)+"|gap_m="+round(plan["gap"],1)+
            "|periapsis_m="+round(plan["lowest_radius"]-ship:body:radius)+"|floor_m="+round(plan["lowest_radius"]-floor_radius).
    }
    flight_log_event("rendezvous_phasing",detail).
    return plan.
}

// Where to stop, seen from the target: STANDOFF metres back on the way the ship comes. Aimed at the
// target itself, flight 739 stopped 14 m from another Poseidon, which is 22 m long.
function rendezvous_stop_offset {
    parameter target_vessel, arrival_ut, standoff, arrival_velocity.
    local closing is arrival_velocity-velocityat(target_vessel,arrival_ut):orbit.
    if closing:mag < 0.1 { set closing to velocityat(target_vessel,arrival_ut):orbit. }
    return closing:normalized*(-standoff).
}

// Predicted distance (m) from the stopping place at arrival_ut if the ship follows its current orbit.
function rendezvous_predicted_miss {
    parameter target_vessel, arrival_ut, stop_offset.
    return (positionat(ship,arrival_ut)-positionat(target_vessel,arrival_ut)-stop_offset):mag.
}

// Closest distance (m) to the target on the way to the arrival burn, for a path that is straight there.
function rendezvous_clearance {
    parameter target_vessel, arrival_ut.
    local gap is positionat(ship,arrival_ut)-positionat(target_vessel,arrival_ut).
    local closing is velocityat(ship,arrival_ut):orbit-velocityat(target_vessel,arrival_ut):orbit.
    if closing:mag < 0.1 or vdot(gap,closing) <= 0 { return gap:mag. }
    return vxcl(closing,gap):mag.
}

// Mid-course correction between the two transfer burns. The departure burn is
// executed with a small error that grows with the coast, so re-solve the
// Lambert transfer from the actual orbit to the target's arrival position and
// burn the (small) difference early. The arrival node is always rebuilt from
// the actual orbit, so its dv also absorbs whatever error remains. Needs the
// arrival node as the next node. Returns the miss before/after and the dv.
function rendezvous_midcourse {
    parameter target_vessel, skip_miss_m, minimum_dv, maximum_dv, standoff is 0.
    local result is lex("applied",false,"miss_before",-1,"miss_after",-1,"dv",0,"reason","").
    if not hasnode {
        set result["reason"] to "no_arrival_node".
        return result.
    }
    local arrival_ut is nextnode:time.
    // Predictions must not see the planned arrival node.
    for old_node in allnodes { remove old_node. }
    local stop_offset is rendezvous_stop_offset(target_vessel,arrival_ut,standoff,velocityat(ship,arrival_ut):orbit).
    set result["miss_before"] to rendezvous_predicted_miss(target_vessel,arrival_ut,stop_offset).
    local lead_s is arrival_ut-time:seconds.
    if lead_s < 400 { set result["reason"] to "arrival_too_close". }
    else if result["miss_before"] < skip_miss_m { set result["reason"] to "miss_within_limit". }
    // Near enough and clear of the target, only not at the chosen place: no burn for that.
    // The size of a craft that is not loaded is unknown, so clear means nearly the standoff itself.
    else if standoff > 0 and rendezvous_predicted_miss(target_vessel,arrival_ut,v(0,0,0)) < 1.5*standoff and
        rendezvous_clearance(target_vessel,arrival_ut) > 0.9*standoff { set result["reason"] to "clear_of_target". }
    else {
        local correction_ut is time:seconds+max(150,min(600,lead_s*0.1)).
        local state_position is positionat(ship,correction_ut)-ship:body:position.
        local state_velocity is velocityat(ship,correction_ut):orbit.
        local target_position is positionat(target_vessel,arrival_ut)-ship:body:position.
        local best_dv is v(0,0,0).
        local best_mag is 1e9.
        // The correction changes the direction of the arrival, so the stopping place is set once more.
        local aims is choose list(1,2) if standoff > 0 else list(1).
        for aim in aims {
            local arrival_velocity is v(0,0,0).
            set best_mag to 1e9.
            for flip in list(false,true) {
                local solution is rsvp:lambert(state_position,target_position+stop_offset,arrival_ut-correction_ut,ship:body:mu,flip).
                local candidate is solution:v1-state_velocity.
                if candidate:mag < best_mag {
                    set best_mag to candidate:mag.
                    set best_dv to candidate.
                    if standoff > 0 { set arrival_velocity to solution:v2. }
                }
            }
            if standoff > 0 and aim = 1 {
                set stop_offset to rendezvous_stop_offset(target_vessel,arrival_ut,standoff,arrival_velocity).
            }
        }
        set result["dv"] to best_mag.
        if best_mag < max(minimum_dv,POS_NODE_MINIMUM_DV) {
            set result["reason"] to "correction_below_minimum".
        } else if best_mag > maximum_dv {
            set result["reason"] to "correction_dv_above_maximum".
        } else {
            rsvp:create_maneuver(ship,correction_ut,best_dv).
            flight_log_event("rendezvous_midcourse_planned","ut="+round(correction_ut,1)+"|dv="+round(best_mag,3)+
                "|miss_before_m="+round(result["miss_before"],1)).
            // NEXTNODE may still hold the arrival node removed above: kOS caches
            // it until the next physics tick. NOT FLOWN.
            wait 0.
            if pos_execute_node() {
                set result["applied"] to true.
                set result["reason"] to "applied".
            } else {
                for old_node in allnodes { remove old_node. }
                set result["reason"] to choose "cancelled" if POS_NODE_LAST_REASON = "pilot_abort" else "correction_burn_failed".
            }
        }
    }
    set result["miss_after"] to rendezvous_predicted_miss(target_vessel,arrival_ut,stop_offset).
    // Rebuild the arrival burn from the actual orbit.
    local arrival_dv is velocityat(target_vessel,arrival_ut):orbit-velocityat(ship,arrival_ut):orbit.
    rsvp:create_maneuver(ship,arrival_ut,arrival_dv).
    // The caller executes NEXTNODE; drop the cached, already removed node first.
    wait 0.
    flight_log_event("rendezvous_midcourse","reason="+result["reason"]+"|applied="+result["applied"]+
        "|miss_before_m="+round(result["miss_before"],1)+"|miss_after_m="+round(result["miss_after"],1)+
        "|standoff_m="+standoff+"|correction_dv="+round(result["dv"],3)+
        "|minimum_dv="+max(minimum_dv,POS_NODE_MINIMUM_DV)+"|arrival_dv="+round(arrival_dv:mag,3)+
        "|arrival_ut="+round(arrival_ut,1)).
    return result.
}

function rendezvous_same_body {
    parameter target_vessel, options is lex().
    local result is lex("success",false,"docking_ready",false,"reason","invalid_target").
    local docking_distance is 1000.
    // The docking program rejects 5 m/s or more, so leave a small margin.
    local docking_relative_speed is 4.5.
    if options:haskey("docking_distance") { set docking_distance to options["docking_distance"]. }
    if options:haskey("docking_relative_speed") { set docking_relative_speed to options["docking_relative_speed"]. }

    if target_vessel = 0 or not target_vessel:istype("vessel") {
        flight_log_event("rendezvous_rejected","reason=target_is_not_a_vessel").
        return result.
    }
    if target_vessel = ship {
        flight_log_event("rendezvous_rejected","reason=target_is_active_vessel").
        return result.
    }
    if target_vessel:body <> ship:body {
        set result["reason"] to "target_is_not_orbiting_current_body".
        flight_log_event("rendezvous_rejected","reason="+result["reason"]).
        return result.
    }
    if ship:orbit:eccentricity >= 1 or target_vessel:orbit:eccentricity >= 1 {
        set result["reason"] to "both_vessels_must_be_in_closed_orbits".
        flight_log_event("rendezvous_rejected","reason="+result["reason"]).
        return result.
    }

    local initial_distance is (target_vessel:position-ship:position):mag.
    local initial_relative_speed is (target_vessel:velocity:orbit-ship:velocity:orbit):mag.
    flight_log_capture_rendezvous(target_vessel,"planning",0,false).
    flight_log_event("rendezvous_target","name="+target_vessel:name+"|body="+ship:body:name+"|distance_m="+round(initial_distance,1)+"|relative_speed="+round(initial_relative_speed,2)).

    // Let RSVP search one current-orbit period for an inexpensive same-body
    // intercept.  Creating both nodes means the second burn matches the
    // target velocity rather than merely flying past it.
    local transfer_options is lex(
        "create_maneuver_nodes","both",
        "earliest_departure",time:seconds+120,
        "search_duration",ship:orbit:period,
        "search_interval",max(30,ship:orbit:period/48),
        "max_time_of_flight",ship:orbit:period*2,
        "verbose",true
    ).
    // A direct ascent leaves the ship nearly coorbital with the target, which
    // is where Lambert is degenerate; use a coplanar phasing plan there.
    local phasing is rendezvous_phasing_nodes(target_vessel).
    local plan is lex("success",phasing["valid"]).
    if not phasing["valid"] { set plan to rsvp:goto(target_vessel,transfer_options). }
    if not plan:success {
        set result["reason"] to "transfer_planning_failed".
        flight_log_event("rendezvous_plan_failed","reason="+result["reason"]).
        flight_log_capture_rendezvous(target_vessel,"failed",0,false).
        return result.
    }

    set Lastest_status to "Rendezvous transfer: departure burn".
    flight_log_event("rendezvous_plan_ready","nodes=2|method="+(choose "phasing" if phasing["valid"] else "lambert")).
    flight_log_capture_rendezvous(target_vessel,"departure_burn",2,false).
    flight_log_tick("orbital_maneuver","rendezvous","departure_burn").
    if not pos_execute_node() {
        set result["reason"] to "maneuver_execution_incomplete".
        flight_log_event("rendezvous_burn_failed",result["reason"]).
        flight_log_capture_rendezvous(target_vessel,"failed",0,false).
        return result.
    }

    set Lastest_status to "Rendezvous transfer: mid-course correction".
    flight_log_event("rendezvous_departure_complete","").
    if rendezvous_midcourse(target_vessel,50,0.05,60,100)["reason"] = "cancelled" {
        // The arrival burn stays planned for the pilot.
        set result["reason"] to "maneuver_execution_incomplete".
        flight_log_event("rendezvous_burn_failed","reason=cancelled").
        flight_log_capture_rendezvous(target_vessel,"failed",0,false).
        return result.
    }
    set Lastest_status to "Rendezvous transfer: matching target velocity".
    flight_log_capture_rendezvous(target_vessel,"arrival_burn",1,false).
    flight_log_tick("orbital_maneuver","rendezvous","arrival_burn").
    if not pos_execute_node() {
        set result["reason"] to "maneuver_execution_incomplete".
        flight_log_event("rendezvous_burn_failed",result["reason"]).
        flight_log_capture_rendezvous(target_vessel,"failed",0,false).
        return result.
    }

    local final_distance is (target_vessel:position-ship:position):mag.
    local final_relative_speed is (target_vessel:velocity:orbit-ship:velocity:orbit):mag.
    local ready is final_distance <= docking_distance and final_relative_speed <= docking_relative_speed.
    set result["success"] to ready.
    set result["docking_ready"] to ready.
    set result["distance"] to final_distance.
    set result["relative_speed"] to final_relative_speed.
    if ready {
        set result["reason"] to "docking_handoff_ready".
        set Lastest_status to "Rendezvous complete: ready for docking".
        // Docking accepts a vessel target and will ask for a compatible port.
        // Preserve the rendezvous target so the next program can continue
        // without asking the pilot to select it again in map view.
        set target to target_vessel.
        flight_log_event("rendezvous_docking_handoff","distance_m="+round(final_distance,1)+"|relative_speed="+round(final_relative_speed,2)).
    } else {
        set result["reason"] to "intercept_complete_outside_docking_gate".
        set Lastest_status to "Rendezvous complete: refine before docking".
        flight_log_event("rendezvous_handoff_blocked","distance_m="+round(final_distance,1)+"|relative_speed="+round(final_relative_speed,2)).
    }
    flight_log_capture_rendezvous(target_vessel,"complete",0,ready).
    flight_log_tick("orbital_maneuver","rendezvous","complete").
    return result.
}
