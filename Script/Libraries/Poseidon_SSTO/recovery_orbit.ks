// Recovery-orbit mathematics and reused orbit/return services.
// The prediction functions below have no controls, logger, or vessel reads.
function recovery_orbit_config {
    local cfg is lex("target_ap",100000,"safe_clearance",10000,"reserve_fraction",0.1,
        "timeout",480,"progress_seconds",30,"minimum_gain",100,
        "assist_min_acceleration",0.5,"alignment",5,"pitch_rate",3,"pullup_aoa",15,"minimum_acceleration",0.2,
        "loss_allowance",200,"prediction_tick",2,"prediction_steps",240,
        "single_rapier_ato",false,"minimum_escape_height",35000,
        "minimum_escape_horizontal_speed",1600,"deorbit_pe",35000,
        "insert_complete_dv",2,"insert_complete_clearance",5000,
        "return_timeout",900,"return_coast_margin",120,"return_lost_seconds",60,"return_alignment",5,"minimum_return_clearance",1000,
        "edr_minimum_runway_m",2000,"edr_reach_ratio",3,"edr_min_reach_fraction",0.35,"edr_reach_margin",0.85,
        "edr_crossrange_fraction",0.3,"edr_ideal_fraction",0.55).
    if body_is_kerbin() { return cfg. }
    // The same margins above another atmosphere, and the same share of the orbital speed.
    local scale is ship:body:atm:height/70000.
    set cfg["target_ap"] to ship:body:atm:height+30000.
    set cfg["minimum_escape_height"] to cfg["minimum_escape_height"]*scale.
    set cfg["deorbit_pe"] to cfg["deorbit_pe"]*scale.
    set cfg["minimum_escape_horizontal_speed"] to cfg["minimum_escape_horizontal_speed"]*
        sqrt(ship:body:mu/(ship:body:radius+ship:body:atm:height))/2296.
    return cfg.
}

// Rails warp rate for the coast to an insertion burn. Pure arithmetic.
// time_to_burn is the game time left until burn start; the rate keeps at least
// 4 s of that time per rate step so the warp ends well before the burn and
// the vessel has time to re-align (rails warp does not hold attitude). Below 90 s there is no warp.
function recovery_coast_warp_rate {
    parameter time_to_burn.
    if time_to_burn < 90 { return 1. }
    local rate is 1.
    for candidate in list(5,10,50,100,1000,10000) {
        if candidate*4 <= time_to_burn-60 { set rate to candidate. }
    }
    return rate.
}

function recovery_apsides {
    parameter body_mu, radial_distance, radial_speed, tangent_speed.
    local specific_energy is (radial_speed^2+tangent_speed^2)/2-body_mu/radial_distance.
    local angular_momentum is radial_distance*tangent_speed.
    local eccentricity_squared is max(0,1+2*specific_energy*angular_momentum^2/body_mu^2).
    local orbit_eccentricity is sqrt(eccentricity_squared).
    local parameter_m is angular_momentum^2/body_mu.
    local peri_radius is parameter_m/(1+orbit_eccentricity).
    local apo_radius is 1e12.
    if specific_energy < 0 { set apo_radius to parameter_m/max(0.000001,1-orbit_eccentricity). }
    return lex("pe_radius",peri_radius,"ap_radius",apo_radius,"bound",specific_energy < 0,
        "eccentricity",orbit_eccentricity).
}

