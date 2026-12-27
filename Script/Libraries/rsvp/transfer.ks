@lazyglobal off.

parameter export.
export("vessel_to_vessel", vessel_to_vessel@).
export("vessel_to_body", vessel_to_body@).
export("body_to_vessel", body_to_vessel@).
export("body_to_body", body_to_body@).

// All four functions take the destination, the validated settings and one
// transfer from "find_launch_window". They create the maneuver nodes and return
// a lexicon with "success" and either "actual" (time and delta-v of the nodes)
// or "problems".

// Vessel to vessel rendezvous (asteroids and comets also technically count
// as vessels) within the same SOI is the most straightforward case. The values
// from the Lambert solver are more than accurate enough to be used directly
// resulting in very precise intercepts, even over interplanetary distances.
local function vessel_to_vessel {
    parameter destination, settings, craft_transfer.

    // Calculate transfer orbit details from search result
    local departure_time is craft_transfer:departure_time.
    local arrival_time is craft_transfer:arrival_time.
    local details is rsvp:transfer_deltav(ship, destination, craft_transfer:direction, departure_time, arrival_time).

    // 1st node
    local maneuver is create_vessel_node(departure_time, details:dv1).
    local actual is lex("departure", lex("time", departure_time, "deltav", details:dv1:mag)).

    // Check for unexpected encounters
    local validate_patches is maneuver:validate_patches(list(ship:body), arrival_time).
    if not validate_patches:success {
        return validate_patches.
    }

    // 2nd node
    if settings:create_maneuver_nodes = "both" {
        create_vessel_node(arrival_time, details:dv2).
        actual:add("arrival", lex("time", arrival_time, "deltav", details:dv2:mag)).
    }

    return lex("success", true, "actual", actual).
}

// Vessel to body rendezvous requires some tweaking in order for the ship
// to avoid colliding directly with the center of the destination.
local function vessel_to_body {
    parameter destination, settings, craft_transfer.

    // Calculate transfer orbit details from search result
    local departure_time is craft_transfer:departure_time.
    local details is rsvp:soi_transfer(ship, destination, settings, craft_transfer:direction, departure_time, craft_transfer:arrival_time).
    if not details:success {
        return lex("success", false, "problems", lex(403, details:problem)).
    }

    // Refine the transfer, taking destination's SOI into account.
    local solver is create_solver(true, destination, settings, craft_transfer, details:dv2, {
        parameter components.

        local osv is rsvp:orbital_state_vectors(ship, departure_time).
        return lex("time", departure_time, "position", osv:position, "velocity", osv:velocity + from_fixed_components(components)).
    }).
    solver:start(fixed_components(details:dv1)).
    solver:solve(100).
    if solver:miss_distance() > 1e6 {
        return lex("success", false, "problems", lex(404, "The transfer did not converge")).
    }

    // Create initial maneuver node
    local maneuver is create_vessel_node(departure_time, from_fixed_components(solver:components())).

    // Check for unexpected encounters
    local expected_patches is list(ship:body, destination).
    local validate_patches is maneuver:validate_patches(expected_patches, solver:arrival_time()).
    if not validate_patches:success {
        return validate_patches.
    }

    // Actual departure deltav. This will differ slightly from the predicted
    // value due to the offset tweaks.
    local actual is lex("departure", lex("time", departure_time, "deltav", maneuver:deltav())).

    // 2nd node
    if settings:create_maneuver_nodes = "both" {
        actual:add("arrival", create_body_arrival_node(destination, settings, maneuver)).
    }

    return lex("success", true, "actual", actual).
}

