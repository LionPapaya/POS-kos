@lazyglobal off.
// Descent through thin air to any flat ground (Duna). No runway and no pad: the craft
// picks a flat place where it stops.
//
// glide   Wings level. The craft flies where the wings carry it at 12 degrees or where the
//         drag is worth it, whichever is lower, so it reaches the ground level and slow.
// dip     The air has become weak: nose below the flow, to swing up from there.
// flip    Nose up to the vertical. The air across the belly does most of the braking.
// brake   Tail first on the NERVs, with closed-cycle RAPIERs for the rest, to the flat place.
// tip     After tail contact, nose down onto the gear.
//
// With a target the glide is stretched or shortened to end there: it holds a constant dynamic pressure, so the
// range left goes with one over that pressure. FD_RANGE_TABLE is the range the untargeted landings still flew.
//
// Lift areas are the flown ones of tools/lift_audit_reference.json (normal lift).

local fd_state is lex().
global fd_config is lex(
    "glide_aoa",12,"max_aoa",15,"min_aoa",-5,"aoa_rate",4,
    "brake_q",8,"scale_height",6500,"level_height",3200,"height_per_speed",8,"level_speed",250,
    "shift_fuel",true,"flip_q",1.3,"flip_vs",-25,"lowest_glide",1600,"dip_aoa",-10,"push_aoa",12,"flip_thrust",0.8,"hold_thrust",120,
    "vertical_q",1.2,"free_q",0.4,"tilt",60,
    "arrest",2,"max_sink",50,"site_speed",45,"site_span",15,"fair_slope",2,"lean_lead",4,"lean_time",3,
    "entry_periapsis",17000,"glide_range",54,"range_error",6,"most_orbits",8,
    "target_q_low",4.5,"target_q_high",10,"bank_gain",4,"max_bank",35,"flip_range",7.5,"keep_out",70,"site_radius",250,
    "target_extra",10.4,"target_along",9,"target_cross",4,"target_orbits",40,
    "contact_height",21.5,"touchdown_sink",1.6,"nerv_limit",0.94,"tip_rate",3
).

// Energy height, km: speed^2/(2 g) + altitude with g = 2.94. Range to the stop, km: flights 722, 730 and 756, which
// flew brake_q 8 with the airbrakes open and agree within 3 km.
local fd_range_table is list(list(6,2.2),list(7,2.9),list(8,3.4),list(9,6),list(10,10),list(12,18),list(15,24.3),list(20,30),list(25,36),
    list(30,43.5),list(40,57),list(50,69.5),list(60,82.5),list(80,109.5),list(100,138),list(120,168),list(140,198),
    list(160,227),list(180,257),list(200,286.5),list(220,316),list(240,342),list(260,399),list(278,555),list(400,900)).
function fd_reference_range {
    parameter energy_km.
    local row is 1.
    until energy_km <= fd_range_table[row][0] or row = fd_range_table:length-1 { set row to row+1. }
    local low is fd_range_table[row-1].
    local high is fd_range_table[row].
    return max(0,low[1]+(high[1]-low[1])*(energy_km-low[0])/(high[0]-low[0])).
}
// Dynamic pressure of the glide that ends at a place RANGE_KM away. The last 45 km of energy height fly the same way.
function fd_target_q {
    parameter energy_km, range_km.
    local tail is fd_reference_range(45).
    return max(fd_config["target_q_low"],min(fd_config["target_q_high"],
        fd_config["brake_q"]*max(1,fd_reference_range(energy_km)-tail)/max(1,range_km-tail))).
}

// Lift area per degree of angle of attack, m2.
local fd_lift_table is list(
    list(0,4.6),list(0.7,4.9),list(0.95,5.4),list(1.1,4.1),list(1.4,3.2),list(1.9,3.5),
    list(2.6,2.65),list(3.5,2.15),list(4.5,1.85),list(6,1.65),list(99,1.65)).
function fd_lift_slope {
    parameter mach.
    local row is 1.
    until mach <= fd_lift_table[row][0] { set row to row+1. }
    local low is fd_lift_table[row-1].
    local high is fd_lift_table[row].
    return low[1]+(high[1]-low[1])*(mach-low[0])/(high[0]-low[0]).
}

local function clamp { parameter value, low, high. return max(low,min(high,value)). }
local function terrain_at { parameter point. return ship:body:geopositionof(point):terrainheight. }

local function fd_event {
    parameter name, detail is "".
    flight_log_event("flat_descent_"+name,"alt="+round(ship:altitude)+"|agl="+round(alt:radar,1)+"|gs="+round(ship:groundspeed,1)+
        "|vs="+round(ship:verticalspeed,1)+"|q_kpa="+round(ship:q*101.325,2)+"|mach="+round(fd_state["mach"],2)+
        "|aoa="+round(fd_aoa(),1)+"|aoa_target="+round(fd_state["aoa"],1)+"|error="+round(steeringmanager:angleerror,1)+"|pitch="+round(90-vang(ship:up:vector,ship:facing:vector),1)+
        "|lat="+round(ship:geoposition:lat,4)+"|lng="+round(ship:geoposition:lng,4)+
        "|lf="+round(ship:liquidfuel,1)+"|ox="+round(ship:oxidizer,1)+"|mono="+round(ship:monopropellant,1)+"|mass="+round(ship:mass,2)+detail).
}
local function set_phase {
    parameter name, reason.
    set fd_state["phase"] to name.
    set fd_state["since"] to time:seconds.
    fd_event("phase","|phase="+name+"|reason="+reason).
}

