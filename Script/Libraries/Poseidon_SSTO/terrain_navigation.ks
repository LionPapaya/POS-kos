// Terrain corridors shared by departure planning and GPWS. No flight logging
// or aerodynamic trajectory simulator calls belong in this library.
// These are conservative sampled paths, not a guarantee between terrain probes.
function terrain_heading_delta {
    parameter desired_course, current_course.
    local delta_course is desired_course-current_course.
    if abs(delta_course) > 180 { return delta_course-360*round(delta_course/360). }
    return delta_course.
}

// Distance-integrated climb envelope: weak initial climb, then a gradual
// transition to the derated established-climb gradient. Absolute evaluation
// keeps the result independent of the terrain sampling interval.
function terrain_departure_height_gain {
    parameter distance_m, navigation_config.
    local ramp_distance is max(1,navigation_config["departure_climb_ramp"]).
    local established_distance is max(0,distance_m-navigation_config["departure_climb_delay"]).
    local ramp_progress is min(ramp_distance,established_distance).
    local effective_distance is ramp_progress^2/(2*ramp_distance)+max(0,established_distance-ramp_distance).
    return navigation_config["departure_initial_gradient"]*distance_m+
        (navigation_config["departure_gradient"]-navigation_config["departure_initial_gradient"])*effective_distance.
}

// What a pull-up started now can do. The lift per kPa of dynamic pressure, the response and
// the roll-out time are fitted to 55 recorded pull-ups (flights 604 to 800: 35 to 50 t, 126 to
// 281 m/s, 17 to 132 m/s of sink, up to 59 degrees of bank). The height lost was never more
// than 17 m above this model and mostly 50 to 100 m below it. No FAR query is needed.
function terrain_escape_capability {
    parameter pressure_kpa, craft_mass, local_gravity, path_speed, path_vs, bank_angle, powered, escape_config.
    local pressure_blend is max(0,min(1,(pressure_kpa-escape_config["low_pressure"])/
        (escape_config["high_pressure"]-escape_config["low_pressure"]))).
    local lift_per_kpa is escape_config["low_pressure_lift"]+pressure_blend*
        (escape_config["high_pressure_lift"]-escape_config["low_pressure_lift"]).
    local level_fraction is sqrt(max(0,1-(path_vs/max(1,path_speed))^2)).
    local net_acceleration is lift_per_kpa*pressure_kpa/max(0.001,craft_mass)*level_fraction-local_gravity.
    local climb_speed is 0.
    if powered { set climb_speed to min(escape_config["maximum_climb"],escape_config["climb_gradient"]*path_speed). }
    return lex("valid",true,
        "acceleration",max(escape_config["minimum_acceleration"],min(escape_config["maximum_acceleration"],net_acceleration)),
        "response",escape_config["response_seconds"]+max(0,abs(bank_angle)-escape_config["free_bank"])/escape_config["roll_rate"],
        "climb",climb_speed,"powered",powered,"pressure",pressure_kpa,"speed",path_speed,"vs",path_vs,"mass",craft_mass).
}

// Height gained by a pull-up that starts after extra_delay. Until then the present sink goes on.
function terrain_recovery_height_gain {
    parameter elapsed_seconds, initial_vs, extra_delay, escape.
    local initial_climb is min(initial_vs,escape["climb"]).
    local active_seconds is max(0,elapsed_seconds-escape["response"]-extra_delay).
    local accelerating_seconds is min(active_seconds,(escape["climb"]-initial_climb)/escape["acceleration"]).
    return initial_climb*elapsed_seconds + escape["acceleration"]*
        (0.5*accelerating_seconds^2+accelerating_seconds*(active_seconds-accelerating_seconds)).
}

// Seconds a pull-up can still be put off, from its margin at each tried delay. -1: too late
// already. Over level ground the margin falls linearly with the delay, so this is exact there.
function terrain_safe_delay {
    parameter recovery_margins, recovery_delays.
    if recovery_margins[0] < 0 { return -1. }
    local delay_index is 1.
    until delay_index >= recovery_delays:length {
        if recovery_margins[delay_index] < 0 {
            local last_margin is recovery_margins[delay_index-1].
            return recovery_delays[delay_index-1]+(recovery_delays[delay_index]-recovery_delays[delay_index-1])*
                last_margin/(last_margin-recovery_margins[delay_index]).
        }
        set delay_index to delay_index+1.
    }
    return recovery_delays[recovery_delays:length-1].
}

