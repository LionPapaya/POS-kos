// Glide energy management for the TEAM interface to the landing gate.
//
// The approach follows the Shuttle TAEM lineage used by OPS3 and KALS: the
// aircraft glides, the speedbrake absorbs energy continuously, and the route
// is lengthened (S-turn, longer downwind) or shortened (straight-in) so the
// airbrake stays near the middle of its authority. Engines are an emergency
// lever only, used when even the shortest route cannot be glided.
//
// Everything here except the airbrake actuator at the end is pure
// arithmetic on its parameters, so the offline tests execute these exact
// functions. Energies are energy heights in metres above the runway
// (h + V^2/2g); losses are energy-height metres per ground metre flown.
//
// The tables in TerminalRoute:GlideEnergy come from flights with normal lift
// (docs/design/team-glide-energy.md). They are a planning model only; the
// loss scale learned in flight corrects them, and the route and airbrake are
// re-evaluated every update, so the plan is closed-loop.

// Piecewise-linear interpolation, clamped at both ends. xs must increase.
function glide_lerp {
    parameter xs, ys, x.
    if x <= xs[0] { return ys[0]. }
    local last is xs:length-1.
    if x >= xs[last] { return ys[last]. }
    // Skip whole blocks of five first; the finer walk then ends within one.
    local index is 1.
    until index+4 > last or xs[index+4] >= x { set index to index+5. }
    until index >= last or xs[index] >= x { set index to index+1. }
    local lower_x is xs[index-1].
    local span is xs[index]-lower_x.
    local upper_y is ys[index].
    if span <= 0 { return upper_y. }
    local lower_y is ys[index-1].
    return lower_y+(upper_y-lower_y)*(x-lower_x)/span.
}

// Locate x on an increasing grid once, then read any column of the same
// table at that position. Several columns share one search.
function glide_grid_find {
    parameter xs, x.
    if x <= xs[0] { return lex("index",1,"weight",0). }
    local last is xs:length-1.
    if x >= xs[last] { return lex("index",last,"weight",1). }
    local index is 1.
    until index+4 > last or xs[index+4] >= x { set index to index+5. }
    until xs[index] >= x { set index to index+1. }
    local lower_x is xs[index-1].
    return lex("index",index,"weight",(x-lower_x)/max(0.000001,xs[index]-lower_x)).
}

function glide_grid_at {
    parameter ys, position.
    local index is position["index"].
    local lower_y is ys[index-1].
    return lower_y+(ys[index]-lower_y)*position["weight"].
}

// Inverse of an increasing table: the x at which ys reaches y.
function glide_inverse_lerp {
    parameter xs, ys, y.
    return glide_lerp(ys,xs,y).
}

// Poseidon's lift and drag at this Mach number, as areas in m^2 (kN per kPa):
//   lift area = lift_base+lift_slope*AoA
//   drag area = drag_base+drag_aoa*AoA^2+brake_fraction*brake_area
function glide_polar_at {
    parameter mach_number, glide_config.
    local position is glide_grid_find(glide_config["polar_mach"],mach_number).
    return lex("drag_base",glide_grid_at(glide_config["polar_drag_base"],position),
        "drag_aoa",glide_grid_at(glide_config["polar_drag_aoa"],position),
        "lift_base",glide_grid_at(glide_config["polar_lift_base"],position),
        "lift_slope",glide_grid_at(glide_config["polar_lift_slope"],position),
        "brake_area",glide_grid_at(glide_config["brake_drag_area"],position)).
}

// Energy-height loss per metre of flight path at the AoA being flown.
function glide_polar_loss {
    parameter polar, angle_of_attack, brake_fraction, dynamic_pressure_kpa, mass_tonnes, gravity_value.
    return (polar["drag_base"]+polar["drag_aoa"]*angle_of_attack^2+brake_fraction*polar["brake_area"])*
        max(0,dynamic_pressure_kpa)/max(1,mass_tonnes*gravity_value).
}

// AoA whose lift carries the weight at this dynamic pressure. The lift curve
// flattens near 14 degrees, so the result stops below that.
function glide_level_aoa {
    parameter polar, dynamic_pressure_kpa, mass_tonnes, gravity_value, glide_config.
    local lift_area is mass_tonnes*gravity_value/max(0.1,dynamic_pressure_kpa).
    return max(glide_config["level_aoa_min"],min(glide_config["level_aoa_max"],
        (lift_area-polar["lift_base"])/max(0.1,polar["lift_slope"]))).
}