// Finite burn admission includes raise, coast and periapsis raise. This is a
// conservative two-dimensional approximation, not a FAR authority certificate.
// Current-pressure thrust and a supplied atmospheric drag bound are used;
// callers separately enforce attitude/terrain protection in actual flight.
function recovery_escape_prediction {
    parameter body_mu, body_radius, atmosphere_top, initial_height, initial_radial,
        initial_tangent, initial_mass, force_kn, flow_tps, fuel_seconds, pitch_deg,
        drag_mps2, cfg.
    local radius_now is body_radius+initial_height.
    local radial_now is initial_radial.
    local tangent_now is initial_tangent.
    local mass_now is initial_mass.
    local elapsed is 0.
    local powered_seconds is 0.
    local safe_radius is body_radius+atmosphere_top+cfg["safe_clearance"].
    local goal_radius is body_radius+max(cfg["target_ap"],atmosphere_top+cfg["safe_clearance"]+10000).
    local phase_now is "raise".
    local result is recovery_apsides(body_mu,radius_now,radial_now,tangent_now).
    local tick_seconds is cfg["prediction_tick"].
    local step_count is 0.
    until step_count >= cfg["prediction_steps"] {
        if result["bound"] and result["pe_radius"] >= safe_radius {
            return lex("possible",true,"burn_seconds",powered_seconds,"elapsed",elapsed,
                "predicted_ap",result["ap_radius"]-body_radius,
                "predicted_pe",result["pe_radius"]-body_radius,"pitch",pitch_deg,"reason","finite_burn_pass").
        }
        if radius_now < body_radius+cfg["minimum_return_clearance"] or not result["bound"] {
            return lex("possible",false,"reason","terrain_or_escape","pitch",pitch_deg).
        }
        if result["ap_radius"] >= goal_radius { set phase_now to "insert". }
        local thrust_pitch is pitch_deg.
        local powered is true.
        if phase_now = "insert" {
            set thrust_pitch to 0.
            local insertion_speed is sqrt(max(0,body_mu*(2/radius_now-2/(radius_now+safe_radius)))).
            local insertion_seconds is max(0,insertion_speed-tangent_now)/max(0.01,force_kn/mass_now).
            local apex_seconds is max(0,radial_now/max(0.1,body_mu/radius_now^2-tangent_now^2/radius_now)).
            if radius_now < safe_radius or (radial_now > 0 and apex_seconds > insertion_seconds/2+15) {
                set powered to false.
            }
        } else if radius_now < body_radius+atmosphere_top {
            local path_pitch is arcsin(max(-1,min(1,radial_now/max(1,sqrt(radial_now^2+tangent_now^2))))).
            set thrust_pitch to min(thrust_pitch,path_pitch+cfg["pullup_aoa"]).
        }
        local thrust_acceleration is 0.
        if powered {
            if powered_seconds+tick_seconds > fuel_seconds or mass_now-flow_tps*tick_seconds <= initial_mass*0.1 {
                return lex("possible",false,"reason","finite_burn_fuel","pitch",pitch_deg).
            }
            set thrust_acceleration to force_kn/mass_now.
            set powered_seconds to powered_seconds+tick_seconds.
            set mass_now to mass_now-flow_tps*tick_seconds.
        }
        local speed_now is max(1,sqrt(radial_now^2+tangent_now^2)).
        local drag_now is 0.
        if radius_now < body_radius+atmosphere_top { set drag_now to max(0,drag_mps2). }
        local radial_acceleration is tangent_now^2/radius_now-body_mu/radius_now^2+
            thrust_acceleration*sin(thrust_pitch)-drag_now*radial_now/speed_now.
        local tangent_acceleration is thrust_acceleration*cos(thrust_pitch)-
            radial_now*tangent_now/radius_now-drag_now*tangent_now/speed_now.
        set radius_now to radius_now+radial_now*tick_seconds+0.5*radial_acceleration*tick_seconds^2.
        set radial_now to radial_now+radial_acceleration*tick_seconds.
        set tangent_now to max(0,tangent_now+tangent_acceleration*tick_seconds).
        set elapsed to elapsed+tick_seconds.
        set result to recovery_apsides(body_mu,radius_now,radial_now,tangent_now).
        set step_count to step_count+1.
    }
    return lex("possible",false,"reason","finite_burn_time","pitch",pitch_deg,
        "predicted_ap",result["ap_radius"]-body_radius,"predicted_pe",result["pe_radius"]-body_radius).
}

function recovery_return_burn {
    parameter body_mu, body_radius, height_m, tangent_mps, target_pe_m,
        acceleration_mps2, available_dv.
    local radius_now is body_radius+height_m.
    local pe_radius is body_radius+target_pe_m.
    local return_speed is sqrt(max(0,body_mu*(2/radius_now-2/(radius_now+pe_radius)))).
    local delta_speed is max(0,tangent_mps-return_speed).
    local duration is delta_speed/max(0.001,acceleration_mps2).
    return lex("dv",delta_speed,"burn_seconds",duration,
        "possible",acceleration_mps2 > 0.01 and available_dv >= delta_speed+20).
}

