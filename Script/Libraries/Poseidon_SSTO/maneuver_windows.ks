// Orbital maneuver windows: the menu, one input window per maneuver and the
// review of planned burns. Passive: nothing here plans, adds nodes, steers or
// throttles. orbital_maneuver.ks owns the flow and hands in the planner.
//
// A maneuver is described by pos_om_spec: its fields, their defaults for the
// current orbit, and when each field applies. The window shows only the fields
// that apply to the current choices. Values leave the window in SI units.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").

// Last used field texts per maneuver, kept while POS runs. Values typed at one
// body are meaningless at another, so a change of body clears them.
if not (defined pos_om_memory) { global pos_om_memory is lex("body",""). }

// ---- text and numbers ----------------------------------------------------

function pos_om_km_text {
    parameter meters.
    if abs(meters) >= 1000000000 { return pos_gui_fixed(meters/1000000000,2)+" Gm". }
    if abs(meters) >= 9999500 { return pos_gui_fixed(meters/1000,0)+" km". }
    return pos_gui_fixed(meters/1000,1)+" km".
}

function pos_om_day_seconds { return kuniverse:hoursperday*3600. }

// Two leading units are enough to read; exact keeps every unit so that the
// text can be typed back in without losing seconds.
function pos_om_time_text {
    parameter seconds_value, exact is false.
    if seconds_value < 0 { return "-"+pos_om_time_text(-seconds_value,exact). }
    local day_length is pos_om_day_seconds().
    local whole is round(seconds_value).
    local days is floor(whole/day_length).
    local hours is floor((whole-days*day_length)/3600).
    local minutes is floor((whole-days*day_length-hours*3600)/60).
    local rest is round(whole-days*day_length-hours*3600-minutes*60).
    if exact {
        local parts is "".
        if days > 0 { set parts to parts+days+"d ". }
        if hours > 0 { set parts to parts+hours+"h ". }
        if minutes > 0 { set parts to parts+minutes+"m ". }
        if rest > 0 or parts = "" { set parts to parts+rest+"s ". }
        return parts:substring(0,parts:length-1).
    }
    if days > 0 { return days+"d "+hours+"h". }
    if hours > 0 { return hours+"h "+minutes+"m". }
    if minutes > 0 { return minutes+"m "+rest+"s". }
    return rest+"s".
}

// "1d 2h 3m 4s" in any combination; a plain number is minutes. -1 = not a time.
function pos_om_parse_time {
    parameter time_text.
    local rest is time_text:tolower:replace(" ",""):replace(",",".").
    if rest = "" { return -1. }
    local plain is rest:tonumber(-1).
    if plain >= 0 { return plain*60. }
    local total is 0.
    for unit_entry in list(list("d",pos_om_day_seconds()),list("h",3600),list("m",60),list("s",1)) {
        local cut is rest:find(unit_entry[0]).
        if cut = 0 { return -1. }
        if cut > 0 {
            local amount is rest:substring(0,cut):tonumber(-1).
            if amount < 0 { return -1. }
            set total to total+amount*unit_entry[1].
            set rest to rest:substring(cut+1,rest:length-cut-1).
        }
    }
    if rest <> "" { return -1. }
    return total.
}

function pos_om_parse_number {
    parameter number_text.
    return number_text:replace(" ",""):replace(",","."):tonumber(-1e30).
}

// ---- current orbit ---------------------------------------------------------

// Highest altitude inside the current sphere of influence. The Sun has none.
function pos_om_soi_altitude {
    if not ship:body:hasbody { return 1e13. }
    return ship:body:soiradius-ship:body:radius.
}

function pos_om_is_moon {
    if not ship:body:hasbody { return false. }
    return ship:body:body:hasbody.
}

// Altitude of an orbit whose period is wanted_period.
function pos_om_period_axis {
    parameter wanted_period.
    return (ship:body:mu*wanted_period^2/(4*constant:pi^2))^(1/3).
}

function pos_om_synchronous_altitude {
    return pos_om_period_axis(abs(ship:body:rotationperiod))-ship:body:radius.
}

function pos_om_orbit_line {
    if list("LANDED","SPLASHED","PRELAUNCH"):contains(ship:status) {
        return ship:body:name+"   not in orbit".
    }
    if ship:orbit:eccentricity >= 1 {
        return ship:body:name+"   passing through   Pe "+pos_om_km_text(ship:periapsis)+
            " in "+pos_om_time_text(eta:periapsis)+"   Inc "+pos_gui_fixed(ship:orbit:inclination,2).
    }
    return ship:body:name+"   Ap "+pos_om_km_text(ship:apoapsis)+" in "+pos_om_time_text(eta:apoapsis)+
        "   Pe "+pos_om_km_text(ship:periapsis)+" in "+pos_om_time_text(eta:periapsis)+
        "   Inc "+pos_gui_fixed(ship:orbit:inclination,2).
}

// Everything another body or ship must be to serve as a target here.
// scope: any, ships, moons.
function pos_om_targets {
    parameter scope.
    local found is list().
    if scope <> "ships" {
        for moon in ship:body:orbitingchildren { found:add(moon). }
    }
    if scope <> "moons" {
        list targets in all_vessels.
        for candidate in all_vessels {
            if candidate <> ship and candidate:body = ship:body and candidate:status = "ORBITING"
                and not list("Debris","Flag","SpaceObject","EVA"):contains(candidate:type) {
                found:add(candidate).
            }
        }
    }
    return found.
}

// Bodies an encounter can be tuned for: the one the path already leads to,
// then the moons (or planets) around the current body.
function pos_om_encounter_bodies {
    local found is list().
    if ship:orbit:hasnextpatch { found:add(ship:orbit:nextpatch:body). }
    for moon in ship:body:orbitingchildren { if not found:contains(moon) { found:add(moon). } }
    return found.
}

// The path on which a capture brakes: the present one, or before arrival the
// path past the body that comes next.
function pos_om_arriving {
    if not ship:orbit:hasnextpatch { return false. }
    return ship:orbit:transition = "ENCOUNTER".
}

function pos_om_capture_orbit {
    if pos_om_arriving() { return ship:orbit:nextpatch. }
    return ship:orbit.
}

// ---- menu catalog ------------------------------------------------------------

function pos_om_entry {
    parameter group_name, key, label.
    return lex("group",group_name,"key",key,"label",label).
}

