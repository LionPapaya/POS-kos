// Pure, body-agnostic mathematics for the live vacuum ascent executive.
// Keep this file free of vessel reads, GUI calls, and flight logging so its
// functions execute unchanged in the offline kOS runtime tests.

function vacuum_ascent_clamp {
    parameter unclamped_value, minimum_value, maximum_value.
    return max(minimum_value,min(unclamped_value,maximum_value)).
}

// Numeric compatibility wrapper over the shared navigation guidance.
function vacuum_ascent_launch_heading {
    parameter requested_inclination, launch_site_latitude, northbound is true.
    return ascent_inclination_guidance(requested_inclination,launch_site_latitude,northbound)["heading"].
}

// Blend from a protected climb to the horizontal acceleration pitch.  A low
// vertical-speed measurement always wins over the nominal pitch schedule.
function vacuum_ascent_pitch_target {
    parameter surface_clearance, climb_vertical_speed, climb_horizontal_speed, predicted_apoapsis, desired_apoapsis, ascent_config.
    if surface_clearance < ascent_config["pitch_start_clearance"] { return 90. }
    local speed_progress is vacuum_ascent_clamp(climb_horizontal_speed/max(1,ascent_config["prograde_blend_speed"]),0,1).
    local apoapsis_progress is vacuum_ascent_clamp(predicted_apoapsis/max(1,desired_apoapsis),0,1).
    // Either enough orbital-speed build or a near-target apoapsis justifies
    // the shallow end of the schedule.  Do not cap either contribution below
    // one: that would strand the vehicle at a needlessly steep pitch.
    local progress is max(speed_progress,apoapsis_progress).
    local commanded_pitch is ascent_config["initial_pitch"]-(ascent_config["initial_pitch"]-ascent_config["terminal_pitch"])*progress.
    if climb_vertical_speed < ascent_config["minimum_vertical_speed"] {
        set commanded_pitch to max(commanded_pitch,ascent_config["vertical_recovery_pitch"]).
    }
    return vacuum_ascent_clamp(commanded_pitch,ascent_config["terminal_pitch"],90).
}

// A landed craft need only be nose-up enough for the brief RAPIER kick to
// unload its tail/rear wheel. Vertical alignment is still commanded after
// this gate, but it is not required before liftoff.
function vacuum_ascent_liftoff_pitch_ready {
    parameter measured_nose_up_pitch, required_liftoff_pitch.
    return measured_nose_up_pitch >= max(0,required_liftoff_pitch).
}

function vacuum_ascent_circular_speed {
    parameter orbit_radius, body_gravitational_parameter.
    if orbit_radius <= 0 or body_gravitational_parameter <= 0 { return 0. }
    return sqrt(body_gravitational_parameter/orbit_radius).
}

// Metres of periapsis moved by 1 m/s of prograde burn at the apoapsis of a
// near-circular orbit: about 4r/v. Roughly 1.5 km on the Mun, 2 km on Minmus.
function vacuum_ascent_periapsis_per_dv {
    parameter orbit_radius, body_gravitational_parameter.
    local circular is vacuum_ascent_circular_speed(orbit_radius,body_gravitational_parameter).
    if circular <= 0 { return 0. }
    return 4*orbit_radius/circular.
}

// Remaining node delta-v at which the circularization may stop: what is left
// moves the periapsis by at most half of the orbit tolerance.
function vacuum_ascent_node_completion_dv {
    parameter orbit_radius, body_gravitational_parameter, orbit_tolerance, largest_dv.
    local sensitivity is vacuum_ascent_periapsis_per_dv(orbit_radius,body_gravitational_parameter).
    if sensitivity <= 0 { return largest_dv. }
    return max(0.02,min(largest_dv,orbit_tolerance/(2*sensitivity))).
}

// Thin atmosphere: keep the commanded pitch within maximum_aoa of the surface
// flight-path pitch once the craft is moving, so drag and aerodynamic moments
// stay small. Below aoa_limit_airspeed the flight path is not meaningful.
function vacuum_ascent_atmosphere_pitch {
    parameter scheduled_pitch, flight_path_pitch, air_speed_mps, inside_atmosphere, thin_config.
    if not inside_atmosphere or air_speed_mps < thin_config["aoa_limit_airspeed"] { return scheduled_pitch. }
    return vacuum_ascent_clamp(scheduled_pitch,flight_path_pitch-thin_config["maximum_aoa"],flight_path_pitch+thin_config["maximum_aoa"]).
}

// Closed-cycle RAPIERs stay on after liftoff until one release condition.
// Returns "" while they should keep burning.
function vacuum_ascent_rapier_release_reason {
    parameter oxidizer_units, nerv_twr, predicted_apoapsis, desired_apoapsis, thin_config.
    if oxidizer_units < thin_config["rapier_release_oxidizer"] { return "oxidizer_exhausted". }
    if predicted_apoapsis >= desired_apoapsis { return "apoapsis_reached". }
    if nerv_twr >= thin_config["rapier_release_nerv_twr"] { return "nerv_twr_sufficient". }
    return "".
}

// Insertion around the apoapsis: burn time to reach circular speed there.
function vacuum_ascent_insertion_burn_time {
    parameter apoapsis_radius, semimajor_axis, body_gravitational_parameter, thrust_kn, vessel_mass_t.
    if apoapsis_radius <= 0 or semimajor_axis <= 0 or thrust_kn <= 0 or vessel_mass_t <= 0 { return 0. }
    local speed_at_apoapsis is sqrt(max(0,body_gravitational_parameter*(2/apoapsis_radius-1/semimajor_axis))).
    local needed is max(0,vacuum_ascent_circular_speed(apoapsis_radius,body_gravitational_parameter)-speed_at_apoapsis).
    return needed*vessel_mass_t/thrust_kn.
}

// Pitch above the horizon during the insertion burn. Hold the altitude near
// the target: the pitch that cancels gravity less centrifugal relief, plus a
// vertical-speed correction. Horizontal speed then builds until the periapsis
// rises, and the apoapsis cannot run away even after the apoapsis has passed.
function vacuum_ascent_insertion_pitch {
    parameter current_altitude, desired_altitude, vertical_speed, net_down_accel, thrust_accel, thin_config.
    local hold_pitch is 90.
    if thrust_accel > 0 { set hold_pitch to arcsin(vacuum_ascent_clamp(net_down_accel/thrust_accel,-1,1)). }
    local vertical_speed_goal is vacuum_ascent_clamp((desired_altitude-current_altitude)/thin_config["insertion_vs_time"],
        -thin_config["insertion_max_vs"],thin_config["insertion_max_vs"]).
    return vacuum_ascent_clamp(hold_pitch+thin_config["insertion_vs_gain"]*(vertical_speed_goal-vertical_speed),
        thin_config["insertion_min_pitch"],thin_config["insertion_max_pitch"]).
}
