// Fixed-size instrument page: a black screen in a grey panel, with every text
// and symbol placed at its own pixel.
//
// Each widget sits in a 1x1 px cell, so it takes 1 px of the page's flow and
// its margins alone say where it is drawn. Moving a symbol is two writes and
// never disturbs another one. The cells are grouped in 1x1 nests, which keeps
// that flow offset below 30 px anywhere on the page. A widget hides its label,
// not its cell, because a hidden cell would lift every later one by 1 px.
//
// Captions, axes and frames belong in the page artwork
// (tools/build_ascent_gui_assets.py): they then cost no opcodes in flight.
RUNONCEPATH("0:/Libraries/Poseidon_SSTO/gui_style.ks").

global pos_page_art is "Libraries/gui_images/page_".
global pos_page_nest_size is 20.

function pos_page_flat {
    parameter widget, widget_width, widget_height.
    set widget:style:margin:h to 0. set widget:style:margin:v to 0.
    set widget:style:padding:h to 0. set widget:style:padding:v to 0.
    set widget:style:width to widget_width. set widget:style:height to widget_height.
    set widget:style:hstretch to false. set widget:style:vstretch to false.
}

// 9-slice background with a 2 px drawn edge.
function pos_page_edge {
    parameter target_style, image_name.
    set target_style:bg to pos_page_art+image_name+".png".
    set target_style:border:h to 2. set target_style:border:v to 2.
}

// The grey panel look for a window. Call before its first widget: a skin
// change reaches only widgets made after it.
function pos_page_window {
    parameter panel, panel_width.
    pos_gui_window_style(panel,panel_width).
    pos_page_edge(panel:style,"panel").
    set panel:style:padding:h to 6. set panel:style:padding:v to 6.
    local off_text is RGBA(0.788,0.804,0.820,1).
    local lit_text is RGBA(0.949,0.757,0.306,1).
    for control_style in list(panel:skin:button,panel:skin:popupmenu,panel:skin:toggle) {
        pos_page_edge(control_style,"button").
        set control_style:textcolor to off_text.
        for plain_state in list(control_style:hover,control_style:focused) {
            set plain_state:bg to pos_page_art+"button_hover.png".
            set plain_state:textcolor to off_text.
        }
        for lit_state in list(control_style:active,control_style:on) {
            set lit_state:bg to pos_page_art+"button_on.png".
            set lit_state:textcolor to lit_text.
        }
    }
    for control_style in list(panel:skin:button,panel:skin:toggle) {
        for lit_state in list(control_style:hover_on,control_style:active_on,control_style:focused_on) {
            set lit_state:bg to pos_page_art+"button_on.png".
            set lit_state:textcolor to lit_text.
        }
    }
}

// One row of page names across the page. Shows the page; commands nothing.
function pos_page_strip {
    parameter parent_box, page_names, cell_width.
    local strip_row is parent_box:addhlayout().
    pos_page_flat(strip_row,0,24).
    local indicators is lex().
    for page_name in page_names {
        local indicator is strip_row:addlabel(page_name).
        pos_page_flat(indicator,cell_width,24).
        set indicator:style:wordwrap to false.
        pos_gui_label_style(indicator,12,"center").
        pos_page_edge(indicator:style,"button").
        set indicator:style:textcolor to RGBA(0.788,0.804,0.820,1).
        indicators:add(page_name,indicator).
    }
    return lex("row",strip_row,"cells",indicators,"selected","").
}

function pos_page_strip_select {
    parameter strip, page_name.
    if strip["selected"] = page_name { return. }
    for cell_name in list(strip["selected"],page_name) {
        if strip["cells"]:haskey(cell_name) {
            local cell_style is strip["cells"][cell_name]:style.
            set cell_style:bg to pos_page_art+"button.png".
            set cell_style:textcolor to RGBA(0.788,0.804,0.820,1).
            if cell_name = page_name {
                set cell_style:bg to pos_page_art+"button_on.png".
                set cell_style:textcolor to RGBA(0.949,0.757,0.306,1).
            }
        }
    }
    set strip["selected"] to page_name.
}

