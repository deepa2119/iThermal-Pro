# iThermal Pro 2.1.0 — native iPhone hardware monitor

**Status: experimental v2 source. A successful v1 device test established HID and battery candidates, not CPU/GPU readings.** The source targets iOS 17+ and uses SwiftUI, Swift Charts, and a minimal Objective-C bridge. The GitHub Actions workflow builds an unsigned arm64 device IPA; Windows Sideloadly supplies the signature. No physical Mac, paid SDK, jailbreak, privileged entitlements, or Apple credentials in the repository are intended. The app has no networking or analytics.

## What is implemented

- Live CPU-labelled and battery-labelled temperature candidates in degrees Celsius, with named source and SMC-style key when available. Never converts thermal state into a numerical temperature.
- Raw temperature service inventory including nil, NaN, duplicate names, and rejected numeric readings.
- Public iOS thermal pressure, battery percentage, charging state, and last successful probe time.
- Foreground sampling at 1/2/5/10 seconds (interval plus query time), pause/resume, optional keep-awake.
- Last 300 samples plotted as points, so no fabricated interpolation; 3,600 samples retained in memory.
- Cooler ON/OFF/unmarked experiment marker, min/max/mean over valid samples, CSV session and inventory export to Files.
- No background monitoring, PiP overlay or charging wattage. Only the optional CPU workload is stopped by the experimental guard; it does not control charging or iOS thermal protections.

## v2 highlights

- Named GPU, PMU, charger, storage and haptic channels; calibration channels excluded from hottest cards.
- Expanded HID search plus registry service visibility diagnostics, opt-in. CPU/GPU remain unavailable unless explicitly labelled temperature events are returned.
- Individual keyed channel history with duplicate-group handling and all-channel CSV export.
- Controlled 15/30-second CPU workload with 1–4 workers and conservative automatic stop conditions.
- Matched Cooler OFF/ON benchmark from genuine readings. Read [v2 research and device checklist](docs/V2-RESEARCH.md).
- Existing bundle ID, iOS 17 target and unsigned arm64 packaging retained. Intel macOS runner retained from the verified v1 build.
- From an existing checkout use GitHub Actions on the `ithermal-v2` branch; do not replace main until reviewed. Download the successful artifact and sign with the same Apple ID / bundle ID to update; export logs from v1 first.

## 1. Build the IPA in GitHub Actions (no Mac)

Use a free GitHub account. **Public repositories expose all source and artifacts**; use one only if comfortable making this anonymous project code public. A private repository may use your included hosted-runner quota; check billing/usage and configure a spending limit before running. Do not upload certificates, Apple passwords, phone logs, or pairing files.

### Browser workflow (no Git install)

1. Extract this ZIP on Windows. Open the inner `iThermal-Pro` directory.
2. Visit https://github.com/new and create an empty repository named `iThermal-Pro`. Choose public or private as described above.
3. On the repository page, use **upload an existing file**. Drag the contents of the inner folder (not the outer folder): `App`, `Core`, `scripts`, `docs`, `project.yml`, `README.md`, `.gitignore`, and `.github`. Keep folders intact. Commit to main.
4. Verify that the repository root has `project.yml` and the path `.github/workflows/build-unsigned-ipa.yml` exists. If the web uploader omits dot-folders, select Add file → Create new file and type that full workflow path, then paste the contents of the included workflow file and commit.
5. Open **Actions → Build unsigned IPA → Run workflow → main → Run workflow**. A push to main may have started it already; avoid duplicate runs.
6. Wait until the run is green. Expand the steps if it fails. A failed test or build intentionally prevents an artifact.
7. Open the successful run → **Artifacts → iThermalPro-unsigned**. Download and unzip it on Windows. It contains `iThermalPro-unsigned.ipa` and `SHA256SUMS.txt`. Do not unzip the IPA itself.
8. In PowerShell from the extracted artifact directory:
   ```powershell
   Get-FileHash .\iThermalPro-unsigned.ipa -Algorithm SHA256
   Get-Content .\SHA256SUMS.txt
   ```
   Compare the hex checksums (case-insensitive).

If directory upload is awkward, install Git for Windows (https://git-scm.com/download/win) and GitHub CLI (https://cli.github.com/). Open PowerShell inside the extracted inner directory. Use your own Git identity, and don't store a password in files:
```powershell
git init -b main
git config user.name "Your name"
git config user.email "your GitHub email or noreply address"
git add .
git commit -m "Initial iThermal Pro source"
gh auth login --web
gh repo create iThermal-Pro --private --source=. --remote=origin --push
```
Use `--public` instead only if you explicitly want public source. If you already created a repository using the web steps, use `git remote add origin https://github.com/YOUR_USERNAME/iThermal-Pro.git` and `git push -u origin main` instead of `gh repo create`. Do not force push or overwrite an existing project.

## 2. Sign and install (Windows, free Apple ID)

1. Follow the official Windows prerequisites on https://sideloadly.io/ (Apple device drivers, desktop iTunes/iCloud components if required by Sideloadly's current instructions).
2. Install Sideloadly. On a borrowed machine, obtain owner's permission and preferably use a separate Windows account and Apple ID.
3. Connect iPhone with a data-capable USB-C cable. Unlock it and accept **Trust This Computer** only if you trust the PC.
4. Launch Sideloadly; select your phone. Drag in the unsigned IPA. Enter your Apple ID in Sideloadly only. Do not share it or its verification code with ChatGPT or GitHub. Leave advanced signing/entitlement options at defaults.
5. Click Start. Complete the Apple authentication prompts. On iPhone, trust the developer profile under Settings → General → VPN & Device Management if required. Enable Developer Mode under Settings → Privacy & Security if prompted; restart and confirm.
6. Launch iThermal Pro. If free developer provisioning is used, plan to re-sign about every seven days; signing limits and Apple policy may change. An unsigned IPA cannot be installed by tapping it in Safari.
7. On a borrowed computer, disconnect, log out of CLI/GitHub/Sideloadly as appropriate, remove locally stored account credentials and downloaded files, and consider resetting Location & Privacy on the iPhone if you want to revoke computer trust (this resets trust and privacy prompts; do not do it unless you intend that effect).

## 3. Validate your iPhone 18 Pro Max

Open **Sensors**, wait a few seconds and export the inventory CSV. See [device test checklist](docs/DEVICE-TEST.md). Send only that sanitized sensor inventory, not Apple IDs or other system diagnostics.

**CPU candidate unavailable is a legitimate outcome.** The sandbox may deny the private APIs or expose PMU, skin or charger channels rather than a CPU die channel. We deliberately do not relabel these as CPU. Registry battery scaling is provisional. See [sensor evidence](docs/SENSOR-RESEARCH.md).

## 4. Developer notes

- Build on a macOS runner using Xcode 15+ and XcodeGen. CI uses macos-15-intel; if GitHub retires that label, switch to a supported standard macOS image.
- `swift test --package-path Core` exercises pure Swift rules; `python3 scripts/test_verify_ipa.py` tests package verification with synthetic ZIP fixtures, not a fabricated device build.
- `bash scripts/build-ipa.sh` generates the Xcode project, compiles the real device target without signing, verifies arm64 iOS Mach-O and bundle structure, and emits the IPA/checksum.
- Source only, not yet compiled or tested on physical iOS hardware. See [validation report](docs/VALIDATION.md).
- Review the code before sideloading. No warranty that private interfaces will remain available.

## v2.1 diagnostics
See [v2.1 diagnostic and device test instructions](docs/V2.1-DIAGNOSTICS.md).