function terrain_path_create {
    parameter origin_point, initial_course, first_course, final_course,
        path_speed, bottom_height, path_vs, local_gravity, navigation_config,
        departure_mode is false, initial_roll is 0, escape is lex("valid",false), escape_floor is 0.
    local path_range is min(navigation_config["maximum_range"],max(navigation_config["minimum_range"],
        path_speed*navigation_config["horizon_seconds"] +
        0.5*navigation_config["scan_acceleration"]*navigation_config["horizon_seconds"]^2)).
    if departure_mode { set path_range to navigation_config["departure_range"]. }
    local recovery_margins is list().
    local near_margins is list().
    for recovery_delay in navigation_config["recovery_delays"] {
        recovery_margins:add(999999).
        near_margins:add(999999).
    }
    return lex("point",origin_point,"origin",origin_point,"course",initial_course,
        "first_course",first_course,"final_course",final_course,
        "speed",max(path_speed,60),"bottom",bottom_height,"vs",path_vs,
        "gravity",local_gravity,"initial_roll",initial_roll,"departure",departure_mode,"distance",0,
        "elapsed",0,"range",path_range,"margin",999999,"clearance",999999,
        "conflict_time",999999,"threat_lat",0,"threat_lng",0,"threat_height",0,
        "approach",lex(),"intercept",false,"approach_blocked",false,"glideslope_clearance",999999,"glideslope_distance",0,
        "glideslope_threat_lat",0,"glideslope_threat_lng",0,"glideslope_threat_height",0,"done",false,"waypoints",list(),"next_waypoint",1000,
        "escape",escape,"escape_floor",escape_floor,"recovery_margins",recovery_margins,"near_margins",near_margins,
        "recovery_conflict_time",999999,"recovery_threat_lat",0,"recovery_threat_lng",0,
        "recovery_threat_height",0,"last_height",-999999,"initial_speed",path_speed,
        "initial_bottom",bottom_height,"worst_distance",0,"worst_bottom",bottom_height,
        "worst_required_clearance",0,"required_gradient",0).
}

// Height of the glideslope above this terrain, judged from the threshold.
// 999999: ground within the margin of runway height, which never constrains.
// -999999: higher ground at or beyond the threshold, under no glideslope.
function terrain_glideslope_clearance {
    parameter approach, probe_point, probe_height.
    if probe_height-approach["altitude"] <= approach["margin"] { return lex("clearance",999999,"distance",0). }
    local distance is calcdistance_m(approach["start"],probe_point).
    local bearing_error is normalized_heading_error(heading_between(approach["start"],probe_point),
        approach["heading"]+180).
    if distance*cos(bearing_error) <= 0 { return lex("clearance",-999999,"distance",distance). }
    return lex("clearance",calculate_glideslope_alt(distance,approach["altitude"])-probe_height,"distance",distance).
}

// Does terrain stand in the way of an approach flown down the glideslope?
// Ahead of the threshold the room under the glideslope is allowed, less a
// clearance; near and beyond it only ground about level with the runway is.
function terrain_approach_obstructed {
    parameter approach, probe_point, probe_height.
    return terrain_glideslope_clearance(approach,probe_point,probe_height)["clearance"] < approach["clearance"].
}

// An intercept to the centreline bends onto it. Follow that bend: scanned as a
// straight line, the 15-24 degree intercept of flight 468 ran into a hill
// beside the runway and was pulled 500 m above the glideslope.
function terrain_final_intercept {
    parameter approach, path_point, path_course.
    local distance is calcdistance_m(approach["start"],path_point).
    local bearing_error is normalized_heading_error(heading_between(approach["start"],path_point),
        approach["heading"]+180).
    local along_track is distance*cos(bearing_error).
    return lex("along_track",along_track,"course",terminal_final_intercept_heading(path_course,approach["heading"],
        distance*sin(bearing_error),along_track,
        normalized_heading_error(path_course,approach["heading"]),approach["intercept"],approach["intercept_lookahead"])).
}

