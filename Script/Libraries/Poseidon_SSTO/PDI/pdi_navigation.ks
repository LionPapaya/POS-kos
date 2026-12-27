// Live kOS adapters and bounded orbital planning for PDI.
// Numerical integration is in pdi_guidance.ks and has no live reads or logger.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/PDI/pdi_guidance.ks").
RUNONCEPATH("0:/Libraries/lib_orbital_nodes.ks").

function pdi_frame {
    // Equatorial meridian and its measured surface motion establish rotation
    // direction without assuming the sign of KSP's angular-velocity vector.
    local equator is latlng(0,0).
    local ex is (equator:altitudeposition(0)-ship:body:position):normalized.
    local ground_velocity is equator:velocity:orbit.
    local ey is (ground_velocity-ex*vdot(ex,ground_velocity)):normalized.
    local omega is abs(ship:body:angularvel:mag).
    if ey:mag < 0.5 {
        local body_north is (latlng(90,0):position-ship:body:position):normalized.
        set ey to vcrs(body_north,ex):normalized.
        set omega to 0.
    }
    local ez is vcrs(ex,ey):normalized.
    local ut is time:seconds.
    local angle is mod(ut*omega*constant:radtodeg,360).
    // Undo the body's rotation since UT=0. Stored guidance vectors therefore
    // survive both motion of the vessel origin and kOS raw-frame rotation.
    return lex("x",ex*cos(angle)-ey*sin(angle),"y",ex*sin(angle)+ey*cos(angle),"z",ez,"ut",ut,"omega",omega).
}

function pdi_to_inertial {
    parameter vec, frame.
    return V(vdot(vec,frame["x"]),vdot(vec,frame["y"]),vdot(vec,frame["z"])).
}

function pdi_to_raw {
    parameter vec, frame.
    return frame["x"]*vec:x+frame["y"]*vec:y+frame["z"]*vec:z.
}

function pdi_live_state {
    parameter frame.
    return lex("r",pdi_to_inertial(-ship:body:position,frame),"v",pdi_to_inertial(ship:velocity:orbit,frame),"mass",ship:mass,"ut",frame["ut"]).
}

function pdi_future_state {
    parameter ut, planned_mass.
    local frame is pdi_frame().
    return lex("r",pdi_to_inertial(positionat(ship,ut)-ship:body:position,frame),
        "v",pdi_to_inertial(velocityat(ship,ut):orbit,frame),"mass",planned_mass,"ut",ut).
}

function pdi_node_raw_state {
    parameter maneuver, ut.
    // VELOCITYAT(SHIP,ut) at the node's own time already holds its delta-v.  Start
    // just before the node, apply the displayed delta-v, then propagate the
    // resulting two-body arc.  This keeps deorbit targeting tied to exactly
    // the node the pilot reviews in the map.
    if ut < maneuver:time { return lex("valid",false,"reason","before_maneuver"). }
    local node_position is positionat(ship,maneuver:time)-ship:body:position.
    local vel is velocityat(ship,maneuver:time-0.01):orbit+maneuver:deltav.
    local duration is ut-maneuver:time.
    local steps is max(12,min(120,floor(duration/30)+1)).
    local propagated is pdi_coast(node_position,vel,duration,ship:body:mu,steps).
    return lex("valid",true,"reason","propagated","r",propagated["r"],"v",propagated["v"],"ut",ut).
}

function pdi_node_state {
    parameter maneuver, ut, planned_mass.
    local raw_state is pdi_node_raw_state(maneuver,ut).
    if not raw_state["valid"] { return raw_state. }
    local frame is pdi_frame().
    return lex("valid",true,"reason","propagated","r",pdi_to_inertial(raw_state["r"],frame),
        "v",pdi_to_inertial(raw_state["v"],frame),"mass",planned_mass,"ut",ut).
}

function pdi_live_target {
    parameter site, landing_altitude, pdi_config.
    local frame is pdi_frame().
    return lex("r",pdi_to_inertial(site:altitudeposition(landing_altitude+pdi_config["handover_altitude"])-ship:body:position,frame),
        "ut",frame["ut"],"omega",frame["omega"],"vs",pdi_config["handover_vertical_speed"]).
}

