RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").
// Poseidon_SSTO/Poseidon_SSTO_Aerobrake.ks
// Atmospheric pass assistant. Three modes:
//  Manual pass  - hold the AVES entry AoA schedule (or a fixed AoA) and a
//                 pilot-selected bank through one pass (original behaviour).
//  Aerocapture  - from a hyperbolic or highly eccentric arrival, modulate bank
//                 so the predicted exit apoapsis meets a pilot target, then
//                 optionally raise periapsis with the NERVs at apoapsis.
//  Campaign     - plan and fly several passes, each bounded by a maximum
//                 apoapsis drop, with time warp between them and a final
//                 periapsis raise. Periapsis is lowered/trimmed by small
//                 NERV burns at apoapsis.
// This assistant never deploys the air/wheel brakes.
set CONFIG:IPU to 2000.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/craft_Poseidon_SSTO.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/flight_log.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/heat.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/control.ks").
RUNONCEPATH("0:/Libraries/lib_navball.ks").
RUNONCEPATH("0:/Libraries/lib_math.ks").
RUNONCEPATH("0:/Libraries/lib_aerostr.ks").
RUNONCEPATH("0:/Libraries/lib_aerosim.ks").
RUNONCEPATH("0:/Libraries/lib_vacstr.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/node_executor.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/aerobrake.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/aerocapture.ks").