// Both corridor edges, left then right. Same solution as
// get_geoposition_along_heading at 90 degrees to the track, with the terms the
// two mirrored points share evaluated once.
function terrain_corridor_edges {
    parameter centre_point, path_course, corridor_width.
    local angular_deg is corridor_width/ship:body:radius*constant:radtodeg.
    local start_lat is centre_point:lat.
    local start_sin is sin(start_lat).
    local distance_cos is cos(angular_deg).
    local across_sin is sin(angular_deg)*cos(start_lat).
    local ahead_sin is start_sin*distance_cos.
    local lat_sin is across_sin*cos(path_course+90).
    local lng_sin is sin(path_course+90)*across_sin.
    local left_lat is arcsin(max(-1,min(1,ahead_sin-lat_sin))).
    local right_lat is arcsin(max(-1,min(1,ahead_sin+lat_sin))).
    return list(
        latlng(left_lat,navigation_longitude_delta(centre_point:lng+arctan2(-lng_sin,distance_cos-start_sin*sin(left_lat)))),
        latlng(right_lat,navigation_longitude_delta(centre_point:lng+arctan2(lng_sin,distance_cos-start_sin*sin(right_lat))))).
}

// One station samples the centre and both corridor edges. Flight code budgets
// stations per update; preflight yields between batches with brakes held.
function terrain_path_advance {
    parameter terrain_path_state, navigation_config.
    if terrain_path_state["done"] { return. }
    // This is the busiest terrain code. Read each lexicon entry once.
    local departure_mode is terrain_path_state["departure"].
    local path_distance is terrain_path_state["distance"].
    local path_elapsed is terrain_path_state["elapsed"].
    local path_course is terrain_path_state["course"].
    local path_speed is terrain_path_state["speed"].
    local path_vs is terrain_path_state["vs"].
    local response_seconds is navigation_config["response_seconds"].
    local station_distance is min(navigation_config["sample_spacing"],terrain_path_state["range"]-path_distance).
    local intercept_course is path_course.
    if terrain_path_state["intercept"] {
        local intercept is terrain_final_intercept(terrain_path_state["approach"],terrain_path_state["point"],path_course).
        // The flare and landing own the path from the threshold on.
        if intercept["along_track"] <= station_distance {
            set terrain_path_state["done"] to true.
            return.
        }
        set intercept_course to intercept["course"].
    }
    local next_speed is path_speed.
    if not departure_mode { set next_speed to sqrt(path_speed^2+2*navigation_config["scan_acceleration"]*station_distance). }
    local station_dt is 2*station_distance/(path_speed+next_speed).
    local turn_angle is 0.
    local response_delay is response_seconds.
    if departure_mode { set response_delay to navigation_config["departure_response_seconds"]. }
    // The craft already tracks the intercept: no sensing or command delay.
    if terrain_path_state["intercept"] { set response_delay to 0. }
    if path_elapsed >= response_delay {
        local desired_course is terrain_path_state["first_course"].
        local heading_gain is navigation_config["escape_heading_gain"].
        local bank_limit is navigation_config["prediction_bank"].
        if departure_mode {
            if path_distance >= navigation_config["departure_dogleg_distance"] { set desired_course to terrain_path_state["final_course"]. }
            set heading_gain to navigation_config["departure_heading_gain"].
        } else if terrain_path_state["intercept"] {
            set desired_course to intercept_course.
            // The intercept rolls out with its own planned bank.
            set bank_limit to max(bank_limit,terrain_path_state["approach"]["intercept"]["final_intercept_bank"]).
        }
        local course_error is terrain_heading_delta(desired_course,path_course).
        if course_error <> 0 {
            local turn_limit is terrain_path_state["gravity"]*
                tan(min(bank_limit,abs(course_error)*heading_gain))/
                next_speed*constant:radtodeg*station_dt.
            set turn_angle to max(-turn_limit,min(turn_limit,course_error)).
        }
    } else if not departure_mode {
        // Retain the initial bank during sensing/command delay, then roll it
        // out. A lateral escape cannot start from an already level aircraft.
        local roll_fraction is max(0,min(1,1-max(0,path_elapsed-navigation_config["roll_hold_seconds"])/
            navigation_config["rollout_seconds"])).
        set turn_angle to terrain_path_state["gravity"]*tan(max(-60,min(60,terrain_path_state["initial_roll"]))*roll_fraction)/
            next_speed*constant:radtodeg*station_dt.
    }
    // Midpoint integration approximates the curved track; corridor width
    // includes position/tracking uncertainty. Never teleport onto a new ray.
    local path_point is get_geoposition_along_heading(terrain_path_state["point"],path_course+turn_angle/2,station_distance).
    set path_course to path_course+turn_angle.
    set path_elapsed to path_elapsed+station_dt.
    set path_distance to path_distance+station_distance.
    set terrain_path_state["point"] to path_point.
    set terrain_path_state["course"] to path_course.
    set terrain_path_state["speed"] to next_speed.
    set terrain_path_state["elapsed"] to path_elapsed.
    set terrain_path_state["distance"] to path_distance.
    local station_floor is navigation_config["clearance"].
    local path_bottom is 0.
    if departure_mode {
        set path_bottom to terrain_path_state["initial_bottom"]+
            terrain_departure_height_gain(path_distance,navigation_config).
        local initial_clearance is navigation_config["departure_initial_clearance"].
        set station_floor to initial_clearance+(station_floor-initial_clearance)*
            min(1,path_distance/navigation_config["departure_clearance_ramp"]).
    } else {
        // No credit for commanded AoA. Cap observed positive climb; turning
        // candidates additionally reserve sink while banked.
        set path_bottom to terrain_path_state["bottom"]+min(path_vs,navigation_config["climb_credit"])*station_dt.
        if abs(turn_angle) > 0.01 { set path_bottom to path_bottom-navigation_config["turn_sink_reserve"]*station_dt. }
    }
    set terrain_path_state["bottom"] to path_bottom.
    // All three terrain queries are made. They share one predicted height and
    // one floor, so only the highest ground can set the station's margin.
    local corridor_width is navigation_config["corridor_width"]+path_distance*navigation_config["corridor_growth"].
    local highest_probe_point is path_point.
    local highest_probe_height is path_point:terrainheight.
    for probe_point in terrain_corridor_edges(path_point,path_course,corridor_width) {
        if probe_point:terrainheight > highest_probe_height {
            set highest_probe_height to probe_point:terrainheight.
            set highest_probe_point to probe_point.
        }
    }
    if highest_probe_height < 0 and ship:body:hasocean {
        set highest_probe_height to 0.
        set highest_probe_point to path_point.
    }
    local probe_clearance is path_bottom-highest_probe_height.
    local probe_margin is probe_clearance-station_floor.
    if departure_mode {
        set terrain_path_state["required_gradient"] to max(terrain_path_state["required_gradient"],
            (highest_probe_height+station_floor-terrain_path_state["initial_bottom"])/max(1,path_distance)).
    }
    if probe_margin < terrain_path_state["margin"] {
        set terrain_path_state["margin"] to probe_margin.
        set terrain_path_state["clearance"] to probe_clearance.
        set terrain_path_state["worst_distance"] to path_distance.
        set terrain_path_state["worst_bottom"] to path_bottom.
        set terrain_path_state["worst_required_clearance"] to station_floor.
        set terrain_path_state["threat_lat"] to highest_probe_point:lat.
        set terrain_path_state["threat_lng"] to highest_probe_point:lng.
        set terrain_path_state["threat_height"] to highest_probe_height.
    }
    if probe_margin < 0 { set terrain_path_state["conflict_time"] to min(terrain_path_state["conflict_time"],path_elapsed). }
    local approach is terrain_path_state["approach"].
    if approach:haskey("start") {
        local glideslope_check is terrain_glideslope_clearance(approach,highest_probe_point,highest_probe_height).
        if glideslope_check["clearance"] < approach["clearance"] {
            set terrain_path_state["approach_blocked"] to true.
        }
        // A captured final only flies the steep segment ahead of the
        // threshold; nearer in, the flare owns the path and fields sit on
        // terrain up to 75 m above the runway (flights 387, 641).
        if glideslope_check["clearance"] > -999999 and glideslope_check["distance"] >= approach["steep_distance"] and
           glideslope_check["clearance"] < terrain_path_state["glideslope_clearance"] {
            set terrain_path_state["glideslope_clearance"] to glideslope_check["clearance"].
            set terrain_path_state["glideslope_distance"] to glideslope_check["distance"].
            set terrain_path_state["glideslope_threat_lat"] to highest_probe_point:lat.
            set terrain_path_state["glideslope_threat_lng"] to highest_probe_point:lng.
            set terrain_path_state["glideslope_threat_height"] to highest_probe_height.
        }
    }
    if departure_mode {
        if path_distance >= terrain_path_state["next_waypoint"] or path_distance >= terrain_path_state["range"] {
            terrain_path_state["waypoints"]:add(path_point).
            set terrain_path_state["next_waypoint"] to terrain_path_state["next_waypoint"]+1000.
        }
    } else if terrain_path_state["escape"]["valid"] {
        // Every vertical candidate shares this station's footprint. Compare
        // once with its highest terrain probe. Ground between two stations may
        // stand higher than both: uneven ground asks for more room.
        local escape is terrain_path_state["escape"].
        local recovery_margins is terrain_path_state["recovery_margins"].
        local near_margins is terrain_path_state["near_margins"].
        local arrest_seconds is escape["response"]+max(0,-path_vs)/escape["acceleration"].
        local last_height is terrain_path_state["last_height"].
        if last_height = -999999 { set last_height to highest_probe_height. }
        set terrain_path_state["last_height"] to highest_probe_height.
        local margin_base is terrain_path_state["initial_bottom"]-highest_probe_height-terrain_path_state["escape_floor"]-
            navigation_config["roughness_fraction"]*abs(highest_probe_height-last_height).
        local recovery_index is 0.
        for recovery_delay in navigation_config["recovery_delays"] {
            // The recovery curve falls to its lowest point, then rises. One
            // clamped evaluation gives the minimum over the interval, also
            // when the descent ends between two stations.
            local minimum_seconds is path_elapsed-station_dt.
            if path_vs < 0 {
                set minimum_seconds to max(minimum_seconds,min(path_elapsed,
                    arrest_seconds+recovery_delay)).
            }
            local recovery_margin is margin_base+terrain_recovery_height_gain(minimum_seconds,
                path_vs,recovery_delay,escape).
            // The ground met before the descent has ended. Only pulling up clears it, while
            // higher ground farther on may still be passed by turning.
            if path_elapsed-station_dt <= arrest_seconds+recovery_delay+navigation_config["near_tail_seconds"] and
               recovery_margin < near_margins[recovery_index] {
                set near_margins[recovery_index] to recovery_margin.
            }
            if recovery_margin < recovery_margins[recovery_index] {
                set recovery_margins[recovery_index] to recovery_margin.
                if recovery_index = 0 {
                    set terrain_path_state["recovery_threat_lat"] to highest_probe_point:lat.
                    set terrain_path_state["recovery_threat_lng"] to highest_probe_point:lng.
                    set terrain_path_state["recovery_threat_height"] to highest_probe_height.
                    if recovery_margin < 0 {
                        set terrain_path_state["recovery_conflict_time"] to min(terrain_path_state["recovery_conflict_time"],path_elapsed).
                    }
                }
            }
            set recovery_index to recovery_index+1.
        }
    }
    set terrain_path_state["done"] to path_distance >= terrain_path_state["range"].
}