function pdi_suborbital_surface_sample {
    parameter sample_ut.
    local predicted_position is positionat(ship,sample_ut).
    // GEOPOSITIONOF uses the body's orientation right now.  Undo the rotation
    // that will occur before sample_ut, exactly as pdi_path_clearance does,
    // or the surface point is displaced by body rotation over the whole coast.
    local frame is pdi_frame().
    local inertial_position is pdi_to_inertial(predicted_position-ship:body:position,frame).
    local body_fixed is pdi_rotate(inertial_position,V(0,0,1),-(sample_ut-frame["ut"])*frame["omega"]*constant:radtodeg).
    local site is ship:body:geopositionof(pdi_to_raw(body_fixed,frame)+ship:body:position).
    local terrain is site:terrainheight.
    if ship:body:hasocean { set terrain to max(0,terrain). }
    local radius is (predicted_position-ship:body:position):mag.
    return lex("ut",sample_ut,"clearance",radius-ship:body:radius-terrain,"site",site,"altitude",terrain).
}

function pdi_suborbital_landing_site {
    // A body-intersecting conic continues through terrain to its mathematical
    // periapsis.  That underground point is not a landing site.  Find the
    // first terrain crossing before periapsis and use its near-side location.
    local start_ut is time:seconds.
    local periapsis_ut is start_ut+max(0,ship:orbit:eta:periapsis).
    if periapsis_ut <= start_ut+0.1 {
        return lex("valid",false,"reason","suborbital_periapsis_unavailable").
    }
    local left is pdi_suborbital_surface_sample(start_ut).
    if left["clearance"] <= 0 {
        return lex("valid",false,"reason","suborbital_already_at_surface").
    }
    local i is 1.
    until i > 96 {
        local sample_ut is start_ut+(periapsis_ut-start_ut)*i/96.
        local right is pdi_suborbital_surface_sample(sample_ut).
        if left["clearance"] > 0 and right["clearance"] <= 0 {
            local lower_ut is left["ut"].
            local upper_ut is right["ut"].
            local iteration is 0.
            until iteration >= 24 or upper_ut-lower_ut < 0.02 {
                local middle_ut is (lower_ut+upper_ut)/2.
                local middle is pdi_suborbital_surface_sample(middle_ut).
                if middle["clearance"] > 0 { set lower_ut to middle_ut. }
                else { set upper_ut to middle_ut. }
                set iteration to iteration+1.
            }
            local impact is pdi_suborbital_surface_sample((lower_ut+upper_ut)/2).
            return lex("valid",true,"reason","first_terrain_crossing","site",impact["site"],"altitude",impact["altitude"],
                "impact_ut",impact["ut"],"periapsis_ut",periapsis_ut).
        }
        set left to right.
        set i to i+1.
    }
    return lex("valid",false,"reason","suborbital_surface_intercept_not_found").
}

function pdi_suborbital_plan {
    parameter landing_target, vehicle, pdi_config.
    local state is pdi_live_state(pdi_frame()).
    local solve is pdi_solve(state,landing_target,vehicle,pdi_config).
    local result is lex("valid",false,"reason",solve["reason"],"attempts",1,"solution",solve,"state",state).
    if not solve["valid"] or not solve["converged"] or solve["command_throttle"] > 0.98 { return result. }
    // The solver's low-cost predictor establishes convergence.  Validate the
    // immediate burn at the same higher resolution used by orbital planning.
    local prediction is pdi_predict_powered(state,vehicle,solve["tgo"],solve["command_throttle"],solve["lambda"],solve["lambda_dot"],solve["jol"],pdi_config["predictor_steps"]*3).
    if not prediction["valid"] { set result["reason"] to prediction["reason"]. return result. }
    local arrival is pdi_target_at(landing_target,state["ut"]+solve["tgo"]).
    local position_error is (prediction["r"]-arrival["r"]):mag.
    local velocity_error is (prediction["v"]-arrival["v"]):mag.
    local clearance is pdi_path_clearance(prediction["path"],state["ut"],pdi_config).
    if clearance < pdi_config["terrain_margin"] or position_error >= 100 or velocity_error >= 2 {
        set result["reason"] to "suborbital_plan_validation_failed".
        return result.
    }
    return lex("valid",true,"reason","suborbital_powered_descent_ready","score",0,"ignition_ut",state["ut"],
        "arrival_ut",state["ut"]+solve["tgo"],"solution",solve,"clearance",clearance,
        "position_error",position_error,"velocity_error",velocity_error,"state",state,"attempts",1,"immediate",true).
}