// Airspeed at which this AoA carries the weight, at the present density.
function glide_speed_for_aoa {
    parameter polar, angle_of_attack, airspeed_now, dynamic_pressure_kpa, mass_tonnes, gravity_value.
    local lift_area is max(1,polar["lift_base"]+polar["lift_slope"]*angle_of_attack).
    return airspeed_now*sqrt(mass_tonnes*gravity_value/lift_area/max(0.1,dynamic_pressure_kpa)).
}

// Speeds the glide protects. The fixed values hold near the ground; higher
// up the same AoA needs more airspeed, so each rises with altitude and mass.
function glide_protected_speeds {
    parameter polar, airspeed_now, dynamic_pressure_kpa, mass_tonnes, gravity_value, glide_config.
    if dynamic_pressure_kpa < 0.5 {
        return lex("guard",glide_config["guard_speed"],"final_guard",glide_config["final_guard_speed"],
            "brake_minimum",glide_config["brake_minimum_speed"],"thrust_floor",glide_config["thrust_floor_speed"]).
    }
    local speed_limit is glide_config["guard_speed_maximum"].
    local guard_speed is max(glide_config["guard_speed"],min(speed_limit,
        glide_speed_for_aoa(polar,glide_config["guard_speed_aoa"],airspeed_now,
            dynamic_pressure_kpa,mass_tonnes,gravity_value))).
    local floor_speed is max(glide_config["thrust_floor_speed"],min(speed_limit,
        glide_speed_for_aoa(polar,glide_config["thrust_floor_aoa"],airspeed_now,
            dynamic_pressure_kpa,mass_tonnes,gravity_value))).
    local rise is guard_speed-glide_config["guard_speed"].
    return lex("guard",guard_speed,"final_guard",glide_config["final_guard_speed"]+rise,
        "brake_minimum",glide_config["brake_minimum_speed"]+rise,"thrust_floor",floor_speed).
}

// Sink that keeps the speed from falling: the glide's own loss, blended in
// over the last metres per second above the guard speed, plus a dive in
// proportion to the deficit. Without the loss term the guard settled at the
// sink of an ordinary glide and never recovered the speed: flight 601 stayed
// at 121 m/s for 12 km with 138 commanded.
function glide_guard_sink {
    parameter airspeed_now, guard_speed, predicted_loss, ground_speed, glide_config.
    local blend is max(0,min(1,1+(guard_speed-airspeed_now)/glide_config["guard_blend"])).
    return blend*max(0,predicted_loss)*max(0,ground_speed)+
        glide_config["guard_gain"]*max(0,guard_speed-airspeed_now).
}

// Full-deploy airbrake drag area at this Mach number, in m^2.
function glide_brake_drag_area {
    parameter mach_number, glide_config.
    return glide_lerp(glide_config["polar_mach"],glide_config["brake_drag_area"],mach_number).
}

// Extra energy-height loss per ground metre with the airbrakes fully open:
// D/(m g) with D = q * dCdS. Dynamic pressure in kPa, mass in tonnes.
function glide_brake_authority {
    parameter dynamic_pressure_kpa, mach_number, mass_tonnes, gravity_value, glide_config.
    return max(0,dynamic_pressure_kpa)*glide_brake_drag_area(mach_number,glide_config)/
        max(1,mass_tonnes*gravity_value).
}

// Clean (airbrake-closed) loss per ground metre on Poseidon's natural glide
// at this energy, as flown in TEAM.
function glide_clean_loss {
    parameter energy_height, glide_config.
    return glide_lerp(glide_config["energy_grid"],glide_config["clean_loss"],energy_height).
}

// Planning brake authority at this energy, from the natural dynamic
// pressure and Mach number that Poseidon flies with that much energy.
function glide_planning_authority {
    parameter energy_height, mass_tonnes, gravity_value, glide_config.
    local grid is glide_config["energy_grid"].
    return glide_brake_authority(glide_lerp(grid,glide_config["natural_q"],energy_height),
        glide_lerp(grid,glide_config["natural_mach"],energy_height),mass_tonnes,gravity_value,glide_config).
}