function terrain_navigation_config {
    // Copy so a mass-dependent departure gradient cannot mutate GPWS tuning.
    parameter source_config, departure_mass is 69.5.
    local result_config is source_config:copy.
    local mass_factor is min(1,(source_config["reference_mass"]/max(1,departure_mass))^2).
    set result_config["departure_gradient"] to source_config["departure_gradient"]*mass_factor.
    set result_config["departure_initial_gradient"] to source_config["departure_initial_gradient"]*mass_factor.
    return result_config.
}

function terrain_departure_plan {
    parameter active_runway, takeoff_prediction, orbital_course, navigation_config.
    local result_plan is lex("valid",false,"reason","unknown_runway","waypoints",list(),
        "index",0,"margin",-999999,"first_course",0,"score",999999,
        "origin",ship:geoposition,"planned_ut",time:seconds,"mass",ship:mass,
        "model_gradient",navigation_config["departure_gradient"],"model_speed",navigation_config["departure_speed"],
        "model_initial_gradient",navigation_config["departure_initial_gradient"],
        "model_climb_delay",navigation_config["departure_climb_delay"],
        "model_climb_ramp",navigation_config["departure_climb_ramp"],
        "sample_spacing",navigation_config["sample_spacing"],"model_valid",false,
        "candidates",list(),"best_rejected",lex()).
    // find_active_runway() returns heading/altitude sentinels, not a
    // selected flag (that flag belongs to recovery runway candidates).
    if not(active_runway:haskey("heading")) or not(active_runway:haskey("altitude")) { return result_plan. }
    if active_runway["heading"] < 0 or active_runway["altitude"] < 0 { return result_plan. }
    if not(takeoff_prediction:haskey("liftoff_distance_m")) {
        set result_plan["reason"] to "invalid_takeoff_prediction".
        return result_plan.
    }
    if takeoff_prediction["liftoff_distance_m"] <= 0 {
        set result_plan["reason"] to "invalid_takeoff_prediction".
        return result_plan.
    }
    // Plan from the earliest plausible liftoff location as well as checking
    // the runway extension, rather than treating off-runway ground as clear.
    local start_point is get_geoposition_along_heading(ship:geoposition,active_runway["heading"],
        max(0,takeoff_prediction["liftoff_distance_m"]*navigation_config["liftoff_distance_fraction"])).
    set result_plan["origin"] to start_point.
    set result_plan["reason"] to "terrain_blocked".
    local local_gravity is ship:body:mu/(ship:body:radius+ship:altitude)^2.
    local candidate_offsets is list(0,-5,5,-15,15,-30,30,-60,60,-90,90).
    candidate_offsets:add(max(-90,min(90,terrain_heading_delta(orbital_course,active_runway["heading"])))).
    for candidate_offset in candidate_offsets {
        local candidate_course is active_runway["heading"]+candidate_offset.
        local candidate_path is terrain_path_create(start_point,active_runway["heading"],candidate_course,
            orbital_course,navigation_config["departure_speed"],active_runway["altitude"]+
            navigation_config["departure_initial_clearance"],0,local_gravity,navigation_config,true).
        until candidate_path["done"] {
            local batch_index is 0.
            until batch_index >= navigation_config["stations_per_update"] or candidate_path["done"] {
                terrain_path_advance(candidate_path,navigation_config).
                set batch_index to batch_index+1.
            }
            wait 0.
        }
        // Return diagnostics to the caller. No logging or I/O in path math.
        local candidate_diagnostic is lex("course",candidate_course,"offset",candidate_offset,
            "valid",candidate_path["margin"] >= 0,"margin",candidate_path["margin"],
            "clearance",candidate_path["clearance"],"distance",candidate_path["worst_distance"],
            "predicted_bottom",candidate_path["worst_bottom"],
            "required_clearance",candidate_path["worst_required_clearance"],
            "terrain_height",candidate_path["threat_height"],"latitude",candidate_path["threat_lat"],
            "longitude",candidate_path["threat_lng"],"first_conflict_seconds",candidate_path["conflict_time"],
            "required_gradient",candidate_path["required_gradient"],
            "turn_distance",navigation_config["departure_dogleg_distance"],"final_course",orbital_course).
        result_plan["candidates"]:add(candidate_diagnostic).
        if candidate_path["margin"] < 0 {
            if result_plan["best_rejected"]:length = 0 {
                set result_plan["best_rejected"] to candidate_diagnostic.
            } else if candidate_path["margin"] > result_plan["best_rejected"]["margin"] {
                set result_plan["best_rejected"] to candidate_diagnostic.
            }
        }
        local candidate_score is abs(terrain_heading_delta(orbital_course,candidate_course))+
            0.15*abs(candidate_offset).
        if candidate_path["margin"] >= 0 and candidate_score < result_plan["score"] {
            set result_plan["valid"] to true.
            set result_plan["reason"] to "sampled_corridor".
            set result_plan["score"] to candidate_score.
            set result_plan["margin"] to candidate_path["margin"].
            set result_plan["waypoints"] to candidate_path["waypoints"].
            set result_plan["first_course"] to candidate_course.
        }
    }
    return result_plan.
}

