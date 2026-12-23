RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").
// NERV ascent from a completed airless-body landing.  The live executive
// presents a target-orbit dialog, performs the brief closed-cycle RAPIER
// liftoff kick, and automatically executes its circularization node.
set CONFIG:IPU to 2000.
parameter target_altitude_override is "ASK".
parameter target_inclination_override is "ASK".

RUNONCEPATH("0:/Libraries/lib_math.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/control.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/flight_log.ks").
RUNONCEPATH("0:/Libraries/lib_navigation.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/vacuum_ascent_guidance.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/vacuum_ascent_support.ks").

function vacuum_ascent_run {
    parameter target_altitude_override is "ASK", target_inclination_override is "ASK".
    local thin_atmosphere is ship:body:atm:exists and body_profile_has("rocket_ascent").
    if (ship:body:atm:exists and not thin_atmosphere) or not ship:body:hassolidsurface {
        print "The ascent program needs an airless body or a thin-atmosphere body (Duna) with a solid surface.". return.
    }
    if ship:status <> "LANDED" and ship:status <> "PRELAUNCH" {
        print "Start vacuum ascent after the Poseidon has landed.". return.
    }
    if hasnode { print "Vacuum ascent requires an empty maneuver plan. Existing nodes were kept.". return. }
    local body_setup is vacuum_ascent_config_for_body().
    local ascent_config is body_setup["config"].
    local ascent_target is vacuum_ascent_target_input(ascent_config).
    if target_altitude_override <> "ASK" { set ascent_target["altitude"] to target_altitude_override:tostring:tonumber(-1). }
    if target_inclination_override <> "ASK" { set ascent_target["inclination"] to target_inclination_override:tostring:tonumber(-1). }
    if target_altitude_override <> "ASK" or target_inclination_override <> "ASK" {
        set ascent_target["heading"] to vacuum_ascent_launch_heading(ascent_target["inclination"],ship:geoposition:lat).
        set ascent_target["valid"] to ascent_target["altitude"] >= ascent_config["minimum_orbit_altitude"] and ascent_target["heading"] >= 0.
    }
    if not ascent_target["valid"] { print "Vacuum ascent target cancelled or invalid.". return. }
    local nerv_engines is ship:partstitledpattern("LV-N").
    if nerv_engines:length = 0 { print "Vacuum ascent needs active LV-N engines.". return. }
    if not(defined vacuum_ascent_active) { global vacuum_ascent_active is true. } else { set vacuum_ascent_active to true. }
    if not(defined rapier_mode) { global rapier_mode is "off". }
    flight_log_begin("vacuum_ascent").
    flight_log_set_vacuum_ascent_target(ascent_target["altitude"],ascent_target["inclination"],ascent_target["heading"]).
    local gui_ is pos_gui_new(500,20).
    pos_gui_title(gui_,"POSEIDON VACUUM ASCENT").
    local display is gui_:addlabel("Preparing Poseidon vacuum ascent").
    set display:style:wordwrap to true.
    pos_gui_label_style(display,13).
    local cancel is gui_:addbutton("Abort ascent / release controls").
    set cancel:style:margin:top to 6.
    local inclination_command is ascent_inclination_guidance(ascent_target["inclination"],ship:geoposition:lat).
    local inclination_log is lex("mode","","northbound",true,"next_sample",0).
    flight_log_inclination_observe(inclination_command,ascent_target["inclination"],ship:geoposition:lat,inclination_log).
    local mission is lex("config",ascent_config,"target_altitude",ascent_target["altitude"],"target_inclination",ascent_target["inclination"],
        "launch_heading",ascent_target["heading"],"phase","vacuum_ascent_setup","reason","preflight","phase_started",time:seconds,
        "started",time:seconds,"running",true,"cancel",false,"gui",gui_,"display",display,"next_display",0,
        "thin",body_setup["thin"],"thin_config",body_setup["thin_config"],"rapier_sustain",false,"insertion_burning",false,
        "ascent_deadline",time:seconds+ascent_config["maximum_ascent_duration"],"kick_time",-1,"site_altitude",ship:altitude,
        "engine_out",false,"nerv_lost",false,"rapier_lost",false,"engine_out_law",false,"nerv_reference",0,"rapier_reference",0,
        "next_reach_check",0,"reach_decision","","reach_stop_count",0,"throttle_cap",1,"throttle_ceiling",1,"throttle_cut",false,"last_attitude_error",0,"cap_integral",0,"cap_seconds",0,"reach_throttle",1,
        "insertion_limits",body_setup["thin_config"],"last_tick",time:seconds,"next_throttle_sample",0).
    // Flight-test hook: inert unless 0:/POS_engine_faults.txt exists. Here its
    // times count from the RAPIER liftoff kick.
    if defined engine_fault_test { unset engine_fault_test. }
    engine_fault_test_load().
    if mission["thin"] {
        flight_log_event("vacuum_ascent_thin_atmosphere","atm_height="+round(ship:body:atm:height,0)+
            "|target_altitude="+round(ascent_target["altitude"],0)+"|oxidizer="+round(vacuum_ascent_oxidizer_units(),1)+
            "|mass="+round(ship:mass,3)+"|pressure_atm="+round(ship:body:atm:altitudepressure(ship:altitude),5)).
    }
    set cancel:onclick to { set mission["cancel"] to true. }.
    gui_:show().
    rapiersoff().
    nervsoff().
    brakes on.
    sas off.
    rcs on.
    dap:setup().
    set dap["envelope"]["min_throttle"] to 0.
    set dap["vector"]["targetVector"] to ship:up:vector.
    dap:set_vector_auto().
    wait 0.
    vacuum_ascent_phase(mission,"vacuum_ascent_orient_vertical","using RCS until the minimum liftoff pitch is reached").
    until not mission["running"] {
        if mission["cancel"] { vacuum_ascent_stop(mission,false,"pilot_cancelled"). return. }
        if time:seconds > mission["ascent_deadline"] {
            vacuum_ascent_stop(mission,false,"ascent_timeout"). return.
        }
        local surface_up is ship:up:vector.
        local vertical_error is vang(surface_up,ship:facing:vector).
        vacuum_ascent_rapier_sustain_update(mission).
        engine_fault_test_tick(mission["kick_time"]).
        if mission["thin"] and vacuum_ascent_engine_out_update(mission) { return. }
        if mission["thin"] and vacuum_ascent_thrust_lost(mission) { return. }
        if mission["phase"] = "vacuum_ascent_orient_vertical" {
            set dap["vector"]["targetVector"] to surface_up.
            set dapthrottle to 0.
            local standing_pitch is 90-vertical_error.
            vacuum_ascent_tick(mission,90,vertical_error,false,0,0).
            if vacuum_ascent_liftoff_pitch_ready(standing_pitch,ascent_config["minimum_liftoff_pitch"]) {
                flight_log_event("vacuum_ascent_liftoff_attitude","required_pitch="+ascent_config["minimum_liftoff_pitch"]+
                    "|actual_pitch="+round(standing_pitch,2)+"|vertical_error="+round(vertical_error,2)).
                vacuum_ascent_phase(mission,"vacuum_ascent_nerv_spool","minimum liftoff pitch reached; spooling NERVs").
                nervson().
            }else if time:seconds-mission["phase_started"] >= ascent_config["vertical_timeout"] {
                vacuum_ascent_stop(mission,false,"minimum_liftoff_pitch_not_reached"). return.
            }
        }else if mission["phase"] = "vacuum_ascent_nerv_spool" {
            set dap["vector"]["targetVector"] to surface_up.
            set dapthrottle to 0.
            vacuum_ascent_tick(mission,90,vertical_error,false,0,0).
            if time:seconds-mission["phase_started"] >= ascent_config["nerv_spool_time"] {
                local nerv_twr is vacuum_ascent_nerv_thrust()/max(0.001,ship:mass*ship:body:mu/ship:body:radius^2).
                if nerv_twr < ascent_config["minimum_nerv_twr"] {
                    vacuum_ascent_stop(mission,false,"insufficient_nerv_twr"). return.
                }
                // Below a NERV-only liftoff TWR the closed-cycle RAPIERs carry the
                // climb out, so refuse a launch without the oxidizer for it.
                if mission["thin"] and nerv_twr < AVES["VacuumAscent"]["minimum_nerv_twr"] and
                   vacuum_ascent_oxidizer_units() < mission["thin_config"]["minimum_liftoff_oxidizer"] {
                    flight_log_event("vacuum_ascent_liftoff_refused","reason=insufficient_oxidizer|oxidizer="+
                        round(vacuum_ascent_oxidizer_units(),1)+"|nerv_twr="+round(nerv_twr,3)).
                    vacuum_ascent_stop(mission,false,"insufficient_oxidizer_for_liftoff"). return.
                }
                togglerapiermode("CLOSED").
                rapierson().
                set dapthrottle to 1.
                set mission["kick_time"] to time:seconds.
                vacuum_ascent_phase(mission,"vacuum_ascent_rapier_kick","full-throttle RAPIER liftoff kick").
                flight_log_event("vacuum_ascent_rapier_kick","duration_limit="+ascent_config["rapier_kick_duration"]+"|nerv_twr="+round(nerv_twr,3)).
            }
        }else if mission["phase"] = "vacuum_ascent_rapier_kick" {
            set dap["vector"]["targetVector"] to surface_up.
            set dapthrottle to 1.
            vacuum_ascent_tick(mission,90,vertical_error,true,0,0).
            if alt:radar >= ascent_config["liftoff_radar_altitude"] and ship:verticalspeed >= ascent_config["liftoff_vertical_speed"] {
                brakes off.
                gear off.
                if mission["thin"] {
                    set mission["rapier_sustain"] to true.
                    flight_log_event("vacuum_ascent_rapier_sustain","oxidizer="+round(vacuum_ascent_oxidizer_units(),1)+
                        "|mass="+round(ship:mass,3)).
                } else { rapiersoff(). }
                set dapthrottle to 1.
                vacuum_ascent_phase(mission,"vacuum_ascent_gear_retract","airborne; gear retracting on NERV thrust").
                flight_log_event("vacuum_ascent_liftoff","radar_altitude="+round(alt:radar,2)+"|vertical_speed="+round(ship:verticalspeed,2)).
            }else if time:seconds-mission["phase_started"] >= ascent_config["rapier_kick_duration"] {
                vacuum_ascent_stop(mission,false,"rapier_kick_did_not_liftoff"). return.
            }
        }else if mission["phase"] = "vacuum_ascent_gear_retract" {
            set dap["vector"]["targetVector"] to surface_up.
            set dapthrottle to 1.
            vacuum_ascent_tick(mission,90,vertical_error,false,0,0).
            if time:seconds-mission["phase_started"] >= ascent_config["gear_retract_time"] {
                vacuum_ascent_phase(mission,"vacuum_ascent_nerv_climb","NERV-only vertical terrain clearance").
            }
        }else if mission["phase"] = "vacuum_ascent_nerv_climb" {
            set dap["vector"]["targetVector"] to surface_up.
            set dapthrottle to 1.
            vacuum_ascent_tick(mission,90,vertical_error,false,0,0).
            if alt:radar >= ascent_config["pitch_start_clearance"] {
                vacuum_ascent_phase(mission,"vacuum_ascent_pitch_and_accelerate","pitching down on launch heading to build apoapsis").
            }
        }else if mission["phase"] = "vacuum_ascent_pitch_and_accelerate" {
            set inclination_command to ascent_inclination_guidance(mission["target_inclination"],ship:geoposition:lat,inclination_command["northbound"]).
            local current_launch_heading is inclination_command["heading"].
            flight_log_inclination_observe(inclination_command,mission["target_inclination"],ship:geoposition:lat,inclination_log).
            local surface_velocity is ship:velocity:surface.
            local lateral_velocity is surface_velocity-surface_up*vdot(surface_velocity,surface_up).
            local target_pitch is vacuum_ascent_pitch_target(alt:radar,ship:verticalspeed,lateral_velocity:mag,ship:apoapsis,mission["target_altitude"],ascent_config).
            if mission["thin"] {
                local flight_path_pitch is 90-vang(surface_up,surface_velocity).
                set target_pitch to vacuum_ascent_atmosphere_pitch(target_pitch,flight_path_pitch,ship:airspeed,
                    ship:altitude < ship:body:atm:height,mission["thin_config"]).
            }
            set mission["launch_heading"] to current_launch_heading.
            set dap["vector"]["targetVector"] to heading(current_launch_heading,target_pitch,0):vector.
            set dapthrottle to 1.
            vacuum_ascent_tick(mission,target_pitch,vang(dap["vector"]["targetVector"],ship:facing:vector),false,0,0).
            if ship:apoapsis >= mission["target_altitude"]+ascent_config["apoapsis_margin"] {
                set dapthrottle to 0.
                if mission["thin"] {
                    vacuum_ascent_phase(mission,"vacuum_ascent_atmosphere_insertion","coasting to a closed-loop insertion burn at the apoapsis").
                } else {
                    vacuum_ascent_phase(mission,"vacuum_ascent_plan_circularize","planning automatic apoapsis circularization").
                }
            }
        }else if mission["phase"] = "vacuum_ascent_atmosphere_insertion" {
            local thin_config is mission["thin_config"].
            local orbital_velocity is ship:velocity:orbit.
            local thrust_now is max(0.001,ship:availablethrust).
            if mission["engine_out_law"] { set thrust_now to max(0.001,thrust_now*mission["throttle_cap"]). }
            local burn_time is vacuum_ascent_insertion_burn_time(ship:body:radius+ship:apoapsis,ship:orbit:semimajoraxis,
                ship:body:mu,thrust_now,ship:mass).
            local apoapsis_eta is ship:orbit:eta:apoapsis.
            if apoapsis_eta > ship:orbit:period/2 { set apoapsis_eta to apoapsis_eta-ship:orbit:period. }
            local orbit_radius is ship:body:radius+ship:altitude.
            local horizontal_orbital_speed is vxcl(surface_up,orbital_velocity):mag.
            local net_down_accel is ship:body:mu/orbit_radius^2-horizontal_orbital_speed^2/orbit_radius.
            local insertion_pitch is vacuum_ascent_insertion_pitch(ship:altitude,mission["target_altitude"],
                ship:verticalspeed,net_down_accel,thrust_now/max(0.001,ship:mass),mission["insertion_limits"]).
            local burn_now is vacuum_ascent_insertion_should_burn(mission["insertion_burning"],ship:altitude,ship:verticalspeed,
                ship:apoapsis,apoapsis_eta,burn_time,mission["target_altitude"],ascent_config["minimum_orbit_altitude"],thin_config).
            if burn_now and not mission["insertion_burning"] {
                local burn_reason is "apoapsis_lead".
                if ship:apoapsis < mission["target_altitude"]-thin_config["insertion_rebuild_margin"] { set burn_reason to "apoapsis_decay". }
                flight_log_event("vacuum_ascent_insertion_burn","reason="+burn_reason+
                    "|eta_apoapsis="+round(apoapsis_eta,1)+"|burn_time="+round(burn_time,1)+"|altitude="+round(ship:altitude,1)+
                    "|apoapsis="+round(ship:apoapsis,1)+"|periapsis="+round(ship:periapsis,1)+"|engine_out="+mission["engine_out_law"]).
            } else if mission["insertion_burning"] and not burn_now {
                flight_log_event("vacuum_ascent_insertion_coast","reason=apoapsis_at_target_below_minimum_orbit"+
                    "|eta_apoapsis="+round(apoapsis_eta,1)+"|altitude="+round(ship:altitude,1)+"|vertical_speed="+round(ship:verticalspeed,2)+
                    "|apoapsis="+round(ship:apoapsis,1)+"|periapsis="+round(ship:periapsis,1)).
            }
            set mission["insertion_burning"] to burn_now.
            if mission["insertion_burning"] {
                set dap["vector"]["targetVector"] to heading(mission["launch_heading"],insertion_pitch,0):vector.
                local insertion_throttle is 1.
                if mission["engine_out_law"] {
                    local attitude_error is vang(dap["vector"]["targetVector"],ship:facing:vector).
                    local tick_seconds is min(1,time:seconds-mission["last_tick"]).
                    local cap_state is vacuum_ascent_attitude_throttle_cap(mission["throttle_cap"],mission["throttle_ceiling"],
                        attitude_error,mission["last_attitude_error"],tick_seconds,thin_config).
                    set mission["throttle_cap"] to cap_state["cap"].
                    set mission["throttle_ceiling"] to cap_state["ceiling"].
                    set mission["last_attitude_error"] to attitude_error.
                    set insertion_throttle to vacuum_ascent_attitude_throttle(mission["throttle_cap"],attitude_error,thin_config).
                    // The reach check uses the throttle actually delivered.
                    set mission["cap_integral"] to mission["cap_integral"]+insertion_throttle*tick_seconds.
                    set mission["cap_seconds"] to mission["cap_seconds"]+tick_seconds.
                    if (insertion_throttle = 0) <> mission["throttle_cut"] {
                        set mission["throttle_cut"] to insertion_throttle = 0.
                        flight_log_vacuum_ascent_engine_out("vacuum_ascent_attitude_throttle","cut="+mission["throttle_cut"]+
                            "|attitude_error="+round(attitude_error,2)+"|throttle_cap="+round(mission["throttle_cap"],3)+
                            "|altitude="+round(ship:altitude,1)).
                    }
                    flight_log_vacuum_ascent_attitude_throttle(mission,attitude_error,insertion_throttle).
                }
                set dapthrottle to insertion_throttle.
                // Never burn on toward escape: past the guard, end the burn.
                if vacuum_ascent_escape_guard_tripped(ship:apoapsis,ship:orbit:eccentricity,mission["target_altitude"],thin_config) {
                    set dapthrottle to 0.
                    flight_log_vacuum_ascent_engine_out("vacuum_ascent_escape_guard","apoapsis="+round(ship:apoapsis,1)+
                        "|periapsis="+round(ship:periapsis,1)+"|eccentricity="+round(ship:orbit:eccentricity,4)+
                        "|altitude="+round(ship:altitude,1)+"|target_altitude="+round(mission["target_altitude"],0)).
                    local guard_reason is "escape_guard_below_orbit".
                    if ship:periapsis > ship:body:atm:height { set guard_reason to "escape_guard_in_orbit". }
                    vacuum_ascent_stop(mission,false,guard_reason). return.
                }
            } else {
                set dap["vector"]["targetVector"] to orbital_velocity.
                set dapthrottle to 0.
            }
            set mission["last_tick"] to time:seconds.
            vacuum_ascent_tick(mission,insertion_pitch,vang(dap["vector"]["targetVector"],ship:facing:vector),mission["rapier_sustain"],0,apoapsis_eta).
            // Normal end: periapsis near the target. A runaway apoapsis may end
            // the burn earlier, but only with the periapsis at the minimum orbit.
            if ship:periapsis >= mission["target_altitude"]-thin_config["insertion_periapsis_tolerance"] or
               (ship:periapsis >= ascent_config["minimum_orbit_altitude"] and
                ship:apoapsis > mission["target_altitude"]+2*thin_config["insertion_apoapsis_tolerance"]) {
                set dapthrottle to 0.
                if ship:periapsis <= ship:body:atm:height {
                    vacuum_ascent_stop(mission,false,"insertion_periapsis_in_atmosphere"). return.
                }
                flight_log_event("vacuum_ascent_insertion_complete","apoapsis="+round(ship:apoapsis,1)+"|periapsis="+round(ship:periapsis,1)+
                    "|target_altitude="+round(mission["target_altitude"],0)+"|oxidizer="+round(vacuum_ascent_oxidizer_units(),1)+"|mass="+round(ship:mass,3)).
                vacuum_ascent_phase(mission,"vacuum_ascent_complete","stable orbit above the atmosphere").
                vacuum_ascent_stop(mission,true,"thin_atmosphere_orbit_achieved").
                return.
            }
        }else if mission["phase"] = "vacuum_ascent_plan_circularize" {
            set dapthrottle to 0.
            vacuum_ascent_tick(mission,0,0,false,0,0).
            local plan is vacuum_ascent_plan_circularization(mission).
            if not plan["valid"] { vacuum_ascent_stop(mission,false,plan["reason"]). return. }
            flight_log_event("vacuum_ascent_node","ut="+round(plan["node"]:time,2)+"|dv="+round(plan["dv"],2)+
                "|target_altitude="+mission["target_altitude"]+"|predicted_periapsis="+round(plan["node"]:orbit:periapsis,1)).
            if not vacuum_ascent_execute_node(mission,plan["node"]) {
                vacuum_ascent_stop(mission,false,"circularization_burn_incomplete"). return.
            }
            if abs(ship:periapsis-mission["target_altitude"]) > ascent_config["orbit_tolerance"] or
               abs(ship:apoapsis-mission["target_altitude"]) > ascent_config["orbit_tolerance"] {
                vacuum_ascent_stop(mission,false,"orbit_target_outside_tolerance"). return.
            }
            vacuum_ascent_phase(mission,"vacuum_ascent_complete","target circular orbit achieved").
            vacuum_ascent_stop(mission,true,"target_circular_orbit_achieved").
            return.
        }
        wait 0.
    }
}

vacuum_ascent_run(target_altitude_override,target_inclination_override).
