global heat_parts_config is lex(
    "cockpit",lex("part","mk2Cockpit.Standard","skin_limit",2500,"open_limit",2500,"core_limit",1400,
        "skin_heat",0.8,"emissivity",0.8,"link",0.2268,"shock",0.4852,"share",0.8197,"share_aoa",0.4614,
        "core_heat",47.9),
    "airbrake",lex("part","airbrake1","skin_limit",2400,"open_limit",1200,"core_limit",2400,
        "skin_heat",4,"emissivity",0.4,"link",0.2268,"shock",0.4738,"share",0.2663,
        "open_shock",0.3465,"open_share",0.3883,"core_heat",1262,"core_leak",0.000177),
    "panel",lex("part","solarPanels2","skin_limit",2000,"open_limit",2000,"core_limit",2000,
        "skin_heat",1.6,"emissivity",0.95,"link",0.0756,"shock",0.3317,"share",0.569,"core_heat",30)
).

// Shares of the limit. The model was at most 0.08 below KSP in 21 flights it was not fitted to, usually within 0.02.
global heat_config is lex(
    "period",1,             // s between two updates of one part
    "watch",0.8,            // the entry display colours its dots amber from here, red from "warn"
    "warn",0.9,"alarm",0.97,"clear",0.85,
    "open",0.93,            // airbrakes stay shut if opening them would pass this within "ahead" seconds
    "retract",0.96,         // and are shut if they will pass this within "retract_ahead" seconds
    "ahead",8,"retract_ahead",3,"hold",5,
    "pass",0.85,            // highest forecast for a planned aerobraking pass
    "entry_mass",52,        // t, above this the pilot is warned before an entry at Kerbin
    "drag_area",14          // m2, airbrakes shut, about 20 degrees AoA above Mach 5: 14 to 17 in 33 flown entries
).
if not (defined heat_state) { global heat_state is lex("ready",false). }

// Call when a program starts. Without a known part, or without air, nothing is protected and nothing changes.
function heat_start {
    local old is lex().
    if heat_state["ready"] and heat_state["body"] = ship:body:name { set old to heat_state["parts"]. }
    local parts is lex().
    for name in heat_parts_config:keys {
        if heat_part_found(heat_parts_config[name]["part"]) {
            if old:haskey(name) { parts:add(name,old[name]). }
            else { parts:add(name,heat_part_start(heat_parts_config[name])). }
        }
    }
    global heat_state is lex("ready",true,"body",ship:body:name,"parts",parts,"next",0,"turn",0,"worst","none","level",0,
        "brake_ok",true,"brake_due",false,"brake_ahead",0,"brake_held",false,"brake_since",-100,"warned",0).
    local detail is "body="+ship:body:name.
    for name in parts:keys {
        set detail to detail+"|"+name+"="+round(parts[name]["skin"])+"/"+round(parts[name]["core"])+"K".
    }
    if old:length > 0 { set detail to detail+"|kept=true". }
    flight_log_event("heat_model_start",detail).
}

// KSP adds the name of the craft to the name of its root part, here the cockpit: "mk2Cockpit.Standard (Poseidon ...)".
function heat_part_found {
    parameter wanted.
    return ship:partsnamed(wanted):length > 0 or ship:rootpart:name:startswith(wanted).
}

// Before an entry: a craft that comes back nearly full stays fast and hot for too long. Flight 951, 66 t, lost its cockpit.
function heat_entry_mass_check {
    if not heat_state["ready"] or not ship:body:atm:exists or ship:body:name <> "Kerbin" or ship:altitude < ship:body:atm:height { return true. }
    if ship:mass <= heat_config["entry_mass"] { return true. }
    flight_log_event("entry_overweight","mass="+round(ship:mass,2)+"|limit="+heat_config["entry_mass"]).
    hudtext("HEAVY FOR AN ENTRY: "+round(ship:mass)+" t. The cockpit may burn above "+heat_config["entry_mass"]+
        " t. Transfer or burn fuel first.",15,2,22,red,false).
    return false.
}

