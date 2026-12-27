// Orbital maneuver flow: menu choice -> inputs -> plan -> nodes -> review -> burns.
// The windows are in maneuver_windows.ks, the planners in lib_orbital_nodes.ks
// (upstream) and maneuver_planners.ks, the burn executor behind pos_execute_node.
RUNONCEPATH("0:/Libraries/lib_vacstr.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/budget.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/maneuver_windows.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/rsvp_window.ks").
global pos_om_has_planners is exists("0:/Libraries/Poseidon_SSTO/maneuver_planners.ks").
if pos_om_has_planners { RUNONCEPATH("0:/Libraries/Poseidon_SSTO/maneuver_planners.ks"). }

// ---- planning ---------------------------------------------------------------

function pos_om_failure {
    parameter reason.
    return lex("ok",false,"reason",reason,"burns",list(),"notes",list()).
}

// Planner result for one four-element node list, or its failure reason.
function pos_om_single {
    parameter label, node_list.
    if node_list:istype("list") and node_list:length = 4 {
        if node_list[0] > time:seconds {
            return lex("ok",true,"reason","","burns",list(lex("label",label,"node",node_list)),"notes",list()).
        }
    }
    // Upstream reasons look like "[ ORBT ERROR ] : text".
    local reason is pos_planner_reason.
    local cut is reason:find("] :").
    if cut >= 0 { set reason to reason:substring(cut+3,reason:length-cut-3). }
    set reason to reason:trim.
    if reason = "" { set reason to "No burn in the future solves this.". }
    return pos_om_failure(reason).
}

// Delay or altitude that belongs to the chosen burn position.
function pos_om_burn_value {
    parameter v_in.
    if v_in:haskey("delay") { return v_in["delay"]. }
    if v_in:haskey("burn_altitude") { return v_in["burn_altitude"]. }
    return 0.
}

// Semi-major axis asked for by the period and resonance windows.
function pos_om_wanted_axis {
    parameter key, v_in.
    if key = "period" {
        if v_in["set_by"] = "axis" { return v_in["axis"]. }
        return pos_om_period_axis(v_in["period"]).
    }
    local base_period is ship:orbit:period.
    if v_in["base"] = "rotation" { set base_period to abs(ship:body:rotationperiod). }
    if v_in["base"] = "custom" { set base_period to v_in["base_period"]. }
    return pos_om_period_axis(base_period*v_in["ratio"]).
}

// Problems between fields, in plain words. Empty when the inputs make sense.
function pos_om_check {
    parameter key, v_in.
    if v_in:haskey("target") {
        local aim is v_in["target"].
        if key <> "tune_encounter" {
            if aim:orbit:body <> ship:body { return aim:name+" no longer orbits "+ship:body:name+".". }
            if aim:orbit:eccentricity >= 1 { return aim:name+" is not in a closed orbit.". }
        }
    }
    if key = "set_apses" and v_in["shape"] = "elliptical" {
        if v_in["periapsis"] > v_in["apoapsis"] { return "The periapsis must not be higher than the apoapsis.". }
    }
    if key = "apoapsis" and v_in["burn_at"] = "at periapsis" and v_in["altitude"] < ship:periapsis {
        return "The new apoapsis must be above the current periapsis, "+pos_om_km_text(ship:periapsis)+".".
    }
    if key = "apoapsis" and v_in["burn_at"] = "at apoapsis" and v_in["altitude"] < ship:apoapsis {
        return "A burn at the apoapsis can only raise it. To lower it, burn at the periapsis.".
    }
    if key = "periapsis" and v_in["burn_at"] = "at apoapsis" and v_in["altitude"] > ship:apoapsis {
        return "The new periapsis must be below the current apoapsis, "+pos_om_km_text(ship:apoapsis)+".".
    }
    if key = "periapsis" and v_in["burn_at"] = "at periapsis" and v_in["altitude"] > ship:periapsis {
        return "A burn at the periapsis can only lower it. To raise it, burn at the apoapsis.".
    }
    if key = "period" or key = "resonance" {
        // Below half the burn radius no orbit exists and the speed formula fails.
        local burn_height is ship:periapsis.
        if v_in["burn_at"] = "at apoapsis" { set burn_height to ship:apoapsis. }
        if v_in["burn_at"] = "at altitude" { set burn_height to v_in["burn_altitude"]. }
        if v_in["burn_at"] = "after fixed time" {
            set burn_height to (positionat(ship,time:seconds+v_in["delay"])-ship:body:position):mag-ship:body:radius.
        }
        local axis is pos_om_wanted_axis(key,v_in).
        local smallest is ship:body:radius+burn_height/2.
        if axis < smallest {
            return "Too short: the other side of the orbit would be underground. The shortest period is "+
                pos_om_time_text(2*constant:pi*sqrt(smallest^3/ship:body:mu))+".".
        }
        if 2*axis-burn_height-2*ship:body:radius > pos_om_soi_altitude() {
            return "Too long: the orbit would leave "+ship:body:name+"'s sphere of influence.".
        }
    }
    if key = "bielliptic" and v_in["via"] = "chosen" {
        if v_in["intermediate_altitude"] < max(v_in["target_altitude"],ship:apoapsis) {
            return "The highest point must be above both the current and the new orbit.".
        }
    }
    if key = "intercept" and v_in["priority"] <> "fixed" and v_in["latest"] <= v_in["earliest"] {
        return "The latest departure must be after the earliest.".
    }
    if key = "phase_orbit" and v_in["goal"] = "angle" and abs(v_in["angle"]) < 0.1 {
        return "An angle of zero needs no phasing.".
    }
    if key = "split_burn" and allnodes:length > 1 {
        return "Split a burn while it is the only node.".
    }
    if key = "rcs" {
        local current_apsis is ship:apoapsis.
        if v_in["apsis"] = "periapsis" { set current_apsis to ship:periapsis. }
        if abs(current_apsis-v_in[v_in["apsis"]]) <= v_in["tolerance"] {
            return "Already within "+round(v_in["tolerance"])+" m of that altitude.".
        }
    }
    return "".
}

