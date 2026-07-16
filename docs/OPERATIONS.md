# Quarterly operating model

BloodHound provides the identity-risk source data. The recurrence, snapshot retention, review decisions, and any downstream transformation belong in the customer's automation and governance process.

## Quarterly sequence

1. Confirm BloodHound collection and analysis completed for all in-scope environments.
2. Run the tool with the same Tier Zero tag and environment scope used for the prior snapshot.
3. Store the JSON report, CSV files, and snapshot in a controlled evidence location.
4. Review added, removed, and changed objects with identity security and service stakeholders.
5. Record the reason, accountable party, due date, and approved corrective action in the customer's governance system.
6. Correct BloodHound selectors, certifications, or other source systems through their normal approved processes.
7. Carry open exceptions and overdue actions into the next review.

## Suggested governance views

- Current Tier Zero inventory by environment and object kind
- Added and removed objects, including a reviewed reason for each removal
- Changed object names, kinds, sources, environment names, or properties
- Count trend as context, not as the object-level audit record
- Open exceptions, remediation status, and prior-quarter carryover
- Customer-owned enrichment such as classification and accountability, if desired

## Controls

- Use a dedicated BloodHound API token and signed requests.
- Grant only read permissions required by the documented routes.
- Use an enterprise secret store for production automation; `.env` is a local example.
- Keep snapshots and reports immutable and access-controlled because identity data can be sensitive.
- Monitor HTTP 401, 403, 429, pagination failures, empty environments, and unexpected count drops.
- Treat a changed tag ID or environment filter as a failed comparison unless the scope change is explicitly intended.
- Do not automatically interpret removal as remediation; confirm collection and selector behavior.

## First-run and exception handling

The first run establishes the baseline; it does not present all current objects as new. If a later report shows unexpected mass additions or removals, stop and check collection health, the selected tag, environment filters, and snapshot selection before distributing it.

For customer-specific production patterns, coordinate with the customer's SpecterOps representative or support team. This repository is a technical starting point, not a statement of official managed-service behavior.
