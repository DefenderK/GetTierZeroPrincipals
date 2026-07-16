# GetTierZeroPrincipals

`GetTierZeroPrincipals` is a read-only PowerShell example for recurring BloodHound Tier Zero drift reporting. It retrieves the current Tier Zero privilege-zone membership, compares it with a previous local snapshot, prints readable tables, and writes local JSON/CSV artifacts.

BloodHound supplies the current membership and optional count history. The recurring schedule and retained snapshots are external automation: posture history alone cannot identify which individual objects were added, removed, or changed.

## What the report identifies

- Current Tier Zero membership
- Newly identified Tier Zero objects since the previous snapshot
- Objects no longer present in the same scoped Tier Zero membership
- Name, kind, environment-name, source, or property changes for retained objects
- Optional Tier Zero count history for the reporting period

This repository does not read from or write to a CMDB. Its local outputs use stable BloodHound identifiers so a customer can build its own product-specific transformation.

## Quick demo

No credentials or network access are required:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\Get-TierZeroPrincipals.ps1 -Demo
```

The demo compares four current objects with a four-object prior snapshot and shows one added, one removed, and one changed object. To print only the summary:

```powershell
.\Get-TierZeroPrincipals.ps1 -Demo -SummaryOnly
```

Generated snapshots and reports are written under `snapshots\` and `reports\`; both directories are ignored by git.

## Live configuration

Copy `.env.example` to the ignored `.env` file and set only the BloodHound values:

```powershell
Copy-Item .env.example .env
```

```dotenv
BHE_HOST=https://your-tenant.bloodhoundenterprise.io
BHE_TOKEN_ID=00000000-0000-0000-0000-000000000000
BHE_TOKEN_KEY=replace-with-token-key
```

The script creates signed BloodHound API requests (`bhesignature`) rather than using a short-lived browser JWT.

Run the current inventory and create the first baseline:

```powershell
.\Get-TierZeroPrincipals.ps1
```

Include the optional Enterprise posture-history count trend:

```powershell
.\Get-TierZeroPrincipals.ps1 -IncludePostureHistory
```

Restrict membership and history to specific environments:

```powershell
.\Get-TierZeroPrincipals.ps1 `
  -EnvironmentId 'S-1-5-21-111111111-222222222-333333333', '00000000-0000-0000-0000-000000000000' `
  -IncludePostureHistory
```

Keep the same environment filter from quarter to quarter. The tool stops if the prior tag ID or saved environment scope differs, unless `-AllowScopeChange` is explicitly supplied. This prevents a scope change from appearing as mass drift.

The first run creates a baseline and does not label every current object as newly added. Later runs automatically use the latest snapshot, or a specific baseline can be selected:

```powershell
.\Get-TierZeroPrincipals.ps1 -PreviousSnapshotPath .\snapshots\tier-zero-snapshot-example.json
```

## Local output

Each run can produce:

- Console summary and detailed tables
- Complete JSON drift report
- Current Tier Zero inventory CSV
- Added/removed/changed findings CSV
- Snapshot for the next reporting period

Use `-NoExport`, `-NoSnapshot`, or `-SummaryOnly` when appropriate. `-PassThru` returns the report object to the PowerShell pipeline. The exact fields and downstream integration boundary are in [docs/LOCAL-OUTPUT.md](docs/LOCAL-OUTPUT.md).

## Repository layout

```text
GetTierZeroPrincipals/
|-- Get-TierZeroPrincipals.ps1       CLI entry point
|-- src/GetTierZeroPrincipals.psm1   API, normalization, diff, and export functions
|-- tests/                            Credential-free PowerShell test harness
|-- examples/                         Offline demo data and scheduling examples
|-- docs/API-FLOW.md                  Exact BloodHound calls and processing flow
|-- docs/LOCAL-OUTPUT.md              JSON, CSV, and snapshot contract
`-- docs/OPERATIONS.md                Suggested quarterly operating model
```

## Test

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-GetTierZeroPrincipals.ps1
```

No live tenant is required for the test suite.

## Interpretation notes

- `Removed` means absent from the current membership under the same scope. It can reflect declassification, deletion, collection change, or selector evaluation; review the cause before acting.
- `Changed` reports the normalized fields that differ. A property change is represented as `Properties` because the report stores only a canonical SHA-256 hash, not the raw property bag.
- The tool is read-only against BloodHound and never changes privilege-zone membership or certification.

For endpoint details and official sources, see [docs/API-FLOW.md](docs/API-FLOW.md).
