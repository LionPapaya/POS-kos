// The vessel to dock with, for a caller that has it. 0 = the target selected in KSP.
// DOCKING_CANCELLED is asked every tick. DOCKING_PORTS: lex("own",port,"goal",port) when
// the caller has chosen them already.
parameter docking_request is 0, docking_cancelled is { return false. }, docking_ports is lex().
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").
// Poseidon_SSTO_Docking.ks
// Short-range rendezvous and docking assistant.  The target vessel must first
// be selected in KSP.  Start in space, within 1 km and below 5 m/s relative
// speed.  The program then selects a compatible port on that vessel.
// POS_DOCKING_RESULT is "docked" when the two craft are one vessel at the end.
//
// The translation controller deliberately starts at a stand-off point on the
// target port axis.  It will not command final closure until lateral alignment
// and relative speed are both small.

set CONFIG:IPU to 2000.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/flight_log.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/docking_port.ks").
global POS_DOCKING_RESULT is "running".

local docking_running is true.
local docking_paused is false.
local docking_phase is "setup".
local docking_result is "cancelled".
local docking_original_rcs is RCS.
local docking_original_sas is SAS.
local docking_original_control_part is ship:controlpart.
local docking_own_port is 0.
local docking_target_port is 0.
local docking_target_vessel is 0.
local docking_control_gui is 0.
local docking_pause_button is 0.
local docking_target_radius is 0.
local docking_own_radius is 0.
local docking_keepout_radius is 0.
local docking_route_radius is 0.
local docking_route_standoff is 0.
local docking_status_detail is "nominal".
local docking_minimum_rcs_input is 0.06.
local docking_pulse_carry is v(0,0,0).
local docking_translation_request is v(0,0,0).
local docking_last_translation_time is time:seconds.
local docking_log_state is lex("state","","next_sample",0).

function docking_prepare_rcs {
    // Pulse above each active thruster's actual deadband instead of relying
    // on a private KSP field override to deliver very small steady inputs.
    for thruster in ship:rcs {
        if thruster:enabled and not thruster:flameout and thruster:availablethrust > 0 {
            set docking_minimum_rcs_input to max(docking_minimum_rcs_input,
                min(1,thruster:deadband+0.01)).
            flight_log_event("docking_rcs_deadband","part="+thruster:name+
                "|actual="+thruster:deadband+"|mode=pulsed_input").
        }
    }
    flight_log_event("docking_rcs_pulse_mode","minimum_input="+docking_minimum_rcs_input).
}

function docking_limit {
    parameter value, limit.
    return max(-limit,min(limit,value)).
}

// Error diffusion preserves the requested control impulse for small inputs.
// Each emitted pulse exceeds the thruster null zone. Independent signed
// accumulators prevent drift on one axis from stealing another axis's pulse.
function docking_pulse_command {
    parameter requested_input, carry, sample_dt, minimum_input.
    if sample_dt <= 0 { return list(0,carry). }
    if abs(requested_input) < 0.0001 { return list(0,0). }
    if abs(requested_input) >= minimum_input { return list(requested_input,0). }
    if requested_input*carry < 0 { set carry to 0. }
    set carry to carry+requested_input*sample_dt.
    local pulse is 0.
    if abs(carry)+0.000000000001 >= minimum_input*sample_dt {
        set pulse to choose minimum_input if carry > 0 else -minimum_input.
        set carry to carry-pulse*sample_dt.
    }
    return list(pulse,carry).
}

function docking_final_command {
    parameter port_delta, target_axis, port_relative_velocity, alignment_error.
    local axial_distance is -vdot(port_delta,target_axis).
    local lateral_delta is port_delta+target_axis*axial_distance.
    local axial_velocity is vdot(port_relative_velocity,target_axis).
    local lateral_velocity is port_relative_velocity-target_axis*axial_velocity.
    // Lateral correction must not shrink merely because the axial separation
    // is large. The former shared vector speed cap did exactly that.
    local desired_velocity is lateral_delta*0.12.
    if desired_velocity:mag > 0.08 {
        set desired_velocity to desired_velocity:normalized*0.08.
    }
    local closure_allowed is axial_distance > 0.15 and lateral_delta:mag < 0.15
        and lateral_velocity:mag < 0.015 and alignment_error < 1.
    if closure_allowed {
        set desired_velocity to desired_velocity-target_axis*
            min(0.10,max(0.03,axial_distance*0.025)).
    }
    // With closure inhibited the desired axial velocity is zero, so the
    // velocity controller actively brakes existing closure rather than coasts.
    return lex("velocity",desired_velocity,"closure_allowed",closure_allowed).
}

