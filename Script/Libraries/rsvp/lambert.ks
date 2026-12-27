@lazyglobal off.

parameter export.
export("lambert", lambert@).

// This code is a Kerboscript port of the PyKep project Lambert's problem solver,
// developed by the European Space Agency, available at
// https://github.com/esa/pykep
//
// The algorithm and equations are described in excellent detail in the paper
// "Revisiting Lambert’s problem" by Dario Izzio, available at
// https://www.esa.int/gsp/ACT/doc/MAD/pub/ACT-RPR-MAD-2014-RevisitingLambertProblem.pdf
//
// As a derivative work it is licensed under the GNU GPL 3.0, a copy of which
// is included in the root of this repository.
//
// The same variable names and structure used in the algorithm described in the
// paper and original C++ code are reused as much as possible.
//
// Major simplifying differences:
// * Multi-revolution transfer orbits are not considered
// * Time of flight is always calculated using Lancaster's formula
// * Halley's method instead of Householder's. Both start from the same accurate
//   guess, and Halley's needs a third fewer instructions for the same result.
//
// Minor syntactical changes:
// * As kOS is case-insensitive and also to increase clarity, the magnitude of
//   the r1 and r2 vectors are denoted m1 and m2, rather than R1 and R2.
// * The original code reuses the name "tof", both for the user specified time
//   of flight and also for the iterative error when finding the value of "x".
//   To reduce confusion the second use case is denoted "tau" in this code.
//
// A porkchop search runs this function hundreds of times and kOS charges every
// instruction, so it is one flat function that computes no term twice.
//
// Parameters:
// r1 [Vector] Position of the origin planet at departure time
// r2 [Vector] Position of the destination planet at arrival time
// tof [Scalar] Time of flight (arrival time minus departure time)
// mu [Scalar] Standard gravitational parameter
// direction [Vector or Boolean] Which way round the central body to fly.
//   Vector: the normal, vcrs(velocity, position), of an orbit that goes that
//   way. This is the reliable choice, also for polar orbits.
//   Boolean: true flies prograde and false retrograde as seen from the north.
// tolerance [Scalar] Last step in "x" that ends the iteration. The error left
//   is far smaller than this step, as each iteration cubes it.
local function lambert {
    parameter r1, r2, tof, mu, direction, tolerance is 0.0001.

    // Calculate "lambda" and normalized time of flight "t"
    local m1 is r1:mag.
    local m2 is r2:mag.
    local c is (r1 - r2):mag.
    local s is (m1 + m2 + c) / 2.
    local lambda is sqrt(max(0, 1 - c / s)).
    local t is tof * sqrt(2 * mu / s ^ 3).

    // Unit normal of the transfer plane. Vectors that point "down", against the
    // direction of travel, are the convention for the rest of the function. The
    // cross product points up when the transfer angle exceeds 180 degrees.
    local ih is vcrs(r1, r2):normalized.
    local is_long is choose vdot(ih, direction) > 0 if direction:istype("vector") else (ih:y < 0) <> direction.
    if is_long {
        set ih to -ih.
        set lambda to -lambda.
    }

    // The clever part of this algorithm is reducing the problem down to a
    // function of a single variable "x" (the Lancaster-Blanchard variable).
    // This function is well behaved over almost all possible values of x
    // and also has well behaved 1st, 2nd and 3rd order derivatives.
    // This allows us to solve for x using a iterative numerical method then
    // use that value to determine the desired velocities of the transfer orbit
    // at points r1 and r2.
    //
    // The formulas for the initial guess of "x" are so accurate that on average
    // only 1 to 3 iterations are needed to converge.
    local l2 is lambda * lambda.
    local l3 is l2 * lambda.
    local t0 is constant:degtorad * arccos(lambda) + lambda * sqrt(1 - l2).
    local x is 0.
    if t >= t0 {
        set x to (t0 / t) ^ (2 / 3) - 1.
    }
    else {
        local t1 is (1 - l3) * 2 / 3.
        if t <= t1 {
            set x to 5 * t1 * (t1 - t) / (2 * t * (1 - l2 * l3)) + 1.
        }
        else {
            // The constant is ln(2)
            set x to (t0 / t) ^ (ln(t1 / t0) / 0.693147180559945) - 1.
        }
    }

    local k5 is 2 * (1 - l2) * l3.
    local y is 0.
    local step is 1.
    local iterations is 0.
    until abs(step) < tolerance or iterations = 12 {
        local a is 1 - x * x.
        // Exactly parabolic: every formula below divides by "a".
        if abs(a) < 0.0000001 {
            set x to x + 0.0000001.
            set a to 1 - x * x.
        }
        set y to sqrt(1 - l2 * a).

        // Time of flight for this "x" using Lancaster's formula.
        //
        // For the hyperbolic case when "a" is less than zero, large values of "x"
        // can cause slight numeric inaccuracies to accumulate and result in a
        // negative sum. The "max" function acts as a guard in this case to
        // prevent errors when taking the log of this value.
        local b is sqrt(abs(a)).
        local g is lambda * a + x * y.
        local psi is choose constant:degtorad * arccos(max(-1, min(1, g))) if a > 0
            else ln(max(1e-300, b * (y - lambda * x) + g)).
        local tau is (psi / b - x + lambda * y) / a.

        // First and second derivatives of the time of flight
        local dt is (3 * tau * x - 2 + 2 * l3 * x / y) / a.
        local ddt is (3 * tau + 5 * x * dt + k5 / y ^ 3) / a.
        local delta is tau - t.
        set step to delta * dt / (dt * dt - delta * ddt / 2).
        // "x" is always greater than -1
        set x to max((x - 1) / 2, x - step).
        set iterations to iterations + 1.
    }

    // Construct velocity vectors from "x". The tangential unit vectors are
    // vcrs(ih, r1) / m1 and vcrs(ih, r2) / m2.
    set y to sqrt(1 - l2 * (1 - x * x)).
    local z is lambda * y.
    local rho is (m1 - m2) / c.
    local gamma is sqrt(mu * s / 2).
    local radial is rho * (x + z).
    local vt is gamma * sqrt(max(0, 1 - rho * rho)) * (y + lambda * x).
    local k1 is m1 * m1.
    local k2 is m2 * m2.

    return lex(
        "v1", (gamma * (z - x - radial) / k1) * r1 + (vt / k1) * vcrs(ih, r1),
        "v2", (gamma * (x - z - radial) / k2) * r2 + (vt / k2) * vcrs(ih, r2)
    ).
}