function pdi_vehicle_snapshot {
    parameter nerv_engines, fuel_parts, pdi_config.
    local thrust_available is 0.
    local flow is 0.
    for engine in nerv_engines {
        if engine:ignition and not engine:flameout {
            local force is engine:availablethrust.
            if engine:vacuumisp > 0 {
                set thrust_available to thrust_available+force.
                set flow to flow+force/(engine:vacuumisp*constant:g0).
            }
        }
    }
    local fuel_mass is 0.
    for part in fuel_parts {
        for resource in part:resources {
            if resource:name = "LiquidFuel" and resource:enabled {
                set fuel_mass to fuel_mass+resource:amount*resource:density.
            }
        }
    }
    local ve is thrust_available/max(flow,0.000001).
    local dry_mass is ship:mass-fuel_mass.
    local reserve_mass is dry_mass*constant:e^(pdi_config["reserve_delta_v"]/max(1,ve)).
    return lex("thrust",thrust_available,"ve",ve,"mu",ship:body:mu,"radius",ship:body:radius,
        "fuel_mass",fuel_mass,"dry_mass",dry_mass,"reserve_mass",reserve_mass).
}

function pdi_ground_clearance {
    parameter vessel_bounds.
    local terrain is ship:geoposition:terrainheight.
    if ship:body:hasocean { set terrain to max(0,terrain). }
    return max(0,vessel_bounds:bottomalt-terrain).
}

function pdi_path_clearance {
    parameter trajectory_path, start_ut, pdi_config, maximum_samples is 0.
    local minimum is 1e9.
    // All samples use one inertial/raw transform.  Rebuilding it for every
    // sample was an expensive series of live kOS reads during planning.
    local frame is pdi_frame().
    local count is trajectory_path:length.
    if maximum_samples > 0 { set count to min(count,maximum_samples). }
    local i is 0.
    until i >= count {
        // Retain both endpoints and spread the live samples across the entire
        // remaining burn.  Planning continues to use every predictor sample.
        local index is i.
        if count > 1 and trajectory_path:length > count { set index to floor(i*(trajectory_path:length-1)/(count-1)+0.5). }
        local sample is trajectory_path[index].
        // Terrain is fixed to the rotating body, not the inertial trajectory.
        local angle is -(start_ut+sample["t"]-frame["ut"])*frame["omega"]*constant:radtodeg.
        local body_fixed is pdi_rotate(sample["r"],V(0,0,1),angle).
        local location is ship:body:geopositionof(pdi_to_raw(body_fixed,frame)+ship:body:position).
        local terrain is location:terrainheight.
        if ship:body:hasocean { set terrain to max(0,terrain). }
        set minimum to min(minimum,sample["r"]:mag-ship:body:radius-terrain-pdi_config["hull_margin"]).
        set i to i+1.
    }
    return minimum.
}

