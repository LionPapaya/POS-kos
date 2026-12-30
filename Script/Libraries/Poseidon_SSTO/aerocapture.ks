// Arrival from another body: which periapsis lets the atmosphere catch Poseidon, the small burn
// far out that sets it, the braking burn before a pass that would be too hot, and the engine
// burn that saves a pass that came out too fast.
// Needs heat.ks, aerobrake.ks (predictor), node_executor.ks and lib_orbital_nodes.ks.

global aerocapture_flight is lex(
    "middle_bank",80,        // deg: the bank planned for the pass, so that both more and less remain
    "solve_seconds",45,      // real seconds for the whole periapsis search
    "resolution_m",250,
    "lead_s",240,            // time to turn before the correction burn
    "minimum_eta_s",1500,    // closer in, the pass is flown with the periapsis it has
    "least_dv",0.15,
    // Forecast heat of the planned pass, as a share of a limit, above which the NERVs brake first. The model of the
    // shut airbrakes reads 15 % hot: at 1.12 no part passed 0.95 of its limit (flights 1171, 1172, 1177); at 1.28 the
    // wing skins passed 1.0 and the craft broke up (flight 1181).
    "heat_limit",1.14,
    "heat_per_speed",0.00053, // how much one m/s less at the interface cools the pass
    "least_brake",30,         // m/s
    "brake_clear_s",150,      // from the end of the braking burn to the interface: turn round, settle
    "reserve_lf",250,         // units kept for the periapsis raise and the way home
    "bound_share",0.6).      // of the sphere of influence: how low a rescue burn brings the apoapsis

// Periapsis radius of the orbit with this specific energy and angular momentum, bound or not.
function aerocapture_periapsis_radius {
    parameter energy, momentum, mu.
    return (momentum^2/mu)/(1+sqrt(max(0,1+2*energy*momentum^2/mu^2))).
}

// The state at the top of the atmosphere, had this arrival the periapsis PE_M. Same plane, and the same energy or
// SLOWER m/s less at the top.
function aerocapture_entry {
    parameter pe_m, top, slower is 0.
    local mu is ship:body:mu.
    local place is ship:position-ship:body:position.
    local energy is ship:velocity:orbit:sqrmagnitude/2-mu/place:mag.
    local low_radius is ship:body:radius+pe_m.
    local top_radius is ship:body:radius+top.
    if slower > 0 { set energy to aerocapture_slower_energy(energy,slower,top_radius). }
    local momentum is low_radius*sqrt(max(0,2*(energy+mu/low_radius))).
    local speed is sqrt(max(0,2*(energy+mu/top_radius))).
    local level_speed is momentum/top_radius.
    local plane_axis is vcrs(place,ship:velocity:orbit):normalized.
    // Entered where the present orbit would, or above its periapsis if it stays outside.
    local entry_eta is aerobrake_time_to_radius(top_radius).
    if entry_eta < 0 { set entry_eta to ship:orbit:eta:periapsis. }
    local radial is (positionat(ship,time:seconds+entry_eta)-ship:body:position):normalized.
    local level is vcrs(plane_axis,radial):normalized.
    local orbital_velocity is level*level_speed-radial*sqrt(max(0,speed^2-level_speed^2)).
    local position is radial*top_radius.
    return lex("simtime",0,"position",position,"velocity",orbital_velocity,
        "surfvel",orbital_velocity-vcrs(ship:body:angularvel,position),"altitude",top,"latlong",ship:geoposition).
}

// Specific energy of an orbit that crosses TOP_RADIUS SLOWER m/s slower than the one with ENERGY.
function aerocapture_slower_energy {
    parameter energy, slower, top_radius.
    local mu is ship:body:mu.
    return max(0,sqrt(max(0,2*(energy+mu/top_radius)))-slower)^2/2-mu/top_radius.
}

// Exit of a whole pass at one bank: lex("outcome","ap","heat" (highest share of a temperature limit)). The outcomes are those of the predictor.
function aerocapture_pass {
    parameter pe_m, bank, options.
    local job is aerobrake_prediction_begin(aerobrake_prediction_tracker(),bank,0,true,kuniverse:realtime,options).
    set job["state"] to aerocapture_entry(pe_m,ship:body:atm:height,choose options["slower"] if options:haskey("slower") else 0).
    set job["status"] to "running".
    set job["outcome"] to "running".
    set job["entered"] to false.
    // With less energy than an orbit from the surface to the top of the air it does not come out again. Followed to the
    // ground, such a pass used up the time of its solve (flight 1185: no plan for the second pass from 5,000 km).
    local lost_energy is -ship:body:mu/(2*ship:body:radius+ship:body:atm:height).
    until job["status"] <> "running" {
        aerobrake_prediction_step(job).
        local now_at is job["state"].
        if job["status"] = "running" and now_at["velocity"]:sqrmagnitude/2-ship:body:mu/now_at["position"]:mag < lost_energy {
            set job["status"] to "stays in the air".
            set job["outcome"] to "stuck".
        }
        wait 0.
    }
    return lex("outcome",job["outcome"],"ap",job["apoapsis"],"heat",job["heat"]["peak"]).
}