// Without a history: cold in space and in slow flight, a skin in balance with the airstream in fast flight.
function heat_part_start {
    parameter part_config.
    local temps is lex("skin",290,"shade",290,"core",290,"open",false,"share",part_config["share"],"ut",time:seconds,"level",0).
    local speed is ship:velocity:surface:mag.
    if speed > 700 and ship:q > 0 {
        local air is heat_air(ship:altitude,speed,2*ship:q*101325/speed^2).
        for step_index in range(0,8) {
            heat_step(temps,part_config,air,1000).
            // The core follows slowly: what 200 s of this airstream give it.
            set temps["core"] to 290+(temps["skin"]-290)*
                (1-constant:e^(-200*part_config["link"]*part_config["share"]/part_config["core_heat"])).
        }
    }
    set temps["level"] to heat_level(temps,part_config).
    return temps.
}

// Air temperature, shock temperature, film coefficient in kW/m2/K and the two radiation backgrounds, as KSP's
// FlightIntegrator computes them. Speed is relative to the air.
function heat_air {
    parameter height, speed, density.
    if density <= 0 or height >= ship:body:atm:height { return list(4,4,0,4,4). }
    local air_temp is ship:body:atm:altitudetemperature(height).
    local gamma_air is ship:body:atm:adiabaticindex.
    local mach_squared is speed*speed*ship:body:atm:molarmass/(gamma_air*8.314462*air_temp).
    local blend is max(0,min(1,(sqrt(mach_squared)-2)/3))^3.
    local shock is max(air_temp,speed+(21*speed^0.75-speed)*blend).
    local film is 4*(8.14+speed).
    set film to 0.00063*sqrt(density)*(film+(0.0000007*speed^3-film)*blend).
    if mach_squared > 1 { set density to density*(gamma_air+1)*mach_squared/(2+(gamma_air-1)*mach_squared). }
    local sky is 0.
    if density < 0.0625 { set sky to 1-density^0.25. }
    else if density < 0.25 { set sky to 0.75-sqrt(density). }
    else { set sky to 0.0625/density. }
    return list(air_temp,shock,film,air_temp+(4-air_temp)*sky,shock+(4-shock)*sky).
}

function heat_density_now {
    parameter speed.
    return 2*max(0,ship:q)*101325/max(1,speed^2).
}

function heat_density {
    parameter height.
    if height >= ship:body:atm:height { return 0. }
    return ship:body:atm:altitudepressure(height)*101325*ship:body:atm:molarmass/
        (8.314462*ship:body:atm:altitudetemperature(height)).
}

// One implicit step, stable at any length: skin in the airstream, skin out of it, core.
function heat_step {
    parameter temps, part_config, air, dt.
    local mix is part_config["shock"].
    if temps["open"] { set mix to part_config["open_shock"]. }
    local film is air[2].
    local conduction is part_config["link"].
    local emission is part_config["emissivity"]*5.670367e-11.
    local rate is part_config["skin_heat"]/dt.
    local skin is temps["skin"].
    local shade is temps["shade"].
    local core_temp is temps["core"].
    local fixed is conduction*core_temp.
    local cube is emission*skin^3.
    set skin to (rate*skin+film*(air[0]+(air[1]-air[0])*mix)+fixed+3*cube*skin+emission*(air[3]+(air[4]-air[3])*mix)^4)/
        (rate+film+conduction+4*cube).
    set cube to emission*shade^3.
    set shade to (rate*shade+fixed+3*cube*shade+emission*air[3]^4)/(rate+conduction+4*cube).
    set rate to part_config["core_heat"]/dt.
    set core_temp to (rate*core_temp+conduction*(shade+(skin-shade)*temps["share"]))/(rate+conduction).
    if part_config:haskey("core_leak") { set core_temp to core_temp-(core_temp-290)*min(1,part_config["core_leak"]*dt). }
    set temps["skin"] to skin.
    set temps["shade"] to shade.
    set temps["core"] to core_temp.
}

