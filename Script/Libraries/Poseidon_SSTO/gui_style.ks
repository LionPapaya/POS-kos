// Shared Phosphor presentation. Colours distinguish captions, live values, commands and alerts.
// Apply once when constructing a panel; flight loops only update values.
function pos_gui_font {
    if not (defined pos_gui_font_name) {
        global pos_gui_font_name is "".
        list fonts in available_fonts.
        for face_name in list("DejaVu Sans Mono", "Consolas", "Menlo", "Liberation Mono", "Courier New") {
            if available_fonts:contains(face_name) {
                set pos_gui_font_name to face_name.
                break.
            }
        }
    }
    return pos_gui_font_name.
}

function pos_gui_colour {
    parameter role.
    if role = "caption" { return RGBA(0.235,0.878,0.235,1). }
    if role = "command" { return RGBA(0.941,0.847,0.251,1). }
    if role = "warning" { return RGBA(1,0.42,0.38,1). }
    return RGBA(0.722,1,0.722,1).
}

function pos_gui_window_style {
    parameter panel, panel_width.
    set panel:style:width to panel_width.
    set panel:style:bg to "Libraries/gui_images/ascent_window.png".
    set panel:style:border:h to 1. set panel:style:border:v to 1.
    set panel:style:padding:h to 16.
    set panel:style:padding:v to 16.
    // Skin defaults are copied by subsequently created widgets. This also
    // styles popup lists, which have their own window and item styles.
    local phosphor_font is pos_gui_font().
    set panel:skin:label:font to phosphor_font.
    set panel:skin:label:fontsize to 14.
    set panel:skin:label:textcolor to pos_gui_colour("live").
    for control_style in list(panel:skin:button,panel:skin:textfield,
        panel:skin:popupmenu,panel:skin:popupmenuitem,panel:skin:toggle) {
        set control_style:font to phosphor_font.
        set control_style:fontsize to 13.
        set control_style:bg to "Libraries/gui_images/ascent_control.png".
        set control_style:textcolor to pos_gui_colour("live").
        set control_style:hover:bg to "Libraries/gui_images/ascent_track.png".
        set control_style:hover:textcolor to pos_gui_colour("live").
        set control_style:active:bg to "Libraries/gui_images/ascent_selected.png".
        set control_style:active:textcolor to pos_gui_colour("command").
        set control_style:focused:bg to "Libraries/gui_images/ascent_track.png".
        set control_style:focused:textcolor to pos_gui_colour("live").
        set control_style:on:bg to "Libraries/gui_images/ascent_selected.png".
        set control_style:on:textcolor to pos_gui_colour("command").
    }
    for control_style in list(panel:skin:button,panel:skin:toggle,panel:skin:popupmenuitem) {
        for on_state in list(control_style:hover_on,control_style:active_on,control_style:focused_on) {
            set on_state:bg to "Libraries/gui_images/ascent_selected.png".
            set on_state:textcolor to pos_gui_colour("command").
        }
    }
    // KSP's own toggle keeps a 40 pixel corner, which would be drawn over the next row.
    set panel:skin:toggle:border:h to 1. set panel:skin:toggle:border:v to 1.
    set panel:skin:popupwindow:bg to "Libraries/gui_images/ascent_window.png".
    set panel:skin:popupwindow:border:h to 1. set panel:skin:popupwindow:border:v to 1.
}

function pos_gui_label_style {
    parameter label_widget, text_size is 14, text_align is "left", muted_text is false.
    set label_widget:style:font to pos_gui_font().
    set label_widget:style:fontsize to text_size.
    set label_widget:style:align to text_align.
    set label_widget:style:textcolor to pos_gui_colour("live").
    if muted_text { set label_widget:style:textcolor to pos_gui_colour("caption"). }
}

// Passive phase indicators. They identify the page the guidance program is
// displaying; they do not command a phase change.
function pos_gui_page_strip {
    parameter parent_box, page_names.
    local strip_row is parent_box:addhlayout().
    local indicators is lex().
    for page_name in page_names {
        local indicator is strip_row:addlabel(page_name).
        set indicator:style:width to 630/page_names:length.
        set indicator:style:height to 22.
        set indicator:style:wordwrap to false.
        set indicator:style:bg to "Libraries/gui_images/ascent_control.png".
        pos_gui_label_style(indicator,11,"center").
        indicators:add(page_name,indicator).
    }
    return indicators.
}

