// Libraries/lib_aerosim.ks
// Purpose: simple simulation helpers and aerodynamic wrappers used by guidance and control code.
// - Provides simstate creation/cloning (`current_simstate`, `clone_simstate`).
// - Simple physics helpers: `gravitacc`, `update_simstate` (Euler integration).
// - Trajectory simulators (`simulate_trajectory*`) which use aerodynamic sampling via `aeroforce_ld`.
// Notes: Comments added only â€” no behavior changes.
FUNCTION current_simstate {
    RETURN  LEXICON(
        "simtime",0,
        "position",-SHIP:ORBIT:BODY:POSITION,
        "velocity",SHIP:VELOCITY:ORBIT,
        "surfvel",SHIP:VELOCITY:SURFACE,
        "altitude",SHIP:ORBIT:BODY:POSITION:MAG - BODY:RADIUS,
        "latlong",SHIP:geoposition
        ).
}

FUNCTION clone_simstate {
    PARAMETER simstate.

    RETURN  LEXICON(
        "simtime",simstate["simtime"],
        "position",simstate["position"],
        "velocity",simstate["velocity"],
        "surfvel",simstate["surfvel"],
        "altitude",simstate["altitude"],
        "latlong",simstate["latlong"]
    ).
}

function gravitacc {
    parameter pos.
    parameter sim_context_mu is BODY:mu.
    return pos * (-sim_context_mu / pos:mag^3).
}

function update_simstate {
    parameter simstate.
    parameter acc_list is list().// List of accelerations
    parameter timestep is AVES["simulation"]["timestep"].

    // Calculate the total acceleration
    local total_accel to V(0, 0, 0).
    for acc in acc_list {
        set total_accel to total_accel + acc.
    }

    // Update velocity and position assuming constant acceleration over the timestep
    local new_velocity to simstate["velocity"] + total_accel * timestep.
    local new_position to simstate["position"] + simstate["velocity"] * timestep + 0.5 * total_accel * timestep^2.

    // Return the new simstate with updated data
    return lexicon(
        "simtime", simstate["simtime"] + timestep,
        "position", new_position,
        "velocity", new_velocity,
        "surfvel", new_velocity - vcrs(BODY:angularvel, new_position),
        "altitude", new_position:mag - BODY:radius,
        "latlong", vec2pos(new_position)

    ).
}

// Entry trajectory integration always combines exactly aerodynamic and
// gravitational acceleration.  Accept the already-summed vector directly so
// the hot simulation loops do not allocate a list or run a generic summation.
function update_simstate_total_accel {
    parameter simstate.
    parameter total_accel.
    parameter timestep is AVES["simulation"]["timestep"].
    parameter sim_context_angularvel is BODY:angularvel.
    parameter sim_context_radius is BODY:radius.

    // Keep the same constant-acceleration Euler equations as update_simstate.
    local old_velocity to simstate["velocity"].
    local velocity_change is total_accel * timestep.
    local new_velocity to old_velocity + velocity_change.
    local new_position to simstate["position"] + (old_velocity + velocity_change * 0.5) * timestep.

    return lexicon(
        "simtime", simstate["simtime"] + timestep,
        "position", new_position,
        "velocity", new_velocity,
        "surfvel", new_velocity - vcrs(sim_context_angularvel, new_position),
        "altitude", new_position:mag - sim_context_radius,
        "latlong", vec2pos(new_position)
    ).
}

