// Incremental aerobraking preview. No flight controls or shared sim settings
// are changed here. The caller services DAP and cancellation before each step.
// Also: conic timing to the atmosphere interface, the aerocapture/campaign
// bank predictor-corrector and the NERV apsis-burn helper.
function aerobrake_prediction_tracker {
    return lex("bank",0,"aoa",0,"schedule",true,"changed_at",0,
        "reference_bank",0,"reference_aoa",0,"reference_schedule",true,
        "last_start",-1,"heat_pass",-1,"heat_grade",0).
}

function aerobrake_prediction_due {
    parameter tracker, bank, aoa, schedule, now.
    if bank <> tracker["bank"] or aoa <> tracker["aoa"] or schedule <> tracker["schedule"] {
        set tracker["bank"] to bank.
        set tracker["aoa"] to aoa.
        set tracker["schedule"] to schedule.
        set tracker["changed_at"] to now.
    }
    local significant is abs(bank-tracker["reference_bank"]) > 10 or
        (not schedule and abs(aoa-tracker["reference_aoa"]) > 10) or
        schedule <> tracker["reference_schedule"].
    return tracker["last_start"] < 0 or now-tracker["last_start"] >= 20 or
        (significant and now-tracker["changed_at"] >= 2).
}

// options (all optional): analytic_entry (bool), step (s), budget (wall s),
// per_tick (integration steps per call of aerobrake_prediction_step), heun.
// Defaults reproduce the original single-pass preview: 10 s Euler steps,
// one per tick, 2 s wall-time budget, start from the current state.
function aerobrake_prediction_begin {
    parameter tracker, bank, aoa, schedule, now, options is lex().
    set tracker["last_start"] to now.
    set tracker["reference_bank"] to bank.
    set tracker["reference_aoa"] to aoa.
    set tracker["reference_schedule"] to schedule.
    local top is SHIP:BODY:atm:height.
    // Outside the atmosphere the inbound coast is a conic: start the bounded
    // integration at the atmosphere interface instead of Euler-stepping a
    // long (possibly hyperbolic) coast.
    local start_state is current_simstate().
    local start_note is "current".
    if options:haskey("analytic_entry") and options["analytic_entry"] and SHIP:altitude > top {
        local entry is aerobrake_entry_state(top).
        if entry:haskey("state") {
            set start_state to entry["state"].
            set start_note to "entry".
        } else {
            set start_note to entry["reason"].
        }
    }
    local step_s is 10.
    if options:haskey("step") { set step_s to options["step"]. }
    local budget is 2.
    if options:haskey("budget") { set budget to options["budget"]. }
    local per_tick is 1.
    if options:haskey("per_tick") { set per_tick to options["per_tick"]. }
    local heun is false.
    if options:haskey("heun") { set heun to options["heun"]. }
    local job is lex("status","running","state",start_state,
        "bank",bank,"aoa",aoa,"schedule",schedule,"deadline",now+budget,
        "steps",0,"entered",SHIP:altitude < top,
        "top",top,"mu",SHIP:BODY:mu,
        "radius",SHIP:BODY:radius,"angularvel",SHIP:BODY:angularvel,
        "soi",SHIP:BODY:soiradius,
        "apoapsis",0,"periapsis",0,"outcome","running","start",start_note,
        "step_s",step_s,"per_tick",per_tick,"heun",heun,
        "heat",heat_forecast_new(),"heat_wait",0).
    if start_note = "no_entry" {
        // Periapsis above the interface: the pass leaves the orbit unchanged.
        set job["apoapsis"] to SHIP:apoapsis.
        set job["periapsis"] to SHIP:periapsis.
        set job["outcome"] to "no_entry".
        set job["status"] to "no atmosphere entry".
        if SHIP:orbit:eccentricity >= 1 {
            set job["outcome"] to "escape".
            set job["status"] to "escape (unbound)".
        }
    }
    return job.
}

function aerobrake_prediction_matches {
    parameter job, bank, aoa, schedule.
    return job["bank"] = bank and job["schedule"] = schedule and
        (schedule or job["aoa"] = aoa).
}