function pos_om_catalog {
    return list(
        pos_om_entry("Orbit shape","circularize","Circularize"),
        pos_om_entry("Orbit shape","set_apses","Change altitude (both apsides)"),
        pos_om_entry("Orbit shape","apoapsis","Change apoapsis"),
        pos_om_entry("Orbit shape","periapsis","Change periapsis"),
        pos_om_entry("Orbit shape","period","Change orbital period"),
        pos_om_entry("Orbit shape","resonance","Resonant orbit"),
        pos_om_entry("Orbit shape","synchronous","Synchronous orbit"),
        pos_om_entry("Orbit shape","bielliptic","Bi-elliptic transfer"),
        pos_om_entry("Orbit shape","eccentricity","Change eccentricity"),
        pos_om_entry("Orbit shape","argument","Rotate the ellipse"),
        pos_om_entry("Orbit shape","apsis_longitude","Apsis over a longitude"),
        pos_om_entry("Orbit plane","inclination","Change inclination"),
        pos_om_entry("Orbit plane","lan","Move the ascending node"),
        pos_om_entry("Orbit plane","plane_and_apsis","Inclination and apsis"),
        pos_om_entry("Target and rendezvous","rendezvous","Automatic rendezvous"),
        pos_om_entry("Target and rendezvous","match_planes","Match target plane"),
        pos_om_entry("Target and rendezvous","intercept","Intercept a target"),
        pos_om_entry("Target and rendezvous","phase_orbit","Phasing orbit"),
        pos_om_entry("Target and rendezvous","fine_tune","Correct the approach"),
        pos_om_entry("Target and rendezvous","match_velocity","Match target velocity"),
        pos_om_entry("Moons and planets","moon_transfer","Fly to a moon"),
        pos_om_entry("Moons and planets","tune_encounter","Correct an encounter"),
        pos_om_entry("Moons and planets","capture","Capture into orbit"),
        pos_om_entry("Moons and planets","moon_return","Return from a moon"),
        pos_om_entry("Moons and planets","rsvp","Transfer window (RSVP)"),
        pos_om_entry("Tools","execute_node","Review and execute nodes"),
        pos_om_entry("Tools","split_burn","Split a long burn"),
        pos_om_entry("Tools","rcs","RCS trim"),
        pos_om_entry("Tools","delete_nodes","Delete all nodes")).
}

function pos_om_label {
    parameter key.
    for entry in pos_om_catalog() { if entry["key"] = key { return entry["label"]. } }
    return key.
}

// Situation used to decide what the menu offers. Listing the ships costs time,
// so the menu asks once and again only when the situation changes.
function pos_om_situation {
    local synchronous_altitude is pos_om_synchronous_altitude().
    return lex("body",ship:body:name,
        "in_flight",not list("LANDED","SPLASHED","PRELAUNCH"):contains(ship:status),
        "closed",ship:orbit:eccentricity < 1,
        "arriving",pos_om_arriving(),
        "node_count",allnodes:length,
        "is_moon",pos_om_is_moon(),
        "moons",ship:body:orbitingchildren:length,
        "ships",pos_om_targets("ships"):length,
        "encounters",pos_om_encounter_bodies():length,
        "synchronous_ok",synchronous_altitude < pos_om_soi_altitude() and synchronous_altitude > 0).
}

// Empty when the maneuver can be planned now, otherwise a few words why not.
function pos_om_unavailable {
    parameter key, situation.
    if key = "execute_node" or key = "split_burn" or key = "delete_nodes" {
        if situation["node_count"] = 0 { return "no node". }
        return "".
    }
    if not situation["in_flight"] { return "not in orbit". }
    if situation["node_count"] > 0 { return "node exists". }
    if key = "rsvp" { return "". }
    if key = "capture" {
        if situation["closed"] and not situation["arriving"] { return "already in orbit". }
        return "".
    }
    if key = "tune_encounter" {
        if situation["encounters"] = 0 { return "no moons here". }
        return "".
    }
    if not situation["closed"] { return "open orbit". }
    if key = "synchronous" and not situation["synchronous_ok"] { return "outside its reach". }
    if key = "moon_transfer" and situation["moons"] = 0 { return "no moons here". }
    if key = "moon_return" and not situation["is_moon"] { return "not at a moon". }
    if key = "rendezvous" and situation["ships"] = 0 { return "no ship here". }
    if list("match_planes","intercept","phase_orbit","fine_tune","match_velocity"):contains(key)
        and situation["ships"]+situation["moons"] = 0 { return "no target here". }
    return "".
}

// ---- menu window -------------------------------------------------------------

function pos_om_node_line {
    if not hasnode { return "". }
    local node_text is "1 maneuver node".
    if allnodes:length > 1 { set node_text to allnodes:length+" maneuver nodes". }
    return node_text+" planned, next burn "+pos_gui_fixed(nextnode:deltav:mag,1)+" m/s in "+
        pos_om_time_text(nextnode:eta)+". Execute or delete it before planning another maneuver.".
}