// Cumulative glide range from zero energy up to each grid energy, for a
// clean glide, the nominal airbrake fraction and full airbrake, at loss
// scale 1. A learned loss scale multiplies every loss and so divides every
// range exactly; it is applied at lookup, so the table is rebuilt only when
// the mass changes. Trapezoidal integration of dE/loss on the energy grid.
function glide_range_table {
    parameter mass_tonnes, gravity_value, glide_config.
    local grid is glide_config["energy_grid"].
    local nominal_fraction is glide_config["nominal_fraction"].
    local clean_range is list(0).
    local nominal_range is list(0).
    local full_range is list(0).
    local previous_clean is 0.
    local previous_nominal is 0.
    local previous_full is 0.
    local index is 0.
    until index >= grid:length {
        local energy is grid[index].
        local clean is max(0.02,glide_clean_loss(energy,glide_config)).
        local authority is glide_planning_authority(energy,mass_tonnes,gravity_value,glide_config).
        local inverse_clean is 1/clean.
        local inverse_nominal is 1/(clean+nominal_fraction*authority).
        local inverse_full is 1/(clean+authority).
        if index > 0 {
            local step is grid[index]-grid[index-1].
            clean_range:add(clean_range[index-1]+step*(inverse_clean+previous_clean)/2).
            nominal_range:add(nominal_range[index-1]+step*(inverse_nominal+previous_nominal)/2).
            full_range:add(full_range[index-1]+step*(inverse_full+previous_full)/2).
        }
        set previous_clean to inverse_clean.
        set previous_nominal to inverse_nominal.
        set previous_full to inverse_full.
        set index to index+1.
    }
    return lex("energy",grid,"clean",clean_range,"nominal",nominal_range,"full",full_range,
        "mass",mass_tonnes).
}

// Ground distance each airbrake setting can glide while the energy falls
// from available_energy to target_energy.
function glide_available_ranges {
    parameter range_table, available_energy, target_energy, loss_scale.
    local grid is range_table["energy"].
    local top is glide_grid_find(grid,max(available_energy,target_energy)).
    local bottom is glide_grid_find(grid,target_energy).
    local scale is max(0.1,loss_scale).
    local base_nominal is glide_grid_at(range_table["nominal"],bottom).
    local base_full is glide_grid_at(range_table["full"],bottom).
    return lex(
        "clean",(glide_grid_at(range_table["clean"],top)-glide_grid_at(range_table["clean"],bottom))/scale,
        "nominal",(glide_grid_at(range_table["nominal"],top)-base_nominal)/scale,
        "full",(glide_grid_at(range_table["full"],top)-base_full)/scale,
        "base_nominal",base_nominal,"base_full",base_full).
}

// The energy at which a column of the range table can exactly glide the
// route distance down to the target energy, from that column's range at
// the target energy.
function glide_line_energy {
    parameter range_table, column, base_range, route_distance, loss_scale.
    local column_range is range_table[column].
    local position is glide_grid_find(column_range,base_range+max(0,route_distance)*max(0.1,loss_scale)).
    return glide_grid_at(range_table["energy"],position).
}

// Classify the energy state and compute the airbrake fraction that makes
// the remaining route length match the glide range. Range falls
// monotonically as the fraction rises, so a piecewise-linear interpolation
// through the clean, nominal and full points is safe in every case.
function glide_energy_state {
    parameter range_table, available_energy, target_energy, route_distance, loss_scale, glide_config.
    local ranges is glide_available_ranges(range_table,available_energy,target_energy,loss_scale).
    local range_clean is ranges["clean"].
    local range_nominal is ranges["nominal"].
    local range_full is ranges["full"].
    local nominal_fraction is glide_config["nominal_fraction"].
    local distance is max(0,route_distance).
    local fraction is 1.
    if distance >= range_clean {
        set fraction to 0.
    } else if distance >= range_nominal {
        set fraction to nominal_fraction*(range_clean-distance)/max(1,range_clean-range_nominal).
    } else if distance >= range_full {
        set fraction to nominal_fraction+(1-nominal_fraction)*(range_nominal-distance)/
            max(1,range_nominal-range_full).
    }
    local reserve is max(glide_config["glide_reserve_min"],range_clean*glide_config["glide_reserve_fraction"]).
    local energy_class is "nominal".
    if distance > range_clean-reserve { set energy_class to "low". }
    else if distance < range_full { set energy_class to "over". }
    else if fraction >= glide_config["high_fraction"] { set energy_class to "high". }
    local nominal_energy is glide_line_energy(range_table,"nominal",ranges["base_nominal"],distance,loss_scale).
    local full_energy is glide_line_energy(range_table,"full",ranges["base_full"],distance,loss_scale).
    return lex("fraction",max(0,min(1,fraction)),"class",energy_class,
        "range_clean",range_clean,"range_nominal",range_nominal,"range_full",range_full,
        "range_reserve",reserve,"route_distance",distance,
        "nominal_energy",nominal_energy,"nominal_error",available_energy-nominal_energy,
        "excess_energy",max(0,available_energy-full_energy)).
}

