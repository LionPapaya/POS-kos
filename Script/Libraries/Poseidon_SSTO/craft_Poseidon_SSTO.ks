RUNONCEPATH("0:/Libraries/lib_body_env.ks").

function reset_sys{
    if defined abort_state and abort_state:haskey("managed") and abort_state["managed"] {
        set dapthrottle to 0.
        if dap:haskey("envelope") { set dap["envelope"]["min_throttle"] to 0. }
        lock throttle to recovery_throttle(dapthrottle,0).
        recovery_apply_limits().
        return.
    }
    if ship:altitude < 1000 {
        gear on.
        brakes on.
    }   
    local reset_air_altitude is 50000.
    if defined body_environment_loaded { set reset_air_altitude to body_entry_gate("reset_air"). }
    if ship:altitude < reset_air_altitude {
        rapierson().
        nervsoff().
        local reset_rapier is "AIR".
        if defined body_environment_loaded { set reset_rapier to body_landing_rapier_command("AIR"). }
        togglerapiermode(reset_rapier).
    }  
    else{
    brakes off.
    gear off.
    }
    //Set wheel brakes to 200%
    local brake_read_only is false.
    for gear_part in ship:partstitledpattern("GEAR") {
    //log  gear_part:allmodules to "mods.log".
    // The craft file already stores 200%.  kOS aborts the whole script with
    // "Labels are read-only" when the field is a label (it can be one in
    // flight), and a script cannot catch that, so only write a value that
    // actually differs and skip modules that do not expose the field or that
    // list it as get-only.
    if gear_part:hasmodule("ModuleWheelBrakes") {
        local brake_mod is gear_part:getmodule("ModuleWheelBrakes").
        if brake_mod:hasfield("brakes") and abs(brake_mod:getfield("brakes")-200) > 0.5 {
            if part_field_settable(brake_mod,"brakes") { brake_mod:setfield("brakes",200). }
            else { set brake_read_only to true. }
        }
    }
    }
    if brake_read_only { flight_log_event("wheel_brake_unavailable","reason=read_only:brakes"). }


    set dapthrottle to 0.
    if dap:haskey("envelope") {
        // reset_sys is also the terminal safety path.  Do not preserve a
        // temporary terrain/upset protection throttle floor after the
        // guidance loop has stopped: doing so leaves the craft firewalled
        // with no later DAP tick available to clear it.
        set dap["envelope"]["min_throttle"] to 0.
        lock throttle to max(dapthrottle,dap["envelope"]["min_throttle"]).
    } else {
        lock throttle to dapthrottle.
    }
    local reset_space_altitude is 70000.
    if defined body_environment_loaded { set reset_space_altitude to body_entry_gate("space"). }
    if ship:periapsis > reset_space_altitude or ship:altitude > 300000{
        //ag5 on.
        nervson().
        rapiersoff().
        toggleRapierMode("AIR").
    }
    else{
        //ag5 off.
    }
    lights on.


 
    
    
}

function check_inputs{
    // Lowest accepted periapsis: 75 km on Kerbin, atmosphere top + 5 km elsewhere.
    local min_periapsis is body_entry_gate("init").
    if TargetApoapsis < TargetPeriapsis or TargetPeriapsis < min_periapsis or TargetInclination < 0 or TargetInclination > 180 or TargetApoapsis > BODY:soiradius{
    set step to "end".
    set Lastest_status to "wrong setup".
    flight_log_event("input_invalid","apoapsis=" + TargetApoapsis + "|periapsis=" + TargetPeriapsis + "|inclination=" + TargetInclination + "|min_periapsis=" + min_periapsis).
    }
}

// Continuous range-control law: 2% overshoot needs no range reduction;
// 7% or more requests the maximum basic-entry bank.
function basic_entry_bank_magnitude {
    parameter percentage_error.
    return max(0,min(70,70*(-percentage_error-2)/5)).
}

function goto_target{
    if not(defined reentry_target){
            set ecrl_2hac to get_geoposition_along_heading(runway_start,runway_heading+180,Aves["HacDistance"]*2).
            if calcdistance(ship:geoposition,runway_start) > calcdistance(ship:geoposition,ecrl_2hac){
                set reentry_target to runway_start.
            }else{set reentry_target to ecrl_2hac.}

        }
    local sim is current_simstate().
    
    set dap["aoa"]["target_aoa"] to AVES["EGAOA"](ship:altitude).
    local basic_target_altitude is 0.
    if defined Team_interface {
        set reentry_target to Team_interface["target_latlng"].
        set basic_target_altitude to Team_interface["target_altitude"].
        // Keep a descending prediction while the handoff speed gate is pending.
        if ship:altitude <= basic_target_altitude {
            set basic_target_altitude to max(runway_altitude,ship:altitude-1000).
        }
    }
    local y is sim_with_bank(sim,0,basic_target_altitude,reentry_target).
    local x is y["final_state"]["latlong"].

    set distance_between_runway_start_IMPACTPOS to calcdistance(ship:geoposition,reentry_target) - calcdistance(ship:geoposition,x).



        // Calculate the total runway distance dynamically

        // Calculate the percentage difference
        set percentage_diff to 0.
        local basic_target_distance is calcdistance(ship:geoposition,reentry_target).
        if basic_target_distance > 0.001 {
            set percentage_diff to calc_percentage(distance_between_runway_start_IMPACTPOS, basic_target_distance).
        }

        set t_bank to basic_entry_bank_magnitude(percentage_diff).

        // Calculate brake state based on percentage difference
        // Not while they are too hot: at 70 degrees of bank flights 1137 and 1138 had them 30% past their limit.
        if heat_airbrake(percentage_diff <= -10) {
            brakes on.
        } else {
            brakes off.
        }    
        local heading_error is normalized_heading_error(heading_to_target(reentry_target),compass_for_prograde()).
        // A lateral undershoot still deserves a turn if a modest bank reduces
        // predicted geographic miss. Do not spend range on a turn that worsens it.
        if t_bank < 1 and abs(heading_error) > AVES["EG_reversal_degrees"] and ship:altitude > basic_target_altitude {
            local turn_probe_bank is min(25,abs(heading_error)).
            local turn_probe is sim_with_bank(sim,turn_probe_bank,basic_target_altitude,reentry_target).
            if calcdistance(turn_probe["final_state"]["latlong"],reentry_target) < calcdistance(x,reentry_target) {
                set t_bank to turn_probe_bank.
            }
        }
        if not (defined entry_turnside) or
           (entry_turnside <> "right" and entry_turnside <> "left") {
            if heading_error >= 0{
                set entry_turnside to "right".
            }
            if heading_error < 0{
                set entry_turnside to "left".
            }
        }
        if heading_error > AVES["EG_reversal_degrees"]{
            set entry_turnside to "right".
        }
        if heading_error < -AVES["EG_reversal_degrees"]{
            set entry_turnside to "left".
        }
        if entry_turnside = "right"{
          
            set dap["aoa"]["target_bank"] to -t_bank.
        }
        if entry_turnside = "left"{
            
           
            set dap["aoa"]["target_bank"] to t_bank.
        }
  

    
    
}


function log_status {
    parameter message.
    if ship:altitude < 70000{
    flight_log_event("status","message=" + message + "|altitude=" + round(ship:altitude,1) + "|airspeed=" + round(ship:airspeed,1) + "|pitch=" + round(pitch_for(),2) + "|throttle=" + round(throttle,3)).
}
}


function normalized_heading_error {
    parameter target_heading, current_heading.
    local heading_error is target_heading - current_heading.
    if abs(heading_error) > 180 { return heading_error-360*round(heading_error/360). }
    return heading_error.
}

// Match the registry to the engines still on the craft. Needed only when the
// number of engine parts changes, not on every health check.
function recovery_refresh_presence {
    for entry in recovery_engines:values { set entry["present"] to false. }
    set recovery_present_parts to 0.
    for pattern in list("R.A.P.I.E.R","LV-N") {
        for engine_part in ship:partstitledpattern(pattern) {
            set recovery_present_parts to recovery_present_parts+1.
            local identity is "part_"+engine_part:uid.
            if recovery_engines:haskey(identity) {
                set recovery_engines[identity]["present"] to true.
                set recovery_engines[identity]["part"] to engine_part.
            }
        }
    }
}

function abort_engine_snapshot {
    if defined recovery_engines {
        if ship:partstitledpattern("R.A.P.I.E.R"):length+ship:partstitledpattern("LV-N"):length <> recovery_present_parts {
            recovery_refresh_presence().
        }
        local failed_ids is lex("rapier",lex(),"nerv",lex()).
        local check_ut is time:seconds.
        local throttle_open is ship:control:mainthrottle > 0.05.
        for identity in recovery_engines:keys {
            local entry is recovery_engines[identity].
            local failure is "".
            // The healthy running engine comes first: it is checked on every pass.
            if entry["failed"] { set failed_ids[entry["kind"]][identity] to true. }
            else if not entry["present"] { set failure to "missing_part". }
            else if entry["desired"] and not entry["isolated"] {
                local engine_part is entry["part"].
                if not engine_part:ignition { set failure to "commanded_engine_shutdown". }
                else if not throttle_open or
                   (engine_part:thrust > 0.01 and engine_part:availablethrust > 0 and not engine_part:flameout) or
                   check_ut-entry["commanded_since"] < 2 { set entry["fault_since"] to -1. }
                else if entry["fault_since"] < 0 { set entry["fault_since"] to check_ut. }
                else if check_ut-entry["fault_since"] >= 2 { set failure to "no_delivered_thrust". }
            }
            if failure <> "" {
                set entry["failed"] to true.
                set entry["failure_reason"] to failure.
                set failed_ids[entry["kind"]][identity] to true.
                flight_log_event("recovery_engine_failure","id="+identity+"|kind="+entry["kind"]+"|reason="+failure).
            }
        }
        local rapiers_failed is failed_ids["rapier"]:length.
        local nervs_failed is failed_ids["nerv"]:length.
        local rapiers_installed is recovery_installed["rapier"].
        local nervs_installed is recovery_installed["nerv"].
        return lex(
            "rapier",lex("installed",rapiers_installed,"working",rapiers_installed-rapiers_failed,
                "failed",rapiers_failed,"failed_ids",failed_ids["rapier"]),
            "nerv",lex("installed",nervs_installed,"working",nervs_installed-nervs_failed,
                "failed",nervs_failed,"failed_ids",failed_ids["nerv"])).
    }
    local snapshot is lex(
        "rapier", lex("installed",0,"working",0,"failed",0,"failed_ids",lex()),
        "nerv", lex("installed",0,"working",0,"failed",0,"failed_ids",lex())
    ).
    local rapier_parts is ship:partstitledpattern("R.A.P.I.E.R").
    set snapshot["rapier"]["installed"] to rapier_parts:length.
    for engine_part in rapier_parts {
        if engine_part:ignition {
            set snapshot["rapier"]["working"] to snapshot["rapier"]["working"] + 1.
        }else{
            snapshot["rapier"]["failed_ids"]:add("part_" + engine_part:uid,true).
        }
    }
    set snapshot["rapier"]["failed"] to snapshot["rapier"]["installed"] - snapshot["rapier"]["working"].

    local nerv_parts is ship:partstitledpattern("LV-N").
    set snapshot["nerv"]["installed"] to nerv_parts:length.
    for engine_part in nerv_parts {
        if engine_part:ignition {
            set snapshot["nerv"]["working"] to snapshot["nerv"]["working"] + 1.
        }else{
            snapshot["nerv"]["failed_ids"]:add("part_" + engine_part:uid,true).
        }
    }
    set snapshot["nerv"]["failed"] to snapshot["nerv"]["installed"] - snapshot["nerv"]["working"].
    return snapshot.
}

function check_abort {
    parameter phase is step.
    local engines is abort_engine_snapshot().
    // Intentionally shut-down engines are not failures.  During ascent all
    // commanded RAPIERs are expected; NERVs become expected after activation.
    if not rapiers and not(defined recovery_engines){
        set engines["rapier"]["failed"] to 0.
        set engines["rapier"]["failed_ids"] to lex().
    }
    if not nervs and not(defined recovery_engines){
        set engines["nerv"]["failed"] to 0.
        set engines["nerv"]["failed_ids"] to lex().
    }
    local rapiers_out is engines["rapier"]["failed"].
    local nervs_out is engines["nerv"]["failed"].
    local abort_flag is rapiers_out+nervs_out > 0.
    local scenario_display is "".
    if rapiers_out > 0 { set scenario_display to rapiers_out + "RO, ". }
    if nervs_out > 0 { set scenario_display to scenario_display + nervs_out + "NO, ". }
    local abort_info is lex(
        "abort",abort_flag,"mode","",
        "scenario",lex("rapiers_out",rapiers_out,"nervs_out",nervs_out),
        "scenario_disp",scenario_display,"engines",engines
    ).
    if abort_flag {
        if body_is_kerbin() { set abort_info["mode"] to ask_abort_modes(abort_info["scenario"],phase). }
        else {
            set abort_info["mode"] to ascent_body_abort_mode(phase,ascent_body_failures["past_stop"]).
            if abort_info["mode"] = "" { set abort_info["abort"] to false. }
            if ascent_body_failures["seen"] = scenario_display+phase { return abort_info. }
            set ascent_body_failures["seen"] to scenario_display+phase.
        }
        flight_log_event("abort_detected","phase=" + phase + "|scenario=" + scenario_display + "|mode=" + abort_info["mode"]).
    }
    return abort_info.
}

// Empirical V1 runway-stop model, fitted from the dedicated Poseidon abort
// runs.  It returns a conservative stopping requirement from the distance
// rolled since brake release; do not use it beyond the tested roll range.
function runway_abort_stop_distance {
    parameter takeoff_roll_distance_m.
    local model is AVES["Abort"]["RunwayStop"].
    return max(0, model["distance_slope"] * takeoff_roll_distance_m + model["distance_margin_m"]).
}

// Assess whether an abort begun now can stop before the departure runway end.
// The start position must be captured exactly when the launch brakes release.
function runway_abort_feasibility {
    parameter takeoff_start_position, runway_end_position.
    local roll_distance is calcdistance_m(takeoff_start_position, ship:geoposition).
    local stop_distance is runway_abort_stop_distance(roll_distance).
    local runway_remaining is calcdistance_m(ship:geoposition, runway_end_position).
    local model_valid is roll_distance <= AVES["Abort"]["RunwayStop"]["validated_roll_distance_m"].
    return lex(
        "roll_distance_m",roll_distance,
        "required_stop_distance_m",stop_distance,
        "runway_remaining_m",runway_remaining,
        "model_valid",model_valid,
        "permitted",model_valid and stop_distance <= runway_remaining
    ).
}

// Doors of cargo bays that stand open: only those offer the event "close". kOS has BAYS for this,
// but FAR removes ModuleCargoBay from every part. BAYS then reads false for an open bay and moves
// nothing (KSP test 2026-12-25). The part title and the door animation are always there.
function cargo_bay_open_doors {
    local open_doors is list().
    for bay_part in ship:partstitledpattern("Cargo Bay") {
        if bay_part:hasmodule("ModuleAnimateGeneric") {
            local doors is bay_part:getmodule("ModuleAnimateGeneric").
            if doors:hasevent("close") { open_doors:add(doors). }
        }
    }
    return open_doors.
}
// An open bay adds drag and exposes the cargo to the air flow. Looks once a second. Returns
// "closed", "closing" while the doors move, or "stuck" after three attempts.
global cargo_bay_state is lex("phase","","attempts",0,"moving_until",-1,"next_check",-1,"stuck",false).
function cargo_bays_close {
    parameter flight_phase.
    if time:seconds < cargo_bay_state["moving_until"] { return "closing". }
    if flight_phase <> cargo_bay_state["phase"] {
        set cargo_bay_state["phase"] to flight_phase.
        set cargo_bay_state["attempts"] to 0.
        set cargo_bay_state["next_check"] to -1.
        set cargo_bay_state["stuck"] to false.
    }
    if time:seconds < cargo_bay_state["next_check"] { return choose "stuck" if cargo_bay_state["stuck"] else "closed". }
    set cargo_bay_state["next_check"] to time:seconds+1.
    local open_doors is cargo_bay_open_doors().
    if open_doors:length = 0 {
        set cargo_bay_state["attempts"] to 0.
        set cargo_bay_state["stuck"] to false.
        return "closed".
    }
    if cargo_bay_state["attempts"] >= 3 {
        if not cargo_bay_state["stuck"] {
            set cargo_bay_state["stuck"] to true.
            hudtext("A cargo bay does not close",15,2,20,red,false).
            flight_log_event("cargo_bay_stuck","phase="+flight_phase+"|attempts="+cargo_bay_state["attempts"]).
        }
        return "stuck".
    }
    set cargo_bay_state["attempts"] to cargo_bay_state["attempts"]+1.
    set cargo_bay_state["moving_until"] to time:seconds+AVES["Takeoff"]["bay_door_seconds"].
    set cargo_bay_state["next_check"] to -1.
    for doors in open_doors { doors:doevent("close"). }
    hudtext("Closing the cargo bay",8,2,20,yellow,false).
    flight_log_event("cargo_bay_closing","phase="+flight_phase+"|attempt="+cargo_bay_state["attempts"]+"|bays="+open_doors:length+
        "|status="+ship:status+"|altitude="+round(ship:altitude)+"|airspeed="+round(ship:airspeed,1)).
    return "closing".
}