// Coast the proposed post-burn state to a descending atmospheric crossing.
// Earth/Kerbin rotation is removed from the integrated angular travel.
function recovery_return_prediction {
    parameter body_mu, body_radius, atmosphere_top, initial_height, initial_radial,
        initial_tangent, rotation_rps, maximum_seconds.
    local radius_now is body_radius+initial_height.
    local radial_now is initial_radial.
    local tangent_now is initial_tangent.
    local angle_travel is 0.
    local elapsed is 0.
    local tick_seconds is 2.
    until elapsed >= maximum_seconds {
        if radius_now <= body_radius+atmosphere_top and radial_now < 0 {
            local speed_now is sqrt(radial_now^2+tangent_now^2).
            local entry_slope is arcsin(radial_now/max(1,speed_now)).
            return lex("possible",entry_slope >= -15 and speed_now < 3000,
                "seconds",elapsed,"downrange",angle_travel*body_radius,
                "entry_speed",speed_now,"entry_slope",entry_slope).
        }
        local radial_acceleration is tangent_now^2/radius_now-body_mu/radius_now^2.
        set angle_travel to angle_travel+(tangent_now/radius_now-rotation_rps)*tick_seconds.
        set radius_now to radius_now+radial_now*tick_seconds+0.5*radial_acceleration*tick_seconds^2.
        set tangent_now to max(0,tangent_now-radial_now*tangent_now/radius_now*tick_seconds).
        set radial_now to radial_now+radial_acceleration*tick_seconds.
        set elapsed to elapsed+tick_seconds.
    }
    return lex("possible",false,"reason","return_crossing_timeout").
}

// A normal insertion that runs short of its target periapsis is still a stable
// orbit. Only an orbit that would enter the atmosphere is worth abandoning.
function recovery_nominal_orbit_stable {
    parameter state.
    return state:haskey("nominal_insertion") and state["nominal_insertion"] and
        ship:orbit:eccentricity < 1 and ship:periapsis >= ship:body:atm:height+5000.
}

function recovery_accept_stable_orbit {
    parameter state, reason.
    flight_log_event("ascent_orbit_accepted_short","reason="+reason+"|apoapsis="+round(ship:apoapsis)+
        "|periapsis="+round(ship:periapsis)).
    recovery_phase(state,"orbital_hold").
    recovery_finish(state,"ato_orbit_complete",true,false).
}

// Reused orbit rejection policy and bounded return-target selection.
function recovery_ato_reject {
    parameter state, reason.
    set state["orbit_abandoned"] to true.
    set state["suppress_orbit"] to true.
    flight_log_event("recovery_orbit_rejected","reason="+reason+"|phase="+state["phase"]).
    local layout is recovery_rapier_layout().
    if state["nominal_cutoff"] or ship:periapsis >= ship:body:atm:height {
        recovery_transition(state,"edr",reason).
    } else if layout["healthy"] > 0 {
        recovery_transition(state,"aed",reason).
    } else {
        recovery_transition(state,"contingency_abort",reason).
    }
}

// Glide reach of the entry vehicle from the atmosphere interface. Energy height
// (potential plus kinetic) times an effective hypersonic lift-to-drag ratio gives the
// farthest runway; banking to the steepest profile gives the nearest. A runway behind
// the entry point, far off the track or on a short strip is not an option, however
// close it is: flight F1 chose a 1.5 km island strip 840 km away from a 580 km envelope.
function recovery_edr_reach {
    parameter entry_speed_mps, cfg.
    local energy_height is ship:body:atm:height+entry_speed_mps^2/(2*constant:g0).
    local max_reach is energy_height*cfg["edr_reach_ratio"].
    return lex("energy_height",energy_height,"max_m",max_reach,"min_m",max_reach*cfg["edr_min_reach_fraction"]).
}

