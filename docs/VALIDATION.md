# v2 validation report — 31 December 2026

- Base source verified by comparing all local Git blob hashes against main commit 91097c79f0c4882c257203685bb9094012e1fe0c. Only runner config differed from the original v1 ZIP; current Intel runner retained.
- Python IPA verifier: 5/5 passed. Bash syntax, plist, workflow YAML and bundle ID checks passed.
- Swift unit tests: 12 methods configured, including six new regression methods; Swift/Xcode not installed in the workspace. Native compile and test are required in GitHub Actions. No fabricated results.
- Device v1: actual user sensor inventory analysed; battery candidates and 38 HID rows observed. v2 experimental expanded scan, workload cutoffs in practice, graph rendering and cooler benchmark not yet verified on physical device.
- User's original sensor CSV and credentials not included in the repository.
