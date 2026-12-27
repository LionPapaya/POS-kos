// Libraries/lib_navigation.ks
// Purpose: navigation helpers for geopositions, HAC creation, TEAM interface and approach calculations.
// - Spherical trig helpers for building approach waypoints and HAC entries.
// - Functions here are used by the entry guidance and team guidance code.
// Notes: comments only.
// Degrees wrapped to -180..180. One rounding instead of a loop: this runs
// several times per terrain station and per distance.
function navigation_longitude_delta {
    parameter delta_deg.
    if abs(delta_deg) > 180 { return delta_deg-360*round(delta_deg/360). }
    return delta_deg.
}

// kOS trigonometry consumes and returns degrees. Convert only the physical
// arc length/radius ratio, which is measured in radians.
function get_geoposition_along_heading {
    parameter starting_LATLNG, vec_heading, distance.
    local angular_deg is distance / ship:body:RADIUS * constant:radtodeg.
    local start_lat is starting_LATLNG:lat.
    local start_sin is sin(start_lat).
    local distance_cos is cos(angular_deg).
    local across_sin is sin(angular_deg)*cos(start_lat).
    local new_lat is arcsin(max(-1,min(1,start_sin*distance_cos+across_sin*cos(vec_heading)))).
    return latlng(new_lat,navigation_longitude_delta(starting_LATLNG:lng+
        arctan2(sin(vec_heading)*across_sin,distance_cos-start_sin*sin(new_lat)))).
}

// Function to calculate geoposition on a circular heading
function get_geoposition_on_circle {
    declare parameter center_LATLNG, radius,circle_direction, circle_heading.


     if circle_heading > 360 {
        set circle_heading  to circle_heading  - 360.
    } 
    if circle_heading  < 0 {
        set circle_heading  to circle_heading  + 360.
    }
    if circle_direction = "clockwise" {
        set circle_heading  to circle_heading  - 90.
    } else {
        set circle_heading  to circle_heading  + 90.
    }
    return get_geoposition_along_heading(center_LATLNG, circle_heading, radius).
}

function calcdistance {
    parameter geopos1, geopos2.
    return calcdistance_m(geopos1,geopos2)/1000.
}

// Haversine. The half-angle sine is squared, so a longitude difference across
// the antimeridian needs no wrap.
function calcdistance_m {
    parameter geopos1, geopos2.
    local lat1 is geopos1:lat.
    local lat2 is geopos2:lat.
    local haversine is min(1,sin((lat2-lat1)/2)^2+cos(lat1)*cos(lat2)*sin((geopos2:lng-geopos1:lng)/2)^2).
    return ship:body:RADIUS * (2*arctan2(sqrt(haversine),sqrt(1-haversine))) * constant:degtorad.
}

function heading_between {
    parameter current_position, target_position.
    local lat1 is current_position:lat.
    local lat2 is target_position:lat.
    local delta_lng is target_position:lng-current_position:lng.
    if abs(lat2-lat1) < 0.000000001 and abs(navigation_longitude_delta(delta_lng)) < 0.000000001 { return 0. }
    local cos_lat2 is cos(lat2).
    local bearing_deg is arctan2(sin(delta_lng)*cos_lat2,
        cos(lat1)*sin(lat2)-sin(lat1)*cos_lat2*cos(delta_lng)).
    if bearing_deg < 0 { return bearing_deg+360. }
    return bearing_deg.
}

// Project a runway start onto its local heading and check cross-track and
// alignment tolerances supplied by the selected craft's AVES configuration.
function takeoff_runway_geometry {
    parameter runway_length_m, distance_from_start_m, start_bearing_error_deg, facing_error_deg.
    parameter geometry_config.
    local along_distance is distance_from_start_m * cos(start_bearing_error_deg).
    local cross_distance is distance_from_start_m * sin(start_bearing_error_deg).
    // A tolerated origin behind the threshold earns no extra runway.
    local remaining_distance is runway_length_m - max(0,along_distance).
    local valid is runway_length_m > 0 and along_distance >= -geometry_config["start_tolerance_m"] and
        along_distance < runway_length_m and abs(cross_distance) <= geometry_config["cross_track_tolerance_m"] and
        abs(facing_error_deg) <= geometry_config["facing_tolerance_deg"].
    return lex("valid",valid,"along_track_m",along_distance,
        "cross_track_m",cross_distance,"remaining_m",max(0,remaining_distance)).
}

