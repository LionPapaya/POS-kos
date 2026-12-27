@lazyglobal off.

parameter export.
export("simplex_search", simplex_search@).

// Nelder-Mead minimization in two dimensions. A triangle of three points rolls
// downhill: the worst corner is reflected through the other two, stretched when
// that pays off and pulled in when it does not.
//
// The valleys of a porkchop plot run diagonally, as a later departure wants a
// later arrival. A triangle aligns itself with such a valley. Coordinate
// descent has to zigzag through it and needs about three times the evaluations.
//
// Parameters:
// cost [Delegate] Takes x and y, returns a scalar. Forbidden points must return
//   a high scalar too, so that the triangle moves away from them.
// x, y, f [Scalar] Starting point and its cost
// dx, dy [Scalar] Size of the first triangle
// tolerance [Scalar] Stop once the corners differ by less than this in cost
// limit [Scalar] Maximum number of evaluations
local function simplex_search {
    parameter cost, x, y, f, dx, dy, tolerance, limit.

    // Corner 0 is the best one, corner 2 the worst.
    local x0 is x.
    local y0 is y.
    local f0 is f.
    local x1 is x + dx.
    local y1 is y.
    local f1 is cost(x1, y1).
    local x2 is x.
    local y2 is y + dy.
    local f2 is cost(x2, y2).
    local evaluations is 2.
    local keep is 0.

    until false {
        if f2 < f1 {
            set keep to x1. set x1 to x2. set x2 to keep.
            set keep to y1. set y1 to y2. set y2 to keep.
            set keep to f1. set f1 to f2. set f2 to keep.
        }
        if f1 < f0 {
            set keep to x0. set x0 to x1. set x1 to keep.
            set keep to y0. set y0 to y1. set y1 to keep.
            set keep to f0. set f0 to f1. set f1 to keep.
        }
        if f2 < f1 {
            set keep to x1. set x1 to x2. set x2 to keep.
            set keep to y1. set y1 to y2. set y2 to keep.
            set keep to f1. set f1 to f2. set f2 to keep.
        }
        if f2 - f0 < tolerance or evaluations >= limit {
            break.
        }

        // Reflect the worst corner through the middle of the other two.
        local mx is (x0 + x1) / 2.
        local my is (y0 + y1) / 2.
        local xr is 2 * mx - x2.
        local yr is 2 * my - y2.
        local fr is cost(xr, yr).
        set evaluations to evaluations + 1.

        if fr < f0 {
            // Better than anything so far: go further that way.
            local xe is 2 * xr - mx.
            local ye is 2 * yr - my.
            local fe is cost(xe, ye).
            set evaluations to evaluations + 1.
            if fe < fr {
                set x2 to xe. set y2 to ye. set f2 to fe.
            }
            else {
                set x2 to xr. set y2 to yr. set f2 to fr.
            }
        }
        else if fr < f1 {
            set x2 to xr. set y2 to yr. set f2 to fr.
        }
        else {
            // Overshot: try half way, on the better side.
            if fr < f2 {
                set x2 to xr. set y2 to yr. set f2 to fr.
            }
            local xc is (mx + x2) / 2.
            local yc is (my + y2) / 2.
            local fc is cost(xc, yc).
            set evaluations to evaluations + 1.
            if fc < f2 {
                set x2 to xc. set y2 to yc. set f2 to fc.
            }
            else {
                // Nothing helps at this size: shrink towards the best corner.
                set x1 to (x0 + x1) / 2.
                set y1 to (y0 + y1) / 2.
                set f1 to cost(x1, y1).
                set x2 to (x0 + x2) / 2.
                set y2 to (y0 + y2) / 2.
                set f2 to cost(x2, y2).
                set evaluations to evaluations + 2.
            }
        }
    }

    return lex("x", x0, "y", y0, "cost", f0).
}
