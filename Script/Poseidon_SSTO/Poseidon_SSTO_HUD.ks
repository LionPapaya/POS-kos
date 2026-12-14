set Terminal:width to 81.
set Terminal:HEIGHT to 30.

// Do not read the infinity-valued orbit suffixes on an open trajectory. kOS
// can fail while pushing that sentinel onto the stack, before a value helper
// gets a chance to inspect it.
local hud_escape_orbit is ship:orbit:eccentricity >= 1.
local hud_apoapsis is "ESCAPE".
local hud_periapsis is "ESCAPE".
local hud_eta_apoapsis is "ESCAPE".
local hud_eta_periapsis is "ESCAPE".
local hud_period is "ESCAPE".
if not hud_escape_orbit {
    set hud_apoapsis to round(ship:apoapsis).
    set hud_periapsis to round(ship:periapsis).
    set hud_eta_apoapsis to round(ship:obt:eta:apoapsis).
    set hud_eta_periapsis to round(ship:obt:eta:periapsis).
    set hud_period to round(ship:orbit:period).
}
// Kerbin's atmosphere is 70000 m, so this stays the old boundary there.
local hud_atm is 70000.
if defined ship {
    if ship:body:atm:exists { set hud_atm to ship:body:atm:height. }
}

if not (defined old_latest_status){
    set old_latest_status to "".
    set old_step to "".
}
if not(defined Step){
    set step to "  ".
}
if not(Lastest_status = old_latest_status){
    clearScreen.
}
if not(step = old_step){
    clearScreen.
}
Print("|==============================================================================|") at(0,0).
Print("|                                                                              |") at(0,1).
Print("|                           POSEIDON OPERATING SYSTEM                          |") at(0,2).
Print("|                                VERSION 1.5.7.2                               |") at(0,3).
Print("|                                                                              |") at(0,4).
if defined ship{
    Print("|                        VEHICLE : "+ship:shipName+"  ")at(0,5).
}else{
    Print("|                        VEHICLE :                         ")at(0,5).
}
Print ("|") at(79,5).
Print("|                                                                              |") at(0,6).
if defined ship and defined step and ship:altitude < hud_atm and not (step = "reentry_low" or step ="reentry_mid" or step = "reentry_high" or step ="reentry_int") and not ( step = "TEAM"){
    Print("|==============================================================================|") at(0,7).
    Print("|                                 VEHICLE DATA                                 |") at(0,8).
    Print("|                                                                              |") at(0,9).
    if defined ship{
        Print("| SURFACE SPEED ="+ round(ship:groundspeed)+ "   ") at(0,10).
    }else{
        Print("| SURFACE SPEED =" ) at(0,10).
    }
    Print ("|") at(40,10).
    if defined ship{
        print ("VERTICAL SPEED ="+round(ship:verticalSpeed)+"   ") at(42,10).
    }else{
        print ("VERTICAL SPEED =") at(42,10).
    }
    Print ("|") at(79,10). 
    if defined ship{
        Print("| AIR SPEED ="+ round(ship:airspeed)+ "   ") at(0,11).
    }else{
        Print("| AIR SPEED =") at(0,11).
    }
    Print ("|") at(40,11).
    if defined ship{
        print ("ALTITUDE ="+round(ship:altitude)+"    ") at(42,11).
    }else{
        print ("ALTITUDE =") at(42,11).
    }
    Print ("|") at(79,11). 
    if defined ship{
        Print("| STATUS ="+ ship:status+ "  ") at(0,12).
    }else{
        Print("| STATUS =") at(0,12).
    }
    Print ("|") at(40,12).
    if defined ship{
        print ("MASS ="+round(ship:mass)+"   ") at(42,12).
    }else{
        print ("MASS =") at(42,12).
    }
    Print ("|") at(79,12). 
    if defined step{
        Print("| STEP ="+ step+ "  ") at(0,13).
    }else{
        Print("| STEP =") at(0,13).
    }
    Print ("|") at(40,13).
    if defined throttle{
        print ("Throttle ="+round(throttle,2)+"   ") at(42,13).
    }else{
        print ("Throttle =") at(42,13).
    }
    Print ("|") at(79,13). 
    Print("|                                                                              |") at(0,14).
}
if defined ship and defined step and ship:altitude < hud_atm and (step = "reentry_low" or step ="reentry_mid" or step = "reentry_high" or step ="reentry_int"){
    Print("|==============================================================================|") at(0,7).
    Print("|                                 VEHICLE DATA                                 |") at(0,8).
    Print("|                                                                              |") at(0,9).
    if defined ship{
        Print("| SURFACE SPEED ="+ round(ship:groundspeed)+ "   ") at(0,10).
    }else{ Print("| SURFACE SPEED =") at(0,10). }
    Print ("|") at(40,10).
    if defined ship{ print ("VERTICAL SPEED ="+round(ship:verticalSpeed)+"   ") at(42,10). }else{ print ("VERTICAL SPEED =") at(42,10). }
    Print ("|") at(79,10). 
    if defined ship{ Print("| AIR SPEED ="+ round(ship:airspeed)+ "   ") at(0,11). }else{ Print("| AIR SPEED =") at(0,11). }
    Print ("|") at(40,11).
    if defined ship{ print ("ALTITUDE ="+round(ship:altitude)+"    ") at(42,11). }else{ print ("ALTITUDE =") at(42,11). }
    Print ("|") at(79,11). 
    Print("|") at(0,12).
    if defined d_e {Print ("ENERGY ERROR ="+round(d_e * 100,1)+ "%   ") at(3,12).}
    Print ("|") at(40,12).
    if defined ship{ print ("MASS ="+round(ship:mass)+"   ") at(42,12). }else{ print ("MASS =") at(42,12). }
    Print ("|") at(79,12). 
    Print("|") at(0,13).
    if dap:haskey("aoa") and dap["aoa"]:haskey("target_bank") {Print ("TARGET BANK ="+round(dap["aoa"]["target_bank"],1)+ " deg   ") at(3,13).}
    Print ("|") at(40,13).
    if defined throttle{ print ("Throttle ="+round(throttle,2)+"   ") at(42,13). }else{ print ("Throttle =") at(42,13). }
    Print ("|") at(79,13). 
    Print("|                                                                              |") at(0,14).
}  
if defined ship and defined step and ship:altitude < hud_atm and step = "TEAM"{
    Print("|==============================================================================|") at(0,7).
    Print("|                                 VEHICLE DATA                                 |") at(0,8).
    Print("|                                                                              |") at(0,9).
    if defined ship{ Print("| SURFACE SPEED ="+ round(ship:groundspeed)+ "  ") at(0,10). }else{ Print("| SURFACE SPEED =") at(0,10). }
    Print ("|") at(40,10).
    if defined ship{ print ("VERTICAL SPEED ="+round(ship:verticalSpeed)+"   ") at(42,10). }else{ print ("VERTICAL SPEED =") at(42,10). }
    Print ("|") at(79,10). 
    if defined ship{ Print("| AIR SPEED ="+ round(ship:airspeed)+ "   ") at(0,11). }else{ Print("| AIR SPEED =") at(0,11). }
    Print ("|") at(40,11).
    if defined ship{ print ("ALTITUDE ="+round(ship:altitude)+"    ") at(42,11). }else{ print ("ALTITUDE =") at(42,11). }
    Print ("|") at(79,11). 
    Print("|") at(0,12).
    if defined terminal_route_debug and terminal_route_debug:haskey("phase"){ Print("ROUTE PHASE =" +terminal_route_debug["phase"]+ "  ")at(3,12). }else{ Print("ROUTE PHASE =") at(3,12). }
    Print ("|") at(40,12).
    if defined terminal_route_debug and terminal_route_debug:haskey("desired_vertical_speed") {Print ("TARGET VS ="+round(terminal_route_debug["desired_vertical_speed"],1)+ " m/s   ") at(42,12).}else{ Print ("TARGET VS =") at(42,12).}
    Print ("|") at(79,12).
    Print("|") at(0,13).
    if defined terminal_route_debug and terminal_route_debug:haskey("energy_margin") {Print ("ENERGY MARGIN ="+round(terminal_route_debug["energy_margin"],1)+ " m   ") at(3,13).}else{ Print("ENERGY MARGIN =") at(3,13).}
    Print ("|") at(40,13).
    if defined throttle{ print ("Throttle ="+round(throttle,2)+"   ") at(42,13). }else{ print ("Throttle =") at(42,13). }
    Print ("|") at(79,13). 
    Print("|                                                                              |") at(0,14).
}  
if defined ship and ship:altitude > hud_atm{
    Print("|==============================================================================|") at(0,7).
    Print("|                                 VEHICLE DATA                                 |") at(0,8).
    Print("|                                                                              |") at(0,9).
    if defined ship{ Print("| BODY ="+ ship:body:name+ "   ") at(0,10). }else{ Print("| BODY =") at(0,10). }
    Print ("|") at(40,10).
    if defined ship{ print ("DELTA-V ="+round(ship:Deltav:current)+"   ") at(42,10). }else{ print ("DELTA-V =") at(42,10). }
    Print ("|") at(79,10). 
    if defined ship{ Print("| AIR SPEED ="+ round(ship:airspeed)+ "   ") at(0,11). }else{ Print("| AIR SPEED =") at(0,11). }
    Print ("|") at(40,11).
    if defined ship{ print ("ALTITUDE ="+round(ship:altitude)+"   ") at(42,11). }else{ print ("ALTITUDE =") at(42,11). }
    Print ("|") at(79,11). 
    if defined ship{ Print("| STATUS ="+ ship:status+ "   ") at(0,12). }else{ Print("| STATUS =") at(0,12). }
    Print ("|") at(40,12).
    if defined ship{ print ("MASS ="+round(ship:mass)+"  ") at(42,12). }else{ print ("MASS =") at(42,12). }
    Print ("|") at(79,12). 
    if defined step{ Print("| STEP ="+ step+ "   ") at(0,13). }else{ Print("| STEP =") at(0,13). }
    Print ("|") at(40,13).
    if defined ship{ print ("MAX THRUST ="+round(ship:maxThrust,1)+" kN   ") at(42,13). }else{ print ("MAX THRUST =") at(42,13). }
    Print ("|") at(79,13). 
    Print("|                                                                              |") at(0,14).
}  
Print("|==============================================================================|") at(0,15).
Print("|                                   ORBIT DATA                                 |") at(0,16).
Print("|                                                                              |") at(0,17).
Print("| APOAPSIS ="+ hud_apoapsis+ "      ") at(0,18). Print ("|") at(40,18). print ("PERIAPSIS ="+hud_periapsis+"      ") at(42,18). Print ("|") at(79,18).
Print("| ETA APOAPSIS ="+ hud_eta_apoapsis+ "      ") at(0,19). Print ("|") at(40,19). print ("ETA PERIAPSIS ="+hud_eta_periapsis+"      ") at(42,19). Print ("|") at(79,19).
Print("| INCLINATION ="+ round(ship:orbit:inclination)+ "   ") at(0,20). Print ("|") at(40,20). print ("Period ="+hud_period+"      ") at(42,20). Print ("|") at(79,20).
Print("|                                                                              |") at(0,21).
Print("|==============================================================================|") at(0,22).
Print("|                                   Message BOX                                |") at(0,23).
Print("|                                                                              |") at(0,24).
Print("|                                                                              |") at(0,25).
if defined Lastest_status {Print("|  "+lastest_status+"                                             ") at(0,26). Print ("|") at(79,26). }
Print("|                                                                              |") at(0,27).
Print("|                                                                              |") at(0,28).
Print("|==============================================================================|") at(0,29).

if defined Lastest_status{ set old_latest_status to Lastest_status. }
if defined step{ set old_step to step. }

