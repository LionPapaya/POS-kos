@lazyglobal off.
// Refuelling one Poseidon from another in orbit: meeting it and moving propellant.
// The window and the sequence are in Poseidon_SSTO_Tanker.ks, docking and
// undocking in their own programs. Design: docs/design/tanker-operations.md.
RUNONCEPATH("0:/Libraries/lib_vacstr.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/maneuver_planners.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/docking_port.ks").

global tanker_resources is list("LiquidFuel","Oxidizer","MonoPropellant").
// What a tanker keeps for its own way home: the deorbit burn from 100 km takes
// about 100 LF, the rest flies a go-around; mono for the departure and the entry.
global tanker_default_keep is lex("LiquidFuel",500,"Oxidizer",0,"MonoPropellant",40).

// ---- propellant ---------------------------------------------------------------

// The entry of one propellant in a tank, as a list; empty when the tank has none
// or the pilot closed it. A closed tank feeds no engine: it is neither stock nor room.
function tanker_open_store {
    parameter tank, resource_name.
    for store in tank:resources { if store:name = resource_name and store:enabled { return list(store). } }
    return list().
}

// Amount, capacity and open tanks of one propellant on one side.
function tanker_stock {
    parameter side, resource_name.
    local total is lex("amount",0,"capacity",0,"parts",list()).
    for stock in side:resources {
        if stock:name = resource_name {
            for tank in stock:parts {
                for store in tanker_open_store(tank,resource_name) {
                    set total["amount"] to total["amount"]+store:amount.
                    set total["capacity"] to total["capacity"]+store:capacity.
                    total["parts"]:add(tank).
                }
            }
        }
    }
    return total.
}

// What a pilot typed: only an empty field stands for EMPTY_VALUE. Anything that is not
// a number from 0 up is an error, never "all" and never a default.
function tanker_read_amount {
    parameter field_text, empty_value.
    local typed is field_text:trim.
    if typed = "" { return lex("ok",true,"value",empty_value). }
    local typed_units is typed:tonumber(-1).
    return lex("ok",typed_units >= 0 and typed_units < 1e9,"value",typed_units).
}

// Units that can move: the wish (negative = all), what the giver may spare and
// what fits on the other side.
function tanker_share {
    parameter wished, available, keep, room.
    local share is max(0,min(available-keep,room)).
    if wished >= 0 { set share to min(share,wished). }
    return share.
}

// Move propellant between two halves of this vessel. WISHED and KEEP are lexicons
// by resource. SHOW(text) is called every tick and returns true to cancel.
// Returns lex("ok","text","moved",lex by resource as measured in the receiving tanks).
function tanker_transfer {
    parameter giver, receiver, wished, keep, show.
    local jobs is list().
    local moved is lex().
    for resource_name in tanker_resources {
        local from_stock is tanker_stock(giver,resource_name).
        local to_stock is tanker_stock(receiver,resource_name).
        local share is tanker_share(wished[resource_name],from_stock["amount"],keep[resource_name],to_stock["capacity"]-to_stock["amount"]).
        flight_log_event("tanker_transfer_plan","resource="+resource_name+"|wished="+round(wished[resource_name],1)+"|keep="+round(keep[resource_name],1)+
            "|giver="+round(from_stock["amount"],2)+"|receiver="+round(to_stock["amount"],2)+"|receiver_capacity="+round(to_stock["capacity"],2)+"|move="+round(share,2)).
        moved:add(resource_name,0).
        if share > 0.05 {
            // One pump per tank, by its room. kOS gives every tank of a list the same
            // amount and fails, losing propellant, once only a few have room left.
            local pumps is list().
            for tank in to_stock["parts"] {
                local store is tanker_open_store(tank,resource_name)[0].
                local tank_goal is share*(store:capacity-store:amount)/(to_stock["capacity"]-to_stock["amount"]).
                if tank_goal > 0.01 {
                    local pump is transfer(resource_name,from_stock["parts"],list(tank),tank_goal).
                    set pump:active to true.
                    pumps:add(lex("pump",pump,"goal",tank_goal)).
                }
            }
            jobs:add(lex("name",resource_name,"pumps",pumps,"goal",share,"before",to_stock["amount"],"given",from_stock["amount"])).
        }
    }
    local asked is false.
    for resource_name in tanker_resources { if wished[resource_name] <> 0 { set asked to true. } }
    local problem is choose "nothing to move: the giver is at its reserve or the receiver is full" if asked and jobs:length = 0 else "".
    local best_left is 1e30.
    local progress_ut is time:seconds.
    local next_log_ut is 0.
    local started_ut is time:seconds.
    until false {
        local left is 0.
        local progress_text is "".
        for job in jobs {
            local pumped is 0.
            for item in job["pumps"] {
                local pump is item["pump"].
                local rest is item["goal"]-pump:transferred.
                set pumped to pumped+pump:transferred.
                // kOS rounds each tank's share, so the last hundredth may never move.
                if rest > 0.01 {
                    set left to left+rest.
                    if pump:status = "Failed" { set problem to job["name"]+": "+pump:message. }
                } else if pump:active { set pump:active to false. }
            }
            set progress_text to progress_text+job["name"]+" "+round(pumped)+" / "+round(job["goal"])+"   ".
        }
        if show:call(progress_text) { set problem to "cancelled". }
        if left < best_left-0.01 { set best_left to left. set progress_ut to time:seconds. }
        else if left > 0 and time:seconds-progress_ut > 10 { set problem to "no propellant moves". }
        if time:seconds >= next_log_ut {
            set next_log_ut to time:seconds+1.
            // Plan and end are in every log; the samples between them from Medium on.
            if POS_LOG_LEVEL >= 2 { flight_log_event("tanker_transfer_progress",progress_text+"|mass="+round(ship:mass,3)). }
        }
        if left = 0 or problem <> "" { break. }
        wait 0.
    }
    for job in jobs { for item in job["pumps"] { if item["pump"]:active { set item["pump"]:active to false. } } }
    wait 0.
    local summary is "".
    for job in jobs {
        set moved[job["name"]] to tanker_stock(receiver,job["name"])["amount"]-job["before"].
        // What counts is what arrived, not what the pumps report.
        if problem = "" and moved[job["name"]] < job["goal"]-max(1,0.002*job["goal"]) {
            set problem to job["name"]+": only "+round(moved[job["name"]])+" of "+round(job["goal"])+" arrived".
        }
        set summary to summary+"|"+job["name"]+"="+round(moved[job["name"]],2)+" of "+round(job["goal"],2)+
            ",given="+round(job["given"]-tanker_stock(giver,job["name"])["amount"],2).
    }
    flight_log_event("tanker_transfer_end","problem="+problem+"|seconds="+round(time:seconds-started_ut,1)+summary).
    return lex("ok",problem = "","text",problem,"moved",moved).
}

