// Ditching: puts Poseidon down on open water when no runway is in reach. The contingency
// executive (contingency.ks) flies it: glide to open water ahead, gear up, flatten out,
// hold 6 m above the water without thrust and settle as the speed runs out.
//
// DITCH_REQUEST starts without the window: lex("power",false) glides without any engine;
// true lets the NERVs help until the hold above the water. POS_DITCH_RESULT holds the outcome:
// lex("ok","text","speed","vs","parts_before","parts_after").
parameter ditch_request is 0.
set CONFIG:IPU to 2000.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/control.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/contingency.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/flight_log.ks").
RUNONCEPATH("0:/Libraries/lib_navigation.ks").
RUNONCEPATH("0:/Libraries/lib_navball.ks").
RUNONCEPATH("0:/Libraries/lib_math.ks").
RUNONCEPATH("0:/Libraries/lib_aerostr.ks").
RUNONCEPATH("0:/Libraries/lib_location_constants.ks").

global POS_DITCH_RESULT is lex("ok",false,"text","running","speed",0,"vs",0,"parts_before",ship:parts:length,"parts_after",0).

// Returns "" or why the water landing cannot start here.
function ditch_problem {
    local cfg is contingency_config().
    if not body_is_kerbin() { return "Ditching works on Kerbin only.". }
    if ship:status = "LANDED" or ship:status = "SPLASHED" or ship:status = "PRELAUNCH" { return "Poseidon is not in the air.". }
    if ship:altitude > cfg["maximum_glide_altitude"] or ship:airspeed > cfg["maximum_glide_speed"] {
        return "Too high or too fast. Start below "+round(cfg["maximum_glide_altitude"]/1000)+" km and "+cfg["maximum_glide_speed"]+" m/s.".
    }
    return "".
}

function ditch_fly {
    parameter with_power, stopped, report.
    flight_log_begin("ditch").
    flight_log_event("ditch_start","power="+with_power+"|altitude="+round(ship:altitude)+"|speed="+round(ship:airspeed,1)+
        "|vs="+round(ship:verticalspeed,1)+"|mass="+round(ship:mass,2)+"|parts="+ship:parts:length+"|lf="+round(ship:liquidfuel,1)).
    // Nothing of an earlier recovery may block an engine or hold back fuel.
    if defined recovery_engines { unset recovery_engines. }
    recovery_register_engines().
    set dap["dap_mode"] to "auto".
    dap:setup().
    rapiersoff().
    if not with_power { nervsoff(). }
    global step is "contingency_abort".
    global substep is "".
    global abort_state is create_abort_state(lex("abort",true,"mode","contingency_abort",
        "scenario",lex("rapiers_out",0,"nervs_out",0),"engines",abort_engine_snapshot()),"ditch",lex()).
    set abort_state["suppress_orbit"] to true.
    set abort_state["water_only"] to true.
    set abort_state["unpowered"] to not with_power.
    until not abort_state["active"] or stopped:call() {
        set abort_state to abort_refresh_state(abort_state).
        contingency_update(abort_state).
        report:call().
        if abort_state["active"] { dap:update(). }
        flight_log_tick("ditch",step,"").
        wait 0.
    }
    if abort_state["active"] { contingency_finish(abort_state,"pilot_handoff",false,true). }
    if ship:status = "SPLASHED" {
        // A craft that skips or turns over does so in the first seconds.
        local afloat_until is time:seconds+20.
        wait until time:seconds > afloat_until or ship:groundspeed < 1.
    }
    set POS_DITCH_RESULT["parts_after"] to ship:parts:length.
    if abort_state:haskey("last_airborne") {
        set POS_DITCH_RESULT["speed"] to abort_state["last_airborne"]["speed"].
        set POS_DITCH_RESULT["vs"] to abort_state["last_airborne"]["vs"].
    }
    set POS_DITCH_RESULT["text"] to abort_state["result"]["reason"].
    set POS_DITCH_RESULT["ok"] to ship:status = "SPLASHED" and POS_DITCH_RESULT["parts_after"] = POS_DITCH_RESULT["parts_before"].
    flight_log_event("ditch_result","ok="+POS_DITCH_RESULT["ok"]+"|reason="+POS_DITCH_RESULT["text"]+"|status="+ship:status+
        "|speed="+round(POS_DITCH_RESULT["speed"],1)+"|vs="+round(POS_DITCH_RESULT["vs"],2)+
        "|parts="+POS_DITCH_RESULT["parts_after"]+"|parts_before="+POS_DITCH_RESULT["parts_before"]+
        "|bank="+round(roll_for(),1)+"|pitch="+round(pitch_for(),1)+"|groundspeed="+round(ship:groundspeed,1)).
    set abort_state to lex("active",false).
    unset recovery_engines.
}

function ditch_program {
    local unattended is ditch_request:istype("Lexicon").
    local with_power is choose ditch_request["power"] if unattended and ditch_request:haskey("power") else true.
    local go_ahead is unattended.
    local stop_now is false.
    local window is pos_gui_new(430,20).
    pos_gui_title(window,"DITCHING").
    local line is window:addlabel("Lands on open water ahead, gear up.").
    pos_gui_label_style(line,13).
    set line:style:wordwrap to true.
    local power_box is window:addcheckbox("Use the NERVs on the way down",with_power).
    local buttons is pos_gui_buttons(window,"Ditch now","Close").
    set buttons["primary"]:onclick to { set go_ahead to true. }.
    set buttons["secondary"]:onclick to { set stop_now to true. }.
    window:show().
    until go_ahead or stop_now {
        // The craft keeps flying under the DAP while the pilot reads.
        local problem is ditch_problem().
        set line:text to choose "Lands on open water ahead, gear up." if problem = "" else problem.
        set buttons["primary"]:enabled to problem = "".
        if dap["dap_mode"] <> "off" { dap:update(). }
        wait 0.1.
    }
    local refusal is ditch_problem().
    if stop_now { set POS_DITCH_RESULT["text"] to "closed". }
    else if refusal <> "" { set POS_DITCH_RESULT["text"] to refusal. }
    else {
        if not unattended { set with_power to power_box:pressed. }
        power_box:hide().
        set buttons["primary"]:enabled to false.
        set buttons["secondary"]:text to "Give me the controls".
        ditch_fly(with_power,{ return stop_now. },{
            set line:text to "Phase: "+abort_state["phase"]:replace("_"," ")+char(10)+round(ship:altitude)+" m, "+
                round(ship:airspeed)+" m/s, "+round(ship:verticalspeed,1)+" m/s down or up".
        }).
    }
    window:dispose().
    print "Ditching ended: "+POS_DITCH_RESULT["text"].
}
ditch_program().
