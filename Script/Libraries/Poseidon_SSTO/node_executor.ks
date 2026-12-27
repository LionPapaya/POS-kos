// Shared maneuver-node coast, rails warp and finite burn.
//   pos_warp_new / pos_warp_update   one warp to a universal time, no blocking
//   pos_node_coast                   align, warp once, realign, wait for ignition
//   pos_node_burn                    burn the node down to its residual
// Callers keep their own guards: options["guard"] returns "" or a stop reason,
// options["tick"] does their per-loop work (DAP, displays, logging).
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/flight_log.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").

// Turning performance, measured on every large turn of this session. The
// starting values are slower than the flown craft, so a first estimate errs long.
if not (defined POS_NODE_SLEW) { global POS_NODE_SLEW is lex("rate",2,"settle",15,"samples",0). }
global POS_NODE_AIM is lex("vector",v(0,0,1)).
// A program that was stopped during a coast leaves its window behind.
if defined POS_NODE_UI { if POS_NODE_UI["open"] { POS_NODE_UI["panel"]:dispose(). } }
global POS_NODE_UI is lex("open",false,"abort",false,"hold",false,"resume",false,"now",false,"fast",false,"next_draw",0).
// Start burns with 4x physics warp already selected. The pilot's button does the
// same for one burn.
if not (defined POS_NODE_FAST_BURN) { global POS_NODE_FAST_BURN is false. }

function pos_node_option {
    parameter options, key, fallback.
    if options:haskey(key) { return options[key]. }
    return fallback.
}

// ---- Rails warp to a universal time --------------------------------------
// KSP blends from rate a to rate b in one real second whatever the size of the
// step, so a change covers (a+b)/2 game seconds. The profile therefore uses the
// fastest rate that still leaves room to come down, and comes down in steps of
// ten or more because one control step at the old rate is the landing error.
// What the kOS processor draws, in charge per second. Its own display is right
// at 1x only, and an idle moment there must not make it look cheap.
function pos_cpu_draw {
    local cpu_module is core:part:getmodule("kOSProcessor").
    local draw is 0.1.
    if cpu_module:hasfield("kos average power") {
        if kuniverse:timewarp:rate < 1.01 { set draw to max(draw,cpu_module:getfield("kos average power")). }
    }
    return draw.
}

// The processor is paid once per physics step, and at 1,000,000x a step is
// 20,000 s long: 2,000 of the 2,110 units on board. With less than half its share
// it shuts down and restarts, and this program is gone while the warp runs on
// (flight 697, on the way to Duna). Half of the charge on board is the limit.
function pos_warp_power_rate {
    parameter warp_state.
    return 0.5*ship:electriccharge/(0.02*warp_state["draw"]).
}

function pos_warp_new {
    parameter exit_ut.
    local rail_rates is list().
    // Rates come from KSP: warp mods change both their number and their size.
    for rail_rate in kuniverse:timewarp:railsratelist { rail_rates:add(rail_rate). }
    return lex("exit_ut",exit_ut,"rates",rail_rates,"set",0,"state","idle","segments",0,"loop_s",0.02,
        "last_ut",time:seconds,"start_ut",0,"start_real",0,"real_s",0,"max_rate",1,"drops",0,
        "cap",rail_rates:length-1,"cap_until",0,"cap_s",5,"fails",0,"failed_raise",0,"drop_real",-1000,"stops",0,
        "draw",pos_cpu_draw(),"retry_real",0,"held_until",0,"raise_real",-1000,"raise_index",0,"body",ship:body:name,"body_real",-1000).
}

// Next lower rate worth stopping at: a tenth or less, and not below 25x.
function pos_warp_step_down {
    parameter rail_rates, index.
    local lower is index-1.
    until lower <= 0 {
        if rail_rates[lower] < 25 { return 0. }
        if rail_rates[lower]*10 <= rail_rates[index] { return lower. }
        set lower to lower-1.
    }
    return 0.
}

// Game seconds needed to come down to 1x from a rate already reached.
function pos_warp_reserve {
    parameter rail_rates, index, loop_s.
    if index <= 0 { return 0. }
    return rail_rates[index]*(0.5+1.5*loop_s).
}

// Best index for the remaining game seconds, starting from the present one.
function pos_warp_choice {
    parameter rail_rates, current, remaining, loop_s, top_index is rail_rates:length-1.
    local current_rate is 1.
    if current > 0 { set current_rate to rail_rates[current]. }
    local index is top_index.
    until index <= current {
        // Blend up, then at once down again must fit.
        local next_index is pos_warp_step_down(rail_rates,index).
        local blend_up is (current_rate+rail_rates[index])/2.
        local after is rail_rates[index]*(0.5+3*loop_s).
        if next_index > 0 { set after to after+rail_rates[next_index]*(1+1.5*loop_s). }
        if remaining >= blend_up+after { return index. }
        set index to index-1.
    }
    if current <= 0 { return 0. }
    local below is pos_warp_step_down(rail_rates,current).
    local keep_above is pos_warp_reserve(rail_rates,current,loop_s).
    if below > 0 { set keep_above to keep_above+rail_rates[below]*(1+1.5*loop_s). }
    if remaining > keep_above { return current. }
    until below <= 0 {
        if remaining >= (current_rate+rail_rates[below])/2+pos_warp_reserve(rail_rates,below,loop_s) { return below. }
        set below to pos_warp_step_down(rail_rates,below).
    }
    return 0.
}

function pos_warp_set {
    parameter warp_state, index.
    local warp_control is kuniverse:timewarp.
    if index > 0 and warp_control:mode <> "RAILS" { set warp_control:mode to "RAILS". }
    set warp_control:warp to index.
    // KSP lowers the request itself near an SOI change or below its altitude limits.
    set warp_state["set"] to warp_control:warp.
}