function docking_zero_translation {
    set docking_pulse_carry to v(0,0,0).
    set docking_translation_request to v(0,0,0).
    set docking_last_translation_time to time:seconds.
    set ship:control:fore to 0.
    set ship:control:starboard to 0.
    set ship:control:top to 0.
}

function docking_apply_translation {
    parameter velocity_error, gain is 2.2, control_limit is 1.
    local translation_dt is min(0.1,max(0,time:seconds-docking_last_translation_time)).
    set docking_last_translation_time to time:seconds.
    set docking_translation_request to v(
        docking_limit(vdot(velocity_error,ship:facing:forevector)*gain,control_limit),
        docking_limit(vdot(velocity_error,ship:facing:starvector)*gain,control_limit),
        docking_limit(vdot(velocity_error,ship:facing:topvector)*gain,control_limit)).
    local fore_pulse is docking_pulse_command(docking_translation_request:x,
        docking_pulse_carry:x,translation_dt,docking_minimum_rcs_input).
    local starboard_pulse is docking_pulse_command(docking_translation_request:y,
        docking_pulse_carry:y,translation_dt,docking_minimum_rcs_input).
    local top_pulse is docking_pulse_command(docking_translation_request:z,
        docking_pulse_carry:z,translation_dt,docking_minimum_rcs_input).
    set docking_pulse_carry to v(fore_pulse[1],starboard_pulse[1],top_pulse[1]).
    set ship:control:fore to fore_pulse[0].
    set ship:control:starboard to starboard_pulse[0].
    set ship:control:top to top_pulse[0].
}

function docking_has_usable_rcs {
    local has_fore is false.
    local has_starboard is false.
    local has_top is false.
    for thruster in ship:rcs {
        if thruster:enabled and not thruster:flameout
            and thruster:availablethrust > 0 {
            if thruster:foreenabled { set has_fore to true. }
            if thruster:starboardenabled { set has_starboard to true. }
            if thruster:topenabled { set has_top to true. }
        }
    }
    return has_fore and has_starboard and has_top.
}

function docking_is_docked {
    parameter port.
    // Not HASPARTNER: KSP names the partner as soon as the magnets pull.
    return port:state:contains("Docked").
}

function docking_is_captured {
    parameter port.
    return port:state:contains("Acquire").
}

function docking_vessel_radius {
    parameter bounded_vessel.
    // Build the relatively expensive vessel bounds once during setup. The
    // centre offset plus half-diagonal encloses every corner around the CoM.
    local vessel_bounds is bounded_vessel:bounds.
    local radius is (vessel_bounds:abscenter - bounded_vessel:position):mag
        + vessel_bounds:extents:mag.
    return max(5,radius).
}

// Return a waypoint on a safe shell around the target.  Recalculating this
// every update produces short great-circle segments rather than a chord that
// cuts through the target vessel.
function docking_shell_waypoint {
    parameter center, current_position, goal_position, shell_radius, fallback_up.
    local current_offset is current_position - center.
    local goal_offset is goal_position - center.
    if current_offset:mag < 0.1 {
        set current_offset to fallback_up.
    }
    local current_direction is current_offset:normalized.
    local goal_direction is goal_offset:normalized.

    if current_offset:mag < shell_radius - 2 {
        return center + current_direction * shell_radius.
    }

    local direction_dot is docking_limit(vdot(current_direction,goal_direction),1).
    local direction_angle is arccos(direction_dot).
    if direction_angle < 18 {
        return goal_position.
    }

    local route_normal is vcrs(current_direction,goal_direction).
    if route_normal:mag < 0.01 {
        set route_normal to vcrs(current_direction,fallback_up).
    }
    if route_normal:mag < 0.01 {
        set route_normal to vcrs(current_direction,v(0,1,0)).
    }
    if route_normal:mag < 0.01 {
        set route_normal to vcrs(current_direction,v(1,0,0)).
    }
    if route_normal:mag < 0.01 {
        set route_normal to vcrs(current_direction,v(0,0,1)).
    }
    // All three world axes cannot be parallel to current_direction.  Trying
    // each one prevents NORMALIZED from ever seeing a zero vector when the
    // start and goal happen to be exactly opposite each other.
    local tangent is vcrs(route_normal:normalized,current_direction):normalized.
    local step_angle is 12.
    local waypoint_direction is
        (current_direction * cos(step_angle) + tangent * sin(step_angle)):normalized.
    return center + waypoint_direction * shell_radius.
}

