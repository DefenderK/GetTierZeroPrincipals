# Getting started

## 1. Create local BloodHound configuration

```powershell
Copy-Item .env.example .env
```

Edit the ignored `.env` file:

```dotenv
BHE_HOST=https://your-tenant.bloodhoundenterprise.io
BHE_TOKEN_ID=your-token-id
BHE_TOKEN_KEY=your-token-key
```

All three values must be non-empty. Use a dedicated API token whose user can read the documented endpoints. Signed requests are created automatically; do not paste a browser JWT into these fields.

## 2. Establish the live baseline

```powershell
.\Get-TierZeroPrincipals.ps1
```

The first run writes a baseline under `snapshots\` and report artifacts under `reports\`. It intentionally reports zero added, removed, or changed objects because no earlier live period exists.

## 3. Run the next quarter

Use the same command and environment filter. The latest snapshot is selected automatically:

```powershell
.\Get-TierZeroPrincipals.ps1 -IncludePostureHistory
```

If you supply `-EnvironmentId`, keep exactly the same list between periods. A different tag ID or environment scope stops the run unless `-AllowScopeChange` is explicit.

## 4. Use the local output

The inventory CSV is the simplest downstream input. The findings CSV contains only added, removed, and changed rows, while the JSON report contains the complete run. See [docs/LOCAL-OUTPUT.md](docs/LOCAL-OUTPUT.md) before building a customer-owned transformation.

## 5. Test before publishing

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-GetTierZeroPrincipals.ps1
```

For quarterly scheduling and governance controls, continue with [docs/OPERATIONS.md](docs/OPERATIONS.md). For all parameters and caveats, read [README.md](README.md).