// The solar panels, antennas and radiators that are open. A part without a fold offers no retract event, and one that
// is moving or broken neither.
function deployables_open {
    local open_parts is list().
    for module_name in list("ModuleDeployableSolarPanel","ModuleDeployableAntenna","ModuleDeployableRadiator") {
        for unfolded in ship:modulesnamed(module_name) {
            for event_name in unfolded:alleventnames {
                if event_name:tolower:startswith("retract") { open_parts:add(lex("module",unfolded,"event",event_name)). }
            }
        }
    }
    return open_parts.
}
// Action group 5 opens them once the ascent is in space, and nothing folded them again: the air flow tears them off.
// Looks every five seconds, and gives up with a message after three attempts until the next phase of flight.
global deployable_state is lex("phase","","attempts",0,"next_check",-1).
function deployables_fold {
    parameter flight_phase.
    if flight_phase <> deployable_state["phase"] {
        set deployable_state["phase"] to flight_phase.
        set deployable_state["attempts"] to 0.
    }
    if time:seconds < deployable_state["next_check"] { return. }
    set deployable_state["next_check"] to time:seconds+5.
    local open_parts is deployables_open().
    if open_parts:length = 0 { set deployable_state["attempts"] to 0. return. }
    set deployable_state["attempts"] to deployable_state["attempts"]+1.
    if deployable_state["attempts"] > 4 { return. }
    local report is "phase="+flight_phase+"|attempt="+deployable_state["attempts"]+"|parts="+open_parts:length+
        "|altitude="+round(ship:altitude)+"|airspeed="+round(ship:airspeed,1).
    if deployable_state["attempts"] = 4 {
        hudtext("A solar panel or antenna does not retract",15,2,20,red,false).
        flight_log_event("deployables_stuck",report).
        return.
    }
    for unfolded in open_parts { unfolded["module"]:doevent(unfolded["event"]). }
    hudtext("Retracting solar panels and antennas",8,2,20,yellow,false).
    flight_log_event("deployables_folding",report).
}

// Fuel the engines cannot draw. On the ER, XLR and F the drone core's front node does not hold the
// cargo bay, so 500 LF in the strakes (XLR: 1,700 LF) never flow aft: the ascent carried them as
// dead weight, and the fuel dump emptied everything else until the RAPIERs had none (flights 807
// and 810). Pumps keep the cut-off tanks as full as the others, which is how the Block 2 empties by itself.
global fuel_feed is lex("next_check",-1,"stranded",0,"split",false,"front",list(),"rear",list(),
    "parts",-1,"pumps",list(),"moved",0,"until",-1,"unknown",false).

function fuel_feed_measure {
    if fuel_feed["split"] {
        local held is 0.
        for tank in fuel_feed["front"] { set held to held+fuel_feed_store(tank):amount. }
        return held.
    }
    // Only a running engine knows its tanks; one that is off reports 0 of 0.
    local drawn is -1.
    for pattern in list("R.A.P.I.E.R","LV-N") {
        for engine_part in ship:partstitledpattern(pattern) {
            local used is engine_part:consumedresources.
            for resource_name in used:keys {
                if used[resource_name]:name = "LiquidFuel" and used[resource_name]:capacity > 0 { set drawn to max(drawn,used[resource_name]:amount). }
            }
        }
    }
    if drawn < 0 { return 0. }
    return max(0,ship:liquidfuel-drawn).
}

function fuel_feed_store {
    parameter tank.
    for content in tank:resources { if content:name = "LiquidFuel" { return content. } }
    return false.
}

// kOS does not tell which tanks are cut off. They stay full while the others empty, so the fullest
// tanks that add up to the stranded amount are the ones.
function fuel_feed_split {
    parameter stranded.
    local tanks is list().
    for tank in ship:parts { for content in tank:resources {
        if content:name = "LiquidFuel" and content:capacity > 1 { tanks:add(tank). }
    } }
    local front is list().
    local total is 0.
    local lowest_front is 1.
    until total >= stranded-1 or tanks:length = 0 {
        local fullest is 0.
        local best is -1.
        for index in range(0,tanks:length) {
            local content is fuel_feed_store(tanks[index]).
            if content:amount/content:capacity > best { set best to content:amount/content:capacity. set fullest to index. }
        }
        front:add(tanks[fullest]).
        set total to total+fuel_feed_store(tanks[fullest]):amount.
        set lowest_front to best.
        tanks:remove(fullest).
    }
    local fullest_rear is 0.
    for tank in tanks { local content is fuel_feed_store(tank). set fullest_rear to max(fullest_rear,content:amount/content:capacity). }
    return lex("ok",abs(total-stranded) <= 2+0.01*stranded and tanks:length > 0 and lowest_front-fullest_rear > 0.03,
        "front",front,"rear",tanks).
}

// Call every tick; it looks every five seconds.
function fuel_feed_update {
    parameter flight_phase.
    if time:seconds < fuel_feed["next_check"] { return. }
    set fuel_feed["next_check"] to time:seconds+5.
    if ship:parts:length <> fuel_feed["parts"] { set fuel_feed["split"] to false. }
    set fuel_feed["stranded"] to fuel_feed_measure().
    if fuel_feed["stranded"] < 20 { return. }
    if fuel_feed["pumps"]:length > 0 and time:seconds < fuel_feed["until"] {
        for pump in fuel_feed["pumps"] { if pump:status = "Transferring" { return. } }
    }
    if not fuel_feed["split"] {
        local parted is fuel_feed_split(fuel_feed["stranded"]).
        set fuel_feed["split"] to parted["ok"].
        if not parted["ok"] {
            // Normal while every tank is still about full: nothing has to move yet.
            if not fuel_feed["unknown"] {
                set fuel_feed["unknown"] to true.
                flight_log_event("fuel_feed","state=not_separable|phase="+flight_phase+
                    "|stranded="+round(fuel_feed["stranded"],1)+"|lf="+round(ship:liquidfuel,1)).
            }
            return.
        }
        set fuel_feed["front"] to parted["front"].
        set fuel_feed["rear"] to parted["rear"].
        set fuel_feed["parts"] to ship:parts:length.
    }
    local front_capacity is 0.
    local room is 0.
    local capacity is 0.
    for tank in fuel_feed["front"] { set front_capacity to front_capacity+fuel_feed_store(tank):capacity. }
    for tank in fuel_feed["rear"] {
        local content is fuel_feed_store(tank).
        set capacity to capacity+content:capacity.
        set room to room+content:capacity-content:amount.
    }
    local surplus is fuel_feed["stranded"]-front_capacity*ship:liquidfuel/max(1,front_capacity+capacity).
    if surplus < 20 or room < surplus { return. }
    // One pump per tank, by its room: kOS gives every tank of a list the same amount.
    set fuel_feed["pumps"] to list().
    for tank in fuel_feed["rear"] {
        local content is fuel_feed_store(tank).
        local goal is surplus*(content:capacity-content:amount)/room.
        if goal > 0.05 {
            local pump is transfer("LiquidFuel",fuel_feed["front"],list(tank),goal).
            set pump:active to true.
            fuel_feed["pumps"]:add(pump).
        }
    }
    set fuel_feed["until"] to time:seconds+30.
    set fuel_feed["moved"] to fuel_feed["moved"]+surplus.
    flight_log_event("fuel_feed","state=pumping|phase="+flight_phase+"|stranded="+round(fuel_feed["stranded"],1)+
        "|surplus="+round(surplus,1)+"|asked_in_all="+round(fuel_feed["moved"],1)+"|lf="+round(ship:liquidfuel,1)+
        "|front_tanks="+fuel_feed["front"]:length+"|rear_tanks="+fuel_feed["rear"]:length+"|mass="+round(ship:mass,2)).
}

// Brake-release readiness only. This does not predict runway performance.
// Pure state transitions below are exercised through the real kOS runtime.
function takeoff_spool_init {
    parameter expected_ids, spool_config.
    return lex("expected_ids",expected_ids:copy,"config",spool_config,
        "status","waiting","reason","not_started","blocked_engine","",
        "started",-1,"elapsed",0,"samples",lex(),"throttle_actual",0).
}

function takeoff_spool_engine_reason {
    parameter sample, spool_config.
    if not sample["ignition"] { return "engine_shutdown". }
    if sample["mode"] <> "AirBreathing" { return "wrong_engine_mode". }
    if sample["flameout"] { return "engine_flameout". }
    if sample["thrust_limit"] < 99.9 { return "engine_thrust_limited". }
    if sample["available_kn"] < spool_config["minimum_available_kn"] { return "no_available_thrust". }
    if sample["thrust_kn"] < spool_config["ready_fraction"]*sample["available_kn"] {
        return "engine_spooling".
    }
    return "ready".
}

function takeoff_spool_update {
    parameter spool_state, engine_samples, now_seconds, throttle_actual.
    if spool_state["status"] <> "waiting" { return spool_state. }
    local spool_config is spool_state["config"].
    if spool_state["started"] < 0 { set spool_state["started"] to now_seconds. }
    set spool_state["elapsed"] to now_seconds-spool_state["started"].
    set spool_state["samples"] to engine_samples.
    set spool_state["throttle_actual"] to throttle_actual.
    set spool_state["reason"] to "checking_engines".
    set spool_state["blocked_engine"] to "".
    local all_ready is true.
    if spool_state["expected_ids"]:length = 0 {
        set all_ready to false.
        set spool_state["reason"] to "no_engines".
    }
    for engine_id in spool_state["expected_ids"] {
        local engine_reason is "missing_engine".
        if engine_samples:haskey(engine_id) {
            set engine_reason to takeoff_spool_engine_reason(engine_samples[engine_id],spool_config).
            set engine_samples[engine_id]["reason"] to engine_reason.
        }
        if engine_reason <> "ready" and all_ready {
            set all_ready to false.
            set spool_state["reason"] to engine_reason.
            set spool_state["blocked_engine"] to engine_id.
        }
    }
    if throttle_actual < 0.99 and all_ready {
        set all_ready to false.
        set spool_state["reason"] to "waiting_full_throttle".
    }
    // Timeout wins at the boundary. Preserve the blocking reason for diagnosis.
    if spool_state["elapsed"] >= spool_config["timeout_seconds"] {
        set spool_state["status"] to "timeout".
    } else if all_ready {
        set spool_state["status"] to "ready".
        set spool_state["reason"] to "engines_ready".
    }
    return spool_state.
}

// Live sampling is separate from readiness math and from all predictors.
function takeoff_spool_samples {
    local engine_samples is lex().
    for engine_part in ship:partstitledpattern("R.A.P.I.E.R") {
        engine_samples:add("part_"+engine_part:uid,lex(
            "ignition",engine_part:ignition,"flameout",engine_part:flameout,
            "mode",engine_part:mode,"thrust_kn",engine_part:thrust,
            "available_kn",engine_part:availablethrust,"thrust_limit",engine_part:thrustlimit)).
    }
    return engine_samples.
}

// Empirical Poseidon takeoff envelope. Every craft-specific coefficient,
// validity range and named-departure exception is configured in AVES.
function takeoff_performance {
    parameter takeoff_mass_t, remaining_runway_m, rotation_speed_mps, rotation_pitch_deg.
    parameter density_ratio is 1, thrust_ratio is 1.
    parameter departure_site is "", runway_direction is "", start_offset_m is 0.
    parameter model_config is AVES["Takeoff"].
    parameter field_altitude_m is 72.68.
    local result is lex("model_valid",false,"sufficient",false,
        "liftoff_fits",false,"screen_fits",false,"reason","invalid_inputs",
        "rotation_distance_m",0,"liftoff_distance_m",0,"climb_distance_m",0,
        "required_runway_m",0,"required_departure_m",0,"runway_margin_m",0,"liftoff_speed_mps",0,
        "departure_evidence","none","departure_status","unknown",
        "estimated_feasible",false,"screen_beyond_runway_m",0,
        "screen_height_m",model_config["screen_height_m"],
        "distance_margin_fraction",model_config["distance_margin_fraction"],
        "reference_stop_at_rotation_m",0,"stop_reference_valid",false,
        "roll_coefficient",0,"roll_model","legacy","roll_within_fit_bounds",false,"roll_evidence","none").
    if takeoff_mass_t <= 0 or remaining_runway_m <= 0 or rotation_speed_mps <= 0 or
       density_ratio <= 0 or thrust_ratio <= 0 { return result. }
    local mass_ratio is takeoff_mass_t / model_config["reference_mass_t"].
    local roll_fit is takeoff_roll_calibration(takeoff_mass_t,field_altitude_m,
        departure_site+"/"+runway_direction,rotation_speed_mps,"rotation",model_config).
    local roll_coefficient is roll_fit["coefficient"] * roll_fit["mass_scale"] / thrust_ratio.
    set result["roll_coefficient"] to roll_coefficient.
    set result["roll_model"] to roll_fit["model"].
    set result["roll_within_fit_bounds"] to roll_fit["within_fit_bounds"] and
        abs(density_ratio-1) < model_config["density_ratio_tolerance"] and
        abs(thrust_ratio-1) < model_config["thrust_ratio_tolerance"].
    set result["roll_evidence"] to roll_fit["evidence"].
    local lift_speed is max(rotation_speed_mps,
        model_config["lift_speed_mps"] * sqrt(mass_ratio / density_ratio)).
    local rotation_distance is roll_coefficient * rotation_speed_mps^2.
    // Pitch starts at Rotate; do not equate this to becoming airborne.
    local response_speed is rotation_speed_mps + model_config["rotation_response"] / (2 * roll_coefficient).
    set lift_speed to max(lift_speed,response_speed).
    local lift_distance is roll_coefficient * lift_speed^2.
    local climb_distance is model_config["climb_distance_m"] * mass_ratio^model_config["climb_mass_exponent"] /
        density_ratio / thrust_ratio.
    local required_distance is (lift_distance + climb_distance) * (1+model_config["distance_margin_fraction"]).
    set result["rotation_distance_m"] to rotation_distance.
    set result["liftoff_distance_m"] to lift_distance.
    set result["climb_distance_m"] to climb_distance.
    set result["required_runway_m"] to lift_distance * (1+model_config["distance_margin_fraction"]).
    set result["required_departure_m"] to required_distance.
    set result["runway_margin_m"] to remaining_runway_m - lift_distance * (1+model_config["distance_margin_fraction"]).
    set result["screen_beyond_runway_m"] to max(0,required_distance-remaining_runway_m).
    set result["liftoff_speed_mps"] to lift_speed.
    set result["liftoff_fits"] to lift_distance * (1+model_config["distance_margin_fraction"]) <= remaining_runway_m.
    set result["screen_fits"] to required_distance <= remaining_runway_m.
    set result["model_valid"] to takeoff_mass_t >= model_config["minimum_mass_t"] and
        takeoff_mass_t <= model_config["maximum_mass_t"] and
        abs(rotation_speed_mps-model_config["validated_rotation_speed_mps"]) < model_config["rotation_speed_tolerance_mps"] and
        abs(rotation_pitch_deg-model_config["validated_rotation_pitch_deg"]) < model_config["rotation_pitch_tolerance_deg"] and
        abs(density_ratio-1) < model_config["density_ratio_tolerance"] and
        abs(thrust_ratio-1) < model_config["thrust_ratio_tolerance"] and
        field_altitude_m >= model_config["minimum_altitude_m"] and
        field_altitude_m <= model_config["maximum_altitude_m"].
    set result["estimated_feasible"] to result["liftoff_fits"].
    set result["sufficient"] to result["model_valid"] and result["liftoff_fits"].
    set result["reason"] to "extrapolated".
    if result["model_valid"] {
        set result["reason"] to "estimated_runway_sufficient".
        if not result["liftoff_fits"] { set result["reason"] to "runway_margin_unconfirmed". }
    }
    if result["estimated_feasible"] { set result["departure_status"] to "estimated_feasible". }
    local evidence_config is model_config["demonstrated_departure"].
    if departure_site = evidence_config["site"] and runway_direction = evidence_config["direction"] and
       takeoff_mass_t >= evidence_config["minimum_mass_t"] and takeoff_mass_t <= evidence_config["maximum_mass_t"] and
       abs(start_offset_m) <= evidence_config["maximum_start_offset_m"] and
       remaining_runway_m >= evidence_config["minimum_runway_m"] and result["model_valid"] {
        set result["departure_evidence"] to evidence_config["evidence"] .
        set result["departure_status"] to "demonstrated_departure".
        set result["reason"] to "demonstrated_departure".
        set result["sufficient"] to true.
    }
    set result["reference_stop_at_rotation_m"] to model_config["stop_reference_slope"] * rotation_speed_mps^2 +
        model_config["stop_reference_margin_m"].
    set result["stop_reference_valid"] to rotation_speed_mps >= model_config["minimum_stop_reference_speed_mps"] and
        rotation_speed_mps <= model_config["maximum_stop_reference_speed_mps"].
    return result.
}

