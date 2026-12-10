// Libraries/Poseidon_SSTO/budget.ks
// Read-only delta-v and propellant budget. Nothing here activates engines,
// toggles RAPIER modes or changes any control or resource state.
// Units: mass in tonnes, propellant in KSP units (5 kg/unit), dv in m/s.

global BUDGET_UNIT_MASS is 0.005.
// Stock RAPIER closed-cycle figures, used only while the engines are in
// air-breathing mode (kOS reports the active mode's ISP and thrust).
global BUDGET_RAPIER_CC_VAC_ISP is 305.
global BUDGET_RAPIER_CC_VAC_THRUST is 180.
// Stock closed-cycle mixture by units: 0.9 LF : 1.1 Ox.
global BUDGET_RAPIER_LF_SHARE is 0.45.

function budget_is_nerv {
    parameter engine.
    local title is engine:title.
    return title:contains("LV-N") or title:contains("Nerv") or title:contains("Atomic").
}

function budget_is_rapier {
    parameter engine.
    local title is engine:title.
    return title:contains("R.A.P.I.E.R") or title:contains("RAPIER").
}

// Per-mode engine summary from live engine data.
function budget_engines {
    local nerv_count is 0.
    local nerv_isp is 0.
    local nerv_thrust is 0.
    local nerv_flow is 0.
    local rapier_count is 0.
    local rapier_isp is 0.
    local rapier_thrust is 0.
    local rapier_flow is 0.
    local rapier_live is true.
    list engines in budget_engine_list.
    for engine in budget_engine_list {
        if budget_is_nerv(engine) {
            set nerv_count to nerv_count+1.
            set nerv_isp to nerv_isp+engine:vacuumisp.
            set nerv_thrust to nerv_thrust+engine:possiblethrustat(0).
            set nerv_flow to nerv_flow+engine:maxmassflow/BUDGET_UNIT_MASS.
        } else if budget_is_rapier(engine) {
            set rapier_count to rapier_count+1.
            if engine:mode = "ClosedCycle" {
                set rapier_isp to rapier_isp+engine:vacuumisp.
                set rapier_thrust to rapier_thrust+engine:possiblethrustat(0).
                set rapier_flow to rapier_flow+engine:maxmassflow/BUDGET_UNIT_MASS.
            } else {
                set rapier_live to false.
                set rapier_isp to rapier_isp+BUDGET_RAPIER_CC_VAC_ISP.
                set rapier_thrust to rapier_thrust+BUDGET_RAPIER_CC_VAC_THRUST.
                set rapier_flow to rapier_flow+BUDGET_RAPIER_CC_VAC_THRUST/
                    (BUDGET_RAPIER_CC_VAC_ISP*constant:g0)/BUDGET_UNIT_MASS.
            }
        }
    }
    if nerv_count > 0 { set nerv_isp to nerv_isp/nerv_count. }
    if rapier_count > 0 { set rapier_isp to rapier_isp/rapier_count. }
    return lex("nerv_count",nerv_count,"nerv_isp",nerv_isp,"nerv_thrust",nerv_thrust,"nerv_flow",nerv_flow,
        "rapier_count",rapier_count,"rapier_isp",rapier_isp,"rapier_thrust",rapier_thrust,
        "rapier_flow",rapier_flow,"rapier_live",rapier_live).
}

function budget_rocket_dv {
    parameter isp, m0, propellant_mass.
    if isp <= 0 or propellant_mass <= 0 or m0 <= propellant_mass { return 0. }
    return isp*constant:g0*ln(m0/(m0-propellant_mass)).
}

// Units of LF and Ox a closed-cycle burn can use together.
function budget_rapier_usable {
    parameter lf, ox.
    local lf_ratio is BUDGET_RAPIER_LF_SHARE/(1-BUDGET_RAPIER_LF_SHARE).
    local ox_used is min(ox,lf/lf_ratio).
    return lex("lf",ox_used*lf_ratio,"ox",ox_used).
}