// Something other than this profile lowered the warp: KSP near an SOI change, an
// altitude limit or a stock alarm, another mod, or the pilot. KSP's alarm clock
// steps the index down one by one, the last time about five seconds before the
// alarm. Asking for more at once only makes the rate flap, so wait two seconds
// (five at 1x), then raise again. A rate that failed three times is left alone
// for a while, longer each time; a full stop clears that, because what caused it
// is then over. Two sudden stops in a row, shortly after a raise to 1000x or
// less, look like the pilot's: pause ten seconds. It is only a guess, Kerbalism
// stops the warp on every supply warning (once a minute after five days on
// 2026-12-24), so the warp resumes by itself. The window's button holds it for good.
function pos_warp_dropped {
    parameter warp_state, actual, remaining.
    local now_real is kuniverse:realtime.
    local from_index is warp_state["set"].
    local since_raise is now_real-warp_state["raise_real"].
    local cause is "external".
    if now_real-warp_state["body_real"] < 5 { set cause to "soi_change". }
    else if ship:orbit:hasnextpatch {
        // KSP slows down so that the change is some real seconds away.
        if ship:orbit:nextpatcheta < max(3600,10*warp_state["rates"][from_index]) { set cause to "soi_change". }
    }
    set warp_state["drops"] to warp_state["drops"]+1.
    set warp_state["retry_real"] to now_real+0.5.
    if cause = "external" {
        if actual > 0 {
            // Several steps down after one raise are one failure of that rate.
            if since_raise < 8 and warp_state["failed_raise"] <> warp_state["raise_real"] {
                set warp_state["failed_raise"] to warp_state["raise_real"].
                set warp_state["fails"] to warp_state["fails"]+1.
                if warp_state["fails"] >= 3 {
                    set warp_state["fails"] to 0.
                    set warp_state["cap"] to max(1,warp_state["raise_index"]-1).
                    set warp_state["cap_s"] to min(3600,4*warp_state["cap_s"]).
                    set warp_state["cap_until"] to now_real+warp_state["cap_s"].
                }
            }
            set warp_state["retry_real"] to now_real+2.
        } else {
            set warp_state["fails"] to 0.
            set warp_state["cap"] to warp_state["rates"]:length-1.
            if from_index = 1 and now_real-warp_state["drop_real"] < 10 {
                set warp_state["stops"] to 0.
                set warp_state["retry_real"] to now_real+5.
            } else {
                if since_raise < 8 and warp_state["rates"][from_index] <= 1000 { set warp_state["stops"] to warp_state["stops"]+1. }
                else { set warp_state["stops"] to 0. }
                set warp_state["retry_real"] to now_real+1.
            }
            if warp_state["stops"] >= 2 {
                set cause to "pilot".
                set warp_state["state"] to "held".
                set warp_state["held_until"] to now_real+10.
            }
        }
    }
    set warp_state["drop_real"] to now_real.
    flight_log_event("node_warp_interrupted","cause="+cause+"|from_index="+from_index+"|to_index="+actual+
        "|cap="+warp_state["cap"]+"|after_raise_s="+round(since_raise,2)+"|remaining_s="+round(remaining,1)+
        "|body="+ship:body:name+"|altitude="+round(ship:altitude)).
}

// One control step. Returns "warping", "held" (the pilot stopped it), "blocked"
// (no warp possible here) or "done" (1x and off rails, or nothing left to warp).
function pos_warp_update {
    parameter warp_state, may_warp is true.
    local warp_control is kuniverse:timewarp.
    local now_ut is time:seconds.
    local now_real is kuniverse:realtime.
    local actual is warp_control:warp.
    local rate_now is max(1,warp_control:rate).
    // Control step in unscaled seconds: how late a rate change can come.
    local step_s is (now_ut-warp_state["last_ut"])/rate_now.
    set warp_state["last_ut"] to now_ut.
    set warp_state["loop_s"] to max(0.02,max(min(0.5,step_s),warp_state["loop_s"]*0.95)).
    set warp_state["max_rate"] to max(warp_state["max_rate"],rate_now).
    local remaining is warp_state["exit_ut"]-now_ut.
    if ship:body:name <> warp_state["body"] {
        set warp_state["body"] to ship:body:name.
        set warp_state["body_real"] to now_real.
        set warp_state["cap"] to warp_state["rates"]:length-1.
        set warp_state["fails"] to 0.
    }

    if actual < warp_state["set"] { pos_warp_dropped(warp_state,actual,remaining). }
    if warp_state["state"] = "held" { set actual to warp_control:warp. }
    if warp_state["cap_until"] > 0 and now_real > warp_state["cap_until"] {
        set warp_state["cap"] to warp_state["rates"]:length-1.
        set warp_state["cap_until"] to 0.
    }
    set warp_state["set"] to actual.

    if remaining <= 0 {
        if actual > 0 {
            flight_log_event("node_warp_overshoot","late_s="+round(-remaining,2)+"|rate="+round(rate_now,1)).
            pos_warp_set(warp_state,0).
            return "warping".
        }
        if warp_control:rate <= 1.001 and ship:unpacked { return "done". }
        return "warping".
    }
    if warp_state["state"] = "held" {
        if warp_state["held_until"] = 0 or now_real < warp_state["held_until"] {
            if actual > 0 { pos_warp_set(warp_state,0). }
            return "held".
        }
        pos_warp_resume(warp_state).
        flight_log_event("node_warp_resumed","by=timer|remaining_s="+round(remaining,1)).
    }
    if not may_warp {
        if actual > 0 { pos_warp_set(warp_state,0). }
        return "blocked".
    }
    // On the way down to 1x the rest of the time looks long enough for another
    // short warp. It is not: the blend itself uses it up.
    if warp_state["state"] = "leaving" and actual = 0 {
        if warp_control:rate <= 1.001 and ship:unpacked { return "done". }
        return "warping".
    }
    local top_index is max(actual,warp_state["cap"]).
    local power_rate is pos_warp_power_rate(warp_state).
    until top_index <= 1 or warp_state["rates"][top_index] <= power_rate { set top_index to top_index-1. }
    if top_index < actual {
        // The charge is running out at this rate: slow down before the processor stops.
        flight_log_event("node_warp_power","index="+actual+"|highest="+top_index+"|charge="+round(ship:electriccharge,1)+
            "|draw="+round(warp_state["draw"],3)).
        set warp_state["cap"] to top_index.
        set warp_state["cap_until"] to now_real+60.
        pos_warp_set(warp_state,top_index).
        return "warping".
    }
    local choice is pos_warp_choice(warp_state["rates"],actual,remaining,warp_state["loop_s"],top_index).
    if choice < actual or (choice > actual and now_real >= warp_state["retry_real"]) {
        if choice > actual { set warp_state["raise_real"] to now_real. set warp_state["raise_index"] to choice. }
        set warp_state["state"] to "warping".
        if choice = 0 { set warp_state["state"] to "leaving". }
        pos_warp_set(warp_state,choice).
        if actual = 0 and warp_state["set"] > 0 {
            set warp_state["segments"] to warp_state["segments"]+1.
            if warp_state["start_real"] = 0 {
                set warp_state["start_real"] to now_real.
                set warp_state["start_ut"] to now_ut.
            }
        }
        // KSP refused part of the request: ask again, but not every step.
        if warp_state["set"] < choice { set warp_state["retry_real"] to now_real+1. }
        flight_log_event("node_warp_rate","index="+warp_state["set"]+"|requested="+choice+"|from="+actual+
            "|remaining_s="+round(remaining,1)+"|loop_s="+round(warp_state["loop_s"],3)).
        return "warping".
    }
    if actual > 0 or warp_control:rate > 1.001 or not ship:unpacked { return "warping". }
    if choice > 0 { return "warping". }
    return "done".
}

