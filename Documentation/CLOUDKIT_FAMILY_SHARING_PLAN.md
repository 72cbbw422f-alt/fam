# CloudKit family sharing plan

Status: architecture proposal and implementation checklist. No CloudKit integration is enabled yet.

## Goal

Allow two or more adults, each using their own Apple Account on an iPhone or iPad, to participate in the same family space. A family owner can invite additional adults. Child profiles remain records managed by adults and do not need Apple Accounts.

## Verified starting point (2026-12-29)

- The app currently uses `LocalFamilyStore` and an atomic JSON snapshot in Application Support.
- Each installation has independent data. There is no sign-in, CloudKit, backend, invitation flow or cross-device synchronization.
- `FamilyRepository` is provider-neutral and is the intended boundary for a future remote implementation.
- `FamilyMember.linkedUserID` exists in the domain model, but is not an authenticated account identity or a working membership link.
- The app and widget entitlements currently contain only the App Group entitlement. No iCloud/CloudKit capability or container is configured.
- The app already registers the `familjen` URL scheme, which could be used for invitation deep links after a secure invitation flow is implemented.

## Proposed membership experience

1. The first adult creates a family and becomes its owner.
2. The owner chooses **Invite adult**. The app creates a short-lived, single-use invitation associated with the family and the intended participant.
3. The owner shares an invitation link or QR code using the system share sheet.
4. The invited adult opens the link on their device, signs in to iCloud with their Apple Account if needed, reviews the family name and inviter, and explicitly accepts.
5. The invitation is validated and the adult becomes a participant in the family’s CloudKit shared zone.
6. The family space appears on both devices. A participant can later invite another adult if product permissions allow it.
7. Child profiles are created and managed inside the shared family space; they do not need Apple Accounts.

Invitation links must not grant access merely because a URL was opened. Acceptance must be explicit, validated by CloudKit sharing, and safe against expired or replayed invitation tokens.

## CloudKit data architecture

- Use the owner's CloudKit private database for the family root record and create a shared record zone / `CKShare` for the family data.
- Invitees accept the `CKShare` and access the family through their CloudKit shared database.
- Keep the family root, adult/child profiles, calendar items, recurring occurrence exceptions/overrides, shopping state, gifts, messages and family notification records in the shared family zone when they are intended to be visible to all participants.
- Keep device-only preferences, local notification scheduling state and private drafts local or in the participant's private database as appropriate.
- Do not use the public database for private family information.
- Do not assume a private database automatically shares data between different Apple Accounts. CKShare participation is required.
- CloudKit is not a custom end-to-end encrypted messaging service. Clearly document the access model and avoid describing it as such.

## Identity and permissions

- CloudKit participant identity is authoritative for adult membership. Do not treat a display name or a locally generated UUID as authentication.
- Maintain a stable mapping between CloudKit participant identity and the app's adult member record.
- Owner and adult-member roles must be enforced in write operations, not just hidden in the UI.
- Child profiles have no CloudKit participant identity and cannot accept invitations or sign in as a child.
- Define owner transfer, participant removal, leaving a family, and recovery before release. Removing a participant must revoke their shared-zone access, not merely delete a profile row.
- Validate all record references against the current family and active membership.

## Synchronization and conflict handling

- Implement an explicit CloudKit repository behind `FamilyRepository`; retain `LocalFamilyStore` as a local/test implementation.
- Use record IDs and change tags, handle server change tokens, retries, offline writes and partial failures.
- Define conflict policy per data type. For example, shopping check state and read state need deterministic reconciliation; calendar edits need a visible conflict strategy rather than silently overwriting one person's changes.
- Messages need stable message IDs, sender participant mapping, sent/delivered/read semantics, ordering and duplicate suppression.
- Refresh the UI from remote changes and use CloudKit subscriptions/remote notifications only after basic sync is reliable.
- Local notifications remain device-specific unless a separate shared-notification design is explicitly adopted.

## Local data migration