// The target-based planners read the map target.
function pos_om_take_target {
    parameter v_in.
    if not v_in:haskey("target") { return. }
    if hastarget { if target = v_in["target"] { return. } }
    set target to v_in["target"].
    wait 0.
}

// Plan one maneuver from the values of its window. Adds no nodes.
function pos_om_plan {
    parameter key, v_in.
    local plan is pos_om_plan_burns(key,v_in).
    if not plan["ok"] or plan["burns"]:length = 0 { return plan. }
    for burn in plan["burns"] {
        local node_list is burn["node"].
        if sqrt(node_list[1]^2+node_list[2]^2+node_list[3]^2) >= 0.05 { return plan. }
    }
    return pos_om_failure("The orbit already is like this. No burn is needed.").
}

function pos_om_plan_burns {
    parameter key, v_in.
    local problem is pos_om_check(key,v_in).
    if problem <> "" { return pos_om_failure(problem). }
    set pos_planner_reason to "".
    local burn_label is pos_om_label(key).
    local burn_at is "".
    if v_in:haskey("burn_at") { set burn_at to v_in["burn_at"]. }
    local burn_value is pos_om_burn_value(v_in).
    if pos_om_has_planners {
        if omp_is_basic(key,v_in) {
            local wanted_axis is 0.
            if key = "period" or key = "resonance" { set wanted_axis to pos_om_wanted_axis(key,v_in). }
            return plan_basic(key,v_in,wanted_axis,burn_label).
        }
    }

    if key = "circularize" { return pos_om_single(burn_label,circularize(burn_at,burn_value)). }
    if key = "apoapsis" { return pos_om_single(burn_label,change_apoapsis(v_in["altitude"],burn_at,burn_value)). }
    if key = "periapsis" { return pos_om_single(burn_label,change_periapsis(v_in["altitude"],burn_at,burn_value)). }
    if key = "eccentricity" { return pos_om_single(burn_label,change_eccentricity(v_in["eccentricity"],burn_at,burn_value)). }
    if key = "period" or key = "resonance" {
        return pos_om_single(burn_label,change_semimajoraxis(pos_om_wanted_axis(key,v_in),burn_at,burn_value)).
    }
    if key = "argument" { return pos_om_single(burn_label,change_argument_of_periapsis(v_in["angle"],burn_at)). }
    if key = "inclination" { return pos_om_single(burn_label,change_inclination(v_in["inclination"],burn_at)). }
    if key = "lan" { return pos_om_single(burn_label,change_LAN(v_in["angle"],burn_at)). }
    pos_om_take_target(v_in).
    if key = "match_planes" { return pos_om_single(burn_label,match_planes_with_target(burn_at)). }
    if key = "match_velocity" { return pos_om_single(burn_label,match_velocities_with_target(burn_at,burn_value)). }
    if key = "fine_tune" {
        return pos_om_single(burn_label,fine_tune_closest_approach_to_target(v_in["distance"],v_in["delay"],60)).
    }
    if key = "intercept" and v_in["priority"] = "fixed" {
        return pos_om_single(burn_label,intercept_target_at_chosen_time(v_in["delay"],v_in["flight_time"])).
    }
    if not pos_om_has_planners { return pos_om_failure("The planner for this maneuver is not installed."). }
    return pos_om_contract_plan(key,v_in).
}