function pdi_next_site_pass {
    parameter landing_target, minimum_ut.
    local orbit_period is ship:orbit:period.
    local best_ut is minimum_ut.
    local best_error is 180.
    local i is 0.
    pdi_planning_status("target pass","coarse search across the next two orbits").
    until i > 192 {
        local ut is minimum_ut+2*orbit_period*i/192.
        local state is pdi_future_state(ut,ship:mass).
        local arrival is pdi_target_at(landing_target,ut).
        local error_angle is vang(state["r"],arrival["r"]).
        if error_angle < best_error { set best_error to error_angle. set best_ut to ut. }
        if mod(i,24) = 0 {
            pdi_planning_status("target pass","coarse sample "+i+"/192").
            wait 0.
        }
        set i to i+1.
    }
    local interval is orbit_period/96.
    local iteration is 0.
    pdi_planning_status("target pass","refining the closest approach").
    until iteration >= 12 {
        local candidates is list(max(minimum_ut,best_ut-interval),best_ut+interval).
        for ut in candidates {
            local state is pdi_future_state(ut,ship:mass).
            local arrival is pdi_target_at(landing_target,ut).
            local error_angle is vang(state["r"],arrival["r"]).
            if error_angle < best_error { set best_error to error_angle. set best_ut to ut. }
        }
        set interval to interval/2.
        set iteration to iteration+1.
    }
    return lex("ut",best_ut,"angle",best_error).
}

function pdi_plane_plan {
    parameter landing_target, vehicle, pdi_config.
    local pass is pdi_next_site_pass(landing_target,time:seconds+pdi_config["node_lead_time"]+ship:orbit:period/2).
    local frame is pdi_frame().
    local state is pdi_live_state(frame).
    local orbit_normal is pdi_cross(state["r"],state["v"]):normalized.
    local site_direction is pdi_target_at(landing_target,pass["ut"])["r"]:normalized.
    local plane_error is arcsin(pdi_clamp(abs(vdot(orbit_normal,site_direction)),0,1)).
    if plane_error <= pdi_config["plane_tolerance"] {
        return lex("valid",true,"needed",false,"plane_error",plane_error,"pass_ut",pass["ut"]).
    }
    local normal is orbit_normal-site_direction*vdot(orbit_normal,site_direction).
    if normal:mag < 0.01 { return lex("valid",false,"reason","target_plane_degenerate"). }
    local plan is pos_plan_inclination(0,"Nearest",pdi_config["node_lead_time"],pdi_to_raw(normal:normalized,frame)).
    if not plan["valid"] { return plan. }
    local duration is pdi_node_duration(plan["node"],vehicle).
    if duration > ship:orbit:period*pdi_config["maximum_plane_burn_fraction"] {
        remove plan["node"].
        return lex("valid",false,"reason","plane_change_burn_too_long").
    }
    plan:add("needed",true).
    plan:add("plane_error",plane_error).
    plan:add("pass_ut",pass["ut"]).
    return plan.
}

function pdi_trim_periapsis {
    parameter maneuver, target_altitude.
    set maneuver:prograde to 0.
    if maneuver:orbit:periapsis <= target_altitude { return false. }
    local speed is velocityat(ship,maneuver:time-0.01):orbit:mag.
    local lower is 0.
    local upper is speed*0.85.
    set maneuver:prograde to -upper.
    if maneuver:orbit:periapsis > target_altitude { return false. }
    local i is 0.
    until i >= 40 {
        local trial is (lower+upper)/2.
        set maneuver:prograde to -trial.
        if abs(maneuver:orbit:periapsis-target_altitude) < 5 { return true. }
        if maneuver:orbit:periapsis > target_altitude { set lower to trial. }
        else { set upper to trial. }
        set i to i+1.
    }
    return false.
}