function docking_port_label {
    parameter port, index.
    local label is index + ": " + port:title.
    if port:tag <> "" {
        set label to label + " [" + port:tag + "]".
    }
    return label + " | " + port:nodetype + " | " + port:state.
}

function docking_choose_port {
    parameter ports, prompt.
    local choice_gui is pos_gui_new(440,40).
    pos_gui_title(choice_gui,prompt,14).
    local port_labels is list().
    for port in ports { port_labels:add(docking_port_label(port,port_labels:length+1)). }
    local port_menu is pos_gui_popup(choice_gui,port_labels,410).
    local decision is "".
    local choice_buttons is pos_gui_buttons(choice_gui,"Use this port","Cancel").
    set choice_buttons["primary"]:onclick to { set decision to "use". }.
    set choice_buttons["secondary"]:onclick to { set decision to "cancel". }.
    choice_gui:show().
    until decision <> "" {
        if docking_cancelled:call() { set decision to "cancel". }
        wait 0.
    }
    local selected is choose port_menu:index if decision = "use" else -1.
    choice_gui:dispose().
    return selected.
}

// NODE_TYPE: the size of the target port the pilot selected, "" without one.
function docking_select_own_port {
    parameter node_type.
    docking_open_ports(node_type).
    if docking_ports:haskey("own") {
        if docking_port_usable(docking_ports["own"]) { return docking_ports["own"]. }
        print "The chosen docking port did not open.".
        return 0.
    }
    local ready_ports is list().
    for port in ship:dockingports {
        if docking_port_usable(port) and (node_type = "" or port:nodetype = node_type) {
            ready_ports:add(port).
        }
    }

    if ready_ports:length = 0 {
        print "No ready docking port found on this vessel.".
        print "The docking port did not open. Open it and try again.".
        return 0.
    }

    // Poseidon Block 2 has one Mk2 Clamp-O-Tron. Prefer it automatically,
    // while retaining selection support for related craft with several ports.
    local inline_matches is list().
    for port in ready_ports {
        local description is (port:name + " " + port:title + " " + port:tag):tolower.
        if description:contains("mk2") or description:contains("inline") {
            inline_matches:add(port).
        }
    }
    if inline_matches:length = 1 {
        return inline_matches[0].
    }
    if ready_ports:length = 1 {
        return ready_ports[0].
    }
    local choice is docking_choose_port(ready_ports,"Select this vessel's docking port").
    if choice < 0 { return 0. }
    return ready_ports[choice].
}

function docking_get_target_vessel {
    parameter selected_target.
    if selected_target = 0 { return 0. }
    if selected_target:istype("DockingPort") or selected_target:istype("Part") {
        return selected_target:ship.
    }
    if selected_target:istype("Vessel") {
        return selected_target.
    }
    return 0.
}

function docking_select_target_port {
    parameter target_vessel, own_port, selected_target.
    if not target_vessel:loaded or not target_vessel:unpacked {
        print "Target vessel is outside full physics range.".
        print "Move within loading range before running docking.".
        return 0.
    }
    local candidates is list().
    for port in target_vessel:dockingports {
        if (docking_port_usable(port))
            and port:targetable and port:nodetype = own_port:nodetype {
            candidates:add(port).
        }
    }
    if candidates:length = 0 {
        print "No ready, compatible target docking port found.".
        print "The target must be loaded and its port must be open.".
        return 0.
    }
    // Respect a port explicitly selected in KSP.  Previously the script could
    // silently choose another compatible port (or prompt again), which is
    // particularly confusing at short range.
    if selected_target <> 0 and selected_target:istype("DockingPort") {
        for port in candidates {
            if port = selected_target { return port. }
        }
        print "The selected target port is not ready or is incompatible.".
        return 0.
    }
    if candidates:length = 1 {
        return candidates[0].
    }
    local choice is docking_choose_port(candidates,"Select a port on " + target_vessel:name).
    if choice < 0 { return 0. }
    return candidates[choice].
}

