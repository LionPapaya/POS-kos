@lazyglobal off.

parameter export.
export("build_quick_cost", build_quick_cost@).
export("build_accurate_cost", build_accurate_cost@).
export("soi_transfer", soi_transfer@).

// Two cost functions for the porkchop plot. Both take a departure time and a
// time of flight and return the total delta-v in m/s.
//
// * The quick one treats origin and destination as points and the ship's orbit
//   as circular. It solves Lambert's problem once.
// * The accurate one takes the size of large SOIs into account, which moves the
//   ends of the transfer by hours for a moon, and finds the real ejection burn
//   for an eccentric or inclined orbit around the origin.
//
// Impossible transfers cost more than "forbidden". The value still falls towards
// the possible ones so that the search finds its way back.
local forbidden is 1e6.

// Parameters:
// origin [Orbitable] The ship itself, or the body it orbits
// destination [Orbitable] Body or vessel to fly to
// settings [Lexicon] Validated options
// limits [Lexicon] Search window: first, last, shortest and longest
// travel [Vector] Direction of the transfer, see "lambert"
local function build_quick_cost {
    parameter origin, destination, settings, limits, travel.

    local parent is origin:body.
    local mu is parent:mu.
    local lambert is rsvp["lambert"].
    local first is limits:first.
    local last is limits:last.
    local shortest is limits:shortest.
    local longest is limits:longest.

    local from_vessel is settings:origin_type = "vessel".
    local parking is choose lex("energy", 0, "speed", 0, "minimum", 0) if from_vessel
        else body_terms(origin, max(ship:periapsis, 0), max(ship:apoapsis, 0), ship:orbit:semimajoraxis).
    local ejection_energy is parking:energy.
    local parking_speed is parking:speed.
    local parking_radius is choose 0 if from_vessel else origin:radius + max(ship:periapsis, 0).
    local parking_energy is ejection_energy + parking_speed ^ 2.
    local minimum_ejection is parking:minimum.

    local arrival is insertion_terms(destination, settings).
    local insertion_energy is arrival:energy.
    local final_speed is arrival:speed.
    local minimum_insertion is arrival:minimum.
    local is_free is arrival:is_free.
    // Prefer the earlier one of two equal departures.
    local patience is 2 / max(1, last - first).

    return {
        parameter departure_time, flight_time.

        if departure_time < first or departure_time > last or flight_time < shortest or flight_time > longest {
            return 1e9.
        }

        local arrival_time is departure_time + flight_time.
        local solution is lambert(
            positionat(origin, departure_time) - parent:position,
            positionat(destination, arrival_time) - parent:position,
            flight_time, mu, travel, 0.01).
        local dv1 is solution:v1 - velocityat(origin, departure_time):orbit.
        local v1 is dv1:sqrmagnitude.
        local total is patience * (departure_time - first).

        if from_vessel {
            set total to total + sqrt(v1).
        }
        else {
            if v1 < minimum_ejection {
                return forbidden + minimum_ejection - v1.
            }
            // The burn has to tilt the orbit until its plane contains the
            // ejection velocity. The velocities before and after the burn and
            // the required delta-v form a triangle: this is the cosine rule.
            //
            // The tilt is larger than the angle between the present orbit and
            // the ejection velocity ("lift" is its sine), as the ship burns
            // only somewhat more than 90 degrees before the direction in which
            // it flies off: the cosine of that is -1 / eccentricity. A steep
            // burn helps when much tilt is needed. This fits the real optimum
            // within a few percent.
            local lift is abs(vdot(vcrs(ship:velocity:orbit, -origin:position):normalized, dv1)) / sqrt(v1).
            local leverage is 1 - 1 / max(1.0001, (v1 + ejection_energy) * parking_radius / origin:mu - 1) ^ 2.
            local tilt is lift ^ 2 / (leverage + (1 - leverage) * lift).
            set total to total + sqrt(v1 + parking_energy
                - 2 * parking_speed * sqrt((v1 + ejection_energy) * (1 - tilt))).
        }

        local v2 is (solution:v2 - velocityat(destination, arrival_time):orbit):sqrmagnitude.
        if v2 < minimum_insertion {
            return forbidden + minimum_insertion - v2.
        }
        if is_free {
            return total.
        }

        return total + sqrt(v2 + insertion_energy) - final_speed.
    }.
}

