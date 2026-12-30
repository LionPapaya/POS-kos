// Passive, one-time chart selection. Never simulate a trajectory or issue controls.
// The catalog and its PNGs are Kerbin energy/range axes only.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/entry_chart_catalog.ks").

// True only while the loaded catalog describes this body. Kerbin keeps the
// historical pages. Every other body selects nothing from that catalog.
function entry_charts_available {
    if defined body_environment_loaded { return body_is_kerbin(). }
    return ship:body:name = "Kerbin".
}

// The bank lines drawn on the charts exist for three kinds of return. The turning body lifts an eastbound flight and
// slows it over the ground, a westbound one the other way round, in proportion to the cosine of the inclination.
// Returns the suffix of the pictures: "" eastbound, "_polar", "_west".
function entry_chart_lines {
    local eastward is cos(ship:orbit:inclination).
    if eastward > 0.5 { return "". }
    if eastward < -0.35 { return "_west". }
    return "_polar".
}

// Page slot with no image and no axes. Callers must not plot on these bounds.
function entry_chart_unloaded_page {
    parameter page_number.
    return lex("number",page_number,"loaded",false,"fits",false,"image","",
        "energy_min",0,"energy_max",0,"range_min",0,"range_max",0).
}

function entry_chart_extent {
    parameter samples, energy_min, energy_max.
    local result is lex("valid",false,"range_min",999999999,"range_max",0).
    // range(1,0) counts down in kOS, it is not empty.
    if samples:length < 2 { return result. }
    // Intersect every segment with the energy band, including page boundaries
    // between the sparse prediction samples. No extrapolation past the trace.
    for sample_index in range(1,samples:length) {
        local point0 is samples[sample_index-1].
        local point1 is samples[sample_index].
        local e0 is point0["energy"]. local e1 is point1["energy"].
        local lower_energy is max(energy_min,min(e0,e1)).
        local upper_energy is min(energy_max,max(e0,e1)).
        if lower_energy <= upper_energy {
            for probe_energy in list(lower_energy,upper_energy) {
                local fraction is 0.
                if abs(e1-e0) > 0.001 { set fraction to (probe_energy-e0)/(e1-e0). }
                local probe_range is point0["range"]+fraction*(point1["range"]-point0["range"]).
                set result["range_min"] to min(result["range_min"],probe_range).
                set result["range_max"] to max(result["range_max"],probe_range).
                if abs(e1-e0) <= 0.001 {
                    set result["range_min"] to min(result["range_min"],point1["range"]).
                    set result["range_max"] to max(result["range_max"],point1["range"]).
                }
                set result["valid"] to true.
            }
        }
    }
    return result.
}

function entry_chart_choose {
    parameter choices, energy_min, energy_max, range_min, range_max.
    local selected is choices[choices:length-1].
    local best_area is 999999999999999.
    local fits is false.
    for candidate in choices {
        if candidate["energy_min"] <= energy_min and candidate["energy_max"] >= energy_max and
           candidate["range_min"] <= range_min and candidate["range_max"] >= range_max {
            local area is (candidate["energy_max"]-candidate["energy_min"])*
                (candidate["range_max"]-candidate["range_min"]).
            if area < best_area {
                set selected to candidate. set best_area to area. set fits to true.
            }
        }
    }
    local result is selected:copy.
    set result["fits"] to fits.
    return result.
}

// A return from above 170 km (eastbound 450 km: flight 1202 from 200 km followed the usual lines) is steeper and starts with more energy than those lines cover. It has its own on the first
// two charts. On charts 3 and 4 it still bounces: at 190 km of energy eight good entries were 67 to 325 km from TEAM, so
// no bank line holds and only the edge of the reach is drawn. Judged above the air, where the apoapsis is still that of the orbit, and kept from there on.
function entry_chart_from_high_orbit {
    if ship:altitude > 70000 or not(defined entry_chart_high_orbit) {
        local high_from is choose 450000 if entry_chart_lines() = "" else 170000.
        global entry_chart_high_orbit is ship:orbit:apoapsis > high_from or ship:orbit:apoapsis < 0.
    }
    return entry_chart_high_orbit.
}

function entry_chart_set_lines {
    parameter page.
    local suffix is entry_chart_lines().
    if suffix <> "_west" and page["energy_min"] >= 140000 and entry_chart_from_high_orbit() { set suffix to suffix+"_high". }
    set page["image"] to page["image"]:replace("/entry_charts/","/entry_charts"+suffix+"/").
}

// The vehicle left the chart that was chosen for this phase, or basic guidance flies without a plan to choose
// charts from: take the smallest chart that shows it and the way it still covers in this phase.
// A later converged plan replaces charts chosen without one (provisional). Returns whether a chart changed.
function entry_chart_follow {
    parameter selection, page_index, current_energy, current_range.
    if not entry_charts_available() { return false. }
    local changed is not selection["ready"].
    if changed {
        set selection["pages"] to entry_chart_select(list(),current_energy,current_range).
        set selection["ready"] to true.
        set selection["provisional"] to true.
    }
    local old_page is selection["pages"][page_index].
    if current_energy < old_page["energy_min"] { return changed. }
    local ahead is list(400000,300000,200000,120000,100000).
    local new_page is entry_chart_choose(entry_chart_catalog[page_index],
        old_page["energy_min"],max(old_page["energy_max"],current_energy),
        max(0,current_range-ahead[page_index]),current_range+10000).
    entry_chart_set_lines(new_page).
    if new_page["image"] = old_page["image"] { return changed. }
    set selection["pages"][page_index] to new_page.
    return true.
}

function entry_chart_select {
    parameter samples, current_energy, current_range.
    local selected_pages is list().
    if not entry_charts_available() {
        for page_index in range(0,5) {
            selected_pages:add(entry_chart_unloaded_page(page_index+1)).
        }
        return selected_pages.
    }
    local first_ceiling is max(300000,current_energy+10000).
    if samples:length > 0 { set first_ceiling to max(first_ceiling,samples[0]["energy"]+10000). }
    local boundaries is list(list(260000,first_ceiling),
        list(210000,260000),list(170000,210000),list(140000,170000),list(100000,140000)).
    local fallback_ranges is list(1100000,800000,600000,300000,180000).
    for page_index in range(0,5) {
        local limits is boundaries[page_index].
        local extent is entry_chart_extent(samples,limits[0],limits[1]).
        local lower_range is 0. local upper_range is fallback_ranges[page_index].
        if extent["valid"] {
            local padding is max(10000,(extent["range_max"]-extent["range_min"])*0.1).
            set lower_range to max(0,extent["range_min"]-padding).
            set upper_range to extent["range_max"]+padding.
            // A trace ending inside a page cannot describe the rest of that
            // page. Retain zero range for its unpredicted tail.
            if samples[samples:length-1]["energy"] > limits[0] { set lower_range to 0. }
        }
        if current_energy >= limits[0] and current_energy <= limits[1] {
            set lower_range to min(lower_range,max(0,current_range-10000)).
            set upper_range to max(upper_range,current_range+10000).
        }
        local chosen_page is entry_chart_choose(entry_chart_catalog[page_index],
            limits[0],limits[1],lower_range,upper_range).
        entry_chart_set_lines(chosen_page).
        selected_pages:add(chosen_page).
    }
    return selected_pages.
}
