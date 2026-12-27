// Libraries/lib_navball.ks
// Purpose: navball and attitude helpers returning human-friendly heading/pitch/roll values.
// - Provides `compass_for`, `compass_for_prograde`, `pitch_for`, `roll_for` and helpers.
// Notes: the argument-free helpers read the active ship. They run many times
// per control update, so they carry no optional parameters or type tests.
// Use compass_and_pitch_for or type_to_vector for another vessel or target.
function compass_for_prograde {
  local pointing is ship:velocity:surface:normalized.
  local north_vector is ship:north:vector.
  local result is arctan2(vdot(vcrs(ship:up:vector,north_vector),pointing),vdot(north_vector,pointing)).
  if result < 0 { return 360 + result. }
  return result.
}
function calc_aoa {
    // Angle between the surface velocity and the nose.
    return vang(ship:velocity:surface,ship:facing:vector).
}

// Acceleration of the craft in m/s2, the same vector as ship:sensors:acc.
// Reading that suffix on a craft without an accelerometer stops the script, and
// the cargo and XLR Poseidons have none. They get the change of orbital velocity
// between calls instead, over at least 0.1 s. The first call returns zero.
function craft_acceleration {
    if ship:partsnamed("sensorAccelerometer"):length > 0 { return ship:sensors:acc. }
    if not (defined CRAFT_ACCELERATION_STATE) {
        global CRAFT_ACCELERATION_STATE is lex("ut",-1,"velocity",v(0,0,0),"value",v(0,0,0)).
    }
    local sample_age is time:seconds - CRAFT_ACCELERATION_STATE["ut"].
    if sample_age >= 0 and sample_age < 0.1 { return CRAFT_ACCELERATION_STATE["value"]. }
    // After a pause or a reload the old velocity says nothing about now.
    if sample_age > 0 and sample_age < 10 {
        set CRAFT_ACCELERATION_STATE["value"] to (ship:velocity:orbit - CRAFT_ACCELERATION_STATE["velocity"]) / sample_age.
    }
    set CRAFT_ACCELERATION_STATE["velocity"] to ship:velocity:orbit.
    set CRAFT_ACCELERATION_STATE["ut"] to time:seconds.
    return CRAFT_ACCELERATION_STATE["value"].
}

function pitch_for_prograde {
  return 90 - vang(ship:up:vector,ship:velocity:surface:normalized).
}


function compass_for {
  local pointing is ship:facing:forevector.
  local north_vector is ship:north:vector.
  local result is arctan2(vdot(vcrs(ship:up:vector,north_vector),pointing),vdot(north_vector,pointing)).
  if result < 0 { return 360 + result. }
  return result.
}
function compass_for_simstate{
    parameter simstate.
    // Direction of the undisturbed motion over one integration step.
    return heading_between(simstate["latlong"],
        vec2pos(simstate["position"] + simstate["velocity"] * AVES["simulation"]["timestep"])).
}

function pitch_for {
  return 90 - vang(ship:up:vector,ship:facing:forevector).
}

function roll_for {
  local pointing is ship:facing.
  local top_vector is pointing:topvector.
  local up_vector is ship:up:vector.
  // Dead zone: within 0.2 degrees of vertical is wings level.
  if vang(top_vector,up_vector) < 0.2 { return 0. }
  return arctan2(vdot(top_vector,vcrs(up_vector,pointing:forevector)),vdot(top_vector,up_vector)).
}

function compass_and_pitch_for {
  parameter ves is ship,thing is "default".

  local pointing is ves:facing:forevector.
  if not thing:istype("string") {
    set pointing to type_to_vector(ves,thing).
  }

  // Reuse this call's local frame; do not retain it across physics ticks.
  local north_vector is ves:north:vector.
  local up_vector is ves:up:vector.
  local east is vcrs(up_vector,north_vector).

  local trig_x is vdot(north_vector, pointing).
  local trig_y is vdot(east, pointing).
  local trig_z is vdot(up_vector, pointing).

  local compass is arctan2(trig_y, trig_x).
  if compass < 0 {
    set compass to 360 + compass.
  }
  local pitch is arctan2(trig_z, sqrt(trig_x^2 + trig_y^2)).

  return list(compass,pitch).
}

function bearing_between {
  parameter ves,thing_1,thing_2.

  local vec_1 is type_to_vector(ves,thing_1).
  local vec_2 is type_to_vector(ves,thing_2).

  local fake_north is vxcl(ves:up:vector, vec_1).
  local fake_east is vcrs(ves:up:vector, fake_north).

  local trig_x is vdot(fake_north, vec_2).
  local trig_y is vdot(fake_east, vec_2).

  return arctan2(trig_y, trig_x).
}

function type_to_vector {
  parameter ves,thing.
  if thing:istype("vector") {
    return thing:normalized.
  } else if thing:istype("direction") {
    return thing:forevector.
  } else if thing:istype("vessel") or thing:istype("part") {
    return thing:facing:forevector.
  } else if thing:istype("geoposition") or thing:istype("waypoint") {
    return (thing:position - ves:position):normalized.
  } else {
    print "type: " + thing:typename + " is not recognized by lib_navball".
  }
}