// Runway a loaded craft needs, margin included; 0 for one no heavier and no more nose-heavy than the empty variants.
// Cargo sits ahead of the wheels, so the elevons hold less angle of attack and lift-off waits for more speed.
// ARM is the distance from the centre of mass to the RAPIERs (elevon_limit_update), 0 when unknown.
function takeoff_loaded_requirement {
    parameter estimate, model_config, arm.
    local load_config is model_config["Loaded"].
    if estimate["mass_t"] <= load_config["mass_t"] and arm <= load_config["arm_m"] { return 0. }
    if arm <= 0 { return estimate["required_runway_m"]. }
    return max(estimate["required_runway_m"],load_config["margin"]*(load_config["clear_m"]+
        load_config["clear_per_t"]*(estimate["mass_t"]-load_config["clear_mass_t"])+
        load_config["clear_per_arm"]*(arm-load_config["clear_arm_m"]))).
}

// Shared empirical altitude/mass ground-roll fit. It does not certify lift,
// climb, braking or obstacle clearance. Callers apply the returned mass scale.
function takeoff_roll_calibration {
    parameter craft_mass, field_altitude_m, runway_key, reference_speed_mps, fit_kind, model_config.
    local altitude_delta is max(0,field_altitude_m-model_config["v1_roll_reference_altitude_m"]).
    local quadratic_term is 0.
    local mass_exponent is 1.
    local fitted_delta is altitude_delta.
    if model_config:haskey("roll_altitude_quadratic") {
        set quadratic_term to model_config["roll_altitude_quadratic"].
        set mass_exponent to model_config["roll_mass_exponent"].
        set fitted_delta to min(altitude_delta,model_config["roll_fit_maximum_altitude_m"]-
            model_config["v1_roll_reference_altitude_m"]).
    }
    // Beyond the fit range continue the nonnegative endpoint slope, so the
    // quadratic can never turn around and predict a shorter high-altitude roll.
    local endpoint_slope is max(0,model_config["v1_roll_altitude_exponent"]+
        2*quadratic_term*fitted_delta).
    local altitude_log_factor is model_config["v1_roll_altitude_exponent"]*fitted_delta+
        quadratic_term*fitted_delta^2+endpoint_slope*(altitude_delta-fitted_delta).
    local altitude_k is model_config["v1_roll_fit_coefficient"] *
        2.718281828459045^altitude_log_factor.
    local runway_factor is 1.
    local fit_model is "three_field_v2".
    // Retain the previously measured Area-15 correction; the new altitude and
    // mass coefficients are shared by all runways, including Harvester.
    if model_config["v1_roll_runway_factors"]:haskey(runway_key) {
        set runway_factor to model_config["v1_roll_runway_factors"][runway_key].
        set fit_model to "runway_fit_v3".
    }
    local fitted_k is altitude_k*runway_factor*(1+model_config["v1_roll_margin_fraction"]).
    // Preserve the conservative low-field floor.
    if fit_kind = "rotation" { set fitted_k to max(model_config["roll_coefficient"],fitted_k). }
    local result is lex("coefficient",fitted_k,"mass_scale",(craft_mass/model_config["reference_mass_t"])^mass_exponent,
        "model",fit_model,"within_fit_bounds",false,"evidence","none","runway_factor",runway_factor).
    if model_config:haskey("roll_altitude_quadratic") {
        set result["model"] to "global_roll_v4".
        set result["evidence"] to model_config["roll_fit_evidence"].
        set result["within_fit_bounds"] to field_altitude_m >= model_config["roll_fit_minimum_altitude_m"] and
            field_altitude_m <= model_config["roll_fit_maximum_altitude_m"] and
            craft_mass >= model_config["roll_fit_minimum_mass_t"] and
            craft_mass <= model_config["roll_fit_maximum_mass_t"] and
            reference_speed_mps >= model_config["roll_fit_minimum_speed_mps"] and
            reference_speed_mps <= model_config["roll_fit_maximum_speed_mps"].
    }
    return result.
}

// Poseidon runway preflight assessment. Generic runway geometry is provided by
// lib_navigation; craft assumptions remain in AVES.
function assess_takeoff_runway {
    parameter selected_runway.
    // Open ground on another body (ascent_body.ks) has its own estimate.
    if selected_runway:haskey("length_m") { return ascent_ground_estimate(selected_runway). }
    local takeoff_config is AVES["Takeoff"].
    local estimate is takeoff_performance(ship:mass,0,AVES["Speed"]["Rotate"],AVES["Ascent"]["rotate_pitch"]).
    set estimate["remaining_runway_m"] to 0.
    set estimate["geometry_valid"] to false.
    set estimate["along_track_m"] to 0.
    set estimate["cross_track_m"] to 0.
    set estimate["facing_error_deg"] to 0.
    set estimate["runway_key"] to "".
    set estimate["field_altitude_m"] to ship:altitude.
    set estimate["mass_t"] to ship:mass.
    set estimate["nominal_propulsion_assumed"] to true.
    if ship:body:name <> takeoff_config["body"] or selected_runway["heading"] < 0 {
        set estimate["reason"] to "unknown_runway_or_body".
        return estimate.
    }
    local runway_length is calcdistance_m(selected_runway["start"],selected_runway["end"]).
    local start_distance is calcdistance_m(selected_runway["start"],ship:geoposition).
    local bearing_error is normalized_heading_error(heading_between(selected_runway["start"],ship:geoposition),selected_runway["heading"]).
    local facing_error is normalized_heading_error(compass_for(),selected_runway["heading"]).
    local geometry is takeoff_runway_geometry(runway_length,start_distance,bearing_error,facing_error,takeoff_config["geometry"]).
    set estimate to takeoff_performance(ship:mass,geometry["remaining_m"],AVES["Speed"]["Rotate"],AVES["Ascent"]["rotate_pitch"],
        1,1,selected_runway["location"],selected_runway["runway_num"],geometry["along_track_m"],takeoff_config,ship:altitude).
    set estimate["remaining_runway_m"] to geometry["remaining_m"].
    set estimate["runway_key"] to selected_runway["location"]+"/"+selected_runway["runway_num"].
    set estimate["field_altitude_m"] to ship:altitude.
    set estimate["mass_t"] to ship:mass.
    set estimate["nominal_propulsion_assumed"] to true.
    set estimate["geometry_valid"] to geometry["valid"].
    set estimate["facing_error_deg"] to facing_error.
    set estimate["along_track_m"] to geometry["along_track_m"].
    set estimate["cross_track_m"] to geometry["cross_track_m"].
    if not geometry["valid"] {
        set estimate["model_valid"] to false.
        set estimate["sufficient"] to false.
        set estimate["estimated_feasible"] to false.
        set estimate["departure_status"] to "unknown".
        set estimate["reason"] to "not_aligned_on_runway".
    }
    if ship:altitude < takeoff_config["minimum_altitude_m"] or ship:altitude > takeoff_config["maximum_altitude_m"] {
        set estimate["model_valid"] to false.
        set estimate["sufficient"] to false.
        set estimate["departure_status"] to "unknown".
        set estimate["reason"] to "unvalidated_atmosphere".
        if estimate["roll_within_fit_bounds"] {
            set estimate["reason"] to "ground_roll_fit_departure_unvalidated".
        }
    }
    return estimate.
}

function ask_abort_modes {
    parameter scenarios, phase.
    local ro is scenarios["rapiers_out"].
    local no is scenarios["nervs_out"].
    if phase = "apoapsis_build" or phase = "coast" or phase = "insertion" or phase = "circularize" or phase = "circ" or
       (defined recovery_nominal_cutoff and recovery_nominal_cutoff) {
        if no > 0 { return "edr". }
        return "ato".
    }
    if phase = "closed_cycle_climb" {
        if no > 0 {
            if ro < 4 { return "aed". }
            return "edr".
        }
        return "ato".
    }
    if phase = "nerv_assist" {
        if ro >= 4 { return "contingency_abort". }
        if no > 0 or ro >= 2 { return "aed". }
        return "ato".
    }
    if ro >= AVES["Abort"]["contingency_rapiers_out"] { return "contingency_abort". }
    if phase = "launch" { return "runway_abort". }
    if phase = "rotate" or phase = "ascent_alignment" { return "rtls". }
    return "atr".
}

function create_abort_state {
    parameter abort_info, origin_step, departure_runway.
    local lf_origin is ship:liquidfuel.
    local cutoff is false.
    if defined recovery_initial_lf { set lf_origin to recovery_initial_lf. }
    if defined recovery_nominal_cutoff { set cutoff to recovery_nominal_cutoff. }
    return lex(
        "active",abort_info["abort"],"mode",abort_info["mode"],
        "managed",abort_info["mode"] = "aed" or abort_info["mode"] = "ato" or abort_info["mode"] = "edr",
        "current_ascent_phase",origin_step,"nominal_cutoff",cutoff,
        // An abort must be able to use all remaining oxidizer in RAPIER
        // closed cycle. Preserve the LF floor for NERV/landing margins, but
        // do not strand oxidizer behind a recovery reserve.
        "lf_reserve",lf_origin*0.1,"ox_reserve",0,
        "orbit_attempted",false,"orbit_abandoned",false,"suppress_orbit",false,"rejected_targets",lex(),"committed",false,
        "submode",abort_info["scenario"]["rapiers_out"] + "RO",
        "phase","initialize","phase_entered",time:seconds,"source_step",origin_step,
        "scenario",abort_info["scenario"],"engines",abort_info["engines"],
        "departure_runway",departure_runway,"nervs_were_active",nervs,
        "runway_stop",lex("roll_distance_m",0,"required_stop_distance_m",0,"runway_remaining_m",0,"model_valid",false,"permitted",false),
        "target",lex("selected",false,"location","","runway_num","","start","","end","","heading",-1,"altitude",-1,"distance_m",0,"score",0),
        "policy",lex("use_nervs",false,"fuel_dump",false,"target_mass",ship:mass,"turn_bank",0),
        "handoff",lex("started",false,"complete",false),
        "result",lex("success",false,"reason",""),
        "last_failure_refresh",time:seconds
    ).
}

function abort_refresh_state {
    parameter state.
    local snapshot is abort_engine_snapshot().
    local engines is state["engines"].
    for kind in snapshot:keys {
        if defined recovery_engines or (kind = "rapier" and rapiers) or (kind = "nerv" and nervs) {
            if not engines:haskey(kind) { engines:add(kind,snapshot[kind]). }
            else {
                local known is engines[kind].
                local known_ids is known["failed_ids"].
                local live_ids is snapshot[kind]["failed_ids"].
                if live_ids:length > 0 {
                    for identity in live_ids:keys { set known_ids[identity] to true. }
                }
                set known["failed"] to known_ids:length.
                set known["working"] to max(0,known["installed"]-known["failed"]).
            }
        }
    }
    local rapiers_out is engines["rapier"]["failed"].
    local nervs_out is engines["nerv"]["failed"].
    local scenario is state["scenario"].
    set scenario["rapiers_out"] to rapiers_out.
    set scenario["nervs_out"] to nervs_out.
    set state["submode"] to rapiers_out+"RO".
    set state["failure_summary"] to rapiers_out+"RO,"+nervs_out+"NO".
    set state["last_failure_refresh"] to time:seconds.
    recovery_apply_limits().
    if rapiers_out >= AVES["Abort"]["contingency_rapiers_out"] and
       not (state:haskey("managed") and state["managed"]) and
       state["mode"] <> "contingency_abort" {
        flight_log_event("contingency_escalation","from="+state["mode"]+"|rapiers_out="+state["scenario"]["rapiers_out"]).
        set state["mode"] to "contingency_abort".
        set state["phase"] to "initialize".
        set state["phase_entered"] to time:seconds.
        set state["target"]["selected"] to false.
        set state["handoff"]["started"] to false.
    }
    return state.
}

// SETFIELD on a missing or get-only field aborts the whole program and a script
// cannot catch it. kOS lists each visible field in ALLFIELDS as
// "(settable) name, is type" or "(get-only) name, is type".
function part_field_settable {
    parameter part_module, field_name.
    if not part_module:hasfield(field_name) { return false. }
    local settable_entry is "(settable) "+field_name+",".
    for field_entry in part_module:allfields {
        if field_entry:contains(settable_entry) { return true. }
    }
    return false.
}

// Set an on/off part field only when it differs. GETFIELD returns a Boolean for
// a KSP toggle; "command" is what SETFIELD receives (any text means true).
// Returns "" when the field holds the wanted state, else why it does not.
function part_toggle_set {
    parameter part_module, field_name, wanted, command.
    if not part_module:hasfield(field_name) { return "no_field:"+field_name. }
    if part_module:getfield(field_name):tostring = wanted:tostring { return "". }
    if not part_field_settable(part_module,field_name) { return "read_only:"+field_name. }
    part_module:setfield(field_name,command).
    return "".
}

// Called every control tick by some recovery loops. A valve that cannot take
// the command is logged once and skipped, so the abort flow always continues.
function abort_set_fuel_dump {
    parameter enabled.
    local valve_count is 0.
    local applied_count is 0.
    local dump_failure is "".
    for drain_part in ship:partstitledpattern("FTE-1") {
        set valve_count to valve_count+1.
        local valve_failure is "no_module".
        if drain_part:hasmodule("ModuleResourceDrain") {
            local drain_module is drain_part:getmodule("ModuleResourceDrain").
            if enabled {
                set valve_failure to part_toggle_set(drain_module,"Drain",true,"Started").
                if valve_failure = "" {
                    set valve_failure to part_toggle_set(drain_module,"Drain Mode",true,"Vessel").
                }
            } else {
                set valve_failure to part_toggle_set(drain_module,"Drain",false,false).
            }
        }
        if valve_failure = "" { set applied_count to applied_count+1. }
        else { set dump_failure to valve_failure. }
    }
    if valve_count = 0 { set dump_failure to "no_valve". }
    // Checks can load this library without the logger.
    if defined POS_LOG_LAST_FUEL_DUMP {
        flight_log_fuel_dump(enabled,applied_count,valve_count,dump_failure).
    }
}