// Approach speed band as a proportional airbrake: closed at the release
// speed, fully open at the engage speed plus the overspeed margin.
function glide_speed_brake_fraction {
    parameter measured_speed, release_speed, full_speed.
    if full_speed <= release_speed { return 0. }
    return max(0,min(1,(measured_speed-release_speed)/(full_speed-release_speed))).
}

// Rate-limit the airbrake fraction. A protection retract is immediate.
function glide_brake_slew {
    parameter previous_fraction, requested_fraction, elapsed, immediate_retract, glide_config.
    if immediate_retract and requested_fraction <= previous_fraction { return requested_fraction. }
    local step is glide_config["fraction_slew"]*max(0,min(1,elapsed)).
    return max(previous_fraction-step,min(previous_fraction+step,requested_fraction)).
}

// Deploy-state hysteresis. In binary fallback the airbrakes open only at a
// large fraction, so a half-authority request does not mean full drag.
function glide_brake_deployed {
    parameter prior_deployed, fraction, variable_deploy, glide_config.
    local on_fraction is glide_config["deploy_on_fraction"].
    local off_fraction is glide_config["deploy_off_fraction"].
    if not variable_deploy {
        set on_fraction to glide_config["fallback_on_fraction"].
        set off_fraction to glide_config["fallback_off_fraction"].
    }
    if prior_deployed { return fraction > off_fraction. }
    return fraction >= on_fraction.
}

// The fraction is of full-deploy drag. Measured in KSP flights 339-344, a
// half-fraction angle gave only about 14% of the full-deploy drag, so drag
// follows the sine of the deploy angle to a power near 2.8, not linearly.
function glide_deploy_angle {
    parameter fraction, glide_config.
    local maximum_angle is glide_config["maximum_deploy_angle"].
    local clamped is max(0,min(1,fraction)).
    return arcsin(min(1,clamped^(1/glide_config["drag_exponent"]))*sin(maximum_angle)).
}

// Inverse of glide_deploy_angle: the drag fraction a deploy angle gives.
function glide_angle_fraction {
    parameter deploy_angle, glide_config.
    return (sin(max(0,min(glide_config["maximum_deploy_angle"],deploy_angle)))/
        sin(glide_config["maximum_deploy_angle"]))^glide_config["drag_exponent"].
}

// Altitude above the runway that Poseidon naturally flies at this energy.
// The low end is anchored at the final fix on the steep glideslope.
function glide_natural_altitude {
    parameter energy_height, glide_config.
    return glide_lerp(glide_config["energy_grid"],glide_config["natural_altitude"],energy_height).
}