// Returns the key of the chosen maneuver, or "close". status_text reports what
// the previous maneuver did.
function pos_om_menu {
    parameter status_text is "", status_warning is false.
    local column_width is 306.
    local menu_width is 3*column_width+62.
    local panel is pos_gui_new(menu_width,140).
    pos_gui_title(panel,"Orbital maneuvers").
    local orbit_label is panel:addlabel("").
    set orbit_label:style:wordwrap to false.
    pos_gui_label_style(orbit_label,14).
    local node_label is pos_gui_note(panel,"").
    set node_label:style:textcolor to pos_gui_colour("command").
    local status_label is pos_gui_note(panel,status_text).
    set status_label:style:textcolor to pos_gui_colour(choose "warning" if status_warning else "live").
    set status_label:visible to status_text <> "".
    local chosen is "".
    local buttons is list().
    local columns is panel:addhlayout().
    local groups is lex().
    // Three columns: shape; plane and target; moons and tools.
    for column_groups in list(list("Orbit shape"),list("Orbit plane","Target and rendezvous"),
        list("Moons and planets","Tools")) {
        local column is columns:addvlayout().
        set column:style:width to column_width.
        set column:style:margin:right to 8.
        for group_name in column_groups {
            pos_gui_section(column,group_name).
            groups:add(group_name,column:addvlayout()).
        }
    }
    for entry in pos_om_catalog() {
        local entry_key is entry["key"].
        local entry_button is groups[entry["group"]]:addbutton(entry["label"]).
        set entry_button:style:align to "left".
        set entry_button:style:padding:left to 10.
        set entry_button:style:height to 26.
        set entry_button:style:margin:v to 2.
        set entry_button:style:wordwrap to false.
        set entry_button:onclick to { set chosen to entry_key. }.
        buttons:add(lex("key",entry_key,"label",entry["label"],"button",entry_button)).
    }
    local close_row is panel:addhlayout().
    set close_row:style:margin:top to 10.
    local close_button is close_row:addbutton("Close").
    set close_button:onclick to { set chosen to "close". }.
    local next_orbit is 0.
    local next_situation is 0.
    local shown_nodes is -1.
    panel:show().
    until chosen <> "" {
        if time:seconds >= next_situation or shown_nodes <> allnodes:length {
            set next_situation to time:seconds+20.
            set shown_nodes to allnodes:length.
            local situation is pos_om_situation().
            for button_entry in buttons {
                local reason is pos_om_unavailable(button_entry["key"],situation).
                set button_entry["button"]:enabled to reason = "".
                // One line above the columns explains a node; do not repeat it 25 times.
                if reason = "" or reason = "node exists" {
                    pos_gui_write(button_entry["button"],button_entry["label"]).
                } else {
                    pos_gui_write(button_entry["button"],button_entry["label"]+"  <i>"+reason+"</i>").
                }
            }
        }
        if time:seconds >= next_orbit {
            set next_orbit to time:seconds+1.
            local orbit_text is pos_om_orbit_line().
            if ship:orbit:eccentricity < 1 {
                set orbit_text to orbit_text+"   Period "+pos_om_time_text(ship:orbit:period).
            }
            pos_gui_write(orbit_label,orbit_text).
            local node_text is pos_om_node_line().
            pos_gui_write(node_label,node_text).
            if node_label:visible <> (node_text <> "") { set node_label:visible to node_text <> "". }
        }
        wait 0.1.
    }
    panel:dispose().
    return chosen.
}

// ---- field descriptions --------------------------------------------------------

// kind: km, meters, time, degrees, number, integer, choice, target.
// shown_for: empty, or a field key followed by the choices that need this field.
function pos_om_field {
    parameter key, kind, label, initial, low, high, shown_for is list().
    return lex("key",key,"kind",kind,"label",label,"initial",initial,"low",low,"high",high,
        "shown_for",shown_for,"options",list()).
}

// options: list of list(text, planner value); initial is a planner value.
function pos_om_choice {
    parameter key, label, options, initial, shown_for is list().
    local field is pos_om_field(key,"choice",label,initial,0,0,shown_for).
    set field["options"] to options.
    return field.
}

// Ships and moons that are valid here. Value: the object itself.
function pos_om_target_field {
    parameter scope, label is "Target".
    local field is pos_om_field("target","target",label,"",0,0).
    local options is list().
    local candidates is list().
    if scope = "encounter" { set candidates to pos_om_encounter_bodies(). }
    else { set candidates to pos_om_targets(scope). }
    for candidate in candidates {
        local option_text is candidate:name.
        if candidate:istype("body") and scope = "any" { set option_text to option_text+" (moon)". }
        options:add(list(option_text,candidate)).
        if hastarget and candidate:name = target:name { set field["initial"] to candidate:name. }
    }
    // One candidate needs no choosing.
    if options:length = 1 or scope = "encounter" and options:length > 0 {
        if field["initial"] = "" { set field["initial"] to options[0][1]:name. }
    }
    set field["options"] to options.
    return field.
}

// Lowest altitude that stays clear of the ground and the air.
function pos_om_safe_altitude {
    parameter some_body.
    if some_body:atm:exists { return ceiling(some_body:atm:height/1000)*1000+5000. }
    return max(10000,round(some_body:radius*0.05/1000)*1000).
}

// Burn position with the delay or altitude it may need.
// allowed: position texts the planner knows, best first.
function pos_om_burn_fields {
    parameter allowed, initial.
    local names is lex("at apoapsis","Apoapsis","at periapsis","Periapsis",
        "after fixed time","After a delay","at altitude","At an altitude",
        "at equatorial AN","Equatorial ascending node","at equatorial DN","Equatorial descending node").
    local options is list().
    local inclined is ship:orbit:inclination > 0.05 and ship:orbit:inclination < 179.95.
    for position_text in allowed {
        local usable is true.
        if position_text = "at altitude" and ship:apoapsis-ship:periapsis < 1000 { set usable to false. }
        if position_text:contains("equatorial") and not inclined { set usable to false. }
        if usable { options:add(list(names[position_text],position_text)). }
    }
    local fields is list(pos_om_choice("burn_at","Burn at",options,initial)).
    fields:add(pos_om_field("delay","time","Delay from now",240,30,1e10,list("burn_at","after fixed time"))).
    if allowed:contains("at altitude") {
        fields:add(pos_om_field("burn_altitude","km","Burn altitude",(ship:apoapsis+ship:periapsis)/2,
            ship:periapsis,ship:apoapsis,list("burn_at","at altitude"))).
    }
    return fields.
}

function pos_om_node_burn_choice {
    return pos_om_choice("burn_at","Burn at",list(list("Cheapest node","at cheapest node"),
        list("Next node","at nearest node"),list("Ascending node","at AN"),list("Descending node","at DN")),
        "at cheapest node").
}

function pos_om_circularize_cost {
    parameter burn_altitude.
    local radius_value is burn_altitude+ship:body:radius.
    return abs(sqrt(ship:body:mu/radius_value)-
        sqrt(max(0,ship:body:mu*(2/radius_value-1/ship:orbit:semimajoraxis)))).
}

// ---- one specification per maneuver ------------------------------------------------

