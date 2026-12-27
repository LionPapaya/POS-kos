// Pure terminal-control decisions. Live steering, engines, gear and events
// remain in the mission executive; this module is also exercised by tests.
function pdi_terminal_command {
    parameter offset, surface_velocity, terminal_up, clearance, gravity, available, terminal_config.
    local horizontal_velocity is surface_velocity-terminal_up*vdot(surface_velocity,terminal_up).
    local horizontal_offset is offset-terminal_up*vdot(offset,terminal_up).
    local terminal_distance is horizontal_offset:mag.
    local speed is horizontal_velocity:mag.
    local vertical_speed is vdot(surface_velocity,terminal_up).
    local vertical_budget is max(0,available-gravity).
    // Target speeds must use the same lateral authority that the final tilt
    // limiter can actually deliver.  Otherwise low-gravity bodies plan a
    // braking distance for 2 m/s^2 while a 25-degree command supplies only a
    // small fraction of that acceleration.
    local lateral_limit is min(terminal_config["maximum_lateral_acceleration"],sqrt(max(0,available^2-gravity^2))*0.8).
    set lateral_limit to min(lateral_limit,max(0.01,gravity*tan(terminal_config["maximum_terminal_tilt"]))).
    // The thrust turns with the nose. A law that asks for a new direction faster than that swings to and
    // fro over the pad: 48 m either way until the ground in flight 830, 11 m/s sideways offline on the Mun.
    // So the loop is only as quick as the turn allows for this distance and speed.
    local tilt_rate is gravity*terminal_config["terminal_turn_rate"]*constant:degtorad.
    local response is pdi_clamp(terminal_config["terminal_response_share"]*
        min((tilt_rate/max(1,terminal_distance))^(1/3),sqrt(tilt_rate/max(0.2,speed))),0.02,terminal_config["fastest_terminal_response"]).
    local target_horizontal_velocity is V(0,0,0).
    if terminal_distance > 0.3 {
        local target_speed is min(terminal_config["maximum_translation_speed"],sqrt(2*lateral_limit*terminal_distance)*0.6).
        // Linear capture close to the target avoids a discontinuous 1 m/s
        // velocity command at the deadband while trying to commit pitch-over.
        set target_speed to min(target_speed,terminal_distance*response*0.5).
        set target_horizontal_velocity to horizontal_offset:normalized*target_speed.
    }
    local lateral is pdi_limit((target_horizontal_velocity-horizontal_velocity)*min(terminal_config["terminal_velocity_gain"],2*response),lateral_limit).
    local captured is terminal_distance <= terminal_config["capture_distance"] and speed <= terminal_config["capture_speed"].
    local desired_vs is 0.
    local hold_height is 0.
    // 500 m at 3 m/s cost 90 m/s on Minmus and would cost 290 m/s on the Mun: sink faster while high.
    // Not with a drift: thrust against the sink is also what the tilt turns sideways.
    local fastest_descent is pdi_clamp(clearance*terminal_config["terminal_descent_rate"]*pdi_clamp((5-speed)/3,0,1),
        terminal_config["maximum_terminal_descent_speed"],terminal_config["fastest_terminal_descent_speed"]).
    if captured {
        set desired_vs to -min(fastest_descent,max(0.12,sqrt(max(0,clearance)*0.12))).
    }else{
        // capture_height is a ceiling for the lateral-braking hold, not a
        // hard altitude floor.  Flight 63 reached the floor with residual
        // translation error and then consumed its reserve hovering there.
        // Let the hold height contract with the remaining lateral energy so
        // the vehicle keeps descending while it completes that translation.
        set hold_height to min(terminal_config["capture_height"],min(terminal_config["handover_altitude"],terminal_distance*0.4+speed^2/max(0.1,2*lateral_limit))).
        // Terminal translation may arrest descent to shed genuinely large
        // lateral energy, but it must never climb to regain the hold height.
        set desired_vs to pdi_clamp((hold_height-clearance)*0.25,-fastest_descent,0).
    }
    if speed > terminal_config["contact_drift"] and clearance < 2*terminal_config["drift_clearance"] and vertical_budget > 0.1 {
        // Touching the ground at this drift turns the craft over (flight 866, 18 m/s): lose the drift first.
        set desired_vs to pdi_clamp((terminal_config["drift_clearance"]-clearance)*0.25,0,3).
    }else if clearance <= terminal_config["final_descent_clearance"] {
        // In the final descent envelope, prefer a controlled touchdown over
        // an extended hover to remove lateral error.  The executive waits
        // until the separate ground-commit envelope before it cuts thrust.
        set desired_vs to -terminal_config["ground_commit_descent_speed"].
    } else {
        // Never demand a descent that consumes the remaining vertical
        // stopping reserve. This gate uses vertical speed and local gravity.
        local safe_descent is sqrt(max(0,2*vertical_budget*max(0,clearance-1)))*0.6.
        set desired_vs to max(desired_vs,-max(0.12,safe_descent)).
    }
    local vertical is gravity+(desired_vs-vertical_speed)*0.9.
    local requested is terminal_up*max(0,vertical)+lateral.
    local achieved is pdi_vertical_priority(terminal_up,requested,available,terminal_config["maximum_terminal_tilt"]).
    return lex("acceleration",achieved,"desired_vs",desired_vs,"distance",terminal_distance,"horizontal_speed",speed,
        "captured",captured,"saturated",requested:mag > available or (achieved-requested):mag > 0.01,
        "vertical_margin",available-gravity,"hold_height",hold_height,
        "descent_committed",not captured and desired_vs < -0.12).
}