// Body to vessel rendezvous hits a point, not a sphere, so a correction burn is
// recommended once in interplanetary space.
local function body_to_vessel {
    parameter destination, settings, craft_transfer.

    // 1st node
    local maybe is create_body_departure_node(false, destination, settings, craft_transfer).

    // Node creation could fail due to unexpected encounter
    if not maybe:success {
        return maybe.
    }

    // Check for unexpected encounters
    local maneuver is maybe:maneuver.
    local expected_patches is list(ship:body, ship:body:body).
    local arrival_time is maybe:arrival_time.
    local validate_patches is maneuver:validate_patches(expected_patches, arrival_time).
    if not validate_patches:success {
        return validate_patches.
    }

    // Actual departure deltav. This will differ quite a bit from the predicted
    // value due to the difficulties ejecting from a body exactly at the
    // predicted time and orientation.
    local actual is lex("departure", lex("time", maneuver:time(), "deltav", maneuver:deltav())).

    // 2nd node
    if settings:create_maneuver_nodes = "both" {
        local osv1 is rsvp:orbital_state_vectors(ship, arrival_time).
        local osv2 is rsvp:orbital_state_vectors(destination, arrival_time).
        local deltav is osv2:velocity - osv1:velocity.
        create_vessel_node(arrival_time, deltav).
        actual:add("arrival", lex("time", arrival_time, "deltav", deltav:mag)).
    }

    return lex("success", true, "actual", actual).
}

// Body to body rendezvous is reasonably accurate as the predicted intercept
// can be used to refine the initial transfer.
local function body_to_body {
    parameter destination, settings, craft_transfer.

    // 1st node
    local maybe is create_body_departure_node(true, destination, settings, craft_transfer).

    // Node creation could fail due to unexpected encounter
    if not maybe:success {
        return maybe.
    }

    // Check for unexpected encounters
    local maneuver is maybe:maneuver.
    local expected_patches is list(ship:body, ship:body:body, destination).
    local arrival_time is maybe:arrival_time.
    local validate_patches is maneuver:validate_patches(expected_patches, arrival_time).
    if not validate_patches:success {
        return validate_patches.
    }

    // Actual departure deltav. This will differ somewhat from the predicted
    // value due to the difficulties ejecting from a body exactly at the
    // predicted time and orientation.
    local actual is lex("departure", lex("time", maneuver:time(), "deltav", maneuver:deltav())).

    // 2nd node
    if settings:create_maneuver_nodes = "both" {
        actual:add("arrival", create_body_arrival_node(destination, settings, maneuver)).
    }

    return lex("success", true, "actual", actual).
}

// Creates both departure and arrival nodes for vessels, as the steps are the
// same for both situations.
local function create_vessel_node {
    parameter epoch_time, deltav.

    return rsvp:create_maneuver(true, epoch_time, deltav).
}

// Create an arrival node for a body, using the various "final_orbit..."
// setttings to result in the desired orbit periapsis and shape.
local function create_body_arrival_node {
    parameter destination, settings, maneuver.

    local patch_details is maneuver:patch_details(destination).
    local soi_velocity is patch_details:soi_velocity.
    local periapsis_altitude is patch_details:periapsis_altitude.
    local periapsis_time is patch_details:periapsis_time.

    // A flyby or aerocapture has no burn to plan.
    if settings:final_orbit_type = "none" {
        return lex("time", periapsis_time, "deltav", 0).
    }

    local insertion_deltav is rsvp[settings:final_orbit_type + "_insertion_deltav"].
    local deltav is insertion_deltav(destination, periapsis_altitude, soi_velocity).

    // Brake by the right amount at the right time.
    rsvp:create_raw_maneuver(false, periapsis_time, v(0, 0, -deltav)).

    return lex("time", periapsis_time, "deltav", deltav).
}