// Forces along the nose, kN: the NERVs first, the RAPIERs what they cannot give. Only the
// RAPIERs have a gimbal, so whoever must turn the craft asks for a part of the force from them.
local function fd_thrust {
    parameter force, from_rapiers is 0.
    local nerv is fd_state["nerv_kn"]*fd_config["nerv_limit"].
    local rapier_share is clamp(max(min(force,from_rapiers),force-nerv)/max(1,fd_state["rapier_kn"]),0,1).
    local nerv_share is clamp((force-rapier_share*fd_state["rapier_kn"])/max(1,nerv),0,1)*fd_config["nerv_limit"].
    for engine in fd_state["nervs"] { set engine:thrustlimit to 100*nerv_share. }
    for engine in fd_state["rapiers"] { set engine:thrustlimit to 100*rapier_share. }
    set dapthrottle to choose 1 if force > 0 else 0.
    set fd_state["force"] to force.
}
local function fd_measure_engines {
    parameter pressure.
    local nerv is 0. local rapier is 0.
    // MAXTHRUSTAT leaves the limiter out. The flip sets the NERV limiters to zero: a figure that depends
    // on them then says that there are no NERVs, and FD_THRUST never opens them again.
    for engine in fd_state["nervs"] { if not engine:flameout { set nerv to nerv+engine:maxthrustat(pressure). } }
    if ship:oxidizer > 1 { for engine in fd_state["rapiers"] { set rapier to rapier+fd_state["rapier_each"]. } }
    set fd_state["nerv_kn"] to nerv.
    set fd_state["rapier_kn"] to rapier.
}

// Fuel to the back moves the centre of mass 0.5 m aft: only then can the craft raise its nose
// past 20 degrees above the air flow, and tail first it flies straighter. On the ground the
// fuel must come forward again, or the craft sits on its tail.
local function fd_move_fuel {
    parameter aft.
    fd_stop_fuel().
    for resource_name in list("LiquidFuel","Oxidizer") {
        local front is list(). local back is list().
        for tank in ship:parts {
            for content in tank:resources {
                if content:name = resource_name and content:capacity > 20 and content:enabled {
                    local ahead is vdot(tank:position,ship:facing:vector).
                    if ahead > 1 { front:add(tank). } else { back:add(tank). }
                }
            }
        }
        if front:length > 0 and back:length > 0 {
            local move is choose transferall(resource_name,front,back) if aft else transferall(resource_name,back,front).
            set move:active to true.
            fd_state["transfers"]:add(move).
        }
    }
    fd_event("fuel_shift","|aft="+aft+"|transfers="+fd_state["transfers"]:length).
}
// Part of the fuel that lies ahead of the centre of mass, against the part of the tank room there.
local function fd_front_share {
    local amount is 0. local room is 0. local front_amount is 0. local front_room is 0.
    for tank in ship:parts { for content in tank:resources {
        if (content:name = "LiquidFuel" or content:name = "Oxidizer") and content:capacity > 20 {
            set amount to amount+content:amount. set room to room+content:capacity.
            if vdot(tank:position,ship:facing:vector) > 1 { set front_amount to front_amount+content:amount. set front_room to front_room+content:capacity. }
        }
    } }
    return (front_amount/max(1,amount))/max(0.01,front_room/max(1,room)).
}
local function fd_fuel_balanced { return fd_front_share() >= 1. }
local function fd_stop_fuel {
    for move in fd_state["transfers"] { if move:active { set move:active to false. } }
    fd_state["transfers"]:clear().
}

// Nose AOA degrees above the air flow, wings level.
local function fd_glide_attitude {
    parameter aoa, bank is 0.
    local flow is ship:velocity:surface:normalized.
    local lift is vxcl(flow,ship:up:vector):normalized.
    if bank <> 0 { set lift to lift*cos(bank)+vcrs(lift,flow)*sin(bank). }
    return lookdirup(flow*cos(aoa)+lift*sin(aoa),lift*cos(aoa)-flow*sin(aoa)).
}
local function fd_aoa { return vang(ship:facing:topvector,ship:velocity:surface)-90. }
local function fd_rcs {
    parameter error, low, high.
    if error > high { rcs on. } else if error < low { rcs off. }
}

