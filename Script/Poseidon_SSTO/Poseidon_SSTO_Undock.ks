RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").
// Poseidon_SSTO_Undock.ks
// Undock-and-depart assistant, the counterpart of Poseidon_SSTO_Docking.ks.
// Releases the docked port, backs away on RCS along the port axis to a
// stand-off distance at low relative speed, holds there, and optionally adds
// a small RCS separation burn. Main engines are never used. If Poseidon is
// already free but a vessel is close by, only the back-away runs.
set CONFIG:IPU to 2000.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/flight_log.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/undock.ks").

local undock_original_rcs is RCS.
local undock_original_sas is SAS.
local undock_original_control is ship:controlpart.
local undock_phase is "setup".
local undock_result is "cancelled".
local undock_start_requested is false.
local undock_abort_requested is false.

flight_log_begin("undock").
local undock_port is undock_find_docked_port().
local undock_mode is "docked".
local undock_other is 0.
if undock_port = 0 {
    set undock_mode to "free".
    if hastarget and target:istype("Vessel") and target:position:mag < 500 {
        set undock_other to target.
    } else if hastarget and target:istype("DockingPort") and target:ship:position:mag < 500 {
        set undock_other to target:ship.
    } else {
        set undock_other to undock_nearest_vessel(300).
    }
    set undock_port to undock_find_ready_port().
}
local undock_port_name is "none".
if undock_port <> 0 { set undock_port_name to undock_port:title. }
local undock_other_name is "none".
if undock_other <> 0 { set undock_other_name to undock_other:name. }
flight_log_event("undock_armed","mode="+undock_mode+"|port="+undock_port_name+"|nearby="+undock_other_name).

local undock_gui is pos_gui_new(440,40).
pos_gui_title(undock_gui,"UNDOCK AND DEPART").
local undock_status is undock_gui:addlabel("").
set undock_status:style:wordwrap to true.
pos_gui_label_style(undock_status,14).
local undock_detail is pos_gui_note(undock_gui,"").
local standoff_row is pos_gui_row(undock_gui,"Stand-off distance (m)",260).
local standoff_field is standoff_row["row"]:addtextfield("75").
set standoff_field:style:width to 100.
local speed_row is pos_gui_row(undock_gui,"Back-away speed (m/s, max 1)",260).
local speed_field is speed_row["row"]:addtextfield("0.5").
set speed_field:style:width to 100.
local burn_toggle is pos_gui_checkbox(undock_gui,"Separation burn at stand-off (RCS)",false).
local burn_row is pos_gui_row(undock_gui,"Separation burn (m/s, max 5)",260).
local burn_field is burn_row["row"]:addtextfield("2").
set burn_field:style:width to 100.
set burn_field:enabled to false.
set burn_toggle:ontoggle to { parameter burn_on. set burn_field:enabled to burn_on. }.
local start_text is "Undock and depart".
if undock_mode <> "docked" { set start_text to "Depart (already undocked)". }
local undock_buttons is pos_gui_buttons(undock_gui,start_text,"Abort / close").
local start_button is undock_buttons["primary"].
local abort_button is undock_buttons["secondary"].
set start_button:onclick to { set undock_start_requested to true. }.
set abort_button:onclick to { set undock_abort_requested to true. }.
undock_gui:show().

if undock_mode = "free" and undock_other = 0 {
    set undock_status:text to "No docked port and no vessel within 300 m.".
    set start_button:enabled to false.
} else if undock_port = 0 {
    set undock_status:text to "No docking port on this vessel.".
    set start_button:enabled to false.
} else {
    set undock_status:text to "Ready. Port: " + undock_port:title.
}

local standoff is 75.
local back_speed is 0.5.
local burn_dv is 0.
local away is v(0,0,0).
local hold_direction is ship:facing.
local ref_velocity is ship:velocity:orbit.
local integrated_distance is 0.
local phase_started is time:seconds.
local last_time is time:seconds.
local still_since is -1.
local burn_start_speed is 0.
local program_deadline is time:seconds+1800.