// Creates an ejection maneuver node and refines it until the ship really arrives.
local function create_body_departure_node {
    parameter to_body, destination, settings, craft_transfer.

    local parent is ship:body.
    local grandparent is parent:body.
    local maneuver is "none".
    local problem is "none".
    local burn is lex("time", craft_transfer:departure_time, "cost", 1e9).
    // Velocity at the edge of the origin's SOI, relative to the origin.
    local exit_velocity is v(0, 0, 0).

    // The next burn has to be planned on the orbit without the node.
    function delete_node {
        if maneuver <> "none" {
            maneuver:delete().
            set maneuver to "none".
        }
    }

    local details is rsvp:soi_transfer(parent, destination, settings, craft_transfer:direction, craft_transfer:departure_time, craft_transfer:arrival_time).
    if not details:success {
        return lex("success", false, "problems", lex(403, details:problem)).
    }

    // Create the node and take the state where the ship leaves the origin's SOI.
    local solver is create_solver(to_body, destination, settings, craft_transfer, details:dv2, {
        parameter components.

        delete_node().
        set maneuver to rsvp:create_raw_maneuver(false, burn:time, components).
        local patch_details is maneuver:patch_details(grandparent).
        if patch_details = "none" {
            set problem to lex("success", false, "problems", lex(402, "The ejection burn does not leave the sphere of influence of " + parent:name)).
            return "none".
        }
        // Expect the unexpected
        local soi_time is patch_details:soi_time.
        local validate_patches is maneuver:validate_patches(list(parent, grandparent), soi_time).
        if not validate_patches:success {
            set problem to validate_patches.
            return "none".
        }

        local osv is rsvp:orbital_state_vectors(ship, soi_time, grandparent).
        set exit_velocity to osv:velocity - velocityat(parent, soi_time):orbit.
        osv:add("time", soi_time).
        return osv.
    }).

    // The real exit velocity differs a little from the first guess, so there can
    // be a better place for the burn after the refinement.
    set exit_velocity to details:dv1.
    for number in range(0, 4) {
        delete_node().
        local place is rsvp:ejection_burn(parent, burn:time, time():seconds + 60, exit_velocity).
        if number > 0 and place:cost > solver:components():mag - 0.3 {
            // It is fine where it is.
            break.
        }
        set burn to place.
        solver:start(rsvp:node_components(burn:time, burn:deltav)).
        solver:solve(1e5).
        if problem <> "none" {
            return problem.
        }
    }
    solver:start(solver:components()).
    solver:solve(100).

    if problem <> "none" {
        return problem.
    }
    if solver:miss_distance() > 1e6 {
        return lex("success", false, "problems", lex(404, "The ejection burn did not converge")).
    }

    return lex("success", true, "maneuver", maneuver, "arrival_time", solver:arrival_time()).
}