// Planners of maneuver_planners.ks: one lexicon in, one result out.
function pos_om_contract_plan {
    parameter key, v_in.
    if key = "set_apses" {
        if v_in["shape"] = "circular" {
            return plan_set_apses(lex("periapsis",v_in["altitude"],"apoapsis",v_in["altitude"])).
        }
        return plan_set_apses(lex("periapsis",v_in["periapsis"],"apoapsis",v_in["apoapsis"])).
    }
    if key = "bielliptic" {
        local highest is 0.
        if v_in["via"] = "chosen" { set highest to v_in["intermediate_altitude"]. }
        return plan_bielliptic(lex("target_altitude",v_in["target_altitude"],"intermediate_altitude",highest)).
    }
    if key = "synchronous" {
        local wanted_longitude is -999.
        if v_in["place"] = "longitude" { set wanted_longitude to v_in["longitude"]. }
        return plan_synchronous(lex("longitude",wanted_longitude,"ratio",v_in["ratio"])).
    }
    if key = "plane_and_apsis" {
        local new_apsis is 0.
        if v_in["burn_at"] = "at apoapsis" { set new_apsis to v_in["new_periapsis"]. }
        else { set new_apsis to v_in["new_apoapsis"]. }
        return plan_plane_and_apsis(lex("inclination",v_in["inclination"],"new_apsis",new_apsis,"burn_at",v_in["burn_at"])).
    }
    if key = "apsis_longitude" {
        return plan_apsis_longitude(lex("longitude",v_in["longitude"],"burn_at",v_in["burn_at"])).
    }
    if key = "moon_transfer" {
        local direction is "retrograde".
        if v_in:haskey("direction") { set direction to v_in["direction"]. }
        return plan_moon_transfer(lex("moon",v_in["target_name"],"periapsis",v_in["periapsis"],
            "direction",direction,"free_return",v_in["free_return"])).
    }
    local wanted_inclination is -1.
    if v_in:haskey("inclination") { set wanted_inclination to v_in["inclination"]. }
    if key = "moon_return" {
        return plan_moon_return(lex("periapsis",v_in["periapsis"],"inclination",wanted_inclination)).
    }
    if key = "capture" {
        local capture_value is 0.
        if v_in["mode"] = "apoapsis" { set capture_value to v_in["capture_apoapsis"]. }
        if v_in["mode"] = "period" { set capture_value to v_in["capture_period"]. }
        local burn_at is "periapsis".
        if v_in:haskey("burn_at") { set burn_at to v_in["burn_at"]. }
        return plan_capture(lex("mode",v_in["mode"],"value",capture_value,"burn_at",burn_at)).
    }
    if key = "tune_encounter" {
        return plan_tune_encounter(lex("body",v_in["target_name"],"periapsis",v_in["periapsis"],
            "inclination",wanted_inclination,"delay",v_in["delay"])).
    }
    if key = "intercept" {
        return plan_intercept(lex("target_name",v_in["target_name"],"earliest",v_in["earliest"],"latest",v_in["latest"],
            "max_flight_time",v_in["max_flight_time"],"priority",v_in["priority"],"arrival",v_in["arrival"])).
    }
    if key = "split_burn" { return plan_split_burn(lex("passes",v_in["passes"])). }
    if key = "phase_orbit" {
        if v_in["goal"] = "target" {
            return plan_phase_orbit(lex("target_name",v_in["target_name"],"orbits",v_in["orbits"])).
        }
        return plan_phase_orbit(lex("angle",v_in["angle"],"orbits",v_in["orbits"])).
    }
    return pos_om_failure("There is no planner for this maneuver.").
}

// ---- live estimate ------------------------------------------------------------

// Apsides, inclination and period after a burn, from the two-body state.
function pos_om_orbit_after {
    parameter node_list.
    local burn_ut is node_list[0].
    local radius_vector is positionat(ship,burn_ut)-ship:body:position.
    local speed_vector is velocityat(ship,burn_ut):orbit.
    local prograde_axis is speed_vector:normalized.
    local normal_axis is vcrs(prograde_axis,radius_vector:normalized):normalized.
    local radial_axis is vcrs(normal_axis,prograde_axis):normalized.
    local new_speed is speed_vector+prograde_axis*node_list[3]+normal_axis*node_list[2]+radial_axis*node_list[1].
    local mu is ship:body:mu.
    local energy is new_speed:sqrmagnitude/2-mu/radius_vector:mag.
    local spin is vcrs(new_speed,radius_vector).
    local ecc is sqrt(max(0,1+2*energy*spin:sqrmagnitude/mu^2)).
    local result is lex("closed",energy < 0 and ecc < 1,"ap",0,"pe",0,"period",0,
        "inc",vang(spin,V(0,1,0))).
    set result["pe"] to spin:sqrmagnitude/mu/(1+ecc)-ship:body:radius.
    if result["closed"] {
        local axis is -mu/(2*energy).
        set result["ap"] to axis*(1+ecc)-ship:body:radius.
        set result["period"] to 2*constant:pi*sqrt(axis^3/mu).
    }
    return result.
}

function pos_om_burn_seconds {
    parameter dv, mass_now, isp, thrust.
    if isp <= 0 or thrust <= 0 { return -1. }
    local exhaust_speed is isp*constant:g0.
    return mass_now*exhaust_speed/thrust*(1-constant:e^(-dv/exhaust_speed)).
}

function pos_om_burn_text {
    parameter node_list.
    local dv is sqrt(node_list[1]^2+node_list[2]^2+node_list[3]^2).
    local seconds_needed is pos_om_burn_seconds(dv,ship:mass,ship_isp(),ship:availablethrust).
    local burn_text is pos_gui_fixed(dv,1)+" m/s".
    if seconds_needed >= 0 { set burn_text to burn_text+" for "+pos_om_time_text(seconds_needed). }
    return burn_text+", in "+pos_om_time_text(node_list[0]-time:seconds).
}

// Rough facts about the chosen target.
function pos_om_target_lines {
    parameter aim.
    local aim_radius is aim:position-ship:body:position.
    local own_radius is ship:position-ship:body:position.
    local plane_angle is vang(vcrs(aim:velocity:orbit,aim_radius),vcrs(ship:velocity:orbit,own_radius)).
    return list(
        list("Its orbit",pos_om_km_text(aim:orbit:apoapsis)+" x "+pos_om_km_text(aim:orbit:periapsis)+
            ", inc "+pos_gui_fixed(aim:orbit:inclination,2)),
        list("From you",pos_om_km_text(aim:position:mag)+" away, planes "+pos_gui_fixed(plane_angle,2)+" deg apart")).
}

