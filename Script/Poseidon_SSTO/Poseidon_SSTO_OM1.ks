// Orbital maneuvering: the menu, then the chosen maneuver, then the menu again
// until Close.
set CONFIG:IPU to 2000.
reset_sys().
nervson().
rapiersoff().
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/orbital_maneuver.ks").
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/rendezvous.ks").
flight_log_begin("orbital_maneuver").
local om_choice is "".
local om_status is lex("action","","text","","warning",false).
until om_choice = "close" {
    set om_choice to pos_om_menu(om_status["text"],om_status["warning"]).
    if om_choice = "rsvp" { set om_status to do_rsvp(). }
    else if om_choice <> "close" { set om_status to pos_om_run(om_choice). }
}
print "Orbital maneuvering closed.".

// RSVP is an independent planner that adds its own nodes; review them in order.
function do_rsvp {
    until false {
        local answer is pos_om_rsvp_window().
        if answer["action"] = "back" { return pos_om_outcome("back",""). }
        local outcome is pos_om_review_existing(true,answer["notes"],list("Departure","Arrival")).
        if outcome["action"] <> "back" { return outcome. }
    }
}