// Finds the burn that really arrives.
//
// Lambert's problem gives a first guess that is good to a few m/s, but one
// millimeter per second already is tens of kilometers after a year. So follow
// the orbit after the burn as if the destination had no gravity and compare it
// with the point where the ship should enter the destination's SOI. The three
// components of the burn are the unknowns and this miss is the error of Newton's
// method (Broyden's, as the derivatives are measured only once).
//
// KSP's axes turn with the body while the ship is low, so no vector may be kept
// from one physics tick to the next. Node components and "fixed_components" are
// the same in any frame.
//
// Parameters:
// arrival_velocity [Vector] First guess, relative to the destination
// follow_burn [Delegate] Takes the three components, returns a lexicon with the
//   time, position and velocity where the coast to the destination starts, or
//   "none" to give up.
local function create_solver {
    parameter to_body, destination, settings, craft_transfer, arrival_velocity, follow_burn.

    local parent is destination:body.
    local flight_time is craft_transfer:arrival_time - craft_transfer:departure_time.
    local arrival_time is craft_transfer:arrival_time.
    local final_orbit_periapsis is settings:final_orbit_periapsis.
    local final_orbit_orientation is settings:final_orbit_orientation.
    local minimum_insertion is choose 1.001 * rsvp:minimum_escape_velocity(destination, final_orbit_periapsis) if to_body else 0.

    local has_failed is false.
    local current is v(0, 0, 0).
    local miss is v(0, 0, 0).
    local entry_time is 0.

    // Where and when the ship enters the destination's SOI depends on the
    // velocity that it has there.
    function entry_offset {
        if not to_body {
            set entry_time to arrival_time.
            return v(0, 0, 0).
        }
        // A bad guess can be too slow to get in at all.
        if arrival_velocity:mag < minimum_insertion {
            set arrival_velocity to minimum_insertion * arrival_velocity:normalized.
        }
        set entry_time to arrival_time - rsvp:duration_from_soi_edge(destination, final_orbit_periapsis, arrival_velocity).
        return rsvp:offset_from_soi_edge(destination, final_orbit_periapsis, final_orbit_orientation, arrival_velocity).
    }

    // Miss in m/s: divided by the time of flight.
    function miss_of {
        parameter components.

        local coast is follow_burn(components).
        if coast = "none" {
            set has_failed to true.
            return v(0, 0, 0).
        }

        local distance is v(0, 0, 0).
        local count is 0.
        until count = 6 {
            local last_entry_time is entry_time.
            local flight is rsvp:propagate(coast:position, coast:velocity, parent:mu, entry_time - coast:time).
            local goal is rsvp:orbital_state_vectors(destination, entry_time, parent).
            set arrival_velocity to goal:velocity - flight:velocity.
            // The entry point and time belong to this velocity.
            local offset is entry_offset().
            local delay is entry_time - last_entry_time.
            set distance to flight:position - goal:position - delay * arrival_velocity - offset.
            if abs(delay) < 5 {
                break.
            }
            set count to count + 1.
        }

        return fixed_components(distance / flight_time).
    }

    // Effect of each component, measured with a small change of it.
    local columns is list().
    function measure {
        for axis in list(v(1, 0, 0), v(0, 1, 0), v(0, 0, 1)) {
            if not has_failed {
                columns:add((miss_of(current + 0.1 * axis) - miss) / 0.1).
            }
        }
    }

    function start {
        parameter components.

        set current to components.
        set miss to miss_of(current).
    }

    // Three equations and four unknowns: the arrival may also come a little
    // earlier or later. Take the smallest step that solves them, where one
    // thousandth of the flight time counts like 1 m/s. Without this freedom a
    // transfer of almost 180 degrees needs hundreds of m/s to hit a point that
    // is slightly out of its plane.
    local time_unit is flight_time / 1000.
    function solve {
        parameter distance.

        // 1e-7 m/s is about what a node can resolve.
        local tolerance is max(1e-7, distance / flight_time).
        local iterations is 0.
        until has_failed or miss:mag < tolerance or iterations = 12 {
            if columns:length = 0 {
                measure().
                if has_failed {
                    break.
                }
            }
            local time_column is fixed_components(arrival_velocity * (-time_unit / flight_time)).
            // step = -J^T * (J * J^T)^-1 * miss, with Cramer's rule for the
            // symmetric matrix in the middle.
            local row_x is v(0, 0, 0).
            local row_y is v(0, 0, 0).
            local row_z is v(0, 0, 0).
            for column in list(columns[0], columns[1], columns[2], time_column) {
                set row_x to row_x + column:x * column.
                set row_y to row_y + column:y * column.
                set row_z to row_z + column:z * column.
            }
            local normal_x is vcrs(row_y, row_z).
            local determinant is vdot(row_x, normal_x).
            if determinant = 0 {
                break.
            }
            local solution is (miss:x * normal_x + miss:y * vcrs(row_z, row_x) + miss:z * vcrs(row_x, row_y)) / -determinant.
            local step is v(vdot(columns[0], solution), vdot(columns[1], solution), vdot(columns[2], solution)).
            local time_step is vdot(time_column, solution).
            // The equations are not that linear.
            local scale is min(1, 50 / max(1, sqrt(step:sqrmagnitude + time_step ^ 2))).
            set step to scale * step.
            set time_step to scale * time_step.

            set current to current + step.
            set arrival_time to arrival_time + time_step * time_unit.
            local next is miss_of(current).
            set iterations to iterations + 1.

            // Correct the derivatives with what the step really did.
            local surprise is (next - miss - columns[0] * step:x - columns[1] * step:y - columns[2] * step:z - time_column * time_step)
                / max(1e-12, step:sqrmagnitude).
            set columns[0] to columns[0] + surprise * step:x.
            set columns[1] to columns[1] + surprise * step:y.
            set columns[2] to columns[2] + surprise * step:z.
            set miss to next.
        }
    }

    entry_offset().

    return lex(
        "start", start@,
        "solve", solve@,
        "components", { return current. },
        "arrival_time", { return arrival_time. },
        "miss_distance", { return miss:mag * flight_time. }
    ).
}

// Components of a vector along axes that do not turn with the planet.
local function fixed_components {
    parameter vector.

    return v(vdot(vector, solarprimevector), vector:y, vdot(vector, vcrs(solarprimevector, v(0, 1, 0)))).
}

local function from_fixed_components {
    parameter components.

    return components:x * solarprimevector + components:y * v(0, 1, 0) + components:z * vcrs(solarprimevector, v(0, 1, 0)).
}