- Before enabling sharing, present a preview of the local family that will be uploaded.
- The family owner explicitly confirms migration.
- Upload a complete validated snapshot, preserve IDs where safe, and verify record counts and relationships before marking migration complete.
- Never silently merge two independently created local families. If the invited adult already has local data, preserve it and ask how to handle it; do not overwrite it.
- Keep a recoverable local export until remote migration has been verified.
- Make migration idempotent so retries cannot create duplicate records.

## Implementation phases and acceptance gates

### Phase 0 — account and capability readiness
- Confirm Apple Developer team and app identifier ownership.
- Enable iCloud / CloudKit capability for `se.familjen.app`.
- Create and configure the production CloudKit container; verify development and production environments.
- Confirm signing entitlements and container configuration in a real Xcode build.
- Do not claim this is complete until capability and container are verified in the Apple developer configuration.

### Phase 1 — domain and repository design
- Define CloudKit record types, schema versioning and stable identifiers.
- Define adult membership, invitation, owner transfer and removal rules.
- Add repository-level async operations and explicit sync state/error reporting without breaking local behavior.
- Add deterministic serialization and migration validation tests.

### Phase 2 — family sharing
- Create family root, shared zone and CKShare.
- Implement invitation creation, share acceptance, participant mapping and membership refresh.
- Test two separate Apple Accounts on two physical devices.

### Phase 3 — full data synchronization
- Sync calendar, profiles, shopping, gifts, messages and notifications with conflict handling.
- Add offline/reconnect, duplicate delivery, concurrent edits and participant-removal tests.
- Add CloudKit subscriptions/remote notifications after data synchronization is stable.

### Phase 4 — migration and release readiness
- Test local-to-cloud migration and recovery.
- Verify two-way updates for every shared data category.
- Verify access revocation and child-profile behavior.
- Verify iPhone and iPad.
- Only then consider a physical TestFlight build, subject to explicit user approval.

## Required two-device acceptance tests

- Owner creates a family and invites an adult using a separate Apple Account.
- Invitee accepts; both devices show the same family and membership.
- A calendar event created on device A appears on device B, and vice versa.
- Calendar edits and deletions propagate without losing unrelated fields.
- Shopping item creation and checked state propagate in both directions.
- Family and direct messages appear on the other device with correct sender and read state.
- Offline changes synchronize after reconnect without duplicate messages or records.
- An invited adult cannot access the family before accepting.
- A removed participant loses access.
- Child profiles remain visible and manageable without child accounts.
- Existing local data on either device is not silently overwritten during joining or migration.

## Explicit non-goals

- No public family directory.
- No access by uninvited users who merely possess a guessed family identifier.
- No child Apple Account requirement.
- No custom backend or third-party authentication unless CloudKit proves insufficient and the product owner approves a different architecture.
- No IPA packaging, TestFlight upload or merge to `main` as part of this planning work.


## Additional implementation findings — 2026-12-29

A second source audit identified repository-level work that must precede a reliable CloudKit adapter:

- `FamilyRepository` currently exposes synchronous mutation methods and synchronous in-memory collection getters. CloudKit operations are asynchronous and can fail after a network round trip. A remote adapter must not pretend a remote save succeeded synchronously or expose optimistic state as committed state without an explicit pending/error model.
- `FamilyCalendarViewModel` and `ShoppingListViewModel` contain empty `startRealtimeIfNeeded()` / `stopRealtime()` methods. They are placeholders, not functioning subscriptions.
- View models currently call the repository mutation methods and then inspect a shared `persistenceError` string. This is adequate for the local adapter but is too coarse for remote errors, permission failures, offline queues and per-operation retry.
- The factory currently always returns `LocalFamilyStore.shared`. There is no account/session state or repository selection based on CloudKit availability.
- `FamilyMember.linkedUserID` is a UUID optional. It cannot safely represent a CloudKit participant identity; add a separate stable participant mapping rather than overloading this field.
- The repository surface is broad: calendar occurrences, shopping, gifts, notifications, health data and messages all need a deliberate shared/private classification. In particular, health records marked personal must not accidentally become visible to every CKShare participant just because they share a family root.