function pos_gui_select_page {
    parameter indicators, selected_name.
    for page_name in indicators:keys {
        local indicator is indicators[page_name].
        set indicator:style:bg to "Libraries/gui_images/ascent_control.png".
        set indicator:style:textcolor to pos_gui_colour("live").
        if page_name = selected_name {
            set indicator:style:bg to "Libraries/gui_images/ascent_selected.png".
            set indicator:style:textcolor to pos_gui_colour("command").
        }
    }
}

// ---- Shared window kit -------------------------------------------------
// Every dialog and telemetry panel is built from these helpers so titles,
// notes, validation text and button rows look and behave the same.
// kOS centres a new window horizontally but starts its top edge at mid-screen,
// so a tall panel runs off a 1080p display. Set the top edge explicitly.

// Create a styled window. top_pixels < 0 keeps the kOS default placement.
function pos_gui_new {
    parameter panel_width, top_pixels is -1.
    local panel is gui(panel_width).
    pos_gui_window_style(panel,panel_width).
    if top_pixels >= 0 { set panel:y to top_pixels. }
    return panel.
}

// Bold title above a thin rule. Titles never wrap: choose a width that fits.
function pos_gui_title {
    parameter panel, title_text, text_size is 18.
    local title_label is panel:addlabel("<b>"+title_text+"</b>").
    // The style's size sets the label's height; a <size> tag alone is cut off below.
    set title_label:style:fontsize to text_size.
    set title_label:style:wordwrap to false.
    pos_gui_rule(panel).
    return title_label.
}

// One-pixel divider in the panel palette.
function pos_gui_rule {
    parameter parent_box.
    local rule_box is parent_box:addvlayout().
    set rule_box:style:height to 1. set rule_box:style:vstretch to false.
    set rule_box:style:margin:v to 4. set rule_box:style:padding:v to 0.
    set rule_box:style:bg to "Libraries/gui_images/ascent_track.png".
    // KSP's own box corner would be drawn over the title and the next row.
    set rule_box:style:border:h to 0. set rule_box:style:border:v to 0.
    return rule_box.
}

// Wrapped explanatory text in the muted colour.
function pos_gui_note {
    parameter parent_box, note_text.
    local note_label is parent_box:addlabel(note_text).
    set note_label:style:wordwrap to true.
    pos_gui_label_style(note_label,12,"left",true).
    return note_label.
}

// Validation / status line. Empty until a callback fills it.
function pos_gui_message {
    parameter parent_box.
    local message_label is parent_box:addlabel("").
    set message_label:style:wordwrap to true.
    set message_label:style:fontsize to 12.
    set message_label:style:textcolor to pos_gui_colour("warning").
    return message_label.
}

// Caption on the left, a label of fixed width, then the control that follows.
// Returns the caption label; the caller adds the control to the returned row.
function pos_gui_row {
    parameter parent_box, caption_text, caption_width.
    local row_layout is parent_box:addhlayout().
    local caption_label is row_layout:addlabel(caption_text).
    set caption_label:style:width to caption_width.
    set caption_label:style:wordwrap to false.
    pos_gui_label_style(caption_label,12,"left",true).
    return lex("row",row_layout,"caption",caption_label).
}

// Popup menu with its options, a fixed width and the first option selected.
function pos_gui_popup {
    parameter parent_box, option_names, menu_width.
    local menu is parent_box:addpopupmenu().
    set menu:style:width to menu_width.
    set menu:style:wordwrap to false.
    for option_name in option_names { menu:addoption(option_name). }
    set menu:index to 0.
    return menu.
}

// Checkbox whose highlight lines up with the panel content instead of
// sticking out to the left of it.
function pos_gui_checkbox {
    parameter parent_box, box_text, box_state.
    local box_widget is parent_box:addcheckbox(box_text,box_state).
    set box_widget:style:overflow:left to 0.
    set box_widget:style:overflow:right to 0.
    set box_widget:style:overflow:top to 0.
    set box_widget:style:overflow:bottom to 0.
    set box_widget:style:wordwrap to false.
    return box_widget.
}

// Primary and secondary action side by side.
function pos_gui_buttons {
    parameter panel, primary_text, secondary_text.
    local button_row is panel:addhlayout().
    set button_row:style:margin:top to 6.
    local primary_button is button_row:addbutton(primary_text).
    local secondary_button is button_row:addbutton(secondary_text).
    return lex("primary",primary_button,"secondary",secondary_button).
}

