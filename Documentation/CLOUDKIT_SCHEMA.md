# CloudKit schema proposal

Status: design documentation only. This schema is not deployed to CloudKit and does not mean synchronization is implemented.

## Database boundaries

- Each adult's private CloudKit database holds that participant's private account-scoped data.
- The family space is represented by a shared database zone and a `CKShare`.
- A participant must only accept family records from a share they have joined.
- Every family payload carries an explicit `familyScope`; this is an additional application-level boundary check, not a replacement for CloudKit permissions.
- Child profiles are family data records, not Apple account identities.

## Versioned payload envelope

The current codec uses one CloudKit record type, `FamilyPayload`, with these fields:

| Field | Type | Purpose |
| --- | --- | --- |
| `entityType` | String | Logical domain type, such as `FamilyMessage` or `CalendarItem` |
| `familyScope` | String | Lowercase family UUID used for scope validation |
| `schemaVersion` | Int | Payload schema version; currently 1 |
| `updatedAt` | Date | Last-write timestamp supplied by the mapper |
| `payload` | Data | JSON-encoded Codable domain value |

The CloudKit record name is deterministic and type-prefixed. The codec validates the envelope type, logical entity type when requested, agreement between entity type and record-name prefix, canonical UUID record-name format, family scope, finite update timestamp and schema version before decoding.

## Record identity

Logical record names are generated from the domain type and stable UUID. Calendar occurrence exceptions use the series identifier and the original scheduled local date, including its IANA timezone in the identity calculation.

Do not use a replacement date as the identity of a moved recurring occurrence. It must remain attached to its original occurrence.

## Sharing and authorization

- The family root record is the intended root of the family `CKShare`.
- Share invitations and acceptance must use CloudKit-generated share metadata and URLs; do not invent local invitation tokens.
- Verify the participant's share membership before applying writes.
- Revocation must stop subsequent reads/writes and must not silently recreate access from cached state.
- A family-scope match alone does not prove that a participant is authorized.

## Conflict and migration rules

- Do not overwrite a newer remote payload with a stale local copy.
- Compare record type, record name and family scope before comparing versions. A mismatch is rejected rather than merged.
- Ordering timestamps must come from CloudKit server metadata (for example, the server-owned record modification date), never a device-authored `updatedAt` value because device clocks can drift. A strictly newer server timestamp may be accepted; a strictly older incoming version is ignored.
- Repeated mutation IDs are treated as already applied (idempotency).
- Equal timestamps from distinct mutations are surfaced as a concurrent conflict. This includes delete-versus-update; neither side silently wins. The repository must present or apply a deliberate reconciliation policy.
- Unknown schema versions must be rejected and surfaced for migration; never decode them as the current version.
- Keep a recoverable local archive before enabling first sync or changing the active provider.
- The migration preflight requires exactly one owner profile in the family. Zero or multiple owners are treated as an unsafe ownership state and block CloudKit preparation; ownership must be resolved locally before migration.
- A non-empty local outbox without an active family is an orphaned synchronization state. Creating a new family must be blocked until that journal is explicitly recovered or reviewed; it must never be silently rebound to a new family scope.
- The local provider remains the fallback until CloudKit fetch, save, delete, offline replay and two-device conflict handling are implemented and verified.

## Local mutation journal boundary

A CloudKit-neutral outbox value model now exists in `FamilySyncMutationJournal`. Each entry carries a mutation UUID, stable record identity, family scope, operation, opaque encoded payload and retry diagnostics. Pending changes for the same record are coalesced; mutation IDs must be unique across pending entries because they are acknowledgement keys; acknowledged mutation IDs are removed; failed attempts retain the entry and increment retry metadata. Recovery archive validation rejects duplicate mutation IDs as well as duplicate record identities.