// Part of the surface that meets the air. KSP mixes the two skins when airbrakes move.
function heat_share {
    parameter temps, part_config, aoa_sine, opened.
    local old is temps["share"].
    local new_share is part_config["share"].
    if part_config:haskey("open_share") {
        if opened { set new_share to part_config["open_share"]. }
        if new_share > old { set temps["skin"] to (temps["skin"]*old+temps["shade"]*(new_share-old))/new_share. }
        else if new_share < old { set temps["shade"] to (temps["shade"]*(1-old)+temps["skin"]*(old-new_share))/(1-new_share). }
        set temps["open"] to opened.
    } else if part_config:haskey("share_aoa") {
        set new_share to min(0.9,new_share+part_config["share_aoa"]*aoa_sine).
    }
    set temps["share"] to new_share.
}

function heat_level {
    parameter temps, part_config.
    local skin_limit is part_config["skin_limit"].
    if temps["open"] { set skin_limit to part_config["open_limit"]. }
    return max(temps["skin"]/skin_limit,temps["core"]/part_config["core_limit"]).
}

// Follow the temperatures. Call it every tick: it does one part at a time and most calls return at once.
function heat_update {
    if not heat_state["ready"] { heat_start(). }
    if heat_state["brake_due"] {
        // On its own tick: the forecast costs as much as the update before it.
        set heat_state["brake_due"] to false.
        heat_update_airbrake(heat_state["parts"]["airbrake"],heat_parts_config["airbrake"]).
        return.
    }
    // Airbrakes that have just moved come first: their limit changes at once.
    local moved is heat_state["parts"]:haskey("airbrake") and heat_state["parts"]["airbrake"]["open"] <> brakes.
    if (time:seconds < heat_state["next"] and not moved) or heat_state["parts"]:length = 0 { return. }
    if ship:body:name <> heat_state["body"] { heat_start(). }
    local name is heat_state["parts"]:keys[heat_state["turn"]].
    if moved { set name to "airbrake". }
    else { set heat_state["turn"] to mod(heat_state["turn"]+1,heat_state["parts"]:length). }
    set heat_state["next"] to time:seconds+heat_config["period"]/heat_state["parts"]:length.
    local temps is heat_state["parts"][name].
    local part_config is heat_parts_config[name].
    local dt is time:seconds-temps["ut"].
    if dt <= 0 { return. }
    set temps["ut"] to time:seconds.
    if dt > 60 {
        // Above 100x warp KSP pulls every part towards one calm temperature instead.
        for key in list("skin","shade") { set temps[key] to temps[key]+(290-temps[key])*min(1,0.003*dt). }
        set temps["core"] to temps["core"]+(290-temps["core"])*min(1,0.001*dt).
        set dt to 1.
    }
    local speed is ship:velocity:surface:mag.
    local air is heat_air(ship:altitude,speed,heat_density_now(speed)).
    heat_share(temps,part_config,sin(vang(ship:facing:vector,ship:velocity:surface)),brakes).
    heat_step(temps,part_config,air,dt).
    set temps["level"] to heat_level(temps,part_config).
    if name = "airbrake" { set heat_state["brake_due"] to true. }
    if heat_state["turn"] = 0 { heat_warn(). }
}

// Share of the limit the airbrakes reach, open, in the next seconds at this speed and climb rate.
function heat_airbrake_ahead {
    parameter temps, part_config, speed, density, seconds.
    local trial is temps:copy.
    heat_share(trial,part_config,0,true).
    local level is heat_level(trial,part_config).
    if density > 0 {
        for step_index in range(0,2) {
            // 7 km: about one scale height of any air this craft flies in.
            local air is heat_air(ship:altitude,speed,density*constant:e^(-ship:verticalspeed*seconds*(step_index+0.5)/14000)).
            heat_step(trial,part_config,air,seconds/2).
            set level to max(level,heat_level(trial,part_config)).
        }
    }
    return level.
}