function pdi_node_radius_crossing {
    parameter maneuver, radius.
    // Bracket only the descending leg from the burn to the periapsis, then refine
    // using the actual node delta-v above. The periapsis time comes from the state
    // after the burn: around Gilly NODE:ORBIT:ETA did not bracket it (flight 846).
    local left_ut is maneuver:time+0.1.
    local burnt_state is pdi_node_raw_state(maneuver,left_ut).
    if not burnt_state["valid"] { return -1. }
    local fall_time is pdi_time_to_periapsis(burnt_state["r"],burnt_state["v"],ship:body:mu).
    if fall_time <= 0 { return -1. }
    local right_ut is left_ut+fall_time.
    pdi_planning_status("intercept","finding the descending landing-altitude crossing").
    local left_state is pdi_node_raw_state(maneuver,left_ut).
    local right_state is pdi_node_raw_state(maneuver,right_ut).
    if not left_state["valid"] or not right_state["valid"] or left_state["r"]:mag <= radius or right_state["r"]:mag > radius {
        flight_log_event("pdi_intercept_missing","radius="+round(radius)+"|start="+round(left_state["r"]:mag)+
            "|lowest="+round(right_state["r"]:mag)+"|fall_time="+round(fall_time,1)+
            "|node_eta="+round(maneuver:time-time:seconds,1)+"|orbit_eta="+round(maneuver:orbit:eta:periapsis,1)+
            "|node_periapsis="+round(maneuver:orbit:periapsis)).
        return -1.
    }
    local iteration is 0.
    until iteration >= 26 or right_ut-left_ut < 0.02 {
        local mid_ut is (left_ut+right_ut)/2.
        local mid_state is pdi_node_raw_state(maneuver,mid_ut).
        if mid_state["r"]:mag > radius { set left_ut to mid_ut. }
        else { set right_ut to mid_ut. }
        if mod(iteration,6) = 0 {
            pdi_planning_status("intercept","refinement "+(iteration+1)+"/26").
            wait 0.
        }
        set iteration to iteration+1.
    }
    return (left_ut+right_ut)/2.
}

function pdi_burn_guess {
    parameter state, vehicle.
    local gravity is vehicle["mu"]/state["r"]:mag^2.
    local acceleration is vehicle["thrust"]/state["mass"].
    local lateral_accel is sqrt(max(0.01,acceleration^2-gravity^2)).
    return vehicle["ve"]/lateral_accel*(1-constant:e^(-state["v"]:mag/vehicle["ve"])).
}