// Fields and defaults of one maneuver for the current orbit.
function pos_om_spec {
    parameter key.
    local soi_top is pos_om_soi_altitude().
    local safe is pos_om_safe_altitude(ship:body).
    local all_positions is list("at apoapsis","at periapsis","after fixed time","at altitude",
        "at equatorial AN","at equatorial DN").
    local four_positions is list("at apoapsis","at periapsis","after fixed time","at altitude").
    local fields is list().
    local note_text is "".
    local action is "Plan maneuver".

    if key = "circularize" {
        set note_text to "Makes the orbit round at the altitude of the burn.".
        local best is "at apoapsis".
        if ship:periapsis > 0 and pos_om_circularize_cost(ship:periapsis) < pos_om_circularize_cost(ship:apoapsis) {
            set best to "at periapsis".
        }
        set fields to pos_om_burn_fields(all_positions,best).
    }
    if key = "set_apses" {
        set note_text to "Finds the cheapest one or two burns from the current orbit.".
        fields:add(pos_om_choice("shape","New orbit",list(list("Circular","circular"),list("Elliptical","elliptical")),"circular")).
        fields:add(pos_om_field("altitude","km","Altitude",max(safe,ship:apoapsis),0,soi_top,list("shape","circular"))).
        fields:add(pos_om_field("periapsis","km","Periapsis",max(safe,ship:periapsis),0,soi_top,list("shape","elliptical"))).
        fields:add(pos_om_field("apoapsis","km","Apoapsis",max(safe,ship:apoapsis),0,soi_top,list("shape","elliptical"))).
    }
    if key = "apoapsis" {
        fields:add(pos_om_field("altitude","km","New apoapsis",ship:apoapsis,0,soi_top)).
        for field in pos_om_burn_fields(list("at periapsis","at apoapsis","after fixed time","at altitude",
            "at equatorial AN","at equatorial DN"),"at periapsis") { fields:add(field). }
    }
    if key = "periapsis" {
        fields:add(pos_om_field("altitude","km","New periapsis",ship:periapsis,0,soi_top)).
        for field in pos_om_burn_fields(all_positions,"at apoapsis") { fields:add(field). }
    }
    if key = "period" {
        set note_text to "The altitude at the burn stays; the opposite side of the orbit moves.".
        fields:add(pos_om_choice("set_by","Set the",list(list("Orbital period","period"),list("Semi-major axis","axis")),"period")).
        fields:add(pos_om_field("period","time","New period",ship:orbit:period,60,1e10,list("set_by","period"))).
        fields:add(pos_om_field("axis","km","Semi-major axis",ship:orbit:semimajoraxis,ship:body:radius,1e13,list("set_by","axis"))).
        for field in pos_om_burn_fields(four_positions,"at periapsis") { fields:add(field). }
    }
    if key = "resonance" {
        set note_text to "Example: a ratio of 1.5 gives three base periods for every two orbits, to spread satellites.".
        fields:add(pos_om_field("ratio","number","New period / base period",1.5,0.001,1000)).
        fields:add(pos_om_choice("base","Base period",list(list("This orbit","current"),list(ship:body:name+" day","rotation"),
            list("Other","custom")),"current")).
        fields:add(pos_om_field("base_period","time","Length of base period",ship:orbit:period,60,1e10,list("base","custom"))).
        for field in pos_om_burn_fields(four_positions,"at periapsis") { fields:add(field). }
    }
    if key = "synchronous" {
        set note_text to "Orbits once per "+ship:body:name+" day at "+pos_om_km_text(pos_om_synchronous_altitude())+", or twice.".
        fields:add(pos_om_choice("ratio","Orbits per day",list(list("One",1),list("Two",0.5)),1)).
        fields:add(pos_om_choice("place","Position",list(list("Anywhere","any"),list("Over a longitude","longitude")),"any")).
        fields:add(pos_om_field("longitude","degrees","Longitude (east +)",0,-180,180,list("place","longitude"))).
    }
    if key = "bielliptic" {
        set note_text to "Three burns by way of a high orbit. Cheaper than two only for very large changes of altitude.".
        fields:add(pos_om_field("target_altitude","km","New circular altitude",max(safe,ship:apoapsis),0,soi_top)).
        fields:add(pos_om_choice("via","Highest point",list(list("Best","best"),list("Choose","chosen")),"best")).
        fields:add(pos_om_field("intermediate_altitude","km","Highest point altitude",min(soi_top*0.9,ship:apoapsis*4+4*ship:body:radius),
            0,soi_top,list("via","chosen"))).
    }
    if key = "eccentricity" {
        fields:add(pos_om_field("eccentricity","number","New eccentricity",round(ship:orbit:eccentricity,4),0,0.999)).
        for field in pos_om_burn_fields(all_positions,"at periapsis") { fields:add(field). }
    }
    if key = "argument" {
        set note_text to "Keeps the shape and the plane. Now at "+pos_gui_fixed(ship:orbit:argumentofperiapsis,1)+" deg.".
        fields:add(pos_om_field("angle","degrees","New argument of periapsis",round(ship:orbit:argumentofperiapsis,1),0,360)).
        fields:add(pos_om_choice("burn_at","Burn at",list(list("Next crossing","nearest"),list("Climbing","first half"),
            list("Descending","second half")),"nearest")).
    }
    if key = "apsis_longitude" {
        set note_text to "Moves the chosen apsis above a longitude of "+ship:body:name+".".
        fields:add(pos_om_field("longitude","degrees","Longitude (east +)",0,-180,180)).
        fields:add(pos_om_choice("burn_at","Burn at",list(list("Periapsis","at periapsis"),list("Apoapsis","at apoapsis")),"at periapsis")).
    }
    if key = "inclination" {
        fields:add(pos_om_field("inclination","degrees","New inclination",0,0,180)).
        fields:add(pos_om_node_burn_choice()).
    }
    if key = "lan" {
        set note_text to "Now at "+pos_gui_fixed(ship:orbit:longitudeofascendingnode,1)+" deg.".
        fields:add(pos_om_field("angle","degrees","New longitude of asc. node",round(ship:orbit:longitudeofascendingnode,1),0,360)).
        fields:add(pos_om_choice("burn_at","Burn at",list(
            list("Cheapest turning point","at cheapest peak latitude"),list("Next turning point","at nearest peak latitude"),
            list("Northernmost point","at north peak latitude"),list("Southernmost point","at south peak latitude"),
            list("Cheapest apsis","at cheapest apsis"),list("Next apsis","at nearest apsis"),
            list("Periapsis","at periapsis"),list("Apoapsis","at apoapsis")),"at cheapest peak latitude")).
    }
    if key = "plane_and_apsis" {
        set note_text to "One burn at an apsis for both changes. The apsis opposite the burn moves.".
        fields:add(pos_om_field("inclination","degrees","New inclination",0,0,180)).
        fields:add(pos_om_choice("burn_at","Burn at",list(list("Apoapsis","at apoapsis"),list("Periapsis","at periapsis")),"at apoapsis")).
        fields:add(pos_om_field("new_periapsis","km","New periapsis",max(safe,ship:periapsis),0,soi_top,list("burn_at","at apoapsis"))).
        fields:add(pos_om_field("new_apoapsis","km","New apoapsis",max(safe,ship:apoapsis),0,soi_top,list("burn_at","at periapsis"))).
    }
    if key = "rendezvous" {
        set note_text to "Plans and flies the whole approach to a ship around "+ship:body:name+
            ": plane, transfer, corrections and braking. Ends ready for docking.".
        fields:add(pos_om_target_field("ships","Ship")).
        set action to "Start rendezvous".
    }
    if key = "match_planes" {
        fields:add(pos_om_target_field("any")).
        fields:add(pos_om_node_burn_choice()).
    }
    if key = "intercept" {
        fields:add(pos_om_target_field("any")).
        fields:add(pos_om_choice("priority","Search for",list(list("Lowest cost","dv"),list("Shortest time","time"),
            list("Fixed times","fixed")),"dv")).
        local span is ship:orbit:period*2.
        fields:add(pos_om_field("earliest","time","Leave no earlier than",300,60,1e10,list("priority","dv","time"))).
        fields:add(pos_om_field("latest","time","Leave no later than",300+round(span/60)*60,120,1e10,list("priority","dv","time"))).
        fields:add(pos_om_field("max_flight_time","time","Longest flight",round(span/60)*60,60,1e10,list("priority","dv","time"))).
        fields:add(pos_om_field("delay","time","Leave after",300,30,1e10,list("priority","fixed"))).
        fields:add(pos_om_field("flight_time","time","Flight time",round(ship:orbit:period/2),10,1e10,list("priority","fixed"))).
        fields:add(pos_om_choice("arrival","On arrival",list(list("Match velocity","match"),list("Fly past","flyby")),"match",
            list("priority","dv","time"))).
    }
    if key = "phase_orbit" {
        set note_text to "Changes the period so that you gain or lose an angle along the same orbit, then returns to it.".
        fields:add(pos_om_choice("goal","Goal",list(list("Meet a target","target"),list("Shift by an angle","angle")),"target")).
        local target_field is pos_om_target_field("any").
        set target_field["shown_for"] to list("goal","target").
        fields:add(target_field).
        fields:add(pos_om_field("angle","degrees","Angle ahead (+) or behind",30,-360,360,list("goal","angle"))).
        fields:add(pos_om_field("orbits","integer","Phasing orbits",2,1,50)).
    }
    if key = "fine_tune" {
        set note_text to "For a ship already on its way: one small burn that moves the closest approach onto the target.".
        fields:add(pos_om_target_field("any")).
        fields:add(pos_om_field("distance","km","Skip if already within",100,0.001,1e10)).
        fields:add(pos_om_field("delay","time","Burn after",240,30,1e10)).
    }
    if key = "match_velocity" {
        fields:add(pos_om_target_field("any")).
        fields:add(pos_om_choice("burn_at","Burn at",list(list("Closest approach","at closest approach"),
            list("After a delay","after fixed time")),"at closest approach")).
        fields:add(pos_om_field("delay","time","Delay from now",240,30,1e10,list("burn_at","after fixed time"))).
    }
    if key = "moon_transfer" {
        fields:add(pos_om_target_field("moons","Moon")).
        fields:add(pos_om_field("periapsis","km","Periapsis at the moon",30000,0,1e8)).
        fields:add(pos_om_choice("free_return","Free return",list(list("No",false),list("Yes",true)),false)).
        // A free return always passes on the retrograde side.
        fields:add(pos_om_choice("direction","Pass the moon",list(list("Prograde","prograde"),list("Retrograde","retrograde")),
            "prograde",list("free_return",false))).
    }
    if key = "tune_encounter" {
        set note_text to "One small burn that sets where you pass the body.".
        fields:add(pos_om_target_field("encounter","Body")).
        fields:add(pos_om_field("periapsis","km","Periapsis there",30000,0,1e9)).
        fields:add(pos_om_choice("plane","Inclination there",list(list("Any","any"),list("Choose","chosen")),"any")).
        fields:add(pos_om_field("inclination","degrees","Inclination",0,0,180,list("plane","chosen"))).
        fields:add(pos_om_field("delay","time","Burn after",600,30,1e10)).
    }
    if key = "capture" {
        local flyby is pos_om_capture_orbit().
        local place is flyby:body.
        local place_top is 1e13.
        if place:hasbody { set place_top to place:soiradius-place:radius. }
        set note_text to "Brakes from the flyby into an orbit around "+place:name+".".
        fields:add(pos_om_choice("mode","New orbit",list(list("Circular","circular"),list("Set apoapsis","apoapsis"),
            list("Set period","period")),"circular")).
        fields:add(pos_om_field("capture_apoapsis","km","Apoapsis",
            max(pos_om_safe_altitude(place),min(place_top*0.5,max(flyby:periapsis,0)+place:radius*2)),0,place_top,list("mode","apoapsis"))).
        fields:add(pos_om_field("capture_period","time","Period",pos_om_day_seconds(),60,1e10,list("mode","period"))).
        if not pos_om_arriving() {
            fields:add(pos_om_choice("burn_at","Burn at",list(list("Periapsis","periapsis"),list("As soon as possible","now")),"periapsis")).
        }
    }
    if key = "moon_return" {
        local parent_body is ship:body.
        if parent_body:hasbody { set parent_body to parent_body:body. }
        set note_text to "Leaves "+ship:body:name+" onto a path back to "+parent_body:name+".".
        local return_altitude is pos_om_safe_altitude(parent_body).
        // Aim for the upper air where there is some: aerobraking or entry.
        if parent_body:atm:exists { set return_altitude to round(parent_body:atm:height*0.6/1000)*1000. }
        fields:add(pos_om_field("periapsis","km","Periapsis at "+parent_body:name,return_altitude,0,ship:body:orbit:periapsis)).
        fields:add(pos_om_choice("plane","Inclination there",list(list("Any","any"),list("Choose","chosen")),"any")).
        fields:add(pos_om_field("inclination","degrees","Inclination",0,0,180,list("plane","chosen"))).
    }
    if key = "split_burn" {
        set note_text to "Replaces the next node with shorter burns, one each time you pass the burn point.".
        fields:add(pos_om_field("passes","integer","Number of burns",3,2,8)).
        set action to "Split the burn".
    }
    if key = "rcs" {
        set note_text to "Trims one apsis with RCS thrusters along the flight path. Starts at once; no node is created.".
        fields:add(pos_om_choice("apsis","Trim",list(list("Apoapsis","apoapsis"),list("Periapsis","periapsis")),"apoapsis")).
        fields:add(pos_om_field("apoapsis","km","New apoapsis",ship:apoapsis,0,soi_top,list("apsis","apoapsis"))).
        fields:add(pos_om_field("periapsis","km","New periapsis",ship:periapsis,0,soi_top,list("apsis","periapsis"))).
        fields:add(pos_om_field("tolerance","meters","Stop within",50,1,10000)).
        set action to "Start RCS trim".
    }
    return lex("key",key,"title",pos_om_label(key),"note",note_text,"fields",fields,"action",action).
}