function heading_to_target {
    parameter target_position.  // Target position as a vector (lat, long) in degrees.

    return heading_between(ship:geoposition, target_position).
}
function runway_start_distance_to_centerline {
    // Parameter: runway_start_start, runway_start_end, ship_position (alle als Geopositionen)
   
    

    // Berechne den Vektor der Landebahn
    local runway_start_vector is (runway_end:LATLNG - runway_start:LATLNG).

    // Berechne den Vektor vom Start der Landebahn zum Schiff
    local ship_vector is (ship:geoposition:LATLNG - runway_start:LATLNG).

    // Berechne die Projektion des Schiffsvektors auf den Landebahnvektor
    local projection_length is VDOT(ship_vector, runway_start_vector) / VDOT(runway_start_vector, runway_start_vector).
    local projection_vector is projection_length * runway_start_vector.

    // Berechne den orthogonalen Vektor (vom Schiff zur Landebahn)
    local orthogonal_vector is ship_vector - projection_vector.

    // Berechne die Distanz in Metern (Länge des orthogonalen Vektors)
    return orthogonal_vector:MAG * body:radius.  // Skaliere mit dem Planetenradius
}
function create_HAC{
    set hac_ercl to get_geoposition_along_heading(runway_start,runway_heading+180,AVES["HacDistance"]).
    set HAC to lex(
    "HAC1",
    get_geoposition_along_heading(hac_ercl,runway_heading+90,AVES["HacRadius"]),
    "HAC2",
    get_geoposition_along_heading(hac_ercl,runway_heading-90,AVES["HacRadius"])).


    set hac_ercl_alt to calculate_glideslope_alt(AVES["HacDistance"]). 
    return lex(
        "HAC1",HAC["HAC1"],
        "HAC2",HAC["HAC2"],
        "HAC_ERCL",hac_ercl,
        "HAC_ERCL_ALT",hac_ercl_alt
    ).
}
//Hac 1 is clockwise /HAc 2 is anticlockwise
function choose_hac{

    local ship_heading is compass_for().
    local entry_1 is get_geoposition_on_circle(HAC["Hac1"],AVES["HacRadius"],"clockwise",ship_heading).
    local entry_2 is get_geoposition_on_circle(HAC["Hac2"],AVES["HacRadius"],"anticlockwise",ship_heading).
    if calcdistance(ship:geoposition,entry_1) > calcdistance(ship:geoposition,entry_2) {
        set Active_HAC_entry to entry_1.
        set Active_HAC to "HAC1".
        set HAC_Direction to "Clockwise".
    } else{
        set Active_HAC_entry to entry_2.
        set Active_HAC to "HAC2".
        set HAC_Direction to "Anticlockwise".
    }

    return lex(
        "Active_HAC",Active_HAC,
        "Active_HAC_entry",Active_HAC_entry,
        "HAC_Direction",HAC_Direction
    ).
}
// Numeric compatibility wrapper. Live ascent retains the branch in its command.
// A plane below the current latitude needs a dogleg before a direct launch
// azimuth exists. Preserve the requested plane and never send a sentinel
// heading to control.
function ascent_inclination_guidance {
    // southward_track is the angle (deg, positive toward the south) between the
    // ground track and due east/west. It damps the dogleg: the correction acts
    // on the track, which lags the commanded heading, so a purely latitude-based
    // turn overshoots the plane after an off-axis departure (flight 56 left a
    // west runway 1.9 deg north of the equator and ended 2.5 deg inclined).
    parameter requested_inclination, launch_site_latitude, northbound is true, southward_track is 0.
    local command is lex("valid",false,"heading",-1,"mode","invalid",
        "northbound",northbound,"latitude_error",0,"southward_track",southward_track).
    if requested_inclination < 0 or requested_inclination > 180 or
       abs(launch_site_latitude) > 90 { return command. }
    local latitude_limit is min(requested_inclination,180-requested_inclination).
    local latitude_excess is max(0,abs(launch_site_latitude)-latitude_limit).
    set command["latitude_error"] to latitude_excess.
    local commanded_heading is 90.
    if latitude_excess > 0 {
        set command["mode"] to "dogleg".
        // Retain the equatorward branch after crossing into reachable
        // latitudes. Otherwise the direct solution immediately turns back
        // out of the target plane's latitude band.
        set command["northbound"] to launch_site_latitude < 0.
        local dogleg_turn is min(45,4*latitude_excess).
        if launch_site_latitude < 0 { set dogleg_turn to -dogleg_turn. }
        set dogleg_turn to max(-45,min(45,dogleg_turn-2*southward_track)).
        if requested_inclination <= 90 {
            set commanded_heading to 90+dogleg_turn.
        } else {
            set commanded_heading to 270-dogleg_turn.
        }
    } else {
        set command["mode"] to "direct".
        // At a pole only a polar plane is directly reachable; azimuth has
        // no unique orbital meaning there. Leave along the selected meridian.
        if abs(cos(launch_site_latitude)) < 0.00000001 {
            set commanded_heading to 0.
        } else {
            set commanded_heading to arcsin(max(-1,min(1,
                cos(requested_inclination)/cos(launch_site_latitude)))).
        }
        if not northbound { set commanded_heading to 180-commanded_heading. }
    }
    if commanded_heading < 0 { set commanded_heading to commanded_heading+360. }
    set command["heading"] to commanded_heading.
    set command["valid"] to true.
    return command.
}