// One aerodynamic plus gravitational integration step for the entry
// simulators. Same result as sim_aeroaccel_load + gravitacc handed to
// update_simstate_total_accel, without the calls between them, but for the
// place: the body turns below the flight. "position" stays in the axes of the
// start (simtime 0), "latlong" is where that is over the ground at simtime.
// Until flight 1164 it was taken as if the ground stood still: 174 m/s times
// the time left, 30 to 100 km too far for eastbound entries at Kerbin.
function sim_aero_step {
    parameter simstate, aoa, signed_bank_angle, timestep.
    parameter sim_context_mu, sim_context_radius, sim_context_angularvel.

    local old_position is simstate["position"].
    local old_velocity is simstate["velocity"].
    local velocity_change is (sim_aeroaccel_load(old_position,simstate["surfvel"],list(aoa,signed_bank_angle),sim_context_radius)
        - old_position*(sim_context_mu/old_position:mag^3)) * timestep.
    local new_velocity is old_velocity + velocity_change.
    local new_position is old_position + (old_velocity + velocity_change*0.5) * timestep.
    local new_time is simstate["simtime"] + timestep.

    return lexicon(
        "simtime", new_time,
        "position", new_position,
        "velocity", new_velocity,
        "surfvel", new_velocity - vcrs(sim_context_angularvel, new_position),
        "altitude", new_position:mag - sim_context_radius,
        "latlong", sim_ground_position(new_position,new_time,sim_context_angularvel)
    ).
}

// Ground position below a simulated position after sim_time seconds. Stock bodies all turn eastward.
function sim_ground_position {
    parameter sim_position, sim_time, sim_context_angularvel.
    local start_place is vec2pos(sim_position).
    return latlng(start_place:lat,start_place:lng - sim_context_angularvel:mag*constant:radtodeg*sim_time).
}

function simulate_trajectory {
    parameter simstate.
    parameter bank_angle.
    parameter bank_side.
    parameter alt_.
    parameter max_alt is -1.
    parameter aoa_temp is "EGAOA".
    parameter timestep is AVES["simulation"]["timestep"].
    parameter sim_context_mu is BODY:mu.
    parameter sim_context_radius is BODY:radius.
    parameter sim_context_angularvel is BODY:angularvel.
    parameter sim_context_mass is SHIP:MASS.
    parameter sim_context_vessel_fore is SHIP:FACING:FOREVECTOR:NORMALIZED.
    parameter sim_context_vessel_top is SHIP:FACING:TOPVECTOR:NORMALIZED.
    parameter sim_context_vessel_right is VCRS(SHIP:FACING:TOPVECTOR:NORMALIZED,SHIP:FACING:FOREVECTOR:NORMALIZED):NORMALIZED.
    //if EGAOA it has to check every timestep to get the new aoa for that alt using AVES["EGAOA"](simstate["altitude"])

    // Omitted ceiling follows the body. Kerbin stays at 70 km. Callers that
    // pass an explicit ceiling, including the skip-out probe, are unchanged.
    if max_alt < 0 {
        set max_alt to 70000.
        if defined body_environment_loaded { set max_alt to body_sim_ceiling(). }
    }

    local temp_simstate is simstate.
    // Preserve the established constant-bank probe convention exactly:
    // "left" maps to negative roll; every other side maps to positive roll.
    local signed_bank_angle is bank_angle.
    if bank_side = "left" {
        set signed_bank_angle to -bank_angle.
    }

    local scheduled_aoa is aoa_temp = "EGAOA".
    local aoa is aoa_temp.
    local simulated_altitude is temp_simstate["altitude"].
    until simulated_altitude < alt_ or simulated_altitude > max_alt {
        if scheduled_aoa { set aoa to AVES["EGAOA"](simulated_altitude). }
        set temp_simstate to sim_aero_step(temp_simstate,aoa,signed_bank_angle,timestep,sim_context_mu,sim_context_radius,sim_context_angularvel).
        set simulated_altitude to temp_simstate["altitude"].
    }
    if simulated_altitude > max_alt {
        return 0.
    }
    return temp_simstate.
}