function pdi_find_ignition {
    parameter landing_target, vehicle, pdi_config, maneuver, earliest_ut, impact_ut, planned_mass.
    local impact_state is pdi_node_state(maneuver,impact_ut,planned_mass).
    local guess is pdi_burn_guess(impact_state,vehicle).
    // On a very small moon (Gilly, 17 m/s) two burn times before the ground is already below the hand-over height.
    local handover_time is pdi_config["handover_altitude"]/max(1,impact_state["v"]:mag).
    local lower_ut is max(earliest_ut,impact_ut-max(2*guess,8*handover_time)).
    local upper_ut is impact_ut-max(max(20,0.3*guess),2*handover_time).
    local best is lex("valid",false,"reason","no_feasible_powered_descent","score",1e9,"attempts",0).
    if upper_ut <= lower_ut { return best. }
    // Evaluate every configured starting point.  A candidate that converges
    // first is not necessarily the best one: retain all validated candidates
    // and rank them by arrival accuracy, clearance, throttle and burn time.
    // The quadratic law wants to start earlier than the shortest burn.
    local candidate_fractions is list(0.6,0.45,0.75,0.3,0.1).
    local candidate_count is min(pdi_config["ignition_candidates"],candidate_fractions:length).
    local i is 0.
    pdi_planning_status("ignition","trying up to "+candidate_count+" nearby powered-descent candidates").
    until i >= candidate_count {
        local ignition_ut is lower_ut+(upper_ut-lower_ut)*candidate_fractions[i].
        pdi_planning_status("ignition","candidate "+(i+1)+"/"+candidate_count+"; solving powered descent").
        wait 0.
        local state is pdi_node_state(maneuver,ignition_ut,planned_mass).
        local solve is pdi_descent_solve(state,landing_target,vehicle,pdi_config).
        local quadratic is solve:haskey("law").
        set best["attempts"] to i+1.
        if solve["valid"] and solve["converged"] and solve["command_throttle"] <= 0.98 {
            pdi_planning_status("ignition","candidate "+(i+1)+"/"+candidate_count+" converged; validating terrain and arrival").
            // Validate at finer resolution before accepting a plan.
            local prediction is solve["prediction"].
            if not quadratic {
                set prediction to pdi_predict_powered(state,vehicle,solve["tgo"],solve["command_throttle"],solve["lambda"],solve["lambda_dot"],solve["jol"],pdi_config["predictor_steps"]*3).
            }
            local arrival is pdi_target_at(landing_target,ignition_ut+solve["tgo"]).
            local position_error is (prediction["r"]-arrival["r"]):mag.
            local velocity_error is (prediction["v"]-arrival["v"]):mag.
            local clearance is pdi_path_clearance(prediction["path"],ignition_ut,pdi_config).
            local coast_path is list().
            local j is 0.
            until j > 16 {
                local sample_ut is earliest_ut+(ignition_ut-earliest_ut)*j/16.
                local sample_state is pdi_node_state(maneuver,sample_ut,planned_mass).
                coast_path:add(lex("t",sample_ut-earliest_ut,"r",sample_state["r"])).
                set j to j+1.
            }
            set clearance to min(clearance,pdi_path_clearance(coast_path,earliest_ut,pdi_config)).
            // The quadratic law keeps correcting; its coarse prediction ends a few m/s off.
            if clearance >= pdi_config["terrain_margin"] and position_error < 100 and (quadratic or velocity_error < 2) {
                // Lower is better.  Clearance is a safety margin, while the
                // remaining terms prefer an accurate, efficient arrival.
                local arrival_score is position_error/100+velocity_error/2.
                if quadratic { set arrival_score to (state["mass"]-prediction["mass"])/state["mass"]*10-10. }
                // Its plan has the thrust to spare already; UPFG has one throttle that must stay low.
                local throttle_score is solve["command_throttle"].
                if quadratic { set throttle_score to 0. }
                local score is arrival_score+throttle_score+
                    max(0,pdi_config["terrain_margin"]*2-clearance)/max(1,pdi_config["terrain_margin"])+
                    solve["tgo"]/max(1,guess)*0.1.
                flight_log_event("pdi_ignition_candidate","index="+(i+1)+"|valid=true|converged=true|score="+score+
                    "|clearance="+clearance+"|position_error="+position_error+"|velocity_error="+velocity_error+
                    "|throttle="+solve["command_throttle"]+"|ignition_ut="+ignition_ut).
                if not best["valid"] or score < best["score"] {
                    set best to lex("valid",true,"reason","powered_descent_ready","score",score,"ignition_ut",ignition_ut,
                        "arrival_ut",ignition_ut+solve["tgo"],"impact_ut",impact_ut,"solution",solve,"clearance",clearance,
                        "position_error",position_error,"velocity_error",velocity_error,"state",state,"attempts",i+1).
                    pdi_planning_status("ignition","candidate "+(i+1)+"/"+candidate_count+" is current best; continuing evaluation").
                }else{
                    pdi_planning_status("ignition","candidate "+(i+1)+"/"+candidate_count+" valid but not best").
                }
            }else{
                pdi_planning_status("ignition","candidate "+(i+1)+"/"+candidate_count+" rejected by terrain or final-state validation").
                flight_log_event("pdi_ignition_candidate","index="+(i+1)+"|valid=false|converged=true|reason=validation_failed|clearance="+
                    clearance+"|position_error="+position_error+"|velocity_error="+velocity_error+"|ignition_ut="+ignition_ut).
            }
        }else if solve["valid"] and solve["converged"] {
            pdi_planning_status("ignition","candidate "+(i+1)+"/"+candidate_count+" rejected: commanded throttle above 98%").
            flight_log_event("pdi_ignition_candidate","index="+(i+1)+"|valid=false|converged=true|reason=throttle_limit|throttle="+
                solve["command_throttle"]+"|ignition_ut="+ignition_ut).
        }else{
            pdi_planning_status("ignition","candidate "+(i+1)+"/"+candidate_count+": "+solve["reason"]).
            flight_log_event("pdi_ignition_candidate","index="+(i+1)+"|valid="+solve["valid"]+"|converged="+solve["converged"]+
                "|reason="+solve["reason"]+"|ignition_ut="+ignition_ut).
        }
        set i to i+1.
        wait 0.
    }
    set best["attempts"] to candidate_count.
    return best.
}

