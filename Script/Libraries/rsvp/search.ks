@lazyglobal off.

parameter export.
export("find_launch_window", find_launch_window@).

// Find the transfers with the lowest delta-v.
//
// Our solution space is the classic porkchop plot, where the x coordinate is
// departure time and the y coordinate is time of flight. The Lambert solver and
// orbital parameters provide the "cost" function of the delta-v requirement at
// any given (x,y) point.
//
// The plot repeats with the synodic period: a good departure is one where the
// destination arrives opposite to the point of departure. So the search does not
// have to scan the whole plot:
// (1) Calculate when these windows open. Evaluate two starting points in each,
//     for a transfer angle a little below and a little above 180 degrees, as a
//     transfer of exactly 180 degrees between tilted orbits needs a huge plane
//     change and separates two valleys. A ship in a low orbit has hundreds of
//     windows to a moon, which differ little from one to the next. Look at some.
// (2) Run a downhill search from the best starting points.
// (3) Polish the best results with the accurate cost function.
//
// Returns the candidates, best one first. The others are alternatives in case
// a moon is in the way of the best one.
local function find_launch_window {
    parameter destination, settings.

    // For vessel-to-vessel or vessel-to-body transfers the origin considered
    // for search purposes is the vessel itself, otherwise use the parent body.
    local from_vessel is settings:origin_type = "vessel".
    local origin is choose ship if from_vessel else ship:body.
    local limits is search_limits(origin, destination, settings).

    // The pilot can watch and cancel the search.
    local is_cancelled is false.
    local progress is settings["progress"].
    local has_progress is progress:istype("delegate").
    function report {
        parameter fraction, message.

        if has_progress and progress(fraction, message) {
            set is_cancelled to true.
        }
        return is_cancelled.
    }

    // Transfers follow the motion of the origin. If the destination goes round
    // the other way then a transfer against the motion can be cheaper.
    local travel is orbit_normal(origin).
    local directions is list(travel).
    if vdot(travel, orbit_normal(destination)) < 0 {
        directions:add(-travel).
    }

    // Many windows cost nearly the same. A wait through the whole search time
    // has to save this much to be worth it, otherwise leave earlier. That time
    // is years between planets and only days between moons.
    local wait_weight is choose 0.03 if origin:body:hasbody else 0.1.
    function rank_of {
        parameter x, cost.

        return cost * (1 + wait_weight * (x - limits:first) / (limits:last - limits:first)).
    }

    local starts is list().
    local costs is list().
    local window_spacing is 0.
    local window_stride is 1.

    for direction in directions {
        local index is costs:length.
        local cost is rsvp:build_quick_cost(origin, destination, settings, limits, direction).
        costs:add(cost).

        function add_start {
            parameter x, y.

            set x to max(limits:first, min(limits:last, x)).
            set y to max(limits:shortest, min(limits:longest, y)).
            local start_cost is cost(x, y).
            starts:add(lex("x", x, "y", y, "cost", start_cost, "rank", rank_of(x, start_cost), "index", index)).
        }

        local window_count is 0.
        if limits:is_periodic {
            local windows is launch_windows(origin, destination, limits, direction).
            set window_count to windows:count.
            set window_spacing to windows:spacing.
            set window_stride to max(1, floor(window_count / 24)).

            local number is -1.
            until number > window_count {
                if report(0.6 * (number + 1) / (window_count + 1), "Scanning launch windows") {
                    break.
                }
                for start in windows:starts(number) {
                    add_start(start:x, start:y).
                }
                set number to number + window_stride.
            }
        }

        // Few or no windows: the best point can be far away from them, at the
        // edge of the allowed times. Add an even grid.
        if window_count < 4 {
            for i in range(0, 8) {
                if report(0.3 + 0.03 * i, "Scanning departure times") {
                    break.
                }
                for j in range(0, 4) {
                    add_start(limits:first + (i + 0.3) / 7.6 * (limits:last - limits:first), (j + 0.6) / 4.2 * limits:longest).
                }
            }
        }
    }

    // Downhill from the best starting points.
    local step_x is choose window_spacing / 30 if limits:is_periodic else (limits:last - limits:first) / 25.
    set step_x to min(step_x, (limits:last - limits:first) / 8).
    local step_y is limits:hohmann * 0.1.
    local candidates is list().

    for number in range(0, 4) {
        if starts:length = 0 or report(0.6 + 0.07 * number, "Refining the best windows") {
            break.
        }
        local start is take_cheapest(starts).
        local found is rsvp:simplex_search(costs[start:index], start:x, start:y, start:cost,
            choose step_x if start:x + step_x < limits:last else -step_x,
            choose step_y if start:y + step_y < limits:longest else -step_y, 0.1, 50).
        add_candidate(candidates, found, rank_of(found:x, found:cost), start:index, step_x).
    }

    // Only some of the windows of a fast orbit were looked at. Check the ones in
    // between: a shift by one synodic period leads to the same spot of the next.
    if window_stride > 1 and candidates:length > 0 and not is_cancelled {
        local best is candidates[0].
        local cost is costs[best:index].
        local shift is window_stride.
        until shift < 1 {
            for sign in list(-1, 1) {
                local x is best:x + sign * shift * window_spacing.
                local other is cost(x, best:y).
                if other < best:cost {
                    set best to lex("x", x, "y", best:y, "cost", other, "index", best:index).
                }
            }
            set shift to floor(shift / 2).
        }
        local found is rsvp:simplex_search(cost, best:x, best:y, best:cost, step_x / 4, step_y / 4, 0.1, 30).
        add_candidate(candidates, found, rank_of(found:x, found:cost), best:index, step_x).
    }

    if report(0.85, "Computing the exact transfer") {
        return lex("success", false, "problems", lex(501, "Search cancelled")).
    }

    // Polish with the accurate cost function.
    local transfers is list().
    for candidate in candidates {
        if candidate:cost < 1e5 and not is_cancelled {
            local accurate_cost is rsvp:build_accurate_cost(origin, destination, settings, limits, directions[candidate:index]).
            local total_cost is { parameter x, y. return accurate_cost(x, y):total. }.
            local x is candidate:x.
            local y is candidate:y.
            local start_cost is total_cost(x, y).
            // The alternatives are only needed if the best one fails. Only a
            // close second can still turn out to be better.
            if transfers:length = 0 or (transfers:length = 1 and rank_of(x, start_cost) < transfers[0]:rank + 10) {
                local found is rsvp:simplex_search(total_cost, x, y, start_cost, step_x / 5, step_y / 5, 0.2, 24).
                set x to found:x.
                set y to found:y.
            }
            local details is accurate_cost(x, y).
            if details:total < 1e5 {
                details:add("departure_time", x).
                details:add("arrival_time", x + y).
                details:add("direction", directions[candidate:index]).
                details:add("rank", rank_of(x, details:total)).
                insert_sorted(transfers, details, "rank").
            }
            report(0.85 + 0.03 * transfers:length, "Computing the exact transfer").
        }
    }

    if is_cancelled {
        return lex("success", false, "problems", lex(501, "Search cancelled")).
    }
    if transfers:length = 0 {
        return lex("success", false, "problems", lex(502, "No transfer to " + destination:name + " found in this search window. Allow a longer search or a longer flight")).
    }

    return lex(
        "success", true,
        "transfers", transfers,
        // Time after which the same transfer can be tried again.
        "retry_period", choose max(60, window_spacing) if from_vessel else ship:orbit:period
    ).
}

