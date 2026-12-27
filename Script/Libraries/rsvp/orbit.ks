@lazyglobal off.

parameter export.
export("transfer_deltav", transfer_deltav@).
export("orbital_state_vectors", orbital_state_vectors@).
export("ejection_burn", ejection_burn@).
export("propagate", propagate@).
export("default_periapsis", default_periapsis@).
export("circular_insertion_deltav", orbit_insertion_deltav@:bind(true)).
export("elliptical_insertion_deltav", orbit_insertion_deltav@:bind(false)).
export("none_insertion_deltav", none_insertion_deltav@).
export("minimum_escape_velocity", minimum_escape_velocity@).
export("ideal_hohmann_transfer_period", ideal_hohmann_transfer_period@).
export("synodic_period", synodic_period@).
export("time_at_periapsis", time_at_periapsis@).
export("time_at_soi_edge", time_at_soi_edge@).
export("duration_from_soi_edge", duration_from_soi_edge@).
export("offset_from_soi_edge", offset_from_soi_edge@).

// Calculates the delta-v needed to transfer between origin and destination
// planets at the specified times.
//
// Simplifying assumption:
// * The distance to the SOI edge from the center of the planet is small enough
//   (relative to the interplanetary transfer distance) that we can assume the
//   position at SOI edge is a close enough approximation to the position
//   supplied to the Lambert solver.
//
// Parameters:
// origin [Body] Departure planet that vessel will leave from.
// destination [Body] Destination planet that vessel will arrive at.
// direction [Vector or Boolean] Which way to fly, see "lambert"
// departure [Scalar] Departure time in seconds from epoch
// arrival [Scalar] Arrival time in seconds from epoch
local function transfer_deltav {
    parameter origin, destination, direction, departure_time, arrival_time, parent is origin:body, offset is v(0, 0, 0).

    local time_of_flight is arrival_time - departure_time.
    local osv1 is orbital_state_vectors(origin, departure_time, parent).
    local osv2 is orbital_state_vectors(destination, arrival_time, parent).

    local r1 is osv1:position.
    local r2 is osv2:position + offset.
    local mu is parent:mu.

    // Now that we know the positions of the planets at our departure and
    // arrival time, solve Lambert's problem to determine the velocity of the
    // transfer orbit that links the planets at both positions.
    local solution is rsvp:lambert(r1, r2, time_of_flight, mu, direction).
    local dv1 is solution:v1 - osv1:velocity.
    local dv2 is osv2:velocity - solution:v2.

    return lex("dv1", dv1, "dv2", dv2, "osv1", osv1).
}

// Returns the cartesian orbital state vectors of position and velocity
// at any specified time in the present, past or future.
local function orbital_state_vectors {
    parameter orbitable, epoch_time, parent is orbitable:body.

    // To determine the position of a planet at a specific time "t" relative to
    // its parent body using the "positionat" function, you must subtract the
    // *current* position of the parent body, not the position of the parent
    // body at time "t" as might be expected.
    local position is positionat(orbitable, epoch_time) - parent:position.
    // "velocityat" already returns orbital velocity relative to the parent
    // body, so no further adjustment is needed.
    local craft_velocity is velocityat(orbitable, epoch_time):orbit.

    return lex("position", position, "velocity", craft_velocity).
}