function aerobrake_prediction_apsis {
    parameter job.
    local state is job["state"].
    local energy is state["velocity"]:sqrmagnitude/2-job["mu"]/state["position"]:mag.
    if energy >= 0 {
        set job["status"] to "escape (unbound)".
        set job["outcome"] to "escape".
        return.
    }
    local momentum is vcrs(state["position"],state["velocity"]).
    local eccentricity is sqrt(max(0,1+2*energy*momentum:sqrmagnitude/job["mu"]^2)).
    local sma is -job["mu"]/(2*energy).
    set job["apoapsis"] to sma*(1+eccentricity)-job["radius"].
    set job["periapsis"] to sma*(1-eccentricity)-job["radius"].
    // A bound orbit reaching past the sphere of influence is still a loss.
    if job["apoapsis"]+job["radius"] >= job["soi"] {
        set job["status"] to "escape (beyond SOI)".
        set job["outcome"] to "escape".
        return.
    }
    set job["status"] to "complete".
    set job["outcome"] to "exit".
}

// Aerodynamic plus gravitational acceleration on one predicted state.
function aerobrake_prediction_accel {
    parameter job, state.
    local aoa is job["aoa"].
    if job["schedule"] { set aoa to AVES["EGAOA"](state["altitude"]). }
    local acceleration is gravitacc(state["position"],job["mu"]).
    if state["altitude"] < job["top"] {
        set acceleration to acceleration + sim_aeroaccel_load(
            state["position"],state["surfvel"],list(aoa,job["bank"]),job["radius"]).
    }
    return acceleration.
}

// Runs job["per_tick"] bounded integration steps (one by default).
function aerobrake_prediction_step {
    parameter job.
    local n is 0.
    until n >= job["per_tick"] or job["status"] <> "running" {
        aerobrake_prediction_single_step(job).
        set n to n+1.
    }
}

function aerobrake_prediction_single_step {
    parameter job.
    if job["status"] <> "running" { return. }
    // Wall time, not game UT: lag and time warp must not extend this budget.
    if KUNIVERSE:REALTIME >= job["deadline"] {
        set job["status"] to "timed out".
        set job["outcome"] to "timeout". return.
    }
    // Independent finite horizon even if the clock stalls or no exit occurs.
    if job["steps"] >= 2000 {
        set job["status"] to "step limit".
        set job["outcome"] to "stuck". return.
    }
    local state is job["state"].
    if state["altitude"] <= 0 or state["surfvel"]:mag < 1 {
        set job["status"] to "impact / stopped".
        set job["outcome"] to "impact". return.
    }
    if state["altitude"] < job["top"] { set job["entered"] to true. }
    local dt is job["step_s"].
    local acceleration is aerobrake_prediction_accel(job,state).
    // Exactly one bounded step; never call the unbounded trajectory solvers.
    local next_state is update_simstate_total_accel(state,acceleration,dt,job["angularvel"],job["radius"]).
    if job["heun"] and (state["altitude"] < job["top"] or next_state["altitude"] < job["top"]) {
        // Heun (trapezoidal) correction: a capture pass crosses several
        // density scale heights per step, where forward Euler drifts.
        local acceleration_end is aerobrake_prediction_accel(job,next_state).
        set next_state to update_simstate_total_accel(state,(acceleration+acceleration_end)/2,
            dt,job["angularvel"],job["radius"]).
    }
    set state to next_state.
    set job["state"] to state.
    set job["steps"] to job["steps"]+1.
    if state["altitude"] < job["top"] {
        set job["entered"] to true.
        // The temperatures along the way, at most every 4 s of the pass: they change slowly.
        set job["heat_wait"] to job["heat_wait"]+dt.
        if job["heat_wait"] >= 4 {
            local heat_aoa is job["aoa"].
            if job["schedule"] { set heat_aoa to AVES["EGAOA"](state["altitude"]). }
            heat_forecast_add(job["heat"],state["altitude"],state["surfvel"]:mag,heat_aoa,job["heat_wait"]).
            set job["heat_wait"] to 0.
        }
    }
    if state["altitude"] <= 0 {
        set job["status"] to "impact / stopped".
        set job["outcome"] to "impact".
    } else if job["entered"] and state["altitude"] >= job["top"] and
        vdot(state["position"],state["velocity"]) > 0 {
        aerobrake_prediction_apsis(job).
    } else if KUNIVERSE:REALTIME >= job["deadline"] {
        set job["status"] to "timed out".
        set job["outcome"] to "timeout".
    }
}

