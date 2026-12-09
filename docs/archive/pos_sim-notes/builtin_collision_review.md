# kOS builtin collision investigation

Research date: 2026-10-22. No production source or audit implementation changed.

## Scope and sources

The current audit catalog contains 127 built-in function names and 348 bound variable names: 470 distinct names after overlaps and system locks. It cites upstream KSP-KOS/KOS commit 8f281a459b6ea0ba917c91bbbc117e68bb948199. This is a baseline to verify against the installed kOS version, not a guarantee for all versions/mods.

- [kOS collision rules](https://ksp-kos.github.io/KOS_DOC/language/variables.html#clobbering-built-in-names)
- [kOS body-name variables](https://ksp-kos.github.io/KOS_DOC/structures/celestial_bodies/body.html)
- [Upstream source at the catalog revision](https://github.com/KSP-KOS/KOS/tree/8f281a459b6ea0ba917c91bbbc117e68bb948199)

Names are case-insensitive. Protect exact names and registered aliases, not arbitrary substrings. A name being a suffix does not by itself make it an unqualified built-in. VES is not present in the current source-derived catalog; VESSEL is. Custom addons and body names require an installed-environment manifest.

## Short names and aliases

```text
ABS ADD ALT CD COS ETA GUI HSV LEX LN MAX MIN MOD OBT Q R RCS RED RGB RUN SAS SIN TAN UP V
```

AG1 through AG250 are also covered by the current catalog (extended action groups depend on the addon).

## Built-in functions

```text
ABS ADD ADDALARM ALLWAYPOINTS ANGLEAXIS ANGLEDIFF ARCCOS ARCSIN ARCTAN ARCTAN2 BODY BODYATMOSPHERE
BODYEXISTS BOUNDS BUILDLIST CAREER CD CEILING CHAR CHDIR CLEARGUIS CLEARSCREEN CLEARVECDRAWS
CONSTANT COPYPATH COPY_DEPRECATED COS CREATE CREATEDIR CREATEORBIT DEBUGDUMP DEBUGFREEZEGAME
DELETEALARM DELETEPATH DELETE_DEPRECATED DROPPRIORITY EDIT EXISTS FLOOR GETVOICE GUI HEADING
HIGHLIGHT HSV HSVA HUDTEXT LATLNG LEX LEXICON LIST LISTALARMS LN LOAD LOG10 LOGFILE LOOKDIRUP
MAKEBUILTINDELEGATE MAX MIN MOD MOVEPATH NODE NOTE OPEN ORBITAT PATH PIDLOOP POSITIONAT PRINT
PRINTAT PRINTLIST PROCESSOR PROFILERESULT Q QUEUE R RANDOM RANDOMSEED RANGE READJSON REBOOT REMOVE
RENAME_FILE_DEPRECATED RENAME_VOLUME_DEPRECATED RGB RGBA ROTATEFROMTO ROUND RUN RUNONCEPATH RUNPATH
SCRIPTPATH SELECTAUTOPILOTMODE SHUTDOWN SIN SLIDENOTE SQRT STACK STAGE STOPALLVOICES SWITCH TAN TIME
TIMESPAN TIMESTAMP TOGGLEFLYBYWIRE TRANSFER TRANSFERALL UNCHAR UNIQUESET V VANG VCRS VDOT VECDRAW
VECDRAWARGS VECTORANGLE VECTORCROSSPRODUCT VECTORDOTPRODUCT VECTOREXCLUDE VELOCITYAT VESSEL VOLUME
VXCL WARPTO WAYPOINT WRITEJSON
```

## Bound variables (excluding action groups)

```text
ABORT ACTIVESHIP ADDONS AIRSPEED ALLNODES ALT ALTITUDE ANGULARMOMENTUM ANGULARVEL ANGULARVELOCITY
APOAPSIS ARCHIVE AVAILABLETHRUST BAYS BLACK BLUE BODY BRAKES CHUTES CHUTESSAFE CONFIG CONSTANT
CONTROLCONNECTION CORE CYAN DEPLOYDRILLS DONOTHING DRILLS ENCOUNTER ETA FACING FUELCELLS GEAR
GEOPOSITION GRAY GREEN GREY GROUNDSPEED HASNODE HASTARGET HEADING HOMECONNECTION INTAKES ISRU
KUNIVERSE LADDERS LATITUDE LEGS LIGHTS LONGITUDE MAGENTA MAPVIEW MASS MAXTHRUST MISSIONTIME NAVMODE
NEXTNODE NORTH OBT OPCODESLEFT ORBIT PANELS PERIAPSIS PROGRADE PURPLE RADIATORS RCS RED RETROGRADE
SAS SASMODE SENSOR SESSIONTIME SHIP SHIPNAME SOLARPRIMEVECTOR SRFPROGRADE SRFRETROGRADE STAGE STATUS
STEERING STEERINGMANAGER SURFACESPEED TARGET TERMINAL THROTTLE TIME UP VELOCITY VERSION
VERTICALSPEED WARP WARPMODE WHEELSTEERING WHEELSTEERINGPID WHEELTHROTTLE WHITE YELLOW
```

## System control locks

```text
STEERING THROTTLE WHEELSTEERING WHEELTHROTTLE
```

## Stock body names missing from the audit catalog

The simulator stock-body inventory supplies these 17 names. The kOS documentation says body names become variables; its displayed list omits Dres, so the documentation list alone is insufficient. Modded systems require the actual game body inventory.

```text
BOP DRES DUNA EELOO EVE GILLY IKE JOOL KERBIN LAYTHE MINMUS MOHO MUN POL SUN TYLO VALL
```

## Supported writes

Declarations must be distinguished from legitimate control writes. For example SET TARGET and SET SHIPNAME are supported, and LOCK THROTTLE / STEERING / WHEELTHROTTLE / WHEELSTEERING are normal control operations. The current audit permits direct SET for these names:

```text
ABORT AG1 AG10 AG100 AG101 AG102 AG103 AG104 AG105 AG106 AG107 AG108 AG109 AG11 AG110 AG111 AG112
AG113 AG114 AG115 AG116 AG117 AG118 AG119 AG12 AG120 AG121 AG122 AG123 AG124 AG125 AG126 AG127 AG128
AG129 AG13 AG130 AG131 AG132 AG133 AG134 AG135 AG136 AG137 AG138 AG139 AG14 AG140 AG141 AG142 AG143
AG144 AG145 AG146 AG147 AG148 AG149 AG15 AG150 AG151 AG152 AG153 AG154 AG155 AG156 AG157 AG158 AG159
AG16 AG160 AG161 AG162 AG163 AG164 AG165 AG166 AG167 AG168 AG169 AG17 AG170 AG171 AG172 AG173 AG174
AG175 AG176 AG177 AG178 AG179 AG18 AG180 AG181 AG182 AG183 AG184 AG185 AG186 AG187 AG188 AG189 AG19
AG190 AG191 AG192 AG193 AG194 AG195 AG196 AG197 AG198 AG199 AG2 AG20 AG200 AG201 AG202 AG203 AG204
AG205 AG206 AG207 AG208 AG209 AG21 AG210 AG211 AG212 AG213 AG214 AG215 AG216 AG217 AG218 AG219 AG22
AG220 AG221 AG222 AG223 AG224 AG225 AG226 AG227 AG228 AG229 AG23 AG230 AG231 AG232 AG233 AG234 AG235
AG236 AG237 AG238 AG239 AG24 AG240 AG241 AG242 AG243 AG244 AG245 AG246 AG247 AG248 AG249 AG25 AG250
AG26 AG27 AG28 AG29 AG3 AG30 AG31 AG32 AG33 AG34 AG35 AG36 AG37 AG38 AG39 AG4 AG40 AG41 AG42 AG43
AG44 AG45 AG46 AG47 AG48 AG49 AG5 AG50 AG51 AG52 AG53 AG54 AG55 AG56 AG57 AG58 AG59 AG6 AG60 AG61
AG62 AG63 AG64 AG65 AG66 AG67 AG68 AG69 AG7 AG70 AG71 AG72 AG73 AG74 AG75 AG76 AG77 AG78 AG79 AG8
AG80 AG81 AG82 AG83 AG84 AG85 AG86 AG87 AG88 AG89 AG9 AG90 AG91 AG92 AG93 AG94 AG95 AG96 AG97 AG98
AG99 BAYS BRAKES CHUTES CHUTESSAFE DEPLOYDRILLS DRILLS FUELCELLS GEAR INTAKES ISRU LADDERS LEGS
LIGHTS MAPVIEW NAVMODE PANELS RADIATORS RCS SAS SASMODE SHIPNAME TARGET WARP WARPMODE
WHEELSTEERINGPID
```

## Historical regression examples

- 0455e25: FACING local renamed.
- 5ddca4a: PDI collision cleanup including ALTITUDE, CONFIG, LATITUDE, LONGITUDE, MASS, NORTH, PATH, R, RANGE, STEERING, TARGET, TERMINAL, UP.
- 9333ed1: RETROGRADE / TARGET cleanup.
- 05946e2: vacuum ascent ALTITUDE, CONFIG, HEADING, LATITUDE, TARGET cleanup.
- 58f142c: NOTE local renamed.
- 7539852: TEAM MASS / TARGET cleanup.
- ec5dda7: FLOOR / THROTTLE cleanup.
- b4138ef: PATH / WAYPOINT cleanup.
- bd79af7: TRANSFER / VESSEL / CHAR / TARGET cleanup and expanded audit.

Relevant chat: t3-thread://v1/63b5bcb1-469c-4838-870d-1e7912ba678d. Its audit investigation explains that the former read-only list missed built-in functions and some binding forms.

## Verified remaining gaps

- All five focused audit tests pass, but probes for all 16 body names displayed in the documentation return no collisions.
- ScriptRuntime accepts and executes a function declaring LOCAL ALTITUDE; the static audit rejects it. Simulation success is not compiler compatibility.
- Tree audit ignores uppercase .KS files (no current production examples).
- No active Git hook or GitHub workflow was found. Full-tree regression coverage and normal runner remain ignored local files; the audit and standalone collision test are tracked.

## Recommended implementation

1. Central versioned catalog including aliases and stock/game-specific bodies, generated or cross-checked against upstream registrations.
2. Token-based binding checks covering declarations, parameters, functions, loop variables, SET/LOCK, LIST destinations, and boolean-assignment commands, with explicit legal control-write exceptions.
3. Compile-style validation of all loaded source in both hosted interpreters, including unused functions, without blocking trusted Python host fixture initialization.
4. Generated tests crossing every protected name with every legal binding form; an independent historical fixture collection and upstream catalog check; legal-write negative controls.
5. Track a minimal portable full-tree runner and enforce it in CI, with an optional local pre-commit check. Check final source state after all edits.
6. Prefer descriptive names such as craft_mass, target_site, orbit_note and path_state during generation. AGENTS guidance complements mechanical enforcement.
7. Where available, compile the deployment source set with real kOS in a safe KSP session to verify compatibility with the installed bindings. Do not disable CLOBBERBUILTINS to hide failures.