// Find the cheapest place on the ship's present orbit for the burn that leaves
// the origin's SOI with the velocity "departure_velocity".
//
// Every point of the orbit allows such a burn. The best one trades three things
// against each other: burning along the present velocity, burning where the ship
// is fast (periapsis), and doing the plane change that an inclined orbit needs.
// The whole orbit is sampled, as an eccentric or inclined orbit has more than
// one local minimum. Samples are evenly spaced in eccentric anomaly, otherwise
// an eccentric orbit would have almost none near its periapsis.
//
// Parameters:
// origin [Body] Body that the ship orbits
// center_time [Scalar] Burn at the pass nearest to this time
// earliest_time [Scalar] Never burn before this time
// departure_velocity [Vector] Velocity at the SOI edge, relative to the body
// samples [Scalar] Points to try before the refinement
// precision [Scalar] Degrees of eccentric anomaly to refine to
// anomaly [Scalar] Where to start
// width [Scalar] Degrees between the samples
//
// Returns the "time", "cost" and "deltav" of the burn, and its "anomaly".
local function ejection_burn {
    parameter origin, center_time, earliest_time, departure_velocity, samples is 16, precision is 0.1, anomaly is 0, width is 360 / samples.

    local ship_orbit is ship:orbit.
    local period is ship_orbit:period.
    local e is ship_orbit:eccentricity.
    local degree_time is period / 360.
    local time_offset is time_at_periapsis(ship_orbit) - center_time.
    local e_degrees is e * constant:radtodeg.
    local floor_radius is lowest_radius(origin).
    local escape is ejection_state(origin, departure_velocity, ship_orbit:semimajoraxis, choose 0.01 if precision < 1 else 0.3).

    // Burn time at an eccentric anomaly, on the pass nearest to "center_time".
    function burn_time {
        parameter place.

        local offset is time_offset + degree_time * (place - e_degrees * sin(place)).
        set offset to offset - period * round(offset / period).
        if center_time + offset < earliest_time {
            set offset to offset + period.
        }
        return center_time + offset.
    }

    local best is lex("time", 0, "cost", 1e9, "deltav", v(0, 0, 0), "anomaly", 0).

    function test_at {
        parameter place.

        local epoch_time is burn_time(place).
        local osv is orbital_state_vectors(ship, epoch_time, origin).
        local deltav is ejection_velocity(escape, osv, floor_radius) - osv:velocity.
        local cost is deltav:mag.
        if cost < best:cost {
            set best to lex("time", epoch_time, "cost", cost, "deltav", deltav, "anomaly", place).
        }
    }

    for i in range(0, samples) {
        test_at(anomaly + i * width).
    }

    // Close in on the minimum.
    until width < precision {
        set width to width / 2.
        local middle is best:anomaly.
        test_at(middle - width).
        test_at(middle + width).
    }

    return best.
}

// Lowest radius that an escape may dip to: clear of the air or the ground, but
// a ship that already flies lower than that knows what it is doing.
local function lowest_radius {
    parameter origin.

    return origin:radius + min(max(0, ship:periapsis - 1000), choose origin:atm:height if origin:atm:exists else 10000).
}

// Terms of the escape that do not depend on the place of the burn.
local function ejection_state {
    parameter origin, departure_velocity, radius_, tolerance.

    // How much a level burn turns the trajectory, see "ejection_velocity".
    local energy is departure_velocity:sqrmagnitude - 2 * origin:mu / origin:soiradius.
    local h is sqrt(energy * radius_ ^ 2 + 2 * origin:mu * radius_).
    local turn_factor is h / origin:mu.
    local level_speed is h / origin:soiradius.
    local up_speed is sqrt(max(0, departure_velocity:sqrmagnitude - level_speed ^ 2)).

    return lex(
        "tolerance", tolerance,
        "level_turn", arctan2(turn_factor * up_speed, turn_factor * level_speed - 1) + arctan2(level_speed, up_speed),
        "mu", origin:mu,
        "edge", origin:soiradius,
        "direction", departure_velocity:normalized,
        "edge_energy", departure_velocity:sqrmagnitude,
        // Speed squared - 2 * mu / radius is the same everywhere on the escape.
        // It can be negative: KSP cuts an orbit off at the SOI edge, so a ship
        // also gets away on an ellipse that reaches further than that.
        "energy", energy
    ).
}