// The accurate cost function returns a lexicon with the "total", "ejection" and
// "insertion" delta-v. The search only looks at the total.
local function build_accurate_cost {
    parameter origin, destination, settings, limits, travel.

    local from_vessel is settings:origin_type = "vessel".
    local arrival is insertion_terms(destination, settings).
    // The search does not count an arrival burn that the pilot wants left out,
    // but the prediction still shows it.
    local counted is choose 1 if settings:count_arrival else 0.
    local has_burn is settings:destination_type = "vessel" or settings:final_orbit_type <> "none".

    // The best place for the ejection burn moves little from one try to the next.
    local last_anomaly is "none".
    function ejection_cost {
        parameter departure_time, dv1.

        if from_vessel {
            return dv1:mag.
        }
        local burn is choose rsvp:ejection_burn(origin, departure_time, limits:first, dv1, 10, 4) if last_anomaly = "none"
            else rsvp:ejection_burn(origin, departure_time, limits:first, dv1, 1, 4, last_anomaly, 16).
        set last_anomaly to burn:anomaly.
        return burn:cost.
    }

    // Start each solution from the previous one, which is usually close by.
    local last_details is "none".

    return {
        parameter departure_time, flight_time.

        if departure_time < limits:first or departure_time > limits:last or flight_time < limits:shortest or flight_time > limits:longest {
            return lex("total", 1e9, "ejection", 0, "insertion", 0).
        }

        local details is soi_transfer(origin, destination, settings, travel, departure_time, departure_time + flight_time, last_details).
        if not details:success {
            set last_details to "none".
            return lex("total", details:cost, "ejection", 0, "insertion", 0).
        }
        set last_details to details.

        local ejection is ejection_cost(departure_time, details:dv1).
        local insertion is choose sqrt(details:dv2:sqrmagnitude + arrival:energy) - arrival:speed if has_burn else 0.

        return lex("total", ejection + counted * insertion + details:residual, "ejection", ejection, "insertion", insertion).
    }.
}

// Solve Lambert's problem from the edge of the origin's SOI to the edge of the
// destination's SOI, instead of from center to center. "dv1" and "dv2" are the
// velocities at the edges relative to the bodies. The times are those of the
// ejection and insertion burn.
//
// SOI sizes only matter for moons and Jool. Everything else needs just one pass.
//
// "guess" is the solution of a similar transfer. "residual" is what was left to
// correct in m/s in case that the solution did not settle.
local function soi_transfer {
    parameter origin, destination, settings, travel, departure_time, arrival_time, guess is "none".

    local parent is destination:body.
    local departure_altitude is max(ship:periapsis, 0).
    local arrival_altitude is settings:final_orbit_periapsis.
    local from_body is settings:origin_type = "body".
    local to_body is settings:destination_type = "body".
    local adjust_departure is from_body and has_large_soi(origin).
    local adjust_arrival is to_body and has_large_soi(destination).
    local adjust is adjust_departure or adjust_arrival.
    // Apoapsis is the worst case, see "body_terms".
    local minimum_ejection is choose rsvp:minimum_escape_velocity(origin, max(ship:apoapsis, 0)) if from_body else 0.
    local minimum_insertion is choose rsvp:minimum_escape_velocity(destination, arrival_altitude) if to_body else 0.

    local details is choose guess if adjust and guess <> "none"
        else rsvp:transfer_deltav(origin, destination, travel, departure_time, arrival_time, parent).
    local dv1 is details:dv1.
    local dv2 is details:dv2.
    local last_step1 is v(0, 0, 0).
    local last_step2 is v(0, 0, 0).
    local iterations is 0.

    until false {
        local shortfall is max(minimum_ejection - dv1:mag, minimum_insertion - dv2:mag).
        if shortfall > 0 {
            return lex("success", false, "cost", forbidden + shortfall,
                "problem", "The transfer is too slow to leave or enter a sphere of influence").
        }
        if not adjust {
            return lex("success", true, "dv1", dv1, "dv2", dv2, "residual", 0).
        }

        local t1 is departure_time.
        local offset1 is v(0, 0, 0).
        if adjust_departure {
            set t1 to t1 + rsvp:duration_from_soi_edge(origin, departure_altitude, dv1).
            // The orientation is based on an injection trajectory, so a
            // prograde ejection is a "retrograde" injection.
            set offset1 to rsvp:offset_from_soi_edge(origin, departure_altitude, "retrograde", dv1).
        }
        local t2 is arrival_time.
        local offset2 is v(0, 0, 0).
        if adjust_arrival {
            set t2 to t2 - rsvp:duration_from_soi_edge(destination, arrival_altitude, dv2).
            set offset2 to rsvp:offset_from_soi_edge(destination, arrival_altitude, settings:final_orbit_orientation, dv2).
        }
        if t2 <= t1 {
            return lex("success", false, "cost", 1e9, "problem", "The flight is too short").
        }

        local osv1 is rsvp:orbital_state_vectors(origin, t1, parent).
        local osv2 is rsvp:orbital_state_vectors(destination, t2, parent).
        local solution is rsvp:lambert(osv1:position + offset1, osv2:position + offset2, t2 - t1, parent:mu, travel).
        local next1 is solution:v1 - osv1:velocity.
        local next2 is osv2:velocity - solution:v2.
        local step1 is next1 - dv1.
        local step2 is next2 - dv2.
        local delta is step1:mag + step2:mag.
        set iterations to iterations + 1.
        if delta < 1 or iterations = 8 {
            return lex("success", true, "dv1", next1, "dv2", next2, "residual", choose 0 if delta < 1 else delta).
        }
        // Each step is the previous one times some ratio, negative if they
        // swing back and forth. Jump to where this series ends.
        local jump is 1.
        if iterations > 1 {
            local ratio is (vdot(step1, last_step1) + vdot(step2, last_step2)) / (last_step1:sqrmagnitude + last_step2:sqrmagnitude).
            set jump to 1 / (1 - max(-2, min(0.6, ratio))).
        }
        set last_step1 to step1.
        set last_step2 to step2.
        set dv1 to dv1 + jump * step1.
        set dv2 to dv2 + jump * step2.
    }
}

