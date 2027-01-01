// Fixed-column POS terminal. Paint changed rows in place so shorter data
// never leaves old glyphs. A periodic repaint recovers from external prints
// or a cleared terminal, including after a quickload.
// pos_hud_rows holds the painted text, pos_hud_raw the values it came from:
// padding and trimming run only when a value changed. Fixed rows are written
// by the repaint alone, orbit rows at most twice a second.
if not (defined pos_hud_rows) {
    global pos_hud_rows is lex().
    global pos_hud_raw is lex().
    global pos_hud_last_paint is -1.
    global pos_hud_next_orbit is -1.
    global pos_hud_last_run is -1.
    global pos_hud_repaint is true.
}
local hud_now is time:seconds.
set pos_hud_last_run to hud_now.
set pos_hud_repaint to pos_hud_last_paint < 0 or hud_now < pos_hud_last_paint or
    hud_now-pos_hud_last_paint >= 5 or terminal:width <> 81 or terminal:height <> 30.
if pos_hud_repaint {
    if terminal:width <> 81 { set terminal:width to 81. }
    if terminal:height <> 30 { set terminal:height to 30. }
    set pos_hud_last_paint to hud_now.
    pos_hud_raw:clear().
    set pos_hud_next_orbit to -1.
    local hud_rule is "+------------------------------------------------------------------------------+".
    for rule_row in list(0,7,15,22,29) { pos_hud_write(rule_row,hud_rule). }
    for blank_row in list(1,4,6,9,14,17,21,24,27,28) { pos_hud_full(blank_row,""). }
    pos_hud_full(2,"                          POSEIDON OPERATING SYSTEM").
    pos_hud_full(3,"                               VERSION 1.19.5.5").
    pos_hud_full(5,"VEHICLE "+ship:shipName).
    pos_hud_full(8,"VEHICLE DATA").
    pos_hud_full(16,"ORBIT DATA").
    pos_hud_full(23,"LATEST MESSAGE").
}

local hud_phase is "--".
if defined step { set hud_phase to step. }
local hud_mass is "MASS ="+round(ship:mass)+" t".
local hud_throttle is "THROTTLE =--".
if defined throttle { set hud_throttle to "THROTTLE ="+round(throttle,2). }
local hud_atm is 70000.
if ship:body:atm:exists { set hud_atm to ship:body:atm:height. }

pos_hud_pair(11,"AIRSPEED ="+round(ship:airspeed)+" m/s","ALTITUDE ="+round(ship:altitude)+" m").
if ship:altitude >= hud_atm {
    pos_hud_pair(10,"BODY ="+ship:body:name,"DELTA-V ="+round(ship:deltav:current)+" m/s").
    pos_hud_pair(12,"STATUS ="+ship:status,hud_mass).
    pos_hud_pair(13,"STEP ="+hud_phase,"MAX THRUST ="+round(ship:maxThrust,1)+" kN").
} else {
    pos_hud_pair(10,"SURFACE SPEED ="+round(ship:groundspeed)+" m/s",
        "VERTICAL SPEED ="+round(ship:verticalspeed)+" m/s").
    if hud_phase = "TEAM" {
        local hud_route_phase is "--".
        local hud_target_vs is "--".
        local hud_energy_margin is "--".
        if defined terminal_route_debug {
            if terminal_route_debug:haskey("phase") { set hud_route_phase to terminal_route_debug["phase"]. }
            if terminal_route_debug:haskey("desired_vertical_speed") {
                set hud_target_vs to round(terminal_route_debug["desired_vertical_speed"],1)+" m/s".
            }
            if terminal_route_debug:haskey("energy_margin") {
                set hud_energy_margin to round(terminal_route_debug["energy_margin"],1)+" m".
            }
        }
        pos_hud_pair(12,"ROUTE PHASE ="+hud_route_phase,"TARGET VS ="+hud_target_vs).
        pos_hud_pair(13,"ENERGY MARGIN ="+hud_energy_margin,hud_throttle).
    } else if hud_phase:startswith("reentry_") {
        local hud_energy_error is "--".
        local hud_bank is "--".
        if defined d_e { set hud_energy_error to round(d_e*100,1)+"%". }
        if defined dap and dap:haskey("aoa") and dap["aoa"]:haskey("target_bank") {
            set hud_bank to round(dap["aoa"]["target_bank"],1)+" deg".
        }
        pos_hud_pair(12,"ENERGY ERROR ="+hud_energy_error,hud_mass).
        pos_hud_pair(13,"TARGET BANK ="+hud_bank,hud_throttle).
    } else {
        pos_hud_pair(12,"STATUS ="+ship:status,hud_mass).
        pos_hud_pair(13,"STEP ="+hud_phase,hud_throttle).
    }
}