### Required repository refactor before remote writes

1. Introduce explicit async repository commands returning typed success/failure results; avoid a single mutable `persistenceError` as the contract for remote operations.
2. Introduce a published/read model with sync state (local pending, syncing, synced, failed) and last successful server change token/time.
3. Keep local persistence as an offline cache and queue mutations with stable operation IDs so retries are idempotent.
4. Implement remote change fetching and subscription lifecycle; view-model realtime methods must start and stop a real subscription/observation task.
5. Define field-level privacy classification before mapping models to CloudKit records. Personal health data requires a private per-participant location or a separate explicit sharing control; it must not be put into the shared zone by default.
6. Add tests for network failure, permission denial, duplicate retry, concurrent edits, account switching, share revocation and migration interruption.

No production CloudKit code should be added until this repository contract and health-data privacy model are settled. The current local beta must remain functional while the remote path is developed behind a feature/configuration boundary.


## Implementation checkpoint — 2026-12-30

The current branch now contains the first operation-outcome groundwork, but it is not yet a CloudKit-ready repository contract:

- `RepositoryFailure`, `RepositorySyncDisposition`, `RepositoryMutationReceipt` and `RepositorySyncState` model failure, local/queued/confirmed disposition, stable operation IDs and user-visible sync state.
- Calendar, shopping, messaging and health mutation paths have begun returning operation-specific outcomes. The facade and broad repository surface are still predominantly synchronous; these types do not by themselves provide a durable outbox, remote acknowledgement, retry, or server change-token handling.
- The widget projection has an explicit fail-closed health-privacy boundary: personal health visits are excluded; shared health visits are reduced to a type-only summary; orphaned or inconsistently linked health visits are excluded. This is a local widget projection, not a complete CloudKit field-classification policy.
- `FamilyStore.refresh()` still publishes the local repository snapshot and writes the widget projection. A future remote adapter must define which values are committed, pending, stale or failed before this facade can safely represent remote state.

### Next engineering gate

Before implementing a CloudKit adapter, complete a repository-wide classification table for each model and field (shared family data, participant-private data, device-only data), including all health models and free-text fields. Then define the async command/read contract and durable outbox semantics, including operation-ID persistence, retry idempotency, conflict resolution and account-switch behavior. Keep the CloudKit implementation behind a separate provider boundary until those contracts and their tests are in place.

No CloudKit capability, container, CKShare flow, remote sync, or two-device behavior is claimed as implemented by this checkpoint.


## Data classification baseline — 2026-12-30

This is a conservative schema-level baseline for the first CloudKit mapping. It is not a claim that CloudKit records or field-level access controls exist yet. “Shared zone” below means the family CKShare only after an explicit family has been created and membership has been accepted. “Private” means the participant's private database or local encrypted storage, not a field hidden only by the UI.