// Velocity right after a burn at "osv" that leaves the SOI in the direction and
// with the speed of "escape".
//
// The energy gives the speed after the burn. The burn has to be in the plane of
// the ship's position and the exit direction, which leaves one unknown: how
// steeply to climb. Straight up does not turn the trajectory at all, a level
// burn turns it by 90 degrees and more. Find the climb angle that turns it by
// the right amount with the secant method.
local function ejection_velocity {
    parameter escape, osv, floor_radius.

    local mu is escape:mu.
    local edge is escape:edge.
    local r1 is osv:position:mag.
    local up_direction is osv:position * (1 / r1). // kOS rounds vector / number to seven digits
    local speed is sqrt(escape:energy + 2 * mu / r1).
    local wanted_turn is vang(up_direction, escape:direction).

    // Angle between the position at the burn and the velocity at the SOI edge:
    // the difference in true anomaly plus the angle to the vertical out there.
    local last_climb is 0.
    local last_error is escape:level_turn - wanted_turn.
    local climb is max(-60, last_error * 0.7).
    local h is 0.
    local count is 0.
    until count = 6 {
        set h to r1 * speed * cos(climb).
        local turn_factor is h / mu.
        local level_speed is h / edge.
        local up_speed is sqrt(max(0, escape:edge_energy - level_speed ^ 2)).
        local turn_error is arctan2(turn_factor * up_speed, turn_factor * level_speed - 1) - arctan2(turn_factor * speed * sin(climb), turn_factor * h / r1 - 1)
            + arctan2(level_speed, up_speed) - wanted_turn.
        if abs(turn_error) < escape:tolerance or turn_error = last_error {
            break.
        }
        local next is max(-89, min(89.9, climb - turn_error * (climb - last_climb) / (turn_error - last_error))).
        set last_climb to climb.
        set last_error to turn_error.
        set climb to next.
        set count to count + 1.
    }

    local result is speed * (sin(climb) * up_direction + cos(climb) * vxcl(up_direction, escape:direction):normalized).

    // A burn before the periapsis of the escape dips below the present orbit.
    // Make a trajectory that would touch the ground or the air unattractive.
    if climb < 0 and h ^ 2 / (mu * (1 + sqrt(max(0, 1 + escape:energy * (h / mu) ^ 2)))) < floor_radius {
        return result * 10.
    }

    return result.
}

// Follow an orbit for the given time, starting from a position and a velocity.
// Unlike "positionat" this ignores every encounter on the way. Solves Kepler's
// equation in universal variables, which covers ellipses and hyperbolas.
local function propagate {
    parameter start_position, start_velocity, mu, duration.

    local r0 is start_position:mag.
    local root is sqrt(mu).
    local sigma is vdot(start_position, start_velocity) / root.
    local alpha is 2 / r0 - start_velocity:sqrmagnitude / mu.
    local goal is root * duration.
    local x is goal * max(alpha, 0.1 / r0).
    if alpha < 0 {
        // Far out on a hyperbola
        local reach is sqrt(-1 / alpha).
        local growth is -2 * alpha * goal / (sigma + reach * (1 - alpha * r0)).
        if growth > 3 {
            set x to min(goal / r0, reach * ln(growth)).
        }
    }
    local C is 0.
    local S is 0.
    local count is 0.

    until count = 20 {
        // Stumpff functions
        local z is alpha * x ^ 2.
        if z > 1e-6 {
            local angle is sqrt(z).
            set C to (1 - cos(angle * constant:radtodeg)) / z.
            set S to (angle - sin(angle * constant:radtodeg)) / (z * angle).
        }
        else if z < -1e-6 {
            local angle is sqrt(-z).
            local growth is constant:e ^ angle.
            set C to (1 - (growth + 1 / growth) / 2) / z.
            set S to (angle - (growth - 1 / growth) / 2) / (z * angle).
        }
        else {
            set C to 1 / 2 - z / 24.
            set S to 1 / 6 - z / 120.
        }

        // Laguerre's method. Newton's gets lost on an escape-like ellipse that
        // starts at its periapsis.
        local inertia is 1 - alpha * r0.
        local distance is x * x * C + sigma * x * (1 - z * S) + r0 * (1 - z * C).
        local slope is sigma * (1 - z * C) + inertia * x * (1 - z * S).
        local error is sigma * x * x * C + inertia * x ^ 3 * S + r0 * x - goal.
        local step is -5 * error / (distance + sqrt(abs(16 * distance ^ 2 - 20 * error * slope))).
        set x to x + step.
        set count to count + 1.
        if abs(step) < 1e-12 * abs(x) {
            break.
        }
    }

    // The last step is tiny, so the values of C and S still hold.
    local x2 is x * x.
    local new_position is (1 - x2 * C / r0) * start_position + (duration - x2 * x * S / root) * start_velocity.
    local r1 is new_position:mag.
    local new_velocity is (root / (r1 * r0) * (alpha * x2 * x * S - x)) * start_position + (1 - x2 * C / r1) * start_velocity.

    return lex("position", new_position, "velocity", new_velocity).
}