function abort_select_runway {
    parameter config_select is AVES["Abort"]["RunwaySelection"].
    local candidate_rows is list().
    local selection_ut is time:seconds.
    local runways is location_constants["kerbin"].
    local best is lex("selected",false,"location","","runway_num","","start","","end","","heading",-1,"altitude",-1,"distance_m",0,"score",999999999999).
    // The departure field is the preferred return while it is close: a turn back to a long,
    // familiar runway beats a short strip ahead (Island is 1.2 km, too short loaded).
    local departure_location is "".
    if defined abort_state and abort_state:haskey("departure_runway") and
       abort_state["departure_runway"]:istype("Lexicon") and abort_state["departure_runway"]:haskey("location") {
        set departure_location to abort_state["departure_runway"]["location"].
    }
    for runway_key in runways:keys {
        if runway_key:endswith("_start") and runway_key:contains("_runway_") {
            local parts is runway_key:split("_runway_").
            local location_name is parts[0].
            local runway_number is parts[1]:split("_")[0].
            local end_key is location_name + "_runway_" + runway_number + "_end".
            if runways:haskey(end_key) and KerbinRunwayalt:haskey(location_name + "_runway") {
                local runway_start_ is runways[runway_key].
                local runway_end_ is runways[end_key].
                local distance_ is calcdistance_m(ship:geoposition,runway_start_).
                local candidate_row is lex("location",location_name,"runway_num",runway_number,
                    "distance_m",distance_,"heading_error",-1,"penalty_m",0,"score",-1,"eligible",false).
                candidate_rows:add(candidate_row).
                local runway_length is calcdistance_m(runway_start_,runway_end_).
                set candidate_row["length_m"] to runway_length.
                if distance_ <= config_select["maximum_distance"] and runway_length >= config_select["minimum_length_m"] {
                    local bearing_error is abs(normalized_heading_error(heading_to_target(runway_start_),compass_for_prograde())).
                    local score_ is distance_ + bearing_error * config_select["heading_weight"].
                    if bearing_error > config_select["ahead_angle"] { set score_ to score_ + config_select["behind_penalty"]. }
                    if location_name = departure_location and distance_ <= config_select["departure_radius_m"] {
                        set score_ to distance_.
                    }
                    set candidate_row["heading_error"] to bearing_error.
                    set candidate_row["penalty_m"] to score_-distance_-bearing_error*config_select["heading_weight"].
                    set candidate_row["score"] to score_.
                    set candidate_row["eligible"] to true.
                    if score_ < best["score"] {
                        local altitude_ is KerbinRunwayalt[location_name + "_runway"].
                        set best to lex(
                            "selected",true,"location",location_name,"runway_num",runway_number,
                            "start",runway_start_,"end",runway_end_,"heading",heading_between(runway_start_,runway_end_),
                            "altitude",altitude_,"distance_m",distance_,"score",score_
                        ).
                    }
                }
            }
        }
    }
    if best["selected"] {
        flight_log_event("atr_runway_selected","location=" + best["location"] + "|runway=" + best["runway_num"] + "|distance_m=" + round(best["distance_m"]) + "|score=" + round(best["score"])).
    }else{
        flight_log_event("atr_runway_selection_failed","").
    }
    set best["candidates"] to candidate_rows.
    set best["assessment_ut"] to selection_ut.
    set best["search_complete"] to true.
    set best["selection_rule"] to "range_heading_penalty_length_departure".
    if defined POS_LOG_LEVEL { flight_log_runway_candidates(best,"atr"). }
    return best.
}
local Poseidon_SSTO is lex().
Poseidon_SSTO:add("Speed",Lexicon("MaxSpeed",2400,"MinSpeed",100,"Rotate",110)).
// Aircraft-style ascent profile.  Keep all Poseidon-specific ascent tuning here
// so the flight logic remains readable and can be adjusted without hunting for
// thresholds in the state machine.
Poseidon_SSTO:add("Ascent",lex(
    // Display reference only: two measured rolls at 1252-1254 m reached
    // 113.6 m/s surface speed, near the V1 model's 1255 m validity limit.
    // Actual V1 remains the live runway_abort_feasibility decision.
    "liftoff_height_above_runway",13,
    "rotate_height_above_runway",30,
    "rotate_pitch",20,
    "display_altitude",70000,
    "display_speed",2100,
    "default_launch_heading",90,
    "shallow_climb_pitch",9,
    "speed_build_target",440,
    // When the orbital ascent course differs substantially from the runway,
    // turn at a manageable speed before starting the normal acceleration run.
    "runway_alignment_heading_threshold",10,
    "runway_alignment_completion_tolerance",5,
    "runway_alignment_throttle_ramp_start",200,
    "runway_alignment_speed_limit",300,
    "runway_alignment_target_aoa",10,
    "runway_alignment_bank",45,
    "alignment_min_vs",2,
    "alignment_full_bank_vs",15,
    "alignment_target_vs",12,
    "alignment_vs_gain",0.5,
    "alignment_max_aoa",20,
    "alignment_max_pitch",30,
    "speed_build_pitch",10,
    "climb_altitude",20000,
    "climb_target_speed",1500,
    "climb_pitch",12,
    "nerv_pitch", 9,
    "nerv_activation_altitude",20000,
    "minimum_climb_vertical_speed",5,
    "closed_cycle_min_altitude",23000,
    "closed_cycle_max_altitude",57000,
    "closed_cycle_pitch_start",10,
    "closed_cycle_pitch_rate",1,
    "closed_cycle_pitch_max",30,
    "rapier_cutoff_apoapsis",57000,
    "apoapsis_build_pitch",15,
    "space_altitude",70000,
    "heading_tolerance",5,
    "speed_gain_threshold",0.5,
    "vertical_speed_recovery_pitch",2,
    "vertical_speed_recovery_threshold",0,
    "apoapsis_margin",500,
    "inclination_heading_fallback",90,
    // Ground-hold phasing for an ascent that has a same-body rendezvous target.
    // The table gives, per insertion apoapsis altitude (m), the seconds from the
    // launch command to the start of the insertion burn and the degrees flown in
    // the orbit plane by then (ascent_insertion events in the flight log).
    // Re-fit it from flight logs whenever the ascent profile changes.
    "rendezvous_insertion_table",list(list(100000,1260,212.1),list(150000,1302,210.2),list(250000,1558,240.8)),
    "rendezvous_turn_seconds",192,
    "rendezvous_window_angle",0.3,
    "rendezvous_plane_angle",1.5,
    "rendezvous_phase_bias",0
)).
// Poseidon takeoff model coefficients and evidence limits. The model is
// advisory outside these measured conditions; update from logged flights.
Poseidon_SSTO:add("Takeoff",lex(
    // Local engine readiness, independent of the runway performance estimate.
    "Spool",lex("ready_fraction",0.90,"timeout_seconds",30,"minimum_available_kn",1),
    // Where the wheels were clear of the runway for good, KSC 09: 1540 m (flight 804, F, 65.5 t, arm 5.24 m), 2068 and
    // 2146 m (828 and 813, XLR, 69 t, 5.99 m), 2332 m (817, F with 10 t, 75.5 t, 6.05 m). The XLR with 3, 6 and 10 t
    // (904, 900, 891) did not get clear in 2432 m. mass_t and arm_m: above either, the craft counts as loaded.
    "Loaded",lex("mass_t",70.05,"arm_m",6.05,"margin",1.1,"clear_m",2110,"clear_mass_t",69.1,"clear_arm_m",5.99,
        "clear_per_t",29,"clear_per_arm",620),
    // true: run preflight checks but attempt takeoff despite a refusal.
    // Engine-failure aborts and in-flight terrain protection remain active.
    "override_preflight_refusals",false,
    // Launch from open ground on another body (ascent_body.ks): what counts as rollable.
    "Ground",lex("length_m",5000,"spacing_m",50,"minimum_height_m",1,"maximum_grade",0.04,"maximum_step_m",1.5),
    // The Mk2 bay doors need about 5 s; the brakes stay on that long after an open bay is found.
    "bay_door_seconds",6,
    "body","Kerbin",
    "reference_mass_t",69.5,"minimum_mass_t",68.72565,"maximum_mass_t",70.04567,
    "roll_coefficient",0.085,"lift_speed_mps",133,"rotation_response",3.6,
    // Shared log-quadratic altitude / power-law mass roll fit. Fit flights
    // 369/373/374/375/433/434; check flights 376/380/381/435 independently.
    // The last two failed heavy Harvester departures inform ground roll only.
    // Keep the original low-field floor and a separate 2% acceleration reserve.
    "v1_roll_fit_coefficient",0.09770677642386852,"v1_roll_reference_altitude_m",72.68,
    "v1_roll_altitude_exponent",0.00012206929617381205,"v1_roll_margin_fraction",0.02,
    "roll_altitude_quadratic",-0.00000001379891726,"roll_mass_exponent",0.9816286771949775,
    "roll_fit_minimum_altitude_m",72,"roll_fit_maximum_altitude_m",3956,
    "roll_fit_minimum_mass_t",38.21,"roll_fit_maximum_mass_t",72.30,
    "roll_fit_minimum_speed_mps",20,"roll_fit_maximum_speed_mps",110.75,
    "roll_fit_evidence","takeoff_global_20261222",
    // Measured ground roll / shared curve, 80-110 m/s. The curve needs no
    // factor at KSC/09 (0.99, 100 rolls from two installs), KSC/27, Desert,
    // Harvester, Nye Island or Round Range (0.97-1.02). Area-15/31: 0.81-0.84,
    // 5 rolls. Dununda/21: 0.90-0.91, flights 437/439/441. Kermundsen/01 and
    // Meeda/07 also rolled short, but one flight each is no basis for a factor.
    "v1_roll_runway_factors",lex("Area-15/31",0.8437635112,"Dununda/21",0.915),
    "climb_distance_m",1230,"climb_mass_exponent",2,
    "distance_margin_fraction",0.15,"screen_height_m",35,
    "validated_rotation_speed_mps",110,"rotation_speed_tolerance_mps",0.01,
    "validated_rotation_pitch_deg",20,"rotation_pitch_tolerance_deg",0.01,
    "density_ratio_tolerance",0.001,"thrust_ratio_tolerance",0.001,
    "minimum_altitude_m",70,"maximum_altitude_m",325,
    "stop_reference_slope",0.055,"stop_reference_margin_m",30,
    "minimum_stop_reference_speed_mps",13,"maximum_stop_reference_speed_mps",113.6,
    // Allow the craft origin at the KSC spawn (flight_369: 8.54 m behind start).
    "geometry",lex("start_tolerance_m",15,"cross_track_tolerance_m",20,"facing_tolerance_deg",10),
    "demonstrated_departure",lex(
        "site","Nye-Island","direction","15","minimum_mass_t",68.72565,
        "maximum_mass_t",68.82,"maximum_start_offset_m",5,"minimum_runway_m",1515,
        "evidence","flight_20_22_and_maintainer_confirmation"
    )
)).
// Airless-body departure profile.  The RAPIERs are deliberately only a brief
// liftoff assist: once clear of the rear wheel/tail support, ascent is NERV-only.
Poseidon_SSTO:add("VacuumAscent",lex(
    "default_orbit_altitude",15000,"default_inclination",0,
    "minimum_orbit_altitude",5000,"minimum_nerv_twr",1.05,
    // The RAPIER kick only needs enough vertical thrust to unweight the rear
    // support. Do not wait for a mechanically constrained craft to stand
    // fully upright before permitting that kick.
    // A heavy craft may stop below it (69 t at 19 degrees, flight 696). After the timeout the lower
    // pitch is enough if the NERVs alone then push up with this many times the weight.
    "minimum_liftoff_pitch",20,"vertical_timeout",12,"shallow_liftoff_pitch",10,"shallow_liftoff_twr",1.3,
    // On the Mun they do not (44 t resting at 16.6 degrees, 0.48 times the weight, flight 841). Then the RAPIERs
    // stay lit after the kick until the climb lasts while the nose comes up, or the nose turns as fast as the
    // wheels can still stop: in flight 845 they burned 2 s, left the craft turning at 28 degrees a second and it
    // went over its back into the ground. Four RAPIERs burn 27 units a second.
    "shallow_rapier_twr",1.5,"shallow_rapier_oxidizer",60,"shallow_release_climb",2,"shallow_release_twr",1.1,
    "shallow_release_turn_rate",9,"shallow_turn_rate",1.5,"rapier_closed_thrust",180,
    "nerv_spool_time",1,"rapier_kick_duration",1.5,
    "liftoff_radar_altitude",3,"liftoff_vertical_speed",1,"gear_retract_time",1,
    "pitch_start_clearance",100,"minimum_vertical_speed",5,"vertical_recovery_pitch",65,
    // Starting the turn at 60 instead of 75 degrees saves about 50 m/s on the Mun, 28 on Ike and 8 on
    // Minmus (point-mass runs of the same laws, tests/test_vacuum_ascent_plane.py).
    "initial_pitch",60,"terminal_pitch",10,"prograde_blend_speed",450,
    // Closed-loop plane steering, see ThinAtmosphereAscent. A negative window lead is worked out
    // from the thrust and the size of the body.
    "plane_gain_time",300,"plane_max_yaw",35,"plane_yaw_gain",4,"plane_window_lead",-1,
    "apoapsis_margin",100,"maximum_ascent_duration",900,
    "node_minimum_lead_time",20,"node_coast_lead_time",45,"node_alignment_timeout",35,"node_thrust_loss_time",2,
    "node_alignment_error",2,"node_completion_dv",0.25,"node_iterations",48,
    "node_max_adjustment",20,"orbit_tolerance",300,
    // After the orbit is reached: turn it when it is more than this off the plane, for at most
    // this many m/s, and give the craft this long to turn first.
    "plane_trim_angle",0.5,"plane_trim_dv",25,"plane_trim_wait",120
)).
// Overrides for a body flagged rocket_ascent (Duna). Simulator only, from
// Duna_Ascent_Probe.ks runs on 2026-12-11: after a landing with about 2,000 LF
// and 400 Ox the NERVs give TWR 0.9, so the closed-cycle RAPIERs stay lit
// until the oxidizer is gone (it is dead weight for the NERVs). About 250 Ox
// was the least that gave a clean climb; less left the craft skimming the
// ground. Altitudes are metres above the atmosphere. Insertion is a
// closed-loop burn at the apoapsis, because a node planned inside the
// atmosphere does not survive the drag and low thrust.
// Engine-out policy (simulator only, 2026-12-12). A NERV is lost when the
// lit NERV thrust drops 25% below its liftoff value. The reach check
// (vacuum_ascent_reach_predict) then decides continue / lower orbit /
// stop, and re-checks every 20 s; a stop after a continue needs two
// checks in a row. With one NERV the simulator reached orbit only from a
// loss at about 70 s on, with the 60 degree pitch ceiling (30 and 90 did
// worse). Stock RAPIER closed cycle burns LF:Ox 0.9:1.1 by units, both
// 5 kg, so Ox is 0.55 of its mass flow. One NERV pushes 31.9 kN*m off the
// centreline against 28 kN*m of reaction-wheel yaw (no RCS in that
// figure), so the throttle is trimmed or cut while the nose is off.
Poseidon_SSTO:add("ThinAtmosphereAscent",lex(
    "default_orbit_above_atm",10000,"minimum_orbit_above_atm",3000,
    "minimum_nerv_twr",0.6,"minimum_liftoff_oxidizer",200,"vertical_timeout",45,
    "rapier_release_oxidizer",1,"rapier_release_nerv_twr",1.25,
    "maximum_aoa",10,"aoa_limit_airspeed",60,
    "initial_pitch",75,"prograde_blend_speed",600,"maximum_ascent_duration",1800,
    "insertion_rebuild_margin",1000,"insertion_apoapsis_tolerance",2000,
    "insertion_vs_time",30,"insertion_max_vs",40,"insertion_vs_gain",0.25,
    "insertion_min_pitch",-10,"insertion_max_pitch",30,
    "insertion_periapsis_tolerance",3000,"insertion_minimum_lead",5,
    "engine_loss_fraction",0.25,"rapier_oxidizer_share",0.55,
    "reach_step",5,"reach_coast_step",20,"reach_horizon",3000,
    "reach_check_interval",20,"reach_stop_confirmations",2,
    "engine_out_max_pitch",60,"escape_guard_factor",2,
    "engine_out_cut_error",30,"engine_out_trim_error",5,"engine_out_cap_rate",0.04,"engine_out_ceiling_step",0.03,"engine_out_min_cap",0.3,
    // Closed-loop orbital-plane steering: seconds to remove an out-of-plane offset, the largest
    // yaw from the in-plane direction, the yaw per unit of cross speed over along speed, and the
    // seconds of climb the launch window is moved ahead by.
    "plane_gain_time",150,"plane_max_yaw",35,"plane_yaw_gain",2,"plane_window_lead",170
)).
Poseidon_SSTO:add("Abort",lex(
    "contingency_rapiers_out",4,
    "RunwayStop",lex(
        "stop_speed",1,"command_pitch",-5,
        "distance_slope",0.54,"distance_margin_m",50,
        "validated_roll_distance_m",1255
    ),
    "RTLS",lex(
        "minimum_turn_speed",200,"turn_bank",55,"target_aoa_min",15,
        "reciprocal_heading_tolerance",5,"handoff_minimum_altitude",1000,
        "turnback_climb_aoa",18,"turnback_max_prograde_pitch",10,"gear_retract_distance",2000,
        "airborne_pitch_margin",1,"low_alt_pitch_margin",5,
        "1RO",lex("use_nervs",false,"fuel_dump",false,"target_mass",70),
        "2RO",lex("use_nervs",true,"fuel_dump",true,"target_mass",60),
        "3RO",lex("use_nervs",true,"fuel_dump",true,"target_mass",50)
    ),
    "RunwaySelection",lex("maximum_distance",400000,"heading_weight",350,"ahead_angle",100,"behind_penalty",50000,
        "minimum_length_m",2000,"departure_radius_m",80000)
)).
Poseidon_SSTO:add("MaxAeroturnAlt",60000).
Poseidon_SSTO:add("MaxRoll",40).
Poseidon_SSTO:add("MaxPitch",48).
Poseidon_SSTO:add("MinPitch",-30).
Poseidon_SSTO:add("MaxYaw",40).
Poseidon_SSTO:add("Rotation_rate",lex("high",10,"low",18)).
Poseidon_SSTO:add("Pitch_rate",lex("high",4,"low",9)).
// Fifteen-degree outer approach, gradual pull-up from 3.6 km to 1 km,
// then a three-degree reference aimed 100 m past the runway start. The existing
// flare carries touchdown just beyond that point. Choose the
// steep-line intercept so the Hermite join has constant positive curvature:
// height loss = span * mean(endpoint gradients). At 130 m/s this calls for
// about 1.40 m/s^2 upward acceleration over 20 s, before height-based flare.
Poseidon_SSTO:add("Glideslope",lex(
    "angle1",0.268,
    "angle2",0.0524077793,
    "target1",3600-((1000+100)*0.0524077793+2600*(0.268+0.0524077793)/2)/0.268,
    "preflare_start",3600,
    "preflare_end",1000,
    "shallow_aimpoint",100,"runway_shift",0,"shallow_cut",0,"unpowered",false,
    // terminal_profile_for_load sets angle1 and target1: the full gradient up to this approach speed
    // over the normal one (cargo, mass), flatter above it.
    "full_gradient",0.268,"full_gradient_speed_scale",1.05
)).
// Final flare controller.  A more negative touchdown_vertical_speed and a
// lower flare_start_altitude make a firmer, shorter landing; raising either
// makes the touchdown softer at the cost of more runway.
Poseidon_SSTO:add("Landing",lex(
    "flare_start_altitude",35,
    "touchdown_altitude",3,
    "approach_vertical_speed",-7,
    "touchdown_vertical_speed",-0.7,
    // Above about 1.4 m/s the main gear runs out of its 0.2 m of travel before KSP's wheel force starts.
    // KSP then throws the leg up at 16 m/s and now and then the wing comes off
    // (docs/validation/touchdown-wing-loss.md). Below that nothing happens at all.
    "runway_touchdown_distance",350,"runway_touchdown_sink",0.6,"runway_flare_maximum_sink",7,
    // Deceleration of the sink over the whole flare (at least what the height needs, about 0.55 m/s^2).
    // Runways shorter than round_out_length get the firmer flare_acceleration and an
    // earlier contact: Block 2 needs 600 m to stop after it.
    "runway_round_out_acceleration",0.57,"runway_round_out_length",1800,"runway_flare_acceleration",0.7,"short_runway_shift",220,
    // Without thrust the shallow part of the final costs 1 m/s every 80 m: at 106 m/s the craft had no lift left
    // for the flare and hit the ground before the runway (flights 1067, 1068). It ends later and further in.
    "unpowered_shift",-100,"unpowered_shallow_cut",300,"unpowered_check_altitude",8000,"unpowered_confirm_time",2,
    // Nor may the airbrakes hold it at 130 m/s on the way down: Block 2 then touched at 3.2 to 3.8 m/s
    // (flights 1069, 1070), with 10 m/s more at 2.1 to 3.1 (1086 to 1089). Long runways have the room.
    "unpowered_extra_speed",20,
    // ship:altitude above the wheels at contact, used until the wheels are over the runway and measured.
    "runway_wheel_height",4.2,
    // Pitch in the flare: degrees per m/s of sink error, seconds of look-ahead, degrees per m/s^2 of planned
    // deceleration, standing error taken out in degrees per second and m/s, degrees per second.
    "round_out_pitch_gain",1.3,"round_out_response_lead",0.45,"round_out_feedforward",2.3,
    "round_out_trim_rate",0.38,"round_out_trim_limit",4,"round_out_pitch_rate",10,
    // Extra degrees of command per degree the nose is away from the wanted pitch, less per degree per second.
    "round_out_nose_gain",0.9,"round_out_nose_damping",0.64,
    // This close to the runway a craft that hangs is set down: degrees more per m/s of missing sink. Flight 1075
    // skimmed over 100 m of the Island runway and ran off its end.
    "settle_clearance",0.3,"settle_pitch_gain",1.5,
    // Thrown up after a contact: this control stays on while the wheels are bounce_clearance off the
    // ground and the craft still flies (bounce_minimum_speed).
    "bounce_contact_sink",0.3,"bounce_maximum_sink",1.4,"bounce_minimum_pitch",3,"bounce_pitch_gain",1.5,"bounce_response_lead",0.7,
    "bounce_clearance",0.3,"bounce_minimum_speed",85,
    "gear_leg_length",lex("GearSmall",1.72,"GearMedium",2.38,"GearLarge",3.25),
    "runway_contact_height",1.5,"minimum_rollout_distance",500,
    "centreline_lookahead",600,"centreline_bank_gain",5,"centreline_heading_limit",5,"centreline_bank_limit",8,
    // Ground correction aims at the stopping point, at least this far ahead.
    // Full braking measured about 12 m/s^2 (flights 380-395).
    "rollout_centreline_lookahead",150,"rollout_deceleration",12,
    // Keep the wheel brakes on through the rollout. Braked wheels slide, which
    // can leave the stop 5-8 m off centre, but releasing them to steer weaved
    // every time and used up to 1.2 km (flights 458, 460, 464, 475, 477, 480).
    // One-sided braking while rocking on the gear swung the nose 16 degrees
    // off the runway and wrecked the craft (flight 462).
    "rollout_brake_roll_limit",6,"rollout_brake_roll_clear",3,"rollout_brake_roll_seconds",3,"rollout_brake_roll_reserve",150,
    "pitch_gain",2.9,
    // Preflare/flare tracking: support the flight-path angle, damp the
    // measured sink response and prevent rapid unloading (flight 488).
    // Measured on flights 378 and 380: the nose follows the command like a
    // critically damped 2 rad/s system and 1 degree of AoA gives 2.1 m/s^2.
    // Gain 1.8 with 0.5 s lead cycled the pitch every 4-5 s. Those flights had
    // doubled lift: with normal lift 1 degree gives 1.2 m/s^2 at 130 m/s, so
    // this gain is slower and better damped than intended (71 instead of 52
    // degrees phase margin; 1.6 would restore it). Flight 601 landed with 1.2
    // on normal lift, 1-2 m/s behind the preflare command.
    "tracking_pitch_gain",1.2,"pitch_response_lead",0.8,
    "pitch_acceleration_filter",0.25,"pitch_acceleration_limit",8,
    "pitch_rate_up",6,"pitch_rate_down",3,
    // Match the shallow 3-degree glide at approach speed. Capturing -4 too
    // early held the craft above profile and moved flare beyond its aimpoint.
    "preflare_capture_vs",-6.5,"preflare_height_reserve",10,"preflare_terrain_reserve",10,
    // The curved profile itself needs 1.6-1.9 m/s^2. A schedule planned at
    // 1.5 levelled off above it and moved touchdown down the runway.
    "preflare_pullup_acceleration",2.2,
    "corridor_height_gain",0.35,
    "maximum_flare_climb",3,"maximum_flare_trim",15,
    "maximum_flare_sink_error",3.5,"maximum_flare_height_deficit",8,
    "minimum_turn_pitch",-2,
    // The preflare starts at a -15 degree path and about -10 degrees pitch.
    // Holding it at the flare's -2 floor stopped the descent early and left
    // the craft 80 m above the profile, touching down 680-960 m along the
    // runway (flights 346-369; Island 27 ran off the end, flight 367).
    "preflare_minimum_pitch",-12,
    "maximum_turn_pitch",25,
    "rollout_pitch",0,"rollout_pitch_rate",6,
    // Preserve the 125 m/s approach reference through the long preflare.
    "brake_on_speed",135,
    "brake_off_speed",130,
    "speed_gain",0.12,"speed_preview_seconds",3,"maximum_deceleration",5,
    "maximum_throttle",0.70,
    // Lower escape speed only in the final metres over the runway itself.
    "touchdown_minimum_speed",110,"touchdown_speed_gate_height",10,
    "touchdown_speed_gate_cross_track",15,
    // Catalog elevations can sit a few metres above the threshold. Only that
    // small excess is replaced by the surveyed threshold terrain height.
    "threshold_altitude_bias",10,
    // KSC pavement is about 70 m wide. The 15 m value above is the speed-gate
    // band, not the pavement edge.
    "pavement_half_width",35,
    // An 11.9 m offset is not a centered stop. Rollout steering has to remove
    // it; this is the residual that is still accepted.
    "stop_cross_track",5,
    "wheel_brake_altitude",10,
    // Advisory full-brake stop for the landing display, never a guidance
    // input: constant wheel braking plus drag, so a = brake + drag*v^2/mass.
    // Fitted to 99 stops from the current build (lean copy, stock 496 and
    // later, and eight heavy aborts), 2026-12-22. upper_factor is the 95th
    // percentile; fitted on half the flights it covered 93-96% of the other.
    "StopModel",lex("body","Kerbin","brake_mps2",12.2,"drag_t_per_m",0.020,
        "upper_factor",1.17,"minimum_mass_t",33,"maximum_mass_t",72,
        "maximum_speed_mps",130,"evidence","ground_stop_20261222")
)).
Poseidon_SSTO:add("HacDistance",10000).
Poseidon_SSTO:add("HacRadius",1500).
Poseidon_SSTO:add("ERCLSpeed",150).
Poseidon_SSTO:add("Aeroturn_Radius",20000).
Poseidon_SSTO:add("TEAM_v_margin",20).
Poseidon_SSTO:add("TEAMAltitude",25000).
Poseidon_SSTO:add("TEAM_vvdot_t",5).
Poseidon_SSTO:add("Envelope",lex(
    "low_speed",115,
    "minimum_safe_speed",110,
    "low_speed_throttle",0.75,
    "high_speed",800,
    "entry_speed",1350,
    "max_aoa_low_speed",10,
    "max_aoa_normal",30,
    "max_aoa_high_speed",25,
    "max_aoa_entry",20,
    "max_aoa_recovery",8,
    "max_bank_low_speed",25,
    "max_bank_normal",90,
    "max_bank_high_speed",120,
    "max_bank_entry",120,
    "max_bank_recovery",0,
    "rcs_error_aoa",0.75,
    "rcs_error_general",1.5,
    "rcs_pitchdown_confirm_time",0.25,
    "rcs_general_confirm_time",0.5,
    "rcs_release_time",1.0,
    "upset_aoa",35,
    "upset_confirm_time",0.75,
    "recovery_safe_aoa",15,
    "recovery_exit_pitch",30,
    "departure_recovery_max_pitch",35,
    "departure_recovery_max_bank",30,
    "departure_recovery_min_speed",110,
    "departure_recovery_stable_time",2,
    "entry_recovery_max_bank",10,
    "entry_recovery_max_aoa_rate",2,
    "entry_recovery_stable_time",1.0,
    // Bounds on the attitude TEAM commands off prograde, in degrees, full above
    // full_speed and gone below fade_speed. Lift-correct flights: 603 held 17-18
    // and 3 of sideslip with 0.5 of roll error; roll control went at 21-23 in 611
    // and at 17-21 of sideslip. Nose-down 10 and sideslip 10-12 tracked in 602.
    "TeamAttitude",lex("maximum_incidence",18,"maximum_nose_down",10,"maximum_sideslip",10,
        "fast_incidence",14,"taper_speed",800,"fast_speed",1000,"full_speed",800,"fade_speed",600),
    "Terrain",lex(
        "enabled",true,
        "arm_max_radar_altitude",10000,
        "arm_min_groundspeed",60,
        // The pull-up flown when it is the last moment for it. Fitted to recorded
        // pull-ups, see terrain_escape_capability. Lift in kN per kPa: the wing turns less
        // of a high dynamic pressure into lift, as the craft cannot hold much AoA there.
        "Escape",lex(
            "low_pressure",13,"low_pressure_lift",52,"high_pressure",28,"high_pressure_lift",37,
            "minimum_acceleration",1.5,"maximum_acceleration",18,
            "response_seconds",0.8,"free_bank",5,"roll_rate",15,
            "climb_gradient",0.15,"maximum_climb",40,
            "powered_minimum_fuel",20,"powered_thrust_weight",0.3,
            "floor",60,"floor_fraction",0.15,"minimum_floor",10,"final_floor",20,
            // Act with this much time left; show CAUTION earlier.
            "reserve_seconds",1.5,"caution_seconds",6,
            "release_seconds",5,"release_sink",5,"release_sinking_seconds",10,"release_stable_seconds",0.5),
        // GPWS may stand down only for a captured final.  These are separate
        // from LandingCommit so final guidance can use the full safe descent
        // band without changing the touchdown handoff criteria.
        "final_inhibit_min_vertical_speed",-45,
        "final_inhibit_max_vertical_speed",-5,
        // The catch-up dive to the glideslope peaks near 172 m/s. The landing
        // commit limit of 165 re-armed GPWS halfway down it and pulled the
        // craft 570 m above the glideslope (flight 403).
        "final_inhibit_max_speed",185,
        // Permit normal localizer convergence farther out; retain the tight
        // landing-commit corridor from preflare inward.
        "final_inhibit_outer_cross_track",300,"final_inhibit_alignment_distance",6000,
        // Being below glideslope is a terrain hazard; being above it is not.
        // GPWS therefore has only this lower bound, with no upper bound.  The
        // planned preflare intentionally flies below the geometric profile;
        // while that controller is active, use its wider demonstrated corridor
        // without relaxing any of the other final-capture gates.
        "final_inhibit_min_glideslope_error",-25,
        "final_inhibit_preflare_min_glideslope_error",-40,
        // Terrain an uncaptured final may pass over: this far above the runway
        // anywhere, or this far under the glideslope ahead of the threshold.
        "final_descent_terrain_margin",50,"final_descent_profile_clearance",150,
        // A captured final keeps scanning: terrain this close under the steep
        // glideslope ahead re-arms protection. Real KSP finals kept at least
        // 500 m from 3600 m out (flights 37-644). Not flown.
        "final_captured_terrain_watch",true,"final_captured_terrain_clearance",150,
        "final_captured_terrain_release",50,
        "pullup_aoa",20,
        "pullup_min_base_pitch",0,
        // Long-range paths include turn/roll delay and lateral terrain probes.
        // No lift/20-degree-AoA capability is assumed by this predictor.
        "Navigation",lex(
            "minimum_range",15000,"maximum_range",45000,"horizon_seconds",35,
            "sample_spacing",250,"corridor_width",60,"corridor_growth",0.005,
            "stations_per_update",12,"scan_pause",0.2,"maximum_age",4,
            "roll_hold_seconds",1,"rollout_seconds",3,
            "scan_acceleration",4,"response_seconds",3,"prediction_bank",15,
            "climb_credit",10,"turn_sink_reserve",3,"clearance",150,
            // Delays at which the pull-up is tried. Half of the height step between two
            // stations is added to the room it must keep.
            "recovery_delays",list(0,2,5,10,20),"roughness_fraction",0.5,"near_tail_seconds",5,
            "lateral_search_seconds",3,"turning_lift_fraction",0.7,
            "escape_offsets",list(0,-5,5,-15,15,-30,30,-60,60),
            "escape_bank",25,"escape_heading_gain",6,
            "departure_range",18000,"departure_dogleg_distance",6000,
            "departure_heading_gain",2,"departure_response_seconds",3,"departure_speed",300,"departure_gradient",0.20,"reference_mass",69.5,
            // Flight 405: established climb about 28–35% near 69 t.
            // Derate to 20%; retain weak initial climb for the first 1 km,
            // then ramp over 2 km instead of crediting full climb at liftoff.
            "departure_initial_gradient",0.025,"departure_climb_delay",1000,"departure_climb_ramp",2000,
            "departure_initial_clearance",5,"departure_clearance_ramp",10000,
            "liftoff_distance_fraction",0.75,"waypoint_capture",300,
            "departure_min_clearance",15
        )
    )
)).
Poseidon_SSTO:add("TerminalRoute",lex(
    "final_distance",10000,
    "base_offset",300,
    "downwind_extension",8000,
    "hold_radius",2500,
    "target_speed",132,
    // Distance from the centre of mass to the RAPIERs (m) and the angle of attack at which the
    // elevons were at their stop, 105 to 230 m/s: rounded fit to 20 of the flights 770-811. With 6 t
    // and more the value of straight flight (780-782, 811-818), about 1.5 degrees less than in turns.
    "ElevonLimit",lex(
        "refresh_seconds",5,"arms",list(5.9,6.25,6.6,7.1,7.45),"aoas",list(14.5,12.5,10,8.4,7.7),
        "reference_aoa",12.5,"minimum_arm",4,"maximum_arm",10
    ),
    "ApproachSpeed",lex(
        "activation_distance",10000,"target_speed",125,
        "brake_on_speed",130,"brake_off_speed",125,"extra_speed",0,
        // Short of energy on final, the engines hold the target speed less this.
        "thrust_margin",3
    ),
    "BrakeTiming",lex("engage_confirm",0.75,"release_dwell",6,"overspeed_margin",10),
    // Clean loss is energy-height metres lost per horizontal metre flown.
    // Flights 252-254 clean straight segments span roughly 0.20-0.27;
    // bounded online learning adapts this fallback, never from brake drag.
    "EnergyPlan",lex(
        "initial_clean_loss",0.22,"minimum_loss",0.08,"maximum_loss",0.45,
        "loss_uncertainty",0.03,"learning_time",30,"sample_interval",1,
        "clean_settle_time",3,"learning_max_speed",350,
        "planning_bank",35,"circuit_turn_speed",180,"induced_drag_fraction",0.5,
        "turn_reserve_deadband",12,"turn_reserve_max_distance",20000,
        "turn_model_min_bank",30,"turn_radius_safety_fraction",0.6,
        "turn_model_max_arc_distance",100000,"turn_model_max_work",4000,
        "turn_model_refresh_time",2,"turn_model_refresh_altitude",500,
        "turn_model_refresh_speed",50,"turn_model_far_calls_per_update",3,
        "turn_model_config_settle_time",2,
        "brake_lookahead",6,"brake_release_margin",50
    ),
    "minimum_speed",112,
    "low_energy_margin",220,
    "brake_energy",150,
    "hold_exit_energy",250,
    // Once subsonic terminal turns are practical, shed excess energy in the
    // existing hold instead of flying an unreachable final to the threshold.
    "FinalEnergyGate",lex("maximum_turn_speed",350,"minimum_clearance",1500,
        "entry_margin",1000,"exit_margin",250,"maximum_profile_excess",500,
        "capture_time_reserve",5),
    "rehold_energy",99999,
    "phase_change_delay",12,
    "hold_descent_rate",24,
    "downwind_descent_rate",20,
    "final_descent_rate",28,
    "final_profile_correction_time",3,
    "final_profile_min_vertical_speed",-45,
    "final_profile_max_vertical_speed",-4,
    "FinalClimb",lex("start_error",200,"full_error",400,"speed_margin",1.08,"gain",0.4,"maximum_climb",12),
    "early_descent_margin",250,
    "hold_aoa_max",22,
    "bank_deadband",1,
    "bank_full_error",30,
    "bank_max",50,
    "intercept_hold_distance",1500,
    "downwind_to_base_distance",6000,
    "base_to_final_distance",6000,
    "final_lead_fraction",0.5,
    "final_lead_min",1500,
    "final_lead_max",8000,
    "pitch_bias_min",-20,
    "pitch_bias_max",20,
    "turn_pitch_bias_limit",5,
    "turn_pitch_bank_threshold",15,
    "fast_turn_min_speed",300,
    "fast_turn_min_bank",40,
    "fast_turn_bank_max",60,
    "fast_turn_target_aoa",20,
    "base_aoa_min",20,
    "base_aoa_max",25,
    "descent_min_aoa",12,
    "descent_aoa_max",17,
    "descent_aoa_gain",0.4,
    "time_to_go_min_speed",80,
    "time_to_go_min",5,
    "final_time_to_go_min",3,
    "hold_descent_time_limit",20,
    "downwind_descent_time_limit",20,
    "final_descent_time_limit",15,
    "final_pitch_trim_aoa",7,
    "final_pitch_vertical_speed_gain",0.8,
    "final_pitch_command_max",25,
    "final_pitch_command_min",-20,
    // Before GPWS becomes necessary, reproduce its 20-degree pull-up pitch.
    // Preview the upcoming profile over the bounded aircraft response delay.
    // Sink-arrest distance is an escape diagnostic, not a flare schedule.
    "final_preflare_pullup_start_error",5,
    "final_preflare_pullup_full_error",15,
    "final_preflare_pullup_pitch",20,
    "PreflarePrediction",lex(
        "response_delay_seconds",2.0,"heavy_mass_delay_seconds",1.0,
        "reference_vertical_deceleration",1.5,
        "minimum_capability_scale",0.60,"maximum_capability_scale",1.20,
        "maximum_preview_seconds",3.0,"above_profile_preview_fade",30,
        "far_sample_aoa",16,"far_refresh_seconds",1,"far_altitude_drift",100,
        "far_speed_drift",5,"far_configuration_settle",2,
        "far_acceleration_safety",0.65,"far_maximum_acceleration",8,
        "minimum_clearance",75
    ),
    "pitch_bias_gain",0.35,
    "nominal_target_aoa",16,
    "max_energy_aoa",20,
    "high_energy_threshold",300,
    "energy_aoa_gain_denominator",120,
    "final_alignment_heading_tolerance",1.5,
    "final_heading_correction",2,
    // After an overshot turn, intercept the centreline this far ahead rather
    // than fly a slanted line to the threshold (flight 424). The distance is the
    // one that rolls out with final_intercept_bank, planned at least at
    // final_intercept_min_speed and never longer than final_intercept_lookahead.
    // A fixed 3,000 m used only 10 degrees and was still 175-445 m off at 4 km
    // (first finals of flights 607-611, 613, 614).
    "final_intercept_lookahead",3000,"final_intercept_angle",35,"final_intercept_max_track_error",45,"polar_course_latitude",60,
    "final_intercept_bank",25,"final_intercept_min_speed",125,
    "final_aoa_offset",6,
    "HighEnergyFinal",lex(
        // Direct finals from the entry interface need a flight-path command,
        // not the low-speed final controller's fixed -45 m/s sink limit.
        "activation_speed",400,
        "activation_energy_margin",1000,
        "aim_distance",1500,
        "minimum_time_to_aim",1,
        "pitch_kp",0.08,
        "pitch_ki",0.002,
        "pitch_kd",0.02,
        "minimum_pitch",-30,
        "maximum_pitch",25,
        "exit_speed",250,
        "exit_desired_vertical_speed",-55,
        "profile_capture_tolerance",500
    ),
    "debug_log_interval",0.5,
    "max_landing_mass", 36,
    // Retain 300 LF for an airbreathing recovery if OX or CC engines are
    // unavailable. The managed abort's computed lf_reserve remains a higher
    // floor whenever needed. Above that, preserve LF for a bounded 300-unit
    // partial CC burn while excess LF drains; the 1.25 pairing plus margin
    // keeps this optional budget separate from the true recovery reserve.
    "RecoveryFuelDump",lex("minimum_lf",300,"minimum_ox",300,
        "stop_margin",25,"minimum_dump_clearance",500,
        "cc_lf_per_ox",1.25,"cc_lf_margin",100,
        "cc_partial_ox_budget",300,"cc_min_lf_burn",250,"cc_min_ox_burn",100,
        "cc_assist_throttle_limit",0.35,"closed_reentry_hold_s",60),
    "Geometry",lex(
        "direct_final_cross_track",3000,"direct_final_heading_error",35,"direct_final_min_along_track",2500,
        "wide_final_distance",14000,"wide_base_offset",350,"wide_downwind_extension",14000,
        "waypoint_capture_distance",2600,"waypoint_overshoot_distance",1200,"overshoot_eligible_distance",6000,
        "final_target_lookahead",500
    ),
    // Turn onto final of a heavy craft (terminal_base_lead_update). It turned at 1.25 times its approach speed
    // and 50 degrees of bank on average in flights 909-913. speed_scale: 45 t with 10 t of cargo is 1.21.
    "BaseLead",lex("speed_scale",1.15,"minimum_turn",100,"maximum_track_error",45,"minimum_distance",9000,
        "turn_speed_ratio",1.25,"turn_bank",50,"rollout_distance",12000),
    "Propulsion",lex(
        "full_assist_energy_deficit",600,"maximum_throttle",0.70,
        "throttle_speed",120,"speed_assist_gain",0.04
    ),
    // Glide energy management from the TEAM interface to the landing gate
    // (terminal_energy.ks). Kerbin only; other bodies keep the earlier logic.
    // Energy heights are above the runway. Tables are medians of Kerbin TEAM
    // samples in flights 417-543 (schema 36-40): the altitude, dynamic
    // pressure (kPa) and Mach number Poseidon flies at each energy, and the
    // clean loss per ground metre. The 4,400 m point is the final fix: 3,260 m
    // on the steep glideslope at 150 m/s.
    "GlideEnergy",lex(
        "enabled",true,
        "energy_grid",list(0,2000,4400,7000,12000,16700,22300,27700,32300,38400,42300,47900,53200,
            58000,62600,67900,72600,77300,82300,87200,92000,97000,102300,107100,120000,140000),
        "natural_altitude",list(0,1070,3260,5650,9140,11530,13410,15940,17830,20130,20580,22300,22860,
            22890,23030,23210,23240,23280,23330,23400,23730,24190,24580,24620,24800,25000),
        "natural_q",list(8.4,8.4,8.0,7.2,8.1,12.0,11.6,9.4,7.9,6.5,7.4,6.2,6.6,
            7.7,8.5,9.3,10.4,10.9,11.9,12.8,13.3,12.5,12.8,13.2,13.5,13.5),
        "natural_mach",list(0.35,0.38,0.45,0.52,0.78,1.08,1.41,1.62,1.79,2.01,2.18,2.36,2.56,
            2.76,2.93,3.11,3.27,3.42,3.57,3.72,3.84,3.98,4.09,4.21,4.6,5.0),
        // Clean loss is drag over weight at the lift this energy's natural
        // speed needs, 35.4 t, from a drag polar fitted to 89 flights with
        // normal lift (stock_ and lean) and checked on 44 others. The 0.05-0.07
        // used before came from lean flight 339, whose lift was doubled and
        // drag too low (docs/validation/doubled-lift-audit.md).
        "clean_loss",list(0.205,0.205,0.197,0.195,0.176,0.229,0.262,0.259,0.261,0.275,0.245,0.304,0.305,
            0.285,0.280,0.279,0.280,0.286,0.293,0.303,0.313,0.314,0.311,0.308,0.295,0.277),
        // Lift and drag areas in m^2 (force in kN per kPa) against Mach, from the
        // same flights: lift = base+slope*AoA, drag = base+aoa*AoA^2, plus
        // brake_drag_area with the airbrakes fully open. On the 44 flights
        // held back the loss is right to 0-5 % (median flight per Mach band).
        "polar_mach",list(0.40,0.56,0.85,0.95,1.08,1.46,1.79,2.59,4.86),
        "polar_drag_base",list(3.03,2.29,2.61,2.85,3.09,3.60,3.46,2.60,2.50),
        "polar_drag_aoa",list(0.0591,0.0621,0.0710,0.0852,0.0803,0.0655,0.0511,0.0489,0.0444),
        "polar_lift_base",list(2.6,1.4,0.5,0.6,4.1,2.2,-1.8,-6.9,-2.5),
        "polar_lift_slope",list(4.22,4.45,5.28,5.40,3.28,3.40,3.63,3.14,1.75),
        "brake_drag_area",list(6.5,7.3,11.1,17.8,38.4,18.2,16.6,12.5,10.7),
        "drag_exponent",2.8,
        // Airbrake fraction is of full-deploy drag. The route is sized so the
        // nominal glide needs half of it, leaving authority both ways.
        "nominal_fraction",0.5,"high_fraction",0.85,
        "glide_reserve_fraction",0.08,"glide_reserve_min",1500,
        "fraction_slew",0.25,"deploy_on_fraction",0.08,"deploy_off_fraction",0.03,
        // Binary fallback when the deploy angle cannot be set in flight.
        "fallback_on_fraction",0.6,"fallback_off_fraction",0.3,
        "variable_deploy",true,"airbrake_part","airbrake1","deploy_angle_field","deploy angle",
        "maximum_deploy_angle",70,"angle_deadband",2,"angle_update_interval",0.5,
        // Natural-glide pitch channel (energy split, not total energy).
        "altitude_time_constant",15,
        "minimum_descent_limit",25,"maximum_descent_limit",160,"descent_path_limit",10,
        "subsonic_climb_limit",10,"supersonic_climb_limit",0,"supersonic_mach",1.2,
        // TEAM samples in flights 417-543 stay below about 14 kPa.
        "maximum_q",20,"q_limit_band",6,
        "final_fix_speed",150,
        // S-turn: heading offset while the airbrake alone cannot dissipate.
        "s_turn_entry_fraction",0.95,"s_turn_exit_fraction",0.6,"s_turn_minimum_time",25,
        "s_turn_minimum_route",15000,"s_turn_angle",60,"s_turn_base_excess",2000,
        // Route probe: downwind extension or straight-in sized to the
        // nominal glide range, re-planned until the downwind fix is near.
        "extension_options",list(6000,10000,14000,20000,28000,38000,50000,60000),
        "replan_minimum_gain",2000,"replan_persistence",3,"probe_interval",2,
        "commit_distance",12000,"supersonic_turn_speed",450,"supersonic_maximum_turn",100,
        // Arrivals farther out than this along the centreline fly a
        // straight-in route to the final fix instead of a long final.
        "direct_final_max_along_track",20000,
        // Learned multiplier on the modelled loss at the AoA really flown.
        "scale_initial",1,"scale_minimum",0.4,"scale_maximum",2.2,"scale_learning_time",20,
        "legacy_clean_loss",0.20,
        // Deficit left to the glide before thrust: 2 % of the distance to go is
        // a tenth of the clean loss, the error of the worst tenth of the
        // held-back glides. The former 500 m credit and 0.75 loss factor left
        // flight 601 800 m short on final.
        "assist_deadband_fraction",0.02,"assist_deadband_min",200,
        // Below this speed the brakes close outside the final speed band, so
        // an over-energy route cannot bleed the speed down to the thrust floor.
        "brake_minimum_speed",140,
        // Vertical-channel speed guard: below this airspeed, glide at the sink
        // that keeps the speed, plus 1.2 m/s per m/s of deficit. The speeds are
        // minima; higher up they follow the speed where 8 degrees (loss within
        // 5 % of the best glide) or 13.5 (end of the straight lift curve) carries
        // the weight.
        "guard_speed",150,"guard_gain",1.2,"guard_blend",10,"guard_mach",0.9,"guard_path_margin",1.15,"guard_path_extra",0.1,
        "guard_speed_aoa",8,"guard_speed_maximum",300,"thrust_floor_aoa",13.5,
        "final_guard_speed",138,"thrust_floor_speed",108,"hold_min_excess",2500,
        "final_guard_height",1200,"final_guard_fade",500,
        // Below the glideslope on final, glide straight to it this far before
        // the preflare (6.1 km out, 1,250 m up) instead of levelling off to
        // wait for it. Terrain protection takes over a glide that is still
        // below the glideslope much lower than that.
        "final_line_lead",2500,
        // Close to the path the ordinary correction holds it, inside the 25 m
        // that terrain protection allows; the line fades in below that.
        "final_line_error_start",50,"final_line_error_full",150,
        // Low energy cuts a committed circuit to base only once the shortest
        // route leaves about what half airbrake removes on it. Cut earlier, the
        // aircraft reached final kilometres too high.
        "shortcut_margin_fraction",0.08,
        // Excess on base or final: go back out on a route sized to the energy.
        // A hold is flown only when the glide also covers the way back.
        "excess_retry_interval",10,
        "final_catch_up_vs",-54,"final_catch_up_height",1500,
        "guard_min_aoa",5,"guard_aoa_gain",0.4,
        // Straight base: from this far below the glideslope upward, hold an
        // absolute pitch that really gives the commanded sink. The AoA law
        // settled at -8 m/s for a -25 command and joined final 500-820 m high
        // (flights 403, 407). The level AoA comes from the lift polar.
        "base_capture_margin",600,"base_capture_blend",300,"base_capture_offset",250,
        "base_capture_vs",-35,"level_aoa_min",3,"level_aoa_max",13,"base_pitch_gain",0.15,
        "scale_sample_interval",2,"scale_max_bank",45,"scale_max_aoa",20,"scale_min_distance",200,
        "table_mass_change",1.5,
        "speed_of_sound_fallback",310
    ),
    // Master switch for all automatic go-arounds, including landing commit
    // rejection and committed preflare/flare escape. False continues landing;
    // independent envelope/terrain protection remains active.
    "GoAround",lex(
        "enabled",true,"decision_distance",3500,"minimum_altitude",15,
        // A low final with unarrested sink needs power before the landing gate.
        "vertical_decision_distance",10000,"vertical_profile_error",75,
        "vertical_sink_limit",-10,"vertical_tracking_error",8,
        "vertical_recovery_clearance",1200,"vertical_recovery_reserve_seconds",10,"vertical_recovery_arrest_margin",160,"vertical_critical_arrest_margin",70,
        "vertical_persistence",3,"vertical_critical_persistence",0.6,"recovery_throttle",0.70,
        "climbout_throttle",1,"established_climb_rate",5,"established_climb_time",2,
        "glide_excess_height",3000,"glide_minimum_clearance",3000,
        "maximum_heading_error",22,"maximum_cross_track",900,
        "minimum_reposition_energy",-500,"target_altitude",800,"target_climb_rate",8,"climb_aoa",20,
        "passed_threshold",0,
        // The circuit after a go-around: build it from the way to the final
        // fix, and fly it under power at circuit speed, 25 m/s above the
        // approach reference. Excess speed climbs, no higher than a path the
        // aircraft can descend to the final fix at the downwind descent rate,
        // less the height base will add shedding speed; the energy assist
        // fades out above circuit speed. Simulator only, not flown.
        "rejoin_full_circuit",true,"powered_rejoin",true,"circuit_speed",150,"circuit_speed_taper",25,
        "circuit_climb_gain",1,"circuit_climb_rate",30,"circuit_ceiling_time",10,
        // Bank grows with height: 20 degrees up to 300 m, all of it from 900 m.
        "circuit_low_height",300,"circuit_turn_height",900,"circuit_low_bank",20,
        // Below this no go-around: a circuit burned 4.9-6.1 LF per tonne in flights 781-809 and 5.0-6.0 simulated.
        "lost_final_slope",0.4,"lost_final_fuel_fraction",0.7,"side_turn_margin",30,
        "circuit_lf_per_tonne",4.5
    ),
    // Commit on the established curved preflare, while there is still height
    // to arrest sink. Waiting for shallow-glide sink before giving the landing
    // controller ownership prevented the actual pull-up in flights 385/409.
    "PreflareCommit",lex(
        "distance",3600,"minimum_height",75,"maximum_height",650,
        "gear_distance",4200,"gear_height",850,
        "maximum_glideslope_error",20,"maximum_cross_track",150,
        "maximum_heading_error",5,"maximum_bank",10,
        "minimum_vertical_speed",-45,"maximum_vertical_speed",-3,
        "stable_time",0.2,"minimum_exit_margin",15,"maximum_far_age",1.5,
        "brake_release_speed_margin",10,
        "escape_profile_error",60,"escape_profile_error_high",150,"escape_bank",30,"escape_persistence",1.5
    ),
    // A final still converging on the centreline may fly its preflare without
    // tripping the sink-arrest or short-range terrain protection, down to the
    // height of the landing gate. The exit margin holds 50 m more than the commit,
    // because terrain ahead may stand 50 m above the runway. Flights 607, 608.
    "PreflareSound",lex(
        "distance",4200,"minimum_height",120,"minimum_exit_margin",65,
        "maximum_cross_track",300,"maximum_heading_error",15,"maximum_bank",15,"maximum_age",0.5
    ),
    "LandingGate",lex(
        "distance",1500,"altitude",120,"heading_error",8,"cross_track",300,
        // The shallow segment is only about 2.8 seconds long at approach
        // speed.  Handoff while the sink rate is still inside LandingCommit,
        // then let the height-based flare finish the pull-up.
        "minimum_speed",105,"maximum_speed",175,"minimum_along_track",-250,"stable_time",0.75,
        "gear_distance",2200,"gear_altitude",180,"airbrake_minimum_altitude",100
    ),
    "LandingCommit",lex(
        "maximum_cross_track",150,"maximum_heading_error",5,"maximum_glideslope_error",60,
        "minimum_vertical_speed",-12,"maximum_vertical_speed",-3,
        "minimum_speed",120,"maximum_speed",165,"maximum_bank",10,"minimum_along_track",0
    ),
    // A runway may be changed only while there is enough room to rebuild the
    // terminal pattern.  The phase lock prevents a reversal after final has
    // begun; the distance and altitude limits also cover unusual routes that
    // have not yet transitioned to final.
    "RunwayChange",lex(
        "lock_distance",6000,
        "lock_altitude",1500
    )
)).
Poseidon_SSTO:add("EG_reversal_degrees",5).
// Bank either side of the plan. With 10 the usual eastbound entry sat at the limit for 200 s and came 13 km short.
Poseidon_SSTO:add("EG_am_range",20).
Poseidon_SSTO:add("EntryHandoff",lex(
    "distance_tolerance",5000,
    "minimum_altitude_offset",-1000,
    "maximum_altitude_offset",1500,
    "maximum_airspeed",1500,
    "arrival_airspeed",1480,
    "maximum_climb_rate",10,
    "stable_time",0.25,
    "passed_distance_growth",1000,
    "passed_maximum_altitude_offset",2500,
    "predictive_minimum_sensitivity",100,
    "transition_aoa_rate",0.75,
    "transition_bank_rate",3,
    "transition_capture_tolerance",0.25
)).
Poseidon_SSTO:add("EGAOA",{
parameter alt_ is ship:altitude.
    // The polynomial is a Kerbin pressure schedule. Other bodies pass the
    // Kerbin altitude that has the same static pressure.
    if defined body_environment_loaded {
        set alt_ to body_kerbin_equivalent_altitude(alt_).
    }
    if alt_ <= 20000 {
        return 10.
    }

    if alt_ >= 60000 {
        return 20.
    }

    if alt_ < 35000 {
        local x is (alt_ - 30000) / 5000.
        // The quartic is a fit for the upper part of this band. Below about
        // 24 km it dips to -5 degrees at 21 km, so hold the 10 degree floor.
        return max(10,11.9111441 + 0.00010098967 * alt_
            + x * (6.63635039 + x * (-2.33703759 + x * (-6.10762857 + x * (1.61617832 + x * 2.77708547))))).
    }

    return 14.348383 + 0.00010098967 * alt_.
    }).