function heat_update_airbrake {
    parameter temps, part_config.
    local speed is ship:velocity:surface:mag.
    local seconds is heat_config["ahead"].
    local limit is heat_config["open"].
    if brakes { set seconds to heat_config["retract_ahead"]. set limit to heat_config["retract"]. }
    local ahead is heat_airbrake_ahead(temps,part_config,speed,heat_density_now(speed),seconds).
    set heat_state["brake_ahead"] to ahead.
    if heat_state["brake_ok"] {
        if ahead >= limit {
            set heat_state["brake_ok"] to false.
            set heat_state["brake_since"] to time:seconds.
        }
    } else if ahead < heat_config["open"]-0.03 and time:seconds-heat_state["brake_since"] >= heat_config["hold"] {
        set heat_state["brake_ok"] to true.
    }
}

// Every automatic airbrake command goes through this. It can only turn a deployment into a retraction: folding is safe at
// once, because KSP gives the folded brake its 2400 K limit back in the same tick (1200 K at any open angle).
function heat_airbrake {
    parameter wanted.
    if not wanted { return false. }
    heat_update().
    local held is not heat_state["brake_ok"].
    if held <> heat_state["brake_held"] {
        set heat_state["brake_held"] to held.
        local temps is heat_state["parts"]["airbrake"].
        flight_log_event("airbrake_heat","held="+held+"|open="+brakes+"|ahead="+round(heat_state["brake_ahead"],3)+
            "|level="+round(temps["level"],3)+"|skin="+round(temps["skin"])+"|core="+round(temps["core"])+
            "|altitude="+round(ship:altitude)+"|speed="+round(ship:velocity:surface:mag)).
        if held { hudtext("Airbrakes held shut: too hot",5,2,20,yellow,false). }
    }
    return not held.
}

function heat_warn {
    local worst is "none".
    local level is 0.
    for name in heat_state["parts"]:keys {
        if heat_state["parts"][name]["level"] > level {
            set worst to name.
            set level to heat_state["parts"][name]["level"].
        }
    }
    set heat_state["worst"] to worst.
    set heat_state["level"] to level.
    local grade is heat_state["warned"].
    if level >= heat_config["alarm"] { set grade to 2. }
    else if level >= heat_config["warn"] { set grade to max(1,grade). }
    else if level < heat_config["clear"] { set grade to 0. }
    if grade = heat_state["warned"] { return. }
    local rising is grade > heat_state["warned"].
    set heat_state["warned"] to grade.
    local temps is heat_state["parts"][worst].
    flight_log_event("heat_warning","grade="+grade+"|part="+worst+"|level="+round(level,3)+"|skin="+round(temps["skin"])+
        "|core="+round(temps["core"])+"|open="+temps["open"]+"|altitude="+round(ship:altitude)+
        "|speed="+round(ship:velocity:surface:mag)).
    if not rising { return. }
    local message is "HEAT: "+worst+" at "+round(100*level)+" % of its limit".
    if temps["open"] { set message to message+" - RETRACT AIRBRAKES". }
    if grade = 2 { hudtext(message,8,2,24,red,false). }
    else { hudtext(message,8,2,20,yellow,false). }
}

// ---- Forecast along a predicted path. Nothing here is logged or changes the live temperatures.
// Feed heat_forecast_add the path in order, at any step up to about 10 s; at 30 s an entry reads up to 0.03 wrong. "peak" is then the highest share of a limit,
// "part" and "height" say what and where. The airbrakes are taken as shut.
function heat_forecast_new {
    if not heat_state["ready"] { heat_start(). }
    local all_temps is lex().
    for name in heat_state["parts"]:keys {
        local temps is heat_state["parts"][name]:copy.
        heat_share(temps,heat_parts_config[name],0,false).
        all_temps:add(name,temps).
    }
    return lex("temps",all_temps,"peak",0,"part","none","height",0,"level",0,"seconds",0).
}

