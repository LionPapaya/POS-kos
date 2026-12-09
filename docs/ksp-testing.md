# Installing and testing in KSP

## Install

```sh
python3 tools/deploy.py --dry-run
python3 tools/deploy.py
```

- The target comes from `local.json`. A running KSP instance wins over it.
- Do not assume the Steam installation is the right one; on the GamingPC it is
  `C:\Users\Leon\Documents\stock_`.
- Replaced files are backed up first. Nothing in the install is deleted.
- `logging_mode` in `local.json` is applied to the installed `POS.ks`. The user
  currently wants `high`; keep it.

## Run a test

Use the **Trans Kerbin Asosiation** career save (spelled that way in KSP and on
disk). Load a named `AGENT` quicksave with the aircraft's kOS CPU already
running so POS boots on load. The CPU is hidden on the aircraft. Check that the
terminal shows `POS Ready` or that the expected POS screen opens.

- **New setup:** save it as `AGENT <description>` and add it to the table below.
  Keep the CPU running and keep existing baselines.
- **Set an orbit:** cheat menu with **AltGr + F12**, then **Set Orbit**. The
  semi-major axis is measured from the body's center, so add the body radius.
- **Set fuel:** **H** icon in the right toolbar (HyperEdit), **Misc Tools**,
  then drag the sliders under **Resources**. Check the result before starting.
- **Calibration:** run `0:/Tests/POS_Calibrate.ks` in a safe flight or orbit and
  copy `POS_calibration/` into `Script/` here (ignored by git).

## Quicksaves (GamingPC)

| Quicksave name | Starting state |
| --- | --- |
| `AGENT Landed on Laythe at Survey 1` | Landed at Laythe Survey 1, ready for takeoff. |
| `Agent POS in Polar Laythe Orbit 186750m` | Circular Laythe orbit, 186,750 m, 90°. |
| `AGENT in Kerbin Orbit Equator` | Kerbin orbit, 2.8°, 108.751 x 103.714 km. |
| `AGENT in Kerbin Polar Orbit 86750m` | Circular Kerbin orbit, 86,750 m, 90°. |
| `AGENT In TEAM to KSC 09` | Near KSC, about 4,700 m ASL, 261 m/s. Poseidon Return setup screen with runway 09 selected. |
| `AGENT On final to KSC 09` | TEAM final to runway 09, about 4,000 m ASL, 212 m/s. |
| `AGENT in Polar Duna Orbit 166750m` | Circular Duna orbit, 166,750 m, 90°. |
| `AGENT Duna Fueled Landing Baseline` | Same orbit, about 3,734 LF and 785 Ox. Landing admission currently rejects this load. |
| `AGENT Duna Landing Comparison Orbit` | Circular polar Duna orbit, 166,750 m, about 2,502 LF, 785 Ox, 275 mono. |
| `AGENT Duna Landing Comparison Orbit 100km` | As above at 100,000 m. POS boots on load. |
| `AGENT Duna Lowlands Before Burn` | 166,750 m polar, Lowlands deorbit node about 83 s ahead, CPU and NERVs running. |
| `AGENT Duna Powered Landing Approach Checkpoint` | Lowlands return glide, about 22.9 km, 513 m/s, -106 m/s vertical, 2,502 LF, 785 Ox. Entry target and Duna guidance active. |
| `AGENT Duna Powered Landing Pre-Brake Flight 574` | Glide just before powered braking, about 5.6 km AGL, 420 m/s, -62 m/s vertical, pad about 129 km ahead. |
| `AGENT Duna Powered Landing Pre-Thrust Flight 574` | Start of pitch-up, about 2.46 km AGL, 254 m/s, -52 m/s vertical, no thrust yet, pad about 154 km away. |
