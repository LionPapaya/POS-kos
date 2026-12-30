# Poseidon SSTO Operating System (POS-kOS)

POS-kOS is a [kOS](https://github.com/KSP-KOS/KOS) flight-control system for the Poseidon SSTO in Kerbal Space Program. It provides automated ascent, orbital maneuvers, rendezvous and docking, atmospheric return, runway landing, and powered flight on airless bodies, with an in-game graphical interface.

The guidance is built around the Poseidon's engines, mass, aerodynamics, and control configuration. The included `Poseidon SSTO Block 2.craft` is the reference vehicle.

## Ascent and orbital insertion

The launch program accepts target apoapsis, periapsis, and inclination. It identifies the departure runway, assesses the departure, holds the brakes while the RAPIER engines spool up, and manages the takeoff roll, rotation, and climb.

Guidance switches the RAPIERs between air-breathing and closed-cycle operation and brings in the NERV engines for the upper-atmosphere ascent. It builds the requested apoapsis and executes a circularization maneuver. Inclinations from 0 to 180 degrees are accepted; when the launch latitude lies outside the requested orbital plane, guidance uses a bounded equatorward dogleg. Fuel, terrain, and steering authority determine the final achievable orbit.

The ascent GUI follows the flight through takeoff, atmospheric climb, closed-cycle ascent, and circularization. It shows a takeoff speed bar with V1 and rotation markers, estimated stopping distance, altitude and airspeed, engine and guidance status, cutoff targets, and the insertion-burn countdown.

Selecting a vessel as the ascent rendezvous target adds a launch-window wait, insertion into the target orbit, and a subsequent orbital rendezvous.

## Orbital maneuvers, rendezvous, and docking

The Orbital Maneuvering program opens a menu with the current orbit and every maneuver that makes sense in it:

- **Orbit shape:** circularize, change one or both apsides, orbital period, resonant, synchronous, and bi-elliptic orbits.
- **Orbit plane:** inclination, ascending node, and inclination together with an apsis.
- **Target and rendezvous:** automatic same-body rendezvous, intercepts, phasing, plane and velocity matching, and approach corrections.
- **Moons and planets:** transfer windows with the RSVP library, flights to a moon and back, encounter corrections, and capture.
- **Tools:** review and execute nodes, split a long burn, RCS trim.

Each maneuver has its own window with only the inputs it needs. Altitudes are in kilometers. Times take entries such as `1h 30m`, and a plain number means minutes. While you type, the window shows an estimate or what is wrong with an input. **Plan maneuver** creates the nodes and opens a review that compares the orbit before and after, with delta-v, burn time, and warnings. Nothing is flown until you press **Execute**; you can also keep the node, delete it, or go back to the inputs. Afterwards the menu returns.

Same-body rendezvous plans and executes a two-burn intercept and matches the target's velocity. It retains the vessel as the KSP target and reports docking readiness within 1 km and below 5 m/s relative speed.

The Docking program handles the close-range approach. It selects compatible docking ports, approaches a stand-off point on the target port's axis, aligns the craft, and uses RCS translation for final closure. The docking window provides Pause/Resume and Abort controls.

**Tanker Operations** refuels another Poseidon in orbit: it flies to the target, docks, moves the propellant, undocks and backs away. The other craft only needs its POS menu open. The window sets what to move and what the tanker keeps.

**Undock and Depart** reverses a docking. It releases the docked port, holds attitude, and backs away on RCS along the port axis to a stand-off distance, 75 m by default. The default back-away speed is 0.5 m/s, with a maximum of 1 m/s. It then nulls the relative velocity. An optional small RCS separation burn of up to 5 m/s follows. The main engines are never used. If Poseidon is already free but another vessel is within 300 m, only the back-away runs. It has been flown between two docked Poseidons.

**Station Traffic** flies to the target craft, circles it at a safe distance and docks at a port you choose. Tick only the steps you want. It has been flown with a second Poseidon as the target, not with a large station.

**Payload Operations** releases satellites from the cargo bay, one or several, and can space them along the orbit. Attach each satellite to a decoupler or docking port inside the bay. Only Block 2, 2.5 and F have an empty bay. Picking a payload up again is not supported.

## Atmospheric return and runway landing

The return program plans and executes a deorbit maneuver and guides the Poseidon to a landing on the atmosphere-bearing body it is currently orbiting. Airless bodies stay on the vacuum landing program.

On Kerbin the runway database is unchanged. The program can use a selected runway or pick a reachable one. Entry guidance controls angle of attack and bank to manage energy and range. It transitions into terminal-area energy management (TEAM), builds a route to the runway, aligns the approach, and manages airbrakes, landing gear, flare, and rollout.

TEAM on Kerbin is a glide. It sizes the route to the energy available, sets the airbrake deploy angle continuously, adds S-turns when there is too much energy, and starts the engines only when even the shortest route cannot be glided, or to hold a minimum speed. Baikerbanur 20 has a mountain above its glideslope, so use Baikerbanur 02.

On other atmospheric bodies the return GUI offers surveyed strips and accepts a latitude, longitude, and approach heading. POS measures slope, roughness, and water before committing to the deorbit. Where the air and terrain can support a runway approach, as on Laythe, it uses the same wheeled TEAM, flare, and rollout path.

From Laythe orbit, run `RUNPATH("0:/POS_Laythe_Survey.ks").` to search the whole moon on an 8 km grid with 15° heading spacing. The optional arguments are grid spacing in km and heading spacing in degrees. The script leaves flight controls alone, writes a CSV to `0:/POS_surveys/`, and saves up to six dry strips as **Survey1** through **Survey6**. POS3 loads those saved sites without surveying them again and still checks lift and orbital reach before committing to a landing.

On Duna, POS glides to shed speed before using NERVs and closed-cycle RAPIERs to brake, settle tail-first, and pitch onto the gear. Braking starts based on terrain clearance, speed, sink rate, and available thrust. The fuel check reserves liquid fuel and oxidizer for the powered portion using conservative estimates based on manual flight 556. 

**Landing (Any Flat Ground)** glides down from a Duna orbit and lands on level ground without a runway. Choose a landed craft or a preset site under *Land beside* to come down next to it. Three of four test flights stopped 160 to 460 m from the target. The fourth landed safely 7 km short, because high ground in front of the target made it stop early.

On a Duna trajectory that already enters the atmosphere, open POS3 with DAP in AUTO. POS starts the pad search on its own; **Auto site** repeats it after a search found nothing. POS searches near the predicted impact for a level touchdown point with room to pitch onto the gear. It surveys a 60 m by 24 m footprint, allowing up to 5° of combined slope and 1.5 m of unevenness relative to the sloped surface. The search needs more than 3.5 km of terrain clearance and uses Trajectories when it has an impact prediction, otherwise a terrain-intersecting orbit estimate. To fly to a specific site, choose a preset or enter touchdown coordinates and a pitch-over heading, then press **OK**. POS checks the same small footprint at custom coordinates.

Terrain protection monitors the projected flight path and can command a recovery pull-up. The return GUI combines flight data, guidance status, energy-versus-range charts, predicted trajectory markers, and terminal-area approach displays. The chart pages change with the entry and approach phase. The entry charts draw lines of constant bank for eastbound, polar and westbound returns, and leave a trail of dots coloured by heating. After a return from a high orbit, charts 3 and 4 show no bank lines.

POS plans returns to Kerbin from orbits up to 2,500 km apoapsis. Above that it refuses with "Too fast for the heat limits" and burns nothing: lower the apoapsis with **Aerobraking** first. Westbound returns are the hottest.

## Aerobraking and aerocapture

The Aerobraking program has three modes, selected in its window. Every mode uses the AVES angle-of-attack schedule or a fixed angle of attack and never deploys the air or wheel brakes. The automatic modes work on any body with an atmosphere (Kerbin, Laythe, Duna, Eve); atmosphere height and pressure come from the live body.

- **Manual pass** flies one atmospheric pass with a pilot-selected bank. The GUI predicts the final apoapsis for the selected settings and updates it as the flight progresses.
- **Aerocapture** starts from a hyperbolic or highly eccentric arrival whose periapsis lies inside the atmosphere. Enter the capture apoapsis and press **Engage automatic guidance**. POS predicts the pass from the atmosphere interface and adjusts the bank magnitude continuously: more bank lowers the exit apoapsis, less bank raises it. A predicted crash or a pass that never leaves the atmosphere counts as too low and an escape as too high, so guidance avoids both whenever the bank range allows. Where a crash and the target lie close together, guidance favours the side that leaves the atmosphere. The GUI shows the predicted exit apoapsis against the target. If the forecast is too hot, POS first slows down with the NERVs before the atmosphere. After the exit POS can raise periapsis above the atmosphere with a NERV burn at apoapsis.
- **Campaign** reduces a closed orbit to a final apoapsis over several passes. Each pass targets the current apoapsis minus the per-pass maximum drop, which also limits heating. If periapsis is above the requested pass periapsis, POS lowers it first with a small NERV burn at apoapsis. Between passes it time-warps to just before the next atmosphere entry. If the bank reaches its limit and the pass misses its target, POS trims periapsis by a small burn before the next pass. When apoapsis is within tolerance of the final target, or the pass limit is reached, POS raises periapsis with a NERV burn at apoapsis. The default tolerance is the larger of 5 km and 3% of the target.

The slider sign selects which side the automatic bank is flown on. Burns run through the normal POS maneuver executor and cannot be cancelled while they run. The bank predictor uses the same FAR force queries as the manual preview, with 4 s Heun steps at Kerbin pressure and finer steps in denser atmospheres such as Eve. It has a bounded per-tick cost and a 10 s solve budget.

Cancel returns to the POS launcher and restores CSS if it was previously selected; otherwise control returns to OFF. A completed manual pass returns to the launcher. If a closed orbit's apoapsis falls below the top of the atmosphere, the program hands control to the atmospheric return program.

Aerocapture has been flown in KSP with FAR several times at Kerbin, with arrivals of 900 to 2,200 m/s of excess speed, and once each at Duna and Laythe. The campaign has been flown at Kerbin. Aerocapture changes the inclination by 10 to 20 degrees. Eve and arrivals above 2,200 m/s have not been flown. Use conservative targets and watch the first passes.

## Flight recovery

POS selects recovery behavior according to flight phase, available propulsion, runway distance, and the vehicle's energy:

- **Runway abort:** cuts thrust and brakes to a stop when sufficient runway remains.
- **Return to launch site (RTLS):** continues to a safe airborne state, turns back, and hands the vehicle to landing guidance for the departure runway.
- **Energy-managed diversion (AED):** seeks a runway recovery during later ascent.
- **Abort to orbit (ATO):** supervises an orbit-recovery attempt with the remaining propulsion.
- **Emergency deorbit/return (EDR):** manages a return when continued orbital ascent is unsuitable.

Contingency guidance carries engine-failure and fuel-reserve information between recovery phases. It can use remaining NERV propulsion for orbit recovery or atmospheric return and select water or land recovery corridors when a runway approach is unavailable.

**Ditching** in the program selector lands on open water below 15 km. It is experimental: no test flight stayed whole. At best the engines broke off at the water while cabin and hull stayed.

A return with nearly full tanks overheats. POS warns above 52 t at Kerbin; burn or dump fuel before the deorbit.

POS needs electricity to fly. A craft left on the runway with the game running drains its batteries in about half an hour, and POS does not warn about it. Check the charge before takeoff.

## What is tested

"Flown" means in KSP 1.12.5 with FAR, without a crew.

| Program | State |
| --- | --- |
| Ascent, orbital maneuvers, docking, return and runway landing on Kerbin | Flown many times |
| Landing without any engine | Flown from orbit to KSC and Island in the current form, once each, both whole. Block 2 lands hard at Island and can lose a wing there |
| Tanker Operations, Station Traffic, Payload Operations | Flown a few times |
| Aerocapture, aerobraking campaign, heat protection | Flown a few times |
| Duna flat-ground landing and ascent, Laythe landing and take-off | Flown a few times |
| Vacuum landing and ascent | Flown at Minmus |
| Duna powered landing with automatic site search | **Not tested in its current form** |
| Ditching | **Flown, the craft never stayed whole** |
| Other bodies, crewed cabins | **Not tested** |

Known problems:

- Older versions lost a wing in about one of seven runway landings, a KSP suspension shock. With the softer flare, all 46 test landings with engines at KSC stayed whole, and so did all 12 at Island in the final version (earlier versions ran off its end). An occasional bounce remains.
- The craft touches down 400 to 900 m past the threshold. The Island runway is only just long enough for Block 2, which stopped as little as 26 m before its end. KSC is the better choice.
- With Kerbalism, engines fail after their rated burn time. Long NERV trips need the high-quality option.

## Flight on airless bodies

### Powered landing

Vacuum landing uses NERV propulsion for deorbit and powered descent, keeping the RAPIERs disabled. It brakes toward the surface target, translates to that location, settles onto the rear support, and pitches down onto the landing gear.

**Vacuum Landing (Suborbital)** accepts a latitude and longitude. **Vacuum Landing (Convenient)** derives a nearby site from the planned deorbit path. Required inclination and deorbit nodes are shown for review, with execute, replan, and cancel controls.

Begin from a stable orbit with sufficient NERV thrust and fuel. The program requires a thrust-to-weight ratio above 1.10 for its braking reserve. The coordinate target samples a short landing pad and rejects water, slope above 6 degrees, or roughness above 8 metres before the deorbit burn or the landing commit.

### Ascent

Vacuum ascent accepts a circular-orbit altitude and inclination. RCS pitches the landed craft onto its rear support. A short closed-cycle RAPIER boost lifts it clear of the tail and landing gear, after which it retracts the gear and climbs on NERV propulsion. Guidance builds apoapsis and executes circularization before returning to the POS menu.

## Delta-v and fuel budget

**Delta-v Budget** in the program selector opens a read-only page. It shows current mass, liquid fuel and oxidizer, and the vacuum delta-v and TWR for NERV-only and closed-cycle-RAPIER-only flight. It also shows a combined figure that uses closed cycle on all oxidizer, then the NERVs on the remaining fuel. Live engine ISP and thrust are used. While the RAPIERs are in air-breathing mode, their closed-cycle figures fall back to stock values; the page says when it does this.

The mission budget subtracts a deorbit estimate: the burn at apoapsis that lowers periapsis to half the atmosphere height. On Duna it also holds back the powered-landing propellant reserve from `lib_landing_sites.ks`. On airless bodies it reserves about 1.15 times orbital speed for deorbit and powered descent. Kerbin and Laythe wheeled landings need no powered reserve. The page shows the spare NERV delta-v and whether the reserves are met. All figures are estimates. The page never changes engines, modes or controls.

## Installation and operation

The scripts are intended for Kerbal Space Program 1.12.5 with kOS, Giulio Dondi's Ferram fork, and the kOS Ferram integration that exposes the aerodynamic-force queries used by guidance.

1. Copy the contents of `Script/` into your KSP installation's kOS script archive, preserving the directory structure and GUI images.
2. Place `Poseidon SSTO Block 2.craft` in the save's `Ships/SPH/` directory.
3. Load the craft and run the launcher from its kOS terminal:

```ks
runpath("0:/POS.ks").
```

The launcher chooses its initial program from the vessel's situation: stopped on a Kerbin runway it opens Launch, in flight inside an atmosphere it opens Landing, and otherwise (in space, or landed anywhere else, such as after a Laythe or Duna landing) it shows the program selector. Its program selector provides access to Launch, Landing, Aerobraking (manual pass, aerocapture and multi-pass campaign), Orbital Maneuvering, Docking, Undock and Depart, Tanker Operations, Station Traffic, Payload Operations, Ditching, Landing (Any Flat Ground), Delta-v Budget, vacuum landing, vacuum ascent (listed as Rocket Ascent on a body with an atmosphere, where only Duna is supported), and manual flight recording. The control selector offers automatic guidance, control-stick steering (CSS), and OFF.

The scripts use the `0:/` archive path. Keep the libraries and images at the corresponding paths when copying the files.

### Direct launchers

| Script | Program |
| --- | --- |
| `Script/POS.ks` | Main launcher and program selector |
| `Script/POS1.ks` | Ascent and orbital insertion |
| `Script/POS3.ks` | Atmospheric return and runway landing |
| `Script/POS4.ks` | Vacuum landing at supplied coordinates |
| `Script/POS5.ks` | Vacuum landing at a convenient site |
| `Script/POS6.ks` | Vacuum ascent |
| `Script/POS7.ks` | Aerobraking, aerocapture and aerobraking campaign |

Orbital Maneuvering, Docking, Undock and Depart, Tanker Operations, and Delta-v Budget are available through the main launcher.

## Flight recording

File logging is off by default. To enable it before starting POS:

```ks
global POS_LOGGING_MODE is "medium".
runpath("0:/POS.ks").
```

The modes are `none`, `low` for events and state changes, `medium` for events plus one flight-data sample per second, and `high` for events plus samples on every real control tick. Each session writes `flight.csv` and `events.csv` into a new directory under `0:/POS_logs/`.

Manual Flight Logging records a pilot-flown session from the main menu, with OFF for manual control or CSS for assisted steering. Stopping the recording returns to the program selector.

## Validation status

[docs/validation.md](docs/validation.md) lists which flows have been flown in KSP, which rest on fitted or estimated numbers, and what still needs flight evidence.

## Code and assets

| Path | Contents |
| --- | --- |
| `Script/Boot/` | kOS boot launcher |
| `Script/Poseidon_SSTO/` | Main mission programs and flight-data HUD |
| `Script/Libraries/Poseidon_SSTO/` | Vehicle configuration, control, guidance, recovery, and GUI code |
| `Script/Libraries/rsvp/` | Orbital transfer and maneuver calculations |
| `Script/Libraries/gui_images/` | GUI backgrounds, charts, markers, and controls |
| `Script/Libraries/lib_*.ks` | Shared navigation, aerodynamics, math, and input helpers; `lib_body_env.ks` holds the per-body behaviour table |
| `Poseidon SSTO Block 2.craft` | Poseidon reference craft |

## Credits

- The kOS community libraries and frameworks used for input, navball, and location constants.
- Giulio Dondi for the Ferram add-on and aerodynamic-force helpers.