local aerobrake_closed_orbit is SHIP:orbit:eccentricity < 1.
if not SHIP:BODY:atm:exists {
    clearScreen.
    print "Aerobraking requires a body with an atmosphere.".
} else if SHIP:periapsis >= SHIP:BODY:atm:height and SHIP:altitude < SHIP:BODY:atm:height {
    clearScreen.
    print "Aerobraking not started: inside the atmosphere on a non-entering orbit.".
} else {
    flight_log_begin("aerobrake").
    heat_start().
    cargo_bays_close("aerobrake").
    flight_log_event("aerobrake_armed","periapsis=" + round(SHIP:periapsis,1) +
        "|apoapsis=" + round(aerobrake_closed_ap(),1) + "|atmosphere_top=" + round(SHIP:BODY:atm:height,1) +
        "|eccentricity=" + round(SHIP:orbit:eccentricity,4) + "|body=" + SHIP:BODY:name +
        "|entry_eta=" + round(aerobrake_time_to_radius(SHIP:BODY:radius+SHIP:BODY:atm:height),1)).

    // AUTO has no pilot demand to restore. CSS and OFF remain pilot modes.
    dap:setup().
    local return_mode is dap["dap_mode"].
    local return_steering is dap["str_mode"].
    local cancelled is false.
    local prediction_tracker is aerobrake_prediction_tracker().
    local prediction is lex("status","waiting").
    local atmosphere_top is SHIP:BODY:atm:height.
    local aerobrake_running is true.
    local entered_atmosphere is SHIP:altitude < atmosphere_top.
    local handoff_to_pos3 is false.
    local aerobrake_phase is "coast_to_atmosphere".
    local last_logged_aerobrake_phase is "".
    local periapsis_above_top is SHIP:periapsis >= atmosphere_top.
    if periapsis_above_top { set aerobrake_phase to "periapsis above atmosphere". }
    if entered_atmosphere {
        set aerobrake_phase to "aerobraking".
        flight_log_event("aerobrake_atmosphere_entry","altitude=" + round(SHIP:altitude,1)).
    }

    // Automatic-mode state.
    local auto_mode is "manual".
    local engaged is false.
    local engage_requested is false.
    local guidance is aerobrake_guidance_new(0).
    // 4 s Heun steps at Kerbin pressure; denser atmospheres (Eve) need finer
    // steps, with more of them per tick to keep the solve time similar.
    local auto_step is 4/max(1,sqrt(SHIP:BODY:atm:sealevelpressure)).
    local auto_options is lex("analytic_entry",true,"step",auto_step,"heun",true,
        "per_tick",ceiling(2*4/auto_step),"budget",10).
    local pass_count is 0.
    local bank_side is 1.
    local flown_side is 1.          // BANK_SIDE, or what the pilot set with the slider
    local side_pass is -1.          // the pass BANK_SIDE was chosen for
    local wanted_inclination is ship:orbit:inclination.
    local pass_target is 0.
    local final_target is 0.
    local raise_pe is 0.
    local max_drop is 0.
    local pass_pe is 0.
    local max_passes is 10.
    local warp_requested_for is -1.
    local interface_warp is lex(). // pos_warp_new state while warping to the interface
    local last_logged_solve is -1.
    local raise_failed is false.
    if entered_atmosphere {
        flight_log_aerobrake_begin("manual",1,-1,0,0,
            flight_log_aerobrake_predicted_ap(guidance,prediction),flight_log_lex_number(prediction,"periapsis",-1),0,calc_aoa()).
    }

    global aerobrake_gui is pos_gui_new(480,20).
    pos_gui_title(aerobrake_gui,"AEROBRAKING",20).

    local mode_row is pos_gui_row(aerobrake_gui,"Mode",70).
    local mode_menu is pos_gui_popup(mode_row["row"],list("Manual pass","Aerocapture","Campaign"),340).
    if not aerobrake_closed_orbit { set mode_menu:index to 1. }
    else if periapsis_above_top { set mode_menu:index to 2. }

    // Target inputs (km). Defaults are body-scaled.
    local auto_box is aerobrake_gui:addvbox().
    local default_target is aerobrake_default_capture_ap().
    if aerobrake_closed_orbit {
        set default_target to max(atmosphere_top*1.4,atmosphere_top+30000).
        if SHIP:apoapsis < default_target+10000 { set default_target to atmosphere_top+15000. }
    }
    local default_drop is max(20000,(SHIP:apoapsis-default_target)/3).
    if not aerobrake_closed_orbit { set default_drop to 100000. }
    local target_row is pos_gui_row(auto_box,"Target / final Ap (km)",260).
    local target_field is target_row["row"]:addtextfield(round(default_target/1000)+"").
    set target_field:style:width to 90.
    local raise_row is pos_gui_row(auto_box,"Pe after raise burn (km)",260).
    local raise_field is raise_row["row"]:addtextfield(round((atmosphere_top+10000)/1000)+"").
    set raise_field:style:width to 90.
    local drop_row is pos_gui_row(auto_box,"Campaign: max Ap drop / pass (km)",260).
    local drop_field is drop_row["row"]:addtextfield(round(default_drop/1000)+"").
    set drop_field:style:width to 90.
    local pass_pe_row is pos_gui_row(auto_box,"Campaign: pass Pe (km)",260).
    local pass_pe_field is pass_pe_row["row"]:addtextfield(round(aerobrake_default_pass_periapsis()/100)/10+"").
    set pass_pe_field:style:width to 90.
    local max_pass_row is pos_gui_row(auto_box,"Campaign: max passes",260).
    local max_pass_field is max_pass_row["row"]:addtextfield("10").
    set max_pass_field:style:width to 90.
    local raise_toggle is pos_gui_checkbox(auto_box,"Raise Pe at apoapsis after final exit (NERV)",true).
    local arrival_toggle is pos_gui_checkbox(auto_box,"Aerocapture: set the periapsis, brake if too hot (NERV)",true).
    pos_gui_rule(auto_box).
    local engage_button is auto_box:addbutton("Engage automatic guidance").
    set engage_button:onclick to { set engage_requested to true. }.
    global aerobrake_auto_label is pos_gui_note(auto_box,"Automatic guidance: not engaged").
    global aerobrake_campaign_label is pos_gui_note(auto_box,"").
    pos_gui_rule(aerobrake_gui).

    local data_box is aerobrake_gui:addvbox().
    global aerobrake_phase_label is data_box:addlabel().
    global aerobrake_altitude_label is data_box:addlabel().
    global aerobrake_apsis_label is data_box:addlabel().
    global aerobrake_aoa_label is data_box:addlabel().
    global aerobrake_bank_label is data_box:addlabel().
    global aerobrake_bank_slider is data_box:addhslider(0,-120,120).
    set aerobrake_bank_slider:style:width to 420.
    local schedule_toggle is pos_gui_checkbox(data_box,"Use AVES AoA schedule",true).
    local fixed_aoa_label is data_box:addlabel("Fixed AoA (schedule off):").
    local aoa_slider is data_box:addhslider(AVES["EGAOA"](SHIP:altitude),0,60).
    set aoa_slider:style:width to 420.
    local prediction_label is data_box:addlabel("Predicted final Ap: waiting").
    local prediction_note is pos_gui_note(data_box,"10 s steps | 2 s solve budget | 20 s refresh").
    local cancel_button is aerobrake_gui:addbutton("Cancel - return to POS").
    set cancel_button:style:margin:top to 6.
    set cancel_button:onclick to { set cancelled to true. }.
    aerobrake_gui:show().

    set dapthrottle to 0.
    // setup() attaches aerostr locks even if cached mode already says AoA.
    // Explicitly attach our steering/throttle rather than relying on a change.
    dap:set_aoa_auto().
    set dap["aoa"]["base_pitch"] to 0.
    set dap["aoa"]["base_pitch_override"] to false.
    flight_log_event("aerobrake_control_ready","mode=auto|steering=aoa|bank=0").
    brakes off.

    local next_readout is 0.
    until not aerobrake_running {
        // Cancellation wins over both control updates and automatic POS3 entry.
        if cancelled {
            set prediction["status"] to "cancelled".
            set aerobrake_phase to "cancelled".
            flight_log_event("aerobrake_cancelled","return_mode="+return_mode+"|mode="+auto_mode+
                "|reason=pilot_cancel|passes="+pass_count+"|phase="+aerobrake_phase+
                "|ut="+round(time:seconds,2)+"|altitude="+round(SHIP:altitude,1)+
                "|apoapsis="+round(aerobrake_closed_ap(),1)+"|periapsis="+round(SHIP:periapsis,1)+
                "|eccentricity="+round(SHIP:orbit:eccentricity,5)+"|entered_atmosphere="+entered_atmosphere).
            break.
        }
        if SHIP:altitude < atmosphere_top+20000 { deployables_fold("aerobrake"). }

        // ---- Engage automatic guidance (inputs are frozen from here on).
        if engage_requested and not engaged {
            set engage_requested to false.
            local requested_mode is "manual".
            if mode_menu:value = "Aerocapture" { set requested_mode to "capture". }
            if mode_menu:value = "Campaign" { set requested_mode to "campaign". }
            set final_target to aerobrake_field_m(target_field,default_target).
            set raise_pe to aerobrake_field_m(raise_field,atmosphere_top+10000).
            set max_drop to aerobrake_field_m(drop_field,default_drop).
            set pass_pe to aerobrake_field_m(pass_pe_field,aerobrake_default_pass_periapsis()).
            set max_passes to max(1,round(max_pass_field:text:tonumber(10))).
            local reject is "".
            if requested_mode = "manual" { set reject to "select Aerocapture or Campaign". }
            else if final_target < atmosphere_top+5000 {
                set reject to "target Ap must be at least 5 km above the atmosphere (use Landing to land)".
            } else if requested_mode = "campaign" and not aerobrake_closed_orbit {
                set reject to "campaign needs a closed orbit; use Aerocapture first".
            } else if requested_mode = "campaign" and SHIP:apoapsis <= final_target {
                set reject to "apoapsis is already at or below the final target".
            } else if requested_mode = "campaign" and (pass_pe <= 0 or pass_pe >= atmosphere_top) {
                set reject to "pass Pe must lie inside the atmosphere".
            } else if requested_mode = "capture" and periapsis_above_top and not arrival_toggle:pressed {
                set reject to "periapsis is above the atmosphere; lower it first".
            } else if requested_mode = "capture" and SHIP:apoapsis > 0 and aerobrake_closed_orbit and SHIP:apoapsis <= final_target {
                set reject to "apoapsis already below target".
            }
            if reject <> "" {
                set aerobrake_auto_label:text to "Not engaged: " + reject.
                flight_log_event("aerobrake_engage_rejected","mode="+requested_mode+"|reason="+reject+
                    "|phase="+aerobrake_phase+"|altitude="+round(SHIP:altitude,1)+
                    "|apoapsis="+round(aerobrake_closed_ap(),1)+"|periapsis="+round(SHIP:periapsis,1)+
                    "|eccentricity="+round(SHIP:orbit:eccentricity,5)).
            } else {
                set auto_mode to requested_mode.
                set engaged to true.
                if auto_mode = "campaign" { set pass_pe to aerobrake_heat_periapsis(pass_pe,SHIP:apoapsis,"engage"). }
                set mode_menu:enabled to false.
                set engage_button:enabled to false.
                set pass_target to final_target.
                if auto_mode = "campaign" {
                    set pass_target to aerobrake_pass_target(aerobrake_closed_ap(),final_target,max_drop).
                    flight_log_event("aerobrake_drop_guard","decision=engage|apoapsis="+
                        round(aerobrake_closed_ap(),1)+"|requested_target_ap="+round(final_target,1)+
                        "|max_drop="+round(max_drop,1)+"|pass_target_ap="+round(pass_target,1)+
                        "|limited="+(pass_target>final_target)).
                }
                set guidance to aerobrake_guidance_new(pass_target).
                set prediction to lex("status","waiting").
                flight_log_event("aerobrake_engaged","mode="+auto_mode+"|target_ap="+round(final_target,1)+
                    "|pass_target="+round(pass_target,1)+"|max_drop="+round(max_drop,1)+
                    "|pass_pe="+round(pass_pe,1)+"|raise_pe="+round(raise_pe,1)+
                    "|planned_passes="+aerobrake_pass_estimate(aerobrake_closed_ap(),final_target,max_drop)+
                    "|eccentricity="+round(SHIP:orbit:eccentricity,4)).
                if auto_mode = "capture" and arrival_toggle:pressed and not entered_atmosphere {
                    set aerobrake_phase to "arrival periapsis".
                    local arrival_note is aerocapture_prepare(final_target,auto_options,{
                        parameter text_now.
                        set aerobrake_auto_label:text to text_now.
                        dap:update().
                    },{ return cancelled. }).
                    if arrival_note <> "" { flight_log_event("aerocapture_as_is","reason="+arrival_note+"|periapsis="+round(ship:periapsis)). }
                    set periapsis_above_top to SHIP:periapsis >= atmosphere_top.
                    if periapsis_above_top {
                        set aerobrake_auto_label:text to "Stopped: the periapsis is above the atmosphere.".
                        flight_log_event("aerobrake_campaign_end","mode=capture|result=arrival_failed|periapsis="+round(SHIP:periapsis,1)).
                        set aerobrake_running to false.
                    }
                    set aerobrake_phase to "coast_to_atmosphere".
                }
                // A periapsis far below the pass value overshoots the per-pass
                // drop. Raise it too, but only if apoapsis comes before it.
                local too_deep is SHIP:periapsis < pass_pe-2000 and ship:orbit:eta:apoapsis < ship:orbit:eta:periapsis.
                if auto_mode = "campaign" and not entered_atmosphere and (SHIP:periapsis > pass_pe+2000 or too_deep) {
                    local setup_purpose is "campaign_lower".
                    if too_deep { set setup_purpose to "campaign_raise_deep". }
                    set aerobrake_phase to "pass periapsis burn".
                    set aerobrake_phase_label:text to "Phase: " + aerobrake_phase.
                    aerobrake_burn_and_resume(pass_pe,setup_purpose).
                    set periapsis_above_top to SHIP:periapsis >= atmosphere_top.
                    if periapsis_above_top {
                        flight_log_event("aerobrake_campaign_end","result=lowering_failed|periapsis="+round(SHIP:periapsis,1)).
                        set aerobrake_running to false.
                    }
                    set aerobrake_phase to "coast_to_atmosphere".
                }
            }
        }
        if not aerobrake_running { break. }

        local slider_bank is max(-120,min(120,aerobrake_bank_slider:value)).
        local requested_bank is slider_bank.
        if engaged {
            set flown_side to bank_side.
            if abs(slider_bank) > 0.5 { set flown_side to choose 1 if slider_bank > 0 else -1. }
            set requested_bank to flown_side*guidance["command"].
        }
        local fixed_aoa is aoa_slider:value.
        local use_schedule is schedule_toggle:pressed.
        local requested_aoa is fixed_aoa.
        if use_schedule { set requested_aoa to AVES["EGAOA"](SHIP:altitude). }
        set dap["aoa"]["target_aoa"] to requested_aoa.
        set dap["aoa"]["target_bank"] to requested_bank.
        set dapthrottle to 0.
        // Reassert this every control tick: neither the assistant nor a stale
        // action-group state may deploy the combined air/wheel brake action.
        brakes off.
        dap:update().

        // Readouts refresh at 4 Hz; the control update above runs every tick.
        if time:seconds >= next_readout {
            set next_readout to time:seconds+0.25.
            set aerobrake_phase_label:text to "Phase: " + aerobrake_phase.
            set aerobrake_altitude_label:text to "Altitude / atmosphere: " + round(SHIP:altitude) + " / " + round(atmosphere_top) + " m".
            if SHIP:orbit:eccentricity >= 1 {
                set aerobrake_apsis_label:text to "Hyperbolic | Pe: " + round(SHIP:periapsis) + " m  e=" + round(SHIP:orbit:eccentricity,3).
            } else {
                set aerobrake_apsis_label:text to "Ap / Pe: " + round(SHIP:apoapsis) + " / " + round(SHIP:periapsis) + " m".
            }
            set aerobrake_aoa_label:text to "AoA target / actual: " + round(requested_aoa,1) + " / " + round(calc_aoa(),1) + " deg".
            set fixed_aoa_label:text to "Fixed AoA (schedule off): " + round(fixed_aoa,1) + " deg".
            if engaged {
                set aerobrake_bank_label:text to "Bank (automatic): " + round(requested_bank,1) + " deg  (slider off the middle: side)".
            } else {
                set aerobrake_bank_label:text to "Bank: " + round(requested_bank,1) + " deg  (-120 to +120)".
            }
        }

        local pass_complete is false.
        if SHIP:orbit:eccentricity < 1 and SHIP:apoapsis < atmosphere_top {
            set handoff_to_pos3 to true.
            set aerobrake_running to false.
            flight_log_event("aerobrake_pos3_handoff","apoapsis=" + round(aerobrake_closed_ap(),1) +
                "|altitude=" + round(SHIP:altitude,1) + "|bank=" + round(requested_bank,1)).
        } else {
            if not entered_atmosphere and SHIP:altitude < atmosphere_top {
                set entered_atmosphere to true.
                set aerobrake_phase to "aerobraking".
                flight_log_event("aerobrake_atmosphere_entry","altitude=" + round(SHIP:altitude,1) +
                    "|bank=" + round(requested_bank,1) + "|mode=" + auto_mode + "|pass=" + (pass_count+1) +
                    "|pass_target=" + round(pass_target,1) + "|predicted_ap=" + round(guidance["predicted_ap"],1)).
                local entry_pe_target is -1.
                if auto_mode = "campaign" { set entry_pe_target to pass_pe. }
                                flight_log_aerobrake_begin(auto_mode,pass_count+1,entry_pe_target,final_target,pass_target,
                    flight_log_aerobrake_predicted_ap(guidance,prediction),flight_log_lex_number(prediction,"periapsis",-1),requested_bank,requested_aoa).
            }
            if entered_atmosphere and SHIP:altitude >= atmosphere_top and SHIP:verticalspeed > 0 {
                set pass_complete to true.
                flight_log_event("aerobrake_atmosphere_exit","apoapsis=" + round(aerobrake_closed_ap(),1) +
                    "|periapsis=" + round(SHIP:periapsis,1) + "|bank=" + round(requested_bank,1) +
                    "|eccentricity=" + round(SHIP:orbit:eccentricity,4)).
                flight_log_aerobrake_exit(auto_mode,pass_count+1,final_target,pass_target,
                    flight_log_lex_number(prediction,"apoapsis",-1),flight_log_lex_number(prediction,"periapsis",-1)).
            }
        }

        if pass_complete and not engaged {
            set aerobrake_phase to "complete".
            set aerobrake_running to false.
        } else if pass_complete {
            set pass_count to pass_count+1.
            set entered_atmosphere to false.
            local exit_ap is aerobrake_closed_ap().
            local escaped is SHIP:orbit:eccentricity >= 1 or
                SHIP:apoapsis+SHIP:BODY:radius >= SHIP:BODY:soiradius.
            local exit_bank is guidance["command"].
            local pass_tol is aerobrake_ap_tolerance(pass_target).
            flight_log_event("aerobrake_pass_result","mode="+auto_mode+"|pass="+pass_count+
                "|exit_ap="+round(exit_ap,1)+"|target_ap="+round(pass_target,1)+
                "|error="+round(exit_ap-pass_target,1)+"|tolerance="+round(pass_tol,1)+
                "|within="+(abs(exit_ap-pass_target) <= pass_tol)+"|escaped="+escaped+
                "|final_bank="+round(exit_bank,1)+"|periapsis="+round(SHIP:periapsis,1)+
                "|bank_side="+flown_side+"|inclination="+round(ship:orbit:inclination,2)).
            local finish is false.
            local result is "".
            if escaped {
                set finish to true.
                set result to "escaped".
                // Every second outward makes this burn dearer: no question asked.
                if auto_mode = "capture" and not cancelled {
                    set aerobrake_phase to "rescue burn".
                    set aerobrake_phase_label:text to "Phase: the pass did not catch, braking with the NERVs".
                    aerocapture_rescue().
                    if SHIP:orbit:eccentricity < 1 and SHIP:apoapsis+SHIP:BODY:radius < SHIP:BODY:soiradius { set result to "captured_with_engines". }
                }
            } else if auto_mode = "capture" {
                set finish to true.
                set result to choose "captured" if abs(exit_ap-pass_target) <= pass_tol else "captured_off_target".
            } else {
                local final_tol is aerobrake_ap_tolerance(final_target).
                if exit_ap <= final_target+final_tol {
                    set finish to true.
                    set result to "final_apoapsis".
                } else if pass_count >= max_passes {
                    set finish to true.
                    set result to "pass_limit".
                }
            }
            if finish {
                if result <> "escaped" and raise_toggle:pressed and SHIP:periapsis < atmosphere_top {
                    set aerobrake_phase to "periapsis raise burn".
                    set aerobrake_phase_label:text to "Phase: " + aerobrake_phase.
                    aerobrake_burn_and_resume(min(raise_pe,SHIP:apoapsis-1000),auto_mode+"_raise").
                    set raise_failed to SHIP:periapsis < atmosphere_top.
                }
                flight_log_event("aerobrake_campaign_end","mode="+auto_mode+"|result="+result+
                    "|passes="+pass_count+"|apoapsis="+round(aerobrake_closed_ap(),1)+
                    "|periapsis="+round(SHIP:periapsis,1)+"|target_ap="+round(final_target,1)).
                set aerobrake_phase to "complete (" + result + ")".
                set aerobrake_running to false.
            } else {
                // Trim periapsis when the bank had no authority left.
                local trim_step is max(1000,0.05*atmosphere_top).
                local pe_floor is aerobrake_heat_periapsis(aerobrake_default_pass_periapsis()*0.7,SHIP:apoapsis,"trim").
                local pe_ceiling is atmosphere_top-2000.
                local trimmed_pe is -1.
                local trim_reason is "none".
                // A limit may stop a trim, never turn it round: more drag must not raise the periapsis.
                if exit_ap > pass_target+pass_tol and exit_bank >= guidance["bank_max"]-5 {
                    set trim_reason to "more_drag".
                    set trimmed_pe to min(SHIP:periapsis,max(pe_floor,SHIP:periapsis-trim_step)).
                } else if exit_ap < pass_target-pass_tol and exit_bank <= 5 {
                    set trim_reason to "less_drag".
                    set trimmed_pe to max(SHIP:periapsis,min(pe_ceiling,SHIP:periapsis+trim_step)).
                }
                if trim_reason <> "none" and abs(trimmed_pe-SHIP:periapsis) <= 500 {
                    flight_log_event("aerobrake_pe_trim_held","reason="+trim_reason+"|periapsis="+round(SHIP:periapsis,1)+
                        "|floor="+round(pe_floor,1)+"|ceiling="+round(pe_ceiling,1)+
                        "|ap_error="+round(exit_ap-pass_target,1)+"|bank="+round(exit_bank,1)).
                } else if trim_reason <> "none" {
                    set aerobrake_phase to "periapsis trim burn".
                    set aerobrake_phase_label:text to "Phase: " + aerobrake_phase.
                    flight_log_event("aerobrake_pe_trim","from="+round(SHIP:periapsis,1)+"|to="+round(trimmed_pe,1)+"|reason="+trim_reason+
                        "|floor="+round(pe_floor,1)+"|ap_error="+round(exit_ap-pass_target,1)+"|bank="+round(exit_bank,1)).
                    aerobrake_burn_and_resume(trimmed_pe,"campaign_trim").
                }
                set pass_target to aerobrake_pass_target(aerobrake_closed_ap(),final_target,max_drop).
                set guidance to aerobrake_guidance_new(pass_target,120,exit_bank).
                set prediction to lex("status","waiting").
                set warp_requested_for to -1.
                set aerobrake_phase to "coast_to_atmosphere".
                flight_log_event("aerobrake_next_pass","pass="+(pass_count+1)+"|pass_target="+round(pass_target,1)+
                    "|apoapsis="+round(aerobrake_closed_ap(),1)+"|periapsis="+round(SHIP:periapsis,1)).
                flight_log_event("aerobrake_drop_guard","decision=next_pass|apoapsis="+
                    round(aerobrake_closed_ap(),1)+"|requested_target_ap="+round(final_target,1)+
                    "|max_drop="+round(max_drop,1)+"|pass_target_ap="+round(pass_target,1)+
                    "|limited="+(pass_target>final_target)).
            }
        }

        // ---- The side to bank to: once per pass, above the atmosphere.
        if aerobrake_running and engaged and side_pass <> pass_count and not entered_atmosphere and SHIP:altitude > atmosphere_top {
            set side_pass to pass_count.
            set bank_side to aerobrake_bank_side(wanted_inclination).
            flight_log_event("aerobrake_bank_side","pass="+(pass_count+1)+"|side="+bank_side+
                "|inclination="+round(ship:orbit:inclination,2)+"|wanted="+round(wanted_inclination,2)).
        }

        // ---- Time warp toward the interface (automatic modes only).
        if aerobrake_running and engaged and not entered_atmosphere and SHIP:altitude > atmosphere_top {
            local lead is aerobrake_warp_lead(120).
            if lead > 60 and warp = 0 and warp_requested_for < 0 {
                set warp_requested_for to time:seconds+lead.
                flight_log_event("aerobrake_warp","until_ut="+round(warp_requested_for,1)+"|lead_s=120").
                set interface_warp to pos_warp_new(warp_requested_for).
            }
            if lead <= 60 { set warp_requested_for to -1. }
        }
        if interface_warp:length > 0 {
            // One step per loop. A warp the pilot stops twice is not asked for again.
            local warp_result is "assistant_stopped".
            if aerobrake_running and engaged and not cancelled and SHIP:altitude > atmosphere_top {
                set warp_result to pos_warp_update(interface_warp).
            }
            if warp_result <> "warping" {
                pos_warp_release(interface_warp).
                flight_log_event("aerobrake_warp_end","reason="+warp_result+"|segments="+interface_warp["segments"]+
                    "|real_s="+round(interface_warp["real_s"],2)+"|max_rate="+round(interface_warp["max_rate"])+
                    "|late_s="+round(time:seconds-interface_warp["exit_ut"],2)).
                set interface_warp to lex().
            }
        }

        // Keep predictor work behind the real control loop, with bounded
        // integration steps per tick. Input changes invalidate a running solve.
        if aerobrake_running and not cancelled and warp = 0 {
            if engaged {
                if prediction["status"] <> "running" {
                    if prediction:haskey("outcome") {
                        aerobrake_guidance_update(guidance,prediction).
                        // Solves repeat every few ticks near exit: log at most every 5 s.
                        if time:seconds-last_logged_solve >= 5 {
                            set last_logged_solve to time:seconds.
                            flight_log_event("aerobrake_prediction","bank="+round(prediction["bank"],1)+
                                "|outcome="+prediction["outcome"]+"|ap="+round(prediction["apoapsis"],1)+
                                "|target="+round(pass_target,1)+"|next_bank="+round(guidance["command"],1)+
                                "|start="+prediction["start"]+"|steps="+prediction["steps"]).
                        }
                    }
                    set prediction to aerobrake_prediction_begin(prediction_tracker,
                        guidance["candidate"],fixed_aoa,use_schedule,KUNIVERSE:REALTIME,auto_options).
                }
                aerobrake_prediction_step(prediction).
                aerobrake_heat_report(prediction_tracker,prediction,pass_count+1).
                local shown_ap is "waiting".
                if guidance["predicted_outcome"] = "exit" or guidance["predicted_outcome"] = "no_entry" {
                    set shown_ap to round(guidance["predicted_ap"]/1000,1) + " km".
                } else if guidance["predicted_outcome"] <> "none" {
                    set shown_ap to guidance["predicted_outcome"].
                }
                set prediction_label:text to "Predicted exit Ap: " + shown_ap + "  | target " +
                    round(pass_target/1000,1) + " km".
                local sat_note is "".
                if guidance["saturated"] <> "" { set sat_note to " | SATURATED " + guidance["saturated"]. }
                set aerobrake_auto_label:text to "Automatic " + auto_mode + ": bank " +
                    round(guidance["command"],1) + " deg | solves " + guidance["solves"] + sat_note.
                set prediction_note:text to round(auto_step,1) + " s Heun steps | 10 s solve budget | continuous".
            } else {
                local prediction_due is aerobrake_prediction_due(prediction_tracker,
                    requested_bank,fixed_aoa,use_schedule,KUNIVERSE:REALTIME).
                if prediction["status"] <> "waiting" and
                    not aerobrake_prediction_matches(prediction,requested_bank,fixed_aoa,use_schedule) {
                    set prediction["status"] to "inputs changed (stale)".
                }
                if prediction_due and prediction["status"] <> "running" {
                    set prediction to aerobrake_prediction_begin(prediction_tracker,
                        requested_bank,fixed_aoa,use_schedule,KUNIVERSE:REALTIME).
                }
                aerobrake_prediction_step(prediction).
                aerobrake_heat_report(prediction_tracker,prediction,pass_count+1).
                if prediction["status"] = "complete" {
                    set prediction_label:text to "Predicted final Ap: " + round(prediction["apoapsis"]) + " m".
                } else {
                    set prediction_label:text to "Predicted final Ap: " + prediction["status"].
                }
            }
        }
        if auto_mode = "campaign" {
            set aerobrake_campaign_label:text to "Campaign: pass " + (pass_count+1) + " | est. remaining " +
                aerobrake_pass_estimate(aerobrake_closed_ap(),final_target,max_drop) + " | final " +
                round(final_target/1000) + " km".
        }
        // Bank is in the samples (bank_target). Naming the substep after it
        // logged an event on every change, most of the event file in a pass.
        if aerobrake_phase <> last_logged_aerobrake_phase {
            flight_log_event("aerobrake_phase","from="+last_logged_aerobrake_phase+
                "|to="+aerobrake_phase+"|mode="+auto_mode+"|passes="+pass_count+
                "|altitude="+round(SHIP:altitude,1)+"|apoapsis="+round(aerobrake_closed_ap(),1)+
                "|periapsis="+round(SHIP:periapsis,1)+"|eccentricity="+round(SHIP:orbit:eccentricity,5)).
            set last_logged_aerobrake_phase to aerobrake_phase.
        }
        if entered_atmosphere {
            flight_log_aerobrake_sample(auto_mode,aerobrake_phase,pass_count+1,pass_target,
                flight_log_lex_number(prediction,"apoapsis",-1),flight_log_lex_number(prediction,"periapsis",-1),prediction["status"],
                requested_bank,requested_aoa).
        }
        heat_update().
        flight_log_tick("aerobrake",aerobrake_phase,auto_mode).
        wait 0.
    }

    // Dispose callbacks as well as hiding the panel: no assistant work survives.
    set prediction["status"] to "stopped".
    // Cancel can leave the loop before its warp step ran again.
    if interface_warp:length > 0 {
        pos_warp_release(interface_warp).
        flight_log_event("aerobrake_warp_end","reason=assistant_left|segments="+interface_warp["segments"]).
        set interface_warp to lex().
    }
    aerobrake_release().
    // A failed raise burn leaves the next orbit going back into the atmosphere.
    // Controls are released; keep the window up until the pilot has seen it.
    if raise_failed and not cancelled {
        set aerobrake_phase_label:text to "<color=red><b>RAISE BURN FAILED: periapsis " +
            round(SHIP:periapsis/1000,1) + " km is still in the atmosphere.</b></color>".
        flight_log_event("aerobrake_periapsis_warning","periapsis="+round(SHIP:periapsis,1)+
            "|atmosphere_top="+round(atmosphere_top,1)).
        wait until cancelled.
    }
    aerobrake_gui:dispose().
    if handoff_to_pos3 and not cancelled {
        // Release first, then explicitly give the new program AUTO/AoA.
        // Its first DAP update must attach fresh locks (cached mode is OFF).
        set dap["dap_mode"] to "auto".
        set dap["str_mode"] to "aoa".
        runpath("0:/POS3.ks").
    } else {
        set dap["str_mode"] to return_steering.
        if return_mode = "css" { dap:set_css(). }
        // Keep the launcher selector consistent; AUTO cannot retain our targets.
        if defined main_dap_mode_menu {
            if return_mode = "css" {
                set main_dap_mode_menu:index to 1.
            } else {
                set main_dap_mode_menu:index to 2.
            }
        }
        // Fall through to the caller; POS.ks resumes its menu and DAP service.
    }
}
