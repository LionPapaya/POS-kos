RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").
// Poseidon_SSTO_Budget.ks
// Read-only delta-v / fuel budget page. It never commands engines, modes,
// steering, throttle or resources. Values refresh once per second.
set CONFIG:IPU to 2000.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/flight_log.ks").
RUNONCEPATH("0:/Libraries/lib_landing_sites.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/budget.ks").

flight_log_begin("budget").
local budget_closed is false.
local budget_gui is pos_gui_new(520,40).
pos_gui_title(budget_gui,"DELTA-V / FUEL BUDGET").
// Body text wraps inside the panel; section headings are muted.
function budget_line {
    parameter line_size is 13, line_muted is false.
    local line_label is budget_gui:addlabel("").
    set line_label:style:wordwrap to true.
    pos_gui_label_style(line_label,line_size,"left",line_muted).
    return line_label.
}
local mass_label is budget_line().
local fuel_label is budget_line().
pos_gui_rule(budget_gui).
local nerv_label is budget_line().
local rapier_label is budget_line().
local combined_label is budget_line().
pos_gui_rule(budget_gui).
local mission_title is budget_line(12,true).
set mission_title:text to "MISSION BUDGET".
local reserve_label is budget_line().
local spare_label is budget_line().
local note_label is budget_line(12,true).
local close_buttons is pos_gui_buttons(budget_gui,"Close - return to POS","Refresh now").
local close_button is close_buttons["primary"].
local refresh_button is close_buttons["secondary"].
local refresh_requested is false.
set refresh_button:onclick to { set refresh_requested to true. }.
set close_button:onclick to { set budget_closed to true. }.
budget_gui:show().

local first is true.
local spare_ok is true.
local next_refresh is 0.
until budget_closed {
    if time:seconds >= next_refresh or refresh_requested {
        set refresh_requested to false.
        set next_refresh to time:seconds+1.
        local b is budget_snapshot().
        local e is b["engines"].
        local reserves is b["reserves"].
        set mass_label:text to "Mass " + round(b["mass"],2) + " t | dry " + round(b["drymass"],2) +
            " t | body " + ship:body:name.
        set fuel_label:text to "Liquid fuel " + round(b["lf"]) + " u | Oxidizer " + round(b["ox"]) + " u".
        set nerv_label:text to "NERV vacuum (" + e["nerv_count"] + "x, Isp " + round(e["nerv_isp"]) +
            " s): " + round(b["nerv_dv"]) + " m/s | TWR " + round(b["nerv_twr"],2).
        local cc_source is "live".
        if not e["rapier_live"] { set cc_source to "stock, mode inactive". }
        set rapier_label:text to "RAPIER closed cycle (" + e["rapier_count"] + "x, Isp " + round(e["rapier_isp"]) +
            " s " + cc_source + "): " + round(b["rapier_dv"]) + " m/s | TWR " + round(b["rapier_twr"],2).
        set combined_label:text to "Combined (CC on all Ox, then NERV): " + round(b["combined_dv"]) + " m/s".
        set reserve_label:text to "Reserves: deorbit " + round(reserves["deorbit_dv"]) + " m/s | landing " +
            round(reserves["landing_dv"]) + " m/s + " + round(reserves["landing_lf"]) + " LF / " + round(reserves["landing_ox"]) + " Ox".
        local met is "MET".
        if not b["reserves_met"] { set met to "NOT MET". }
        set spare_label:text to "Spare NERV dv after reserves: " + round(b["spare_dv"]) + " m/s  (" + met + ")".
        if b["reserves_met"] <> spare_ok {
            set spare_ok to b["reserves_met"].
            set spare_label:style:textcolor to RGBA(0.9,0.93,0.95,1).
            if not spare_ok { set spare_label:style:textcolor to RGBA(0.94,0.66,0.63,1). }
        }
        set note_label:text to reserves["note"] + ". Estimates only.".
        if first {
            set first to false.
            flight_log_event("budget_view","mass="+round(b["mass"],3)+"|lf="+round(b["lf"],1)+"|ox="+round(b["ox"],1)+
                "|nerv_dv="+round(b["nerv_dv"],1)+"|rapier_dv="+round(b["rapier_dv"],1)+
                "|combined_dv="+round(b["combined_dv"],1)+"|spare_dv="+round(b["spare_dv"],1)+
                "|reserves_met="+b["reserves_met"]+"|rapier_isp_source="+cc_source).
        }
    }
    wait 0.2.
}
budget_gui:dispose().