function pos_warp_resume {
    parameter warp_state.
    set warp_state["state"] to "idle".
    set warp_state["held_until"] to 0.
    set warp_state["stops"] to 0.
}

function pos_warp_release {
    parameter warp_state.
    if kuniverse:timewarp:warp > 0 { set kuniverse:timewarp:warp to 0. }
    if warp_state["start_real"] > 0 { set warp_state["real_s"] to kuniverse:realtime-warp_state["start_real"]. }
    set warp_state["set"] to 0.
}

// ---- Node and craft data --------------------------------------------------
// Lit engines in vacuum: thrust with limiters applied (kN) and mass flow (t/s).
function pos_node_engines {
    local thrust_total is 0.
    local flow_total is 0.
    local only_nerv is true.
    local engine_list is list().
    list engines in engine_list.
    for engine_part in engine_list {
        if engine_part:ignition and not engine_part:flameout {
            local thrust_now is engine_part:availablethrustat(0).
            local vacuum_isp is engine_part:ispat(0).
            if thrust_now > 0 and vacuum_isp > 0 {
                set thrust_total to thrust_total+thrust_now.
                set flow_total to flow_total+thrust_now/(vacuum_isp*constant:g0).
                if not engine_part:title:contains("LV-N") { set only_nerv to false. }
            }
        }
    }
    return lex("thrust",thrust_total,"flow",flow_total,"only_nerv",only_nerv).
}

// Burn of delta_v from craft_mass: full thrust, then a throttle taper with time
// constant taper_s below thrust/mass*taper_s. Ignition lead = time to half of it.
function pos_node_burn_plan {
    parameter delta_v, craft_mass, engine_data, taper_s is 0.8.
    local result is lex("ok",false,"lead",0,"duration",0,"fuel_mass",0,"taper_s",taper_s).
    if engine_data["thrust"] <= 0 or engine_data["flow"] <= 0 or craft_mass <= 0 { return result. }
    local exhaust_speed is engine_data["thrust"]/engine_data["flow"].
    local taper_dv is min(delta_v,engine_data["thrust"]/craft_mass*taper_s).
    local full_dv is delta_v-taper_dv.
    local full_s is craft_mass*(1-constant:e^(-full_dv/exhaust_speed))/engine_data["flow"].
    if delta_v/2 <= full_dv {
        set result["lead"] to craft_mass*(1-constant:e^(-delta_v/2/exhaust_speed))/engine_data["flow"].
    } else {
        set result["lead"] to full_s+taper_s*ln(taper_dv/(delta_v/2)).
    }
    set result["duration"] to full_s+taper_s*ln(max(1,taper_dv/0.02)).
    set result["fuel_mass"] to craft_mass*(1-constant:e^(-delta_v/exhaust_speed)).
    set result["ok"] to true.
    return result.
}

function pos_node_fingerprint {
    parameter maneuver.
    return list(maneuver:time,maneuver:radialout,maneuver:normal,maneuver:prograde).
}

// "" while the reviewed node is still the next one and unchanged.
function pos_node_changed {
    parameter maneuver, fingerprint.
    if not hasnode { return "node_lost". }
    if nextnode <> maneuver { return "node_lost". }
    if abs(maneuver:time-fingerprint[0]) > 0.01 or abs(maneuver:radialout-fingerprint[1]) > 0.01 or
        abs(maneuver:normal-fingerprint[2]) > 0.01 or abs(maneuver:prograde-fingerprint[3]) > 0.01 { return "node_edited". }
    return "".
}

// Height of the present path above sea level at a time.
function pos_node_path_height {
    parameter at_ut.
    return (positionat(ship,at_ut)-ship:body:position):mag-ship:body:radius.
}

// When the path passes a height, between a time above and a time below it.
function pos_node_path_crossing {
    parameter above_ut, below_ut, height_wanted.
    for halving in range(0,20) {
        local middle_ut is (above_ut+below_ut)/2.
        if pos_node_path_height(middle_ut) > height_wanted { set above_ut to middle_ut. } else { set below_ut to middle_ut. }
    }
    return below_ut.
}