| Model / field group | Initial placement | Mapping rule |
|---|---|---|
| `Family` identity and display name | Shared family zone | Root metadata only; membership/owner authority comes from CloudKit participants, never the UUID alone. |
| `FamilyMember` child/adult display name, role, symbol | Shared family zone | Shared family profile data. Adult role is descriptive only until tied to an authenticated CloudKit participant. |
| `FamilyMember.linkedUserID` | Do not map as authentication | Legacy UUID is not a CloudKit identity. Replace with a separate participant mapping keyed by CloudKit participant identity. |
| `FamilyItem` ordinary family calendar fields | Shared family zone, subject to explicit event visibility | Title, dates, participants, recurrence and location can reveal sensitive routines; share only as family-calendar content, never treat a family zone as public. |
| `FamilyItem` healthVisit and any health-linked calendar item | Private by default | A health visit may only publish a deliberately constructed summary after explicit `sharedSummary` consent. Never upload raw details, notes, provider, clinic, address, coordinates or reminder offsets into the shared record. Fail closed for orphaned/ambiguous links. |
| Occurrence exceptions and overrides | Follow parent calendar item's scope | Reject orphaned or cross-family references; an override must not widen the parent item's visibility. |
| `ShoppingList`, `ShoppingItem` | Shared family zone | Item title, category, checked state and timestamps are shared household state. Resolve concurrent check-state changes deterministically and document the policy. |
| `GiftIdea` | Participant-private initially | Gift notes and ordered state may reveal a surprise. Do not share until a product-level visibility/recipient policy is defined. |
| `ChristmasGift` | Shared family zone only if explicitly treated as collaborative | Recipient, title, note and purchase state can reveal surprises; default to private until the UI offers a clear shared/private choice. |
| `FamilyMessage` with kind `family` | Shared family zone | Sender must map to an accepted participant; stable message ID, ordering and read-state rules required. |
| `FamilyMessage` with kind `direct` | Restricted participant scope, not whole-family by default | The model currently has no explicit recipient/participant set. Do not map direct messages to a family-wide shared zone until conversation membership is modelled and validated. |
| `FamilyNotification` | Device-local initially | Model has no recipient or participant scope. Do not broadcast notifications to every share participant; redesign with explicit audience and privacy classification first. |
| All `HealthRecord` fields | Participant-private by default | This includes type, title, date, provider, clinic, location, address, coordinates, notes, status, reminders and calendar linkage. `sharedSummary` must be a separate projection containing only approved summary fields; it must not expose the source record. |
| All `HealthPrescription` fields | Participant-private by default | Medication name, validity, repeats, renewal state and notes are sensitive. A future shared projection requires explicit consent and minimal fields. |
| All `MedicationPickup` fields | Participant-private by default | Medication name, prescription link, due date and status remain private unless a separately approved sharing flow is added. |
| All `HealthProfileInformation` fields | Participant-private by default | Allergy, intolerance, care contact and important information are sensitive even when the display label sounds operational. |
| All `HealthReminder` fields | Device-local/private by default | Reminder title, target ID and fire time can disclose health information. Local notification scheduling state must not be shared. |
| Local outbox, retry state, server change tokens, sync diagnostics | Device-local | Persist operation IDs and delivery state locally; never place tokens or diagnostics in the shared family zone. |

### Non-negotiable enforcement rules

1. Default unknown models, fields, enum cases and references to private/rejected; never default them to shared.
2. Enforce family ID and accepted participant membership at the repository boundary for every read and write. UI filtering is not authorization.
3. For health data, a `sharedSummary` flag is not permission to serialize the full source model. Build a distinct allow-listed summary record and test that private fields are absent.
4. A shared record must not contain a reference that lets another participant fetch a private record without an independently authorized path.
5. Account switching must clear the active family projection and stop subscriptions before loading another participant's data.
6. Participant removal must revoke CKShare access and invalidate cached shared data; deleting a profile row alone is insufficient.
7. Until direct-message recipients, notification audiences and gift visibility are explicit in the domain model, those records remain outside the shared zone.

### Open product decisions before schema freeze

- Should gift ideas be visible to all adults, or only the adult who created them?
- Should Christmas gifts be collaborative or support private surprises?
- What exact fields may be included in a shared health summary, and who can approve that visibility for a child profile?
- What are the participant IDs for a direct conversation, and who can add/remove participants?
- Which notification events are family-wide versus participant/device-specific?

These decisions are intentionally left open rather than guessed. No production CloudKit code should be generated from this baseline until the open decisions and authorization tests are settled.


## Async repository contract proposal — 2026-12-30

The existing `FamilyRepository` is a synchronous, main-actor protocol. Its getters expose in-memory arrays and many mutation methods return `Void`; some newer operations return `Result<Bool, RepositoryFailure>`. This is a useful local-store contract but is not a safe remote contract. A CloudKit adapter must not be added as a drop-in implementation of these synchronous methods.

### Target contract

Introduce a separate async boundary rather than changing every current call site in one risky migration:

- `FamilyCommandRepository`: async mutation commands returning `Result<RepositoryMutationReceipt, RepositoryFailure>`.
- `FamilySnapshotRepository`: async initial snapshot and incremental snapshot/change fetches, scoped to an authenticated participant and active family.
- `FamilySyncEngine`: owns durable outbox delivery, remote change-token persistence, retry/backoff, idempotency and sync-state publication. It is not a view model and must not own SwiftUI state.
- `LocalFamilyStore`: remains the local persistence implementation and offline cache. Existing synchronous UI paths remain supported during migration; adapters bridge them only where semantics are honest.

A command receipt must distinguish local acceptance from server confirmation. A successful local write is not a successful CloudKit write. Use `RepositorySyncDisposition.localOnly` for the local-only provider, `.queued` only after a durable outbox transaction has committed, and `.synchronized` only after the server acknowledges the operation. Do not issue a queued receipt if the operation ID or payload was not durably stored.

### Minimum operation envelope

Each queued operation should persist:

- Stable `operationID` (created once per user intent and reused on every retry).
- Family ID, authenticated participant mapping and model/record ID.
- Operation kind (create/update/delete) and schema version.
- Base server change tag/revision where applicable.
- A validated, privacy-filtered payload or a reference to a locally persisted payload.
- Creation time, attempt count, next eligible retry time and delivery state.

Do not persist raw health payloads in a shared outbox. Private operations must be routed to the participant-private store. Do not log message text, health content, invitation tokens or other private payloads in diagnostics.

### Delivery and conflict rules

1. Commit the local data change and outbox operation atomically. If either write fails, roll back both and return a persistence failure.
2. Deliver operations in dependency order per family/record, not by relying on global wall-clock timestamps.
3. Retry transient network/server failures with bounded exponential backoff and jitter; permission denial and revoked membership are terminal until the user/account state changes.
4. Treat a repeated operation ID as the same logical operation. The remote adapter must deduplicate it and return the original acknowledgement rather than creating a second record.
5. For updates, compare the server change tag. Never silently replace a newer remote version. Return a conflict with enough metadata for a field-aware merge or user-visible resolution.
6. Deletes must be represented as idempotent tombstone/delete operations until acknowledged; a local disappearance alone is not proof of remote deletion.
7. Apply remote changes to the local cache transactionally, advance the server change token only after the corresponding changes are committed, and safely replay a page if the process terminates mid-application.
8. When membership is revoked or the active Apple Account changes, stop delivery and subscriptions, clear the active shared snapshot, and prevent queued operations from being sent under a different participant identity.

### Staged migration plan

- **A. Define value types:** add command envelope, outbox state, remote change cursor and conflict metadata as pure domain types. Add Codable round-trip and equality tests.
- **B. Build local outbox:** implement durable atomic enqueue/claim/ack/retry operations against an injectable store. Test process-restart recovery, duplicate enqueue, retry and failed transaction rollback.
- **C. Add async façade:** migrate one low-risk feature (shopping) end-to-end. Keep legacy synchronous methods as local-only compatibility paths; do not make them appear remotely committed.
- **D. Add change application:** implement versioned remote snapshot application, token advancement and stale-update conflict tests using a fake transport.
- **E. Add CloudKit transport:** only after A–D and Apple capability/container setup are verified. Test permission failure, network loss, account switching, revoked shares and concurrent writes against two separate Apple Accounts.

### Acceptance tests before any real CloudKit adapter

- Re-enqueuing the same operation ID never creates duplicate local or remote records.
- A crash between local mutation and enqueue cannot leave an untracked mutation.
- A crash during remote page application cannot advance the cursor past unapplied changes.
- A failed remote write remains visibly pending/failed and is not reported as synchronized.
- A stale change tag produces a conflict and preserves both versions until resolution.
- An account switch cannot deliver the previous account's queued operations.
- Revoked membership blocks subsequent reads and writes and clears cached shared projections.
- Health/private payloads are absent from shared records, logs and family-wide notifications.