// Emergency braking in two steps. "brake": level off, then spend what is left
// of the thrust on the drift. "descend": straight down to the height at which
// the vertical landing takes over. CARRIED_GRAVITY is the weight without the
// part that the orbital speed carries; adding the full weight at that speed, or
// while the craft goes up, made it climb for ever (flight 704).
function pdi_emergency_command {
    parameter surface_up, surface_velocity, carried_gravity, gravity, available, clearance, turn_rate, terminal_config.
    local vertical_speed is vdot(surface_velocity,surface_up).
    local drift is surface_velocity-surface_up*vertical_speed.
    local descending is drift:mag < terminal_config["emergency_descent_drift"].
    local floor_height is terminal_config["guidance_fallback_margin"].
    local desired_vs is 0.
    if descending {
        // Only a part of the vertical reserve, so the sink can always be stopped
        // above the floor. It starts gently while there is still drift.
        local free_height is max(0,clearance-floor_height).
        local stoppable is sqrt(2*terminal_config["emergency_reserve_share"]*max(0,available-gravity)*free_height).
        set desired_vs to -min(terminal_config["emergency_maximum_sink"],stoppable)*
            pdi_clamp((terminal_config["emergency_descent_drift"]-drift:mag)/
                (terminal_config["emergency_descent_drift"]-terminal_config["emergency_handover_drift"]),0,1).
    }else{
        // Ground that rises below a fast craft: climb back to the floor, not above it.
        set desired_vs to pdi_clamp((floor_height-clearance)*0.1,0,terminal_config["emergency_maximum_climb"]).
    }
    local vertical is pdi_clamp(carried_gravity+(desired_vs-vertical_speed)*0.8,0,available).
    local lateral_budget is sqrt(max(0,available^2-vertical^2)).
    local mode is "brake".
    if descending {
        set mode to "descend".
        set lateral_budget to min(lateral_budget,vertical*tan(terminal_config["emergency_maximum_tilt"])).
        // The nose still brakes while it turns back to the vertical. Lean no
        // further than that, or the craft swings to and fro over the ground.
        set lateral_budget to min(lateral_budget,sqrt(2*drift:mag*vertical*turn_rate*constant:degtorad)).
    }
    return lex("acceleration",surface_up*vertical+pdi_limit(drift*(-0.25),lateral_budget),
        "vertical",vertical,"desired_vs",desired_vs,"mode",mode).
}

// Emergency thrust while the nose is still turning. Any attitude that pushes
// up and along the command helps; one that pushes down or away costs height.
// A nose above the commanded direction must not push up harder than commanded:
// that is what starts a climb.
function pdi_emergency_throttle {
    parameter emergency, available, facing_vector, surface_up, terminal_config.
    local command_vector is emergency["acceleration"].
    if command_vector:mag < 0.0001 or available < 0.0001 { return 0. }
    local error is vang(facing_vector,command_vector).
    local nose_up is vdot(facing_vector,surface_up).
    // On the commanded direction the nose may lie a little below the horizon:
    // fast and level, that is where the braking direction is.
    if nose_up <= 0 and error > terminal_config["emergency_aligned_error"] { return 0. }
    // More than half up, the nose can carry the craft whatever its heading. A
    // hard cut here switched the engines on and off while the nose came round.
    if nose_up < 0.5 and error >= terminal_config["terminal_alignment_thrust_cutoff"] { return 0. }
    local wanted is pdi_clamp(command_vector:mag/available,0,1).
    if nose_up <= 0 { return wanted. }
    local limited is min(wanted,emergency["vertical"]/(nose_up*available)).
    local aligned is pdi_clamp(2-error/terminal_config["emergency_aligned_error"],0,1).
    return pdi_clamp(limited+(wanted-limited)*aligned,0,1).
}