// Cheap preview while the pilot types. Planners that search are not run here;
// their windows say what Plan will do instead.
function pos_om_estimate {
    parameter key, v_in.
    local lines is list().
    local problem is pos_om_check(key,v_in).
    if v_in:haskey("target") and key <> "tune_encounter" { set lines to pos_om_target_lines(v_in["target"]). }
    if problem <> "" { return lex("error",problem,"lines",lines). }
    if list("circularize","apoapsis","periapsis","eccentricity","period","resonance","argument",
        "inclination","lan","match_planes"):contains(key) {
        set pos_planner_quiet to true.
        local plan is pos_om_plan(key,v_in).
        set pos_planner_quiet to false.
        if not plan["ok"] { return lex("error",plan["reason"],"lines",lines). }
        local node_list is plan["burns"][0]["node"].
        local after is pos_om_orbit_after(node_list).
        lines:add(list("Burn",pos_om_burn_text(node_list))).
        if after["closed"] {
            lines:add(list("New orbit",pos_om_km_text(after["ap"])+" x "+pos_om_km_text(after["pe"])+
                ", inc "+pos_gui_fixed(after["inc"],2)+", "+pos_om_time_text(after["period"]))).
        } else { lines:add(list("New orbit","leaves "+ship:body:name)). }
        local caution is pos_om_altitude_warning(ship:body,after["pe"]).
        if caution <> "" { lines:add(list("Caution",caution)). }
        return lex("error","","lines",lines).
    }
    if key = "moon_transfer" {
        // Hohmann figures from the present orbit; the planner works out the real one.
        local moon_radius is v_in["target"]:orbit:semimajoraxis.
        local own_radius is ship:orbit:semimajoraxis.
        local transfer_axis is (moon_radius+own_radius)/2.
        local dv is sqrt(ship:body:mu*(2/own_radius-1/transfer_axis))-sqrt(ship:body:mu/own_radius).
        lines:add(list("Transfer","about "+round(abs(dv))+" m/s, "+
            pos_om_time_text(constant:pi*sqrt(transfer_axis^3/ship:body:mu))+" to get there")).
    }
    if key = "capture" {
        local flyby is pos_om_capture_orbit().
        local place is flyby:body.
        local capture_radius is flyby:periapsis+place:radius.
        local arrival_speed is sqrt(max(0,place:mu*(2/capture_radius-1/flyby:semimajoraxis))).
        lines:add(list("At periapsis",pos_om_km_text(flyby:periapsis)+" high, passing at "+round(arrival_speed)+" m/s")).
        local caution is pos_om_altitude_warning(place,flyby:periapsis).
        if caution <> "" { lines:add(list("Caution",caution)). }
    }
    if key = "split_burn" and hasnode {
        lines:add(list("Next node",pos_om_burn_text(list(nextnode:time,nextnode:radialout,nextnode:normal,nextnode:prograde)))).
        if v_in["passes"] > 0 {
            lines:add(list("Each burn","about "+pos_gui_fixed(nextnode:deltav:mag/v_in["passes"],1)+" m/s")).
        }
        return lex("error","","lines",lines).
    }
    if key = "rcs" {
        local rcs_thrust is rcs_total_thrust().
        if rcs_thrust <= 0 { return lex("error","No RCS thruster can fire. Turn on RCS parts or get propellant.","lines",lines). }
        local current_apsis is ship:apoapsis.
        if v_in["apsis"] = "periapsis" { set current_apsis to ship:periapsis. }
        lines:add(list("Change",pos_om_km_text(current_apsis)+" to "+pos_om_km_text(v_in[v_in["apsis"]]))).
        return lex("error","","lines",lines).
    }
    if key <> "rendezvous" {
        lines:add(list("Next","Plan maneuver computes the burns. Nothing is flown yet.")).
    }
    return lex("error","","lines",lines).
}

// ---- review figures --------------------------------------------------------------

function pos_om_altitude_warning {
    parameter some_body, lowest.
    if lowest < 0 { return "Periapsis is below the ground of "+some_body:name+".". }
    if some_body:atm:exists {
        if lowest < some_body:atm:height {
            return "Periapsis is in the air of "+some_body:name+", which ends at "+pos_om_km_text(some_body:atm:height)+".".
        }
    }
    return "".
}

// Delta-v left with the engines that will burn: the NERVs on liquid fuel.
function pos_om_dv_left {
    local engine_state is budget_engines().
    if engine_state["nerv_count"] = 0 { return ship:deltav:current. }
    return budget_rocket_dv(engine_state["nerv_isp"],ship:mass,ship:liquidfuel*BUDGET_UNIT_MASS).
}

// Why the executor would refuse this node now, or an empty text.
function pos_om_execute_problem {
    parameter maneuver.
    // The same figures and limits as pos_execute_node.
    local burn_plan is pos_node_burn_plan(maneuver:deltav:mag,ship:mass,pos_node_engines()).
    if ship:availablethrust <= 0 or not burn_plan["ok"] { return "No engine is running, so the burn cannot start.". }
    if maneuver:eta <= burn_plan["lead"]+10 {
        return "Too late for this burn: it would have to start in less than 10 s.".
    }
    return "".
}