function simulate_trajectory_time {
    parameter simstate.
    parameter bank_angle.
    parameter bank_side.
    parameter t.
    parameter aoa_temp is "EGAOA".
    parameter timestep is AVES["simulation"]["timestep"].
    parameter sim_context_mu is BODY:mu.
    parameter sim_context_radius is BODY:radius.
    parameter sim_context_angularvel is BODY:angularvel.
    parameter sim_context_mass is SHIP:MASS.
    parameter sim_context_vessel_fore is SHIP:FACING:FOREVECTOR:NORMALIZED.
    parameter sim_context_vessel_top is SHIP:FACING:TOPVECTOR:NORMALIZED.
    parameter sim_context_vessel_right is VCRS(SHIP:FACING:TOPVECTOR:NORMALIZED,SHIP:FACING:FOREVECTOR:NORMALIZED):NORMALIZED.

    local temp_simstate is simstate.
    // Preserve the established guided-entry convention exactly:
    // "right" maps to negative roll; every other side maps to positive roll.
    local signed_bank_angle is bank_angle.
    if bank_side = "right" {
        set signed_bank_angle to -bank_angle.
    }

    // Compare a local duration, not a difference of large absolute times.
    // A sub-ULP remainder can otherwise prevent absolute simtime advancing.
    local integrated_duration is 0.
    local scheduled_aoa is aoa_temp = "EGAOA".
    local aoa is aoa_temp.
    until integrated_duration >= t-0.000001 {
        if scheduled_aoa { set aoa to AVES["EGAOA"](temp_simstate["altitude"]). }
        local integration_step is min(timestep,t-integrated_duration).
        set temp_simstate to sim_aero_step(temp_simstate,aoa,signed_bank_angle,integration_step,sim_context_mu,sim_context_radius,sim_context_angularvel).
        set integrated_duration to integrated_duration+integration_step.
    }

    return temp_simstate.
}
function simulate_trajectory_hed{
    parameter simstate.
    parameter hed.
    parameter toll is 1.
    parameter aoa_temp is "EGAOA".
    parameter timestep is AVES["simulation"]["timestep"]/5.
    parameter min_alt is 0.
    parameter min_vel  is 100.
    

    local temp_simstate is simstate.

    until abs(mod(compass_for_simstate(temp_simstate)-hed+540,360)-180) < toll or temp_simstate["altitude"] < min_alt or temp_simstate["surfvel"]:mag < min_vel {
        if aoa_temp = "EGAOA"{
            set aoa to AVES["EGAOA"](temp_simstate["altitude"]).
        }else{
            set aoa to aoa_temp.
        }
        local heading_error is compass_for_simstate(temp_simstate)-hed.
        until abs(heading_error) <= 180 {
            if heading_error > 180 {
                set heading_error to heading_error - 360.
            } 
            if heading_error < -180 {
                set heading_error to heading_error + 360.
            }
        }
        local bank_angle is 40 * tanh_approx(0.05 * heading_error).
        if bank_angle > 20 {
            set bank_angle to 20.
        }
        if bank_angle < -20 {
            set bank_angle to -20.
        }
        set bank_angle to -bank_angle.
        // Calculate the air acceleration
        local air_acceleration is v(0, 0, 0).

        set air_acceleration to sim_aeroaccel_load(temp_simstate["position"],temp_simstate["surfvel"] ,list(aoa,bank_angle)).


        // Calculate the gravitational acceleration
        local gravity_acceleration is gravitacc(temp_simstate["position"]).

        // Update the simstate with all accelerations
        set temp_simstate to update_simstate(temp_simstate, list(air_acceleration, gravity_acceleration), timestep).


    }

    return temp_simstate.
}
function simulate_trajectory_hed_pos{
    parameter simstate.
    parameter pos.
    parameter toll is 1.
    parameter aoa_temp is "EGAOA".
    parameter timestep is AVES["simulation"]["timestep"]/5.
    parameter min_alt is 0.
    parameter min_vel  is 100.
    

    local temp_simstate is simstate.
    local hed is heading_between(simstate["latlong"],pos).

    until abs(mod(compass_for_simstate(temp_simstate)-hed+540,360)-180) < toll or temp_simstate["altitude"] < min_alt or temp_simstate["surfvel"]:mag < min_vel {
        if aoa_temp = "EGAOA"{
            set aoa to AVES["EGAOA"](temp_simstate["altitude"]).
        }else{
            set aoa to aoa_temp.
        }
        local heading_error is compass_for_simstate(temp_simstate)-hed.
        until abs(heading_error) <= 180 {
            if heading_error > 180 {
                set heading_error to heading_error - 360.
            } 
            if heading_error < -180 {
                set heading_error to heading_error + 360.
            }
        }
        local bank_angle is 40 * tanh_approx(0.05 * heading_error).
        if bank_angle > 20 {
            set bank_angle to 20.
        }
        if bank_angle < -20 {
            set bank_angle to -20.
        }
        set bank_angle to -bank_angle.
        // Calculate the air acceleration
        local air_acceleration is v(0, 0, 0).

        set air_acceleration to sim_aeroaccel_load(temp_simstate["position"],temp_simstate["surfvel"] ,list(aoa,bank_angle)).


        // Calculate the gravitational acceleration
        local gravity_acceleration is gravitacc(temp_simstate["position"]).

        // Update the simstate with all accelerations
        set temp_simstate to update_simstate(temp_simstate, list(air_acceleration, gravity_acceleration), timestep).

        set hed to heading_between(simstate["latlong"],pos).
    }

    return temp_simstate.
}
// Entry-trajectory-only acceleration sampler.  It preserves the aeroforce_ld
// load-vector transformation but avoids producing lift/drag values that the
// entry simulators never consume.  The pitch and roll rotations are written
// out with sines and cosines, because this runs several times per
// integration step of every candidate.
function sim_aeroaccel_load {
    parameter pos.
    parameter surfvel.
    parameter attitude.
    parameter sim_context_radius is BODY:radius.

    local aoa is attitude[0].
    local roll is attitude[1].
    local cos_aoa is cos(aoa).
    local sin_aoa is sin(aoa).

    // Do not freeze the craft frame for a full entry solve.  The solver can
    // yield across physics ticks while the real vehicle is steering into entry,
    // so its FAR query and force conversion must use the live frame just as
    // aeroforce_ld did before the entry-simulation optimization.
    local vesselfore is SHIP:FACING:FOREVECTOR.
    local vesseltop is SHIP:FACING:TOPVECTOR.

    // FAR is asked for the wind along the nose lowered by the angle of attack.
    local totalforce is ADDONS:FAR:AEROFORCEAT(pos:mag-sim_context_radius,
        (vesselfore*cos_aoa - vesseltop*sin_aoa)*surfvel:MAG).
    local top_force is VDOT(vesseltop,totalforce).
    local fore_force is VDOT(vesselfore,totalforce).

    // Build a frame of reference centered about the surface velocity and local up direction.
    local velforward is surfvel:NORMALIZED.
    local velright is VCRS(pos:NORMALIZED,velforward).
    if velright:MAG < 0.001 {
        set velright to VCRS(vesseltop,velforward).
        if velright:MAG < 0.001 { set velright to VCRS(vesselfore,velforward). }
    }
    set velright to velright:NORMALIZED.
    local velup is VCRS(velforward,velright).

    // Side, normal and axial force on the predicted attitude: velocity frame
    // rolled by the bank angle, then pitched up by the angle of attack.
    local cos_roll is cos(roll).
    local sin_roll is sin(roll).
    return ((velright*cos_roll - velup*sin_roll)*VDOT(VCRS(vesseltop,vesselfore),totalforce)
        + (velup*cos_roll + velright*sin_roll)*(top_force*cos_aoa + fore_force*sin_aoa)
        + velforward*(fore_force*cos_aoa - top_force*sin_aoa)) / SHIP:MASS.
}