// ---------------------------------------------------------------------------
// Conic timing. kOS true anomaly is 0..360 deg; inbound is the negative half.
// Works for elliptic and hyperbolic orbits, so it does not depend on
// ETA:PERIAPSIS being defined on a hyperbolic patch.
function aerobrake_mean_anomaly {
    parameter ecc, nu_deg.
    if ecc < 1 {
        local ecc_anomaly is 2*arctan2(sqrt(1-ecc)*sin(nu_deg/2),sqrt(1+ecc)*cos(nu_deg/2)).
        return ecc_anomaly*constant:degtorad-ecc*sin(ecc_anomaly).
    }
    local x is sqrt((ecc-1)/(ecc+1))*tan(nu_deg/2).
    set x to max(-0.999999999,min(0.999999999,x)).
    // x = tanh(H/2), so the hyperbolic anomaly H = 2*atanh(x) = ln((1+x)/(1-x)).
    local hyp is ln((1+x)/(1-x)).
    return ecc*(constant:e^hyp-constant:e^(-hyp))/2-hyp.
}

// Seconds until the inbound crossing of target_radius (from the body centre):
// 0 if already inside it on the way in, -1 if the conic never reaches it.
function aerobrake_time_to_radius {
    parameter target_radius.
    local o is SHIP:orbit.
    local ecc is max(0.000001,o:eccentricity).
    if abs(ecc-1) < 0.000001 { set ecc to 1.000001. }
    local sma is o:semimajoraxis.
    local mu is SHIP:BODY:mu.
    local p is sma*(1-ecc*ecc).
    if p <= 0 { return -1. }
    local rp is p/(1+ecc).
    if target_radius <= rp { return -1. }
    local nu is o:trueanomaly.
    if nu > 180 { set nu to nu-360. }
    local current_radius is SHIP:altitude+SHIP:BODY:radius.
    if current_radius <= target_radius and nu < 0 { return 0. }
    local cos_t is (p/target_radius-1)/ecc.
    local nu_t is -arccos(max(-1,min(1,cos_t))).
    local n_motion is 0.
    if ecc < 1 { set n_motion to sqrt(mu/sma^3). }
    else { set n_motion to sqrt(mu/(-sma)^3). }
    local dm is aerobrake_mean_anomaly(ecc,nu_t)-aerobrake_mean_anomaly(ecc,nu).
    if dm < 0 {
        if ecc >= 1 { return -1. }
        set dm to dm+2*constant:pi.
    }
    return dm/n_motion.
}

// Predicted simstate at the atmosphere interface on the current conic.
function aerobrake_entry_state {
    parameter top.
    local eta_entry is aerobrake_time_to_radius(SHIP:BODY:radius+top).
    if eta_entry < 0 { return lex("reason","no_entry"). }
    local ut is time:seconds+eta_entry.
    // Vessel POSITIONAT is offset from the body's current position (the
    // same idiom lib_orbital_nodes uses).
    local position is positionat(SHIP,ut)-SHIP:BODY:position.
    local orbital_velocity is velocityat(SHIP,ut):orbit.
    return lex("eta",eta_entry,"state",lex(
        "simtime",0,"position",position,"velocity",orbital_velocity,
        "surfvel",orbital_velocity-vcrs(SHIP:BODY:angularvel,position),
        "altitude",position:mag-SHIP:BODY:radius,
        "latlong",SHIP:geoposition)).
}

// ---------------------------------------------------------------------------
// The side to bank to in the next pass: 1 turns the path left, -1 right. One side in every pass turned
// the orbit from 1.5 to 18.7 degrees in four passes (flight 737). The side that brings the orbit
// back to WANTED_INCLINATION is found with a small turn at the next periapsis.
function aerobrake_bank_side {
    parameter wanted_inclination.
    local pass_ut is time:seconds+ship:orbit:eta:periapsis.
    local up_there is (positionat(ship,pass_ut)-ship:body:position):normalized.
    local along is velocityat(ship,pass_ut):orbit:normalized.
    local to_the_right is vcrs(up_there,along).
    local miss is list().
    for turn in list(-0.02,0.02) {
        miss:add(abs(vang(vcrs(along+to_the_right*turn,up_there),V(0,1,0))-wanted_inclination)).
    }
    return choose 1 if miss[0] < miss[1] else -1.
}