The journal is stored as an optional field in the same local JSON snapshot as family state and is written using the existing atomic file replacement. Existing snapshots without this field decode as an empty journal. On load, persisted entries are validated against the active family scope and must have valid operation/payload shape, unique mutation IDs and unique record identities; an invalid journal causes the entire unreadable snapshot to be quarantined and writes to remain blocked until explicit recovery. Enqueue, acknowledgement and retry metadata updates use the same save/rollback path. Selected repository mutations (family root create/rename with initial owner profile, member add/edit/delete, standard-list shopping add/check/delete/clear, gift-idea add/edit/delete, birthday-cascade deletion and birthday edits that remove gift ideas (including conversion away from birthday or removal of an assigned person), plus member-deletion cascades (removed gift ideas receive tombstones), Christmas-gift add/edit/delete and responsible-member reference updates during member deletion, family-chat send, eligible calendar-item create/edit/delete, including recurring series and their atomic occurrence-exception/override cascades, and eligible calendar-reference updates caused by member deletion) enqueue their allow-listed records in that same atomic snapshot write. Health-related calendar kinds (`healthVisit`, `dentist`, `medication`) are excluded from upserts, as are calendar items previously linked to a health record. Editing or deleting a health record, deleting its linked calendar appointment, or converting an appointment into a private health note may emit payload-free tombstones for its linked legacy calendar representation and any stored recurrence exceptions solely to remove old shared copies; no health record, reminder, or other health payload is ever enqueued. Recurring series and their skip/override exceptions now have allow-listed mapping and selected repository mutations are captured as one atomic journal batch: series create/edit, occurrence skip/override, removal of pruned exceptions, conversion to a one-off event, and series deletion with exception tombstones. This remains a local outbox only; no CloudKit worker consumes it. Occurrence skip/edit mutations now fail closed when a legacy series has no valid persisted IANA time zone; they no longer silently reinterpret its dates using the device's current time zone. Direct messages and notification/read-state records remain local-only: notifications are device-generated presentation state, not family-owned records, and are not replicated through the shared zone. This is still only a local outbox: no CloudKit worker consumes it, and unconnected domain mutation paths must not be described as synchronized. Upserts require a payload; deletes are represented as payload-free tombstones. Health data and private-only data must not be enqueued by default. An allow-listed `FamilySyncRecordMapper` now encodes family, member, eligible non-recurring calendar item, shopping item, gift idea, Christmas gift, family message, recurring calendar-series and occurrence-exception/override records, plus payload-free tombstones for UUID-backed and occurrence records. Calendar mapping rejects health-related kinds and recurring series with missing/invalid persisted time zones. Recurring series and their exceptions use the same stable calendar-day identity rules and are journaled together. It validates family ownership for members, calendar items and standard-list shopping items. It deliberately exposes no mapper for health records, health reminders, private favorites, invitations, membership links or health grants. Mapping and queue persistence are available as separate primitives; only the selected mutations listed above are wired to them.

## Data deliberately excluded from automatic sharing

Health records, prescriptions, medication pickups and other sensitive health information must not be added to the family shared zone by default. Any future sharing requires an explicit product-level consent and authorization design. A technical access-grant model is not, by itself, proof of legal guardian consent.

## Implementation status

Implemented:
- Stable logical record identity helpers.
- Version 1 Codable payload envelope.
- Family-scope and optional logical-entity validation, including a check that the record-name prefix agrees with the stored entity type.
- Unit tests authored for round-trip, family-scope rejection, entity-type rejection, record-name/entity-type inconsistency, missing update timestamp, non-canonical UUID identity and unknown-version rejection.
- CloudKit-neutral conflict comparison policy and tests for server-authoritative timestamp ordering, idempotency, concurrent edits, delete-versus-update and identity/scope rejection.

Not implemented:
- CloudKit container configuration and entitlements.
- CloudKit schema deployment.
- Family root record and `CKShare` lifecycle.
- CloudKit repository, query/fetch/save/delete operations.
- Extend atomic journal capture to remaining approved domain mutation paths, with explicit privacy handling for each.
- Atomic repository capture for notifications and remaining deletion cascades outside the currently covered member/calendar, birthday/gift, shopping, Christmas-gift and recurrence paths.
- Repository mutation capture, CloudKit transport/replay and integration of conflict decisions. The journal is persisted and has explicit store APIs. An allow-listed mapper and boundary tests exist, but selected repository mutations (member add/edit/delete, standard shopping add/check/delete/clear, gift-idea add/edit/delete, birthday-cascade deletion and member-deletion cascades (removed gift ideas receive tombstones), Christmas-gift add/edit/delete and responsible-member reference updates during member deletion, family-chat send, eligible calendar-item create/edit/delete including recurring series and exception cascades, and eligible calendar-reference updates caused by member deletion) now enqueue in the same atomic snapshot write. Direct messages are explicitly kept local-only and never enter the shared-family journal. Other repository mutation paths, unrelated deletion cascades and notifications are not yet wired. All health-related calendar entries remain local-only by design until their complete sharing and consent boundaries are implemented; the only exception is payload-free legacy-cleanup tombstones when a health appointment is deleted or converted to a private note, which never share health data. Recurrence journal capture is still only local outbox persistence; it is not evidence of live cross-device synchronization. No CloudKit worker consumes the journal. The comparison policy is not yet wired into synchronization.
- Physical-device tests with two separate Apple IDs.

This document is a proposal and implementation boundary, not a claim that the app currently synchronizes.

### Local outbox scope enforcement

Manual outbox insertion is accepted only while an active family exists and the entry's `familyScope` exactly matches that family's canonical CloudKit scope. Entries without an active family or with a different family scope are rejected before persistence. This prevents a caller from attaching orphaned or cross-family mutations to the current local snapshot.

### Recovery archive and pending outbox

Recovery archives preserve the local sync journal alongside the domain snapshot. Restore rehydrates those pending entries rather than silently dropping them. Archive validation requires every journal entry to have a valid operation/payload shape, a family scope matching the archive family, a unique record type/name pair, and unique mutation IDs. The same invariants are checked when loading the local snapshot; an invalid persisted journal quarantines the complete snapshot rather than allowing ambiguous acknowledgements. The journal remains an unacknowledged local outbox only; restoring it does not claim that any CloudKit operation was delivered.