// True when the present path meets the ground, or comes down into air too thick to
// pass, before a time. Nothing in KSP ends a rails warp for a hill ahead.
function pos_node_path_hits {
    parameter until_ut.
    local has_air is ship:body:atm:exists.
    // Above this nothing can be hit. The highest stock mountain without air stands on Bop.
    local top_risk is 22000.
    if has_air { set top_risk to 0.5*ship:body:atm:height. }
    if ship:periapsis > top_risk { return false. }
    local now_ut is time:seconds.
    local stop_ut is until_ut.
    if ship:orbit:hasnextpatch { set stop_ut to min(stop_ut,now_ut+ship:orbit:nextpatcheta). }
    // Between two apsides the path only climbs or only falls. One revolution shows all of it.
    local leg_ends is list().
    if ship:orbit:eccentricity < 1 {
        set stop_ut to min(stop_ut,now_ut+ship:orbit:period).
        local first_turn is now_ut+min(eta:periapsis,eta:apoapsis).
        local second_turn is now_ut+max(eta:periapsis,eta:apoapsis).
        if first_turn < stop_ut { leg_ends:add(first_turn). }
        if second_turn < stop_ut { leg_ends:add(second_turn). }
    } else if eta:periapsis > 0 and now_ut+eta:periapsis < stop_ut { leg_ends:add(now_ut+eta:periapsis). }
    if stop_ut <= now_ut { return false. }
    leg_ends:add(stop_ut).

    local hits is false.
    local least_margin is 1e9.
    local least_height is 0.
    local least_ut is now_ut.
    local from_ut is now_ut.
    local from_height is pos_node_path_height(from_ut).
    for to_ut in leg_ends {
        local to_height is pos_node_path_height(to_ut).
        local falling is to_height < from_height.
        if not hits and min(from_height,to_height) <= top_risk {
            if has_air {
                // A climb out of the air is no problem, the way down into it is.
                if falling { set hits to true. set least_margin to to_height-top_risk. set least_height to to_height. set least_ut to to_ut. }
            } else {
                local low_from is from_ut.
                local low_to is to_ut.
                if from_height > top_risk { set low_from to pos_node_path_crossing(from_ut,to_ut,top_risk). }
                if to_height > top_risk { set low_to to pos_node_path_crossing(to_ut,from_ut,top_risk). }
                // A craft that has just left the ground is close to it.
                local ground_reserve is choose 200 if falling else 0.
                for sample in range(0,17) {
                    local sample_ut is low_from+(low_to-low_from)*sample/16.
                    // The ground there turns on until the craft arrives.
                    local low_point is ship:body:geopositionof(positionat(ship,sample_ut)).
                    local sample_height is pos_node_path_height(sample_ut).
                    local margin is sample_height-ground_reserve-
                        latlng(low_point:lat,low_point:lng-360*(sample_ut-now_ut)/ship:body:rotationperiod):terrainheight.
                    if margin < least_margin { set least_margin to margin. set least_height to sample_height. set least_ut to sample_ut. }
                }
                set hits to least_margin < 0.
            }
        }
        set from_ut to to_ut.
        set from_height to to_height.
    }
    flight_log_event("node_path_check","hits="+hits+"|kind="+(choose "air" if has_air else "terrain")+"|body="+ship:body:name+
        "|margin="+round(least_margin)+"|height="+round(least_height)+"|in_s="+round(least_ut-now_ut,1)+
        "|until_s="+round(until_ut-now_ut,1)+"|periapsis="+round(ship:periapsis)+"|command="+(choose "refuse" if hits else "coast")).
    return hits.
}

// What the pilot reads when a node was not flown.
function pos_node_reason_text {
    parameter reason.
    local texts is lex(
        "pilot_abort","You stopped it",
        "node_lost","The node was removed or another one came first",
        "node_edited","The node was changed during the coast",
        "path_hits_surface","The path hits "+ship:body:name+" before the node",
        "alignment_timeout","The craft did not turn to the node",
        "not_aligned","The craft was not on the node at ignition",
        "alignment_lost","The nose left the node during the burn",
        "lost_thrust","The engines stopped",
        "no_progress","The burn made no progress",
        "burn_timeout","The burn took far too long",
        "no_active_engine_thrust","No engine is running",
        "insufficient_fuel","Not enough liquid fuel",
        "insufficient_lead_time","Too late to start this burn").
    if texts:haskey(reason) { return texts[reason]. }
    return reason.
}

// Game seconds to turn through an angle and come to rest.
function pos_node_turn_time {
    parameter angle_deg.
    return angle_deg/POS_NODE_SLEW["rate"]+POS_NODE_SLEW["settle"].
}

// A finished turn updates the measured performance. Small turns only show the
// settling time; the larger value wins so that one lucky turn does not shorten it.
function pos_node_learn_turn {
    parameter angle_deg, turn_s, settle_s.
    if turn_s <= 0 { return. }
    if angle_deg >= 20 {
        local measured_rate is max(0.2,angle_deg/max(1,turn_s-settle_s)).
        if POS_NODE_SLEW["samples"] = 0 { set POS_NODE_SLEW["rate"] to 0.8*measured_rate. }
        else { set POS_NODE_SLEW["rate"] to min(POS_NODE_SLEW["rate"]*1.2,0.8*measured_rate). }
        set POS_NODE_SLEW["settle"] to max(8,min(40,1.3*settle_s)).
        set POS_NODE_SLEW["samples"] to POS_NODE_SLEW["samples"]+1.
    }
}

// ---- Turning with the body on rails ---------------------------------------
// Below this altitude KSP turns the world with the body, and a craft on rails
// turns with it. Measured in KSP on 2026-12-24 at all 16 stock bodies: 100 km,
// Jool 219 km. A mod that changes it costs time, not the burn.
function pos_node_frame_top {
    if ship:body:name = "Jool" { return 219000. }
    return 100000.
}

// Axis for ANGLEAXIS so that a positive angle turns a direction the way the
// surface of the body moves.
function pos_node_spin_axis {
    local pole is v(0,1,0).
    if vdot(vcrs(pole,-ship:body:position),ship:velocity:orbit-ship:velocity:surface) < 0 { return -pole. }
    return pole.
}

// Degrees the craft will turn with the body until a time. 0 when the coast is
// not entirely inside the turning frame: the warp then simply ends earlier, by
// the error the craft really has.
function pos_node_drift_angle {
    parameter until_ut.
    local seconds_left is until_ut-time:seconds.
    if seconds_left <= 0 or ship:orbit:eccentricity >= 1 or ship:orbit:apoapsis >= 0.98*pos_node_frame_top() { return 0. }
    if ship:orbit:hasnextpatch { if ship:orbit:nextpatcheta < seconds_left { return 0. } }
    return mod(360*seconds_left/abs(ship:body:rotationperiod),360).
}

