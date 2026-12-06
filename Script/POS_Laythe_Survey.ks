// Read-only global survey. Run from Laythe orbit with optional grid spacing
// in km and heading spacing in degrees. Terrain and POS runway fit only.
parameter grid_km is 8, heading_step_deg is 15.

function laythe_survey_centerline {
    parameter threshold, course_deg, strip_length.
    local start_height is threshold:terrainheight.
    if start_height < 1 { return false. }
    local end_height is get_geoposition_along_heading(threshold,course_deg,strip_length):terrainheight.
    if end_height < 1 or abs(end_height-start_height) > strip_length * tan(2.5) { return false. }
    for fraction in list(0.25,0.5,0.75) {
        local point is get_geoposition_along_heading(threshold,course_deg,strip_length * fraction).
        if point:terrainheight < 1 or abs(point:terrainheight - (start_height+(end_height-start_height)*fraction)) > 20 {
            return false.
        }
    }
    return true.
}

function laythe_survey_orientation {
    parameter center, course_deg, base_length, reference_speed.
    local threshold is get_geoposition_along_heading(center,course_deg + 180,base_length / 2).
    if not laythe_survey_centerline(threshold,course_deg,base_length) { return lex("valid",false). }
    local strip is landing_measure_strip(threshold,course_deg,base_length,80).
    local fit is landing_laythe_wheeled_fit(strip,reference_speed).
    // A flat, dry centerline may need more length for slope or local pressure.
    if not fit["valid"] and not strip["wet"] and strip["slope"] <= 2.5 and strip["roughness"] <= 12 and
       fit["approach"] <= 165 and fit["required"] > strip["length"] {
        local extended_length is ceiling(fit["required"] + 50).
        set threshold to get_geoposition_along_heading(center,course_deg + 180,extended_length / 2).
        if not laythe_survey_centerline(threshold,course_deg,extended_length) { return lex("valid",false). }
        set strip to landing_measure_strip(threshold,course_deg,extended_length,80).
        set fit to landing_laythe_wheeled_fit(strip,reference_speed).
    }
    if not fit["valid"] { return lex("valid",false). }
    return lex("valid",true,"strip",strip,"fit",fit).
}

function laythe_survey_keep_best {
    parameter previous, candidate.
    if previous:length >= 6 and candidate["score"] >= previous[5]["score"] { return previous. }
    local ranked is list().
    local inserted is false.
    for entry in previous {
        if not inserted and candidate["score"] < entry["score"] {
            ranked:add(candidate).
            set inserted to true.
        }
        ranked:add(entry).
    }
    if not inserted { ranked:add(candidate). }
    if ranked:length > 6 { ranked:remove(6). }
    return ranked.
}