// Mission reserves for the current body: deorbit dv and landing propellant.
function budget_reserves {
    parameter engines_info.
    local body_ is ship:body.
    local mu is body_:mu.
    local reserve_note is "".
    local deorbit_dv is 0.
    local landing_lf is 0.
    local landing_ox is 0.
    local landing_dv is 0.
    local orbiting is ship:orbit:eccentricity < 1 and ship:periapsis > 0.
    if body_:atm:exists {
        if orbiting and ship:periapsis > body_:atm:height*0.5 {
            // Lower periapsis to half the atmosphere height at apoapsis.
            local ra is ship:apoapsis+body_:radius.
            local rp_now is ship:periapsis+body_:radius.
            local rp_new is body_:atm:height*0.5+body_:radius.
            local v_now is sqrt(mu*(2/ra-2/(ra+rp_now))).
            local v_new is sqrt(mu*(2/ra-2/(ra+rp_new))).
            set deorbit_dv to max(0,v_now-v_new).
        }
        if body_:name = "Duna" and defined landing_sites_loaded {
            // Powered tail-first landing reserve (lib_landing_sites.ks).
            local est is lex("propellant_margin",1.2,"lf_mixture_fraction",0.45,"ox_mixture_fraction",0.55).
            if defined landing_model_estimates { set est to landing_model_estimates. }
            local reserve is landing_duna_reserve(engines_info["nerv_flow"],engines_info["rapier_flow"],ship:mass,est).
            set landing_lf to reserve["lf"].
            set landing_ox to reserve["ox"].
            set reserve_note to "Duna powered landing reserve (flight 556 estimate)".
        } else if body_:name = "Eve" {
            set reserve_note to "Eve: Poseidon cannot ascend again; no landing reserve shown".
        } else {
            set reserve_note to "Wheeled runway landing: no powered reserve".
        }
    } else {
        // Airless: deorbit and powered descent remove the orbital speed.
        local r_now is ship:altitude+body_:radius.
        local v_orbit is sqrt(mu/r_now).
        set landing_dv to v_orbit*1.15.
        set reserve_note to "Airless: deorbit + powered descent ~1.15 x orbital speed".
    }
    return lex("deorbit_dv",deorbit_dv,"landing_lf",landing_lf,"landing_ox",landing_ox,
        "landing_dv",landing_dv,"note",reserve_note).
}

// Complete read-only snapshot used by the budget page.
function budget_snapshot {
    local m0 is ship:mass.
    local lf is ship:liquidfuel.
    local ox is ship:oxidizer.
    local engines_info is budget_engines().
    local g_local is ship:body:mu/(ship:altitude+ship:body:radius)^2.
    // NERV alone: every unit of liquid fuel.
    local nerv_dv is budget_rocket_dv(engines_info["nerv_isp"],m0,lf*BUDGET_UNIT_MASS).
    // Closed-cycle RAPIER alone: the LF/Ox the mixture allows.
    local cc is budget_rapier_usable(lf,ox).
    local cc_mass is (cc["lf"]+cc["ox"])*BUDGET_UNIT_MASS.
    local rapier_dv is budget_rocket_dv(engines_info["rapier_isp"],m0,cc_mass).
    // Combined: closed cycle on all oxidizer, then NERVs on the remaining LF.
    local combined_dv is rapier_dv+budget_rocket_dv(engines_info["nerv_isp"],m0-cc_mass,
        (lf-cc["lf"])*BUDGET_UNIT_MASS).
    local reserves is budget_reserves(engines_info).
    // Remaining NERV dv after reserves: landing propellant held back first,
    // then the deorbit and airless-landing dv subtracted.
    local held_lf is min(lf,reserves["landing_lf"]).
    local held_ox is min(ox,reserves["landing_ox"]).
    local nerv_spare_dv is budget_rocket_dv(engines_info["nerv_isp"],m0,
        max(0,lf-held_lf)*BUDGET_UNIT_MASS).
    local spare_dv is nerv_spare_dv-reserves["deorbit_dv"]-reserves["landing_dv"].
    local reserves_met is spare_dv >= 0 and lf >= reserves["landing_lf"] and ox >= reserves["landing_ox"].
    return lex("mass",m0,"drymass",ship:drymass,"lf",lf,"ox",ox,"engines",engines_info,
        "nerv_dv",nerv_dv,"rapier_dv",rapier_dv,"combined_dv",combined_dv,
        "nerv_twr",engines_info["nerv_thrust"]/max(0.001,m0*g_local),
        "rapier_twr",engines_info["rapier_thrust"]/max(0.001,m0*g_local),
        "reserves",reserves,"spare_dv",spare_dv,"reserves_met",reserves_met,"held_ox",held_ox).
}