// Sensible periapsis for a body when the pilot does not ask for one: clear of
// the air, or of the mountains and well inside of the SOI for an airless body.
local function default_periapsis {
    parameter destination.

    if destination:atm:exists {
        return 5000 * ceiling((destination:atm:height + max(10000, 0.15 * destination:atm:height)) / 5000).
    }

    return 1000 * round(min(max(30000, 0.1 * destination:radius), 0.3 * (destination:soiradius - destination:radius)) / 1000).
}

// Calculate the delta-v required to convert a hyperbolic intercept orbit
// into a circular or elliptical orbit around the target planet
// with the desired periapsis.
//
// To simplify calculations no inclination change is made, so that the delta-v
// required will simply be the difference between the hyperbolic velocity
// at "r1" and the elliptical orbital velocity at "r1".
//
// For an elliptical orbit at radius "r1" the orbital velocity "v1" is
// straightforward to calculate using the vis-viva equation. Circular orbits
// are a special case with semi-major axis equal to the final altitude.
//
// Calculating the hyperbolic velocity (denoted "ve") at "r1" is more fun
// and can be determined by applying the vis-visa equation twice.
// Our velocity "v2" at the edge of the SOI (radius denoted "r2") can be
// closely approximated as the magnitude of the "transfer_details:dv2" vector.
//
// The vis-viva equation states that:
// [Equation 1] v2 ^ 2 = mu * (2 / r2 - 1 / a)
//
// Re-arranging gives:
// [Equation 2] -1 / a = (v2 ^ 2) / mu - 2 / r2
//
// Applying the equation again at "r1" gives:
// [Equation 3] v ^ 2 = mu * (2 / r1 - 1 / a)
//
// Substituting 2 into 3 gives:
// [Equation 4] v ^ 2 = mu * (2 / r1 + (v2 ^ 2) / mu - 2 / r2)
//
// Re-arranging slightly:
// [Equation 5] v ^ 2 = (v2 ^ 2) + mu * (2 / r1 - 2 / r2)
//
// Taking the square root of equation 5 then subtracting 'v1" gives the delta-v
// required to capture into the desired orbit.
local function orbit_insertion_deltav {
    parameter is_circular, destination, craft_altitude, arrival_velocity.

    local mu is destination:mu.
    local r1 is destination:radius + craft_altitude.
    local r2 is destination:soiradius.

    // For elliptical orbits set apoapsis to 99% of the SOI radius
    // in order to leave some wiggle room.
    local a is choose r1 if is_circular else (r1 + 0.99 * r2) / 2.

    local v1 is sqrt(mu * (2 / r1 - 1 / a)).
    local v2 is arrival_velocity:mag.
    local ve is sqrt(v2 ^ 2 + mu * (2 / r1 - 2 / r2)).

    return ve - v1.
}

// Calculate the delta-v required for a flyby, aerocapture or extreme lithobrake...
local function none_insertion_deltav {
    parameter destination, craft_altitude, arrival_velocity.

    return 0.
}

// Calculate the minimum velocity that a craft can leave its current SOI with.
// As all KSP SOIs are finite, this will always be non-zero. For most planets
// this will be less than the minimum Hohmann transfer velocity to the nearest
// neighbour.
//
// For some moons with very large SOIs relative to their orbits this value will
// be *greater*. For example, Laythe's minimum escape velocity is higher than
// a direct Hohmann transfer to Vall, and even higher than a Hohmann transfer
// to Tylo at certain phase angles.
//
// For maximum safety factor this assumes that the ejection burn takes place at
// the current apoapsis, giving the maximum possible value. If the ejection burn
// takes place anywhere else on the orbit, then the actual value will be lower.
local function minimum_escape_velocity {
    parameter celestial_body, craft_altitude.

    local mu is celestial_body:mu.
    local r1 is celestial_body:radius + craft_altitude.
    local r2 is celestial_body:soiradius.

    local a is (r1 + r2) / 2.
    local ve is sqrt(mu * (2 / r2 - 1 / a)).

    return ve.
}