function terrain_departure_course {
    parameter route_plan, current_point, orbital_course, navigation_config.
    if not route_plan["valid"] { return orbital_course. }
    local waypoints is route_plan["waypoints"].
    until route_plan["index"] >= waypoints:length {
        local route_waypoint is waypoints[route_plan["index"]].
        local leg_origin is route_plan["origin"].
        if route_plan["index"] > 0 { set leg_origin to waypoints[route_plan["index"]-1]. }
        local leg_course is heading_between(leg_origin,route_waypoint).
        local current_course is heading_between(current_point,route_waypoint).
        // Passed the route_waypoint's normal plane, or close enough to capture it.
        if calcdistance_m(current_point,route_waypoint) <= navigation_config["waypoint_capture"] or
           abs(terrain_heading_delta(current_course,leg_course)) > 90 {
            set route_plan["index"] to route_plan["index"]+1.
        } else { return current_course. }
    }
    return orbital_course.
}

function terrain_alignment_command {
    parameter course_error, current_vs, current_aoa, current_pitch, prograde_pitch,
        ascent_config.
    // Keep the early turn, but protect vertical lift before demanding bank.
    // Loss of climb continuously unloads the turn instead of pitching down.
    local climb_fraction is max(0,min(1,(current_vs-ascent_config["alignment_min_vs"])/
        (ascent_config["alignment_full_bank_vs"]-ascent_config["alignment_min_vs"]))).
    local bank_limit is ascent_config["runway_alignment_bank"]*climb_fraction.
    local bank_command is max(-bank_limit,min(bank_limit,-course_error*2)).
    // Use the configured lift target, not measured AoA: feeding measured AoA
    // back through bank compensation ratchets the request upward every tick.
    local lift_aoa is min(ascent_config["alignment_max_aoa"],
        ascent_config["runway_alignment_target_aoa"]/max(0.7,cos(bank_command))).
    local climb_bias is max(0,ascent_config["alignment_target_vs"]-current_vs)*ascent_config["alignment_vs_gain"].
    local pitch_command is max(0,prograde_pitch+lift_aoa+climb_bias).
    // The controller also clamps the FINAL normal command to alignment_max_pitch.
    return lex("bank",bank_command,"aoa",lift_aoa,"pitch_floor",min(ascent_config["alignment_max_pitch"],pitch_command)).
}

