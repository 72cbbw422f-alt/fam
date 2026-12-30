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