// Score one runway against the reach window. Pure function: no vessel reads.
// along/cross are metres ahead of and beside the entry track.
function recovery_edr_candidate_score {
    parameter along_m, cross_m, length_m, reach, cfg.
    local penalty_m is 0.
    local eligible is true.
    if length_m < cfg["edr_minimum_runway_m"] { set eligible to false. set penalty_m to penalty_m+1e6. }
    if along_m > reach["max_m"]*cfg["edr_reach_margin"] {
        set eligible to false. set penalty_m to penalty_m+(along_m-reach["max_m"]*cfg["edr_reach_margin"])+1e5.
    }
    if along_m < reach["min_m"] {
        set eligible to false. set penalty_m to penalty_m+(reach["min_m"]-along_m)+1e5.
    }
    if abs(cross_m) > max(20000,max(0,along_m)*cfg["edr_crossrange_fraction"]) {
        set eligible to false. set penalty_m to penalty_m+abs(cross_m)+1e5.
    }
    // Prefer the middle of the window: margin for error on both sides.
    local ideal_m is reach["max_m"]*cfg["edr_ideal_fraction"].
    local score is abs(along_m-ideal_m)+2*abs(cross_m)+penalty_m.
    return lex("eligible",eligible,"score",score,"penalty_m",penalty_m).
}

function recovery_edr_select_target {
    parameter footprint, cfg, entry_speed_mps is -1, entry_heading is -1, strict is true.
    local selected is lex("selected",false,"score",1e12).
    local candidate_rows is list().
    local search_complete is true.
    local search_started is time:seconds.
    if entry_speed_mps < 0 { set entry_speed_mps to ship:velocity:surface:mag. }
    if entry_heading < 0 { set entry_heading to compass_for_prograde(). }
    local reach is recovery_edr_reach(entry_speed_mps,cfg).
    local fallback is lex("selected",false,"score",1e12).
    for runway_key in location_constants["kerbin"]:keys {
        if runway_key:endswith("_start") and runway_key:contains("_runway_") {
            local parts is runway_key:split("_runway_").
            local site_name is parts[0].
            local runway_num is parts[1]:split("_")[0].
            local finish_key is site_name+"_runway_"+runway_num+"_end".
            if location_constants["kerbin"]:haskey(finish_key) and KerbinRunwayalt:haskey(site_name+"_runway") {
                local start_site is location_constants["kerbin"][runway_key].
                local finish_site is location_constants["kerbin"][finish_key].
                local range_m is calcdistance_m(footprint,start_site).
                local length_m is calcdistance_m(start_site,finish_site).
                local bearing_error is normalized_heading_error(heading_between(footprint,start_site),entry_heading).
                local along_m is range_m*cos(bearing_error).
                local cross_m is range_m*sin(bearing_error).
                local assessment is recovery_edr_candidate_score(along_m,cross_m,length_m,reach,cfg).
                candidate_rows:add(lex("location",site_name,"runway_num",runway_num,
                    "distance_m",range_m,"score",assessment["score"],"eligible",assessment["eligible"],
                    "heading_error",bearing_error,"penalty_m",assessment["penalty_m"],"length_m",length_m)).
                local row is lex("selected",true,"location",site_name,"runway_num",runway_num,
                    "start",start_site,"end",finish_site,"heading",heading_between(start_site,finish_site),
                    "altitude",KerbinRunwayalt[site_name+"_runway"],"score",assessment["score"],"distance_m",range_m,
                    "along_m",along_m,"cross_m",cross_m,"length_m",length_m,"reach_max_m",reach["max_m"]).
                if assessment["eligible"] and assessment["score"] < selected["score"] { set selected to row. }
                // A runway of usable length that is merely off-window is kept as a
                // best-effort fallback for the caller that cannot hold or ditch.
                if length_m >= cfg["edr_minimum_runway_m"] and assessment["score"] < fallback["score"] { set fallback to row. }
            }
        }
        dap:update().
        wait 0.
        if time:seconds-search_started > 3 { set search_complete to false. break. }
    }
    local rule is "reach_window".
    if not selected["selected"] and not strict and fallback["selected"] {
        set selected to fallback.
        set rule to "reach_window_best_effort".
    }
    set selected["candidates"] to candidate_rows.
    set selected["assessment_ut"] to search_started.
    set selected["search_complete"] to search_complete.
    set selected["selection_rule"] to rule.
    set selected["reach"] to reach.
    if defined POS_LOG_LEVEL { flight_log_runway_candidates(selected,"edr"). }
    return selected.
}