function docking_release_controls {
    docking_zero_translation().
    set ship:control:mainthrottle to 0.
    unlock steering.
    if docking_control_gui <> 0 {
        docking_control_gui:hide().
    }
    if docking_original_control_part:ship = ship { docking_original_control_part:controlfrom(). }
    if docking_original_rcs { RCS ON. } else { RCS OFF. }
    if docking_original_sas { SAS ON. } else { SAS OFF. }
}

function docking_toggle_pause {
    set docking_paused to not docking_paused.
    if docking_pause_button <> 0 {
        set docking_pause_button:text to choose "Resume" if docking_paused else "Pause / hold".
    }
}

function docking_abort {
    set docking_result to "aborted by operator".
    set docking_running to false.
}

function docking_create_control_gui {
    // Compact corner window so the docking view stays clear.
    set docking_control_gui to pos_gui_new(280,40).
    set docking_control_gui:x to 20.
    pos_gui_title(docking_control_gui,"POS DOCKING CONTROL",16).
    local dock_buttons is pos_gui_buttons(docking_control_gui,"Pause / hold","ABORT").
    set docking_pause_button to dock_buttons["primary"].
    local abort_button is dock_buttons["secondary"].
    set docking_pause_button:onclick to docking_toggle_pause@.
    set abort_button:onclick to docking_abort@.
    docking_control_gui:show().
}

function docking_read_keys {
    if docking_cancelled:call() { docking_abort(). }
    if terminal:input:haschar {
        local key is terminal:input:getchar():tostring():toupper.
        if key = "Q" {
            set docking_result to "aborted by operator".
            set docking_running to false.
        }
        if key = "P" {
            docking_toggle_pause().
        }
    }
}

// Stop next to the other craft. The hull keeps its attitude; SAS holds it.
function docking_brake {
    docking_apply_translation(docking_target_vessel:velocity:orbit-ship:velocity:orbit).
}

// Stop, then get the port of the other craft opened. The pilot can abort all the time.
function docking_first_contact {
    RCS ON.
    wait 0.
    if not docking_has_usable_rcs() {
        set docking_result to "no enabled, fueled translation RCS is available".
        return.
    }
    docking_create_control_gui().
    docking_prepare_rcs().
    // Full physics out to the 1 km this program starts from; KSP stops at 200 m.
    set docking_physics_limits to docking_extend_physics(docking_target_vessel).
    local start_speed is (ship:velocity:orbit-docking_target_vessel:velocity:orbit):mag.
    local start_distance is docking_target_vessel:position:mag.
    SAS ON.
    // Stop before waiting for the port: an answer can take a minute and a half.
    local brake_end_ut is time:seconds+60.
    until docking_stopped() or time:seconds > brake_end_ut
        or (ship:velocity:orbit-docking_target_vessel:velocity:orbit):mag < 0.08 {
        docking_brake().
        wait 0.
    }
    flight_log_event("docking_brake","from_mps="+round(start_speed,2)+"|from_m="+round(start_distance,1)+
        "|speed="+round((ship:velocity:orbit-docking_target_vessel:velocity:orbit):mag,3)+
        "|range="+round(docking_target_vessel:position:mag,1)).
    local port_open is false.
    if docking_running {
        set port_open to docking_ask_for_port(docking_target_vessel,90,docking_brake@,docking_stopped@,
            docking_request:istype("Vessel"),docking_own_port:nodetype).
    }
    docking_zero_translation().
    if docking_stopped() { return. }
    if not port_open {
        set docking_result to "the other craft did not answer with an open port".
        return.
    }
    set docking_target_port to docking_select_target_port(docking_target_vessel,docking_own_port,
        choose docking_ports["goal"] if docking_ports:haskey("goal") else docking_selected_target).
    if docking_target_port = 0 { set docking_result to "no open port on the target". }
}

function docking_stopped {
    docking_read_keys().
    return not docking_running.
}

clearScreen.
if not docking_request:istype("Vessel") { flight_log_begin("docking"). }
print "POS Docking".
print "Select the target vessel in KSP before starting this program.".
print "Start in space within 1 km and below 5 m/s relative speed.".
print "Use the docking-control window to pause or abort.".
print "".