function pos_page_new {
    parameter parent_box, page_width, page_height, image_name.
    // The clear gap above the screen.
    pos_page_flat(parent_box:addlabel(""),page_width,8).
    local page_box is parent_box:addvlayout().
    pos_page_flat(page_box,page_width,page_height).
    set page_box:style:bg to pos_page_art+image_name+".png".
    return lex("box",page_box,"nest",0,"nests",0,"cells",pos_page_nest_size,"base",0,"sprites",list()).
}

// Cells that show and hide together, used like a page.
function pos_page_group {
    parameter page.
    local outer_nest is page["box"]:addvlayout().
    pos_page_flat(outer_nest,1,1).
    local inner_box is outer_nest:addvlayout().
    pos_page_flat(inner_box,1,1).
    local group is lex("box",inner_box,"nest",0,"nests",0,"cells",pos_page_nest_size,
        "base",page["nests"],"sprites",page["sprites"]).
    set page["nests"] to page["nests"]+1.
    // A page nest opened earlier is closed: its flow offset is already counted.
    set page["cells"] to pos_page_nest_size.
    return group.
}

function pos_page_cell {
    parameter page.
    if page["cells"] >= pos_page_nest_size {
        set page["nest"] to page["box"]:addvlayout().
        pos_page_flat(page["nest"],1,1).
        set page["nests"] to page["nests"]+1.
        set page["cells"] to 0.
    }
    local cell_box is page["nest"]:addvlayout().
    pos_page_flat(cell_box,1,1).
    // KSP ignores the set height of a box with nothing visible in it and uses
    // its padding, so this keeps the cell of a hidden label 1 px high.
    set cell_box:style:padding:bottom to 1.
    local flow_offset is page["base"]+page["nests"]-1+page["cells"].
    set page["cells"] to page["cells"]+1.
    return lex("label",cell_box:addlabel(""),"flow",flow_offset).
}

// A text at a fixed place: x, y is the top left corner of its field.
function pos_page_text {
    parameter page, field_x, field_y, field_width, field_height.
    parameter text_size is 14, text_align is "left", colour_role is "live".
    local cell is pos_page_cell(page).
    local text_label is cell["label"].
    pos_page_flat(text_label,field_width,field_height).
    set text_label:style:margin:left to field_x.
    set text_label:style:margin:top to field_y-cell["flow"].
    set text_label:style:wordwrap to false.
    pos_gui_label_style(text_label,text_size,text_align).
    set text_label:style:textcolor to pos_gui_colour(colour_role).
    return text_label.
}

// A symbol, hidden until it is moved somewhere.
function pos_page_sprite {
    parameter page, image_path, image_width, image_height.
    local cell is pos_page_cell(page).
    local symbol_label is cell["label"].
    pos_page_flat(symbol_label,image_width,image_height).
    set symbol_label:image to image_path.
    set symbol_label:visible to false.
    // The live margin object and the centring offsets, so a move needs no lookup.
    local sprite is lex("label",symbol_label,"margin",symbol_label:style:margin,"shown",false,
        "dx",0.5-image_width/2,"dy",0.5-image_height/2-cell["flow"]).
    page["sprites"]:add(sprite).
    return sprite.
}

// Centre a symbol on a page pixel. The caller keeps it inside the screen:
// kOS draws no clip.
function pos_page_move {
    parameter sprite, centre_x, centre_y.
    local sprite_margin is sprite["margin"].
    set sprite_margin:left to floor(centre_x+sprite["dx"]).
    set sprite_margin:top to floor(centre_y+sprite["dy"]).
    if not sprite["shown"] {
        set sprite["shown"] to true.
        set sprite["label"]:visible to true.
    }
}

function pos_page_hide {
    parameter sprite.
    if sprite["shown"] {
        set sprite["shown"] to false.
        set sprite["label"]:visible to false.
    }
}

function pos_page_hide_all {
    parameter page.
    for sprite in page["sprites"] { if sprite["shown"] { pos_page_hide(sprite). } }
}
