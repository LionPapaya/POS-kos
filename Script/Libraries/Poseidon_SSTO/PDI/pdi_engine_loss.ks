// A NERV quits during the powered descent. Numbers only: no SHIP reads, engines or logging.
// The mission executive applies the decision (vacuum_engine_loss in pdi_executive.ks).
//
// One NERV pushes about 32 kN*m off the centre line and the reaction wheels hold about 28, so it can
// be used at a share of its thrust. The offset grows while the tanks empty: flights 861 and 862 held 80 %
// at first, then the nose swung away and the way back failed. So it runs at 70 %, and at less
// when the nose leaves its direction all the same. While the RAPIERs run, those on the side of the
// lost NERV push harder and take the moment off the wheels: the NERV then gives all it has. The craft goes back to orbit as long as it can: a landing with one
// NERV would need a take-off with one. Early in the burn the NERV is enough for that; later the
// closed-cycle RAPIERs help, limited to the least thrust that works, for as long as the oxidizer lasts.
// Over the pad, or when no way back is left, it lands: on the NERV if that carries the weight (Minmus),
// otherwise with the RAPIERs in place of the lost thrust.

function pdi_loss_config {
    return lex(
        // Lost: the lit NERV thrust is this share below what it was at the ignition, for the time (s).
        "loss_fraction",0.25,"confirm_time",0.5,
        "lone_share",0.7,"lone_floor",0.35,"lone_error",6,"lone_error_range",15,"landing_twr",1.25,
        // Back to orbit: hold or gain height, thrust left over goes forward. Seconds, m/s, m.
        "abort_altitude",15000,"abort_periapsis_margin",3000,"abort_time_constant",30,"abort_climb",50,"abort_sink",10,
        "abort_velocity_gain",0.2,"abort_step",4,"abort_horizon",1600,"abort_terrain_margin",500,
        // RAPIER closed cycle: exhaust speed (m/s), oxidizer share of its mass flow, tonnes a unit.
        "rapier_ve",2991,"rapier_oxidizer_share",0.55,"oxidizer_unit",0.005,"rapier_thrust",180,
        // RAPIER thrust tried for the way back, as multiples of the thrust lost: the least that works. A third
        // is enough to balance the NERV, and the oxidizer then lasts three times as long.
        "assist_levels",list(0.33,1,3,12),"assisted_descent_rate",0.12,"assist_light_time",3,"state_interval",20
    ).
}

// Height to climb back to: a moon of 13 km radius has no 15 km orbit worth waiting for.
function pdi_abort_height {
    parameter body_radius, loss_config.
    return min(loss_config["abort_altitude"],body_radius*0.4).
}

function pdi_nerv_lost {
    parameter thrust_now, reference_thrust, loss_config.
    return reference_thrust > 0 and thrust_now < reference_thrust*(1-loss_config["loss_fraction"]).
}

// Throttle for one NERV without RAPIERs: less when the nose is off (degrees), because the wheels are then losing.
function pdi_lone_throttle {
    parameter pointing_error, loss_config.
    return max(loss_config["lone_floor"],loss_config["lone_share"]*
        min(1,1-(pointing_error-loss_config["lone_error"])/loss_config["lone_error_range"])).
}

// Thrust of each RAPIER (kN) for this total. arms: their distances to starboard of the centre of mass (m);
// nerv_moment: NERV thrust times its arm (kN*m). Together they push through the centre of mass as far as that goes.
function pdi_assist_split {
    parameter arms, total_thrust, nerv_moment, engine_limit.
    local result is list().
    if arms:length = 0 { return result. }
    local middle is 0.
    for arm in arms { set middle to middle+arm/arms:length. }
    local spread is 0.
    for arm in arms { set spread to spread+(arm-middle)^2. }
    local slope is 0.
    if spread > 0.01 { set slope to -(nerv_moment+total_thrust*middle)/spread. }
    local pushed is 0.
    for arm in arms {
        local thrust is pdi_clamp(total_thrust/arms:length+slope*(arm-middle),0,engine_limit).
        set pushed to pushed+thrust.
        result:add(thrust).
    }
    local index is 0.
    until index >= result:length {
        set result[index] to min(engine_limit,result[index]*total_thrust/max(0.001,pushed)).
        set index to index+1.
    }
    return result.
}

// Seconds the oxidizer lasts at this RAPIER thrust (kN).
function pdi_assist_seconds {
    parameter oxidizer_units, rapier_thrust, loss_config.
    // The last unit stays in the tank: with it flight 865 chose the empty RAPIERs three times over.
    if rapier_thrust <= 0 or oxidizer_units < 1 { return 0. }
    return oxidizer_units*loss_config["oxidizer_unit"]*loss_config["rapier_ve"]/(rapier_thrust*loss_config["rapier_oxidizer_share"]).
}