// ---- Status window --------------------------------------------------------
function pos_node_ui_open {
    parameter title_text is "Node execution".
    set POS_NODE_UI["abort"] to false.
    set POS_NODE_UI["hold"] to false.
    set POS_NODE_UI["resume"] to false.
    set POS_NODE_UI["now"] to false.
    set POS_NODE_UI["fast"] to POS_NODE_FAST_BURN.
    set POS_NODE_UI["next_draw"] to 0.
    if POS_NODE_UI["open"] { return. }
    local panel is pos_gui_new(360,120).
    set panel:x to 40.
    pos_gui_title(panel,title_text).
    for caption in list("Phase","Ignition in","Burn time","Delta-v left","Pointing error") {
        local data_row is pos_gui_row(panel,caption,130).
        local value_label is data_row["row"]:addlabel("--").
        pos_gui_label_style(value_label,13,"right").
        set value_label:style:wordwrap to false.
        set POS_NODE_UI[caption] to value_label.
    }
    local buttons is pos_gui_buttons(panel,"Hold warp","Abort").
    set buttons["primary"]:onclick to {
        // Before the warp this starts it at once, during it stops, after a stop it
        // resumes; during the burn it switches 4x physics warp on and off.
        if POS_NODE_UI["shown_phase"] = "align" { set POS_NODE_UI["now"] to true. }
        else if POS_NODE_UI["shown_phase"]:startswith("burn") { set POS_NODE_UI["fast"] to not POS_NODE_UI["fast"]. }
        else if POS_NODE_UI["shown_phase"] = "held" { set POS_NODE_UI["hold"] to false. set POS_NODE_UI["resume"] to true. }
        else { set POS_NODE_UI["hold"] to true. }
    }.
    set buttons["secondary"]:onclick to { set POS_NODE_UI["abort"] to true. }.
    set POS_NODE_UI["warp_button"] to buttons["primary"].
    set POS_NODE_UI["panel"] to panel.
    set POS_NODE_UI["shown_phase"] to "".
    set POS_NODE_UI["open"] to true.
    panel:show().
}

function pos_node_clock {
    parameter seconds_left.
    local sign_text is "".
    if seconds_left < 0 { set sign_text to "+". }
    local whole is floor(abs(seconds_left)).
    local day_seconds is kuniverse:hoursperday*3600.
    local days is floor(whole/day_seconds).
    local rest is whole-days*day_seconds.
    local hours is floor(rest/3600).
    local minutes is floor(mod(rest,3600)/60).
    local text is minutes:tostring:padleft(2):replace(" ","0")+":"+floor(mod(rest,60)):tostring:padleft(2):replace(" ","0").
    if hours > 0 or days > 0 { set text to hours+":"+text. }
    if days > 0 { set text to days+"d "+text. }
    return sign_text+text.
}

// At most four updates per real second, also under warp.
function pos_node_ui_draw {
    parameter phase, to_ignition, burn_s, dv_left, error_deg.
    if not POS_NODE_UI["open"] or kuniverse:realtime < POS_NODE_UI["next_draw"] { return. }
    set POS_NODE_UI["next_draw"] to kuniverse:realtime+0.25.
    set POS_NODE_UI["Ignition in"]:text to pos_node_clock(to_ignition).
    set POS_NODE_UI["Delta-v left"]:text to round(dv_left,2)+" m/s".
    set POS_NODE_UI["Pointing error"]:text to round(error_deg,2)+" deg".
    if phase = POS_NODE_UI["shown_phase"] { return. }
    set POS_NODE_UI["shown_phase"] to phase.
    set POS_NODE_UI["Burn time"]:text to round(burn_s,1)+" s".
    local phase_text is "Turning to the node".
    if phase = "wait" { set phase_text to "Waiting for ignition". }
    if phase = "warp" { set phase_text to "Warping". }
    local button_text is "Hold warp".
    if phase = "align" { set button_text to "Warp now". }
    if phase = "held" { set phase_text to choose "Warp held" if POS_NODE_UI["hold"] else "Warp paused for 10 s". set button_text to "Resume warp". }
    if phase = "burn" { set phase_text to "Burning". set button_text to "Burn at 4x". }
    if phase = "burn 4x" { set phase_text to "Burning at 4x". set button_text to "Burn at 1x". }
    set POS_NODE_UI["Phase"]:text to phase_text.
    set POS_NODE_UI["warp_button"]:text to button_text.
    set POS_NODE_UI["warp_button"]:enabled to phase = "align" or phase = "warp" or phase = "held" or phase:startswith("burn").
}

function pos_node_ui_close {
    if not POS_NODE_UI["open"] { return. }
    POS_NODE_UI["panel"]:dispose().
    set POS_NODE_UI["open"] to false.
}