Poseidon_SSTO:add("simulation",lex("timestep",5,"entry_ref_alt",60000,"max_iterations",10,"dist_tolerance",5000,"best_effort_miss",40000)).
local abort_modes is lex().
//abort_modes:add().


Poseidon_SSTO:add("AbortModes", abort_modes).

global AVES is Poseidon_SSTO.

// Rebuilt once for each launch, before monitoring. Registry identity survives
// missing parts and separates health from intentional recovery isolation.
function recovery_register_engines {
    global recovery_engines is lex().
    global recovery_nominal_cutoff is false.
    global recovery_initial_lf is ship:liquidfuel.
    global recovery_initial_ox is ship:oxidizer.
    // Bookkeeping that abort_engine_snapshot compares against.
    global recovery_installed is lex("rapier",0,"nerv",0).
    global recovery_present_parts is 0.
    for kind in list("rapier","nerv") {
        local pattern is "R.A.P.I.E.R".
        if kind = "nerv" { set pattern to "LV-N". }
        local engine_parts is ship:partstitledpattern(pattern).
        set recovery_installed[kind] to engine_parts:length.
        set recovery_present_parts to recovery_present_parts+engine_parts:length.
        for engine_part in engine_parts {
            local side is 0.
            local lateral is vdot(engine_part:position-ship:position,ship:facing:starvector).
            if lateral < -0.1 { set side to -1. }
            if lateral > 0.1 { set side to 1. }
            recovery_engines:add("part_"+engine_part:uid,lex(
                "kind",kind,"part",engine_part,"failed",false,"isolated",false,
                "desired",engine_part:ignition,"original_limit",engine_part:thrustlimit,
                "side",side,"commanded_since",time:seconds,"fault_since",-1,"present",true,
                "failure_reason","","limit",engine_part:thrustlimit)).
        }
    }
}