// Calculate the time of flight for an idealized Hohmann transfer orbit between
// two planets. This provides an approximate initial guess when searching the
// solution space provided by the Lambert solver.
//
// Simplifying assumptions:
// * Both planet's orbits are circular (eccentricity is ignored).
// * Transfer angle is exactly 180 degrees.
//
// This means that the idealized transfer orbit is an elliptical orbit with a
// semi-major axis equal to the average of both planet's semi-major axes.
// The period can then be determined analytically using Kepler's 3rd law.
local function ideal_hohmann_transfer_period {
    parameter origin, destination.

    local a is (origin:orbit:semimajoraxis + destination:orbit:semimajoraxis) / 2.
    local mu is origin:body:mu.

    return 2 * constant:pi * sqrt(a ^ 3 / mu).
}

// Calculate the syndodic period. This is the time between conjunctions when
// both planets have the same ecliptic longtitude or alternatively when both
// planets return to the same phase angle. Eccentricity and inclination are
// not considered so the planets will not necessarily be in exactly the same
// three dimensional position relative to each other.
//
// The closer two planets' orbital period the longer the synodic period,
// approaching infinity as the orbital periods converge. Intuitively this makes
// sense. If two planets' orbits are exactly the same then they are always at
// the same phase angle.
//
// This value is included in the heuristic when determining the search duration
// to prevent it from being too short. For example two planets with short but
// similar orbital periods would have a long synodic period that needs to be
// searched to reliably return to lowest cost delta-v transfer.
local function synodic_period {
    parameter origin, destination.

    local p1 is origin:orbit:period.
    local p2 is destination:orbit:period.

    // Two orbits of the same size never drift apart.
    if abs(p1 - p2) < 0.0001 * p1 {
        return max(p1, p2).
    }

    return abs(p1 * p2 / (p1 - p2)).
}

// Calculate the time at periapsis from orbital parameters. Hyperbolic intercept
// orbits will have a negative semi-majoraxis and negative mean anomaly at epoch.
// The mean anomaly increases to zero as the object approaches periapsis, then
// becomes positive and continously increasing until the object leaves the SOI.
local function time_at_periapsis {
    parameter craft_orbit.

    // By definition, mean anomaly is zero at periapsis.
    return time_at_mean_anomaly(craft_orbit, 0).
}

// Calculate the universal time for an object at a certain point in an orbit
// given the mean anomaly at that point.
local function time_at_mean_anomaly {
    parameter craft_orbit, M.

    // Calculate mean motion "n" using absolute value of semi-majoraxis
    // to handle both elliptical and hyperbolic cases
    local mu is craft_orbit:body:mu.
    local a is craft_orbit:semimajoraxis.
    local n is sqrt(mu / abs(a ^ 3)).

    // Get reference mean anomaly and epoch time.
    local t0 is craft_orbit:epoch.
    local M0 is craft_orbit:meananomalyatepoch * constant:degtorad. // Careful with units

    // Calculate mean anomaly difference, clamping to the range [0, 2π]
    // so that all times are in the future.
    local delta_M is M - M0.
    if delta_M < 0 {
        set delta_M to delta_M + 2 * constant:pi.
    }

    return t0 + delta_M / n.
}