// Range, side and energy against the target. Bank to the right is positive.
local function fd_aim {
    parameter forward, speed.
    local centre is ship:body:position.
    local place is fd_state["target"]:position-centre.
    local range_km is vang(place,-centre)*constant:degtorad*ship:body:radius/1000.
    local energy_km is speed^2/5880+ship:altitude/1000.
    local direction is vxcl(ship:up:vector,fd_state["target"]:position).
    local side is arctan2(vdot(direction,vcrs(ship:up:vector,forward)),vdot(direction,forward)).
    local aim is lex("range",range_km,"energy",energy_km,"reference",fd_reference_range(energy_km),"side",side,
        "q",fd_target_q(energy_km,range_km),"bank",0).
    // Close to the flip a turn no longer helps and the wings must be level.
    if range_km > 9 and speed > 200 { set aim["bank"] to clamp(fd_config["bank_gain"]*side,-fd_config["max_bank"],fd_config["max_bank"]). }
    return aim.
}

local function fd_glide {
    parameter gravity, forward, ground_speed.
    local speed is ship:velocity:surface:mag.
    local air_q is ship:q*101.325.
    local brake_q is fd_config["brake_q"].
    local bank is 0.
    local want_brakes is ship:altitude < 45000.
    if fd_state["aimed"] {
        local aim is fd_aim(forward,speed).
        set fd_state["aim"] to aim.
        set bank to aim["bank"].
        if aim["energy"] > 45 { set brake_q to aim["q"]. }
        else {
            // The last part is short of drag, not of air: the airbrakes set the range.
            if aim["range"] > aim["reference"]+1.5 { set fd_state["stretch"] to true. }
            else if aim["range"] < aim["reference"]+0.5 { set fd_state["stretch"] to false. }
            if fd_state["stretch"] { set want_brakes to false. }
        }
    }
    local slope is fd_lift_slope(fd_state["mach"]).
    if time:seconds > fd_state["terrain_ut"] {
        set fd_state["terrain_ut"] to time:seconds+2.
        local highest is terrain_at(ship:position).
        for ahead in list(5,10,15,20,30,40) { set highest to max(highest,terrain_at(forward*ground_speed*ahead)). }
        set fd_state["ground"] to highest.
    }
    // The body curves away below: less weight to carry.
    local down is gravity-vxcl(ship:up:vector,ship:velocity:orbit):sqrmagnitude/(ship:body:radius+ship:altitude).
    local clearance is ship:altitude-fd_state["ground"].
    if air_q < 0.3 { set fd_state["aoa"] to fd_config["glide_aoa"]. }
    else {
        // Heights at which the dynamic pressure would have a wanted value.
        local carried is ship:mass*down/(slope*fd_config["glide_aoa"]).
        local highest is ship:altitude-fd_config["scale_height"]*ln(max(0.05,carried)/air_q).
        local braking is ship:altitude-fd_config["scale_height"]*ln(brake_q/air_q).
        local over_ground is fd_state["ground"]+fd_config["level_height"]+fd_config["height_per_speed"]*max(0,speed-fd_config["level_speed"]).
        local wanted is max(min(highest,max(braking,over_ground)),fd_state["ground"]+fd_config["level_height"]).
        set fd_state["target_vs"] to clamp((wanted-ship:altitude)/20,-200,20).
        local lift_accel is down+clamp(0.25*(fd_state["target_vs"]-ship:verticalspeed),-3,5).
        local aoa is ship:mass*lift_accel/(max(0.3,ground_speed/speed)*air_q*slope*cos(bank)).
        set aoa to clamp(aoa,fd_config["min_aoa"],fd_config["max_aoa"]).
        local change is fd_config["aoa_rate"]*fd_state["dt"].
        set fd_state["aoa"] to clamp(aoa,fd_state["aoa"]-change,fd_state["aoa"]+change).
    }
    set dap["vector"]["targetVector"] to fd_glide_attitude(fd_state["aoa"],bank).
    fd_rcs(vang(ship:facing:vector,dap["vector"]["targetVector"]:vector),1.5,4).
    if heat_airbrake(want_brakes) { brakes on. } else if ship:altitude < 45000 { brakes off. }
    // Elevons and wheels cannot raise the nose more than about 17 degrees above the air flow
    // (flights 708 and 710), so the glide first goes on, sinking, until the air is weak.
    if ship:altitude < 25000 and speed < 600 {
        if fd_config["shift_fuel"] and not fd_state["shifted"] and speed < 270 {
            set fd_state["shifted"] to true.
            fd_move_fuel(true).
        }
        // The stop takes 6 to 8 km from 178 m/s: flight 966 flipped at 5.7 km and had to come back 2 km.
        if fd_state["aimed"] and fd_state["shifted"] and speed < 250 and air_q < 2.6 and
            fd_state["aim"]["range"] < fd_config["flip_range"]*(speed/178)^2 { return "target_range". }
        if air_q < fd_config["flip_q"] { return "slow_enough". }
        // At the largest angle and still falling faster: from here on the glide costs height but
        // hardly any speed (flight 719: 181 to 175 m/s in the last 900 m).
        if fd_state["shifted"] and speed < 230 and fd_state["aoa"] > fd_config["max_aoa"]-0.5 and ship:verticalspeed < fd_config["flip_vs"] { return "falling". }
        if clearance < fd_config["lowest_glide"]+8*max(0,-ship:verticalspeed) and ship:verticalspeed < -5 { return "lowest_glide_height". }
    }
    return "".
}