// Vertical channel (Total Energy Control split). The airbrake and the
// route control total energy; pitch only places that energy between height
// and speed. Like the OPS3 altitude reference, the command follows the
// altitude Poseidon naturally flies at the nominal energy for this range,
// so excess energy shows up as speed for the airbrake to remove. When the
// aircraft is below the nominal energy it follows the natural altitude for
// the energy it has, so a deficit costs height and not speed.
function glide_vertical_command {
    parameter altitude_above_runway, energy_height, nominal_energy, predicted_loss, ground_speed,
        mach_number, dynamic_pressure_kpa, altitude_floor, altitude_ceiling, glide_config,
        airspeed_now is -1, guard_speed is glide_config["guard_speed"].
    local reference_energy is min(energy_height,nominal_energy).
    local grid is glide_config["energy_grid"].
    local position is glide_grid_find(grid,reference_energy).
    local altitudes is glide_config["natural_altitude"].
    local natural_altitude is glide_grid_at(altitudes,position).
    // Local slope of the natural altitude on the grid segment in use.
    local index is position["index"].
    local slope is (altitudes[index]-altitudes[index-1])/max(1,grid[index]-grid[index-1]).
    local command_altitude is max(altitude_floor,min(altitude_ceiling,natural_altitude)).
    local feedforward is -max(0,slope)*max(0,predicted_loss)*max(0,ground_speed).
    local feedback is (command_altitude-altitude_above_runway)/max(1,glide_config["altitude_time_constant"]).
    local descent_limit is max(glide_config["minimum_descent_limit"],
        min(glide_config["maximum_descent_limit"],ground_speed*tan(glide_config["descent_path_limit"]))).
    // A subsonic glide path is as steep as its loss. A limit below that would
    // command a path that bleeds speed.
    if mach_number < glide_config["guard_mach"] {
        set descent_limit to min(glide_config["maximum_descent_limit"],
            max(descent_limit,ground_speed*max(0,predicted_loss)*glide_config["guard_path_margin"])).
    }
    // Dynamic-pressure ceiling (OPS3 qbar limit): a supersonic dive toward
    // the range reference must not multiply q. The allowed descent fades to
    // level flight across the band below the limit.
    local q_fraction is max(0,min(1,(glide_config["maximum_q"]-dynamic_pressure_kpa)/
        max(0.1,glide_config["q_limit_band"]))).
    set descent_limit to descent_limit*q_fraction.
    local climb_limit is glide_config["subsonic_climb_limit"].
    if mach_number >= glide_config["supersonic_mach"] { set climb_limit to glide_config["supersonic_climb_limit"]. }
    local command is max(-descent_limit,min(climb_limit,feedforward+feedback)).
    // Speed guard: holding the natural altitude with the airbrakes closed
    // still bleeds speed. Below the guard speed, trade height for speed
    // instead of letting the speed fall to the thrust floor (flight 344).
    local guard_active is false.
    if airspeed_now > 0 and airspeed_now < guard_speed+glide_config["guard_blend"] and
       mach_number < glide_config["guard_mach"] {
        local guard_command is -glide_guard_sink(airspeed_now,guard_speed,predicted_loss,ground_speed,glide_config).
        if guard_command < command {
            // Regaining speed takes a path steeper than the glide's own loss.
            set command to max(-max(descent_limit,q_fraction*
                ground_speed*(max(0,predicted_loss)+glide_config["guard_path_extra"])),guard_command).
            set guard_active to true.
        }
    }
    local reference is "nominal_range".
    if energy_height < nominal_energy { set reference to "natural_energy". }
    return lex("command",command,"altitude",command_altitude,"natural_altitude",natural_altitude,
        "reference",reference,"feedforward",feedforward,"feedback",feedback,
        "descent_limit",descent_limit,"climb_limit",climb_limit,"q_fraction",q_fraction,
        "guard_active",guard_active).
}

// Sink command and absolute pitch for a straight circuit leg that is about to rise
// above the glideslope. Weight 0 keeps the ordinary AoA law: well below the
// glideslope, or banked, where the pitch must stay a lift command.
// With follow_descent the commanded descent itself is flown this way at any
// height: a low or slow glide must fly the AoA of its speed. The AoA law held
// 13.6 degrees at 125 m/s there, a third more loss than at the guard speed
// (flight 601).
function glide_base_descent_command {
    parameter desired_vs, vertical_speed_now, altitude_now, profile_altitude, profile_gradient,
        ground_speed, airspeed_now, bank_angle, level_aoa, follow_descent, glide_config.
    local height_over is altitude_now-(profile_altitude-glide_config["base_capture_margin"]).
    local bank_weight is max(0,min(1,(30-abs(bank_angle))/20)).
    local capture_weight is max(0,min(1,height_over/max(1,glide_config["base_capture_blend"]))).
    local weight is capture_weight*bank_weight.
    local capture_vs is -profile_gradient*ground_speed+
        (profile_altitude-glide_config["base_capture_offset"]-altitude_now)/max(1,glide_config["altitude_time_constant"]).
    local command is max(glide_config["base_capture_vs"],min(desired_vs,capture_vs)).
    if follow_descent {
        set weight to bank_weight.
        set command to desired_vs+(command-desired_vs)*capture_weight.
    }
    local speed_floor is max(80,airspeed_now).
    local pitch_command is arcsin(max(-0.5,min(0.5,command/speed_floor)))+level_aoa+
        max(-3,min(3,glide_config["base_pitch_gain"]*(command-vertical_speed_now))).
    return lex("weight",weight,"vertical_speed",command,"pitch",pitch_command,"level_aoa",level_aoa).
}

