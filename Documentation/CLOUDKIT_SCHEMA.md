# Familjen CloudKit schema contract

Status: design specification only. No CloudKit calls, container entitlement, or sharing flow are enabled by this document.

## Database and sharing boundary

- Each adult's iCloud private database stores that account's family-space membership/invitation metadata and any explicitly private account data.
- The family space is represented by one root `Family` record owned in the creator's private database.
- A `CKShare` is created for that root record. Shared family records are stored in the share's record zone and become visible to accepted participants through their shared database.
- Child profiles are ordinary `FamilyMember` records with role `child`; they do not receive Apple account identities.
- Adult membership is linked to the participant's CloudKit user identity after the share invitation is accepted. Display names are profile data, not authentication.
- Every shared record carries `familyScope` (the normalized family UUID). A fetched record whose scope does not match the active family must be rejected before decoding or applying it.

## Record types and domain mapping

| CloudKit record type | Domain object | Stable record name |
|---|---|---|
| `Family` | `Family` | `Family-<family UUID>` |
| `FamilyMember` | `FamilyMember` | `FamilyMember-<member UUID>` |
| `CalendarItem` | `FamilyItem` | `CalendarItem-<item UUID>` |
| `OccurrenceException` | `FamilyOccurrenceException` | Series UUID + original local calendar day |
| `OccurrenceOverride` | `FamilyOccurrenceOverride` | Series UUID + original local calendar day |
| `ShoppingItem` | `ShoppingItem` | `ShoppingItem-<item UUID>` |
| `GiftIdea` | `GiftIdea` | `GiftIdea-<idea UUID>` |
| `ChristmasGift` | `ChristmasGift` | `ChristmasGift-<gift UUID>` |
| `FamilyMessage` | `FamilyMessage` | `FamilyMessage-<message UUID>` |
| `FamilyNotification` | `FamilyNotification` | `FamilyNotification-<notification UUID>` |
| `HealthRecord` | `HealthRecord` | `HealthRecord-<record UUID>` |
| `HealthPrescription` | `HealthPrescription` | `HealthPrescription-<prescription UUID>` |
| `MedicationPickup` | `MedicationPickup` | `MedicationPickup-<pickup UUID>` |
| `HealthReminder` | `HealthReminder` | `HealthReminder-<reminder UUID>` |

All UUID-backed names use the type prefix and lowercase UUID representation from `CloudKitRecordIdentity`. Occurrence exceptions and overrides use the original scheduled day, not the replacement date/time. This keeps identity stable when an occurrence is moved or its clock time changes.

## Common fields

Every shared record must include:

- `familyScope: String` — normalized family UUID.
- `schemaVersion: Int` — version of the record payload.
- `createdAt: Date` — creation timestamp where the domain object has one, otherwise set by the repository on first save.
- `updatedAt: Date` — last successful local mutation timestamp; used for diagnostics and deterministic conflict policy, not as a substitute for CloudKit change tags.
- `modifiedBy: String` — CloudKit participant identity of the adult who made the latest change, where available.

Use CloudKit record change tags and server change errors for optimistic concurrency. Never resolve a conflict by blindly uploading an older local snapshot over a newer server record.

## Required relationships and fields

- `FamilyMember.familyID` and every family-owned domain object's `familyID` must resolve to the active family root.
- Calendar items preserve title, details, location/coordinates, start/end dates, kind, participant IDs, family-wide assignment, responsible member, recurrence frequency and reminder offsets.
- Occurrence exceptions and overrides preserve the original series date independently of the moved item.
- Shopping items preserve list ID, title, checked state, category and creation time.
- Messages preserve conversation ID/kind, sender member ID, text, sent time and read time. Sender member must belong to the same family. However, the current model has no explicit family ID or participant list on a conversation, and `readAt` is one shared timestamp rather than a per-recipient receipt. The current local sender is always the owner profile. Do not enable multi-device message sync until participant identity, conversation membership and per-user read state are defined.
- `FamilyNotification` currently contains only ID, event type, title, body, creation time and one read timestamp. It has no family ID, recipient, actor or source-record relationship. Treat notifications as device-local presentation state for now; do not upload them as shared family records until targeting and ownership are modeled.
- Health records, prescriptions, pickups, profile information and reminders retain their domain relationships and must not be mixed into another family's share. The explicit health-data sharing gate below overrides the provisional record mapping above.

The final field list for health and notification records must be completed against the full domain models before deploying the development schema. Do not infer fields from UI labels.

### Health-data sharing gate

`HealthVisibility.personal` means local/private. `HealthVisibility.sharedSummary` currently controls display in the app's family overview; it is not consent for cross-account CloudKit sharing. Until a separate, informed consent flow and field-level projection are designed, **no health record, prescription, medication pickup, profile information or health reminder may be automatically uploaded to the family-shared database**. Keep complete health records in the local recovery archive, which is not a CloudKit payload.

## Conflict and deletion policy

1. Treat CloudKit record change tags as the authoritative optimistic-concurrency token.
2. On server-record-changed errors, fetch the server version and reconcile field-by-field; do not overwrite automatically.
3. Preserve stable domain UUIDs across devices and local-to-cloud migration.
4. Represent deletion explicitly (tombstone or CloudKit deletion) and propagate it to local caches. A stale offline device must not resurrect a deleted record without a deliberate restore flow.
5. Keep an exportable local backup until cloud migration has been verified and accepted.
6. Scope all fetches, mutations and share operations to the active family root. Reject cross-family references.

## Migration sequence

1. Export and validate the local snapshot; record entity counts and stable IDs.
2. Resolve or create the family root and map the local family UUID to its CloudKit record.
3. Upload members before dependent records.
4. Upload calendar series before occurrence exceptions and overrides.
5. Upload shopping data and gifts only after their family/member references are validated. Keep messages, notifications and health data out of the first shared-data migration until their explicit identity, recipient and privacy contracts are implemented.
6. Fetch the uploaded dataset back and compare record counts, IDs and key relationships against the export, comparing only the collections approved for cloud sharing.
7. Create/accept the family share and verify both participants can read and make edits to the approved shared collections.
8. Keep local data intact until two-device, offline replay, conflict, revocation and reinstall tests pass.

## Open decisions before production

- Design an explicit, informed consent and field-level redaction model for health data before any cross-account sharing. Existing `sharedSummary` is presentation state only and does not authorize upload.
- Decide whether in-app notifications are shared records or device-local presentation state; local OS notifications remain device-local.
- Define message delivery/read semantics for simultaneous edits and offline sends.
- Define how family ownership transfers if the original owner leaves or loses iCloud access.
- Verify CloudKit container and entitlements on the actual signed app before enabling this schema.
