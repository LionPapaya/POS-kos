RUNONCEPATH("0:/Libraries/lib_body_env.ks").
// Launch from another body whose air feeds the RAPIERs (Laythe). The Launch program and its
// phases stay the same; this file gives it the heights, the rotation speed and the piece of
// ground it takes off from. On Kerbin nothing here changes a number.

global ascent_body_failures is lex("seen","","past_stop",false).

// Air density against Kerbin's at sea level. Pressure alone is wrong in cold air.
function ascent_body_density_ratio {
    parameter height.
    if body_is_kerbin() { return 1. }
    local temperature is ship:body:atm:altitudetemperature(height).
    if temperature <= 0 { set temperature to 288. }
    return max(0.01,ship:body:atm:altitudepressure(height)*288/temperature).
}

// Speed at which the wings carry the same share of the weight as at the Kerbin rotation speed.
function ascent_body_rotate_speed {
    parameter home_speed, craft_mass, reference_mass, gravity, density_ratio.
    return max(0.85*home_speed,min(1.5*home_speed,
        home_speed*sqrt(craft_mass/reference_mass*gravity/9.81/max(0.01,density_ratio)))).
}

// Heights move to where the air pressure is the same; heights above the engines' air scale
// with the top of the atmosphere.
function ascent_body_config {
    parameter home_config.
    local result is home_config:copy.
    if body_is_kerbin() or not body_has_atmosphere() { return result. }
    local top is ship:body:atm:height.
    for key in list("climb_altitude","nerv_activation_altitude","closed_cycle_min_altitude") {
        set result[key] to body_pressure_altitude(home_config[key]).
    }
    for key in list("closed_cycle_max_altitude","rapier_cutoff_apoapsis","space_altitude","display_altitude") {
        set result[key] to home_config[key]*top/home_config["space_altitude"].
    }
    return result.
}

// Set AVES for the body the craft stands on. The home values are kept, so a later launch
// from Kerbin in the same session gets them back.
function ascent_body_apply {
    if not AVES:haskey("AscentHome") {
        AVES:add("AscentHome",AVES["Ascent"]).
        AVES:add("RotateHome",AVES["Speed"]["Rotate"]).
    }
    set AVES["Ascent"] to ascent_body_config(AVES["AscentHome"]).
    set AVES["Speed"]["Rotate"] to AVES["RotateHome"].
    if body_is_kerbin() { return. }
    local density_ratio is ascent_body_density_ratio(ship:altitude).
    set ascent_body_failures["seen"] to "".
    set ascent_body_failures["past_stop"] to false.
    set AVES["Speed"]["Rotate"] to round(ascent_body_rotate_speed(AVES["RotateHome"],ship:mass,
        AVES["Takeoff"]["reference_mass_t"],body_local_gravity(ship:altitude),density_ratio),1).
}

function ascent_body_log {
    if body_is_kerbin() { return. }
    flight_log_event("ascent_body","body="+ship:body:name+"|density_ratio="+round(ascent_body_density_ratio(ship:altitude),3)+"|mass="+round(ship:mass,2)+
        "|rotate_mps="+AVES["Speed"]["Rotate"]+"|climb_altitude="+round(AVES["Ascent"]["climb_altitude"])+
        "|closed_cycle_altitude="+round(AVES["Ascent"]["closed_cycle_min_altitude"])+
        "|rapier_cutoff_apoapsis="+round(AVES["Ascent"]["rapier_cutoff_apoapsis"])+
        "|space_altitude="+round(AVES["Ascent"]["space_altitude"])).
}

// Height above the take-off point. Open ground may rise under the wheels, so there it is the
// height above the ground below.
function ascent_height_gained {
    parameter field_altitude.
    if body_is_kerbin() { return ship:altitude-field_altitude. }
    return alt:radar.
}

// Length of usable ground from a list of heights SPACING metres apart: up to the first water,
// ditch or step, or a grade a loaded craft should not roll over.
function ascent_ground_length {
    parameter heights, spacing, has_ocean, ground_config.
    local i is 1.
    until i >= heights:length {
        if has_ocean and heights[i] < ground_config["minimum_height_m"] { break. }
        if abs(heights[i]-heights[i-1])/spacing > ground_config["maximum_grade"] { break. }
        if i > 1 and abs(heights[i]-2*heights[i-1]+heights[i-2]) > ground_config["maximum_step_m"] { break. }
        set i to i+1.
    }
    return (i-1)*spacing.
}

// The ground ahead of the nose, in the form find_active_runway() returns.
function ascent_ground_runway {
    local ground_config is AVES["Takeoff"]["Ground"].
    local course is compass_for().
    local here is ship:geoposition.
    local heights is list(here:terrainheight).
    local spacing is ground_config["spacing_m"].
    from { local i is 1. } until i > ground_config["length_m"]/spacing step { set i to i+1. } do {
        heights:add(get_geoposition_along_heading(here,course,i*spacing):terrainheight).
    }
    local usable is ascent_ground_length(heights,spacing,ship:body:hasocean,ground_config).
    flight_log_event("ascent_ground","course="+round(course,1)+"|length_m="+usable+"|height_m="+round(here:terrainheight,1)+
        "|end_height_m="+round(heights[round(usable/spacing)],1)).
    return lex("heading",course,"start",here,"end",get_geoposition_along_heading(here,course,max(spacing,usable)),
        "altitude",max(0,here:terrainheight),"location","Ground","runway_num",round(course/10):tostring,"distance_m",0,"length_m",usable).
}

// The Kerbin take-off estimate with this body's air and gravity. An extrapolation: it only
// decides whether the ground ahead is clearly too short.
function ascent_ground_estimate {
    parameter ground.
    local density_ratio is ascent_body_density_ratio(ship:altitude).
    local estimate is takeoff_performance(ship:mass,ground["length_m"],AVES["Speed"]["Rotate"],AVES["Ascent"]["rotate_pitch"],
        density_ratio*9.81/body_local_gravity(ship:altitude),min(1,density_ratio),ground["location"],ground["runway_num"]).
    for key in list("along_track_m","cross_track_m","facing_error_deg") { set estimate[key] to 0. }
    set estimate["runway_key"] to "Ground".
    set estimate["remaining_runway_m"] to ground["length_m"].
    set estimate["field_altitude_m"] to ship:altitude.
    set estimate["mass_t"] to ship:mass.
    set estimate["nominal_propulsion_assumed"] to true.
    set estimate["geometry_valid"] to true.
    set estimate["model_valid"] to false.
    set estimate["sufficient"] to false.
    return estimate.
}

// Away from Kerbin there is no other runway to go to. Below the height where the NERVs are lit
// the healthy engines keep flying the normal climb; above it the insertion is managed.
function ascent_body_abort_mode {
    parameter phase, past_stop is false.
    if phase = "launch" {
        if past_stop { return "". }
        return "runway_abort".
    }
    if phase = "rotate" or phase = "ascent_alignment" or phase = "speed_build" or phase = "high_altitude_climb" { return "". }
    return "ato".
}
