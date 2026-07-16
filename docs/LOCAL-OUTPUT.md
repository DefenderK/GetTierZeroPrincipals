# Local output contract

The repository only reads BloodHound and writes local files. It does not connect to, authenticate to, or update a CMDB. Customers can use the documented fields below as the input contract for their own transformation or import process.

## Stable identity

Every normalized Tier Zero record has this key:

```text
UPPERCASE(environment_id) + "|" + UPPERCASE(object_id)
```

Use `Key`, or the separate `EnvironmentId` and `ObjectId` fields, to correlate records between quarters. Display names are not stable identifiers.

## Current inventory CSV

`reports/tier-zero-current-*.csv` contains one row per current Tier Zero member:

| Column | Meaning |
|---|---|
| `Key` | Stable compound key used by this tool |
| `EnvironmentId` | BloodHound domain or tenant identifier |
| `EnvironmentName` | Friendly name from the optional domain lookup, otherwise the ID |
| `ObjectId` | Native directory or cloud object identifier |
| `Name` | Current display name |
| `PrimaryKind` | BloodHound object kind |
| `Source` | BloodHound source value |
| `MetadataHash` | SHA-256 hash used to detect property changes without exporting the property bag |

## Findings CSV

`reports/tier-zero-findings-*.csv` contains only object-level drift:

| Column | Meaning |
|---|---|
| `Finding` | `Added`, `Removed`, or `Changed` |
| `Key` | Stable compound key |
| `EnvironmentId`, `EnvironmentName`, `ObjectId`, `Name`, `PrimaryKind` | Object identity and display fields |
| `Details` | Changed field names for a `Changed` row; blank for added or removed rows |

## JSON report

`reports/tier-zero-drift-*.json` is the complete run result. It includes report metadata, scope, summary counts, current inventory, baseline records on a first run, added/removed/changed arrays, optional posture history, and snapshot paths.

## Snapshot

`snapshots/tier-zero-snapshot-*.json` is the input for a later comparison. It stores the tag identity, environment scope, timestamp, report ID, and normalized current records. Preserve snapshots in chronological order and do not transform them before reuse by the tool.

The next run automatically selects the latest snapshot in `snapshots/`, or `-PreviousSnapshotPath` can pin a specific comparison point. A changed tag ID or environment scope fails closed unless `-AllowScopeChange` is explicitly used.

## Downstream transformation

A customer-owned integration can read either CSV or JSON and map the fields to its destination schema. Product-specific matching, ownership, classification, approvals, and writes are intentionally outside this example repository.