// Apply after AoA/bank steering has produced its pitch demand, so the limit
// constrains the final normal command rather than only a minimum pitch floor.
function terrain_alignment_pitch {
    parameter requested_pitch, alignment_command, ascent_config.
    return min(ascent_config["alignment_max_pitch"],max(requested_pitch,alignment_command["pitch_floor"])).
}

function terrain_scan_state {
    return lex("paths",list(),"phase","central","candidate_index",1,"active_offset",0,"started_ut",-999999,"completed_ut",-999999,
        "central_ut",-999999,"central_course",0,"trigger_reason","not_scanned","central_margin",999999,"conflict_ut",999999,
        "threat_lat",0,"threat_lng",0,"threat_height",0,"range",0,"central_approach_clear",false,
        "glideslope_scanned",false,"glideslope_clearance",999999,"glideslope_distance",0,
        "glideslope_threat_lat",0,"glideslope_threat_lng",0,"glideslope_threat_height",0,
        "escape_course",0,"escape_offset",0,"escape_margin",-999999,
        "escape",lex("valid",false),"escape_floor",0,"recovery_margin",-999999,"safe_delay",-1,"near_delay",-1,
        "recovery_conflict_time",999999,"time_left",999999,
        "recovery_threat_lat",0,"recovery_threat_lng",0,"recovery_threat_height",0,
        "escape_valid",false,"escape_snapshot_course",0,"snapshot_course",0,"mode","idle","next_start",0).
}