// ---- meeting the other craft -----------------------------------------------------

// Waiting place on the other craft's own orbit, this far before or behind it.
// There the pair stays together, and an aim error does not end in its hull.
global tanker_wait_distance is 130.

// No path to the waiting place may come closer than this: two hull radii of 19 m and a margin.
global tanker_keep_out is 60.

// Closest approach of two orbits between two times: straight lines of relative motion.
function tanker_coast_clearance {
    parameter own_orbit, goal_orbit, from_ut, to_ut.
    local steps is 40.
    local closest is 1e30.
    local last_gap is omp_state(own_orbit,from_ut)[0]-omp_state(goal_orbit,from_ut)[0].
    for index in range(1,steps+1) {
        local ut is from_ut+(to_ut-from_ut)*index/steps.
        local gap is omp_state(own_orbit,ut)[0]-omp_state(goal_orbit,ut)[0].
        local along is gap-last_gap.
        local share is max(0,min(1,-vdot(last_gap,along)/max(0.000001,vdot(along,along)))).
        set closest to min(closest,(last_gap+along*share):mag).
        set last_gap to gap.
    }
    return closest.
}

// Fly to the waiting place at one of MEET_UTS: one burn at BURN_UT. Positive AHEAD_M is
// ahead. The first way that keeps clear counts; the other side of the craft is tried too.
// Returns the meeting time and the side, lex("ok",false) without a clear way.
function tanker_aim_burn {
    parameter other_craft, burn_ut, meet_uts, ahead_m, cancelled.
    local own_orbit is omp_orbit(ship:orbit).
    local goal_orbit is omp_orbit(other_craft:orbit).
    local here is omp_state(own_orbit,burn_ut).
    local start_gap is (here[0]-omp_state(goal_orbit,burn_ut)[0]):mag.
    local wanted is min(tanker_keep_out,start_gap*0.8).
    local tried is "".
    for meet_ut in meet_uts {
        for side in list(ahead_m,-ahead_m) {
            local there is tanker_wait_state(goal_orbit,meet_ut,side).
            local ways is omp_lambert(here[0],there[0],meet_ut-burn_ut,own_orbit["mu"],own_orbit["wx"]).
            local clearance is tanker_coast_clearance(omp_after(own_orbit,burn_ut,ways[0]),goal_orbit,burn_ut,meet_ut).
            set tried to tried+round(clearance)+" ".
            if clearance >= wanted {
                flight_log_event("tanker_aim","clearance="+round(clearance,1)+"|side="+side+"|flight_s="+round(meet_ut-burn_ut)+"|tried="+tried).
                return lex("ok",tanker_fly_burn(omp_burn("Aim",own_orbit,burn_ut,ways[0]),cancelled),"meet_ut",meet_ut,"side",side).
            }
        }
    }
    flight_log_event("tanker_aim","no clear way|start_m="+round(start_gap,1)+"|tried="+tried).
    set POS_NODE_LAST_REASON to "every way passes too close to "+other_craft:name.
    return lex("ok",false).
}

// The other craft's own state a moment earlier or later: a place on its orbit, with the speed that stays there.
function tanker_wait_state {
    parameter goal_orbit, ut, ahead_m.
    return omp_state(goal_orbit,ut+ahead_m/omp_state(goal_orbit,ut)[1]:mag).
}