// Bank predictor-corrector. More bank (lift rotated down) holds the craft
// deeper and lowers the exit apoapsis; less bank raises it. The bracket keeps
// the largest bank known to leave Ap too high (lo) and the smallest bank
// known to leave it too low or crash (hi). Escape counts as too high and a
// crash or a pass that never leaves the atmosphere as too low, so the
// solution avoids both whenever the bank range allows.
function aerobrake_guidance_new {
    parameter target_ap, bank_max is 120, first_bank is 60.
    set first_bank to max(0,min(bank_max,first_bank)).
    return lex("target",target_ap,"lo",-1,"hi",-1,"lo_err",0,"hi_err",0,
        "candidate",first_bank,"command",first_bank,"bank_max",bank_max,
        "solves",0,"last_ap",-1,"last_outcome","none",
        "predicted_ap",-1,"predicted_outcome","none","saturated","").
}

function aerobrake_guidance_error {
    parameter guidance, job.
    // Signed apoapsis error, clamped so escape/crash dominate the secant.
    if job["outcome"] = "escape" { return 10000000. }
    if job["outcome"] = "impact" or job["outcome"] = "stuck" { return -10000000. }
    return max(-10000000,min(10000000,job["apoapsis"]-guidance["target"])).
}

// Feed one finished prediction. Returns true if it was usable.
function aerobrake_guidance_update {
    parameter guidance, job.
    local outcome is job["outcome"].
    if outcome = "timeout" or outcome = "running" { return false. }
    local bank is abs(job["bank"]).
    set guidance["solves"] to guidance["solves"]+1.
    set guidance["last_outcome"] to outcome.
    set guidance["last_ap"] to job["apoapsis"].
    if abs(bank-guidance["command"]) < 0.5 {
        set guidance["predicted_ap"] to job["apoapsis"].
        set guidance["predicted_outcome"] to outcome.
    }
    if outcome = "no_entry" {
        // Bank has no authority on an interface that is never reached.
        set guidance["command"] to 0.
        set guidance["candidate"] to 0.
        set guidance["predicted_ap"] to job["apoapsis"].
        set guidance["predicted_outcome"] to outcome.
        return true.
    }
    local err is aerobrake_guidance_error(guidance,job).
    if err > 0 {
        set guidance["lo"] to bank.
        set guidance["lo_err"] to err.
        if guidance["hi"] >= 0 and guidance["hi"] <= bank { set guidance["hi"] to -1. }
    } else {
        set guidance["hi"] to bank.
        set guidance["hi_err"] to err.
        if guidance["lo"] >= 0 and guidance["lo"] >= bank { set guidance["lo"] to -1. }
    }
    local bank_max is guidance["bank_max"].
    local next_bank is bank.
    set guidance["saturated"] to "".
    if guidance["lo"] >= 0 and guidance["hi"] >= 0 {
        local lo is guidance["lo"].
        local hi is guidance["hi"].
        local lo_err is guidance["lo_err"].
        local hi_err is guidance["hi_err"].
        set next_bank to (lo+hi)/2.
        // Steep corridors put a crash cliff next to the target. With only a
        // crash known on the high side, lean toward the side that exits.
        if hi_err <= -9000000 and lo_err < 9000000 { set next_bank to lo+(hi-lo)*0.3. }
        // Secant only between two finite apoapsis predictions.
        if lo_err < 9000000 and hi_err > -9000000 and lo_err-hi_err > 1 {
            set next_bank to lo+(hi-lo)*lo_err/(lo_err-hi_err).
            set next_bank to max(lo+(hi-lo)*0.1,min(hi-(hi-lo)*0.1,next_bank)).
        }
        set guidance["command"] to next_bank.
        // The live trajectory drifts from every prediction: widen a collapsed
        // bracket so it keeps tracking instead of locking onto stale data.
        if hi-lo < 3 {
            set guidance["lo"] to max(0,lo-4).
            set guidance["hi"] to min(bank_max,hi+4).
            set guidance["lo_err"] to 9000001.
            set guidance["hi_err"] to -9000001.
        }
    } else if guidance["lo"] >= 0 {
        // Apoapsis still too high: bank further, up to the limit.
        if bank >= bank_max {
            set next_bank to bank_max.
            set guidance["saturated"] to "max_bank".
        } else {
            set next_bank to min(bank_max,bank+30).
        }
        set guidance["command"] to next_bank.
    } else {
        // Too low or crash: roll the lift vector back up.
        if bank <= 0 {
            set next_bank to 0.
            set guidance["saturated"] to "lift_up".
        } else {
            set next_bank to max(0,bank-30).
        }
        set guidance["command"] to next_bank.
    }
    set guidance["candidate"] to next_bank.
    return true.
}