function pdi_plan_deorbit {
    parameter landing_target, landing_altitude, vehicle, pdi_config, convenient is false.
    local result is lex("valid",false,"reason","deorbit_unsolved").
    if hasnode { set result["reason"] to "existing_maneuver_nodes". return result. }
    local orbit_period is ship:orbit:period.
    local pass is pdi_next_site_pass(landing_target,time:seconds+pdi_config["node_lead_time"]+orbit_period/2).
    local node_ut is max(time:seconds+pdi_config["node_lead_time"],pass["ut"]-orbit_period*0.37).
    if convenient { set node_ut to time:seconds+pdi_config["node_lead_time"]. }
    local maneuver is node(node_ut,0,0,0).
    add maneuver.
    pdi_planning_status("de-orbit","node created; matching periapsis and target timing").
    wait 0.
    local impact_ut is -1.
    local iteration is 0.
    local aim_error is 1e9.
    until iteration >= pdi_config["node_time_iterations"] {
        pdi_planning_status("de-orbit","timing iteration "+(iteration+1)+"/"+pdi_config["node_time_iterations"]).
        if not pdi_trim_periapsis(maneuver,landing_altitude-pdi_config["deorbit_depth"]) {
            remove maneuver.
            set result["reason"] to "deorbit_periapsis_unsolved".
            return result.
        }
        set impact_ut to pdi_node_radius_crossing(maneuver,ship:body:radius+landing_altitude).
        if impact_ut < 0 { remove maneuver. set result["reason"] to "no_descending_intercept". return result. }
        local planned_mass is ship:mass*constant:e^(-maneuver:deltav:mag/vehicle["ve"]).
        local impact_state is pdi_node_state(maneuver,impact_ut,planned_mass).
        local orbit_normal is pdi_cross(impact_state["r"],impact_state["v"]):normalized.
        local burn_guess is pdi_burn_guess(impact_state,vehicle).
        local advance is min(0.4,0.55*impact_state["v"]:mag*burn_guess/impact_state["r"]:mag).
        local predicted_stop is pdi_rotate(impact_state["r"],orbit_normal,-advance*constant:radtodeg).
        if convenient {
            // Choose a site before the ballistic impact by the estimated
            // braking displacement, then solve the same guided landing.
            local frame is pdi_frame().
            local fixed_stop is pdi_rotate(predicted_stop,V(0,0,1),-(impact_ut-frame["ut"])*frame["omega"]*constant:radtodeg).
            local site is ship:body:geopositionof(pdi_to_raw(fixed_stop,frame)+ship:body:position).
            set landing_altitude to site:terrainheight.
            set landing_target to pdi_live_target(site,landing_altitude,pdi_config).
            result:add("site",site).
            result:add("altitude",landing_altitude).
            break.
        }
        local arrival is pdi_target_at(landing_target,impact_ut).
        local angle is arctan2(vdot(orbit_normal,pdi_cross(predicted_stop,arrival["r"])),vdot(predicted_stop,arrival["r"])).
        set aim_error to abs(angle)*constant:degtorad*ship:body:radius.
        if aim_error < 500 { break. }
        local angular_rate is pdi_cross(impact_state["r"],impact_state["v"]):mag/impact_state["r"]:mag^2.
        set angular_rate to angular_rate-landing_target["omega"]*vdot(orbit_normal,V(0,0,1)).
        if abs(angular_rate) < 0.000001 { break. }
        local correction is pdi_clamp(angle*constant:degtorad/angular_rate,-orbit_period/8,orbit_period/8).
        local next_ut is maneuver:time+correction.
        if next_ut < time:seconds+pdi_config["node_lead_time"] { set next_ut to next_ut+orbit_period. }
        set maneuver:time to next_ut.
        set iteration to iteration+1.
        wait 0.
    }
    // Recompute after the final timing edit, including a non-converged search.
    if not pdi_trim_periapsis(maneuver,landing_altitude-pdi_config["deorbit_depth"]) {
        remove maneuver. return result.
    }
    set impact_ut to pdi_node_radius_crossing(maneuver,ship:body:radius+landing_altitude).
    local duration is pdi_node_duration(maneuver,vehicle).
    if impact_ut < 0 or duration > orbit_period*pdi_config["maximum_node_burn_fraction"] {
        remove maneuver. set result["reason"] to "deorbit_burn_or_intercept_invalid". return result.
    }
    local planned_mass is ship:mass*constant:e^(-maneuver:deltav:mag/vehicle["ve"]).
    local plan is pdi_find_ignition(landing_target,vehicle,pdi_config,maneuver,maneuver:time+duration/2+30,impact_ut,planned_mass).
    if not plan["valid"] { remove maneuver. set result["reason"] to plan["reason"]. return result. }
    set result["valid"] to true.
    set result["reason"] to "deorbit_and_pdi_ready".
    result:add("node",maneuver).
    result:add("pdi",plan).
    result:add("target",landing_target).
    result:add("impact_ut",impact_ut).
    return result.
}

