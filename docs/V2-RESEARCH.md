# v2 sensor research and validation plan — 31 December 2026

## What the device actually returned

The user's v1 inventory reported 38 HID temperature-event rows and one unavailable AppleSmartBattery registry row. Four gas-gauge rows (TG0B/C/H/V) yielded 32.10–32.40 °C candidates. PMU tdie/tdev rows fell near 32–34.45 °C, charger rows near 32–34 °C, storage TN0n 34.0 °C, haptics Tarc 34.51 °C. TP0Z was labelled PMU tcal (51.82 °C), a calibration channel, not an operating temperature. No CPU/pACC/eACC or GPU-labelled channel appeared. Duplicate keys TQ0d and TQ0j were present. The original CSV is not uploaded to the public repository.

## Investigation

- [MiniWatts](https://github.com/ResistanceTo/MiniWatts) and its [engineering notes](https://github.com/ResistanceTo/MiniWatts/blob/master/CLAUDE.md): private HID temperature events work on several stock models; hardware names and access vary. The notes report IOReport and certain IOPM/IOPS services blocked on stock iOS 26/27. They describe enumerating all HID services using a null matching filter and SMC-style LocationID keys. The prior successful v1 narrow scan is retained. No upstream source is copied.
- [Apple Silicon HID temperature example](https://gist.github.com/philipturner/81bed277f2942c87ea8825910e91a766): confirms event type 15 and its temperature field; desktop support is not evidence of iOS access.
- [Apple thermal-state documentation](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.enum) and [power notifications](https://developer.apple.com/documentation/xcode/responding-to-power-notifications): public thermal pressure is categorical. It is never converted to Celsius.
- AppleSMC: presence of a registry service does not establish user-client access or key mapping. No SMC commands, user-client opens, guessed SMC layouts, entitlement workarounds, writes, jailbreaks, or IOReport subscription calls are attempted. Registry visibility of three candidate service classes is exposed for evidence only.

Expanded discovery is opt-in. Standard scan uses page 0xff00 usage 5. A second scan clears matching with NULL and inspects up to 512 services for temperature/CPU/GPU labels and usage metadata. Nonstandard candidates require a returned event and IOHIDEventGetType confirming type 15; if the type symbol is absent, nonstandard events are never interpreted. A standard service is retained even if the expanded pass fails to rediscover it. Extra records with the same key/name as standard rows are discarded. The additional scan is private API experimentation, not a guarantee. If it causes crashes, turn off expanded discovery (default off) and report symptoms.

## Data model

CPU/GPU candidates require explicit name evidence; classification excludes PMU, charger, battery, storage, haptics and calibration before CPU/GPU. No CPU inference from PMU response to load. Unknown names remain unknown. Calibration is raw-only and excluded from hottest readings and load cutoff. Raw rows remain visible, including missing and invalid readings. Keyed graphs group equal source, classification, key, name and service count, using a clearly labelled mean only when all duplicate values are valid and within 2 °C; otherwise a gap. Count changes create a separate series. Unkeyed rows are not graphed or benchmarked. Even keyed grouping is provisional, not a verified physical map. Raw individual rows and grouped frame history can both be exported.

## Controlled CPU workload & benchmark

Use only on a dry device in normal room conditions. Start unplugged, nominal state, battery >=25%, no Low Power Mode, standard sampling at 1 second, valid battery reading. One to four cooperative workers, 15/30 s, approximately half duty cycle (~12 ms work, 12 ms rest), no affinity assumptions. Actual integer iterations and a checksum are reported, not a synthetic CPU utilization percentage. Workers independently check system thermal state, Low Power Mode, cancellation and a three-second monotonic watchdog. The main scan stops load at 40 °C battery candidate or 50 °C non-calibration hardware candidate, non-nominal state, charging, invalid/stale readings, pause or leaving foreground. These are conservative cutoff choices, not Apple specifications or a guarantee of physical safety. No automatic repeated stress or thermal-state simulation.

Use the same keyed target, worker count, duration and environment. Mark Cooler OFF and run; wait until baseline is similar, mark ON, repeat. Actual physical cooler status is manual. If both runs complete and baseline is within 1.5 °C, work within 10%, endpoint sample within 3 seconds of target duration, and sensor identity/settings match, report OFF rise minus ON rise. A positive number means less warming; the result is not CPU temperature. Interrupted runs are rejected. Export full CSV to analyse steady-state/longer passive charging experiments using the manual markers. The chart displays individual observations, not extrapolated readings. Keep brightness, ambient, placement and workload consistent; alternate order and replicate. Do not chill below dew point; stop if moisture or excessive heat occurs.

## Device acceptance

1. With standard mode verify original 38 temperature entries (count may vary), battery, and PMU. CPU/GPU must remain unavailable if unlabelled.
2. Enable expanded mode briefly, check raw source and service metadata; capture inventory. Turn off before CPU workload.
3. Tap a keyed graph, observe history and gaps as live samples change. Export both CSVs.
4. Start one worker for 15 seconds with cooler unmarked; confirm iteration count, stop control and automatic finish. Try pause/background; verify workload stops and cannot restart until previous workers finish. Do not heat the device to test cutoffs; pure tests cover those rules.
5. Compare two marked runs on the same PMU or battery key. Reject mismatched and interrupted trials. Never present PMU as CPU.
6. Report exact device model, OS, and only the sensor inventory if desired.