This proposal is deliberately separate from the current protocol so the working local beta is not destabilized by an incomplete asynchronous rewrite.


## Durable outbox implementation checkpoint — 2026-12-30

The first local outbox storage primitive is now implemented as a provider-neutral domain component:

- `RepositoryOutboxStore` is an actor, so concurrent callers in one process cannot claim the same operation simultaneously.
- The store persists its metadata snapshot using an atomic file replacement.
- Enqueue is idempotent when an existing operation ID has the same envelope; reusing the ID for different metadata is rejected as a collision.
- Claiming is scoped to the exact family and participant identity. Only pending operations and retry-scheduled operations whose retry date is due can be claimed.
- Retry, acknowledgement and terminal failure use the guarded envelope lifecycle transitions.
- On store initialization, previously in-flight operations are reset to pending and can be retried with the same operation ID after an interrupted process.

### Current boundary and remaining work

This is a durable metadata outbox primitive, not yet an end-to-end transactional repository:

- The operation payload is intentionally not stored in the envelope. A payload store and a strict scope-aware resolver are still required.
- The outbox file is not yet committed in the same transaction as `LocalFamilyStore`'s family snapshot. The required atomic local-mutation-plus-enqueue guarantee is therefore not met yet.
- The file store is a single-process local primitive. Cross-process coordination, file protection/encryption policy, storage migration and corruption recovery need explicit design and tests.
- No network transport, CloudKit write, server acknowledgement, server cursor application or two-device sync is implemented.
- The actor serializes claims within one app process; it does not by itself provide cross-device or cross-process locking.

The next gate is to add payload references and a transaction boundary that can atomically persist the local model mutation and outbox row, then test rollback and crash recovery. Do not report a command as `queued` until that combined transaction is committed.


### Idempotency correction — 2026-12-30

A follow-up review found that comparing the entire envelope during enqueue would incorrectly reject a replay after the stored operation had moved from `pending` to `inFlight` or `retryScheduled`. Delivery state is mutable and must not be part of the logical operation identity.

The store now compares immutable operation/routing metadata for a repeated operation ID and leaves the existing delivery state untouched. Reusing the same ID with different family, participant, entity, kind, schema, privacy scope, base change tag or creation time is still rejected. A regression test replays enqueue after claim and verifies that the single stored operation remains in-flight.

This does not solve payload-level idempotency: payload references and their immutable content hash are still required before remote delivery can be considered safe.


### Payload reference and integrity checkpoint — 2026-12-30

The outbox envelope now supports an immutable `RepositoryPayloadReference` containing a local storage key, privacy scope, schema version, byte count and SHA-256 digest. The payload bytes are intentionally not embedded in the outbox metadata file.

- Enqueue rejects malformed reference metadata and any mismatch between the operation scope and payload-reference scope.
- The reference can verify that resolved bytes match the recorded byte count and SHA-256 digest before a transport uses them.
- Replaying the same operation ID also compares the immutable payload reference, so a different payload digest cannot silently reuse the original operation ID.
- Tests cover byte-integrity verification, Codable round-trip and rejection of a participant-private payload attached to a shared-family operation.

This is still an integrity descriptor, not a payload store. There is no implementation yet for writing, reading, protecting, migrating or deleting payload bytes. The local family snapshot and outbox are still separate files, so atomic local mutation-plus-enqueue has not been achieved. Do not mark mutations as queued based on this work alone.


### Scope-aware payload storage checkpoint — 2026-12-30

A local payload-byte store now complements the outbox's immutable payload references:

- RepositoryPayloadStore is an actor and partitions files by explicit RepositoryDataScope.
- Caller-provided storage keys are SHA-256 hashed before use as filenames; path separators and traversal strings are never interpreted as paths.
- Writing the same key, scope and bytes is idempotent. Reusing the same key in the same scope for different bytes is rejected as a collision.
- The same logical key can exist independently in shared-family and participant-private partitions.
- Reads verify both byte count and SHA-256 against the immutable reference before returning bytes. Missing or modified payloads fail closed.
- Delete is scoped by the reference and is idempotent when the file is already absent.