// ---- field widgets ------------------------------------------------------------------

function pos_om_field_initial_text {
    parameter field.
    local initial is field["initial"].
    local kind is field["kind"].
    // Digits that matter: 1 m in an altitude, 0.01 in an angle.
    if kind = "km" { return ""+round(initial/1000,3). }
    if kind = "time" { return pos_om_time_text(initial,true). }
    if kind = "degrees" { return ""+round(initial,2). }
    return ""+initial.
}

// Row for one field. The stored text of the last use wins over the default.
function pos_om_add_field {
    parameter panel, field, remembered.
    local caption_width is 200.
    local control_width is 350.
    local row is pos_gui_row(panel,field["label"],caption_width).
    set row["caption"]:style:fontsize to 13.
    local control is lex("field",field,"row",row["row"],"widget",0,"radio",false,"shown",true).
    if field["kind"] = "choice" or field["kind"] = "target" {
        local names is list().
        local selected is 0.
        local wanted is field["initial"].
        if remembered:haskey(field["key"]) { set wanted to remembered[field["key"]]. }
        if field["kind"] = "target" { names:add("Choose a target"). }
        for option in field["options"] {
            names:add(option[0]).
            local option_value is option[1].
            if field["kind"] = "target" { set option_value to option[1]:name. }
            if (""+option_value) = (""+wanted) { set selected to names:length-1. }
        }
        if field["kind"] = "choice" and names:length <= 3 {
            set control["radio"] to true.
            set control["widget"] to pos_gui_radio(row["row"],names,selected,control_width).
            // As high as a popup, with air so that two choices do not merge.
            for option_button in control["widget"]:widgets {
                set option_button:style:height to 24.
                set option_button:style:margin:v to 3.
            }
        } else {
            set control["widget"] to pos_gui_popup(row["row"],names,control_width).
            set control["widget"]:index to selected.
        }
    } else {
        local initial_text is pos_om_field_initial_text(field).
        if remembered:haskey(field["key"]) { set initial_text to remembered[field["key"]]. }
        local text_box is row["row"]:addtextfield(initial_text).
        set text_box:style:width to 130.
        set control["widget"] to text_box.
        local units is lex("km","km","meters","m","time","d h m s, or minutes","degrees","deg","number","","integer","").
        local unit_label is row["row"]:addlabel(units[field["kind"]]).
        pos_gui_label_style(unit_label,12,"left",true).
        set unit_label:style:wordwrap to false.
    }
    return control.
}

