// Landing on any flat ground through thin air (Duna). From an orbit it first picks a
// landing area and lowers the periapsis into the atmosphere; then it coasts to the entry,
// glides, brakes tail first and tips onto the gear.
// runpath("0:/Poseidon_SSTO/Poseidon_SSTO_Flat_Descent.ks").            asks where to land
// runpath("0:/Poseidon_SSTO/Poseidon_SSTO_Flat_Descent.ks",lex("target",latlng(1,2))).   beside this place
// runpath("0:/Poseidon_SSTO/Poseidon_SSTO_Flat_Descent.ks",lex("target",0)).             on any flat ground
parameter flat_descent_request is lex().
runoncepath("0:/Libraries/lib_body_env.ks").
runoncepath("0:/Libraries/Poseidon_SSTO/gui_style.ks").
runoncepath("0:/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks").
runoncepath("0:/Libraries/Poseidon_SSTO/control.ks").
runoncepath("0:/Libraries/Poseidon_SSTO/flight_log.ks").
runoncepath("0:/Libraries/Poseidon_SSTO/heat.ks").
runoncepath("0:/Libraries/Poseidon_SSTO/node_executor.ks").
runoncepath("0:/Libraries/Poseidon_SSTO/flat_descent.ks").

local function flat_descent_program {
    // The glide, the flip and the lift table are those of Duna. The NERVs alone cannot stop the craft.
    local refusal is "".
    if ship:body:name <> "Duna" { set refusal to "only for Duna". }
    else if list("LANDED","SPLASHED","PRELAUNCH"):contains(ship:status) { set refusal to "the craft is on the ground". }
    else if ship:periapsis > ship:body:atm:height and ship:orbit:eccentricity >= 1 { set refusal to "needs an orbit first". }
    else if ship:partstitledpattern("R.A.P.I.E.R"):length = 0 { set refusal to "no RAPIERs aboard". }
    else if ship:oxidizer < 200 { set refusal to "not enough oxidizer for the RAPIERs". }
    if refusal <> "" {
        print "Flat descent: "+refusal+".".
        return lex("ok",false,"reason",refusal).
    }
    set config:ipu to 2000.
    local cancel is false.
    local window is pos_gui_new(420,20).
    pos_gui_title(window,"LANDING ON FLAT GROUND").
    local goal is 0.
    if flat_descent_request:haskey("target") { set goal to flat_descent_request["target"]. }
    else {
        local places is flat_descent_places().
        local names is list().
        for place in places { names:add(place["name"]). }
        local menu is pos_gui_popup(pos_gui_row(window,"Land beside",110)["row"],names,270).
        local chosen is false.
        local start_button is window:addbutton("Start").
        set start_button:onclick to { set chosen to true. }.
        local back_button is window:addbutton("Back").
        set back_button:onclick to { set cancel to true. }.
        window:show().
        wait until chosen or cancel.
        if cancel {
            window:dispose().
            return lex("ok",false,"reason","cancelled").
        }
        set goal to places[menu:index]["place"].
        window:dispose().
        set window to pos_gui_new(420,20).
        pos_gui_title(window,"LANDING ON FLAT GROUND").
    }
    local aimed is not goal:istype("Scalar").
    local line is window:addlabel("Coasting to the atmosphere").
    pos_gui_label_style(line,13).
    set window:addbutton("Abort / release controls"):onclick to { set cancel to true. }.
    window:show().
    flight_log_begin("flat_descent").
    heat_start().
    cargo_bays_close("flat_descent").
    if aimed { flight_log_event("flat_descent_target","lat="+round(goal:lat,4)+"|lng="+round(goal:lng,4)+"|height="+round(goal:terrainheight)). }
    local function show { parameter text. set line:text to text. }
    local guard is { return choose "pilot_abort" if cancel else "". }.
    if ship:periapsis > ship:body:atm:height {
        // A moon on the way would bend the path to the entry.
        local clear_apoapsis is flat_descent_moon_limit().
        if ship:apoapsis > clear_apoapsis {
            set line:text to "Lowering the apoapsis to "+round(clear_apoapsis/1000)+" km, clear of the moons".
            flight_log_event("flat_descent_moons","apoapsis="+round(ship:apoapsis)+"|limit="+round(clear_apoapsis)+"|encounter="+ship:orbit:hasnextpatch).
            until not hasnode { remove nextnode. wait 0. }
            nervson().
            local lowered is flat_descent_lower_node(clear_apoapsis).
            if lowered { set lowered to pos_execute_node(true,guard). }
            wait 0.1.
            flight_log_event("flat_descent_apoapsis","ok="+lowered+"|apoapsis="+round(ship:apoapsis)+"|periapsis="+round(ship:periapsis)+"|lf="+round(ship:liquidfuel,1)).
            if not lowered or cancel or ship:periapsis < ship:body:atm:height {
                until not hasnode { remove nextnode. wait 0. }
                window:dispose().
                return lex("ok",false,"reason","apoapsis_burn").
            }
        }
        local area is choose flat_descent_choose_target(goal) if aimed else flat_descent_choose().
        if aimed {
            flight_log_event("flat_descent_target_pass","ok="+area["ok"]+"|orbits="+area["orbits"]+"|along_deg="+round(area["along"],2)+"|cross_deg="+round(area["cross"],2)).
            if not area["ok"] {
                window:dispose().
                print "Flat descent: no pass comes near enough. Best: "+round(area["along"],1)+" degrees along, "+round(area["cross"],1)+" across.".
                return lex("ok",false,"reason","target_out_of_reach").
            }
        }
        set line:text to "Landing near "+round(area["lat"],1)+", "+round(area["lng"],1)+", ground "+round(area["mean"])+" m, after "+area["orbits"]+" orbits".
        flight_log_event("flat_descent_area","lat="+round(area["lat"],2)+"|lng="+round(area["lng"],2)+"|mean_height="+round(area["mean"])+
            "|top="+round(area["top"])+"|orbits="+area["orbits"]+"|burn_in_s="+round(area["burn_ut"]-time:seconds)).
        until not hasnode { remove nextnode. wait 0. }
        local high is ship:body:radius+ship:apoapsis.
        local low is ship:body:radius+fd_config["entry_periapsis"].
        local wanted_speed is sqrt(2*ship:body:mu*low/(high*(high+low))).
        add node(area["burn_ut"],0,0,wanted_speed-sqrt(ship:body:mu*(2/high-1/ship:orbit:semimajoraxis))).
        wait 0.
        nervson().
        local burned is pos_execute_node(true,guard).
        flight_log_event("flat_descent_deorbit","ok="+burned+"|periapsis="+round(ship:periapsis)+"|lf="+round(ship:liquidfuel,1)).
        if ship:periapsis > ship:body:atm:height-10000 or POS_NODE_LAST_REASON = "pilot_abort" {
            until not hasnode { remove nextnode. wait 0. }
            window:dispose().
            return lex("ok",false,"reason","deorbit_burn").
        }
    }
    // On rails to the edge of the atmosphere, then a minute to turn the nose into the air flow.
    if ship:altitude > ship:body:atm:height+3000 {
        if ship:orbit:hasnextpatch and ship:orbit:nextpatcheta < ship:orbit:eta:periapsis {
            window:dispose().
            print "Flat descent: another body is on the way to the atmosphere.".
            return lex("ok",false,"reason","encounter_before_entry").
        }
        local entry_ut is time:seconds.
        until (positionat(ship,entry_ut)-ship:body:position):mag < ship:body:radius+ship:body:atm:height or cancel {
            set entry_ut to entry_ut+5.
            if entry_ut > time:seconds+ship:orbit:period { break. }
        }
        if entry_ut > time:seconds+90 and not cancel {
            flight_log_event("flat_descent_coast","entry_in_s="+round(entry_ut-time:seconds)).
            warpto(entry_ut-75).
            wait 1.
            wait until cancel or (warp = 0 and kuniverse:timewarp:issettled).
            if cancel { kuniverse:timewarp:cancelwarp(). }
        }
    }
    if cancel {
        window:dispose().
        return lex("ok",false,"reason","cancelled").
    }
    deployables_fold("flat_descent").
    local result is flat_descent_fly({ return cancel. },show@,goal).
    window:dispose().
    print "Flat descent: "+result["reason"].
    return result.
}
global flat_descent_result is flat_descent_program().
