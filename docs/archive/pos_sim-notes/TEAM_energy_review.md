# TEAM energy review — flights 252–254

The recordings confirm engine recovery in 252 and 253. Flight 254 has no TEAM
engine assistance. Flight 253 includes a final-to-go-around transition; 254
uses the newer high-energy final controller and stays on final. These are not
identical controller versions or identical routes.

## Recorded evidence

- **252:** first brake release 116.90 s after TEAM entry, at 280.36 m/s.
  Engine assistance begins 2.38 s later, at 13,169.8 m altitude, 279.22 m/s,
  with 61,710.7 m of planned route remaining. The old margin is −227.9 m.
- **253:** first engine assistance occurs during go-around, at 15,530.8 m,
  473.12 m/s and 98,393.1 m remaining. The old margin is −256.6 m.
- **254:** no TEAM throttle request; the energy brake repeatedly switches
  around its 150 m boundary. All three recordings reach landing handoff.

## Change

Required energy = final-profile capture energy + clean loss on the preceding
circuit legs + estimated extra drag in the planned turns. The final leg retains
its geometric capture requirement. The clean-loss coefficient starts at 0.22
and learns only during settled clean glides. This is a bounded approximation,
not a full aerodynamic prediction. The brake decision additionally protects
an uncertainty reserve and six seconds of declining energy margin. The reserve
does not itself request engine thrust. Energy-based AoA dumping uses the same
protected margin. Existing final-speed settings and engine protection remain.

## Frozen-state decision replay

The real KerboScript route update ran against every recorded TEAM sample.
Vessel positions, speeds and phases were held to the recording. This is a
counterfactual **decision** check, not a new simulated flight or fuel estimate.

| Flight | Recorded samples requesting >1% TEAM throttle | New requests on the same states |
|---|---:|---:|
| 252 | 505 | 331 |
| 253 | 1,426 | 5 |
| 254 | 0 | 0 |

On flight 252 states, initial brake release moves from 116.90 s to 103.88 s
(333.6 m/s), 13.02 seconds earlier. On flight 253's first powered state the
new margin is +2,441.6 m and TEAM requests zero throttle. Remaining powered
requests in 253 are speed-floor protection. The recordings cannot establish
how much fuel an actual flight with these commands would save.

Final-brake sample counts also reflect pre-existing uncommitted 125/130 m/s
approach-speed settings that differ from the recorded flights. In particular,
254's increased final braking is not evidence of an energy-budget improvement.

## Validation

14 new source-math/hosted-route tests pass, including independent drag-work
checks, turn scaling, uncontaminated learning, brake forecast/hysteresis,
phase-change rebudgeting, throttle limits, schema columns and a 2,000 IPU /
0.02 s scheduler check. Source audit has zero errors and two existing missing
RUNPATH-target warnings. The full check runs 113 tests; its only failure is the
pre-existing exact-upstream-hash check in lib_orbital_nodes.ks, whose working
copy already had an extra blank line. That unrelated file was not changed.
Historical log checks and the PDI scenario pass. No closed-loop aerodynamic
TEAM flight or KSP validation has been performed.

The tests and replay framework live in repository-ignored local tools/tests
folders, consistent with the existing workspace arrangement. Reports stay in
the ignored results folder.