// ---- Coast ----------------------------------------------------------------
// Points the craft at the node, warps once to shortly before the burn, points
// again and returns at the ignition time (node time minus ignition_lead). Where
// the craft turns with the body on rails it aims ahead, so that the turn during
// the warp brings the nose onto the node.
// options, all optional:
//   warp (true)            allow rails warp
//   steer (true)           own the steering; false when the caller's DAP steers
//   guard                  delegate, "" or a stop reason, every loop
//   tick                   delegate(phase, error), caller work, 4 Hz under warp
//   align_error (1)        degrees before the warp
//   ignition_error (2)     degrees allowed at ignition
//   align_timeout (300)    game seconds for the first turn
//   burn_s, title, keep_window
// Returns lex(ok, reason, segments, real_s, error, ignition_error_s).
function pos_node_coast {
    parameter maneuver, ignition_lead, options is lex().
    local may_warp is pos_node_option(options,"warp",true).
    local own_steering is pos_node_option(options,"steer",true).
    local align_error is pos_node_option(options,"align_error",1).
    local ignition_error is pos_node_option(options,"ignition_error",2).
    local align_timeout is pos_node_option(options,"align_timeout",300).
    local burn_s is pos_node_option(options,"burn_s",2*ignition_lead).
    local has_guard is options:haskey("guard").
    local has_tick is options:haskey("tick").

    local fingerprint is pos_node_fingerprint(maneuver).
    local ignition_ut is maneuver:time-ignition_lead.
    local late_limit is max(3,0.1*ignition_lead).
    local start_ut is time:seconds.
    local start_real is kuniverse:realtime.
    // Error at the end of the warp: a turn with the body keeps the angle between
    // the nose and an aim that is turned back by the same amount.
    local pointing_error is vang(ship:facing:vector,maneuver:deltav).
    local ahead_deg is 0.
    local phase is "align".
    local reason is "".
    local turn_from is -1.
    local turn_ut is start_ut.
    local close_ut is -1.
    local warp_state is pos_warp_new(ignition_ut-pos_node_turn_time(pointing_error)).
    local warp_from_error is 0.
    local next_tick_real is 0.
    local ready is false.
    local path_body is "".
    if own_steering { set warp_state["exit_ut"] to ignition_ut-pos_node_turn_time(5). }
    set POS_NODE_AIM["vector"] to maneuver:deltav.
    if own_steering {
        sas off.
        lock steering to POS_NODE_AIM["vector"].
    }
    if pos_node_option(options,"window",true) { pos_node_ui_open(pos_node_option(options,"title","Node execution")). }
    flight_log_event("node_coast_start","eta="+round(maneuver:eta,2)+"|dv="+round(maneuver:deltav:mag,3)+
        "|ignition_lead="+round(ignition_lead,2)+"|error_deg="+round(pointing_error,2)+"|warp="+may_warp+
        "|slew_rate="+round(POS_NODE_SLEW["rate"],2)+"|settle_s="+round(POS_NODE_SLEW["settle"],1)+
        "|slew_samples="+POS_NODE_SLEW["samples"]+"|body="+ship:body:name+"|altitude="+round(ship:altitude)+
        "|periapsis="+round(ship:periapsis)+"|ahead_deg="+round(choose pos_node_drift_angle(warp_state["exit_ut"]) if own_steering and may_warp else 0,2)+
        "|rates="+warp_state["rates"]:join("/")+"|charge="+round(ship:electriccharge)+"|cpu_draw="+round(warp_state["draw"],3)).

    until ready or reason <> "" {
        local now_ut is time:seconds.
        set reason to pos_node_changed(maneuver,fingerprint).
        if reason = "" and has_guard { set reason to options["guard"]:call(). }
        if reason = "" and POS_NODE_UI["abort"] { set reason to "pilot_abort". }
        // Once at every body: the path only changes there.
        if reason = "" and path_body <> ship:body:name {
            set path_body to ship:body:name.
            // Under warp the craft can move on between two readings of one sample.
            // A real obstacle is still there the second time.
            if pos_node_path_hits(ignition_ut) and pos_node_path_hits(ignition_ut) { set reason to "path_hits_surface". }
        }
        if reason = "" {
            local to_ignition is ignition_ut-now_ut.
            set ahead_deg to 0.
            if own_steering and may_warp and phase <> "realign" and to_ignition > 0 {
                set ahead_deg to pos_node_drift_angle(warp_state["exit_ut"]).
            }
            if ahead_deg > 0 { set POS_NODE_AIM["vector"] to angleaxis(-ahead_deg,pos_node_spin_axis())*maneuver:deltav. }
            else { set POS_NODE_AIM["vector"] to maneuver:deltav. }
            set pointing_error to vang(ship:facing:vector,POS_NODE_AIM["vector"]).
            // The turn really made, which is not the angle to the node when aiming ahead.
            if turn_from < 0 { set turn_from to pointing_error. }

            if phase = "align" or phase = "realign" {
                // At rest and on the vector, not just passing through it.
                local rate_deg is ship:angularvel:mag*constant:radtodeg.
                if pointing_error > 2*align_error { set close_ut to -1. }
                else if close_ut < 0 { set close_ut to now_ut. }
                local settled is pointing_error <= align_error and rate_deg <= 0.1.
                if close_ut >= 0 and now_ut-close_ut > 15 { set settled to true. }
                if POS_NODE_UI["now"] and phase = "align" { set settled to true. }
                if settled {
                    local settle_s is 0.
                    if close_ut >= 0 { set settle_s to now_ut-close_ut. }
                    if close_ut >= 0 { pos_node_learn_turn(turn_from,now_ut-turn_ut,settle_s). }
                    flight_log_event("node_"+phase,"turn_s="+round(now_ut-turn_ut,2)+"|settle_s="+round(settle_s,2)+
                        "|from_error="+round(turn_from,2)+"|error_deg="+round(pointing_error,3)+"|ahead_deg="+round(ahead_deg,2)+"|rate_deg_s="+round(rate_deg,4)+
                        "|to_ignition="+round(to_ignition,2)+"|slew_rate="+round(POS_NODE_SLEW["rate"],2)+
                        "|settle_estimate="+round(POS_NODE_SLEW["settle"],1)).
                    set phase to "wait".
                } else if phase = "align" and now_ut-turn_ut > align_timeout and pointing_error > ignition_error {
                    set reason to "alignment_timeout".
                }
            }
            // One warp per coast: after it the craft stays at 1x and on the node.
            if phase = "wait" and may_warp and reason = "" and warp_state["state"] <> "leaving" {
                // Worth it only with more than half a minute beyond the next turn.
                if to_ignition-pos_node_turn_time(pointing_error+5) > 30 {
                    set phase to "warp".
                    set warp_from_error to pointing_error.
                    set POS_NODE_UI["hold"] to false.
                    flight_log_event("node_warp_start","to_ignition="+round(to_ignition,1)+"|error_deg="+round(pointing_error,3)+"|ahead_deg="+round(ahead_deg,2)+
                        "|rate_deg_s="+round(ship:angularvel:mag*constant:radtodeg,4)+"|request_to_warp_s="+round(kuniverse:realtime-start_real,2)).
                }
            }
            if phase = "warp" or phase = "held" {
                // The craft cannot steer on rails. The exit follows the pointing
                // error it really has now: a craft that has drifted leaves the
                // warp earlier. The error itself never stops the warp.
                set warp_state["exit_ut"] to ignition_ut-pos_node_turn_time(pointing_error+5).
                if POS_NODE_UI["hold"] { set warp_state["state"] to "held". set warp_state["held_until"] to 0. }
                else if warp_state["state"] = "held" and (POS_NODE_UI["resume"] or warp_state["held_until"] = 0) { pos_warp_resume(warp_state). }
                set POS_NODE_UI["resume"] to false.
                local in_air is false.
                if ship:body:atm:exists { set in_air to ship:altitude < ship:body:atm:height. }
                local warp_result is pos_warp_update(warp_state,not in_air).
                if warp_result = "held" { set phase to "held". }
                else { set phase to "warp". }
                if warp_result = "done" {
                    pos_warp_release(warp_state).
                    flight_log_event("node_warp_end","reason=planned_exit|segments="+warp_state["segments"]+
                        "|real_s="+round(warp_state["real_s"],2)+"|game_s="+round(now_ut-warp_state["start_ut"],1)+
                        "|max_rate="+round(warp_state["max_rate"])+"|error_from="+round(warp_from_error,3)+
                        "|error_deg="+round(pointing_error,3)+"|to_ignition="+round(to_ignition,2)).
                    // Integrators wound up across the rails gap would kick the craft.
                    if own_steering { steeringmanager:resetpids(). }
                    set phase to "realign".
                    set turn_from to pointing_error.
                    set turn_ut to now_ut.
                    set close_ut to -1.
                }
            }
            if to_ignition <= 0 {
                if pointing_error <= ignition_error and ship:unpacked and warp = 0 { set ready to true. }
                else if to_ignition < -late_limit { set reason to "not_aligned". }
                else if warp > 0 { set warp to 0. }
            }
            if kuniverse:realtime >= next_tick_real {
                if warp > 0 { set next_tick_real to kuniverse:realtime+0.25. }
                pos_node_ui_draw(phase,to_ignition,burn_s,maneuver:deltav:mag,pointing_error).
                if has_tick { options["tick"]:call(phase,pointing_error). }
            }
        }
        if not ready and reason = "" { wait 0. }
    }
    local warp_before is warp.
    if warp_before > 0 or (warp_state["start_real"] > 0 and phase = "warp") {
        pos_warp_release(warp_state).
        flight_log_event("node_warp_end","reason="+reason+"|segments="+warp_state["segments"]+
            "|real_s="+round(warp_state["real_s"],2)+"|game_s="+round(time:seconds-warp_state["start_ut"],1)+
            "|max_rate="+round(warp_state["max_rate"])+"|error_deg="+round(pointing_error,3)).
    }
    local result is lex("ok",ready,"reason",reason,"segments",warp_state["segments"],"real_s",kuniverse:realtime-start_real,
        "warp_before",warp_before,"error",pointing_error,"ignition_error_s",time:seconds-ignition_ut).
    flight_log_event("node_coast_end","ok="+ready+"|reason="+reason+"|phase="+phase+"|segments="+warp_state["segments"]+
        "|real_s="+round(result["real_s"],2)+"|game_s="+round(time:seconds-start_ut,1)+"|error_deg="+round(pointing_error,3)+
        "|ignition_error_s="+round(result["ignition_error_s"],3)).
    if not pos_node_option(options,"keep_window",false) { pos_node_ui_close(). }
    return result.
}