local docking_selected_target is 0.
local docking_physics_limits is list().
if docking_request:istype("Vessel") { set docking_selected_target to docking_request. }
else if hastarget { set docking_selected_target to target. }
set docking_target_vessel to docking_get_target_vessel(docking_selected_target).
// Everything that can refuse the docking comes before the first cover, thruster or limit is touched.
if docking_target_vessel = 0 { set docking_result to "no target vessel selected". }
else if docking_target_vessel = ship { set docking_result to "the target must be another vessel". }
else if ship:body:atm:exists and ship:altitude <= ship:body:atm:height { set docking_result to "start outside the atmosphere". }
else if docking_target_vessel:position:mag > 1000 { set docking_result to "target is farther than 1 km". }
else if (ship:velocity:orbit-docking_target_vessel:velocity:orbit):mag >= 5 { set docking_result to "relative speed is 5 m/s or greater". }
else {
    local docking_size is choose docking_selected_target:nodetype if docking_selected_target:istype("DockingPort") else "".
    if docking_ports:haskey("own") { set docking_size to docking_ports["own"]:nodetype. }
    set docking_own_port to docking_select_own_port(docking_size).
    if docking_own_port = 0 { set docking_result to "no own port is ready". }
    else {
        local pair_possible is false.
        for port in docking_target_vessel:dockingports { if port:nodetype = docking_own_port:nodetype { set pair_possible to true. } }
        if not pair_possible { set docking_result to "the target has no port of size "+docking_own_port:nodetype. }
        else { docking_first_contact(). }
    }
}
if docking_target_port = 0 { print "Docking cancelled: "+docking_result+".". }

if docking_own_port <> 0 and docking_target_port <> 0 {
    set docking_target_radius to docking_vessel_radius(docking_target_vessel).
    set docking_own_radius to docking_vessel_radius(ship).
    set docking_keepout_radius to docking_target_radius + docking_own_radius + 8.
    set docking_route_radius to docking_keepout_radius + max(15,docking_own_radius * 0.5).
    set docking_route_standoff to max(30,docking_own_radius + 15).
    local initial_route_goal is docking_target_port:nodeposition
        + docking_target_port:portfacing:vector:normalized * docking_route_standoff.
    local initial_goal_radius is
        (initial_route_goal - docking_target_vessel:position):mag.
    if initial_goal_radius < docking_route_radius + 5 {
        set docking_route_standoff to docking_route_standoff
            + docking_route_radius + 5 - initial_goal_radius.
    }
    set docking_phase to "velocity match".
    set docking_result to "running".
}