function tanker_match_burn {
    parameter other_craft, meet_ut, ahead_m, cancelled.
    local own_orbit is omp_orbit(ship:orbit).
    return tanker_fly_burn(omp_burn("Match",own_orbit,meet_ut,
        tanker_wait_state(omp_orbit(other_craft:orbit),meet_ut,ahead_m)[1]),cancelled).
}

function tanker_fly_burn {
    parameter burn, cancelled.
    until not hasnode { remove nextnode. wait 0. }
    local n is burn["node"].
    add node(n[0],n[1],n[2],n[3]).
    wait 0.
    flight_log_event("tanker_burn","label="+burn["label"]+"|dv="+round(burn["dv"],3)+"|eta="+round(n[0]-time:seconds,1)).
    return pos_execute_node(true,{ return choose "pilot_abort" if cancelled:call() else "". }).
}

// Fly to the other craft and stop at the waiting place, within DOCKING_RANGE.
// Both craft orbit the same body. Returns "" or what went wrong.
function tanker_rendezvous {
    parameter other_craft, cancelled is { return false. }, docking_range is 300.
    if other_craft:body <> ship:body { return other_craft:name+" does not orbit "+ship:body:name+".". }
    local tries is 0.
    until false {
        local gap is other_craft:position:mag.
        local speed is (ship:velocity:orbit-other_craft:velocity:orbit):mag.
        flight_log_event("tanker_rendezvous","try="+tries+"|range="+round(gap,1)+"|speed="+round(speed,2)+"|lf="+round(ship:liquidfuel,1)).
        if gap < docking_range and speed < 3 { return "". }
        if cancelled:call() { return "cancelled". }
        if tries >= 5 { return "The craft did not get closer than "+round(gap)+" m.". }
        local meet_ut is 0.
        local ahead_m is choose tanker_wait_distance if vdot(other_craft:position,other_craft:velocity:orbit) < 0 else -tanker_wait_distance.
        if gap > 15000 or speed > 40 {
            if kuniverse:activevessel = ship { set target to other_craft. }
            wait 0.
            local plan is plan_intercept(lex("target_name",other_craft:name)).
            if not plan["ok"] { return plan["reason"]. }
            // Two burns, or three with a phasing orbit first; the last one is the meeting.
            local last_burn is plan["burns"]:length-1.
            set meet_ut to plan["burns"][last_burn]["node"][0].
            if not tanker_fly_burn(plan["burns"][0],cancelled) { return "Transfer burn: "+POS_NODE_LAST_REASON. }
            // Stop on the side this path comes from, or it leads through the other craft.
            local arrival_speed is omp_state(omp_orbit(ship:orbit),meet_ut)[1]-omp_state(omp_orbit(other_craft:orbit),meet_ut)[1].
            set ahead_m to choose -tanker_wait_distance if vdot(arrival_speed,omp_state(omp_orbit(other_craft:orbit),meet_ut)[1]) > 0 else tanker_wait_distance.
            // The burn error grows on the way: aim again within the last orbit, then once more.
            local aimed is false.
            local part_times is list(0.8,0.3).
            // After phasing the way over starts at its own planned moment.
            if last_burn > 1 { set part_times to list((meet_ut-plan["burns"][1]["node"][0])/ship:orbit:period,0.2). }
            for part_left in part_times {
                local burn_ut is max(time:seconds+omp_lead(5),meet_ut-part_left*ship:orbit:period).
                // The planned path ends at the craft itself, so one correction is a must.
                if cancelled:call() { return "cancelled". }
                if not aimed or meet_ut-burn_ut > 300 {
                    if not aimed { set meet_ut to max(meet_ut,burn_ut+120). }
                    local aim is tanker_aim_burn(other_craft,burn_ut,list(meet_ut,meet_ut+120,meet_ut-60),ahead_m,cancelled).
                    if not aim["ok"] { return "Correction burn: "+POS_NODE_LAST_REASON. }
                    set aimed to true.
                    set meet_ut to aim["meet_ut"].
                    set ahead_m to aim["side"].
                }
            }
        } else {
            local burn_ut is time:seconds+omp_lead(10).
            local flight_s is omp_clamp(gap/5,240,900).
            local aim is tanker_aim_burn(other_craft,burn_ut,list(burn_ut+flight_s,burn_ut+flight_s*1.5,burn_ut+flight_s*0.6),ahead_m,cancelled).
            if not aim["ok"] { return "Approach burn: "+POS_NODE_LAST_REASON. }
            set meet_ut to aim["meet_ut"].
            set ahead_m to aim["side"].
        }
        if not tanker_match_burn(other_craft,meet_ut,ahead_m,cancelled) { return "Match burn: "+POS_NODE_LAST_REASON. }
        set tries to tries+1.
    }
}

// RCS at the end of a tanker program. RCS that was on in an uncrewed, unattended craft
// is left over from an earlier program and would only burn monopropellant.
function tanker_end_rcs {
    parameter was_on, unattended, crew_count.
    return was_on and (crew_count > 0 or not unattended).
}