// ---- Burn -----------------------------------------------------------------
// Share of the throttle the nose allows: all of it up to 3 deg off the vector,
// none at MAX_ERROR. With one engine gone the thrust is off centre; easing off
// lets the steering hold the nose, where full thrust turns it away and pausing
// the burn wastes minutes (one of two NERVs failed on 2026-12-24).
function pos_node_thrust_share {
    parameter pointing_error, max_error is 10.
    return max(0,min(1,(max_error-pointing_error)/(max_error-3))).
}

// Reports a drop of the available thrust. Returns the thrust to compare next.
function pos_node_watch_thrust {
    parameter thrust_before, dv_left.
    local thrust_now is ship:availablethrust.
    if thrust_now < 0.95*thrust_before {
        flight_log_event("node_thrust_drop","from="+round(thrust_before,1)+"|to="+round(thrust_now,1)+"|dv_left="+round(dv_left,2)).
        if thrust_now > 0 { hudtext("Engine lost: the burn goes on with "+round(100*thrust_now/thrust_before)+"% thrust",10,2,18,yellow,false). }
    }
    return thrust_now.
}

// 4x physics warp while a long burn runs steadily on the vector. Back to 1x well
// before the taper, and at once when the nose leaves the vector.
function pos_node_burn_warp {
    parameter wanted, full_thrust_s, pointing_error, burn_s.
    local warp_control is kuniverse:timewarp.
    local fast_now is warp_control:warp > 0 and warp_control:mode = "PHYSICS".
    local allowed is wanted and full_thrust_s > (choose 15 if fast_now else 30) and
        pointing_error < (choose 1.5 if fast_now else 0.5) and burn_s > 5.
    if allowed <> fast_now {
        if allowed { set warp_control:mode to "PHYSICS". set warp_control:warp to 3. }
        else { set warp_control:warp to 0. }
        flight_log_event("node_burn_warp","on="+allowed+"|full_thrust_s="+round(full_thrust_s,1)+"|error_deg="+round(pointing_error,3)+
            "|asked="+wanted).
    }
    return allowed.
}