function calculate_heading {
    parameter inclination, latitude_, northbound is true.
    return ascent_inclination_guidance(inclination,latitude_,northbound)["heading"].
}

// Find the runway currently occupied by the aircraft by comparing the vessel
// with every runway start point.  The nearest start point identifies both the
// runway and the direction from which the aircraft is departing.
function find_active_runway {
    // Use the global `location_constants` lexicon; prefer the per-body entry if present
    local runways is location_constants.
    if runways:haskey("kerbin") { set runways to runways["kerbin"]. }
    local closest_distance is 9999999999.
    local active_heading is -1.
    local active_start is "".
    local active_end is "".
    local active_altitude is -1.
    local active_location is "".
    local active_runway_num is "".

    for runway_key in runways:keys {
        // Match keys like "<Location>_runway_##_start" (e.g. KSC_runway_09_start)
        if runway_key:endswith("_start") {
            // Split into location and the rest (e.g. ["KSC","09_start"]).
            local parts is runway_key:split("_runway_").
            local runway_location is parts[0].
            local rest is parts[1].
            local runway_num is rest:split("_")[0].

            local end_key is runway_location + "_runway_" + runway_num + "_end".
            if runways:haskey(end_key) and KerbinRunwayalt:haskey(runway_location + "_runway") {
                local start_pos is runways[runway_key].
                local end_pos is runways[end_key].
                local distance_to_start is calcdistance_m(ship:geoposition, start_pos).
                if distance_to_start < closest_distance {
                    set closest_distance to distance_to_start.
                    set active_start to start_pos.
                    set active_end to end_pos.
                    set active_heading to heading_between(start_pos, end_pos).
                    set active_location to runway_location.
                    set active_runway_num to runway_num.
                    if KerbinRunwayalt:haskey(runway_location + "_runway") {
                        set active_altitude to KerbinRunwayalt[runway_location + "_runway"].
                    }
                }
            }
        }
    }
    return lex(
        "heading", active_heading,
        "start", active_start,
        "end", active_end,
        "altitude", active_altitude,
        "location", active_location,
        "runway_num", active_runway_num,
        "distance_m", closest_distance
    ).
}
function calc_hacstate{
    parameter hac_pos.
    parameter hac_rad.
    parameter hac_heading.
    parameter ERCL_HED.
    parameter hac_side.

    //log hac_rad to log10.txt.
    //log hac_heading to log10.txt.
    //log ERCL_HED to log10.txt.
    //log hac_side to log10.txt.

    local cur_dist is calcdistance_m(ship:geoposition,hac_pos).
    local cur_vel is ship:airspeed.
    local ercl_vel is AVES["ERCLSpeed"].
    local ercl_dist is AVES["HacDistance"].


    local dist is ercl_dist +calc_circle_distance(hac_rad,abs(ERCL_HED-hac_heading)).



        local vel is lin_interpol(dist,cur_dist,cur_vel,ercl_dist,ercl_vel).

        local state is lex(
            "dist",dist,
            "vel",vel,
            "alt",calculate_glideslope_alt(dist),
            "latlng",get_geoposition_on_circle(hac_pos,hac_rad,hac_side,hac_heading)
        ).

    return state.
}
// Signed offset from the runway centerline: positive is to the right of the
// landing heading. A straight-in bearing needs no offset; a crossing arrival
// gets more room to turn before it reaches the centerline.
function team_interface_lateral_offset {
    parameter approach_bearing, rnw_heading.
    local heading_error is approach_bearing - rnw_heading.
    if abs(heading_error) > 180 { set heading_error to heading_error-360*round(heading_error/360). }
    local blend is max(0,min(1,(abs(heading_error)-20)/80)).
    local offset is 100000 * (3*blend^2 - 2*blend^3).
    if heading_error > 0 { return -offset. }
    return offset.
}