if docking_result = "running" {
    docking_own_port:controlfrom().
    if kuniverse:activevessel = ship { set target to docking_target_port. }
    SAS OFF.
    // Fixed turn between the hull and the wanted attitude, see docking_hull_frame.
    wait 0.
    local docking_hull_offset is docking_hull_frame(ship,docking_own_port,1):inverse*ship:facing.
    local docking_attitude is ship:facing.
    lock steering to docking_attitude.
    local capture_retries is 0.
    // The turn swings nose, tail and port around the centre of mass: only beyond the keep-out radius.
    local turned is false.
    local turn_best_error is 1e9.
    local turn_best_ut is time:seconds.
    local turn_with_rcs is false.

    local previous_port_delta is
        docking_target_port:nodeposition - docking_own_port:nodeposition.
    local previous_sample_time is time:seconds.
    local port_relative_velocity is
        ship:velocity:orbit - docking_target_vessel:velocity:orbit.
    local observed_phase is docking_phase.
    local best_progress_error is 999999.
    local last_progress_time is time:seconds.
    local stall_recoveries is 0.
    local capture_started is 0.

    local next_print_time is -1.

    until not docking_running {
        docking_read_keys().
        if not docking_running { break. }

        if docking_is_docked(docking_target_port) or docking_is_docked(docking_own_port) {
            set docking_result to "docked".
            set docking_running to false.
        }
        if not docking_running { break. }

        if docking_target_vessel:isdead or not docking_target_vessel:loaded
            or not docking_target_vessel:unpacked {
            set docking_result to "target vessel left full physics range".
            set docking_running to false.
        } else if not docking_port_usable(docking_own_port) and not docking_is_captured(docking_own_port) {
            set docking_result to "own docking port became " + docking_own_port:state.
            set docking_running to false.
        } else if not docking_port_usable(docking_target_port) and not docking_is_captured(docking_target_port) {
            set docking_result to "target docking port became " + docking_target_port:state.
            set docking_running to false.
        }
        if not docking_running { break. }

        local target_axis is docking_target_port:portfacing:vector:normalized.
        local target_top is docking_target_port:portfacing:topvector:normalized.
        // NODEPOSITION is the actual mating face; POSITION is only the part's
        // centre and is notably wrong for the inline Mk2 docking-port part.
        local port_delta is docking_target_port:nodeposition - docking_own_port:nodeposition.
        // Positive axial distance means Poseidon is in front of the target
        // port (the target port's facing vector points toward Poseidon).
        local axial_distance is -vdot(port_delta,target_axis).
        local lateral_error is (port_delta + target_axis * axial_distance):mag.
        local alignment_error is
            vang(docking_own_port:portfacing:vector,-target_axis).
        local sample_time is time:seconds.
        local sample_dt is sample_time - previous_sample_time.
        if sample_dt > 0.001 and sample_dt < 1 {
            // Differentiating the actual node-to-node vector includes target
            // rotation, own-vessel rotation, and translation. COM velocities
            // alone omit both ports' tangential motion.
            local measured_port_velocity is (previous_port_delta - port_delta) * (1/sample_dt).
            set port_relative_velocity to
                port_relative_velocity * 0.65 + measured_port_velocity * 0.35.
        }
        set previous_port_delta to port_delta.
        set previous_sample_time to sample_time.
        local relative_speed is port_relative_velocity:mag.
        local closing_speed is -vdot(port_relative_velocity,target_axis).
        local lateral_speed is
            (port_relative_velocity+target_axis*closing_speed):mag.

        // Magnetic capture is a KSP-controlled transition. Fighting it with
        // translation inputs is a common cause of bounce-offs.
        local capture_active is docking_is_captured(docking_own_port)
            or docking_is_captured(docking_target_port).
        if capture_active and capture_started = 0 {
            set capture_started to time:seconds.
            set docking_phase to "magnetic capture".
        }
        if not capture_active and capture_started > 0 {
            set capture_started to 0.
            set docking_phase to "approach gate".
            set docking_status_detail to "capture released; retrying gently".
        }
        // The magnets hold without closing the last centimetres: back out and
        // come in again, the ports let go beyond half a metre.
        if docking_phase = "magnetic capture" and time:seconds - capture_started > 30 {
            set capture_retries to capture_retries + 1.
            if capture_retries > 3 {
                set docking_result to "magnetic capture did not complete".
                set docking_running to false.
            } else {
                set docking_phase to "approach gate".
                set docking_status_detail to "capture incomplete; backing out".
            }
        }
        if not docking_running { break. }

        // A drift out of the final corridor is recoverable. Backing out to the
        // gate is safer and much more useful than dropping all control at once.
        if docking_phase = "final" and not capture_active
            and (axial_distance < 0.15 or lateral_error > 0.75
                or alignment_error > 4 or closing_speed > 0.35) {
            set docking_phase to "approach gate".
            set docking_status_detail to "final corridor lost; returning to gate".
        }

        // Both docking-port faces must oppose each other, with the hulls
        // pointing away from each other. CONTROLFROM makes the RCS translation
        // axes relative to Poseidon's port. The attitude is held through the
        // capture too: the magnets pull far from the centre of mass.
        local wanted_attitude is docking_hull_frame(docking_target_vessel,docking_target_port,-1)*docking_hull_offset.
        if docking_phase = "turn" { set turned to true. }
        if turned and docking_phase <> "velocity match" { set docking_attitude to wanted_attitude. }
        local attitude_error is max(vang(ship:facing:vector,wanted_attitude:vector),
            vang(ship:facing:topvector,wanted_attitude:topvector)).
        // The turn swings the port about the centre of mass. Reaction wheels do
        // it; the thrusters would only chase the port.
        local turning is docking_phase = "turn".
        if not turning { set turn_best_error to 1e9. }
        else if attitude_error < max(2,turn_best_error-0.5) {
            set turn_best_error to attitude_error.
            set turn_best_ut to sample_time.
        } else if not turn_with_rcs and sample_time-turn_best_ut > 20 {
            set turn_with_rcs to true.
            flight_log_event("docking_turn_rcs","wheels too weak|error_deg="+round(attitude_error,1)+
                "|rate="+round(ship:angularvel:mag,4)).
        }
        local wheels_only is turning and not turn_with_rcs.
        if RCS = wheels_only { if wheels_only { RCS OFF. } else { RCS ON. } }

        local target_center is docking_target_vessel:position.
        local own_position is docking_own_port:nodeposition.
        local center_offset is own_position - target_center.
        local center_distance is center_offset:mag.
        local route_goal is
            docking_target_port:nodeposition + target_axis * docking_route_standoff.
        local aim_point is own_position.
        local max_closure is 0.8.
        local position_gain is 0.08.
        local progress_error is 0.

        if docking_phase = "magnetic capture" {
            set aim_point to own_position.
            set max_closure to 0.
            set progress_error to port_delta:mag.
        } else if docking_phase = "velocity match" {
            // First remove the inherited relative velocity. Holding the current
            // position here avoids adding a large translation demand while RCS
            // is still cancelling as much as 5 m/s.
            set aim_point to own_position.
            set max_closure to 1.25.
            // The craft may still be turning: match the centres of mass.
            set port_relative_velocity to ship:velocity:orbit - docking_target_vessel:velocity:orbit.
            set progress_error to port_relative_velocity:mag.
            if port_relative_velocity:mag < 0.05 {
                set docking_phase to choose "turn" if turned or target_center:mag >= docking_keepout_radius else "clear target".
            }
        } else if docking_phase = "turn" {
            set max_closure to 0.
            set progress_error to attitude_error*0.1.
            if attitude_error < 2 and ship:angularvel:mag < 0.01 {
                // Do not send an already aligned vessel on a hazardous and
                // unnecessary trip around the keep-out shell.
                if axial_distance > 2
                    and lateral_error < 4 {
                    set docking_phase to choose "approach gate"
                        if axial_distance < 12 and lateral_error < 1 and alignment_error < 3
                        else "stand-off".
                } else {
                    set docking_phase to choose "clear target"
                        if center_distance < docking_route_radius - 2
                        else "route around".
                }
            }
        } else if docking_phase = "clear target" and not turned {
            // Straight away from the other craft in the attitude at the start.
            local missing is docking_keepout_radius+3-target_center:mag.
            set aim_point to own_position-target_center:normalized*missing.
            set max_closure to 0.8.
            set progress_error to max(0,missing).
            if target_center:mag >= docking_keepout_radius+1 { set docking_phase to "velocity match". }
        } else if docking_phase = "clear target" {
            // Move radially away before going around; this prevents a route
            // chord from passing through the target or clipping its appendages.
            local escape_direction is center_offset.
            if escape_direction:mag < 0.1 { set escape_direction to target_top. }
            set aim_point to target_center + escape_direction:normalized * docking_route_radius.
            set max_closure to 0.8.
            set progress_error to max(0,docking_route_radius - center_distance).
            if center_distance >= docking_route_radius - 2 and relative_speed < 0.5 {
                set docking_phase to "route around".
            }
        } else if docking_phase = "route around" {
            set aim_point to docking_shell_waypoint(
                target_center,own_position,route_goal,docking_route_radius,target_top
            ).
            set max_closure to 1.2.
            set progress_error to (own_position - route_goal):mag.
            if (own_position - route_goal):mag < 4 and relative_speed < 0.5 {
                set docking_phase to "stand-off".
            }
        } else if docking_phase = "stand-off" {
            set aim_point to docking_target_port:nodeposition + target_axis * 25.
            set max_closure to 0.8.
            set position_gain to 0.1.
            set progress_error to (aim_point - own_position):mag.
            if lateral_error < 1.5 and abs(axial_distance - 25) < 2
                and relative_speed < 0.5 and alignment_error < 3 {
                set docking_phase to "approach gate".
            }
        } else if docking_phase = "approach gate" {
            set aim_point to docking_target_port:nodeposition + target_axis * 7.
            set max_closure to 0.3.
            set position_gain to 0.12.
            set progress_error to (aim_point - own_position):mag.
            if lateral_error < 0.35 and abs(axial_distance - 7) < 0.8
                and relative_speed < 0.08 and lateral_speed < 0.015 and alignment_error < 1
                and lateral_error < 0.15 {
                set docking_phase to "final".
            }
        } else {
            set aim_point to docking_target_port:nodeposition.
            set max_closure to min(0.12,max(0.04,axial_distance * 0.035)).
            set position_gain to 0.14.
            set progress_error to port_delta:mag.
        }

        if docking_phase <> observed_phase {
            if docking_phase = "final" {
                set docking_status_detail to "tracking final approach".
            }
            set observed_phase to docking_phase.
            set best_progress_error to 999999.
            set last_progress_time to time:seconds.
        } else if progress_error < best_progress_error - 0.02 {
            set best_progress_error to progress_error.
            set last_progress_time to time:seconds.
        }
        if docking_paused { set last_progress_time to time:seconds. }

        if capture_active and docking_phase = "magnetic capture" {
            docking_zero_translation().
        } else if turning {
            docking_zero_translation().
        } else if docking_paused {
            docking_apply_translation(-port_relative_velocity,2,0.35).
        } else {
            local position_error is aim_point - docking_own_port:nodeposition.
            local desired_port_velocity is position_error * position_gain.

            // Limit commanded speed independently of controller gain.
            if desired_port_velocity:mag > max_closure {
                set desired_port_velocity to desired_port_velocity:normalized * max_closure.
            }
            if docking_phase = "final" {
                local final_command is docking_final_command(
                    port_delta,target_axis,port_relative_velocity,alignment_error).
                set desired_port_velocity to final_command["velocity"].
                set docking_status_detail to choose "tracking final approach"
                    if final_command["closure_allowed"] else "holding closure; correcting lateral drift".
            }
            docking_apply_translation(desired_port_velocity - port_relative_velocity).
        }

        // One automatic reset handles transient oscillation or a bad initial
        // velocity estimate. A second 45-second stall indicates unavailable
        // translation authority or geometry the autopilot cannot safely solve.
        if not docking_paused and docking_phase <> "magnetic capture"
            and time:seconds - last_progress_time > (choose 120 if turning else 45) {
            if stall_recoveries = 0 {
                set stall_recoveries to 1.
                set docking_phase to choose "approach gate"
                    if axial_distance > 0.15 and lateral_error < 2
                    else "velocity match".
                set observed_phase to "reset pending".
                set docking_status_detail to "progress stalled; resetting approach".
            } else {
                set docking_result to choose "out of monopropellant ("+round(ship:monopropellant,1)+" units left)"
                    if ship:monopropellant < 8
                    else "no docking progress; check RCS authority and obstructions".
                set docking_running to false.
            }
        }

        // The text only informs the pilot: five times a second is enough,
        // plus once with the last status when the program ends.
        if sample_time >= next_print_time or not docking_running {
            set next_print_time to sample_time + 0.2.
            local pause_text is choose " (PAUSED)" if docking_paused else "          ".
            print ("Phase: " + docking_phase + pause_text):padright(52) at(0,7).
            print ("Port distance: " + round(port_delta:mag,2) + " m"):padright(52) at(0,8).
            print ("Axial / lateral: " + round(axial_distance,2) + " / " + round(lateral_error,2) + " m"):padright(52) at(0,9).
            print ("Relative speed: " + round(relative_speed,3) + " m/s"):padright(52) at(0,10).
            print ("Target clearance: " + round(center_distance - docking_keepout_radius,1) + " m"):padright(52) at(0,11).
            print ("Port face angle: " + round(alignment_error,2) + " deg"):padright(52) at(0,12).
            print ("Status: " + docking_status_detail):padright(60) at(0,13).
            print "Use docking-control window | terminal P/Q also work" at(0,14).
        }
        // Keep the observer's established 13-argument interface compatible
        // with a logger already cached by RUNONCEPATH on this processor.
        set docking_log_state["requested_translation"] to docking_translation_request.
        flight_log_docking_observe(docking_log_state,docking_phase,docking_paused,capture_active,
            axial_distance,lateral_error,alignment_error,relative_speed,closing_speed,lateral_speed,
            docking_own_port:state,docking_target_port:state,docking_status_detail).

        if port_delta:mag > 2000 {
            set docking_result to "target moved outside safe physics range".
            set docking_running to false.
        }
        wait 0.
    }
}

docking_release_controls().
docking_restore_physics(docking_physics_limits).
set POS_DOCKING_RESULT to docking_result.
flight_log_event("docking_end","result="+docking_result+"|phase="+docking_phase+
    "|rcs_configuration=unchanged").
print ("Docking program ended: " + docking_result):padright(70) at(0,15).