// The flattest place near CENTRE: slope over the length of the craft, then distance.
// Not closer than KEEP_OUT to the target: something may stand there.
local function fd_pick_site {
    parameter centre, forward, radius, step, per_metre, keep_out is 0.
    local side is vcrs(ship:up:vector,forward):normalized.
    local span is fd_config["site_span"].
    local best is lex("cost",1e9).
    local steps is floor(radius/step).
    for i in range(-steps,steps+1) { for j in range(-steps,steps+1) {
        local point is centre+(forward*i+side*j)*step.
        local height is terrain_at(point).
        local along is terrain_at(point+forward*span)-terrain_at(point-forward*span).
        local across is terrain_at(point+side*span)-terrain_at(point-side*span).
        local slope is arctan2(sqrt(along*along+across*across),2*span).
        // Flat enough is flat enough: a detour costs fuel.
        local cost is max(slope,fd_config["fair_slope"])+per_metre*sqrt(i*i+j*j)*step.
        if keep_out > 0 and (point-fd_state["target"]:position):mag < keep_out { set cost to cost+100. }
        if cost < best["cost"] { set best to lex("cost",cost,"slope",slope,"place",ship:body:geopositionof(point),"height",height). }
    } }
    return best.
}

local function fd_powered {
    parameter gravity, forward, ground_speed.
    local air_q is ship:q*101.325.
    local up_ is ship:up:vector.
    local nose_up is vdot(ship:facing:vector,up_).
    local limit_accel is (fd_state["nerv_kn"]*fd_config["nerv_limit"]+fd_state["rapier_kn"])/ship:mass.
    local height is max(0,alt:radar-fd_config["contact_height"]).
    local vs is ship:verticalspeed.
    local flat is vxcl(up_,ship:velocity:surface).
    local belly is fd_state["belly"].                    // horizontal direction the belly faces, and the way it tips over

    if fd_state["phase"] = "dip" {
        // Full elevons only hold the nose 32 degrees above the air flow, even with the fuel at the
        // back (flight 712). A swing up from below the flow carries it past that.
        set dap["vector"]["targetVector"] to fd_glide_attitude(fd_config["dip_aoa"]-10).
        rcs on.
        if fd_aoa() < fd_config["dip_aoa"] or time:seconds > fd_state["since"]+5 { set_phase("flip","aoa_"+round(fd_aoa(),1)). }
        return.
    }
    if fd_state["phase"] = "flip" {
        set dap["vector"]["targetVector"] to lookdirup(up_,-belly).
        // The RAPIER gimbals join in once the nose is above the air flow. Their thrust then
        // already slows the fall.
        local push is 0.
        if fd_aoa() > fd_config["push_aoa"] { set push to fd_config["flip_thrust"]*fd_state["rapier_kn"]*clamp(1.3-vs/30,0.2,1). }
        fd_thrust(push,push).
        rcs on.
        if nose_up > 0.8 { set_phase("brake","nose_up"). }
        else if time:seconds > fd_state["since"]+20 { set_phase("brake","slow_flip"). }
        return.
    }

    // Lean back only when the air is thin enough: leaning in fast air pushes the craft down.
    local tilt_limit is fd_config["tilt"]*clamp((fd_config["vertical_q"]-air_q)/(fd_config["vertical_q"]-fd_config["free_q"]),0,1).
    // Slow, the craft needs little lean: at up to 60 degrees it chased its own velocity at 10 m/s and
    // lost its attitude (flight 722).
    set tilt_limit to min(min(tilt_limit,12+height/3),10+1.2*ground_speed).
    // Below 45 m/s the ground speed dies away with this time constant (see the lean below).
    local slowing_s is fd_config["lean_lead"]+fd_config["lean_time"].
    // First the area, once most of the speed is gone; near the ground the place itself. Both
    // close to where the craft would stop anyway: going sideways costs more than a slope of 1 degree.
    local look is 0.
    local to_target is V(0,0,0).
    if fd_state["aimed"] and fd_state["looks"] = 0 {
        set to_target to vxcl(up_,fd_state["target"]:position).
        // Too far to fly there tail first, or short of oxidizer: land here instead.
        if (ground_speed < fd_config["site_speed"] and to_target:mag > 2500) or ship:oxidizer < 350 {
            set fd_state["aimed"] to false.
            fd_event("target_dropped","|away_m="+round(to_target:mag)+"|ox="+round(ship:oxidizer)).
        } else if to_target:mag < 450 and ground_speed < fd_config["site_speed"] { set look to 1. }
    } else if fd_state["looks"] = 0 and ground_speed < fd_config["site_speed"] { set look to 1. }
    else if fd_state["looks"] = 1 and height < 220 and ground_speed < 15 { set look to 2. }
    if look > 0 {
        local ahead is slowing_s*ground_speed.
        local clock is time:seconds.
        local site is 0.
        if look = 2 { set site to fd_pick_site(forward*ahead,forward,60,15,0.05,choose fd_config["keep_out"] if fd_state["aimed"] else 0). }
        else if fd_state["aimed"] { set site to fd_pick_site(to_target,forward,fd_config["site_radius"],50,0.01,fd_config["keep_out"]). }
        else { set site to fd_pick_site(forward*ahead,forward,clamp(height,160,400),80,0.005). }
        set fd_state["site"] to site["place"].
        set fd_state["looks"] to look.
        fd_event("site","|look="+look+"|slope="+round(site["slope"],2)+"|height="+round(site["height"])+"|site_lat="+round(site["place"]:lat,4)+
            "|site_lng="+round(site["place"]:lng,4)+"|ahead_m="+round(ahead)+"|distance_m="+round(vxcl(up_,site["place"]:position):mag)+"|seconds="+round(time:seconds-clock,2)).
    }
    local wanted is V(0,0,0).
    local away is 0.
    if fd_state["looks"] > 0 {
        local offset is vxcl(up_,fd_state["site"]:position).
        set away to offset:mag.
        // Never speed up for a place farther on, and arrive standing still.
        set wanted to offset:normalized*min(min(sqrt(3*away),away/4),min(max(15,ground_speed),height/10)).
    } else if fd_state["aimed"] {
        // Keep the speed that still stops 300 m short of the target, or pick some up if the flip was early.
        set away to to_target:mag.
        set wanted to to_target:normalized*min(sqrt(4*max(0,away-300)),max(40,ground_speed)).
    }
    // Sink that the engines can still stop, a little earlier than needed.
    local sink is min(fd_config["max_sink"],fd_config["touchdown_sink"]+sqrt(2*fd_config["arrest"]*max(0,height-1.5*max(0,-vs)))).
    // The speed over the ground must be gone before the ground is there: about 4.5 m/s2 above
    // 40 m/s, then the slow end down to 1.5 m/s.
    local settle_s is 2+slowing_s*ln(max(1,min(40,ground_speed)/1.5))+max(0,ground_speed-40)/4.5.
    if away > 15 { set settle_s to max(settle_s,2+1.5*away/max(0.5,wanted:mag)). }
    local lowest_sink is fd_config["touchdown_sink"].
    if ground_speed > 3 and height < 25 { set lowest_sink to 0. }
    set sink to min(sink,max(lowest_sink,(height-15)/settle_s)).
    set fd_state["target_vs"] to -sink.
    local vertical is clamp(gravity+(-sink-vs)/1.5,(choose 0.6 if ground_speed > 15 else 0.3)*gravity,0.95*limit_accel).
    // The craft needs about 5 s to lean the other way. The speed that the present lean still takes
    // away counts as gone; without that it swung to and fro over the site (flight 724).
    local leaning is vxcl(up_,ship:facing:vector)*vertical/max(0.5,nose_up).
    local sideways is (wanted-flat-leaning*fd_config["lean_lead"])/fd_config["lean_time"].
    local most is min(vertical*tan(tilt_limit),sqrt(max(0,limit_accel^2-vertical^2))).
    if sideways:mag > most { set sideways to sideways:normalized*most. }
    local push is up_*vertical+sideways.
    set dap["vector"]["targetVector"] to lookdirup(push,-belly).
    local error is vang(ship:facing:vector,push).
    // Off its attitude the craft keeps enough thrust for the gimbals, and holds its weight while the nose is up.
    local force is push:mag*clamp((60-error)/30,0,1).
    if error > 12 and nose_up > 0.3 {
        set force to max(force,0.3*limit_accel*clamp(1-vs/15,0.1,1)).
        if vs < -sink { set force to max(force,min(0.9*limit_accel,vertical/nose_up)). }
    }
    if nose_up < 0.1 { set force to 0. }
    fd_thrust(force*ship:mass,fd_config["hold_thrust"]*clamp((error-3)/10,0,1)*clamp(air_q/0.3,0.3,1)).
    set fd_state["away"] to away.
    fd_rcs(error,0.7,2).
    if height < 400 { gear on. }
    if ship:status = "LANDED" or (height < 0.8 and vs > -0.4) { set_phase("tip","tail_contact"). }
}