// The ascent program has ended, so no recovery owns the engines any more. Every ascent ends in the
// managed circularisation, and its fuel reserve (10 %) outlived it: the return in the same session
// had its RAPIERs shut down at 500 LF and crashed without thrust (flights 623 and 807). What
// follows starts as after a reload; engines that failed do not ignite there either.
function recovery_release_finished {
    if not (defined abort_state) or abort_state["active"] { return false. }
    if abort_state:haskey("mode") {
        flight_log_event("recovery_state_released","mode="+abort_state["mode"]+"|lf_reserve="+abort_state["lf_reserve"]+
            "|ox_reserve="+abort_state["ox_reserve"]+"|lf="+ship:liquidfuel+"|ox="+ship:oxidizer).
    }
    set abort_state to lex("active",false).
    if defined recovery_engines { unset recovery_engines. }
    return true.
}

// Flight-test hook: switch engines off (or limit them) at a time after brake release.
// Inert unless 0:/POS_engine_faults.txt exists (Ships/Script in the game install). One fault per
// line, blank lines and lines starting with # are ignored:
//   <seconds after brake release> <engines, comma separated> [shutdown|limit] [limit percent]
//   120 R_LU,R_RL shutdown
//   200 N_L limit 20
// Labels: R_LU R_LL R_RU R_RL (RAPIER left/right, upper/lower seen from behind) and N_L N_R
// (NERV); R_ALL and N_ALL name a whole family. A shut-down engine is held off every tick, so a
// recovery step that re-lights engines cannot revive it. Delete the file to fly normally.
// The loop that runs these checks is the ascent loop; faults timed after the abort has handed
// over to the return or landing script are not applied. The Vacuum/Rocket Ascent program
// (Poseidon_SSTO_Vacuum_Ascent.ks) runs them too, timed from its RAPIER liftoff kick.
function engine_fault_test_label {
    parameter engine_part, kind, mean_y.
    local offset is engine_part:position-ship:position.
    local label is kind+"_".
    if vdot(offset,ship:facing:starvector) > 0 { set label to label+"R". } else { set label to label+"L". }
    if kind = "R" {
        if vdot(offset,ship:facing:topvector) > mean_y { set label to label+"U". } else { set label to label+"L". }
    }
    return label.
}

