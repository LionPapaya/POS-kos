// Passive inputs only: no node creation, logging or control calls.
// The orbital maneuver windows are in maneuver_windows.ks.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").

function vacuum_target_input {
    parameter target_lat, target_lng.
    local result is lex("valid",false,"lat",0,"lng",0).
    local dialog is pos_gui_new(440).
    pos_gui_title(dialog,"PDI landing coordinates").
    local lat_row is pos_gui_row(dialog,"Latitude (-90..90)",190).
    local lat_field is lat_row["row"]:addtextfield("").
    local lng_row is pos_gui_row(dialog,"Longitude (-180..180)",190).
    local lng_field is lng_row["row"]:addtextfield("").
    if target_lat <> "ASK" { set lat_field:text to target_lat:tostring. }
    if target_lng <> "ASK" { set lng_field:text to target_lng:tostring. }
    local message is pos_gui_message(dialog).
    local done is false.
    local buttons is pos_gui_buttons(dialog,"Use landing site","Cancel").
    set buttons["primary"]:onclick to {
        local lat_value is lat_field:text:tonumber(-9999).
        local lng_value is lng_field:text:tonumber(-9999).
        if abs(lat_value) <= 90 and abs(lng_value) <= 180 {
            set result["lat"] to lat_value.
            set result["lng"] to lng_value.
            set result["valid"] to true.
            set done to true.
        } else { set message:text to "Enter valid numeric latitude and longitude.". }
    }.
    set buttons["secondary"]:onclick to { set done to true. }.
    dialog:show().
    wait until done.
    dialog:dispose().
    return result.
}