local function fd_tip {
    fd_thrust(0).
    local up_ is ship:up:vector.
    // Down only: once the nose has fallen the wheels must not lift it again.
    set fd_state["pitch"] to max(0,min(fd_state["pitch"]-fd_config["tip_rate"]*fd_state["dt"],90-vang(up_,ship:facing:vector))).
    local belly is fd_state["belly"].
    set dap["vector"]["targetVector"] to lookdirup(belly*cos(fd_state["pitch"])+up_*sin(fd_state["pitch"]),up_*cos(fd_state["pitch"])-belly*sin(fd_state["pitch"])).
    rcs on.
    gear on.
    brakes on.
    if ship:velocity:surface:mag > 0.3 or vang(ship:facing:vector,up_) < 60 { set fd_state["still_since"] to time:seconds. }
    return time:seconds > fd_state["still_since"]+4 or time:seconds > fd_state["since"]+90.
}

// Gives the craft back: no transfer, no steering of ours, engine limits as they were. IN_FLIGHT leaves
// the engines lit at zero throttle and puts brakes, SAS and RCS back for a pilot who takes over.
local function fd_release {
    parameter in_flight.
    fd_stop_fuel().
    set dapthrottle to 0.
    // With the program off the engines follow the pilot's lever, wherever it was left.
    set ship:control:pilotmainthrottle to 0.
    dap:set_off().
    local before is fd_state["before"].
    set steeringmanager:rollcontrolanglerange to before["roll_range"].
    for item in before["limits"] { set item[0]:thrustlimit to item[1]. }
    if in_flight {
        set brakes to before["brakes"].
        set sas to before["sas"].
        set rcs to before["rcs"].
        if fd_state["shifted"] { hudtext("Propellant is in the rear tanks",15,2,20,yellow,false). }
    } else { rapiersoff(). nervsoff(). rcs off. }
}