// Burns the node from ignition to cut-off. Owns throttle and steering. Follows
// the remaining vector until freeze_dv, then holds the attitude: the last part
// of the vector swings faster than the craft can turn.
// options: guard, tick, cut_dv (0.05), max_error (10).
// Returns lex(ok, reason, residual, burn_seen, duration).
function pos_node_burn {
    parameter maneuver, burn_plan, options is lex().
    local cut_dv is pos_node_option(options,"cut_dv",0.05).
    local max_error is pos_node_option(options,"max_error",10).
    local has_guard is options:haskey("guard").
    local has_tick is options:haskey("tick").
    local taper_s is burn_plan["taper_s"].
    local start_ut is time:seconds.
    // Room for one engine of two and a reduced throttle.
    local deadline_s is 6*burn_plan["duration"]+60.
    local thrust_seen is ship:availablethrust.
    local residual is maneuver:deltav.
    local initial_dv is residual:mag.
    local best_dv is initial_dv.
    local progress_ut is start_ut.
    local powered_ut is start_ut.
    local throttle_set is 0.
    local frozen is false.
    local burn_seen is false.
    local reason is "".
    local pointing_error is vang(ship:facing:vector,residual).
    local freeze_error is 0.
    local worst_error is 0.
    local fast_burn is false.
    flight_log_event("node_ignition","ignition_error_s="+round(maneuver:eta-burn_plan["lead"],3)+
        "|error_deg="+round(pointing_error,3)+"|rate_deg_s="+round(ship:angularvel:mag*constant:radtodeg,4)+
        "|dv="+round(initial_dv,3)+"|burn_s="+round(burn_plan["duration"],2)+"|thrust="+round(ship:availablethrust,2)+
        "|mass="+round(ship:mass,3)).
    set POS_NODE_AIM["vector"] to residual.
    sas off.
    lock steering to POS_NODE_AIM["vector"].
    lock throttle to throttle_set.
    until reason <> "" {
        local now_ut is time:seconds.
        if not hasnode { set reason to "node_lost". }
        else if nextnode <> maneuver { set reason to "node_lost". }
        if reason = "" and has_guard { set reason to options["guard"]:call(). }
        if reason = "" and POS_NODE_UI["abort"] { set reason to "pilot_abort". }
        if reason = "" {
            set residual to maneuver:deltav.
            local nose is ship:facing:vector.
            local remaining_dv is residual:mag.
            local acceleration is max(0.001,ship:availablethrust/ship:mass).
            set thrust_seen to pos_node_watch_thrust(thrust_seen,remaining_dv).
            set pointing_error to vang(nose,residual).
            if not frozen {
                set POS_NODE_AIM["vector"] to residual.
                if remaining_dv <= max(0.3,1.2*acceleration*taper_s) {
                    set frozen to true.
                    set freeze_error to pointing_error.
                }
            }
            // What the engines can still remove is the part along the nose.
            local axial_dv is vdot(residual,nose).
            if frozen and axial_dv <= max(0.004,0.03*acceleration*throttle_set) { set reason to "complete". }
            else if ship:availablethrust <= 0.01 and now_ut-powered_ut > 2 { set reason to "lost_thrust". }
            else if now_ut-start_ut > deadline_s { set reason to "burn_timeout". }
            else {
                set throttle_set to max(0.005,min(1,axial_dv/(acceleration*taper_s))).
                if not frozen { set throttle_set to throttle_set*pos_node_thrust_share(pointing_error,max_error). }
                // A pause to let the nose come back is not a lost engine.
                if throttle_set = 0 { set powered_ut to now_ut. }
                if remaining_dv < best_dv-max(0.002,0.01*best_dv) { set best_dv to remaining_dv. set progress_ut to now_ut. }
                if ship:thrust > 0.1*throttle_set*ship:availablethrust and ship:thrust > 0 { set powered_ut to now_ut. set burn_seen to true. }
                if now_ut-powered_ut > 3 and throttle_set > 0 { set reason to "lost_thrust". }
                if now_ut-progress_ut > 15 {
                    set reason to "no_progress".
                    if throttle_set = 0 { set reason to "alignment_lost". }
                }
            }
            if not frozen { set worst_error to max(worst_error,pointing_error). }
            set fast_burn to pos_node_burn_warp(POS_NODE_UI["fast"] and not frozen and burn_seen and reason = "",
                remaining_dv/acceleration,pointing_error,now_ut-start_ut).
            pos_node_ui_draw(choose "burn 4x" if fast_burn else "burn",maneuver:eta-burn_plan["lead"],burn_plan["duration"],remaining_dv,pointing_error).
            if has_tick { options["tick"]:call("burn",pointing_error). }
        }
        if reason = "" { wait 0. }
    }
    set throttle_set to 0.
    lock throttle to 0.
    if warp > 0 { set warp to 0. }
    local ok is reason = "complete".
    local residual_dv is -1.
    if reason <> "node_lost" {
        // The throttle acts on the next physics step.
        wait 0.04.
        if hasnode { set residual_dv to maneuver:deltav:mag. }
    }
    flight_log_event("node_cut","reason="+reason+"|residual="+round(residual_dv,4)+"|axial="+round(vdot(residual,ship:facing:vector),4)+
        "|freeze_error_deg="+round(freeze_error,3)+"|worst_error_deg="+round(worst_error,3)+"|duration_s="+round(time:seconds-start_ut,2)+
        "|planned_s="+round(burn_plan["duration"],2)+"|within="+(residual_dv >= 0 and residual_dv <= cut_dv)+"|mass="+round(ship:mass,3)).
    return lex("ok",ok,"reason",reason,"residual",residual_dv,"burn_seen",burn_seen,"duration",time:seconds-start_ut).
}

// Orbit the node promised, taken before the burn.
function pos_node_predicted_orbit {
    parameter maneuver.
    local plan is maneuver:orbit.
    return lex("body",plan:body:name,"apoapsis",plan:apoapsis,"periapsis",plan:periapsis,"inclination",plan:inclination,
        "eccentricity",plan:eccentricity,"sma",plan:semimajoraxis).
}

function pos_node_log_result {
    parameter before, predicted, result.
    flight_log_event("node_result","ok="+result["ok"]+"|reason="+result["reason"]+"|residual="+round(result["residual"],4)+
        "|before_ap="+round(before["apoapsis"],1)+"|before_pe="+round(before["periapsis"],1)+"|before_inc="+round(before["inclination"],4)+
        "|planned_ap="+round(predicted["apoapsis"],1)+"|planned_pe="+round(predicted["periapsis"],1)+"|planned_inc="+round(predicted["inclination"],4)+
        "|ap="+round(ship:apoapsis,1)+"|pe="+round(ship:periapsis,1)+"|inc="+round(ship:orbit:inclination,4)+
        "|ap_error="+round(ship:apoapsis-predicted["apoapsis"],1)+"|pe_error="+round(ship:periapsis-predicted["periapsis"],1)+
        "|inc_error="+round(ship:orbit:inclination-predicted["inclination"],4)+"|body="+ship:body:name+"|planned_body="+predicted["body"]).
}