function terrain_scan_start {
    parameter scan, origin_point, track_course, path_speed, bottom_height, path_vs,
        local_gravity, navigation_config, scan_ut, initial_roll is 0, escape is lex("valid",false),
        approach is lex(), escape_floor is 0.
    set scan["started_ut"] to scan_ut.
    set scan["snapshot_course"] to track_course.
    local candidate_offset is 0.
    if scan["phase"] = "candidate" {
        set candidate_offset to navigation_config["escape_offsets"][scan["candidate_index"]].
        if escape["valid"] {
            // Banked, part of the lift turns the craft instead of raising it.
            set escape to escape:copy.
            set escape["acceleration"] to escape["acceleration"]*navigation_config["turning_lift_fraction"].
            set escape["climb"] to escape["climb"]*navigation_config["turning_lift_fraction"].
        }
    }
    set scan["active_offset"] to candidate_offset.
    set scan["paths"] to list(terrain_path_create(origin_point,track_course,track_course+candidate_offset,
        track_course+candidate_offset,path_speed,bottom_height,path_vs,local_gravity,navigation_config,false,initial_roll,escape,escape_floor)).
    set scan["paths"][0]["approach"] to approach.
    // Lateral escapes keep their own straight course.
    set scan["paths"][0]["intercept"] to scan["phase"] = "central" and approach:haskey("intercept").
}