// Flies from the edge of the atmosphere to a stop. Returns a lexicon with "ok" and "reason".
// CANCELLED is a delegate that turns true when the pilot takes over.
function flat_descent_fly {
    parameter cancelled, show, target_place is 0.
    local aimed is not target_place:istype("Scalar").
    local parts_before is ship:parts:length.
    set fd_state to lex("phase","glide","since",time:seconds,"aoa",fd_config["glide_aoa"],"mach",0,"target_vs",0,"dt",0.02,
        "nervs",ship:partstitledpattern("LV-N"),"rapiers",ship:partstitledpattern("R.A.P.I.E.R"),"nerv_kn",0,"rapier_kn",0,"rapier_each",0,
        "force",0,"terrain_ut",0,"ground",0,"away",0,"still_since",time:seconds,"looks",0,"pitch",90,"shifted",false,"aimed",aimed,"target",target_place,"aim",lex("range",0,"reference",0,"side",0,"q",0,"bank",0,"energy",0),"stretch",false,"transfers",list(),"last_ut",time:seconds,"next_log",0,
        "before",lex("brakes",brakes,"sas",sas,"rcs",rcs,"roll_range",steeringmanager:rollcontrolanglerange,"limits",list())).
    togglerapiermode("CLOSED").
    nervson().
    rapierson().
    for group in list("nervs","rapiers") {
        for engine in fd_state[group] {
            fd_state["before"]["limits"]:add(list(engine,engine:thrustlimit)).
            set engine:thrustlimit to 100.
        }
    }
    if not (defined dapthrottle) { global dapthrottle is 0. }
    set dapthrottle to 0.
    wait 0.1.
    set fd_state["rapier_each"] to (choose fd_state["rapiers"][0]:possiblethrustat(0) if fd_state["rapiers"]:length > 0 else 0).
    set dap["vector"]["targetVector"] to ship:facing.
    dap:setup().
    dap:set_vector_auto().
    // Pitch first in the large turns: at 100 degrees the roll loop takes the elevons for itself.
    set steeringmanager:rollcontrolanglerange to 20.
    sas off.
    rcs on.
    gear off.
    set fd_state["mach"] to addons:far:mach.
    fd_event("start","|rapier_kn_each="+round(fd_state["rapier_each"],1)+"|parts="+parts_before).
    until false {
        local now is time:seconds.
        set fd_state["dt"] to clamp(now-fd_state["last_ut"],0,0.3).
        set fd_state["last_ut"] to now.
        set fd_state["mach"] to addons:far:mach.
        fd_measure_engines(ship:body:atm:altitudepressure(ship:altitude)).
        local gravity is ship:body:mu/(ship:body:radius+ship:altitude)^2.
        local flat is vxcl(ship:up:vector,ship:velocity:surface).
        local ground_speed is flat:mag.
        // Standing still the velocity has no direction left: the belly keeps the last one.
        local forward is choose flat:normalized if ground_speed > 1 or fd_state["phase"] = "glide" else fd_state["belly"].
        if cancelled() {
            fd_release(true).
            fd_event("cancelled").
            return lex("ok",false,"reason","pilot_cancelled").
        }
        if fd_state["phase"] = "glide" {
            local done is fd_glide(gravity,forward,ground_speed).
            if done <> "" {
                set fd_state["belly"] to forward.
                set_phase("dip",done).
            }
        } else if fd_state["phase"] = "tip" {
            set fd_state["belly"] to vxcl(ship:up:vector,fd_state["belly"]):normalized.
            if fd_tip() { break. }
        } else {
            set fd_state["belly"] to vxcl(ship:up:vector,fd_state["belly"]):normalized.
            fd_powered(gravity,forward,ground_speed).
        }
        if now >= fd_state["next_log"] {
            set fd_state["next_log"] to now+(choose 0.5 if fd_state["phase"] <> "glide" else 1).
            if POS_LOG_LEVEL > 1 { fd_event("sample","|phase="+fd_state["phase"]+"|target_vs="+round(fd_state["target_vs"],1)+"|ground="+round(fd_state["ground"])+
                "|force_kn="+round(fd_state["force"])+"|thrust_kn="+round(ship:thrust)+"|nerv_kn="+round(fd_state["nerv_kn"])+"|rapier_kn="+round(fd_state["rapier_kn"])+"|away_m="+round(fd_state["away"],1)+
                (choose "|target_km="+round(fd_state["aim"]["range"],2)+"|reference_km="+round(fd_state["aim"]["reference"],2)+"|side="+round(fd_state["aim"]["side"],2)+
                    "|target_q="+round(fd_state["aim"]["q"],2)+"|bank="+round(fd_state["aim"]["bank"],1)+"|stretch="+fd_state["stretch"] if fd_state["aimed"] else "")+
                "|roll_error="+round(steeringmanager:rollerror,1)+"|rcs="+rcs+"|status="+ship:status). }
            heat_update().
            flight_log_tick("flat_descent","flat_descent",fd_state["phase"]).
            show(fd_state["phase"]+"   AGL "+round(alt:radar)+" m   GS "+round(ground_speed)+" m/s   VS "+round(ship:verticalspeed)+" m/s").
        }
        wait 0.
    }
    if fd_state["shifted"] {
        fd_move_fuel(false).
        local until_ut is time:seconds+40.
        wait until time:seconds > until_ut or fd_fuel_balanced().
        fd_stop_fuel().
        fd_event("fuel_back","|front="+round(fd_front_share(),2)).
    }
    fd_release(false).
    local lost is parts_before-ship:parts:length.
    local on_tail is vang(ship:up:vector,ship:facing:vector) < 45.
    local ok is lost <= 0 and ship:status = "LANDED" and ship:velocity:surface:mag < 0.5 and not on_tail.
    local reason is choose "landed_intact" if ok else (choose "parts_lost" if lost > 0 else (choose "still_on_tail" if on_tail else "not_at_rest")).
    if aimed { fd_event("target_miss","|metres="+round(vxcl(ship:up:vector,target_place:position):mag)+"|still_aimed="+fd_state["aimed"]). }
    fd_event("result","|ok="+ok+"|reason="+reason+"|parts_lost="+lost+"|status="+ship:status+"|ground_pitch="+round(90-vang(ship:up:vector,ship:facing:vector),1)+
        "|ground_roll="+round(90-vang(ship:up:vector,ship:facing:starvector),1)).
    return lex("ok",ok,"reason",reason).
}