// Where an S-turn may start: far from the runway, before the circuit is committed to base. A base that
// is still over energy may too: flight 740 reached the base fix with 24.7 km of excess, could not lose
// it there (a hold needs 350 m/s or less) and joined final 14 km out at 18 km height. A few hundred metres
// are not worth leaving the base leg for. One that has begun ends by the hysteresis below, not in the
// moment the class falls to "high".
function glide_s_turn_allowed {
    parameter phase, energy_class, excess_energy, s_turn_active, glide_config.
    if phase = "base" {
        return s_turn_active or (energy_class = "over" and excess_energy >= glide_config["s_turn_base_excess"]).
    }
    return phase = "reposition" or phase = "downwind".
}

// S-turn hysteresis. Enter when the airbrake alone cannot dissipate the
// excess, leave once the requested fraction is back near nominal. A minimum
// dwell keeps one S-turn from reversing before its heading is established.
function glide_s_turn_decision {
    parameter active, requested_fraction, energy_class, route_distance, elapsed, allowed, glide_config.
    if not allowed or route_distance < glide_config["s_turn_minimum_route"] {
        return lex("active",false,"reason","not_allowed").
    }
    if active {
        if elapsed < glide_config["s_turn_minimum_time"] { return lex("active",true,"reason","dwell"). }
        if requested_fraction <= glide_config["s_turn_exit_fraction"] and energy_class <> "over" {
            return lex("active",false,"reason","energy_recovered").
        }
        return lex("active",true,"reason","excess_energy").
    }
    if energy_class = "over" or requested_fraction >= glide_config["s_turn_entry_fraction"] {
        return lex("active",true,"reason","excess_energy").
    }
    return lex("active",false,"reason","nominal").
}

// Heading offset for an active S-turn: turn away from the route on the
// side the aircraft is already turning, so an S-turn never starts with a
// reversal.
function glide_s_turn_offset {
    parameter heading_error_to_target, chosen_side, glide_config.
    local side is chosen_side.
    if side = 0 {
        set side to 1.
        if heading_error_to_target > 0 { set side to -1. }
    }
    return lex("side",side,"offset",side*glide_config["s_turn_angle"]).
}

// Score one route candidate against the glide ranges. A candidate that
// cannot be glided with the reserve is rejected; among the rest the length
// closest to the nominal-airbrake range wins.
function glide_candidate_score {
    parameter route_length, state, glide_config.
    if route_length > state["range_clean"]-state["range_reserve"] {
        return lex("valid",false,"reason","beyond_clean_glide","error",route_length-state["range_nominal"]).
    }
    local nominal_gap is route_length-state["range_nominal"].
    local reason is "glide".
    if route_length < state["range_full"] { set reason to "needs_s_turn". }
    return lex("valid",true,"reason",reason,"error",nominal_gap).
}

// KALS-style persistence gate for a re-plan: a new route must win for
// several consecutive probes and improve the nominal-range error by a
// useful distance before the guidance switches to it.
function glide_replan_gate {
    parameter current_error, candidate_error, candidate_key, pending_key, pending_count, glide_config.
    local gain is abs(current_error)-abs(candidate_error).
    if gain < glide_config["replan_minimum_gain"] {
        return lex("accept",false,"pending_key","","pending_count",0,"reason","small_gain","gain",gain).
    }
    local count is 1.
    if candidate_key = pending_key { set count to pending_count+1. }
    if count < glide_config["replan_persistence"] {
        return lex("accept",false,"pending_key",candidate_key,"pending_count",count,"reason","persistence","gain",gain).
    }
    return lex("accept",true,"pending_key","","pending_count",0,"reason","accepted","gain",gain).
}

// Learn one multiplier on the modelled loss from unpowered samples. The
// modelled loss is the polar at the AoA, speed and airbrake really flown, so
// the multiplier is model error, not the way the aircraft happened to fly.
function glide_loss_scale_update {
    parameter previous_scale, measured_loss, predicted_loss, elapsed, eligible, glide_config.
    if not eligible or predicted_loss <= 0 or elapsed <= 0 { return previous_scale. }
    local observed is max(glide_config["scale_minimum"],
        min(glide_config["scale_maximum"],measured_loss/predicted_loss)).
    local weight is elapsed/(glide_config["scale_learning_time"]+elapsed).
    return previous_scale+(observed-previous_scale)*weight.
}