// Calculate any default settings values using simple rules-of-thumb.
local function search_limits {
    parameter origin, destination, settings.

    // Use different defaults for asteroids and comets.
    local hyperbolic is destination:orbit:eccentricity >= 1.
    local extrasolar is hyperbolic and not destination:body:hasbody.
    local is_periodic is not hyperbolic and origin:orbit:eccentricity < 1.

    local now is time():seconds.
    local first is settings:earliest_departure.
    if first = "default" {
        set first to now + 120.
    }
    // A window that opens right now is fine, a burn in the past is not.
    set first to max(first, now + 60).

    // For a hyperbolic visitor the timescale is given by the way it flies.
    local timescale is 0.
    if extrasolar {
        set timescale to origin:orbit:period.
    }
    else if hyperbolic {
        set timescale to 0.5 * (rsvp:time_at_soi_edge(destination) - now).
    }
    else if not is_periodic {
        set timescale to destination:orbit:period.
    }

    local search_duration is settings:search_duration.
    if search_duration = "default" {
        set search_duration to choose max(max(origin:orbit:period, destination:orbit:period), rsvp:synodic_period(origin, destination))
            if is_periodic else timescale.
    }

    local max_time_of_flight is settings:max_time_of_flight.
    if max_time_of_flight = "default" {
        set max_time_of_flight to choose rsvp:ideal_hohmann_transfer_period(origin, destination) if is_periodic else timescale.
    }

    local hohmann is max_time_of_flight / 2.
    if is_periodic {
        set hohmann to min(hohmann, rsvp:ideal_hohmann_transfer_period(origin, destination) / 2).
    }

    return lex(
        "first", first,
        "last", first + search_duration,
        "shortest", hohmann * 0.05,
        "longest", max_time_of_flight,
        "hohmann", hohmann,
        "is_periodic", is_periodic
    ).
}