// Above 0 when the pass comes out too high or not at all, below 0 when too low or not out again.
function aerocapture_error {
    parameter exit_state, target_ap.
    if exit_state["outcome"] = "escape" { return 1e9. }
    if exit_state["outcome"] = "impact" or exit_state["outcome"] = "stuck" { return -1e9. }
    return exit_state["ap"]-target_ap.
}

// The periapsis whose pass at the middle bank ends at TARGET_AP, and what the full bank range
// makes of it. Returns lex("ok","text","pe","up" (exit with the lift up),"down" (lift down)).
function aerocapture_plan {
    parameter target_ap, options, stopped is { return false. }.
    local result is lex("ok",false,"text","","pe",0,"up",lex(),"down",lex(),"solves",0,"heat",0,"planned_heat",0).
    local top is ship:body:atm:height.
    local deadline is kuniverse:realtime+aerocapture_flight["solve_seconds"].
    local middle is aerocapture_flight["middle_bank"].
    local low_pe is top*0.15.
    local high_pe is top*0.97.
    if aerocapture_error(aerocapture_pass(high_pe,middle,options),target_ap) < 0 {
        set result["text"] to "The arrival is already slow enough at any periapsis.".
        return result.
    }
    until high_pe-low_pe < aerocapture_flight["resolution_m"] or kuniverse:realtime > deadline or stopped:call() {
        local middle_pe is (low_pe+high_pe)/2.
        local exit_state is aerocapture_pass(middle_pe,middle,options).
        set result["solves"] to result["solves"]+1.
        if exit_state["outcome"] = "timeout" { set result["text"] to "The prediction ran out of time.". return result. }
        if aerocapture_error(exit_state,target_ap) > 0 { set high_pe to middle_pe. } else { set low_pe to middle_pe. }
    }
    if high_pe-low_pe > 4*aerocapture_flight["resolution_m"] { set result["text"] to "The search was not finished.". return result. }
    set result["pe"] to (low_pe+high_pe)/2.
    set result["planned_heat"] to aerocapture_pass(result["pe"],middle,options)["heat"].
    set result["up"] to aerocapture_pass(result["pe"],0,options).
    set result["down"] to aerocapture_pass(result["pe"],120,options).
    set result["ok"] to aerocapture_error(result["up"],target_ap) > 0 and aerocapture_error(result["down"],target_ap) < 0.
    set result["heat"] to max(result["up"]["heat"],result["down"]["heat"]).
    if not result["ok"] { set result["text"] to "No periapsis leaves room to steer.". }
    return result.
}

// Level speed change at BURN_UT that moves the periapsis to PE_M. The radial speed stays.
function aerocapture_correction {
    parameter pe_m, burn_ut.
    local mu is ship:body:mu.
    local place is positionat(ship,burn_ut)-ship:body:position.
    local burn_velocity is velocityat(ship,burn_ut):orbit.
    local radial is place:normalized.
    local level is vxcl(radial,burn_velocity).
    local radial_speed is vdot(burn_velocity,radial).
    local wanted is ship:body:radius+pe_m.
    local slow is 0.
    local fast is level:mag+max(200,level:mag).
    for step_number in range(0,50) {
        local middle is (slow+fast)/2.
        local energy is (radial_speed^2+middle^2)/2-mu/place:mag.
        if aerocapture_periapsis_radius(energy,middle*place:mag,mu) > wanted { set fast to middle. } else { set slow to middle. }
    }
    return level:normalized*((slow+fast)/2-level:mag).
}

// Slows down along the path so that the apoapsis comes to AP_M.
function aerocapture_brake {
    parameter ap_m, burn_ut.
    local mu is ship:body:mu.
    local place is positionat(ship,burn_ut)-ship:body:position.
    local burn_velocity is velocityat(ship,burn_ut):orbit.
    local wanted is ship:body:radius+ap_m.
    local low is 0.
    local high is 1.
    for step_number in range(0,40) {
        local share is (low+high)/2.
        local energy is (burn_velocity:mag*share)^2/2-mu/place:mag.
        local momentum is vcrs(place,burn_velocity):mag*share.
        local too_high is energy >= 0.
        if not too_high {
            local sma is -mu/(2*energy).
            set too_high to sma*(1+sqrt(max(0,1-momentum^2/(mu*sma)))) > wanted.
        }
        if too_high { set high to share. } else { set low to share. }
    }
    return burn_velocity*((low+high)/2-1).
}