//wrapper that converts everything to acceleration
function aeroaccel_ld {
	parameter pos.
	parameter surfvel.
	parameter attitude.
	
	LOCAL aeroforce_out IS aeroforce_ld(pos, surfvel, attitude).
	
	RETURN LEXICON(
						"load",aeroforce_out["load"]/(ship:mass),
						"lift",aeroforce_out["lift"]/(ship:mass),
						"drag",aeroforce_out["drag"]/(ship:mass)
						).

}

function aeroforce_ld {
	parameter pos.
	parameter surfvel.
	parameter attitude.
	
	LOCAL roll IS attitude[1].
	LOCAL aoa IS attitude[0].
	
	LOCAL out IS LEXICON(
						"load",v(0,0,0),
						"lift",0,
						"drag",0
						).
	
	LOCAL altt IS pos:mag-BODY:radius.
	
	LOCAL vesselfore IS SHIP:FACING:FOREVECTOR:NORMALIZED.
	LOCAL vesseltop IS SHIP:FACING:TOPVECTOR:NORMALIZED.
	LOCAL vesselright IS VCRS(vesseltop,vesselfore):NORMALIZED.
	
	LOCAL airspeedaoa IS surfvel:MAG*rodrigues(vesselfore,vesselright,aoa):NORMALIZED.
	
	LOCAL totalforce IS ADDONS:FAR:AEROFORCEAT(altt,airspeedaoa).
	
	
	
	//convert the aerodynamic force into the frame defined by the vessel orientation vectors
	 LOCAL localforce IS V( VDOT(vesselright,totalforce) ,VDOT(vesseltop,totalforce)  , VDOT(vesselfore,totalforce) ).
	 
	//build a frame of reference centered about the survace velocity and the local up direction
	LOCAL velforward IS surfvel:NORMALIZED.
	LOCAL velup IS pos:NORMALIZED.
	LOCAL velright IS VCRS( velup, velforward).
	IF (velright:MAG < 0.001) {
		SET velright TO VCRS( vesseltop, velforward).
		IF (velright:MAG < 0.001) {
			SET velright TO VCRS( vesselfore, velforward):NORMALIZED.
		}
		ELSE {
			SET velright TO velright:NORMALIZED.
		}
	}
	ELSE {
		SET velright TO velright:NORMALIZED.
	}
	SET velup TO VCRS( velforward, velright):NORMALIZED.
	
	//build the pedicted vessel orientation vectors using aoa and roll information
	LOCAL pred_vesseltop IS rodrigues(velup,velforward,-roll).
	LOCAL pred_vesselright IS VCRS(pred_vesseltop,velforward):NORMALIZED.
	LOCAL pred_vesselfore IS rodrigues(velforward,pred_vesselright,-aoa).
	SET pred_vesseltop TO rodrigues(pred_vesseltop,pred_vesselright,-aoa).
	

	
	//rotate the local force vector to the new frame
	SET out["load"] TO (pred_vesselright*localforce:X + pred_vesseltop*localforce:Y + pred_vesselfore*localforce:Z ).
	//compute lift asnd drag components
	
	SET out["drag"] TO -VDOT(totalforce,airspeedaoa:NORMALIZED).
	SET out["lift"] TO VDOT(VXCL(airspeedaoa:NORMALIZED,totalforce),vesseltop:NORMALIZED).
	

	RETURN out.
	
}
function cur_aeroaccel_ld {
	
	LOCAL aeroforce_out IS cur_aeroforce_ld().
	
	RETURN LEXICON(
						"load",aeroforce_out["load"]/(ship:mass),
						"lift",aeroforce_out["lift"]/(ship:mass),
						"drag",aeroforce_out["drag"]/(ship:mass)
						).

}

// Live lift to drag ratio, 0 where there is no air to measure it in.
function cur_lift_to_drag {
	if ship:altitude >= body:atm:height + 10 or ADDONS:FAR:AEROFORCE = V(0,0,0) { return 0. }
	local live_force is cur_aeroforce_ld().
	return live_force["lift"]/live_force["drag"].
}

//samples aeroforce for the vessel right now 
function cur_aeroforce_ld {

	LOCAL out IS LEXICON(
						"load",v(0,0,0),
						"lift",0,
						"drag",0
						).

	//vector is already in the current ship_raw frame 
	LOCAL totalforce IS ADDONS:FAR:AEROFORCE().
	
	
	SET out["load"] TO totalforce.
	//compute lift asnd drag components
	
	LOCAL airspeedaoa IS SHIP:VELOCITY:SURFACE:NORMALIZED.
	LOCAL vesseltop IS SHIP:FACING:TOPVECTOR:NORMALIZED.
	
	SET out["drag"] TO -VDOT(totalforce,airspeedaoa).
	SET out["lift"] TO VDOT(VXCL(airspeedaoa,totalforce),vesseltop).
	
	return out.

}