until undock_phase = "done" {
    if undock_abort_requested {
        set undock_result to "aborted_by_operator".
        if undock_phase = "setup" { set undock_result to "cancelled". }
        break.
    }
    local now is time:seconds.
    local dt is max(0,min(1,now-last_time)).
    set last_time to now.

    if undock_phase = "setup" {
        if undock_start_requested {
            set standoff to max(20,min(300,standoff_field:text:tonumber(75))).
            set back_speed to max(0.1,min(1,speed_field:text:tonumber(0.5))).
            set burn_dv to 0.
            if burn_toggle:pressed { set burn_dv to max(0,min(5,burn_field:text:tonumber(2))). }
            set standoff_field:enabled to false.
            set speed_field:enabled to false.
            set burn_field:enabled to false.
            set start_button:enabled to false.
            set ref_velocity to ship:velocity:orbit.
            set program_deadline to now+900+standoff/back_speed.
            undock_port:controlfrom().
            // SHIP:FACING follows the control part, so capture the hold attitude after
            // switching; a facing taken before it would rotate the craft to the old axes.
            set hold_direction to ship:facing.
            SAS OFF.
            RCS ON.
            lock steering to hold_direction.
            if undock_mode = "docked" {
                // Port axis points from our port toward the partner.
                set away to -undock_port:portfacing:vector:normalized.
                local method is undock_release_port(undock_port).
                flight_log_event("undock_requested","method="+method+"|standoff="+standoff+
                    "|speed="+back_speed+"|burn_dv="+burn_dv).
                if method = "" {
                    set undock_result to "undock_unsupported".
                    set undock_phase to "done".
                } else {
                    set undock_phase to "release".
                }
            } else {
                set away to (-undock_other:position):normalized.
                flight_log_event("undock_depart_free","other="+undock_other:name+"|range="+
                    round(undock_other:position:mag,1)+"|standoff="+standoff+"|speed="+back_speed+"|burn_dv="+burn_dv).
                set undock_phase to "back_off".
            }
            set phase_started to now.
        }
    } else if undock_phase = "release" {
        undock_zero_translation().
        if not undock_port_is_docked(undock_port) {
            if undock_other = 0 { set undock_other to undock_nearest_vessel(200). }
            local released_other is "none".
            if undock_other <> 0 { set released_other to undock_other:name. }
            flight_log_event("undock_released","other="+released_other+
                "|elapsed="+round(now-phase_started,2)).
            set integrated_distance to 0.
            set undock_phase to "back_off".
            set phase_started to now.
        } else if now-phase_started > 5 {
            set undock_result to "port_did_not_release".
            set undock_phase to "done".
        }
    }

    if undock_phase = "back_off" or undock_phase = "hold" or undock_phase = "separation_burn" {
        local rel_velocity is ship:velocity:orbit-ref_velocity.
        local distance is 0.
        if undock_other <> 0 and not undock_other:isdead {
            set rel_velocity to ship:velocity:orbit-undock_other:velocity:orbit.
            set distance to vdot(-undock_other:position,away).
        } else {
            // No partner vessel in range: dead-reckon from the release state.
            set integrated_distance to integrated_distance+vdot(rel_velocity,away)*dt.
            set distance to integrated_distance.
        }
        local along is vdot(rel_velocity,away).
        local desired is v(0,0,0).
        if undock_phase = "back_off" {
            local remaining is standoff-distance.
            local speed_cmd is max(0.05,min(back_speed,0.04*remaining+0.05)).
            set desired to away*speed_cmd.
            if remaining <= 1 {
                set undock_phase to "hold".
                set phase_started to now.
                set still_since to -1.
            }
        }
        if undock_phase = "hold" {
            set desired to v(0,0,0).
            if rel_velocity:mag < 0.05 {
                if still_since < 0 { set still_since to now. }
            } else { set still_since to -1. }
            if still_since >= 0 and now-still_since >= 3 {
                flight_log_event("undock_standoff_reached","distance="+round(distance,1)+
                    "|relative_speed="+round(rel_velocity:mag,3)).
                if burn_dv > 0 {
                    set undock_phase to "separation_burn".
                    set burn_start_speed to along.
                    set phase_started to now.
                    flight_log_event("undock_separation_burn","dv="+burn_dv).
                } else {
                    set undock_result to "standoff".
                    set undock_phase to "done".
                }
            }
        }
        if undock_phase = "separation_burn" {
            set desired to away*(burn_start_speed+burn_dv).
            if along >= burn_start_speed+burn_dv-0.05 {
                set undock_result to "separated".
                set undock_phase to "done".
            } else if now-phase_started > 120 {
                set undock_result to "separation_burn_timeout".
                set undock_phase to "done".
            }
        }
        if undock_phase = "done" {
            undock_zero_translation().
        } else {
            undock_apply_translation(desired-rel_velocity).
        }
        set undock_detail:text to "Distance " + round(distance,1) + " / " + round(standoff) +
            " m | rel " + round(rel_velocity:mag,2) + " m/s | along " + round(along,2) + " m/s".
        flight_log_tick("undock",undock_phase,"").
    }
    if undock_phase <> "setup" and undock_phase <> "done" and now > program_deadline {
        set undock_result to "timeout".
        set undock_phase to "done".
    }
    if undock_phase <> "setup" {
        set undock_status:text to "Phase: " + undock_phase.
    }
    wait 0.
}

undock_zero_translation().
unlock steering.
undock_original_control:controlfrom().
if undock_original_rcs { RCS ON. } else { RCS OFF. }
if undock_original_sas { SAS ON. } else { SAS OFF. }
undock_gui:dispose().
flight_log_event("undock_end","result="+undock_result+"|mode="+undock_mode).
print "Undock program ended: " + undock_result.