// Speed change at BURN_UT after which the craft meets the top of the atmosphere SLOWER m/s slower, on its way to PE_M.
function aerocapture_slow_change {
    parameter pe_m, slower, burn_ut.
    local mu is ship:body:mu.
    local place is positionat(ship,burn_ut)-ship:body:position.
    local burn_velocity is velocityat(ship,burn_ut):orbit.
    local energy is aerocapture_slower_energy(burn_velocity:sqrmagnitude/2-mu/place:mag,slower,ship:body:radius+ship:body:atm:height).
    local low_radius is ship:body:radius+pe_m.
    local level_speed is low_radius*sqrt(max(0,2*(energy+mu/low_radius)))/place:mag.
    local radial is place:normalized.
    return vxcl(radial,burn_velocity):normalized*level_speed-
        radial*sqrt(max(0,2*(energy+mu/place:mag)-level_speed^2))-burn_velocity.
}

// What the NERVs can do: lex("isp","thrust","dv" (keeps the reserve)).
function aerocapture_engines {
    local isp is 0.
    local thrust is 0.
    for nerv_part in ship:partstitledpattern("LV-N") {
        set thrust to thrust+nerv_part:possiblethrustat(0).
        set isp to max(isp,nerv_part:vacuumisp).
    }
    local spare_mass is max(0,ship:liquidfuel-aerocapture_flight["reserve_lf"])*0.005.
    return lex("isp",isp,"thrust",thrust,"dv",isp*constant:g0*ln(ship:mass/(ship:mass-spare_mass))).
}

// How much slower the craft must arrive so that the planned pass stays below the heat limit.
// Returns lex("slower" (0: fast enough as it is),"plan").
function aerocapture_cool_plan {
    parameter first_plan, target_ap, options, stopped is { return false. }.
    local slower is 0.
    local plan is first_plan.
    local slower_options is options:copy.
    for attempt in range(0,4) {
        local excess is plan["planned_heat"]-aerocapture_flight["heat_limit"].
        if excess <= 0 or stopped:call() { break. }
        local more is (excess+0.005)/aerocapture_flight["heat_per_speed"].
        if slower = 0 and more < aerocapture_flight["least_brake"] { break. }
        set slower_options["slower"] to slower+more.
        local slower_plan is aerocapture_plan(target_ap,slower_options,stopped).
        flight_log_event("aerocapture_cool_plan","slower="+round(slower+more,1)+"|ok="+slower_plan["ok"]+"|text="+slower_plan["text"]+
            "|pe="+round(slower_plan["pe"])+"|planned_heat="+round(slower_plan["planned_heat"],3)).
        if not slower_plan["ok"] { break. }
        set slower to slower+more.
        set plan to slower_plan.
    }
    return lex("slower",slower,"plan",plan).
}

// Too fast for the heat limits: brakes with the NERVs shortly before the atmosphere, where a burn takes off the most.
// Returns "" or why the pass is flown hotter than planned.
function aerocapture_brake_first {
    parameter cool, entry_ut, report, stopped is { return false. }.
    local engines_now is aerocapture_engines().
    if engines_now["thrust"] <= 0 or engines_now["isp"] <= 0 { return "no NERV thrust to brake first". }
    local exhaust is engines_now["isp"]*constant:g0.
    local slower is cool["slower"].
    local pe_m is cool["plan"]["pe"].
    local shortfall is "".
    local burn_s is 0.
    local burn_ut is entry_ut-aerocapture_flight["brake_clear_s"].
    local change is V(0,0,0).
    // The burn is centred BURN_S/2 earlier, which makes it a little larger; and it has to fit the fuel.
    for attempt in range(0,6) {
        set burn_ut to entry_ut-aerocapture_flight["brake_clear_s"]-burn_s/2.
        set change to aerocapture_slow_change(pe_m,slower,burn_ut).
        if change:mag > engines_now["dv"] {
            set shortfall to "not enough fuel to brake for the heat limits".
            set slower to slower*0.95*engines_now["dv"]/change:mag.
            set change to aerocapture_slow_change(pe_m,slower,burn_ut).
        }
        set burn_s to ship:mass*exhaust/engines_now["thrust"]*(1-constant:e^(-change:mag/exhaust)).
    }
    flight_log_event("aerocapture_brake_first","slower="+round(slower,1)+"|wanted="+round(cool["slower"],1)+"|dv="+round(change:mag,1)+
        "|available="+round(engines_now["dv"])+"|burn_s="+round(burn_s,1)+"|pe="+round(pe_m)+"|entry_in_s="+round(entry_ut-time:seconds)+
        "|planned_heat="+round(cool["plan"]["planned_heat"],3)).
    if slower < aerocapture_flight["least_brake"] { return shortfall. }
    if burn_ut-burn_s/2 < time:seconds+60 { return "too close for the braking burn". }
    if stopped:call() { return "stopped". }
    hudtext("Too fast for the heat limits: braking "+round(change:mag)+" m/s before the atmosphere",10,2,20,yellow,false).
    report:call("Too fast: braking "+round(change:mag)+" m/s before the atmosphere").
    if not aerocapture_burn(change,burn_ut,"arrival_brake") { return "the braking burn stopped early". }
    return shortfall.
}