// Launch windows between two closed orbits. "starts" returns two starting points
// for the window with the given number. Number 0 is the first one that opens
// after the earliest departure, number -1 has just passed its best moment.
local function launch_windows {
    parameter origin, destination, limits, travel.

    local parent is origin:body.
    local first is limits:first.
    local hohmann is rsvp:ideal_hohmann_transfer_period(origin, destination) / 2.

    // Angular rates in degrees per second in the direction of travel.
    local origin_rate is 360 / origin:orbit:period.
    if vdot(orbit_normal(origin), travel) < 0 {
        set origin_rate to -origin_rate.
    }
    local destination_rate is 360 / destination:orbit:period.
    if vdot(orbit_normal(destination), travel) < 0 {
        set destination_rate to -destination_rate.
    }
    local rate is destination_rate - origin_rate.
    if abs(rate) < 1e-12 {
        set rate to 1e-12.
    }
    local spacing is 360 / abs(rate).

    // Angle by which a Hohmann transfer that starts at this time misses.
    function gap {
        parameter epoch_time.

        local r1 is positionat(origin, epoch_time) - parent:position.
        local r2 is vxcl(travel, positionat(destination, epoch_time + hohmann) - parent:position).
        local angle is arctan2(vdot(vcrs(r2, r1), travel), vdot(r2, r1)).

        return choose angle - 180 if angle > 0 else angle + 180.
    }

    local first_window is -gap(first) / rate.
    set first_window to first + first_window - spacing * floor(first_window / spacing).
    local count is choose 0 if first_window > limits:last else 1 + floor((limits:last - first_window) / spacing).

    return lex(
        "count", count,
        "spacing", spacing,
        "starts", {
            parameter number.

            local epoch_time is first_window + number * spacing.
            // On an eccentric orbit the windows are not evenly spaced.
            if epoch_time > first {
                set epoch_time to epoch_time - gap(epoch_time) / rate.
                if epoch_time > first {
                    set epoch_time to epoch_time - gap(epoch_time) / rate.
                }
            }

            local result is list().
            for side in list(-25, 25) {
                local y is hohmann * (1 + side / 150).
                result:add(lex("x", epoch_time + (side - destination_rate * (y - hohmann)) / rate, "y", y)).
            }
            return result.
        }
    ).
}

// Unit normal of an orbit in the convention that "lambert" expects.
local function orbit_normal {
    parameter orbitable.

    local osv is rsvp:orbital_state_vectors(orbitable, time():seconds + 1).

    return vcrs(osv:velocity, osv:position):normalized.
}

// Remove the cheapest item from the list and return it.
local function take_cheapest {
    parameter items.

    local best is 0.
    for i in range(1, items:length) {
        if items[i]:rank < items[best]:rank {
            set best to i.
        }
    }
    local item is items[best].
    items:remove(best).

    return item.
}

// Add a search result unless the same minimum is already in the list.
local function add_candidate {
    parameter candidates, found, rank, index, step_x.

    for other in candidates {
        if other:index = index and abs(other:x - found:x) < step_x / 2 and other:cost <= found:cost + 1 {
            return.
        }
    }

    insert_sorted(candidates, lex("x", found:x, "y", found:y, "cost", found:cost, "rank", rank, "index", index), "rank").
}

local function insert_sorted {
    parameter items, item, key.

    local position is 0.
    until position = items:length or items[position][key] > item[key] {
        set position to position + 1.
    }
    items:insert(position, item).
}