// Figures and warnings for the review window. labels: one text per node.
function pos_om_analyse {
    parameter nodes, labels.
    local isp is ship_isp().
    local thrust is ship:availablethrust.
    local mass_now is ship:mass.
    local total_dv is 0.
    local burns is list().
    local warnings is list().
    local long_burn is false.
    for burn_index in range(0,nodes:length) {
        local maneuver is nodes[burn_index].
        local after is maneuver:orbit.
        local dv is maneuver:deltav:mag.
        set total_dv to total_dv+dv.
        local seconds_needed is pos_om_burn_seconds(dv,mass_now,isp,thrust).
        local duration_text is "no engine".
        if seconds_needed >= 0 {
            set duration_text to pos_om_time_text(seconds_needed).
            set mass_now to mass_now*constant:e^(-dv/(isp*constant:g0)).
            // Along a long arc part of the thrust points the wrong way: the
            // mean of cos over the arc is what is left of it.
            local burn_radius is (positionat(ship,maneuver:time)-ship:body:position):mag.
            local half_arc is min(180,velocityat(ship,maneuver:time):orbit:mag/burn_radius*constant:radtodeg*seconds_needed/2).
            if half_arc > 24 {
                local lost is 1-sin(half_arc)/(half_arc*constant:degtorad).
                set long_burn to true.
                warnings:add(labels[burn_index]+" lasts "+duration_text+", over "+round(2*half_arc)+
                    " degrees of the orbit. About "+round(100*lost)+"% is wasted.").
            }
        }
        local orbit_text is "escapes".
        if after:eccentricity < 1 {
            set orbit_text to pos_gui_fixed(after:apoapsis/1000,1)+" x "+pos_gui_fixed(after:periapsis/1000,1).
        }
        burns:add(lex("label",labels[burn_index],"dv",dv,"duration_text",duration_text,"orbit_text",orbit_text)).
    }
    local final_orbit is nodes[nodes:length-1]:orbit.
    local caution is pos_om_altitude_warning(final_orbit:body,final_orbit:periapsis).
    if caution <> "" { warnings:insert(0,caution). }
    if final_orbit:hasnextpatch {
        set caution to pos_om_altitude_warning(final_orbit:nextpatch:body,final_orbit:nextpatch:periapsis).
        if caution <> "" { warnings:insert(0,caution). }
    }
    local dv_left is pos_om_dv_left().
    local budget_text is "Needs "+pos_gui_fixed(total_dv,1)+" of "+round(dv_left)+" m/s left".
    if dv_left > 0 { set budget_text to budget_text+" ("+round(100*total_dv/dv_left)+"%)". }
    if total_dv > dv_left {
        warnings:insert(0,"Not enough fuel: "+round(total_dv-dv_left)+" m/s are missing.").
    }
    local problem is pos_om_execute_problem(nodes[0]).
    if problem <> "" { warnings:insert(0,problem). }
    return lex("burns",burns,"budget_text",budget_text,"warnings",warnings,"long_burn",long_burn,
        "total_dv",total_dv,"dv_left",dv_left).
}

// ---- nodes ----------------------------------------------------------------------

function pos_om_remove_nodes {
    parameter nodes.
    for maneuver in nodes {
        for candidate in allnodes { if candidate = maneuver { remove candidate. } }
    }
    // HASNODE and ALLNODES stay cached for this tick.
    wait 0.
}

// Text that changes when anybody edits a node.
function pos_om_node_stamp {
    parameter nodes.
    local stamp is "".
    for maneuver in nodes {
        set stamp to stamp+maneuver:time+"/"+maneuver:prograde+"/"+maneuver:radialout+"/"+maneuver:normal+"|".
    }
    return stamp.
}

// Add the planned burns as nodes. Returns the nodes in order; empty on failure.
function pos_om_create_nodes {
    parameter plan, title.
    local created is list().
    for burn in plan["burns"] {
        local node_list is burn["node"].
        local maneuver is node(node_list[0],node_list[1],node_list[2],node_list[3]).
        add maneuver.
        created:add(maneuver).
        // HASNODE and NEXTNODE stay cached until the next physics tick.
        wait 0.
    }
    if allnodes:length < created:length {
        flight_log_event("maneuver_plan_rejected","command="+title+"|reason=node_not_created|wanted="+created:length+"|present="+allnodes:length).
        pos_om_remove_nodes(created).
        return list().
    }
    local burn_index is 0.
    for maneuver in created {
        set burn_index to burn_index+1.
        flight_log_event("maneuver_created","command="+title+"|burn="+burn_index+"|of="+created:length+"|ut="+maneuver:time+
            "|dv="+maneuver:deltav:mag+"|predicted_ap="+maneuver:orbit:apoapsis+"|predicted_pe="+maneuver:orbit:periapsis+
            "|predicted_inc="+maneuver:orbit:inclination).
    }
    return created.
}

// ---- execution ----------------------------------------------------------------------

function pos_om_outcome {
    parameter action, text, is_warning is false.
    return lex("action",action,"text",text,"warning",is_warning).
}

function pos_om_reached_text {
    if ship:orbit:eccentricity >= 1 { return "leaving "+ship:body:name+", Pe "+pos_om_km_text(ship:periapsis). }
    return "Ap "+pos_om_km_text(ship:apoapsis)+", Pe "+pos_om_km_text(ship:periapsis)+
        ", inc "+pos_gui_fixed(ship:orbit:inclination,2).
}

// The body a path meets first, as list(name, periapsis); empty when it meets none.
function pos_om_destination {
    parameter from_orbit.
    local patch is from_orbit.
    local hops is 0.
    until hops > 5 or not patch:hasnextpatch {
        // What follows belongs to a later burn.
        if patch:transition = "MANEUVER" { return list(). }
        local met is patch:transition = "ENCOUNTER".
        set patch to patch:nextpatch.
        if met { return list(patch:body:name,patch:periapsis). }
        set hops to hops+1.
    }
    return list().
}

