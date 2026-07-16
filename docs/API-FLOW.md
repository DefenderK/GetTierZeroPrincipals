# BloodHound API and data flow

This document records the API flow implemented by `GetTierZeroPrincipals`. The repository performs only read operations against BloodHound and local file writes.

## Authentication

For unattended quarterly automation, use a BloodHound API token and signed requests:

```http
Authorization: bhesignature <token_id>
RequestDate: <RFC3339 UTC timestamp>
Signature: <base64 chained HMAC-SHA-256>
```

The signature chain covers the HTTP method and exact API path/query, the request date truncated to the hour, and the exact request-body bytes. Use a dedicated least-privilege integration identity.

Official source: [Use the BloodHound API](https://bloodhound.specterops.io/reference/overview)

## Implemented call sequence

### 1. Optional environment-name lookup

```http
GET /api/v2/available-domains
```

The tool uses the response to map member `environment_id` values to readable domain or tenant names. A failure does not block inventory collection; the environment ID remains the display value.

Official source: [Get available domains](https://bloodhound.specterops.io/reference/search/get-available-domains)

### 2. Resolve the Tier Zero privilege zone

```http
GET /api/v2/asset-group-tags?type=eq:1&name=eq:Tier%20Zero
```

The query values are URL-encoded by the script. Type `1` selects a privilege zone and avoids ambiguity with other asset-group-tag types. Use `-TagId` to pin a known zone ID or when the zone name differs.

Official source: [Get Asset Group Tags](https://bloodhound.specterops.io/reference/asset-isolation/get-asset-group-tags)

### 3. Retrieve every Tier Zero member

```http
GET /api/v2/asset-group-tags/{asset_group_tag_id}/members
    ?skip=0
    &limit=1000
    &environments={environment_id}
    &sort_by=id
```

The tool follows the response count and advances `skip` until every page is collected. Multiple environment filters are emitted as repeated `environments` parameters.

Relevant member fields are:

```json
{
  "id": 123,
  "object_id": "S-1-5-21-...",
  "environment_id": "S-1-5-21-...",
  "primary_kind": "Computer",
  "name": "DC01.example.com",
  "properties": {},
  "source": 1
}
```

The stable snapshot key is:

```text
environment_id + "|" + object_id
```

The membership `id` is retained for reference but is not the comparison key.

Official source: [List asset group tag members by ID](https://bloodhound.specterops.io/reference/asset-isolation/list-asset-group-tag-members-by-id)

### 4. Normalize and compare locally

This step makes no API call. The tool normalizes current records and compares them with the prior JSON snapshot:

- Current key absent from the previous snapshot: `Added`
- Previous key absent from current membership: `Removed`
- Same key with a changed name, kind, environment name, source, or property hash: `Changed`

The first run is a baseline and returns no drift findings because no earlier period exists. Member properties are canonicalized and reduced to a SHA-256 hash so changes can be detected without placing raw property bags in output files.

### 5. Optional Tier Zero count trend

```http
GET /api/v2/posture-history/assets
    ?environments={environment_id}
    &asset_group_tag_id={asset_group_tag_id}
    &start={RFC3339 inclusive start}
    &end={RFC3339 exclusive end}
```

This endpoint is BloodHound Enterprise-only. By default, the period starts at the prior snapshot time and ends at the current run time; without a prior snapshot, the start is approximately three months earlier.

Posture history supplies dated counts, not object identities. It is useful context but cannot replace the snapshot diff.

Official source: [Get Posture History](https://bloodhound.specterops.io/reference/risk-posture/get-posture-history)

### 6. Write local artifacts

The tool writes the complete JSON report, current inventory CSV, findings CSV, and next snapshot. It has no downstream API client. See [LOCAL-OUTPUT.md](LOCAL-OUTPUT.md) for the exact transformation contract.

## Optional audit context not used by the tool

```http
GET /api/v2/asset-group-tags-history
```

This route can add actor/action context for asset-group-tag administration. It is not used as the drift source because collection and selector evaluation can change membership without a one-to-one administrative history entry.

Official source: [Get history records](https://bloodhound.specterops.io/reference/asset-isolation/get-history-records)

## Assessment of the proposed flow

The proposed flow is correct with these refinements:

1. Filter the tag lookup to zone type `1`, or pin the zone ID.
2. Paginate the members endpoint and preserve the exact environment scope.
3. Use retained snapshots for object-level quarterly drift.
4. Use posture history only as a count trend.
5. Fail closed when the tag or environment scope changes between snapshots.
6. Export stable local JSON/CSV for any customer-owned downstream transformation.

Endpoint availability and response shapes can vary by deployed BloodHound version. Before production rollout, inspect the tenant specification at `GET /api/v2/spec` and validate the integration identity's permissions and representative responses.