// ---------------------------------------------------------------------------
// Campaign helpers.
function aerobrake_pass_target {
    parameter current_ap, final_ap, max_drop.
    return max(final_ap,current_ap-max(1000,max_drop)).
}

function aerobrake_pass_estimate {
    parameter current_ap, final_ap, max_drop.
    if current_ap <= final_ap { return 0. }
    return ceiling((current_ap-final_ap)/max(1000,max_drop)).
}

function aerobrake_ap_tolerance {
    parameter target_ap.
    return max(5000,0.03*target_ap).
}

// Default pass periapsis: Kerbin 45 km, mapped to the same static pressure.
function aerobrake_default_pass_periapsis {
    if defined body_environment_loaded {
        return min(SHIP:BODY:atm:height*0.85,body_pressure_altitude(45000)).
    }
    return SHIP:BODY:atm:height*45/70.
}

// The wanted pass periapsis, or the lowest one above it whose pass keeps every part below its limit.
function aerobrake_heat_periapsis {
    parameter wanted, apoapsis_height, purpose.
    local safe is heat_safe_periapsis(wanted,apoapsis_height,AVES["EGAOA"](wanted),SHIP:orbit:inclination).
    flight_log_event("aerobrake_heat_periapsis","purpose="+purpose+"|wanted="+round(wanted)+
        "|periapsis="+round(safe["periapsis"])+"|peak="+round(safe["peak"],3)+"|part="+safe["part"]+
        "|limit="+heat_config["pass"]+"|apoapsis="+round(apoapsis_height)).
    if purpose = "engage" and safe["periapsis"] > wanted {
        hudtext("Pass periapsis raised to "+round(safe["periapsis"]/1000,1)+" km: too hot below",8,2,20,yellow,false).
    } else if safe["peak"] > heat_config["pass"] {
        hudtext("No periapsis inside the air is cool enough for this orbit",8,2,20,red,false).
    }
    return safe["periapsis"].
}

// Log the forecast peak heat once per pass, and warn the pilot once if it comes near a limit.
function aerobrake_heat_report {
    parameter tracker, job, pass_number.
    if job["status"] = "running" or not job:haskey("heat") or job["heat"]["peak"] <= 0 { return. }
    local peak is job["heat"]["peak"].
    if tracker["heat_pass"] <> pass_number { set tracker["heat_grade"] to 0. }
    local grade is 1.
    if peak >= heat_config["warn"] { set grade to 2. }
    if grade <= tracker["heat_grade"] { return. }
    set tracker["heat_pass"] to pass_number.
    set tracker["heat_grade"] to grade.
    flight_log_event("aerobrake_heat_forecast","pass="+pass_number+"|peak="+round(peak,3)+"|part="+job["heat"]["part"]+
        "|height="+round(job["heat"]["height"])+"|outcome="+job["outcome"]+"|bank="+round(job["bank"],1)+
        "|periapsis="+round(SHIP:periapsis)).
    if grade = 2 {
        hudtext("HEAT: this pass brings the "+job["heat"]["part"]+" to "+round(100*peak)+" % of its limit",10,2,22,red,false).
    }
}

// Default capture apoapsis: well clear of the atmosphere on any body.
function aerobrake_default_capture_ap {
    return SHIP:BODY:atm:height*3+50000.
}