// A node is one instant. A burn of several minutes ends beside the planned path
// even when it burns the node to nothing, and misses a distant body by far.
// "" when the encounter is as planned.
function pos_om_missed_text {
    parameter planned.
    if planned:length = 0 { return "". }
    local reached is pos_om_destination(ship:orbit).
    local advice is " instead of "+pos_om_km_text(planned[1])+". Use Correct an encounter about an hour from now.".
    if reached:length = 0 { return "The path now misses "+planned[0]+" (planned Pe "+pos_om_km_text(planned[1])+"). Use Correct an encounter about an hour from now.". }
    if reached[0] <> planned[0] { return "The path now meets "+reached[0]+" first, not "+planned[0]+". Check the map.". }
    if abs(reached[1]-planned[1]) <= max(5000,0.05*body(planned[0]):radius) { return "". }
    return planned[0]+" Pe is "+pos_om_km_text(reached[1])+advice.
}

// Fly the reviewed burns in order. Stops for a new review when a burn leaves
// an orbit that no longer matches the plan of the burns behind it.
function pos_om_execute_nodes {
    parameter nodes, title.
    nervson().
    rapiersoff().
    local destination is list().
    local missed_text is "".
    // Kicks: the orbits to reach, and what the last one is to meet.
    local goals is choose omp_kick_goals(nodes) if pos_om_has_planners else list().
    local last_destination is choose pos_om_destination(nodes[nodes:length-1]:orbit) if goals:length > 0 else list().
    for burn_index in range(0,nodes:length) {
        local maneuver is nodes[burn_index].
        // The pilot may have deleted it meanwhile: look before reading it.
        local problem is "".
        if not hasnode { set problem to "The maneuver node was removed.". }
        else if nextnode <> maneuver { set problem to "Another node comes first. Review the nodes again.". }
        else { set problem to pos_om_execute_problem(maneuver). }
        if problem <> "" {
            flight_log_event("maneuver_rejected","command="+title+"|burn="+(burn_index+1)+"|reason="+problem).
            return pos_om_outcome("failed",problem,true).
        }
        local planned is maneuver:orbit.
        local planned_closed is planned:eccentricity < 1.
        local planned_ap is planned:apoapsis.
        local planned_pe is planned:periapsis.
        local planned_inc is planned:inclination.
        set destination to pos_om_destination(planned).
        if burn_index = nodes:length-1 and goals:length > 0 { set destination to last_destination. }
        local burned is pos_execute_node().
        wait 0.
        flight_log_event("maneuver_result","command="+title+"|burn="+(burn_index+1)+"|of="+nodes:length+"|completed="+burned+
            "|planned_ap="+planned_ap+"|planned_pe="+planned_pe+"|planned_inc="+planned_inc+
            "|apoapsis="+ship:apoapsis+"|periapsis="+ship:periapsis+"|inclination="+ship:orbit:inclination).
        if not burned { return pos_om_outcome("failed","Burn "+(burn_index+1)+" not completed: "+pos_node_reason_text(POS_NODE_LAST_REASON)+". Check the orbit.",true). }
        // A long kick never ends exactly on its plan. The next ones are aimed at
        // where the last one has to leave; only a kick that cannot be, or one that
        // comes back into the air or the ground, needs the pilot.
        local aimed is false.
        if goals:length > 0 and burn_index < nodes:length-1 {
            local shift is omp_aim_kicks(nodes,goals,burn_index+1).
            set aimed to shift >= 0 and ship:periapsis+ship:body:radius > omp_floor(ship:body).
            flight_log_event("maneuver_kicks_aimed","after_burn="+(burn_index+1)+"|largest_shift_s="+round(shift,2)+
                "|next_dv="+round(nodes[burn_index+1]:deltav:mag,3)+"|next_ut="+nodes[burn_index+1]:time+"|continue="+aimed).
        }
        if burn_index < nodes:length-1 and planned_closed and not aimed {
            local allowed is max(3000,0.01*(planned_ap+ship:body:radius)).
            if abs(ship:apoapsis-planned_ap) > allowed or abs(ship:periapsis-planned_pe) > allowed
                or abs(ship:orbit:inclination-planned_inc) > 0.3 {
                flight_log_event("maneuver_sequence_paused","command="+title+"|after_burn="+(burn_index+1)).
                return pos_om_outcome("off_plan","Burn "+(burn_index+1)+" ended off plan: "+pos_om_reached_text()+
                    ". Check the remaining burns.",true).
            }
        }
        set missed_text to pos_om_missed_text(destination).
        // A capture planned before the departure does not fit another arrival.
        if burn_index < nodes:length-1 and missed_text <> "" {
            flight_log_event("maneuver_sequence_paused","command="+title+"|after_burn="+(burn_index+1)+"|result="+missed_text).
            return pos_om_outcome("off_plan","Burn "+(burn_index+1)+" done. "+missed_text+" Delete the burns after it and plan them again.",true).
        }
    }
    if missed_text <> "" {
        flight_log_event("maneuver_encounter_missed","command="+title+"|body="+destination[0]+"|planned_pe="+round(destination[1])+"|result="+missed_text).
        return pos_om_outcome("executed",title+" done. "+missed_text,true).
    }
    return pos_om_outcome("executed",title+" done: "+pos_om_reached_text()+".").
}