function pdi_node_duration {
    parameter maneuver, vehicle.
    if vehicle["thrust"] <= 0 { return 1e9. }
    return ship:mass*vehicle["ve"]/vehicle["thrust"]*(1-constant:e^(-maneuver:deltav:mag/vehicle["ve"])).
}

// Same spherical step as get_geoposition_along_heading, kept here so a direct
// vacuum-landing run does not depend on the runway navigation library.
function pdi_pad_offset {
    parameter origin, heading_deg, distance_m.
    local angular_deg is distance_m/ship:body:radius*constant:radtodeg.
    local start_lat is origin:lat.
    local new_lat is arcsin(max(-1,min(1,
        sin(start_lat)*cos(angular_deg)+cos(start_lat)*sin(angular_deg)*cos(heading_deg)))).
    local longitude_offset is arctan2(
        sin(heading_deg)*sin(angular_deg)*cos(start_lat),
        cos(angular_deg)-sin(start_lat)*sin(new_lat)).
    local new_lng is origin:lng+longitude_offset.
    until new_lng >= -180 and new_lng <= 180 {
        if new_lng > 180 { set new_lng to new_lng-360. }
        if new_lng < -180 { set new_lng to new_lng+360. }
    }
    return latlng(new_lat,new_lng).
}

// Short pad along the landing heading. Centerline slope, chord roughness, and
// water follow landing_measure_strip. A few stations cover the pitch-over.
function pdi_measure_pad {
    parameter origin, heading_deg, pdi_config.
    local length_m is pdi_config["pad_length"].
    local half_width is pdi_config["pad_half_width"].
    local readings is list().
    local wet is false.
    if not ship:body:hassolidsurface or length_m <= 0 or ship:body:radius < 1 {
        return pdi_pad_verdict(length_m,readings,false,pdi_config["pad_max_slope"],pdi_config["pad_max_roughness"]).
    }
    local far is pdi_pad_offset(origin,heading_deg,length_m).
    local lng_gap is far:lng-origin:lng.
    until lng_gap >= -180 and lng_gap <= 180 {
        if lng_gap > 180 { set lng_gap to lng_gap-360. }
        if lng_gap < -180 { set lng_gap to lng_gap+360. }
    }
    // A collapsed baseline has no measurable slope, so the site is rejected.
    if abs(far:lat-origin:lat) < 0.0000001 and abs(lng_gap) < 0.0000001 {
        return pdi_pad_verdict(length_m,readings,false,pdi_config["pad_max_slope"],pdi_config["pad_max_roughness"]).
    }
    local stations is 4.
    local station is 0.
    local along is 0.
    local centre is origin.
    local point is origin.
    local height is 0.
    until station > stations {
        set along to length_m.
        if station < stations { set along to length_m*station/stations. }
        set centre to origin.
        if along > 0 { set centre to pdi_pad_offset(origin,heading_deg,along). }
        for offset_heading in list(-90,0,90) {
            set point to centre.
            if offset_heading <> 0 { set point to pdi_pad_offset(centre,heading_deg+offset_heading,half_width). }
            set height to point:terrainheight.
            // Same water test as landing_measure_strip.
            if ship:body:hasocean and height < 1 { set wet to true. }
            readings:add(lex("along",along,"height",height,"centerline",offset_heading = 0)).
        }
        set station to station+1.
    }
    return pdi_pad_verdict(length_m,readings,wet,pdi_config["pad_max_slope"],pdi_config["pad_max_roughness"]).
}
