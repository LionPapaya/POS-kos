RUNONCEPATH("0:/Libraries/lib_body_env.ks").
// Analytic impulsive two-body planner. No nodes, controls, trajectory simulator,
// or logger calls: caller owns review, finite-burn admission and event logging.
// target_site is a GeoCoordinates on the current body. Distances are metres.
// available_dv is a caller-supplied usable-fuel budget (after reserves); the
// default is only a planning ceiling. Executor must independently admit fuel.
global deorbit_loaded is true.

function deorbit_config {
    // Historical entry summaries place common ~2.1 km/s entries at 60 km
    // about 720-965 km from the runway, descending ~4-6 degrees. These include
    // incomplete flights: a useful planning corridor, not a certified envelope.
    // High-energy range scaling is deliberately a heuristic; live entry
    // guidance owns bank control and verifies the actual post-burn state.
    local interface_altitude is 60000.
    local min_range is 650000.
    local max_range is 1600000.
    local preferred_range is 850000.
    local preferred_floor is 650000.
    local preferred_ceiling is 1400000.
    local range_reference_speed is 2100.
    local max_crossrange is 120000.
    local crossrange_weight is 2.
    local refine_subdivisions is 0.
    local min_search_window is 0.
    local min_entry_angle is -18.
    local max_entry_angle is -0.1.
    // Kerbin keeps the literals above. Other atmospheres scale the corridor
    // with pressure, atmosphere height and body radius.
    if not body_is_kerbin() and ship:body:atm:exists {
        // Named copies of the Kerbin corridor above. The Kerbin return path
        // keeps its own literals. A Laythe or Duna flight replaces these.
        local kerbin_interface_alt is 60000.
        local kerbin_atm_height is 70000.
        local kerbin_min_range is 650000.
        local kerbin_max_range is 1600000.
        local kerbin_preferred is 850000.
        local kerbin_preferred_floor is 750000.
        local kerbin_preferred_ceiling is 1400000.
        local kerbin_crossrange is 120000.
        local crossrange_floor is 0.25.
        local nonkerbin_min_entry_angle is -30.
        local periapsis_burial_m is -10000.
        local periapsis_rise_m is 20000.
        local periapsis_low_orbit_m is 80000.
        local periapsis_mid_m is 200000.
        local periapsis_span_m is 120000.
        local periapsis_high_span_m is 800000.
        local periapsis_high_offset_m is 10000.
        local periapsis_cap_m is 30000.
        local range_scale is body_aero_range_scale().
        local cross_scale is max(crossrange_floor, body_radius_scale()).
        set interface_altitude to ship:body:atm:height * kerbin_interface_alt / kerbin_atm_height.
        set min_range to kerbin_min_range * range_scale.
        set max_range to kerbin_max_range * range_scale.
        set preferred_range to kerbin_preferred * range_scale.
        set preferred_floor to kerbin_preferred_floor * range_scale.
        set preferred_ceiling to kerbin_preferred_ceiling * range_scale.
        set max_crossrange to kerbin_crossrange * cross_scale.
        set min_entry_angle to nonkerbin_min_entry_angle.
        if ship:body:name = "Duna" {
            // Flight 621 entered at 363 km and still stopped 8.8 km beyond the
            // runway. Allow extra distance to align and pitch up before braking.
            set min_range to 250000.
            set max_range to 410000.
            set preferred_range to 373000.
            set preferred_floor to 270000.
            set preferred_ceiling to 380000.
            set range_reference_speed to 950.
            set max_crossrange to 42000.
            set crossrange_weight to 4.
            set refine_subdivisions to 8.
            // At lower altitudes six orbits can end before Duna has rotated
            // the landing site into the same entry corridor.
            set min_search_window to 24000.
            // The generic high-orbit offset yields a shallow ~9 degree Duna
            // entry from 167 km. Remove it so the Lowlands target window can
            // be reached with a steeper, less skip-prone trajectory.
            set periapsis_high_offset_m to 0.
            // The same periapsis profile gives a shallower entry from a
            // lower orbit (about -7.7 degrees from 100 km). Keep that lower
            // energy option admissible while excluding near-grazing arcs.
            set max_entry_angle to -6.
        }
        local body_estimates is lex(
            "kerbin_interface_alt", kerbin_interface_alt,
            "kerbin_atm_height", kerbin_atm_height,
            "kerbin_min_range", kerbin_min_range,
            "kerbin_max_range", kerbin_max_range,
            "kerbin_preferred", kerbin_preferred,
            "kerbin_preferred_floor", kerbin_preferred_floor,
            "kerbin_preferred_ceiling", kerbin_preferred_ceiling,
            "kerbin_crossrange", kerbin_crossrange,
            "crossrange_floor", crossrange_floor,
            "nonkerbin_min_entry_angle", nonkerbin_min_entry_angle,
            "periapsis_burial_m", periapsis_burial_m,
            "periapsis_rise_m", periapsis_rise_m,
            "periapsis_low_orbit_m", periapsis_low_orbit_m,
            "periapsis_mid_m", periapsis_mid_m,
            "periapsis_span_m", periapsis_span_m,
            "periapsis_high_span_m", periapsis_high_span_m,
            "periapsis_high_offset_m", periapsis_high_offset_m,
            "periapsis_cap_m", periapsis_cap_m,
            "range_scale", range_scale,
            "cross_scale", cross_scale,
            "interface_altitude", interface_altitude,
            "min_range", min_range,
            "max_range", max_range,
            "preferred_range", preferred_range,
            "preferred_floor", preferred_floor,
            "preferred_ceiling", preferred_ceiling,
            "range_reference_speed", range_reference_speed,
            "max_crossrange", max_crossrange,
            "crossrange_weight", crossrange_weight,
            "min_search_window", min_search_window,
            "min_entry_angle", min_entry_angle,
            "max_entry_angle", max_entry_angle
        ).
        if defined deorbit_body_estimates { set deorbit_body_estimates to body_estimates. }
        else { global deorbit_body_estimates is body_estimates. }
    }
    return lex("interface_altitude",interface_altitude,
        "min_range",min_range,"max_range",max_range,
        "preferred_range",preferred_range,"preferred_floor",preferred_floor,
        "preferred_ceiling",preferred_ceiling,"range_reference_speed",range_reference_speed,
        "max_crossrange",max_crossrange,"crossrange_weight",crossrange_weight,"max_dv",900,
        "refine_subdivisions",refine_subdivisions,
        "lf_reserve_units",200,
        "available_dv",900,"lead_time",120,"orbits",6,"max_wait",86400,"min_search_window",min_search_window,
        "samples_per_orbit",180,"max_entry_time",18000,
        "min_entry_angle",min_entry_angle,"max_entry_angle",max_entry_angle).
}
function deorbit_usable_dv {
    parameter craft_mass, lf_units, engine_isp, cfg.
    local reserve_mass is max(cfg["lf_reserve_units"]*0.005,lf_units*0.005*0.20).
    local usable_mass is max(0,lf_units*0.005-reserve_mass).
    if usable_mass <= 0 or craft_mass <= usable_mass or engine_isp <= 0 { return 0. }
    return min(cfg["max_dv"],engine_isp*constant:g0*ln(craft_mass/(craft_mass-usable_mass))).
}
function deorbit_empty {
    parameter why.
    return lex("valid",false,"reason",why,"node_ut",0,"prograde",0,
        "radial",0,"normal",0,"entry_ut",0,"range_m",0,"crossrange_m",0,
        "entry_speed",0,"entry_angle",0,"delta_v",0).
}
// Deeper low-orbit entries reproduce the historical starting corridor;
// raise periapsis with departure height to avoid a steep high-energy entry.
// Not above 5 km: from 350 km and higher a 15 to 30 km periapsis is the hotter
// entry, it skips and stays long in thin air; a lower one loads it above 3 g.
function deorbit_periapsis_for_height {
    parameter height_m, extra_depth is 0.
    if body_is_kerbin() or not ship:body:atm:exists {
        return -10000+15000*max(0,min(1,(height_m-80000)/120000))-extra_depth*max(0,min(1,(500000-height_m)/350000)).
    }
    // Same shape as the Kerbin heuristic, in fractions of that atmosphere.
    // Names match deorbit_body_estimates when config has published them.
    local scale_ref is 70000.
    local burial is -10000.
    local rise is 20000.
    local low_orbit_ref is 80000.
    local mid_ref is 200000.
    local span_ref is 120000.
    local high_span_ref is 800000.
    local high_offset is 10000.
    local cap is 30000.
    if defined deorbit_body_estimates {
        set scale_ref to deorbit_body_estimates["kerbin_atm_height"].
        set burial to deorbit_body_estimates["periapsis_burial_m"].
        set rise to deorbit_body_estimates["periapsis_rise_m"].
        set low_orbit_ref to deorbit_body_estimates["periapsis_low_orbit_m"].
        set mid_ref to deorbit_body_estimates["periapsis_mid_m"].
        set span_ref to deorbit_body_estimates["periapsis_span_m"].
        set high_span_ref to deorbit_body_estimates["periapsis_high_span_m"].
        set high_offset to deorbit_body_estimates["periapsis_high_offset_m"].
        set cap to deorbit_body_estimates["periapsis_cap_m"].
    }
    local scale is ship:body:atm:height / scale_ref.
    local low_orbit is low_orbit_ref * scale.
    local mid is mid_ref * scale.
    local span is span_ref * scale.
    local high_span is high_span_ref * scale.
    if height_m < mid {
        return scale * (burial + rise * max(0, (height_m - low_orbit) / max(1, span))).
    }
    return min(cap * scale, scale * (high_offset + rise * (height_m - mid) / max(1, high_span))).
}
// How much deeper the periapsis goes for an orbit that does not follow the turning ground: it meets the air
// 174 m/s faster (polar) or 348 (westbound) and must lose that before the cockpit has soaked through.
// Full up to 150 km of height, none from 500 km on. About 1 m/s of burn per km.
function deorbit_extra_depth {
    parameter inclination.
    return 22000*(1-cos(inclination)).
}
// Range to the runway from 60 km for an entry that needs 50 degrees of bank at 2,100 m/s and 57 from
// 2,400 on. A longer glide is flown at a shallow bank and gets hotter: 1140 and 1147 (westbound, planned
// at 1,178 and 880 km) lost the cockpit to heat. A shorter one asks for more than 70 degrees at the end.
// SPEED and ANGLE (negative down) are those over the ground. Fitted to point-mass entries from 75 to 1,000 km
// orbits (32 km rms) that follow flights 1131, 1146 and 1147 within 1 km of height and 0.02 of heat,
// plus the 95 km from the end of the entry to the runway.
function deorbit_kerbin_range {
    parameter speed, angle.
    return 1000000+(61000+3630*angle)*angle-(speed-2300)*(685+73.2*angle).
}
// Pure math; vectors share an inertial frame, times are seconds, angles degrees.
function deorbit_arc {
    parameter body_mu, burn_r, burn_v, peri_radius, interface_radius.
    local answer is deorbit_empty("no_inbound_interface").
    local burn_radius is burn_r:mag.
    if peri_radius <= 0 or interface_radius <= peri_radius or burn_radius <= interface_radius { return answer. }
    local radial_unit is burn_r:normalized.
    local radial_speed is vdot(burn_v,radial_unit).
    local tangent_squared is burn_v:sqrmagnitude-radial_speed^2.
    local denominator is tangent_squared*burn_radius^2/peri_radius^2-burn_v:sqrmagnitude.
    if denominator <= 0 { return answer. }
    local scale_squared is 2*body_mu*(1/peri_radius-1/burn_radius)/denominator.
    if scale_squared <= 0 or scale_squared >= 1 { return answer. }
    local after_v is burn_v*sqrt(scale_squared).
    local momentum is vcrs(burn_r,after_v).
    local eccentric_vector is vcrs(after_v,momentum)/body_mu-radial_unit.
    local eccentricity is eccentric_vector:mag.
    local semimajor is 1/(2/burn_radius-after_v:sqrmagnitude/body_mu).
    if semimajor <= 0 or eccentricity <= 0.000001 or eccentricity >= 1 { return answer. }
    local peri_unit is eccentric_vector:normalized.
    local orbit_normal is momentum:normalized.
    local transverse_unit is vcrs(orbit_normal,peri_unit).
    local parameter_m is momentum:sqrmagnitude/body_mu.
    local interface_cos is (parameter_m/interface_radius-1)/eccentricity.
    if abs(interface_cos) >= 1 { return answer. }
    local entry_anomaly is 360-arctan2(sqrt(1-interface_cos^2),interface_cos).
    local burn_anomaly is arctan2(vdot(radial_unit,transverse_unit),vdot(radial_unit,peri_unit)).
    local burn_eccentric is arctan2(sqrt(1-eccentricity^2)*sin(burn_anomaly),eccentricity+cos(burn_anomaly)).
    local entry_eccentric is arctan2(sqrt(1-eccentricity^2)*sin(entry_anomaly),eccentricity+cos(entry_anomaly)).
    local burn_mean is burn_eccentric*constant:degtorad-eccentricity*sin(burn_eccentric).
    local entry_mean is entry_eccentric*constant:degtorad-eccentricity*sin(entry_eccentric).
    local mean_delta is mod(entry_mean-burn_mean+2*constant:pi,2*constant:pi).
    local coast_time is mean_delta*sqrt(semimajor^3/body_mu).
    local entry_r is (peri_unit*cos(entry_anomaly)+transverse_unit*sin(entry_anomaly))*interface_radius.
    local entry_v is (peri_unit*(-sin(entry_anomaly))+transverse_unit*(eccentricity+cos(entry_anomaly)))*sqrt(body_mu/parameter_m).
    set answer["valid"] to true.
    set answer["reason"] to "analytic_arc".
    set answer["delta_v"] to burn_v:mag-after_v:mag.
    set answer["prograde"] to -answer["delta_v"].
    set answer["entry_r"] to entry_r.
    set answer["entry_v"] to entry_v.
    set answer["orbit_normal"] to orbit_normal.
    set answer["coast_time"] to coast_time.
    set answer["entry_speed"] to entry_v:mag.
    set answer["entry_angle"] to arcsin(vdot(entry_v,entry_r:normalized)/entry_v:mag).
    return answer.
}
function deorbit_rotate {
    parameter ground_r, spin_axis, rotation_degrees.
    return ground_r*cos(rotation_degrees)+vcrs(spin_axis,ground_r)*sin(rotation_degrees)+
        spin_axis*vdot(spin_axis,ground_r)*(1-cos(rotation_degrees)).
}
function deorbit_reason_rank {
    parameter why.
    if why = "too_fast_aerobrake_first" { return 7. }
    if why = "opposed_runway_approach" { return 6. }
    if why = "target_outside_orbital_plane" { return 5. }
    if why = "dv_or_fuel_limit" { return 4. }
    if why = "entry_speed_limit" or why = "entry_energy_or_time_limit" { return 3. }
    if why = "outside_entry_envelope" { return 2. }
    if why = "no_inbound_interface" { return 1. }
    return 0.
}
// Where the entry has to end: on the extended centreline, and beside it when the craft does not arrive
// along it (define_TEAM_interface, lib_navigation.ks). For an arrival across and against the landing
// direction that point lies UPSTREAM behind the runway and 100 km to the side. One nearly against it ends its
// entry UPSTREAM before the runway on its own side (team_interface_overflies): planned to the runway, flight 1139
// had 161 km of crossrange to a target it could not reach.
function deorbit_team_point {
    parameter target_r, landing_direction, entry_r, upstream, body_radius.
    local target_up is target_r:normalized.
    local landing is vxcl(target_up,landing_direction):normalized.
    local upstream_angle is upstream/body_radius*constant:radtodeg.
    local centre_up is target_up*cos(upstream_angle)-landing*sin(upstream_angle).
    local course is landing*cos(upstream_angle)+target_up*sin(upstream_angle).
    local inbound is -vxcl(centre_up,entry_r):normalized.
    local right_side is vcrs(centre_up,course).
    local approach_error is arctan2(vdot(inbound,right_side),vdot(inbound,course)).
    if team_interface_overflies(approach_error) {
        return lex("approach_error",approach_error,"overflies",true,
            "position",(target_up*cos(upstream_angle)+landing*sin(upstream_angle))*body_radius).
    }
    local side_angle is team_interface_lateral_offset(approach_error,0)/body_radius*constant:radtodeg.
    return lex("approach_error",approach_error,"overflies",false,
        "position",(centre_up*cos(side_angle)+right_side*sin(side_angle))*body_radius).
}
// RANGE_AHEAD: how far before the runway the scored point lies on a straight-in approach. The limits count to the runway.
function deorbit_score {
    parameter arc, target_r, body_radius, cfg, range_ahead is 0.
    set arc["fuel_only"] to false.
    if not arc["valid"] { return arc. }
    set arc["crossrange_m"] to arcsin(max(-1,min(1,vdot(target_r:normalized,arc["orbit_normal"]))))*constant:degtorad*body_radius.
    local projected_target is target_r-arc["orbit_normal"]*vdot(target_r,arc["orbit_normal"]).
    if projected_target:mag < 1 {
        set arc["valid"] to false. set arc["reason"] to "target_outside_orbital_plane". return arc.
    }
    local entry_unit is arc["entry_r"]:normalized.
    set arc["range_m"] to arctan2(vdot(vcrs(entry_unit,projected_target:normalized),arc["orbit_normal"]),vdot(entry_unit,projected_target:normalized))*constant:degtorad*body_radius+range_ahead.
    if abs(arc["crossrange_m"]) > cfg["max_crossrange"] { set arc["valid"] to false. set arc["reason"] to "target_outside_orbital_plane". }
    if arc["range_m"] < cfg["min_range"] or arc["range_m"] > cfg["max_range"] { set arc["valid"] to false. set arc["reason"] to "outside_entry_envelope". }
    // With more fuel for the burn this pass would do: see reentry_deorbit_use_reserve.
    set arc["fuel_only"] to arc["valid"] and arc["delta_v"] > cfg["available_dv"] and arc["delta_v"] <= cfg["max_dv"].
    if arc["delta_v"] > min(cfg["max_dv"],cfg["available_dv"]) { set arc["valid"] to false. set arc["reason"] to "dv_or_fuel_limit". }
    if arc["coast_time"] > cfg["max_entry_time"] or arc["entry_angle"] < cfg["min_entry_angle"] or arc["entry_angle"] > cfg["max_entry_angle"] { set arc["valid"] to false. set arc["fuel_only"] to false. set arc["reason"] to "entry_energy_or_time_limit". }
    return arc.
}
function deorbit_begin {
    parameter target_site, cfg is deorbit_config().
    local now_ut is time:seconds.
    local spin_axis is ship:body:angularvel:normalized.
    local period_seconds is ship:orbit:period.
    local search_window is period_seconds*cfg["orbits"].
    if cfg:haskey("min_search_window") { set search_window to max(search_window,cfg["min_search_window"]). }
    local horizon is min(cfg["max_wait"],search_window).
    local spin_rate is ship:body:angularvel:mag.
    local extended_horizon is horizon.
    if ship:body:atm:exists and spin_rate > 0 {
        // The runway rotates relative to the orbital plane. A full rotation
        // plus one orbit bounds the retry when the initial pass window is empty.
        // On Kerbin six orbits miss 10 to 35% of the planes of inclined orbits above 150 km.
        // From a high orbit only one burn per long revolution can meet a pass (flight 1148 found none in 1.9 days).
        local spin_period is 2*constant:pi/spin_rate.
        local spare_orbits is 1.
        if period_seconds > spin_period/6 { set spare_orbits to 12. }
        set extended_horizon to max(horizon,min(cfg["max_wait"],spin_period+period_seconds*spare_orbits)).
    }
    local result is deorbit_empty("no_entry_pass_in_search_window").
    local done_now is not ship:body:atm:exists or ship:periapsis < ship:body:atm:height or period_seconds <= 0.
    if done_now { set result["reason"] to "requires_bound_orbit_above_atmosphere". }
    return lex("done",done_now,"result",result,"cfg",cfg,"epoch",now_ut,
        "next_ut",now_ut+cfg["lead_time"],"search_start_ut",now_ut+cfg["lead_time"],"end_ut",now_ut+horizon,
        "max_end_ut",now_ut+extended_horizon,"window_extension_s",max(1,2*period_seconds),"window_extensions",0,
        "first_end_ut",now_ut+horizon,"periapsis_adjustment",0,
        "try_deeper_arc",cfg:haskey("runway_direction") and ship:apoapsis < 130000,
        "step_seconds",max(1,period_seconds/max(12,cfg["samples_per_orbit"])),
        "target_r",target_site:position-ship:body:position,"spin_axis",spin_axis,
        "spin_rate",spin_rate,"best_cost",1e30,
        "sample_count",0,"feasible_count",0,"opposed_count",0,"fuel_only_count",0,"last_rejection","","coarse_range_m",-1,
        "max_feasible_range_m",-1).
}
// The same search once more with the runway itself as the target, under the same
// limits. For when no usable pass leads to the point beside the approach.
function deorbit_runway_search {
    parameter scan_state.
    scan_state["cfg"]:remove("team_upstream").
    set scan_state["fuel_only_count"] to 0.
    set scan_state["next_ut"] to time:seconds+scan_state["cfg"]["lead_time"].
    set scan_state["search_start_ut"] to scan_state["next_ut"].
    set scan_state["done"] to scan_state["next_ut"] > scan_state["end_ut"].
    return scan_state.
}
// One candidate per call. Caller must yield between calls at standard IPU.
// Kerbin: a usable pass with a glide far from the wanted one. From high orbits the first window can hold nothing
// better (flight 1191: 1,494 km for 942, ended 41 km short), while the same day has a good one.
function deorbit_poor_pass {
    parameter scan_state.
    local pass is scan_state["result"].
    return pass["valid"] and pass:haskey("preferred_range_m") and scan_state["cfg"]:haskey("team_upstream") and
        body_is_kerbin() and abs(pass["range_m"]-pass["preferred_range_m"]) > 250000.
}
function deorbit_step {
    parameter scan_state.
    if scan_state["done"] { return scan_state. }
    local cfg is scan_state["cfg"].
    set scan_state["sample_count"] to scan_state["sample_count"]+1.
    local burn_ut is scan_state["next_ut"].
    local burn_r is positionat(ship,burn_ut)-ship:body:position.
    local extra_depth is 0.
    if cfg:haskey("extra_depth") { set extra_depth to cfg["extra_depth"]. }
    local planned_pe is deorbit_periapsis_for_height(burn_r:mag-ship:body:radius,extra_depth) + scan_state["periapsis_adjustment"].
    local burn_v is velocityat(ship,burn_ut):orbit.
    local arc is deorbit_arc(ship:body:mu,burn_r,
        burn_v,ship:body:radius+planned_pe,ship:body:radius+cfg["interface_altitude"]).
    if arc["valid"] {
        set arc["planned_periapsis"] to planned_pe.
        set arc["node_ut"] to burn_ut.
        set arc["entry_ut"] to burn_ut+arc["coast_time"].
        local target_at_entry is deorbit_rotate(scan_state["target_r"],scan_state["spin_axis"],
            scan_state["spin_rate"]*(arc["entry_ut"]-scan_state["epoch"])*constant:radtodeg).
        local range_ahead is 0.
        if cfg:haskey("team_upstream") {
            // A target behind the runway and 100 km to the side needs another pass than the runway does:
            // flight 760 was planned to the runway and its entry never had a solution.
            // The entry chooses the side of that point from where the craft is when it starts, higher up.
            local start_arc is deorbit_arc(ship:body:mu,burn_r,
                burn_v,ship:body:radius+planned_pe,ship:body:radius+cfg["team_start_altitude"]).
            if not start_arc["valid"] { set start_arc to arc. }
            local start_turn is scan_state["spin_rate"]*(burn_ut+start_arc["coast_time"]-scan_state["epoch"])*constant:radtodeg.
            local team_point is deorbit_team_point(deorbit_rotate(scan_state["target_r"],scan_state["spin_axis"],start_turn),
                deorbit_rotate(cfg["landing_direction"],scan_state["spin_axis"],start_turn),
                start_arc["entry_r"],cfg["team_upstream"],ship:body:radius).
            arc:add("runway_heading_error",team_point["approach_error"]).
            // For every pass the entry ends there, not only for one across the runway: planned to the
            // runway, flights 777 and 976 had 90 km of crossrange on paper and 139 km to fly.
            arc:add("team_point",true).
            arc:add("overflies",team_point["overflies"]).
            set target_at_entry to deorbit_rotate(team_point["position"],scan_state["spin_axis"],
                scan_state["spin_rate"]*(arc["coast_time"]-start_arc["coast_time"])*constant:radtodeg).
            set range_ahead to cfg["team_upstream"].
        }
        set arc to deorbit_score(arc,target_at_entry,ship:body:radius,cfg,range_ahead).
        if (arc["valid"] or arc["fuel_only"]) and cfg:haskey("runway_direction") {
            local runway_at_entry is deorbit_rotate(cfg["runway_direction"],scan_state["spin_axis"],
                scan_state["spin_rate"]*(arc["entry_ut"]-scan_state["epoch"])*constant:radtodeg).
            local target_up is target_at_entry:normalized.
            local projected_target is vxcl(arc["orbit_normal"],target_up):normalized.
            local inbound_track is vxcl(target_up,vcrs(arc["orbit_normal"],projected_target)).
            local runway_error is vang(inbound_track,vxcl(target_up,runway_at_entry)).
            arc:add("runway_heading_error",runway_error).
            if runway_error >= 90 {
                set arc["valid"] to false.
                set arc["fuel_only"] to false.
                set arc["reason"] to "opposed_runway_approach".
                set scan_state["opposed_count"] to scan_state["opposed_count"]+1.
            }
        }
        // Account for rotating air and increased energy without an aero solve.
        local surface_entry_v is arc["entry_v"]-vcrs(ship:body:angularvel,arc["entry_r"]).
        if cfg:haskey("max_surface_speed") {
            if surface_entry_v:mag > cfg["max_surface_speed"] {
                set arc["valid"] to false.
                set arc["fuel_only"] to false.
                set arc["reason"] to "too_fast_aerobrake_first".
            }
        }
        if arc["fuel_only"] { set scan_state["fuel_only_count"] to scan_state["fuel_only_count"]+1. }
        if not arc["valid"] { set scan_state["last_rejection"] to arc["reason"]. }
        else {
            set scan_state["feasible_count"] to scan_state["feasible_count"]+1.
            set scan_state["max_feasible_range_m"] to max(scan_state["max_feasible_range_m"],arc["range_m"]).
        }
        local preferred_floor is 750000.
        local preferred_ceiling is 1400000.
        local range_reference_speed is 2100.
        local crossrange_weight is 2.
        if cfg:haskey("preferred_floor") { set preferred_floor to cfg["preferred_floor"]. }
        if cfg:haskey("preferred_ceiling") { set preferred_ceiling to cfg["preferred_ceiling"]. }
        if cfg:haskey("range_reference_speed") { set range_reference_speed to cfg["range_reference_speed"]. }
        if cfg:haskey("crossrange_weight") { set crossrange_weight to cfg["crossrange_weight"]. }
        local range_bias is 0.
        if cfg:haskey("range_bias_m") { set range_bias to cfg["range_bias_m"]. }
        local wanted_range is 0.
        if body_is_kerbin() {
            set wanted_range to deorbit_kerbin_range(surface_entry_v:mag,
                arcsin(vdot(surface_entry_v,arc["entry_r"]:normalized)/surface_entry_v:mag)).
        } else {
            set wanted_range to cfg["preferred_range"]*(surface_entry_v:mag/range_reference_speed)^2.
        }
        local preferred is min(preferred_ceiling,max(preferred_floor,wanted_range + range_bias)).
        local candidate_cost is abs(arc["range_m"]-preferred)+abs(arc["crossrange_m"])*crossrange_weight+
            arc["delta_v"]*100+(burn_ut-scan_state["epoch"])*5.
        if arc["valid"] and candidate_cost < scan_state["best_cost"] {
            arc:add("preferred_range_m",preferred).
            set scan_state["best_cost"] to candidate_cost.
            set scan_state["result"] to arc.
        }
    }
    if not arc["valid"] {
        set scan_state["last_rejection"] to arc["reason"].
        if not scan_state["result"]["valid"] and
           deorbit_reason_rank(arc["reason"]) > deorbit_reason_rank(scan_state["result"]["reason"]) {
            set scan_state["result"]["reason"] to arc["reason"].
        }
    }
    set scan_state["next_ut"] to burn_ut+scan_state["step_seconds"].
    if scan_state["next_ut"] > scan_state["end_ut"] {
        set scan_state["done"] to true.
        if (not scan_state["result"]["valid"] or deorbit_poor_pass(scan_state)) and scan_state["next_ut"] <= scan_state["max_end_ut"] {
            set scan_state["end_ut"] to min(scan_state["max_end_ut"],scan_state["end_ut"]+scan_state["window_extension_s"]).
            set scan_state["window_extensions"] to scan_state["window_extensions"]+1.
            set scan_state["done"] to false.
        } else if not scan_state["result"]["valid"] and scan_state["fuel_only_count"] = 0 and cfg:haskey("team_upstream") {
            // No pass leads there: take one that leads to the runway, as for a straight-in approach.
            // Passes that only lack fuel are the caller's decision (reentry_deorbit_update).
            set scan_state to deorbit_runway_search(scan_state).
        } else if not scan_state["result"]["valid"] and scan_state["try_deeper_arc"] {
            // A different coast duration changes where each burn meets the
            // rotating runway, without relaxing the approach limits.
            if scan_state["periapsis_adjustment"] = 0 and cfg:haskey("steeper_periapsis_adjustment") {
                set scan_state["periapsis_adjustment"] to cfg["steeper_periapsis_adjustment"].
            } else {
                set scan_state["try_deeper_arc"] to false.
                set scan_state["periapsis_adjustment"] to -8000.
            }
            set scan_state["next_ut"] to time:seconds+cfg["lead_time"].
            set scan_state["search_start_ut"] to scan_state["next_ut"].
            set scan_state["end_ut"] to min(scan_state["max_end_ut"],max(scan_state["first_end_ut"],scan_state["next_ut"])).
            set scan_state["done"] to scan_state["next_ut"] > scan_state["max_end_ut"].
        } else if scan_state["coarse_range_m"] < 0 and scan_state["result"]["valid"] and
            cfg:haskey("refine_subdivisions") and cfg["refine_subdivisions"] > 1 {
            // Reuse the same feasible-arc scoring near the best coarse sample.
            // The initial Duna time grid represents about 10 km of entry range.
            local winner is scan_state["result"]["node_ut"].
            local coarse_step is scan_state["step_seconds"].
            set scan_state["coarse_range_m"] to scan_state["result"]["range_m"].
            set scan_state["next_ut"] to max(scan_state["search_start_ut"],winner-coarse_step).
            set scan_state["end_ut"] to min(scan_state["end_ut"],winner+coarse_step).
            set scan_state["step_seconds"] to coarse_step/cfg["refine_subdivisions"].
            set scan_state["done"] to false.
        }
    }
    return scan_state.
}
function deorbit_plan {
    parameter target_site.
    local scan_state is deorbit_begin(target_site).
    until scan_state["done"] { set scan_state to deorbit_step(scan_state). wait 0. }
    return scan_state["result"].
}
