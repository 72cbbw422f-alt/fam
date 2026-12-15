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
- Occurrence exceptions and overrides preserve the original series date independently of the moved item. Recurring calendar items persist `recurrence_time_zone_identifier` (IANA time-zone identifier); occurrence record names use the original `YYYYMMDD` in that persisted series time zone, never the saving device's current time zone.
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

## Local recovery archive contract

`FamilyLocalMigrationArchive` is a recovery artifact, not a CloudKit upload payload. Capture preserves the local collections even when the migration audit reports unresolved issues, provided the archive's structural identity and record counts are valid. Encoding validates again; file export writes atomically, and file import must decode and validate before any caller can use the archive.

Basic archive validation checks schema and family identity plus every recorded collection count. The stricter `validateForCloudMigration()` gate additionally checks member and owner membership, calendar and health references, gift relationships, recurring occurrence metadata, duplicate stable IDs and the migration audit. A failed validation rejects the whole operation; it must not partially restore or merge records into the live local store.

The archive intentionally retains complete health data for local recovery. That does not grant permission to upload health data to the family share. The future CloudKit migration must build a separate allowlisted payload from approved shared collections rather than uploading the archive itself.

## Migration sequence

1. Capture and validate a protected local recovery archive before migration. Archive validation is separate from migration approval: even when the audit finds unsafe relationships, the original local data must remain exportable for recovery. Run the stricter migration validation and resolve every issue before uploading; record entity counts and stable IDs.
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

## Adult account linking and membership authorization

The current FamilyMember.linkedUserID field is a legacy optional UUID serialized as user_id. It is not a CloudKit user record name, a CloudKit participant identifier, proof of authentication, or proof that an invitation was accepted. Existing values must not be reinterpreted as authenticated Apple identities during migration.

The current local creation flow creates exactly one owner profile with linkedUserID == nil. Additional adult and child profiles are also created locally with no linked user identity. The current model therefore describes family profiles, not authenticated CloudKit membership.

### Required account-linking lifecycle

1. **Unlinked profile** — a local adult profile exists, but no Apple account is associated with it. It may be included in the local recovery archive; it grants no remote access.
2. **Invitation issued** — the family owner creates a CloudKit share invitation. The profile remains unlinked until CloudKit confirms acceptance by the invited account.
3. **Accepted participant** — after acceptance, resolve the CloudKit participant from the accepted share and persist the association using an opaque, provider-specific identity mapping. Never use a display name or a manually entered UUID as authentication.
4. **Revoked or removed** — revoke the share participant's access and mark the profile association inactive. Do not delete the family profile or its historical references merely because account access was revoked.

These are authorization states for adult accounts; they are not new MemberRole values. owner, member and child continue to describe the family profile's role. A child profile is not an Apple account participant and must never receive an invitation or a CloudKit identity merely because it has a profile in the family.

### Authorization invariants

- A CloudKit participant can be associated with at most one active adult profile in the same family unless an explicit multi-profile feature is designed later.
- A child profile must never have an authenticated adult-account association.
- The owner profile is not automatically authenticated just because it has role owner; the creating device's iCloud identity must be resolved and verified independently.
- An accepted share participant must be checked against the active share and family scope before any shared record is read or written.
- Removing a participant revokes access; it does not silently transfer ownership. Ownership transfer requires a separate explicit flow.
- Legacy linkedUserID values are preserved as legacy data during migration but ignored for authorization until a verified mapping is established.

### Migration rule

Do not backfill linkedUserID from display names, local device identifiers, Apple account email addresses, or guessed CloudKit identifiers. During first-device setup, the owner must explicitly verify the current iCloud account and create the share. The second adult must accept the share using their own Apple account before their adult profile is linked. Child profiles remain ordinary family records.

The current app has no CloudKit authentication, invitation acceptance, participant resolution or revocation implementation. This section defines the required behavior only; it does not claim that account linking is active.

## Calendar timezone and occurrence identity gate

Occurrence record names must be derived from the original scheduled calendar day in the recurrence series' authoritative time zone. They must not be derived from `Calendar.current` on whichever device happens to save the record: the same absolute timestamp can fall on different local days on devices configured for different time zones, producing different CloudKit record names.

Before enabling CloudKit writes:

- Persist an IANA time-zone identifier (for example, `Europe/Stockholm`) on each recurring series. Capture it when the series is created; do not silently replace it when a device's system time zone changes.
- Derive the occurrence's original calendar-day key using that stored time zone on every device. Use the same rule for skipped exceptions, moved overrides, migration validation and CloudKit record names.
- Keep the replacement start/end instants separate from the original occurrence identity. Moving an occurrence must not change its record name.
- Define an explicit migration fallback for legacy series without a stored time zone. Use a user-confirmed family time zone or a documented migration choice; do not let each device independently fall back to its own `Calendar.current`.
- Add tests that calculate the identity for the same series on devices configured for different system time zones and prove the persisted series time zone yields the same record name.

The domain model now persists `recurrenceTimeZoneIdentifier` for newly created recurring series, recurrence projection and validation use that identifier when present, and the CloudKit occurrence-name helper requires an explicit valid IANA identifier. Legacy recurring series without the field are flagged by the migration audit and must not be uploaded until their time zone is resolved. CloudKit writes remain disabled until the full migration and cross-device tests are implemented and pass.