function terrain_scan_advance {
    parameter scan, navigation_config, scan_ut.
    if scan["paths"]:length = 0 { return. }
    local active_path is scan["paths"][0].
    local station_count is 0.
    until station_count >= navigation_config["stations_per_update"] or active_path["done"] {
        terrain_path_advance(active_path,navigation_config).
        set station_count to station_count+1.
    }
    if not active_path["done"] { return. }
    if scan["phase"] = "central" {
        set scan["central_course"] to scan["snapshot_course"].
        set scan["central_margin"] to active_path["margin"].
        set scan["central_ut"] to scan["started_ut"].
        set scan["conflict_ut"] to scan["started_ut"]+active_path["conflict_time"].
        set scan["threat_lat"] to active_path["threat_lat"].
        set scan["threat_lng"] to active_path["threat_lng"].
        set scan["threat_height"] to active_path["threat_height"].
        set scan["central_approach_clear"] to active_path["approach"]:haskey("start") and
            not active_path["approach_blocked"].
        set scan["glideslope_scanned"] to active_path["approach"]:haskey("start").
        set scan["glideslope_clearance"] to active_path["glideslope_clearance"].
        set scan["glideslope_distance"] to active_path["glideslope_distance"].
        set scan["glideslope_threat_lat"] to active_path["glideslope_threat_lat"].
        set scan["glideslope_threat_lng"] to active_path["glideslope_threat_lng"].
        set scan["glideslope_threat_height"] to active_path["glideslope_threat_height"].
        set scan["range"] to active_path["range"].
        set scan["escape"] to active_path["escape"].
        set scan["escape_floor"] to active_path["escape_floor"].
        set scan["recovery_margin"] to -999999.
        set scan["safe_delay"] to -1.
        set scan["near_delay"] to -1.
        set scan["recovery_conflict_time"] to active_path["recovery_conflict_time"].
        set scan["recovery_threat_lat"] to active_path["recovery_threat_lat"].
        set scan["recovery_threat_lng"] to active_path["recovery_threat_lng"].
        set scan["recovery_threat_height"] to active_path["recovery_threat_height"].
        if active_path["escape"]["valid"] {
            set scan["recovery_margin"] to active_path["recovery_margins"][0].
            set scan["safe_delay"] to terrain_safe_delay(active_path["recovery_margins"],navigation_config["recovery_delays"]).
            set scan["near_delay"] to terrain_safe_delay(active_path["near_margins"],navigation_config["recovery_delays"]).
        }
        // A way around is needed only when pulling up alone is, or soon will be, too late.
        // Until then every scan refreshes the terrain ahead.
        if scan["safe_delay"] <= navigation_config["lateral_search_seconds"] {
            set scan["phase"] to "candidate".
            // Recheck the selected side between central scans rather than
            // allowing a good escape to age while searching other headings.
            if scan["escape_valid"] {
                local option_index is 1.
                until option_index >= navigation_config["escape_offsets"]:length {
                    if navigation_config["escape_offsets"][option_index] = scan["escape_offset"] {
                        set scan["candidate_index"] to option_index.
                    }
                    set option_index to option_index+1.
                }
            }
        }
    } else {
        if scan["active_offset"] = scan["escape_offset"] and active_path["recovery_margins"][0] < 0 {
            set scan["escape_valid"] to false.
        }
        local old_fresh is scan["escape_valid"] and scan_ut-scan["completed_ut"] <= navigation_config["maximum_age"] and
            abs(terrain_heading_delta(scan["snapshot_course"],scan["escape_snapshot_course"])) <= 5.
        local candidate_cost is abs(scan["active_offset"]).
        if abs(scan["active_offset"]-scan["escape_offset"]) < 1 { set candidate_cost to candidate_cost-3. }
        if active_path["recovery_margins"][0] >= 0 and
           (not old_fresh or candidate_cost < abs(scan["escape_offset"])) {
            set scan["escape_valid"] to true.
            set scan["escape_course"] to scan["snapshot_course"]+scan["active_offset"].
            set scan["escape_offset"] to scan["active_offset"].
            set scan["escape_margin"] to active_path["recovery_margins"][0].
            set scan["escape_snapshot_course"] to scan["snapshot_course"].
            set scan["completed_ut"] to scan["started_ut"].
        }
        set scan["phase"] to "central".
        set scan["candidate_index"] to scan["candidate_index"]+1.
        if scan["candidate_index"] >= navigation_config["escape_offsets"]:length {
            set scan["candidate_index"] to 1.
        }
    }
    set scan["next_start"] to scan_ut+navigation_config["scan_pause"].
    set scan["paths"] to list().
}