if hud_now >= pos_hud_next_orbit {
    set pos_hud_next_orbit to hud_now+0.5.
    // kOS cannot push infinity onto the stack. Guard the suffix reads themselves.
    local hud_apoapsis is "ESCAPE".
    local hud_periapsis is "ESCAPE".
    local hud_eta_apoapsis is "ESCAPE".
    local hud_eta_periapsis is "ESCAPE".
    local hud_period is "ESCAPE".
    local hud_orbit is ship:orbit.
    if hud_orbit:eccentricity < 1 {
        set hud_apoapsis to round(ship:apoapsis)+" m".
        set hud_periapsis to round(ship:periapsis)+" m".
        set hud_eta_apoapsis to round(ship:obt:eta:apoapsis)+" s".
        set hud_eta_periapsis to round(ship:obt:eta:periapsis)+" s".
        set hud_period to round(hud_orbit:period)+" s".
    }
    pos_hud_pair(18,"APOAPSIS ="+hud_apoapsis,"PERIAPSIS ="+hud_periapsis).
    pos_hud_pair(19,"ETA APOAPSIS ="+hud_eta_apoapsis,"ETA PERIAPSIS ="+hud_eta_periapsis).
    pos_hud_pair(20,"INCLINATION ="+round(hud_orbit:inclination)+" deg","PERIOD ="+hud_period).
}
local hud_status is "--".
if defined lastest_status { set hud_status to lastest_status. }
if pos_hud_repaint or pos_hud_raw["message"] <> hud_status {
    set pos_hud_raw["message"] to hud_status.
    local hud_message is pos_hud_single_line(hud_status).
    pos_hud_full(25,hud_message).
    local hud_continued is "".
    if hud_message:length > 76 { set hud_continued to hud_message:substring(76,hud_message:length-76). }
    pos_hud_full(26,hud_continued).
}

function pos_hud_single_line {
    parameter row_text.
    return row_text:replace(char(10)," "):replace(char(13)," "):replace(char(9)," ").
}

function pos_hud_cell {
    parameter row_text, cell_width.
    local cleaned is pos_hud_single_line(row_text).
    if cleaned:length > cell_width { return cleaned:substring(0,cell_width). }
    return cleaned:padright(cell_width).
}

function pos_hud_write {
    parameter row_index, row_text.
    // A repaint clears the raw values, so every row it reaches is reprinted.
    if not pos_hud_repaint and pos_hud_rows[row_index] = row_text { return. }
    print row_text at(0,row_index).
    set pos_hud_rows[row_index] to row_text.
}

function pos_hud_full {
    parameter row_index, row_text.
    pos_hud_write(row_index,"| "+pos_hud_cell(row_text,76)+" |").
}

function pos_hud_pair {
    parameter row_index, left_text, right_text.
    if not pos_hud_repaint and pos_hud_raw[row_index] = left_text+right_text { return. }
    set pos_hud_raw[row_index] to left_text+right_text.
    pos_hud_write(row_index,"| "+pos_hud_cell(left_text,38)+"| "+pos_hud_cell(right_text,37)+"|").
}