// One NERV burn, with the assistant's own steering let go for it. True when it was flown to its end.
function aerocapture_burn {
    parameter delta_velocity, burn_ut, purpose.
    flight_log_event("aerocapture_burn","purpose="+purpose+"|dv="+round(delta_velocity:mag,2)+"|in_s="+round(burn_ut-time:seconds)+
        "|periapsis="+round(ship:periapsis)+"|eccentricity="+round(ship:orbit:eccentricity,4)).
    aerobrake_release().
    until not hasnode { remove nextnode. wait 0. }
    pos_node_from_vector(burn_ut,delta_velocity).
    wait 0.
    nervson().
    rapiersoff().
    local flown is pos_execute_node().
    until not hasnode { remove nextnode. wait 0. }
    nervsoff().
    aerobrake_resume().
    flight_log_event("aerocapture_burn_done","purpose="+purpose+"|completed="+flown+"|periapsis="+round(ship:periapsis)+
        "|apoapsis="+round(aerobrake_closed_ap())+"|eccentricity="+round(ship:orbit:eccentricity,4)+"|lf="+round(ship:liquidfuel,1)).
    return flown.
}

// Before the pass: finds the periapsis and burns for it. Returns "" or why the pass is flown as it is.
function aerocapture_prepare {
    parameter target_ap, options, report, stopped is { return false. }.
    local entry_eta is aerobrake_time_to_radius(ship:body:radius+ship:body:atm:height).
    if entry_eta < 0 { set entry_eta to ship:orbit:eta:periapsis. }
    if entry_eta < aerocapture_flight["minimum_eta_s"] { return "too close for a correction burn". }
    report:call("Looking for the periapsis that captures").
    local plan is aerocapture_plan(target_ap,options,stopped).
    flight_log_event("aerocapture_plan","ok="+plan["ok"]+"|text="+plan["text"]+"|pe="+round(plan["pe"])+"|now="+round(ship:periapsis)+
        "|target_ap="+round(target_ap)+"|solves="+plan["solves"]+"|heat="+round(plan["heat"],3)+"|planned_heat="+round(plan["planned_heat"],3)+"|entry_in_s="+round(entry_eta)+
        "|lift_up="+(choose plan["up"]["outcome"]+":"+round(plan["up"]["ap"]) if plan["up"]:length > 0 else "none")+
        "|lift_down="+(choose plan["down"]["outcome"]+":"+round(plan["down"]["ap"]) if plan["down"]:length > 0 else "none")).
    if stopped:call() { return "stopped". }
    if not plan["ok"] { return plan["text"]. }
    report:call("Checking the heat of the pass").
    local cool is aerocapture_cool_plan(plan,target_ap,options,stopped).
    if stopped:call() { return "stopped". }
    if cool["slower"] = 0 and plan["planned_heat"] > heat_config["warn"] {
        hudtext("HEAT: this capture brings a part to "+round(100*plan["planned_heat"])+" % of its limit",10,2,22,red,false).
    }
    local burn_ut is time:seconds+aerocapture_flight["lead_s"].
    local correction is aerocapture_correction(plan["pe"],burn_ut).
    if correction:mag >= aerocapture_flight["least_dv"] {
        report:call("Setting periapsis "+round(plan["pe"]/1000,1)+" km, "+round(correction:mag,1)+" m/s").
        if not aerocapture_burn(correction,burn_ut,"arrival_periapsis") { return "the correction burn stopped early". }
    }
    if cool["slower"] = 0 { return "". }
    set entry_eta to aerobrake_time_to_radius(ship:body:radius+ship:body:atm:height).
    if entry_eta < 0 { return "no entry left to brake for". }
    local problem is aerocapture_brake_first(cool,time:seconds+entry_eta,report,stopped).
    if problem <> "" { hudtext("HEAT: "+problem+". This pass can destroy the craft",12,2,24,red,false). }
    return problem.
}

// After a pass that did not catch: brakes with the NERVs at once, while Poseidon is still low and fast.
function aerocapture_rescue {
    local goal is ship:body:soiradius*aerocapture_flight["bound_share"]-ship:body:radius.
    local burn_ut is time:seconds+45.
    return aerocapture_burn(aerocapture_brake(goal,burn_ut),burn_ut,"rescue").
}