function engine_fault_test_load {
    global engine_fault_test is lex("armed",false,"faults",list()).
    local fault_path is "0:/POS_engine_faults.txt".
    if not exists(fault_path) { return. }
    local fault_lines is open(fault_path):readall:string:split(char(10)).
    local by_label is lex().
    local rapier_parts is ship:partstitledpattern("R.A.P.I.E.R").
    local mean_y is 0.
    for engine_part in rapier_parts { set mean_y to mean_y+vdot(engine_part:position-ship:position,ship:facing:topvector). }
    if rapier_parts:length > 0 { set mean_y to mean_y/rapier_parts:length. }
    for engine_part in rapier_parts {
        local label is engine_fault_test_label(engine_part,"R",mean_y).
        if not by_label:haskey(label) { by_label:add(label,list()). }
        by_label[label]:add(engine_part).
        if not by_label:haskey("R_ALL") { by_label:add("R_ALL",list()). }
        by_label["R_ALL"]:add(engine_part).
    }
    for engine_part in ship:partstitledpattern("LV-N") {
        local label is engine_fault_test_label(engine_part,"N",0).
        if not by_label:haskey(label) { by_label:add(label,list()). }
        by_label[label]:add(engine_part).
        if not by_label:haskey("N_ALL") { by_label:add("N_ALL",list()). }
        by_label["N_ALL"]:add(engine_part).
    }
    for fault_line in fault_lines {
        local tokens is list().
        for token in fault_line:trim:split(" ") { if token:trim:length > 0 { tokens:add(token:trim). } }
        if tokens:length >= 2 and not tokens[0]:startswith("#") and tokens[0]:tonumber(-1) >= 0 {
            local parts is list().
            local names is "".
            for label in tokens[1]:split(",") {
                if by_label:haskey(label) {
                    for engine_part in by_label[label] { parts:add(engine_part). }
                    set names to names+label+" ".
                } else {
                    flight_log_event("engine_fault_test_unknown_engine","label="+label).
                }
            }
            local action is "shutdown".
            if tokens:length >= 3 { set action to tokens[2]. }
            local limit_pct is 0.
            if tokens:length >= 4 { set limit_pct to tokens[3]:tonumber(0). }
            engine_fault_test["faults"]:add(lex("t",tokens[0]:tonumber(0),"parts",parts,"labels",names:trim,
                "action",action,"limit",limit_pct,"applied",false)).
        }
    }
    set engine_fault_test["armed"] to engine_fault_test["faults"]:length > 0.
    flight_log_event("engine_fault_test_armed","faults="+engine_fault_test["faults"]:length).
}

function engine_fault_test_tick {
    parameter origin_time.
    if not(defined engine_fault_test) { return. }
    if not engine_fault_test["armed"] or origin_time < 0 { return. }
    local elapsed is time:seconds-origin_time.
    for fault in engine_fault_test["faults"] {
        if elapsed >= fault["t"] {
            if not fault["applied"] {
                set fault["applied"] to true.
                flight_log_event("engine_fault_injected","labels="+fault["labels"]+"|action="+fault["action"]+
                    "|limit="+fault["limit"]+"|elapsed="+round(elapsed,1)+"|altitude="+round(ship:altitude,0)+
                    "|airspeed="+round(ship:airspeed,1)).
            }
            for engine_part in fault["parts"] {
                if fault["action"] = "limit" {
                    if engine_part:thrustlimit > fault["limit"] { set engine_part:thrustlimit to fault["limit"]. }
                } else if engine_part:ignition {
                    engine_part:shutdown.
                }
            }
        }
    }
}

// In a glide home nothing asks for thrust, so a dead engine looks healthy until a go-around needs it 57 m above
// the runway (flights 964 and 965). In the test the program is told, as a pilot who knows would do.
function engine_fault_test_mark {
    if not(defined engine_fault_test) { return. }
    for fault in engine_fault_test["faults"] {
        if fault["applied"] and fault["action"] = "shutdown" {
            for engine_part in fault["parts"] {
                if engine_part:thrustlimit > 0 { set engine_part:thrustlimit to 0. }
                if defined recovery_engines {
                    local identity is "part_"+engine_part:uid.
                    if recovery_engines:haskey(identity) { set recovery_engines[identity]["failed"] to true. }
                }
            }
        }
    }
}