// Energy deficit that is still left to the glide before thrust answers it:
// the model error over the distance to go, and near the runway a fixed part.
function glide_assist_deadband {
    parameter distance_to_go, glide_config.
    return max(glide_config["assist_deadband_min"],glide_config["assist_deadband_fraction"]*max(0,distance_to_go)).
}

// Energy height needed now to glide this distance with the airbrakes closed
// and arrive with target_energy.
function glide_required_energy {
    parameter range_table, target_energy, distance_to_go, loss_scale.
    local base_range is glide_grid_at(range_table["clean"],glide_grid_find(range_table["energy"],target_energy)).
    local table_energy is glide_line_energy(range_table,"clean",base_range,distance_to_go,loss_scale).
    return max(target_energy,table_energy).
}

// Engines are an emergency lever. Request energy thrust only when even the
// shortest route to the runway cannot be glided.
function glide_emergency_energy_request {
    parameter shortest_route_margin, low_energy_margin, full_assist_deficit.
    return max(0,(-shortest_route_margin-low_energy_margin)/max(1,full_assist_deficit)).
}

// True only when kOS lists the field as settable in this scene. HASFIELD
// alone is not enough: a get-only field passes it, and SETFIELD on it then
// aborts the script without any way to catch it (the wheel-brake crash).
function glide_field_settable {
    parameter part_module, field_name.
    if not part_module:hasfield(field_name) { return false. }
    // kOS string CONTAINS ignores case.
    for field_text in part_module:allfields {
        if field_text:contains(field_name) {
            return field_text:contains("(settable)") and not field_text:contains("get-only").
        }
    }
    return false.
}

// Airbrake actuator. Variable deploy uses the stock ModuleAeroSurface
// "deploy angle" field when every airbrake lists it as settable in flight;
// otherwise the brakes action group is used as an on/off fallback. Fields
// are only written when the value actually changes.
function glide_airbrake_actuator_init {
    local glide_config is AVES["TerminalRoute"]["GlideEnergy"].
    local field_name is glide_config["deploy_angle_field"].
    local brake_modules is list().
    local variable_ok is glide_config["variable_deploy"].
    for brake_part in ship:partsnamed(glide_config["airbrake_part"]) {
        if brake_part:hasmodule("ModuleAeroSurface") {
            local brake_module is brake_part:getmodule("ModuleAeroSurface").
            brake_modules:add(brake_module).
            if not glide_field_settable(brake_module,field_name) { set variable_ok to false. }
        }
    }
    if brake_modules:length = 0 { set variable_ok to false. }
    local actuator is lex("modules",brake_modules,"variable",variable_ok,
        "angle",glide_config["maximum_deploy_angle"],"update_time",-100).
    flight_log_event("terminal_airbrake_actuator","parts="+brake_modules:length+
        "|field="+field_name+"|variable="+variable_ok+
        "|requested_variable="+glide_config["variable_deploy"]+
        "|maximum_angle="+glide_config["maximum_deploy_angle"]).
    return actuator.
}

function glide_airbrake_set_angle {
    parameter actuator, deploy_angle, force_write is false.
    if not actuator["variable"] { return. }
    local glide_config is AVES["TerminalRoute"]["GlideEnergy"].
    local target_angle is round(max(0,min(glide_config["maximum_deploy_angle"],deploy_angle)),1).
    if not force_write {
        if abs(target_angle-actuator["angle"]) < glide_config["angle_deadband"] { return. }
        if time:seconds-actuator["update_time"] < glide_config["angle_update_interval"] { return. }
    }
    local field_name is glide_config["deploy_angle_field"].
    for brake_module in actuator["modules"] {
        if brake_module:hasfield(field_name) and abs(brake_module:getfield(field_name)-target_angle) > 0.05 {
            brake_module:setfield(field_name,target_angle).
        }
    }
    set actuator["angle"] to target_angle.
    set actuator["update_time"] to time:seconds.
}

// Ground braking and every non-TEAM owner expect the full stock deploy.
function glide_airbrake_restore_full {
    parameter actuator.
    glide_airbrake_set_angle(actuator,AVES["TerminalRoute"]["GlideEnergy"]["maximum_deploy_angle"],true).
}