The store is deliberately initialized with an injected root URL. It is not yet wired to an app container, file-protection policy or encryption key-management design. The caller must choose a root that is not shared with a widget or another participant for private payloads.

**Important transaction boundary:** payload bytes and outbox metadata are still written by separate actors/files, and neither is transactionally coupled to LocalFamilyStore's family snapshot. This work does not yet satisfy atomic local mutation + payload + outbox enqueue. A crash can still leave an orphan payload or an untracked local mutation. A later coordinator must define one durable transaction/journal and recovery semantics before any mutation can truthfully return queued.

Tests were added for round-trip reads, idempotent writes, key collisions, scope partitioning and tamper detection. They have not been executed in an Apple/Xcode environment in this session.


### Atomic local transaction primitive — 2026-12-30

A first single-file transaction primitive has now been added as a separate domain component:

- RepositoryLocalTransactionStore persists a family snapshot, payload bytes and one outbox envelope in the same Codable snapshot.
- The store writes a complete candidate snapshot with one atomic file replacement and publishes the new in-memory state only after that write succeeds.
- Payload references are checked against the supplied bytes, operation scope and stored/new payload set before the candidate can be committed.
- An invalid payload is rejected before the existing snapshot is changed.
- Replaying an identical operation ID is a no-op and does not replace the current family snapshot or reset its delivery state.
- The store exposes the committed revision, snapshot, payloads and operation list for tests and future adapters.

Tests cover reopening the file after a commit and confirming all three parts survived together, plus rejecting tampered payload bytes without changing the prior state.

**Integration is not complete.** This is a new isolated persistence primitive; it has not replaced LocalFamilyStore's current snapshot writer or RepositoryOutboxStore, and existing UI mutations do not call it. Therefore the production app still does not have atomic mutation-plus-enqueue semantics. The transaction file must live in protected participant-private app storage; it must not be placed in an App Group shared with the widget when it contains participant-private payloads. File protection, encryption/key management, migration from existing files, crash-injection testing and production wiring remain required before this can be treated as the app's transaction boundary.

No CloudKit transport, CKShare invitation or cross-device synchronization is implemented by this checkpoint.


### Payload schema compatibility guard — 2026-12-30

A final validation pass tightened the payload contract: an operation's schema version must now match its payload reference's schema version, in addition to matching the privacy scope and passing metadata validation. The same check is applied by the atomic local transaction primitive before persistence. SHA-256 metadata validation now accepts only lowercase ASCII hexadecimal characters, avoiding broader Unicode character classifications.

A regression test confirms that an outbox operation with a mismatched payload schema is rejected without inserting an operation. This is a local consistency check; schema migration between app versions still needs an explicit versioned migration policy.


### Operation-envelope validation checkpoint — 2026-12-30

The outbox and local transaction boundary now reject malformed operation metadata before persistence. Participant identity and entity type must be non-empty after trimming whitespace, and schema versions must be positive. The transaction store also guards its monotonic revision against integer overflow rather than allowing a wrapped revision.

Regression tests cover rejection by both persistence boundaries and verify that no operation or revision is committed. This is local input validation only: participant identity still has to be authenticated and authorized by a future CloudKit adapter; a non-empty string is not proof of identity.


### Transaction replay and collision checkpoint — 2026-12-30

The local transaction primitive now has regression coverage for two important idempotency cases:

- Replaying the same immutable operation ID and envelope is a no-op: the transaction revision and previously committed family snapshot remain unchanged.
- Reusing an operation ID for a different operation kind is rejected as a collision, and the previously committed snapshot, revision and operation list remain intact.

These checks protect local retry/replay behavior. They do not provide remote idempotency until a future CloudKit transport persists and deduplicates the same operation ID server-side. The current transaction store also remains separate from the production LocalFamilyStore mutation path.