function recovery_set_command {
    parameter engine_part, desired.
    if not(defined recovery_engines) { return. }
    local identity is "part_"+engine_part:uid.
    if not recovery_engines:haskey(identity) { return. }
    local entry is recovery_engines[identity].
    if desired and not entry["desired"] { set entry["commanded_since"] to time:seconds. }
    set entry["desired"] to desired.
    if not desired { set entry["fault_since"] to -1. }
}

function recovery_set_isolated {
    parameter kind, isolated.
    if not(defined recovery_engines){ return. }
    for identity in recovery_engines:keys {
        local entry is recovery_engines[identity].
        if entry["kind"] = kind and not entry["failed"] {
            if entry["isolated"] <> isolated {
                flight_log_event("recovery_engine_isolation","id="+identity+"|kind="+kind+"|isolated="+isolated).
            }
            set entry["isolated"] to isolated.
            if isolated {
                set entry["desired"] to false.
                set entry["fault_since"] to -1.
                if entry["present"] and entry["part"]:ignition { entry["part"]:shutdown. }
            }
        }
    }
}

function recovery_rapier_layout {
    local healthy is 0.
    local left_count is 0.
    local right_count is 0.
    local unknown is false.
    if defined recovery_engines {
        for identity in recovery_engines:keys {
            local entry is recovery_engines[identity].
            if entry["kind"] = "rapier" and not entry["failed"] and entry["present"] {
                set healthy to healthy+1.
                if entry["side"] < 0 { set left_count to left_count+1. }
                if entry["side"] > 0 { set right_count to right_count+1. }
                if entry["side"] = 0 { set unknown to true. }
            }
        }
    }
    return lex("healthy",healthy,"opposite_pair",left_count > 0 and right_count > 0,
        "unknown",unknown,"left",left_count,"right",right_count).
}

function recovery_apply_limits {
    local nerv_failures is 0.
    if defined recovery_engines {
        local nerv_entries is list().
        for entry in recovery_engines:values {
            if entry["kind"] = "nerv" {
                nerv_entries:add(entry).
                if entry["failed"] { set nerv_failures to nerv_failures+1. }
            }
        }
        if defined abort_state and abort_state:haskey("managed") and abort_state["managed"] {
            local fuel_stop is ship:liquidfuel <= abort_state["lf_reserve"].
            local oxidizer_stop is ship:oxidizer <= abort_state["ox_reserve"].
            if fuel_stop or oxidizer_stop {
                for entry in recovery_engines:values {
                    if entry["present"] {
                        local engine_part is entry["part"].
                        if fuel_stop or (entry["kind"] = "rapier" and engine_part:mode = "ClosedCycle") {
                            if entry["desired"] or engine_part:ignition {
                                flight_log_event("recovery_engine_reserve_stop","id=part_"+engine_part:uid+"|kind="+entry["kind"]+
                                    "|lf="+ship:liquidfuel+"|ox="+ship:oxidizer).
                            }
                            set entry["desired"] to false.
                            set entry["fault_since"] to -1.
                            if engine_part:ignition { engine_part:shutdown. }
                        }
                    }
                }
            }
        }
        for entry in nerv_entries {
            if entry["present"] {
                local engine_part is entry["part"].
                local live_limit is engine_part:thrustlimit.
                local limit_pct is min(entry["original_limit"],live_limit).
                if nerv_failures > 0 {
                    set limit_pct to min(limit_pct,20).
                    if nerv_failures >= 2 or entry["failed"] { set limit_pct to 0. }
                }
                if limit_pct <> entry["limit"] {
                    flight_log_event("recovery_engine_limit","id=part_"+engine_part:uid+"|kind=nerv|limit="+limit_pct+"|nervs_out="+nerv_failures).
                    set entry["limit"] to limit_pct.
                }
                if limit_pct <> live_limit { set engine_part:thrustlimit to limit_pct. }
                if limit_pct = 0 {
                    set entry["desired"] to false.
                    if engine_part:ignition { engine_part:shutdown. }
                }
            }
        }
    } else if defined abort_state and abort_state:haskey("scenario") {
        // Older recovery entry points still preserve the lone-NERV restriction.
        set nerv_failures to abort_state["scenario"]["nervs_out"].
        if nerv_failures > 0 {
            for engine_part in ship:partstitledpattern("LV-N") {
                set engine_part:thrustlimit to min(engine_part:thrustlimit,20).
                if nerv_failures >= 2 { engine_part:shutdown. }
            }
        }
    }
}

function recovery_power {
    parameter state, use_rapiers, use_nervs.
    recovery_apply_limits().
    local force_kn is 0.
    local vacuum_force is 0.
    local mass_rate is 0.
    local vacuum_rate is 0.
    local lf_rate is 0.
    local ox_rate is 0.
    local healthy_rapiers is 0.
    local healthy_nervs is 0.
    // NERV-only totals feed the burn that continues once RAPIER oxidizer is gone.
    local nerv_force is 0.
    local nerv_rate is 0.
    local nerv_vacuum_force is 0.
    local nerv_vacuum_rate is 0.
    local nerv_lf_rate is 0.
    local usable_lf is max(0,ship:liquidfuel-state["lf_reserve"]).
    local usable_ox is max(0,ship:oxidizer-state["ox_reserve"]).
    local lf_reserve is state["lf_reserve"].
    local ox_reserve is state["ox_reserve"].
    local g0 is constant:g0.
    for kind in list("rapier","nerv") {
        local is_nerv is kind = "nerv".
        local pattern is "R.A.P.I.E.R".
        if is_nerv { set pattern to "LV-N". }
        if (use_rapiers and not is_nerv) or (use_nervs and is_nerv) {
            for engine_part in ship:partstitledpattern(pattern) {
                if not engine_blocked_by_abort(kind,engine_part) and not engine_part:flameout {
                    // POSSIBLETHRUST includes the limiter and works before ignition.
                    local engine_force is engine_part:possiblethrust.
                    local engine_isp is engine_part:isp.
                    local running is engine_part:ignition.
                    local engine_rate is engine_force/(max(1,engine_isp)*g0).
                    local lf_ratio is 0.
                    local ox_ratio is 0.
                    local lf_density is 0.005.
                    local ox_density is 0.005.
                    local resources_used is engine_part:consumedresources.
                    for resource_name in resources_used:keys {
                        local consumed is resources_used[resource_name].
                        local consumed_name is consumed:name.
                        if consumed_name = "LiquidFuel" {
                            set lf_ratio to consumed:ratio.
                            set lf_density to consumed:density.
                            if running { set usable_lf to min(usable_lf,max(0,consumed:amount-lf_reserve)). }
                        } else if consumed_name = "Oxidizer" {
                            set ox_ratio to consumed:ratio.
                            set ox_density to consumed:density.
                            if running { set usable_ox to min(usable_ox,max(0,consumed:amount-ox_reserve)). }
                        }
                    }
                    local mixture_mass is lf_ratio*lf_density+ox_ratio*ox_density.
                    if mixture_mass > 0 and engine_force > 0 and engine_isp > 0 and usable_lf > 0 and
                       (ox_ratio = 0 or usable_ox > 0) {
                        local engine_vacuum_force is engine_part:possiblethrustat(0).
                        local engine_vacuum_rate is engine_vacuum_force/(max(1,engine_part:vacuumisp)*g0).
                        local engine_lf_rate is engine_rate*lf_ratio/mixture_mass.
                        set force_kn to force_kn+engine_force.
                        set mass_rate to mass_rate+engine_rate.
                        set vacuum_force to vacuum_force+engine_vacuum_force.
                        set vacuum_rate to vacuum_rate+engine_vacuum_rate.
                        set lf_rate to lf_rate+engine_lf_rate.
                        set ox_rate to ox_rate+engine_rate*ox_ratio/mixture_mass.
                        if is_nerv {
                            set healthy_nervs to healthy_nervs+1.
                            set nerv_force to nerv_force+engine_force.
                            set nerv_rate to nerv_rate+engine_rate.
                            set nerv_vacuum_force to nerv_vacuum_force+engine_vacuum_force.
                            set nerv_vacuum_rate to nerv_vacuum_rate+engine_vacuum_rate.
                            set nerv_lf_rate to nerv_lf_rate+engine_lf_rate.
                        } else { set healthy_rapiers to healthy_rapiers+1. }
                    }
                }
            }
        }
    }
    // One coupled burn duration spends the shared LF supply once, even when
    // RAPIERs and NERVs are simultaneously credited. Ox can be limiting first.
    local burn_time is 0.
    if lf_rate > 0 { set burn_time to usable_lf/lf_rate. }
    if ox_rate > 0 { set burn_time to min(burn_time,usable_ox/ox_rate). }
    local fuel_t is min(ship:mass*0.9,burn_time*mass_rate).
    local isp_s is 0.
    local vacuum_isp_s is 0.
    local dv is 0.
    local vacuum_dv is 0.
    if mass_rate > 0 {
        set isp_s to force_kn/(mass_rate*constant:g0).
        set dv to isp_s*constant:g0*ln(ship:mass/(ship:mass-fuel_t)).
    }
    if vacuum_rate > 0 {
        set vacuum_isp_s to vacuum_force/(vacuum_rate*constant:g0).
        set vacuum_dv to vacuum_isp_s*constant:g0*ln(ship:mass/(ship:mass-fuel_t)).
    }
    // The coupled burn ends when RAPIER oxidizer runs out, but LF-only NERVs keep
    // burning the rest of the LF (the nominal ascent does exactly this after the
    // RAPIER cutoff). Counting only the coupled burn made a 1RO/2RO orbit attempt
    // look impossible with 20+ tonnes of NERV propellant still aboard.
    local tail_seconds is 0.
    if ox_rate > 0 and nerv_lf_rate > 0 and nerv_rate > 0 and nerv_vacuum_rate > 0 {
        local lf_left is max(0,usable_lf-burn_time*lf_rate).
        local mass_after is ship:mass-fuel_t.
        set tail_seconds to lf_left/nerv_lf_rate.
        local tail_fuel_t is min(tail_seconds*nerv_rate,mass_after*0.5).
        if tail_fuel_t > 0 {
            set tail_seconds to tail_fuel_t/nerv_rate.
            set dv to dv+(nerv_force/(nerv_rate*constant:g0))*constant:g0*ln(mass_after/(mass_after-tail_fuel_t)).
            set vacuum_dv to vacuum_dv+(nerv_vacuum_force/(nerv_vacuum_rate*constant:g0))*constant:g0*
                ln(mass_after/(mass_after-tail_fuel_t)).
        } else { set tail_seconds to 0. }
    }
    return lex("thrust",force_kn,"tail_seconds",tail_seconds,"thrust_kn",force_kn,"acceleration",force_kn/max(0.001,ship:mass),
        "dv",dv,"vacuum_dv",vacuum_dv,"vacuum_thrust",vacuum_force,"isp",isp_s,"vacuum_isp",vacuum_isp_s,
        "mass_flow",mass_rate,"lf_flow",lf_rate,"ox_flow",ox_rate,"fuel_t",fuel_t,"burn_time",burn_time,
        "healthy_rapiers",healthy_rapiers,"healthy_nervs",healthy_nervs,"usable",force_kn > 0 and burn_time > 0).
}

function recovery_throttle {
    parameter requested, floor_ is 0.
    // Throttle is locked to this, so it runs on every physics tick.
    if defined abort_state and abort_state:haskey("managed") and abort_state["managed"] {
        if ship:liquidfuel <= abort_state["lf_reserve"] { return 0. }
        // Preserve deliberate coast/alignment burn timing, but give terminal
        // flight and an active terrain escape their protective throttle floor.
        if floor_ > requested and not (defined step and (step = "TEAM" or step = "landing")) and
           not (defined dap and dap:haskey("envelope") and
                dap["envelope"]:haskey("terrain_state") and dap["envelope"]["terrain_state"] = "pullup") {
            set floor_ to requested.
        }
    }
    return max(0,min(1,max(requested,floor_))).
}

// Where an entry without a runway in gliding reach goes. With enough RAPIERs and propellant the craft can still fly to
// one: flight 884 gave its fuel to the contingency glide and broke up on a hill with four healthy RAPIERs. Offered once.
function recovery_edr_fallback {
    parameter state, layout, liquid_fuel, oxidizer_units.
    if state:haskey("edr_powered_diversion") { return "contingency_abort". }
    if (layout["healthy"] < 3 and not layout["opposite_pair"]) or liquid_fuel < 1000 or oxidizer_units <= 0 {
        return "contingency_abort".
    }
    set state["edr_powered_diversion"] to true.
    return "aed".
}

function recovery_select_mode {
    parameter state, current_phase.
    // The diversion EDR handed over to keeps flying as long as it has a RAPIER.
    if state["mode"] = "aed" and state:haskey("edr_powered_diversion") and state["scenario"]["rapiers_out"] < 4 { return "aed". }
    if state["nominal_cutoff"] and state["scenario"]["nervs_out"] > 0 { return "edr". }
    // Return commitment is permanent: a changed failure count reconfigures
    // propulsion but cannot reopen the abandoned ascent/orbit attempt.
    if state["mode"] = "edr" { return "edr". }
    if state["mode"] = "aed" and state["scenario"]["rapiers_out"] >= 4 { return "edr". }
    local selected is ask_abort_modes(state["scenario"],current_phase).
    if selected = "ato" and (state["orbit_abandoned"] or
       (state:haskey("suppress_orbit") and state["suppress_orbit"])) {
        if state["mode"] = "aed" or state["mode"] = "contingency_abort" { return state["mode"]. }
        if state["scenario"]["rapiers_out"] < 4 { return "aed". }
        return "edr".
    }
    return selected.
}

// Shared ascent recovery lifecycle; guidance executes in Orbit Main steps.
function recovery_phase {
    parameter state, next_phase.
    if state["phase"] <> next_phase {
        flight_log_event("recovery_phase","mode="+state["mode"]+"|from="+state["phase"]+
            "|to="+next_phase+"|source="+state["source_step"]).
        set state["phase"] to next_phase.
        set state["phase_entered"] to time:seconds.
    }
}

function recovery_transition {
    parameter state, next_mode, reason.
    if state["mode"] = next_mode { return. }
    flight_log_event("recovery_mode","from="+state["mode"]+"|to="+next_mode+"|reason="+reason+
        "|source="+state["source_step"]+"|rapiers_out="+state["scenario"]["rapiers_out"]+
        "|nervs_out="+state["scenario"]["nervs_out"]).
    set state["display_from_mode"] to state["mode"].
    set state["display_mode_reason"] to reason.
    set state["mode"] to next_mode.
    set state["phase"] to "initialize".
    set state["phase_entered"] to time:seconds.
    set state["handoff_ready"] to false.
    set state["handoff"]["started"] to false.
    if next_mode <> "ato" {
        set state["orbit_abandoned"] to true.
        set state["suppress_orbit"] to true.
    }
    if next_mode = "contingency_abort" {
        recovery_set_isolated("nerv",false).
        // Allow the fallback to initialize its caches, but carry the original
        // reserves and the rejected-attempt history into that initialization.
        if state:haskey("orbit_eligible") { state:remove("orbit_eligible"). }
        set state["target"]["selected"] to false.
    }
    set step to next_mode.
}

function recovery_finish {
    parameter state, reason, success is false, pilot is true.
    abort_set_fuel_dump(false).
    set dapthrottle to 0.
    set dap["envelope"]["min_throttle"] to 0.
    set state["result"] to lex("success",success,"reason",reason,"pilot_control",pilot).
    set state["active"] to false.
    set state["controls_released"] to true.
    recovery_phase(state,"complete").
    flight_log_event("recovery_outcome","mode="+state["mode"]+"|reason="+reason+
        "|success="+success+"|pilot_control="+pilot+"|apoapsis="+ship:apoapsis+
        "|periapsis="+ship:periapsis+"|lf="+ship:liquidfuel+"|ox="+ship:oxidizer).
    recovery_apply_limits().
    set ship:control:pilotmainthrottle to 0.
    dap:set_off().
    unlock throttle.
    set ship:control:neutralize to true.
    if pilot { print "RECOVERY: PILOT CONTROL - "+reason. }
    set step to "end".
}