// ---- review ---------------------------------------------------------------------------

// Review nodes that exist, then execute, keep, delete or split them.
// from_inputs offers the way back. The outcome's action is executed, failed,
// kept, deleted, missing or back.
function pos_om_review_nodes {
    parameter nodes, labels, title, notes is list(), from_inputs is false.
    local remaining is nodes.
    local remaining_labels is labels.
    local shown_notes is notes.
    until false {
        local stamp is lex("text","").
        local choices is list().
        if remaining:length = 1 { choices:add(list("Execute","execute")). }
        else { choices:add(list("Execute all "+remaining:length,"execute")). }
        if remaining:length = 1 and pos_om_has_planners { choices:add(list("Split burn","split")). }
        choices:add(list(choose "Keep node" if remaining:length = 1 else "Keep nodes","keep")).
        choices:add(list("Delete","delete")).
        if from_inputs { choices:add(list("Back to inputs","back")). }
        local decision is pos_om_review_window(title,shown_notes,remaining,choices,{
            parameter window_nodes.
            set stamp["text"] to pos_om_node_stamp(window_nodes).
            return pos_om_analyse(window_nodes,remaining_labels).
        }).
        flight_log_event("maneuver_review","decision="+decision+"|command="+title+"|burns="+remaining:length).
        if decision = "missing" { return pos_om_outcome("missing","The maneuver node was removed.",true). }
        if decision = "keep" { return pos_om_outcome("kept","Node kept. Review and execute nodes flies it."). }
        if decision = "delete" or decision = "back" {
            pos_om_remove_nodes(remaining).
            if decision = "back" { return pos_om_outcome("back",""). }
            return pos_om_outcome("deleted",title+": node deleted.").
        }
        if decision = "split" {
            local split is pos_om_split_node(remaining[0],remaining_labels[0]).
            set shown_notes to split["notes"].
            if split["ok"] {
                set remaining to split["nodes"].
                set remaining_labels to split["labels"].
            }
        }
        if decision = "execute" {
            if pos_om_node_stamp(remaining) <> stamp["text"] {
                flight_log_event("maneuver_review_invalidated","reason=node_changed").
                set shown_notes to list("The node changed while this window was open. Check it again.").
            } else {
                local outcome is pos_om_execute_nodes(remaining,title).
                if outcome["action"] <> "off_plan" { return outcome. }
                // The finished burns are gone; review what is left.
                local open_nodes is list().
                local open_labels is list().
                for node_index in range(0,remaining:length) {
                    for candidate in allnodes {
                        if candidate = remaining[node_index] {
                            open_nodes:add(candidate).
                            open_labels:add(remaining_labels[node_index]).
                        }
                    }
                }
                if open_nodes:length = 0 { return outcome. }
                set remaining to open_nodes.
                set remaining_labels to open_labels.
                set shown_notes to list(outcome["text"]).
                set from_inputs to false.
            }
        }
    }
}

// Replace one long burn by several. Without a solution the node stays.
function pos_om_split_node {
    parameter maneuver, label.
    local seconds_needed is max(1,pos_om_burn_seconds(maneuver:deltav:mag,ship:mass,ship_isp(),ship:availablethrust)).
    local burn_radius is (positionat(ship,maneuver:time)-ship:body:position):mag.
    local arc is velocityat(ship,maneuver:time):orbit:mag/burn_radius*constant:radtodeg*seconds_needed.
    local passes is max(2,min(8,ceiling(arc/45))).
    return pos_om_replace_by_passes(maneuver,label,passes).
}

function pos_om_replace_by_passes {
    parameter maneuver, label, passes.
    local plan is pos_om_plan("split_burn",lex("passes",passes)).
    if not plan["ok"] {
        flight_log_event("maneuver_plan_rejected","command=Split burn|reason="+plan["reason"]).
        return lex("ok",false,"notes",list("Not split: "+plan["reason"]),"nodes",list(maneuver),"labels",list(label)).
    }
    pos_om_remove_nodes(list(maneuver)).
    local nodes is pos_om_create_nodes(plan,"Split burn").
    return lex("ok",nodes:length > 0,"notes",plan["notes"],"nodes",nodes,"labels",pos_om_plan_labels(plan)).
}

function pos_om_plan_labels {
    parameter plan.
    local labels is list().
    for burn in plan["burns"] { labels:add(burn["label"]). }
    return labels.
}

// Create the planned nodes and review them. Returns the review outcome.
function pos_om_create_review {
    parameter plan, title, from_inputs is false.
    if not plan["ok"] {
        flight_log_event("maneuver_plan_rejected","command="+title+"|reason="+plan["reason"]).
        return pos_om_outcome("failed",plan["reason"],true).
    }
    if hasnode { return pos_om_outcome("failed","Execute or delete the existing node first.",true). }
    local previous_ut is time:seconds.
    for burn in plan["burns"] {
        if burn["node"][0] <= previous_ut {
            flight_log_event("maneuver_plan_rejected","command="+title+"|reason=no_future_solution").
            return pos_om_outcome("failed","The plan has a burn in the past. Plan it again.",true).
        }
        set previous_ut to burn["node"][0].
    }
    if plan["burns"]:length = 0 { return pos_om_outcome("failed","No burn is needed."). }
    local nodes is pos_om_create_nodes(plan,title).
    if nodes:length = 0 {
        return pos_om_outcome("failed","KSP did not accept the maneuver node. The tracking station may need an upgrade.",true).
    }
    return pos_om_review_nodes(nodes,pos_om_plan_labels(plan),title,plan["notes"],from_inputs).
}