// Highest apoapsis that stays clear of every moon of this body.
function flat_descent_moon_limit {
    local limit is ship:body:soiradius.
    for moon in ship:body:orbitingchildren { set limit to min(limit,moon:orbit:periapsis-moon:soiradius-50000). }
    return limit.
}

// Node that brings the apoapsis down to TARGET: at the periapsis, or in a minute when a moon
// is in the way before that. False when no burn up to 500 m/s does it, when the encounter
// comes before the burn could end, or when the periapsis would drop into the air.
// A burn at a periapsis just before the encounter must be over 30 s ahead of it.
function flat_descent_lower_node {
    parameter target_apoapsis.
    local burn_ut is time:seconds+60.
    local clear_until is ship:orbit:eta:periapsis+60.
    if ship:orbit:hasnextpatch { set clear_until to ship:orbit:nextpatcheta. }
    local encounter_ut is choose time:seconds+ship:orbit:nextpatcheta if ship:orbit:hasnextpatch else 1e30.
    if ship:orbit:eta:periapsis > 60 and ship:orbit:eta:periapsis < clear_until { set burn_ut to time:seconds+ship:orbit:eta:periapsis. }
    else if ship:orbit:hasnextpatch and clear_until < 180 { return false. }
    local trial is node(burn_ut,0,0,0).
    add trial.
    local low is -500. local high is 0.
    for step in range(0,16) {
        set trial:prograde to (low+high)/2.
        wait 0.
        if trial:orbit:eccentricity >= 1 or trial:orbit:apoapsis > target_apoapsis { set high to trial:prograde. } else { set low to trial:prograde. }
    }
    if low = -500 or trial:orbit:periapsis < ship:body:atm:height { remove trial. return false. }
    local burn_s is abs(trial:prograde)*ship:mass/max(1,ship:availablethrust).
    if burn_ut+burn_s/2+30 > encounter_ut {
        flight_log_event("flat_descent_lower_node_too_late","burn_s="+round(burn_s)+"|to_encounter_s="+round(encounter_ut-burn_ut)).
        remove trial.
        return false.
    }
    return true.
}

// Degrees from the periapsis to the end of the glide: 54 from a 10,000 km apoapsis (flight 708),
// where the craft meets the air with 1,254 m/s. Slower arrivals fly about 0.1 degrees less per m/s.
local function fd_glide_range {
    local top is ship:body:radius+ship:body:atm:height.
    local low is ship:body:radius+fd_config["entry_periapsis"].
    local half_axis is (low+ship:body:radius+ship:apoapsis)/2.
    return fd_config["glide_range"]-0.1*(1254-sqrt(ship:body:mu*(2/top-1/half_axis))).
}