function laythe_survey_run {
    parameter requested_grid_km, requested_heading_step.
    if ship:body:name <> "Laythe" {
        print "Laythe survey needs an active vessel at Laythe.".
        return.
    }
    runoncepath("0:/Libraries/lib_body_env.ks").
    runoncepath("0:/Libraries/lib_navigation.ks").
    runoncepath("0:/Libraries/lib_landing_sites.ks").

    local grid_m is max(3,min(40,requested_grid_km)) * 1000.
    local heading_count is ceiling(180 / max(5,min(45,requested_heading_step))).
    local planetary_radius is ship:body:radius.
    local latitude_count is ceiling(constant:pi * planetary_radius / grid_m).
    local reference_speed is 132.
    if defined AVES { set reference_speed to AVES["TerminalRoute"]["ApproachSpeed"]["target_speed"]. }
    local orbit_inclination is ship:orbit:inclination.
    local orbital_latitude_limit is min(orbit_inclination,180 - orbit_inclination).
    local start_longitude is ship:geoposition:lng.
    local survey_directory is "0:/POS_surveys".
    if not exists(survey_directory) { createdir(survey_directory). }
    local csv_path is survey_directory + "/Laythe_" + floor(time:seconds*1000) + ".csv".
    log "lat,lng,heading,length_m,slope_deg,roughness_m,approach_mps,required_m,orbit_latitude_gap_km,score" to csv_path.
    local ranked is list().
    local found_count is 0.
    local probed_centers is 0.
    local published is false.
    print "Laythe global survey. " + round(grid_m / 1000,1) + " km grid, " + round(180 / heading_count,1) + " deg headings.".
    print "Report: " + csv_path.

    for band_index in range(0,latitude_count) {
        if ship:body:name <> "Laythe" {
            print "Survey stopped because the vessel left Laythe.".
            return.
        }
        // Interleave bands north and south of the equator so low-inclination
        // arrivals get usable results before the polar bands finish.
        local ring_index is floor(latitude_count / 2).
        if mod(band_index,2) = 0 { set ring_index to ring_index + floor(band_index/2). }
        else { set ring_index to ring_index - ceiling(band_index/2). }
        local ring_latitude is -90 + 180 * (ring_index + 0.5) / latitude_count.
        local longitude_count is max(1,ceiling(2 * constant:pi * planetary_radius * cos(ring_latitude) / grid_m)).
        local first_site_before_band is found_count.
        for longitude_index in range(0,longitude_count) {
            local sample_longitude is navigation_longitude_delta(start_longitude + 360 * longitude_index / longitude_count).
            local center is ship:body:geopositionlatlng(ring_latitude,sample_longitude).
            set probed_centers to probed_centers + 1.
            if center:terrainheight >= 1 {
                local approach_speed is landing_approach_speed(center:terrainheight,reference_speed).
                if approach_speed <= 165 {
                    local base_length is ceiling(landing_wheeled_required_length(approach_speed,
                        body_local_gravity(center:terrainheight),0,350,0.4,1.2) + 50).
                    local winner is lex("valid",false,"score",1e12).
                    for course_index in range(0,heading_count) {
                        local course_deg is course_index * 180 / heading_count.
                        local candidate is laythe_survey_orientation(center,course_deg,base_length,reference_speed).
                        if candidate["valid"] {
                            local strip_score is landing_strip_score(candidate["strip"]).
                            if strip_score < winner["score"] {
                                set winner to candidate.
                                winner:add("score",strip_score).
                            }
                        }
                    }
                    if winner["valid"] {
                        local strip is winner["strip"].
                        local fit is winner["fit"].
                        local latitude_gap is max(0,abs(ring_latitude)-orbital_latitude_limit) *
                            planetary_radius * constant:degtorad / 1000.
                        local site_score is winner["score"] + 2 * latitude_gap.
                        local record is lex("lat",strip["start"]:lat,"lng",strip["start"]:lng,
                            "heading",strip["heading"],"length",strip["length"],"score",site_score,
                            "slope",strip["slope"],"roughness",strip["roughness"],"elevation",strip["elevation"]).
                        log round(record["lat"],6)+","+round(record["lng"],6)+","+record["heading"]+","+strip["length"]+","+
                            round(strip["slope"],2)+","+round(strip["roughness"],2)+","+round(fit["approach"],1)+","+
                            round(fit["required"])+","+round(latitude_gap,1)+","+round(site_score,2) to csv_path.
                        set ranked to laythe_survey_keep_best(ranked,record).
                        set found_count to found_count + 1.
                        if not published {
                            writejson(lex("schema",2,"sites",ranked),landing_laythe_scan_path()).
                            set published to true.
                            print "First dry strip found. It is available in POS3 as Survey1.".
                        }
                    }
                }
            }
            if mod(probed_centers,8) = 0 { wait 0. }
        }
        if found_count > first_site_before_band {
            writejson(lex("schema",2,"sites",ranked),landing_laythe_scan_path()).
        }
        if mod(band_index + 1,5) = 0 or band_index + 1 = latitude_count {
            print "Bands " + (band_index+1) + "/" + latitude_count + " | samples " + probed_centers + " | dry strips " + found_count.
        }
    }
    if found_count = 0 { print "No dry strip passed the survey. A finer grid can check gaps." . }
    else { print "Finished. POS3 will load the six best saved strips." . }
    print "CSV: " + csv_path.
}

laythe_survey_run(grid_km,heading_step_deg).