// Change periapsis with a NERV burn at the next apoapsis. Blocking; the
// caller releases its own locks first. Returns true on reported completion.
function aerobrake_apsis_burn {
    parameter target_pe, purpose.
    local state_detail is "|ut="+round(time:seconds,2)+"|target_pe="+round(target_pe,1)+
        "|altitude="+round(SHIP:altitude,1)+"|apoapsis="+round(SHIP:apoapsis,1)+
        "|periapsis="+round(SHIP:periapsis,1)+"|eccentricity="+round(SHIP:orbit:eccentricity,5).
    if SHIP:orbit:eccentricity >= 1 {
        flight_log_event("aerobrake_burn_rejected","purpose="+purpose+"|reason=hyperbolic"+state_detail).
        return false.
    }
    if hasnode {
        flight_log_event("aerobrake_burn_rejected","purpose="+purpose+"|reason=existing_node"+state_detail).
        return false.
    }
    local pe is min(target_pe,SHIP:apoapsis-1000).
    local plan is change_periapsis(pe,"at apoapsis").
    if not plan:istype("list") or plan:length <> 4 {
        flight_log_event("aerobrake_burn_rejected","purpose="+purpose+"|reason=no_plan"+state_detail).
        return false.
    }
    if plan[0] <= time:seconds {
        flight_log_event("aerobrake_burn_rejected","purpose="+purpose+"|reason=no_future_plan"+state_detail).
        return false.
    }
    if abs(plan[3]) < 0.2 {
        flight_log_event("aerobrake_burn_skipped","purpose="+purpose+"|dv="+round(plan[3],2)+state_detail).
        return true.
    }
    create_node(plan).
    // kOS caches HASNODE, NEXTNODE and ALLNODES from their first read until the
    // next physics tick. The check above cached "no node", so testing again in
    // the same tick misses the new node (likely cause of flight 658's missing
    // raise). Yield one tick before reading them. NOT FLOWN.
    local same_tick_hasnode is hasnode.
    wait 0.
    if not hasnode {
        flight_log_event("aerobrake_burn_rejected","purpose="+purpose+"|reason=node_not_created"+
            "|node_ut="+round(plan[0],2)+"|node_prograde="+round(plan[3],2)+
            "|same_tick_hasnode="+same_tick_hasnode+"|check_ut="+round(time:seconds,2)+
            "|can_make_nodes="+career():canmakenodes+state_detail).
        return false.
    }
    flight_log_event("aerobrake_burn_planned","purpose="+purpose+"|target_pe="+round(pe,1)+
        "|dv="+round(nextnode:deltav:mag,2)+"|eta="+round(nextnode:eta,1)+
        "|node_ut="+round(plan[0],2)+"|same_tick_hasnode="+same_tick_hasnode).
    nervson().
    rapiersoff().
    local ok is pos_execute_node().
    if hasnode {
        for candidate in allnodes { remove candidate. }
    }
    nervsoff().
    flight_log_event("aerobrake_burn_done","purpose="+purpose+"|completed="+ok+
        "|apoapsis="+round(SHIP:apoapsis,1)+"|periapsis="+round(SHIP:periapsis,1)).
    return ok.
}

// Seconds of time warp worth requesting before the next interface crossing.
function aerobrake_warp_lead {
    parameter lead_s is 90.
    local eta_entry is aerobrake_time_to_radius(SHIP:BODY:radius+SHIP:BODY:atm:height).
    if eta_entry < 0 { return -1. }
    return eta_entry-lead_s.
}

function aerobrake_release {
    // The outgoing assistant owns no control after this point. OFF's normal
    // pilot-throttle lock is also released until the next owner selects a mode.
    dap:set_off().
    unlock throttle.
    unlock steering.
    unlock dap_steering.
    set dapthrottle to 0.
    set dap["handoff"]["active"] to false.
    set dap["handoff"]["protected"] to false.
    set dap["envelope"]["restore_steering"] to false.
    set dap["l_t"] to time:seconds.
}

// Release the AoA autopilot, burn, then give the assistant AUTO/AoA again.
function aerobrake_burn_and_resume {
    parameter target_pe, purpose.
    aerobrake_release().
    local ok is aerobrake_apsis_burn(target_pe,purpose).
    aerobrake_resume().
    return ok.
}

function aerobrake_resume {
    set dap["dap_mode"] to "auto".
    set dap["str_mode"] to "aoa".
    dap:set_aoa_auto().
    set dap["aoa"]["base_pitch"] to 0.
    set dap["aoa"]["base_pitch_override"] to false.
    set dapthrottle to 0.
}

// Read a km text field; fallback (metres) when empty or not a number.
function aerobrake_field_m {
    parameter field, fallback.
    local value is field:text:tonumber(-999999).
    if value = -999999 { return fallback. }
    return value*1000.
}

// Apoapsis of a closed orbit, -1 for an escape trajectory (kOS reports a
// negative apoapsis for hyperbolic orbits; keep logs and maths explicit).
function aerobrake_closed_ap {
    if SHIP:orbit:eccentricity >= 1 { return -1. }
    return SHIP:apoapsis.
}
