# Physical device validation checklist

Do not deliberately overheat the phone, use extreme temperatures or disable system thermal protections. Keep ambient conditions stable. Stop if iOS issues a heat warning or becomes uncomfortably hot.

1. Install using Sideloadly and note iPhone model, iOS version and build.
2. Launch app for 30 seconds at room temperature with no charger. Check the thermal state and battery level update. Check the Sensors tab for HID count, registry status and raw values.
3. Export inventory CSV. Check whether CPU-labelled channels (pACC, eACC, CPU) exist. If absent, CPU remains unavailable. Do not interpret PMU / GPU / charger temperatures as CPU.
4. Check gas-gauge names and registry Temperature raw value. Verify candidate conversion against another established tool if available, understanding both may use the same undocumented source. A plausible value alone is not ground truth.
5. Run a normal activity such as video playback briefly. Return to iThermal and observe new readings. If only public thermal state changes, that is not a °C value.
6. Pause, background, resume, change interval. Verify timestamps update, old values are not asserted as live while paused, and no background promise is made.
7. Cooler experiment: keep brightness, workload, charger and ambient conditions similar. Record Cooler OFF then Cooler ON; mark each phase. Repeat with order reversed if possible. Allow stabilization. Export session CSV. Compare the same sensor key/source across phases; omit missing values and do not mix channel identities. Record ambient temperature separately.
8. Export both CSVs to Files, open them and confirm actual source IDs and blanks for missing numerical readings.
9. Check on-device overhead via normal Settings → Battery data over longer use, and note that the monitoring app itself generates some heat.
10. If there is an error, provide the exact Sideloadly or CI error, iOS version, and sanitized sensor inventory. Do not send Apple credentials, UDID, device serial or pairing records.

Expected outcomes: full CPU and battery candidates, only battery, only CPU, or no numerical temperature. All are valid diagnostic outcomes. The last case still shows official thermal state if available.