// Read-only lamps for the protection states already reported by the DAP.
// Neither lamp acknowledges or resets a controller state.
function pos_gui_annunciators {
    parameter parent_box.
    local lamp_row is parent_box:addhlayout().
    local gpws_lamp is lamp_row:addlabel("").
    local protection_lamp is lamp_row:addlabel("").
    for lamp_widget in list(gpws_lamp,protection_lamp) {
        set lamp_widget:style:width to 310.
        set lamp_widget:style:bg to "Libraries/gui_images/ascent_panel.png".
        set lamp_widget:style:align to "center".
        set lamp_widget:style:wordwrap to false.
        pos_gui_label_style(lamp_widget,12,"center",true).
    }
    return lex("gpws",gpws_lamp,"protection",protection_lamp).
}

function pos_gui_lamp {
    parameter lamp_widget, caption_text, state_text, colour_role.
    local lamp_text is caption_text+"   "+state_text.
    if lamp_widget:text = lamp_text { return. }
    set lamp_widget:text to lamp_text.
    set lamp_widget:style:textcolor to pos_gui_colour(colour_role).
}

function pos_gui_update_annunciators {
    parameter lamps.
    local terrain_mode is "--".
    local protection_mode is "--".
    if defined dap and dap:haskey("envelope") {
        local envelope_state is dap["envelope"].
        if envelope_state:haskey("terrain_state") { set terrain_mode to envelope_state["terrain_state"]. }
        if envelope_state:haskey("state") { set protection_mode to envelope_state["state"]. }
    }
    local terrain_colour is "caption".
    if terrain_mode = "caution" { set terrain_colour to "command". }
    if terrain_mode = "pullup" { set terrain_colour to "warning". }
    local protection_colour is "caption".
    if protection_mode <> "--" and protection_mode <> "normal" and protection_mode <> "nominal" {
        set protection_colour to "command".
    }
    if protection_mode = "terrain_pullup" or protection_mode = "upset_pullup" or protection_mode = "upset_zero_aoa" {
        set protection_colour to "warning".
    }
    pos_gui_lamp(lamps["gpws"],"GPWS",terrain_mode,terrain_colour).
    pos_gui_lamp(lamps["protection"],"PROTECTION",protection_mode,protection_colour).
}

// ---- Forms and tables --------------------------------------------------

// Number text with a fixed count of decimals: pos_gui_fixed(5,1) is "5.0".
function pos_gui_fixed {
    parameter number, places is 0.
    local scaled is round(abs(number)*10^places).
    local whole is floor(scaled/10^places).
    local number_text is ""+whole.
    if places > 0 {
        local decimals is ""+round(scaled-whole*10^places).
        until decimals:length >= places { set decimals to "0"+decimals. }
        set number_text to number_text+"."+decimals.
    }
    if number < 0 and scaled > 0 { return "-"+number_text. }
    return number_text.
}

// Write a label only when its text changed; a write costs a window layout.
function pos_gui_write {
    parameter label_widget, label_text.
    if label_widget:text <> label_text { set label_widget:text to label_text. }
}

// Heading above a group of rows.
function pos_gui_section {
    parameter parent_box, heading_text.
    local heading_label is parent_box:addlabel("<b>"+heading_text+"</b>").
    set heading_label:style:wordwrap to false.
    set heading_label:style:margin:top to 10.
    pos_gui_label_style(heading_label,13,"left",false).
    pos_gui_rule(parent_box).
    return heading_label.
}

// One table row of fixed-width labels. The first column is a caption, the rest
// are live values. Every row built with the same widths lines up.
function pos_gui_table_row {
    parameter parent_box, cell_texts, cell_widths, muted_row is false.
    local row_layout is parent_box:addhlayout().
    local cells is list().
    for cell_index in range(0,cell_texts:length) {
        local cell is row_layout:addlabel(cell_texts[cell_index]).
        set cell:style:width to cell_widths[cell_index].
        set cell:style:wordwrap to false.
        set cell:style:margin:v to 2.
        pos_gui_label_style(cell,13,"left",muted_row or cell_index = 0).
        cells:add(cell).
    }
    return lex("row",row_layout,"cells",cells).
}

// Side-by-side choice of which exactly one is active.
function pos_gui_radio {
    parameter parent_box, option_names, selected_index, total_width.
    local radio_box is parent_box:addhlayout().
    local option_index is 0.
    for option_name in option_names {
        local option_button is radio_box:addradiobutton(option_name,option_index = selected_index).
        set option_button:style:width to floor(total_width/option_names:length)-4.
        set option_button:style:align to "center".
        set option_button:style:wordwrap to false.
        set option_button:style:overflow:left to 0.
        set option_button:style:overflow:right to 0.
        set option_button:style:overflow:top to 0.
        set option_button:style:overflow:bottom to 0.
        set option_button:style:padding:left to 4.
        set option_button:style:padding:right to 4.
        set option_index to option_index+1.
    }
    return radio_box.
}
