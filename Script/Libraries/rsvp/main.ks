@lazyglobal off.

// Local functions are added to this lexicon by the "export" method
// in order to make them available to other scripts while preventing pollution
// of the global namespace.
global rsvp is lex().

// List of all source files. Omit extenstion so that users can use
// compiled version if desired.
local source_files is list(
    "hill_climb",
    "lambert",
    "main",
    "maneuver",
    "orbit",
    "refine",
    "search",
    "transfer",
    "validate"
).

export("goto", goto@).
export("plan", plan@).
export("create_nodes", create_nodes@).
export("compile_to", compile_to@).
import().

// Find the lowest deltav transfer and create its maneuver nodes.
//
// Returns a lexicon with "success". When it is true "predicted" holds the time
// and delta-v of departure and arrival, and "actual" the same for the maneuver
// nodes that were created. Otherwise "problems" holds messages for the pilot.
local function goto {
    parameter destination, options is lex().

    local transfer_plan is plan(destination, options).
    if not transfer_plan:success {
        print transfer_plan.
        return transfer_plan.
    }

    // If no node creation has been requested return predicted transfer details.
    local settings is transfer_plan:settings.
    if settings:create_maneuver_nodes = "none" {
        return lex("success", true, "predicted", transfer_plan:predicted).
    }

    local result is create_nodes(transfer_plan).
    if settings:verbose and not result:success {
        print result.
    }

    return result.
}

// First half of "goto": search only. The result can be shown to the pilot and
// then be passed to "create_nodes".
local function plan {
    parameter destination, options is lex().

    // Thoroughly check supplied parameters, options and game state for
    // correctness. If any problems are found, exit early.
    local maybe is rsvp:validate_parameters(destination, options).
    if not maybe:success {
        return maybe.
    }

    // Find the lowest deltav cost transfer using the specified settings.
    local settings is maybe:settings.
    local found is rsvp:find_launch_window(destination, settings).
    if not found:success {
        return found.
    }

    if settings:verbose {
        for craft_transfer in found:transfers {
            print "Departure " + kerbin_time(craft_transfer:departure_time) +
                ", arrival " + kerbin_time(craft_transfer:arrival_time) +
                ", delta-v " + round(craft_transfer:ejection) + " + " + round(craft_transfer:insertion).
        }
    }

    return lex(
        "success", true,
        "destination", destination,
        "settings", settings,
        "predicted", prediction(found:transfers[0]),
        "transfers", found:transfers,
        "retry_period", found:retry_period
    ).
}

// Second half of "goto".
local function create_nodes {
    parameter transfer_plan.

    // Choose betwen the 4 combinations of possible transfer types. Both
    // "origin_type" and "destination_type" are either the string "vessel" or
    // "body", so can be used to construct the function names for transfer, for
    // example "vessel_to_vessel" or "body_to_body".
    local settings is transfer_plan:settings.
    local create_transfer is rsvp[settings:origin_type + "_to_" + settings:destination_type].
    local result is lex("success", false).
    local first_problem is "none".

    // A moon can be in the way of the best transfer. It moves on, so try the
    // same transfer some orbits later, then the alternatives.
    for craft_transfer in transfer_plan:transfers {
        for attempt in range(0, 8) {
            local delay is attempt * transfer_plan:retry_period.
            local delayed_transfer is craft_transfer:copy.
            set delayed_transfer:departure_time to delayed_transfer:departure_time + delay.
            set delayed_transfer:arrival_time to delayed_transfer:arrival_time + delay.

            set result to create_transfer(transfer_plan:destination, settings, delayed_transfer).
            if result:success {
                result:add("predicted", prediction(delayed_transfer)).
                return result.
            }
            if first_problem = "none" {
                set first_problem to result:problems.
            }

            // In the case of failure delete any manuever nodes created. Keep
            // the last try if the pilot wants to look at it.
            if settings:cleanup_maneuver_nodes or attempt < 7 {
                // kOS renews "allnodes" only once per physics tick.
                wait 0.
                for maneuver in allnodes {
                    remove maneuver.
                }
                wait 0.
            }
        }
    }

    set result:problems to first_problem.
    return result.
}

local function prediction {
    parameter craft_transfer.

    return lex(
        "departure", lex("time", craft_transfer:departure_time, "deltav", craft_transfer:ejection),
        "arrival", lex("time", craft_transfer:arrival_time, "deltav", craft_transfer:insertion)
    ).
}

// Convert epoch seconds to human readable string.
local function kerbin_time {
    parameter seconds.

    local time_span is time(seconds).

    return time_span:calendar + " " + time_span:clock.
}

// Add delegate to the global "rsvp" lexicon.
local function export {
    parameter key, value.

    rsvp:add(key, value).
}

// Add functions from all other scripts into lexicon. User can use compiled
// versions of the source, trading off less storage space vs harder to debug
// error messages.
local function import {
    local source_root is scriptpath():parent.

    for filename in source_files {
        local source_path is source_root:combine(filename).

        runoncepath(source_path, export@).
    }
}

// Compiles source files and copies them to a new location. This is useful to
// save space on processor hard disks that have limited capacity.
// The trade-off is that error messages are less descriptive.
local function compile_to {
    parameter destination.

    local source_root is scriptpath():parent.
    local destination_root is path(destination).

    // Check that path exists and is a directory.
    if not exists(destination_root) {
        print destination_root + " does not exist".
        return.
    }
    if open(destination_root):isfile {
        print destination_root + " is a file. Should be a directory".
        return.
    }

    for filename in source_files {
        local source_path is source_root:combine(filename + ".ks").
        local destination_path is destination_root:combine(filename + ".ksm").

        print "Compiling " + source_path.
        compile source_path to destination_path.
    }

    print "Succesfully compiled " + source_files:length + " files to " + destination_root.
}