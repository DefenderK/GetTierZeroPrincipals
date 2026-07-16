# Architecture

The repository has one PowerShell entry point and one reusable module.

```text
Scheduler or operator
        |
        v
Get-TierZeroPrincipals.ps1
        |
        +--> Signed, read-only BloodHound GET calls
        |      available domains (optional)
        |      Tier Zero zone lookup
        |      paginated zone members
        |      posture-history count trend (optional, Enterprise)
        |
        v
src/GetTierZeroPrincipals.psm1
        normalization -> snapshot diff -> findings
        |
        +--> console tables
        +--> local JSON and CSV artifacts
        `--> next local snapshot
```

## Trust boundary

- The only API credential is the BloodHound token.
- Secrets are read from parameters or the ignored `.env` file and are never placed in reports or snapshots.
- All BloodHound requests are `GET`; the tool never changes privilege-zone membership or certification.
- Raw member property bags are reduced to a canonical SHA-256 hash for change detection.
- There is no client, credential, or write path for a downstream system.

## State

Object-level drift requires retained snapshots. Each snapshot includes the Tier Zero tag, environment filter, report ID, timestamp, and normalized records. The next run fails closed when the prior tag or environment scope differs.

## Customer extension boundary

Customers may transform the local JSON/CSV into their own data-management or governance systems. Product-specific identity matching, field mapping, authorization, approvals, and writes remain outside this example.

The exact endpoints are documented in [API-FLOW.md](API-FLOW.md), and output fields are documented in [LOCAL-OUTPUT.md](LOCAL-OUTPUT.md).