// Check if a body's SOI to Periapsis ration is below a threshold of 1%.
// All planets except Jool in the stock game are under this threshold.
// All moons except Gilly and Pol are over this threshold.
local function has_large_soi {
    parameter celestial_body.

    return celestial_body:soiradius / celestial_body:orbit:periapsis >= 0.01.
}

// Constant terms of a burn at the periapsis of an orbit around a body:
// * energy: the ship's speed at the periapsis is sqrt(v ^ 2 + energy) when its
//   speed at the SOI edge is v (vis-viva equation).
// * speed: orbital speed at the periapsis.
// * minimum: square of the lowest possible speed at the SOI edge. KSP's SOIs are
//   finite, so this is never zero. For moons with a large SOI it can exceed the
//   speed that a direct transfer to the next moon wants (Laythe to Vall).
//   Apoapsis is the worst case. Use this rather than periapsis, as at this stage
//   we don't know exactly where in the vessel's orbit the departure manuever
//   node will end up.
local function body_terms {
    parameter celestial_body, periapsis_altitude, apoapsis_altitude, semimajoraxis.

    local mu is celestial_body:mu.
    local r1 is celestial_body:radius + periapsis_altitude.

    return lex(
        "energy", mu * (2 / r1 - 2 / celestial_body:soiradius),
        "speed", sqrt(mu * max(0, 2 / r1 - 1 / semimajoraxis)),
        "minimum", rsvp:minimum_escape_velocity(celestial_body, apoapsis_altitude) ^ 2
    ).
}

local function insertion_terms {
    parameter destination, settings.

    local is_vessel is settings:destination_type = "vessel".
    if is_vessel {
        return lex("energy", 0, "speed", 0, "minimum", 0, "is_free", not settings:count_arrival).
    }

    local altitude_ is settings:final_orbit_periapsis.
    local r1 is destination:radius + altitude_.
    local semimajoraxis is choose r1 if settings:final_orbit_type = "circular" else (r1 + 0.99 * destination:soiradius) / 2.
    local terms is body_terms(destination, altitude_, altitude_, semimajoraxis).
    terms:add("is_free", settings:final_orbit_type = "none" or not settings:count_arrival).

    return terms.
}