// From an orbit above the air: which periapsis passage leads to the lowest, smoothest ground?
// The body turns below the orbit, so every later passage has its own landing area. The glide
// ends about glide_range degrees after the periapsis (flown from a 10,000 km apoapsis).
function flat_descent_choose {
    local centre is ship:body:position.
    local passage is time:seconds+ship:orbit:eta:periapsis.
    local lowest is positionat(ship,passage)-centre.
    local glide_range is fd_glide_range().
    local onward is velocityat(ship,passage):orbit:normalized*lowest:mag.
    local best is lex("ok",false,"cost",1e9).
    // The lower periapsis makes the way down from the apoapsis shorter: 6 minutes from 1,800 x 100 km at Duna.
    local half_axis is ship:body:radius+(ship:apoapsis+fd_config["entry_periapsis"])/2.
    local way_down is constant:pi*sqrt(half_axis^3/ship:body:mu).
    for orbit_number in range(0,fd_config["most_orbits"]) {
        // Periapsis passages before the next apoapsis cannot be used: the burn is at the apoapsis.
        if orbit_number > 0 or ship:orbit:eta:periapsis > ship:orbit:eta:apoapsis {
            local burn_ut is passage+(orbit_number-0.5)*ship:orbit:period.
            local pass_ut is burn_ut+way_down.
            local total is 0. local top is -1e9. local count is 0. local middle is 0.
            for offset in range(-6,7) {
                local along is glide_range+offset*fd_config["range_error"]/6.
                local place is ship:body:geopositionof(centre+lowest*cos(along)+onward*sin(along)).
                // The body turns on until the landing, about 550 s after the periapsis.
                local spot is latlng(place:lat,place:lng-(pass_ut+550-time:seconds)*360/ship:body:rotationperiod).
                if offset = 0 { set middle to spot. }
                set total to total+spot:terrainheight. set top to max(top,spot:terrainheight). set count to count+1.
            }
            local cost is total/count+0.5*(top-total/count)+20*orbit_number.
            if cost < best["cost"] {
                set best to lex("ok",true,"cost",cost,"orbits",orbit_number,"pass_ut",pass_ut,"burn_ut",burn_ut,
                    "lat",middle:lat,"lng",middle:lng,"mean",total/count,"top",top).
            }
        }
    }
    return best.
}

// The periapsis passage whose glide ends nearest to a place. The glide can be stretched and shortened by some
// 80 km and can turn some 20 km to the side; "ok" says whether the best passage is within that.
function flat_descent_choose_target {
    parameter goal.
    local centre is ship:body:position.
    local passage is time:seconds+ship:orbit:eta:periapsis.
    local lowest is positionat(ship,passage)-centre.
    local onward is velocityat(ship,passage):orbit:normalized*lowest:mag.
    local range_deg is fd_glide_range()+8.6+fd_config["target_extra"].
    local half_axis is ship:body:radius+(ship:apoapsis+fd_config["entry_periapsis"])/2.
    local way_down is constant:pi*sqrt(half_axis^3/ship:body:mu).
    local normal is vcrs(lowest,onward):normalized.
    local ending is (lowest*cos(range_deg)+onward*sin(range_deg)):normalized.
    local further is vcrs(normal,ending):normalized.
    if vdot(further,onward*cos(range_deg)-lowest*sin(range_deg)) < 0 { set further to -further. }
    local best is lex("ok",false,"cost",1e9).
    for orbit_number in range(0,fd_config["target_orbits"]) {
        if orbit_number > 0 or ship:orbit:eta:periapsis > ship:orbit:eta:apoapsis {
            local burn_ut is passage+(orbit_number-0.5)*ship:orbit:period.
            local pass_ut is burn_ut+way_down.
            // Where the place will be: the body turns on until the landing.
            local there is latlng(goal:lat,goal:lng+(pass_ut+610-time:seconds)*360/ship:body:rotationperiod).
            local spot is (there:position-centre):normalized.
            local cross_deg is arcsin(max(-1,min(1,vdot(spot,normal)))).
            local along_deg is arctan2(vdot(spot,further),vdot(spot,ending)).
            local cost is abs(along_deg)+4*abs(cross_deg)+0.1*orbit_number.
            if cost < best["cost"] {
                set best to lex("ok",abs(along_deg) <= fd_config["target_along"] and abs(cross_deg) <= fd_config["target_cross"],
                    "cost",cost,"orbits",orbit_number,"pass_ut",pass_ut,"burn_ut",burn_ut,"lat",goal:lat,"lng",goal:lng,
                    "mean",goal:terrainheight,"top",goal:terrainheight,"along",along_deg,"cross",cross_deg).
            }
        }
    }
    return best.
}

// Places on this body to land beside: craft on the ground, then the landing sites of POS.
function flat_descent_places {
    local places is list(lex("name","Any flat ground","place",0)).
    local others is list().
    list targets in others.
    for other in others {
        if other:body = ship:body and other:type <> "Debris" and (other:status = "LANDED" or other:status = "PRELAUNCH") {
            places:add(lex("name",other:name,"place",other:geoposition)).
        }
    }
    for site in body_profile_value("preset_sites",list()) {
        places:add(lex("name",site["name"],"place",latlng(site["lat"],site["lng"]))).
    }
    return places.
}