// A craft that comes nearly against the landing direction ends its entry as far BEFORE the runway as on
// a straight-in approach, flies past it and turns back when it is slow. The point behind the runway
// had it turn back at 1,050 to 1,380 m/s, up to 193 km out, on 60 to 95 LF (flights 760 and 763).
// Kerbin only: the other bodies have their own descents.
function team_interface_overflies {
    parameter approach_error.
    if abs(approach_error) > 180 { set approach_error to approach_error-360*round(approach_error/360). }
    if abs(approach_error) <= 135 or not (defined body_environment_loaded) { return false. }
    return body_is_kerbin().
}

function define_TEAM_interface {
    parameter rnw_start.
    parameter rnw_heading.
    parameter rnw_altitude.

    local target_altitude is 0.
    // TEAMAltitude is an altitude above the selected runway, not an
    // atmosphere-relative cap.  Keep the interface at that full height for
    // every runway, including low-elevation runways.
    local team_agl is AVES["TEAMAltitude"].
    if defined body_environment_loaded { set team_agl to body_team_agl(). }
    set target_altitude to rnw_altitude + team_agl.

    // Keep the glideslope station fixed. Use the bearing from the current
    // vessel position to this unshifted point to place the box laterally on
    // the incoming side, without running another entry simulation. Take both
    // courses at that point: a compass course changes along the way, so near a
    // pole the runway heading and the vessel's bearing cannot be compared.
    local ercl_distance is calculate_distance_from_alt(target_altitude,rnw_altitude).
    local ercl_target is get_geoposition_along_heading(rnw_start,rnw_heading+180,ercl_distance).
    local centreline_course is heading_between(ercl_target,rnw_start).
    local approach_bearing is mod(heading_between(ercl_target,ship:geoposition)+180,360).
    local overflies is team_interface_overflies(approach_bearing-centreline_course).
    local lateral_offset is choose 0 if overflies else team_interface_lateral_offset(approach_bearing,centreline_course).
    local lateral_heading is centreline_course+90.
    if lateral_offset < 0 { set lateral_heading to centreline_course-90. }
    local target_latlng is get_geoposition_along_heading(ercl_target,lateral_heading,abs(lateral_offset)).
    if overflies { set target_latlng to get_geoposition_along_heading(rnw_start,rnw_heading,ercl_distance). }

    // Define the TEAM interface box
    local team_interface_box is lexicon(
        "max_altitude", target_altitude+1000,
        "min_altitude", target_altitude-1000,
        "dist_tolerance", AVES["simulation"]["dist_tolerance"]
    ).

    // Return the lexicon with the TEAM interface box
    return lexicon(
        "target_altitude", target_altitude,
        "target_latlng", target_latlng,
        "ercl_target", ercl_target,
        "ercl_distance", ercl_distance,
        "approach_bearing", approach_bearing,
        "centreline_course", centreline_course,
        "lateral_offset", lateral_offset,
        "overflies", overflies,
        "team_interface_box", team_interface_box
    ).
}
// Flat coordinates in metres around a centre point. Latitude and longitude are
// not a flat grid: near a pole, or across the antimeridian, areas taken from
// them put a reachable target outside its own reachable region.
function navigation_flat_points {
    parameter center_point, corner_points.
    local flat_points is list().
    for corner_point in corner_points {
        local corner_distance is calcdistance_m(center_point,corner_point).
        local corner_bearing is heading_between(center_point,corner_point).
        flat_points:add(lex("east",corner_distance*sin(corner_bearing),"north",corner_distance*cos(corner_bearing))).
    }
    return flat_points.
}

