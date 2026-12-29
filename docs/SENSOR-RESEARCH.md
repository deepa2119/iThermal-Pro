# Sensor investigation and implementation rationale

Research date: 29 December 2026.

MiniWatts is an Apache-2.0-licensed sideload-only project:
- https://github.com/ResistanceTo/MiniWatts
- https://github.com/ResistanceTo/MiniWatts/blob/master/CLAUDE.md
- https://github.com/ResistanceTo/MiniWatts/releases

Its engineering notes document runtime IOKit symbol resolution, HID services, AppleSmartBattery registry temperature, duplicate LocationID keys on iOS 27, gas-gauge channels, and CPU cluster labels pACC/eACC. The reported iPhone 18 Pro Max dump demonstrates service duplication; it does not prove this app's access on your device. MiniWatts derives its PMU access from ChargeSpeed. This project independently implements a narrow temperature-only probe based on public descriptions; no upstream source files are bundled. Direct source checkout could not be completed in this workspace; findings are from indexed upstream README and engineering notes. Further API references:
- https://github.com/fermion-star/apple_sensors/blob/master/temp_sensor.m
- https://gist.github.com/philipturner/81bed277f2942c87ea8825910e91a766
- https://developer.apple.com/documentation/foundation/processinfo/thermalstate

## Measurement contract

| Channel | Method | Confidence |
|---|---|---|
| CPU | HID vendor page 0xff00, usage 5, temperature event 15, field 15 << 16; explicit CPU/pACC/eACC label | Experimental source label; not proven die/junction location |
| Battery fallback | Same HID query, labelled battery or gas gauge | Experimental, may be gas-gauge rather than cell |
| Battery registry | AppleSmartBattery Temperature / 100 | Community documented conversion, unverified for this device |
| Thermal state | ProcessInfo.thermalState | Public categorical API |
| Level / charging | UIDevice battery monitoring | Public API |

The HID API is dynamically loaded using dlsym, no private SDK dependency or entitlement request. The probe only reads; no kernel/SMC writes, hooking, jailbreak or sandbox changes. A single serial queue owns the client and all reads. CF Copy/Create objects are released except for the process-lifetime client/library. On a simulator, private hardware paths return no data.

Only page 0xff00 usage 5 is queried, so the program doesn't mistake voltages, currents, or unknown units for temperatures. Values outside -40…150, zero (ambiguous sentinel), NaN and infinities are rejected. The raw result remains visible. Registry conversion is additionally gated to raw 1000…10000 (10…100 °C), conservatively rejecting ambiguous scales and potentially rejecting genuine extreme temperatures. No auto unit guessing.

CPU display is the hottest valid CPU-labelled channel on the current scan, not a composite model. Battery selects the valid registry candidate first; otherwise one actual stable-sorted battery-labelled channel (name, key, service index) is shown. Duplicate services remain separate in the inventory even when keys coincide, with deterministic ordering; the selected CPU channel may switch. Service index is scan-specific, not a stable hardware identifier. No averaging duplicates or claiming exact cell temperature. Stats describe the displayed candidates and may include different sources; CSV preserves each source. If matching is missing or returns only unlabeled/other channels, the main card remains unavailable.

If future inventory reveals unambiguous new labels, refine the catalog with evidence from your phone. Do not just promote the hottest PMU sensor to CPU.