// Calculate the time at which an object on a hyperbolic orbit will leave its
// current SOI. Positive mean anomaly is when the object is past periapsis and
// heading towards the edge of the SOI.
local function time_at_soi_edge {
    parameter destination.

    local r2 is destination:body:soiradius.
    local destination_orbit is destination:orbit.
    local a is destination_orbit:semimajoraxis.
    local e is destination_orbit:eccentricity.

    // Calculate mean anomaly from eccentric anomaly using hyperbolic variant
    // of Keplers' equation.
    local cosh_H is (a - r2) / (a * e).
    local sinh_H is sqrt(cosh_H ^ 2 - 1).
    local H is ln(cosh_H + sinh_H).
    local M is e * sinh_H - H.

    return time_at_mean_anomaly(destination_orbit, M).
}

// Calculate the time duration that a vessel will take from the edge of
// destination SOI to periapsis. This function is similar to the
// "time_at_soi_edge" function, the keys differences are:
// * Returns relative duration instead of an absolute time.
// * Derives the orbital parameters from arrival velocity and desired periapsis.
// * Handles both hyperbolic and elliptical injection orbits.
local function duration_from_soi_edge {
    parameter destination, craft_altitude, arrival_deltav.

    local mu is destination:mu.
    local r1 is destination:radius + craft_altitude.
    local r2 is destination:soiradius.

    local v2 is arrival_deltav:sqrmagnitude.
    local ve is v2 + mu * (2 / r1 - 2 / r2).

    local e is ve * r1 / mu - 1.
    local a is r1 / (1 - e).
    local n is sqrt(mu / abs(a ^ 3)).
    local M is "none".

    if e < 1 {
        local cos_E is (a - r2) / (a * e).
        local sin_E is sqrt(1 - cos_E ^ 2).
        local EA is arccos(cos_E) * constant:degtorad.
        set M to EA - e * sin_E.
    }
    else {
        local cosh_H is (a - r2) / (a * e).
        local sinh_H is sqrt(cosh_H ^ 2 - 1).
        local H is ln(cosh_H + sinh_H).
        set M to e * sinh_H - H.
    }

    return M / n.
}

// This function is based on the approach from the paper:
// "A new method of patched-conic for interplanetary orbit"
// by Jin Li, Jianhui Zhao and Fan Li
// https://doi.org/10.1016/j.ijleo.2017.10.153
//
// Given a velocity vector at SOI boundary, periapsis altitude and inclination,
// it derives the position vector "r" that satisifies the contraints.
// This position vector is combined in a feedback loop with the Lambert solver
// to refine the initial estimate from one that only considers planets as points
// to one that takes the SOI spheres into account.
//
// A key insight not in the original paper is that the minimum value of inclination
// can be derived from the equations for "h" and that using this value simplifies
// the equations considerably. As these equations use KSP's coordinate system,
// the x-z plane is the ecliptic and the y-axis is the north pole of the sun.
local function offset_from_soi_edge {
    parameter destination, craft_altitude, orientation, arrival_deltav.

    local mu is destination:mu.
    local r1 is destination:radius + craft_altitude.
    local r2 is destination:soiradius.

    local v1 is arrival_deltav.
    local v2 is v1:sqrmagnitude.
    local ve is sqrt(v2 + mu * (2 / r1 - 2 / r2)).

    // Specific angular momentum vector, chosen to minimize inclination.
    local h_mag is ve * r1.
    local n_mag is v1:x ^ 2 + v1:z ^ 2.
    local h is "none".

    if orientation = "polar" {
        set h to v(v1:z, 0, -v1:x) * (h_mag / sqrt(n_mag)).
    }
    else {
        local sign is choose 1 if orientation = "prograde" else -1.
        local cos_i is sign * sqrt(n_mag / v2).
        set h to v(-v1:x * v1:y / n_mag, 1, -v1:y * v1:z / n_mag) * (h_mag * cos_i).
    }

    // Given "v1", "h" and "delta" (the dot product of "r" and "v1")
    // derive the position vector "r".
    local delta is sqrt(v2 * r2 ^ 2 - h_mag ^ 2).
    local r_x is delta * v1:x + h:z * v1:y - h:y * v1:z.
    local r_y is delta * v1:y + h:x * v1:z - h:z * v1:x.
    local r_z is delta * v1:z + h:y * v1:x - h:x * v1:y.

    return v(r_x, r_y, r_z) * (1 / v2).
}