function navigation_triangle_area {
    parameter point_a, point_b, point_c.
    return abs((point_b["east"]-point_a["east"])*(point_c["north"]-point_a["north"])-
        (point_c["east"]-point_a["east"])*(point_b["north"]-point_a["north"]))/2.
}

// The target is inside when the triangles it forms with each edge add up to
// the whole area. The target itself is the origin of the flat coordinates.
function check_target_in_triangle {
    parameter target_point, point1, point2, point3.
    local flat is navigation_flat_points(target_point,list(point1,point2,point3)).
    local origin_point is lex("east",0,"north",0).
    local area_total is navigation_triangle_area(flat[0],flat[1],flat[2]).
    local area_sum is navigation_triangle_area(origin_point,flat[1],flat[2])+
        navigation_triangle_area(flat[0],origin_point,flat[2])+
        navigation_triangle_area(flat[0],flat[1],origin_point).
    return lex("is_inside",abs(area_total-area_sum) <= 0.000001*area_total,
        "distance1",calcdistance_m(target_point,point1),
        "distance2",calcdistance_m(target_point,point2),
        "distance3",calcdistance_m(target_point,point3)).
}
function check_target_in_square {
    parameter target_point, point1, point2, point3, point4.
    local flat is navigation_flat_points(target_point,list(point1,point2,point3,point4)).
    local origin_point is lex("east",0,"north",0).
    local area_total is navigation_triangle_area(flat[0],flat[1],flat[2])+
        navigation_triangle_area(flat[0],flat[2],flat[3]).
    local area_sum is navigation_triangle_area(origin_point,flat[0],flat[1])+
        navigation_triangle_area(origin_point,flat[1],flat[2])+
        navigation_triangle_area(origin_point,flat[2],flat[3])+
        navigation_triangle_area(origin_point,flat[3],flat[0]).
    return lex("is_inside",abs(area_total-area_sum) <= 0.000001*area_total,
        "distance1",calcdistance_m(target_point,point1),
        "distance2",calcdistance_m(target_point,point2),
        "distance3",calcdistance_m(target_point,point3),
        "distance4",calcdistance_m(target_point,point4)).
}
function calc_turn_radius {
    parameter geopos1, hed1, geopos2, hed2.
    local hed1_rad to hed1 * constant:degtorad.
    local hed2_rad to hed2 * constant:degtorad.
    local distance is calcdistance_m(geopos1, geopos2).
    local delta_heading is abs(hed2_rad - hed1_rad).
    if delta_heading > constant:pi {
        set delta_heading to 2 * constant:pi - delta_heading.
    }
    // Protect against zero or near-zero heading difference which would produce
    // a division-by-zero (infinite radius). If the headings are effectively the
    // same (vehicle flying straight), return 0 as a sentinel (no meaningful turn).
    if abs(delta_heading) < 1e-6 {
        return 0.
    }

    // Calculate the turn radius using the formula: R = d / (2 * sin(Δθ / 2))
    // kOS sin() takes degrees; delta_heading is in radians here.
    local denom is 2 * sin(delta_heading * constant:radtodeg / 2).
    if abs(denom) < 1e-9 {
        return 0.
    }
    local turn_radius is distance / denom.
    return turn_radius.
}