// Review one existing node (used by the RSVP program). True when it was flown.
function pos_om_review_node {
    parameter maneuver, title is "Review maneuver".
    local outcome is pos_om_review_nodes(list(maneuver),list("Burn 1"),title).
    return outcome["action"] = "executed".
}

function pos_om_review_existing {
    parameter from_inputs is false, notes is list(), names is list().
    if not hasnode { return pos_om_outcome("failed","There is no maneuver node.",true). }
    local nodes is allnodes:copy.
    local labels is list().
    for node_index in range(0,nodes:length) {
        labels:add(choose names[node_index] if node_index < names:length else "Burn "+(node_index+1)).
    }
    return pos_om_review_nodes(nodes,labels,choose "Planned node" if nodes:length = 1 else "Planned nodes",notes,from_inputs).
}

// ---- RCS trim ----------------------------------------------------------------------------

function pos_om_rcs_trim {
    parameter apsis, wanted, tolerance.
    flight_log_event("rcs_correction_started","apsis="+apsis+"|target_m="+wanted+"|tolerance_m="+tolerance).
    local panel is pos_gui_new(440,200).
    pos_gui_title(panel,"RCS trim running").
    local progress is panel:addlabel("Turning to the flight path").
    set progress:style:wordwrap to false.
    panel:show().
    local observing_rcs is true.
    local rcs_evidence is lex("next_sample",0).
    local next_text is 0.
    when true then {
        if not observing_rcs { return false. }
        flight_log_rcs_observe(apsis,wanted,rcs_evidence).
        if time:seconds >= next_text {
            set next_text to time:seconds+0.5.
            local current_apsis is ship:apoapsis.
            if apsis = "periapsis" { set current_apsis to ship:periapsis. }
            pos_gui_write(progress,apsis+"  "+pos_gui_fixed(current_apsis/1000,2)+" km, goal "+pos_gui_fixed(wanted/1000,2)+" km").
        }
        return observing_rcs.
    }
    rcs_corrector(apsis,wanted,tolerance,false).
    set observing_rcs to false.
    set ship:control:fore to 0.
    unlock steering.
    rcs off.
    sas off.
    panel:dispose().
    if defined dap { dap:setup(). }
    flight_log_event("rcs_correction_returned","apoapsis="+ship:apoapsis+"|periapsis="+ship:periapsis).
    return pos_om_outcome("executed","RCS trim done: "+pos_om_reached_text()+".").
}

// ---- one maneuver, from inputs to the outcome ------------------------------------------------

function pos_om_values_text {
    parameter v_in.
    local values_text is "".
    for value_key in v_in:keys {
        if value_key <> "target" { set values_text to values_text+value_key+":"+v_in[value_key]+" ". }
    }
    return values_text:trim.
}

// Planner handed to the input window: logs the request and the refusal.
function pos_om_requested_plan {
    parameter key, v_in.
    local title is pos_om_label(key).
    flight_log_event("maneuver_plan_requested","command="+title+"|key="+key+"|inputs="+pos_om_values_text(v_in)).
    local started is time:seconds.
    local plan is lex("ok",true,"reason","","burns",list(),"notes",list()).
    if key = "rendezvous" or key = "rcs" {
        local problem is pos_om_estimate(key,v_in)["error"].
        if problem <> "" { set plan to pos_om_failure(problem). }
    } else { set plan to pos_om_plan(key,v_in). }
    if plan["ok"] {
        flight_log_event("maneuver_planned","command="+title+"|burns="+plan["burns"]:length+"|seconds="+round(time:seconds-started,2)).
    } else {
        flight_log_event("maneuver_plan_rejected","command="+title+"|reason="+plan["reason"]).
    }
    return plan.
}

// Runs one menu entry and returns its outcome for the menu's status line.
function pos_om_run {
    parameter key.
    if key = "execute_node" { return pos_om_review_existing(). }
    if key = "delete_nodes" {
        flight_log_event("maneuver_review","decision=delete|command=Delete all nodes|burns="+allnodes:length).
        pos_om_remove_nodes(allnodes:copy).
        return pos_om_outcome("deleted","All nodes deleted.").
    }
    local title is pos_om_label(key).
    until false {
        local answer is pos_om_input_window(key,pos_om_requested_plan@,pos_om_estimate@).
        if answer["action"] = "back" { return pos_om_outcome("back",""). }
        local v_in is answer["values"].
        if key = "rcs" { return pos_om_rcs_trim(v_in["apsis"],v_in[v_in["apsis"]],v_in["tolerance"]). }
        if key = "rendezvous" {
            local meeting is rendezvous_same_body(v_in["target"]).
            if meeting["docking_ready"] {
                return pos_om_outcome("executed","Rendezvous with "+v_in["target_name"]+" complete. Continue with Docking.").
            }
            return pos_om_outcome("failed","Rendezvous stopped: "+meeting["reason"],true).
        }
        if key = "split_burn" {
            pos_om_remove_nodes(list(nextnode)).
        }
        local outcome is pos_om_create_review(answer["plan"],title,key <> "split_burn").
        if outcome["action"] <> "back" { return outcome. }
    }
}