// Raw content of a control as text: the option number, or what is typed.
function pos_om_control_text {
    parameter control.
    if control["radio"] {
        local option_index is 0.
        for option_button in control["widget"]:widgets {
            if option_button:pressed { return ""+option_index. }
            set option_index to option_index+1.
        }
        return "0".
    }
    if control["field"]["kind"] = "choice" or control["field"]["kind"] = "target" {
        return ""+control["widget"]:index.
    }
    return control["widget"]:text.
}

function pos_om_control_choice {
    parameter control.
    local options is control["field"]["options"].
    local option_index is pos_om_control_text(control):tonumber(0).
    if option_index < 0 or option_index >= options:length { set option_index to 0. }
    return options[option_index][1].
}

// Show the rows that apply to the current choices and hide the others.
function pos_om_apply_visibility {
    parameter controls.
    for control in controls {
        local condition is control["field"]["shown_for"].
        local applies is true.
        if condition:length > 0 {
            set applies to false.
            for other in controls {
                if other["field"]["key"] = condition[0] {
                    local other_value is pos_om_control_choice(other).
                    for condition_index in range(1,condition:length) {
                        if condition[condition_index] = other_value { set applies to true. }
                    }
                }
            }
        }
        if applies <> control["shown"] {
            set control["shown"] to applies.
            set control["row"]:visible to applies.
        }
    }
}

// Range in the unit the pilot types.
function pos_om_range_text {
    parameter field.
    local kind is field["kind"].
    if kind = "time" {
        if field["high"] >= 1e9 { return "at least "+pos_om_time_text(field["low"],true). }
        return "from "+pos_om_time_text(field["low"],true)+" to "+pos_om_time_text(field["high"],true).
    }
    local unit_text is "".
    local scale is 1.
    if kind = "km" { set unit_text to " km". set scale to 1000. }
    if kind = "meters" { set unit_text to " m". }
    if kind = "degrees" { set unit_text to " degrees". }
    local low_text is ""+round(field["low"]/scale,3).
    if field["high"] >= 1e10 { return "at least "+low_text+unit_text. }
    return "from "+low_text+" to "+round(field["high"]/scale,3)+unit_text.
}