// Way the craft needs to stop this drift (m), with half of the tilt of the vertical landing.
function pdi_drift_stop {
    parameter drift_speed, gravity, terminal_config.
    return min(400,drift_speed^2/max(0.02,gravity*tan(terminal_config["maximum_terminal_tilt"]))).
}

// Drift (m/s) at which the vertical landing may take over. In weak gravity the tilt that loses a drift is also
// weak: over Gilly 2 m/s took five minutes of hovering (flight 873), over Minmus a minute. The braking burn loses
// it in a second, so it goes on there, unless the drift grows again or the arrival is long overdue. The nose lags
// behind the law, so at the planned arrival itself about 2 m/s are left.
function pdi_handover_drift {
    parameter gravity, drift, least_drift, seconds_left, terminal_config.
    local limit is terminal_config["handover_horizontal_speed"].
    if drift > least_drift+0.02 or seconds_left < -8 { return limit. }
    return limit*min(1,sqrt(gravity/terminal_config["handover_drift_gravity"])).
}

// The vertical landing after the emergency sinks slowly, so it starts low.
function pdi_emergency_handover {
    parameter clearance, horizontal_speed, vertical_speed, terminal_config.
    return horizontal_speed < terminal_config["emergency_handover_drift"] and abs(vertical_speed) < 10 and
        clearance <= terminal_config["handover_altitude"]+terminal_config["handover_altitude_margin"].
}

// Planned ignition has passed and the nose is not on the burn yet. Waiting is
// free only while a turn to the emergency attitude without thrust, and then a
// full vertical stop, still fit in the clearance below.
function pdi_ignition_wait_gate {
    parameter clearance, vertical_speed, sink_acceleration, vertical_reserve, turn_seconds, terminal_config.
    local turn_s is max(0,turn_seconds).
    local end_sink is max(0,sink_acceleration*turn_s-vertical_speed).
    local turn_loss is max(0,(0.5*sink_acceleration*turn_s-vertical_speed)*turn_s).
    local stopping_height is end_sink^2/max(0.02,2*vertical_reserve).
    local needed_height is turn_loss+stopping_height+terminal_config["guidance_fallback_margin"].
    return lex("divert",end_sink > 0 and clearance <= needed_height,"margin",clearance-needed_height,
        "turn_loss",turn_loss,"stopping_height",stopping_height).
}

function pdi_flip_gate {
    parameter clearance, horizontal_speed, vertical_speed, terminal_distance, upright_error, angular_rate, landed, terminal_config.
    // Once this gate is accepted, the executive latches engine cutoff.
    // No powered arrest or automatic re-ignition is permitted after pitch-over.
    return (landed or clearance <= terminal_config["flip_clearance"]) and
        horizontal_speed <= terminal_config["flip_horizontal_speed"] and
        abs(vertical_speed) <= terminal_config["flip_vertical_speed"] and
        terminal_distance <= terminal_config["capture_distance"] and
        upright_error <= terminal_config["flip_upright_error"] and angular_rate < 2.
}

function pdi_ground_commit_gate {
    parameter clearance, horizontal_speed, vertical_speed, terminal_distance, angular_rate, terminal_config.
    // The tail is on the ground: whatever the craft does, more thrust makes it worse. Flight 838 touched while
    // turning at more than the limit below, never committed and fell onto its wheels with the engines armed.
    if clearance <= terminal_config["contact_clearance"] { return true. }
    // Relax upright/position capture at the last metres: pitch-over is the
    // next phase, while speed and rotation limits still protect touchdown.
    return clearance <= terminal_config["ground_commit_clearance"] and
        vertical_speed <= -terminal_config["ground_commit_min_vertical_speed"] and
        vertical_speed >= -terminal_config["ground_commit_max_vertical_speed"] and
        horizontal_speed <= terminal_config["ground_commit_max_horizontal_speed"] and
        terminal_distance <= terminal_config["ground_commit_max_distance"] and
        angular_rate < terminal_config["ground_commit_max_angular_rate"].
}

function pdi_terminal_aligned_throttle {
    parameter requested_throttle, alignment_error, terminal_config.
    // A translational command can reverse faster than the vehicle can turn.
    // Taper thrust through the useful projection hemisphere, and cut it once
    // the current attitude would accelerate opposite the requested vector.
    local full_error is terminal_config["terminal_alignment_full_thrust"].
    local cutoff_error is terminal_config["terminal_alignment_thrust_cutoff"].
    local alignment_factor is pdi_clamp((cutoff_error-alignment_error)/max(0.1,cutoff_error-full_error),0,1).
    return pdi_clamp(requested_throttle,0,1)*alignment_factor.
}