function heat_forecast_add {
    parameter forecast, height, speed, aoa_value, seconds.
    local air is heat_air(height,speed,heat_density(height)).
    local aoa_sine is abs(sin(aoa_value)).
    set forecast["seconds"] to forecast["seconds"]+seconds.
    set forecast["level"] to 0.
    for name in forecast["temps"]:keys {
        local temps is forecast["temps"][name].
        local part_config is heat_parts_config[name].
        if part_config:haskey("share_aoa") { heat_share(temps,part_config,aoa_sine,false). }
        heat_step(temps,part_config,air,seconds).
        local level is heat_level(temps,part_config).
        if level > forecast["level"] { set forecast["level"] to level. }
        if level > forecast["peak"] {
            set forecast["peak"] to level.
            set forecast["part"] to name.
            set forecast["height"] to height.
        }
    }
}

// Peak heat of a pass before committing to its periapsis: periapsis height, speed there relative to the stars, angle of
// attack, orbit inclination. Works for closed and hyperbolic orbits. The heights are those of the orbit without drag; only
// the speed falls. 30000 instructions, 0.3 s: call it above the air. Peak 0 without air or without known parts.
function heat_pass_peak {
    parameter periapsis_height, periapsis_speed, aoa_value, inclination_value is 0.
    local forecast is heat_forecast_new().
    local top is ship:body:radius.
    if ship:body:atm:exists { set top to top+ship:body:atm:height. }
    local lowest is ship:body:radius+periapsis_height.
    if lowest >= top or forecast["temps"]:length = 0 { return forecast. }
    local momentum is lowest*periapsis_speed.
    local parameter_length is momentum^2/ship:body:mu.
    local eccentricity_value is max(0.000001,parameter_length/lowest-1).
    local edge is arccos(max(-1,min(1,(parameter_length/top-1)/eccentricity_value))).
    local turn_speed is ship:body:angularvel:mag*cos(inclination_value).
    local steps is 24.
    local slowing is heat_config["drag_area"]/(1000*ship:mass).
    local lost is 0.        // (m/s)^2 of v^2 taken by the air so far
    for step_index in range(0,steps) {
        local anomaly is edge*(2*(step_index+0.5)/steps-1).
        local distance_now is parameter_length/(1+eccentricity_value*cos(anomaly)).
        local across is momentum/distance_now-turn_speed*distance_now.
        local upward is eccentricity_value*sin(anomaly)*ship:body:mu/momentum.
        local seconds is distance_now^2*2*edge/steps*constant:degtorad/momentum.
        local height is distance_now-ship:body:radius.
        local drag_loss is slowing*heat_density(height)*seconds.
        local speed is sqrt(max(0,across^2+upward^2-lost)).
        // Half the loss of this step before it, half after it.
        set speed to speed/(1+drag_loss*speed/4).
        heat_forecast_add(forecast,height,speed,aoa_value,seconds).
        set lost to lost+drag_loss*speed^3.
    }
    return forecast.
}

// Lowest periapsis from "wanted" upwards whose pass stays below heat_config["pass"], for an orbit with this apoapsis.
function heat_safe_periapsis {
    parameter wanted, apoapsis_height, aoa_value, inclination_value is 0.
    local result is lex("periapsis",wanted,"wanted",wanted,"peak",0,"part","none").
    if not ship:body:atm:exists { return result. }
    until result["periapsis"] >= ship:body:atm:height {
        local lowest is ship:body:radius+result["periapsis"].
        local highest is ship:body:radius+max(result["periapsis"]+1,apoapsis_height).
        local forecast is heat_pass_peak(result["periapsis"],sqrt(2*ship:body:mu*highest/(lowest*(lowest+highest))),
            aoa_value,inclination_value).
        set result["peak"] to forecast["peak"].
        set result["part"] to forecast["part"].
        if forecast["peak"] <= heat_config["pass"] { return result. }
        set result["periapsis"] to result["periapsis"]+0.02*ship:body:atm:height.
    }
    // Nothing inside the air is cool enough: leave the choice as it was and let the caller warn.
    set result["periapsis"] to wanted.
    return result.
}