// Values of the visible fields, or the first problem in plain words.
function pos_om_read_fields {
    parameter controls.
    local values is lex().
    for control in controls {
        if control["shown"] {
            local field is control["field"].
            local kind is field["kind"].
            local value is 0.
            if kind = "choice" { set value to pos_om_control_choice(control). }
            else if kind = "target" {
                local option_index is pos_om_control_text(control):tonumber(0).
                if option_index < 1 { return lex("error","Choose a target first.","values",values). }
                set value to field["options"][option_index-1][1].
                set values["target_name"] to value:name.
            } else {
                local typed is pos_om_control_text(control).
                local number is -1e30.
                if kind = "time" {
                    set number to pos_om_parse_time(typed).
                    if number < 0 {
                        return lex("error",field["label"]+": enter a time like 1h 30m, or minutes.","values",values).
                    }
                } else {
                    set number to pos_om_parse_number(typed).
                    if number <= -1e29 { return lex("error",field["label"]+": enter a number.","values",values). }
                    if kind = "km" { set number to number*1000. }
                }
                if kind = "integer" and number <> round(number) {
                    return lex("error",field["label"]+": enter a whole number.","values",values).
                }
                // Half a typed digit of slack: a default shown with 3 decimals must pass.
                local slack is 0.
                if kind = "km" { set slack to 1. }
                if kind = "time" { set slack to 0.5. }
                if number < field["low"]-slack or number > field["high"]+slack {
                    return lex("error",field["label"]+": must be "+pos_om_range_text(field)+".","values",values).
                }
                set value to number.
            }
            set values[field["key"]] to value.
        }
    }
    return lex("error","","values",values).
}

// Keep what was typed for the next time this maneuver is opened.
function pos_om_remember {
    parameter key, controls.
    local texts is lex().
    for control in controls {
        if control["shown"] {
            local field is control["field"].
            if field["kind"] = "choice" { set texts[field["key"]] to pos_om_control_choice(control). }
            else if field["kind"] = "target" {
                local option_index is pos_om_control_text(control):tonumber(0).
                if option_index > 0 { set texts[field["key"]] to field["options"][option_index-1][1]:name. }
            } else { set texts[field["key"]] to pos_om_control_text(control). }
        }
    }
    set pos_om_memory[key] to texts.
}

function pos_om_recall {
    parameter key.
    if pos_om_memory["body"] <> ship:body:name {
        pos_om_memory:clear().
        set pos_om_memory["body"] to ship:body:name.
    }
    if pos_om_memory:haskey(key) { return pos_om_memory[key]. }
    return lex().
}

// ---- input window ----------------------------------------------------------------------

// Input window of one maneuver. planner(key, values) returns a planner result
// (ok, reason, burns, notes); estimator(key, values) returns lex("error", text,
// "lines", list(list(caption, text), ...)) and must be cheap. On a planner
// failure the window stays open with the reason. Returns lex("action","back")
// or lex("action","planned","values",...,"plan",...).
function pos_om_input_window {
    parameter key, planner, estimator.
    local spec is pos_om_spec(key).
    local result is lex("action","back","values",lex(),"plan",0).
    local panel is pos_gui_new(592,200).
    pos_gui_title(panel,spec["title"]).
    local orbit_label is panel:addlabel(pos_om_orbit_line()).
    set orbit_label:style:wordwrap to false.
    pos_gui_label_style(orbit_label,12).
    if spec["note"] <> "" { pos_gui_note(panel,spec["note"]). }
    local controls is list().
    local remembered is pos_om_recall(key).
    for field in spec["fields"] { controls:add(pos_om_add_field(panel,field,remembered)). }
    pos_om_apply_visibility(controls).
    pos_gui_section(panel,"Estimate").
    local estimate_rows is list().
    for row_index in range(0,5) {
        estimate_rows:add(pos_gui_table_row(panel,list("",""),list(110,440))).
    }
    local message is pos_gui_message(panel).
    local button_row is panel:addhlayout().
    set button_row:style:margin:top to 8.
    local plan_button is button_row:addbutton(spec["action"]).
    local reset_button is button_row:addbutton("Reset values").
    local back_button is button_row:addbutton("Back to menu").
    local pressed is "".
    set plan_button:onclick to { set pressed to "plan". }.
    set reset_button:onclick to { set pressed to "reset". }.
    set back_button:onclick to { set pressed to "back". }.

    local seen is "".
    local check_at is 0.
    local next_orbit is time:seconds+1.
    local estimate_ready is false.
    local finished is false.
    local untouched is "".
    panel:show().
    until finished {
        // Polling the controls needs no callback per widget and also sees
        // values set by a script.
        local content is "".
        for control in controls { set content to content+pos_om_control_text(control)+"|". }
        if content <> seen {
            set seen to content.
            if untouched = "" { set untouched to content. }
            pos_om_apply_visibility(controls).
            set check_at to time:seconds+0.3.
            set estimate_ready to false.
        }
        if pressed = "" and not estimate_ready and time:seconds >= check_at {
            set estimate_ready to true.
            local reading is pos_om_read_fields(controls).
            local problem is reading["error"].
            local lines is list().
            if problem = "" {
                local estimate is estimator(key,reading["values"]).
                set problem to estimate["error"].
                set lines to estimate["lines"].
            }
            // Defaults that ask for no change are a hint, not a mistake.
            set message:style:textcolor to pos_gui_colour(choose "command" if content = untouched else "warning").
            pos_gui_write(message,problem).
            for row_index in range(0,estimate_rows:length) {
                local row_used is row_index < lines:length.
                if row_used {
                    pos_gui_write(estimate_rows[row_index]["cells"][0],lines[row_index][0]).
                    pos_gui_write(estimate_rows[row_index]["cells"][1],lines[row_index][1]).
                }
                if estimate_rows[row_index]["row"]:visible <> row_used {
                    set estimate_rows[row_index]["row"]:visible to row_used.
                }
            }
        }
        if time:seconds >= next_orbit {
            set next_orbit to time:seconds+1.
            pos_gui_write(orbit_label,pos_om_orbit_line()).
            // Burn countdowns and burn positions move with the ship.
            if check_at > 0 and time:seconds > check_at+5 {
                set check_at to time:seconds.
                set estimate_ready to false.
            }
        }
        if pressed = "back" { set finished to true. }
        if pressed = "reset" {
            set pressed to "".
            if pos_om_memory:haskey(key) { pos_om_memory:remove(key). }
            set result["action"] to "reset".
            set finished to true.
        }
        if pressed = "plan" {
            local reading is pos_om_read_fields(controls).
            if reading["error"] <> "" {
                set message:style:textcolor to pos_gui_colour("warning").
                pos_gui_write(message,reading["error"]).
            }
            else {
                pos_om_remember(key,controls).
                set plan_button:enabled to false.
                set reset_button:enabled to false.
                set back_button:enabled to false.
                pos_gui_write(message,"Computing...").
                local planning is true.
                local planning_since is time:seconds.
                // The planner blocks this loop, so a trigger shows that it works.
                when true then {
                    if not planning { return false. }
                    if time:seconds >= planning_since+1 {
                        pos_gui_write(message,"Computing... "+round(time:seconds-planning_since)+" s").
                    }
                    return planning.
                }
                wait 0.05.
                local plan is planner(key,reading["values"]).
                set planning to false.
                wait 0.
                if plan["ok"] {
                    set result["action"] to "planned".
                    set result["values"] to reading["values"].
                    set result["plan"] to plan.
                    set finished to true.
                } else {
                    set message:style:textcolor to pos_gui_colour("warning").
                    pos_gui_write(message,plan["reason"]).
                    set plan_button:enabled to true.
                    set reset_button:enabled to true.
                    set back_button:enabled to true.
                    // Keep the reason on screen until an input changes.
                    set estimate_ready to true.
                    set check_at to 0.
                }
            }
            set pressed to "".
        }
        if not finished { wait 0.1. }
    }
    panel:dispose().
    if result["action"] = "reset" { return pos_om_input_window(key,planner,estimator). }
    return result.
}