// Up and forward parts of the thrust acceleration on the way back to orbit.
function pdi_abort_command {
    parameter height_now, vertical_speed, forward_speed, acceleration, mu, body_radius, loss_config.
    local radius_now is body_radius+height_now.
    local carried_gravity is mu/radius_now^2-forward_speed^2/radius_now.
    // Gilly lets go of a craft at 35 m/s: climb and accelerate no faster than its orbit needs.
    local circular_speed is sqrt(mu/radius_now).
    local wanted_speed is max(-loss_config["abort_sink"],min(min(loss_config["abort_climb"],0.3*circular_speed),
        (pdi_abort_height(body_radius,loss_config)-height_now)/loss_config["abort_time_constant"])).
    local up_part is max(0,min(acceleration,carried_gravity+(wanted_speed-vertical_speed)*loss_config["abort_velocity_gain"])).
    local forward_part is min(sqrt(max(0,acceleration^2-up_part^2)),max(0,1.03*circular_speed-forward_speed)*0.5).
    return lex("up",up_part,"forward",forward_part,"wanted_speed",wanted_speed).
}

// Periapsis height of the orbit through this state.
function pdi_abort_periapsis {
    parameter height_now, vertical_speed, forward_speed, mu, body_radius.
    local radius_now is body_radius+height_now.
    local energy is (vertical_speed^2+forward_speed^2)/2-mu/radius_now.
    if energy >= 0 { return height_now. }
    local momentum is radius_now*forward_speed.
    local eccentricity is sqrt(max(0,1+2*energy*momentum^2/mu^2)).
    return -mu/(2*energy)*(1-eccentricity)-body_radius.
}

// The periapsis at which the way back is done.
function pdi_abort_goal {
    parameter body_radius, loss_config.
    return max(1000,pdi_abort_height(body_radius,loss_config)-loss_config["abort_periapsis_margin"]).
}

// Flies the way back in steps, in the plane of the motion. thrust in kN, mass in t. First turn_time seconds
// without thrust, then assist_thrust for assist_time seconds on top. The path (angle in degrees, height) is
// for the terrain check of the caller.
function pdi_abort_predict {
    parameter height_now, vertical_speed, forward_speed, craft_mass, fuel_mass, thrust, exhaust_speed, turn_time, assist_thrust, assist_time, mu, body_radius, loss_config.
    local result is lex("valid",false,"reason","no_thrust","lowest",height_now,"seconds",0,"periapsis",-body_radius,"mass",craft_mass,"path",list()).
    if thrust+assist_thrust <= 0 { return result. }
    local wanted_periapsis is pdi_abort_goal(body_radius,loss_config).
    local smallest_mass is craft_mass-fuel_mass.
    local step is loss_config["abort_step"].
    local elapsed is 0.
    local angle is 0.
    set result["reason"] to "orbit_not_reached".
    until elapsed >= loss_config["abort_horizon"] or result["reason"] <> "orbit_not_reached" {
        local push is 0.
        local flow is 0.
        if elapsed >= turn_time {
            if elapsed < turn_time+assist_time {
                set push to thrust+assist_thrust.
                set flow to thrust/max(1,exhaust_speed)+assist_thrust/loss_config["rapier_ve"].
            }else{
                set push to thrust*loss_config["lone_share"].
                set flow to push/max(1,exhaust_speed).
            }
        }
        local command is pdi_abort_command(height_now,vertical_speed,forward_speed,push/craft_mass,mu,body_radius,loss_config).
        local radius_now is body_radius+height_now.
        local up_acceleration is command["up"]-mu/radius_now^2+forward_speed^2/radius_now.
        // Angular momentum: a climbing craft loses forward speed.
        local forward_acceleration is command["forward"]-forward_speed*vertical_speed/radius_now.
        set height_now to height_now+vertical_speed*step+up_acceleration*step^2/2.
        set angle to angle+forward_speed*step/radius_now*constant:radtodeg.
        set vertical_speed to vertical_speed+up_acceleration*step.
        set forward_speed to forward_speed+forward_acceleration*step.
        set craft_mass to craft_mass-flow*step.
        set elapsed to elapsed+step.
        result["path"]:add(lex("angle",angle,"height",height_now)).
        set result["lowest"] to min(result["lowest"],height_now).
        if height_now <= 0 { set result["reason"] to "hits_the_ground". }
        else if craft_mass <= smallest_mass { set result["reason"] to "fuel". }
        set result["periapsis"] to pdi_abort_periapsis(height_now,vertical_speed,forward_speed,mu,body_radius).
        if result["reason"] = "orbit_not_reached" and result["periapsis"] >= wanted_periapsis {
            set result["valid"] to true.
            set result["reason"] to "orbit_reached".
        }
    }
    set result["seconds"] to elapsed.
    set result["mass"] to craft_mass.
    return result.
}

// What to do now. lone_twr: usable NERV thrust over the weight on the ground.
function pdi_loss_decide {
    parameter lone_twr, lone_landing, near_the_pad, abort_lone, abort_assisted, assist_seconds, loss_config.
    if not near_the_pad {
        if abort_lone { return "orbit". }
        if abort_assisted { return "orbit_assisted". }
    }
    if lone_twr >= loss_config["landing_twr"] and (near_the_pad or lone_landing) { return "land_on_one". }
    if assist_seconds > 0 { return "land_assisted". }
    if lone_twr > 0 { return "land_on_one". }
    return "nothing_left".
}