// ---- review window -------------------------------------------------------------------------

// Encounter that follows an orbit: list(body name, periapsis) or an empty list.
function pos_om_encounter_after {
    parameter some_orbit.
    if not some_orbit:hasnextpatch { return list(). }
    local next_orbit is some_orbit:nextpatch.
    return list(next_orbit:body:name,next_orbit:periapsis).
}

// Column of the before/after table for one orbit.
function pos_om_orbit_column {
    parameter some_orbit.
    local column is list().
    if some_orbit:eccentricity < 1 {
        column:add(pos_om_km_text(some_orbit:apoapsis)).
    } else { column:add("escapes"). }
    column:add(pos_om_km_text(some_orbit:periapsis)).
    column:add(pos_gui_fixed(some_orbit:inclination,2)+" deg").
    if some_orbit:eccentricity < 1 { column:add(pos_om_time_text(some_orbit:period)). }
    else { column:add("-"). }
    local next_meeting is pos_om_encounter_after(some_orbit).
    if next_meeting:length > 0 {
        column:add(next_meeting[0]).
        column:add(pos_om_km_text(next_meeting[1])).
    } else {
        column:add("none").
        column:add("-").
    }
    return column.
}

// Review of the given nodes, first to last. budget holds the available delta-v
// and burn figures per node (see pos_om_burn_figures); warnings is a list of
// texts. buttons lists the offered decisions as list(text, decision). Returns
// the decision, or "missing" when a node disappeared meanwhile.
function pos_om_review_window {
    parameter title, notes, nodes, buttons, analyse.
    local panel is pos_gui_new(700,160).
    pos_gui_title(panel,title).
    for note_text in notes { pos_gui_note(panel,note_text). }
    local column_widths is list(170,220,220).
    pos_gui_table_row(panel,list("","Now","After "+(choose "the burn" if nodes:length = 1 else "all burns")),column_widths,true).
    local orbit_rows is list().
    for caption_text in list("Apoapsis","Periapsis","Inclination","Period","Next encounter","  its periapsis") {
        orbit_rows:add(pos_gui_table_row(panel,list(caption_text,"",""),column_widths)).
    }
    pos_gui_section(panel,choose "Burn" if nodes:length = 1 else "Burns, in order").
    local burn_widths is list(150,110,110,110,150).
    pos_gui_table_row(panel,list("","In","Delta-v","Duration","Orbit after, km"),burn_widths,true).
    local burn_rows is list().
    for burn_node in nodes { burn_rows:add(pos_gui_table_row(panel,list("","","","",""),burn_widths)). }
    local budget_label is panel:addlabel("").
    set budget_label:style:wordwrap to false.
    set budget_label:style:margin:top to 8.
    pos_gui_label_style(budget_label,13).
    local warning_label is pos_gui_message(panel).
    set warning_label:style:fontsize to 13.
    local decision is "".
    local button_row is panel:addhlayout().
    set button_row:style:margin:top to 8.
    local button_widgets is lex().
    for button_entry in buttons {
        local button_decision is button_entry[1].
        local decision_button is button_row:addbutton(button_entry[0]).
        set decision_button:onclick to { set decision to button_decision. }.
        button_widgets:add(button_decision,decision_button).
    }
    local next_refresh is 0.
    panel:show().
    until decision <> "" {
        local present is 0.
        for burn_node in nodes {
            for candidate in allnodes { if candidate = burn_node { set present to present+1. } }
        }
        if present < nodes:length { set decision to "missing". }
        else if time:seconds >= next_refresh {
            set next_refresh to time:seconds+1.
            local analysis is analyse(nodes).
            local now_column is pos_om_orbit_column(ship:orbit).
            local after_column is pos_om_orbit_column(nodes[nodes:length-1]:orbit).
            for row_index in range(0,orbit_rows:length) {
                pos_gui_write(orbit_rows[row_index]["cells"][1],now_column[row_index]).
                pos_gui_write(orbit_rows[row_index]["cells"][2],after_column[row_index]).
            }
            local encounter_used is now_column[4] <> "none" or after_column[4] <> "none".
            for row_index in range(4,6) {
                if orbit_rows[row_index]["row"]:visible <> encounter_used {
                    set orbit_rows[row_index]["row"]:visible to encounter_used.
                }
            }
            for burn_index in range(0,nodes:length) {
                local cells is burn_rows[burn_index]["cells"].
                local figures is analysis["burns"][burn_index].
                pos_gui_write(cells[0],figures["label"]).
                pos_gui_write(cells[1],pos_om_time_text(nodes[burn_index]:eta)).
                pos_gui_write(cells[2],pos_gui_fixed(figures["dv"],1)+" m/s").
                pos_gui_write(cells[3],figures["duration_text"]).
                pos_gui_write(cells[4],figures["orbit_text"]).
            }
            pos_gui_write(budget_label,analysis["budget_text"]).
            local warning_text is "".
            for warning in analysis["warnings"] {
                if warning_text <> "" { set warning_text to warning_text+char(10). }
                set warning_text to warning_text+warning.
            }
            pos_gui_write(warning_label,warning_text).
            if button_widgets:haskey("split") and button_widgets["split"]:visible <> analysis["long_burn"] {
                set button_widgets["split"]:visible to analysis["long_burn"].
            }
        }
        if decision = "" { wait 0.1. }
    }
    panel:dispose().
    return decision.
}
