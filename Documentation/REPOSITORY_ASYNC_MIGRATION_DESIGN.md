# Repository and View-Model Migration Design

Status: design proposal based on source audit at commit `4be103012893c62ff405be20ef0f326dbbf8b963`. This document does not claim CloudKit integration or cross-device synchronization.

## Purpose

Define a safe migration path from the current synchronous, local-only repository contract to a local-first asynchronous repository that can later support CloudKit family sharing across separate Apple Accounts.

## Verified current state

- `FamilyRepository` is `@MainActor`, exposes synchronous collection getters and synchronous mutation methods.
- `FamilyRepositoryFactory.makeDefault()` always returns `LocalFamilyStore.shared`.
- `LocalFamilyStore` persists a JSON snapshot in Application Support and publishes local changes through Combine.
- `DashboardViewModel`, `FamilyCalendarViewModel` and `ShoppingListViewModel` expose async `load()` methods, but read repository state synchronously. Calendar and shopping mutations are also synchronous repository calls followed by a reload.
- Calendar and shopping `startRealtimeIfNeeded()` / `stopRealtime()` methods are empty.
- Current write success is inferred by checking a shared `persistenceError` string after mutation. This is not sufficient for concurrent or remote operations: a shared mutable error can be stale, overwritten, or unrelated to the operation being awaited.
- Health data includes personal visibility and is currently stored in the same local family snapshot. It must not be copied into a family-shared CloudKit zone by default.

## Target contract

Do not replace the repository wholesale in one change. Introduce a versioned migration in small compilable steps.

### 1. Typed operation results

Every mutation should return an operation-specific result rather than relying on a global error property.

Recommended shape:

```swift
enum RepositoryFailure: Error, Sendable {
    case notConfigured
    case permissionDenied
    case unavailable
    case conflict
    case validation(String)
    case persistence(String)
    case unknown(String)
}

struct RepositoryMutationReceipt: Sendable {
    let operationID: UUID
    let localRevision: Int64
    let syncDisposition: SyncDisposition
}

enum SyncDisposition: Sendable {
    case localOnly
    case queued
    case synchronized
}
```

The concrete result can be `Result<RepositoryMutationReceipt, RepositoryFailure>`. The stable operation ID must be created before enqueueing and reused on retry so a retry cannot create a duplicate message, calendar item, or shopping mutation.

### 2. Read model and sync state

Keep UI reads as published snapshots rather than forcing every SwiftUI view to await a remote fetch.

Expose a single immutable repository snapshot (or narrowly scoped feature snapshots) with:
- family and feature collections;
- local revision;
- current sync state: local-only, pending, syncing, synchronized, or failed;
- last successful server synchronization date;
- a user-safe sync error when relevant.

The local cache remains immediately readable offline. CloudKit is a transport and shared persistence layer, not a reason to block the UI on network availability.

### 3. Commands and lifecycle

Mutations become async commands with typed results. Examples:
- `createFamily`, `renameFamily`, `addMember`, `deleteMember`;
- calendar create/update/delete and occurrence exception commands;
- shopping add/check/delete/clear/favorite commands;
- message send/read commands.

Repository lifecycle should provide explicit start/stop observation. The app or feature owner starts observation once and cancels it deterministically when no longer needed. Repeated starts must be idempotent. Remote change notifications must trigger a fetch/reconcile operation; a Combine publisher alone does not provide CloudKit synchronization.

### 4. Local-first write sequence

1. Validate input and access against the current local snapshot.
2. Generate a stable operation ID.
3. Apply the mutation to the local cache and persist it transactionally.
4. Publish the new local snapshot as pending.
5. Enqueue the operation for remote delivery.
6. On success, mark the operation synchronized and advance the server revision/token.
7. On transient failure, retain it for retry with backoff.
8. On permanent permission/validation failure, surface a typed failure and reconcile or roll back the optimistic local change according to the command's defined policy.

Do not silently treat local persistence as proof that another device has received the change.

### 5. CloudKit boundaries

- Personal database: account-specific private information and the owner's private family data.
- Shared database: only records intentionally shared through a family CKShare.
- Shared records must be scoped by the CloudKit share/zone identity, not merely by a local family UUID.
- Keep a separate stable mapping between app family/member IDs and authenticated CloudKit participant identity. Do not repurpose `FamilyMember.linkedUserID` as CloudKit identity.
- Child profiles can remain app-level family members without Apple Accounts.
- Member removal must revoke share access and reconcile local cached shared data; removing a UI member record alone is insufficient.
- Invitations must be accepted and resolved through CloudKit share metadata before a participant is treated as an authorized member.

## Data classification

| Data | Default classification | CloudKit destination |
| --- | --- | --- |
| Family name, adult/child display profiles | Family-shared | Shared zone after explicit family sharing |
| Shared calendar items and occurrence changes | Family-shared | Shared zone |
| Shopping list and favorites | Family-shared | Shared zone |
| Family messages | Family-shared | Shared zone, with participant authorization |
| Gift ideas and Christmas gifts | Family-shared | Shared zone |
| Personal health records and notes | Personal/private | Private database only |
| Prescriptions, medication pickups and personal health profile | Personal/private | Private database only |
| Health reminders | Private by default | Private database; separately shared only through an explicit, narrow sharing decision |
| Notifications | Derived/local unless explicitly designed otherwise | Rebuild per participant; do not blindly sync device notification state |

The current model's `visibility` property must be enforced at the persistence boundary, not just hidden in dashboard projections.

## Migration phases

### Phase A — Contract and test seam
- Introduce typed result and sync-state domain types.
- Add an async protocol alongside the existing protocol, or migrate one feature at a time behind an adapter.
- Keep `LocalFamilyStore` as the deterministic local implementation.
- Add fake repository tests for delayed completion, failure, cancellation, duplicate retry and change observation.
- Do not add CloudKit entitlements or container configuration yet.

### Phase B — Feature migration
- Migrate shopping first because its command surface is comparatively small.
- Migrate calendar next, preserving recurrence, skipped occurrences, overrides, reminders and health-calendar privacy behavior.
- Migrate messages only after message identity, sender membership, read state and delivery semantics are defined.
- Migrate member and family administration after share/role rules are implemented.

### Phase C — CloudKit adapter
- Verify the Apple Developer team, bundle identifiers, iCloud capability and actual CloudKit container before adding entitlements.
- Implement private and shared database adapters, CKShare invitation acceptance, subscriptions/change tokens, conflict handling and share revocation.
- Keep the local adapter selectable for tests and previews.

### Phase D — Acceptance tests on two physical devices
Use two iPhones signed into different Apple Accounts:
1. Owner creates a family and invites the second account.
2. Invitee accepts; both devices resolve the same shared family.
3. Calendar, shopping and message changes appear on the other device.
4. Offline edits queue and later reconcile without duplicates.
5. Concurrent edits produce deterministic conflict handling.
6. Permission revocation removes shared access.
7. Personal health data remains private unless explicitly shared.
8. Account switching does not leak cached family or personal data.

## Current blockers and guardrails

- No CloudKit container, iCloud entitlement, authenticated account mapping, invitation flow or remote sync has been verified in the repository at the audited commit.
- No CloudKit code should be enabled until the actual Apple Developer container and capability configuration are confirmed.
- No claim of two-device messaging or synchronization is valid until the physical-device acceptance tests pass.
- Existing local behavior must remain functional throughout migration.
- No build number change, IPA packaging, TestFlight upload or merge to `main` is part of this design task.


## Phase A progress — 2026-12-29

The first domain-only step has been implemented without changing the existing `FamilyRepository` contract or any view-model behavior:

- Added `Sources/Domain/RepositorySyncTypes.swift` with operation-scoped `RepositoryFailure`, `RepositoryMutationReceipt`, `RepositorySyncDisposition` and `RepositorySyncState`.
- Added `Tests/RepositorySyncTypesTests.swift` covering stable operation IDs/revisions, comparable operation failures and distinct synchronization states.
- The receipt accepts an explicit operation ID so a future command/outbox implementation can preserve the same identity across retries.
- The types are currently groundwork only. They are not wired into the local store, UI, an outbox or CloudKit; no synchronization behavior has changed.
- Both files were fetched back from the active branch after commit for source verification. XCTest has not been executed because this environment has no Xcode toolchain.
- Commits: `479c6bb0ff1bb47aaffd0e92878f88868caaf65e` and `729d9ad3c7c9385ef757a300c00e3af2e34ad88c`.


## Phase A progress — 2026-12-30 (shopping repository and view-model seam)

- Added `ShoppingRepository` and `LocalShoppingRepositoryAdapter` as a local-only async boundary. The adapter returns typed mutation outcomes and labels successful writes `.localOnly`; it does not implement CloudKit or cross-device delivery.
- Migrated `ShoppingListViewModel` to consume the async protocol for snapshots, favorites and all shopping mutations. Its default initializer retains the existing local provider through the adapter, while tests can inject a fake provider.
- Mutation failures now remain operation-scoped: the view model maps the typed failure to UI copy and reloads the repository snapshot. Add-item and suggestion inputs are cleared only after a successful repository result.
- Added `Tests/ShoppingListViewModelRepositoryTests.swift` with fake-provider coverage for successful add, typed persistence failure/input retention, snapshot-backed favorites, and suggestion failure/input retention.
- Source was fetched back from the active branch for inspection. The tests have not been executed; no Xcode build or green CI result is claimed.
- Latest verified branch HEAD: `0fe5ceedc7bc76a4bc3d524f0db6241748a8f14b`. No CloudKit, build-number change, IPA, TestFlight upload or merge to `main`.


## Phase A progress — 2026-12-30 (shopping snapshot race protection)

- Added request generations to `ShoppingListViewModel` so an older, slower snapshot read cannot overwrite a newer snapshot after a subsequent load or mutation refresh.
- Made loading-state cleanup generation-aware: completion of an older overlapping load no longer clears the loading indicator while a newer load is still active.
- Added `testOlderLoadCannotOverwriteNewerSnapshot` with a controllably delayed fake repository snapshot to cover out-of-order completion.
- Updated source and test files were fetched back from the active branch and inspected. XCTest has not been executed; no Xcode build or green CI result is claimed.
- Commits: `118fc3a03cbdd99b33cc5003bce53adf37553437` and `d23de25e2d24a5ed339f0b252e1db07028ea9eaa`. Latest verified branch HEAD: `d23de25e2d24a5ed339f0b252e1db07028ea9eaa`.
- No CloudKit, build-number change, IPA, TestFlight upload or merge to `main`.


## Phase A progress — 2026-12-30 (serialized shopping mutations)

- Replaced the view model's previous reject-while-saving guard with a FIFO task chain. A second mutation now waits for the preceding repository operation instead of being silently dropped.
- The saving indicator remains active while there are queued or executing mutations.
- Added `testConcurrentAddsAreQueuedInsteadOfDropped`, using a deliberately delayed first add to verify that both sequential user actions reach the repository.
- Updated view-model and test source were fetched back from the active branch and inspected. XCTest has not been executed; no Xcode build or green CI result is claimed.
- Commits: `f063be9dcf55be2eb6681de029cae415dba65856` and `bc2102fe1e22dbd7a90c5925f5cca481e5a25d89`.
- This remains a local-only adapter. No CloudKit, build-number change, IPA, TestFlight upload or merge to `main`.


## Phase A progress — 2026-12-30 (queued shopping input safety and calendar audit)

- Protected text entered while a shopping mutation is queued: a successful earlier add now clears the text field only if its current value still matches the exact text submitted by that operation.
- Applied the same conditional-clear rule to suggestion-based adds, preventing a delayed success from erasing newer user input.
- Extended `testConcurrentAddsAreQueuedInsteadOfDropped` to type a third value while two adds are pending and assert that the newer value remains after both complete.
- Re-audited `FamilyCalendarViewModel` and `FamilyRepository` as preparation for Phase B. Calendar still calls synchronous repository mutations and reads the shared `persistenceError`; recurrence, occurrence overrides/skips, participant assignment and personal-health calendar filtering must be preserved during its migration. No calendar implementation was changed in this audit.
- Updated source and test files were fetched back from the active branch and inspected. XCTest has not been executed; no Xcode build or green CI result is claimed.
- Commits: `3da2ba8d7b93dc44e5b724389c4d45e2e9e934e2` and `9fc6d9b8b8c7b79eae5903139393799add3ede39`.
- No CloudKit, build-number change, IPA, TestFlight upload or merge to `main`.


## Phase B progress — 2026-12-30 (calendar repository seam)

- Added `CalendarRepository` and `LocalCalendarRepositoryAdapter` for async calendar snapshots and the calendar mutation commands: save item, save occurrence override, skip occurrence and delete item.
- Migrated `FamilyCalendarViewModel` to consume the injected async repository instead of reading and mutating `FamilyRepository` directly.
- Preserved calendar projection inputs, recurring-series anchor behavior, assignment filtering for occurrence overrides, and exclusion of calendar items linked to personal health records.
- Added request-generation protection so an older delayed calendar snapshot cannot overwrite a newer load.
- The adapter remains local-only and maps the legacy store persistence error to a typed operation failure. Its realtime lifecycle is still a placeholder; no remote observation or CloudKit sync is implemented.
- Updated source was fetched back from the active branch and inspected. XCTest and Xcode build have not been executed; no CI result is claimed.
- Commits: `09d72a11c63604558002282ae626620ba84244f8` and `f4fc6f3d5836938bd51d65aab075714d9c3f53c3`. Latest verified changed-file commit: `f4fc6f3d5836938bd51d65aab075714d9c3f53c3`.
- No build-number change, IPA, TestFlight upload or merge to `main`.


## Phase B test coverage — 2026-12-30 (calendar repository view model)

- Added `Tests/FamilyCalendarViewModelRepositoryTests.swift` with a fake async repository.
- Covered repository-backed calendar loading and personal-health-item exclusion; typed mutation failure presentation; preservation of location, coordinates, participant IDs and recurrence frequency when saving; occurrence override construction and filtering of unknown member IDs; forwarding skip/delete commands; and stale snapshot completion protection.
- Test source and the migrated view-model/adapter files were fetched back from the active branch and inspected.
- Tests have not been executed because Xcode is unavailable in this environment. No simulator or CI result is claimed.
- Commits: `44f5cd40eab3254c420fdd37e3a6f5968e0c6956` and `a652db32c3c7ad4774e129f02529c30d7061e9af`.
- No build-number change, IPA, TestFlight upload or merge to `main`.


## Phase B concurrency hardening — 2026-12-30 (calendar mutations)

- Serialized calendar mutations through a FIFO task chain, including the snapshot reads used to validate recurrence-series and member references. A second save/override/skip/delete command is queued instead of overlapping the first repository write.
- Added a saving state that remains active while calendar mutations are queued or executing.
- Snapshot refreshes now use a separate generation token so an older delayed read cannot overwrite data refreshed after a mutation.
- Fixed the loading-state edge case where a superseded initial load could otherwise leave the spinner active after a newer mutation refresh.
- Added delayed regression tests for queued concurrent saves and for loading-state cleanup after a stale read is superseded by a mutation refresh.
- Updated source and test files were fetched back from the active branch and inspected. XCTest has not been run; no Xcode/simulator/CI success is claimed.
- Commits: `f9b6812dbb7eaea24645ade2f09233027fe2b6d7`, `e11e71bfa04543c0b8e160a1ef36f703cf776f31`, `8762ee984745400d6592aa493acfca8dbd5be4e8`, `28078f90cf120cc360a2c317761359792b707ef1`, `c71e4a49767a2dc528672de676caefcbaf798017`.
- No CloudKit, build-number change, IPA, TestFlight upload or merge to `main`.


## Phase B — messaging repository boundary — 2026-12-30

- Added `FamilyMessagingRepository` and `LocalFamilyMessagingRepositoryAdapter` for asynchronous message snapshots, sending and marking a conversation read.
- Added `FamilyMessagingViewModel` with typed mutation failures, message validation, conversation-scoped sorting/unread counts, generation-aware snapshot refresh and FIFO mutation serialization.
- Added five fake-repository tests for trimmed sends, invalid input rejection, typed failures, conversation-scoped unread counts and queued concurrent sends.
- The messaging adapter currently wraps the existing local repository and reports successful writes as `.localOnly`. The existing SwiftUI message screens have not yet been migrated to this new view model, and no remote delivery, authenticated sender identity, membership enforcement, push notification or CloudKit sync is implemented.
- Files were fetched back from the active branch and inspected. XCTest/Xcode/CI have not been executed or verified.
- Commits: `2374ce4318f559fed076a2c73f591728e11a063b`, `cb4f1aa0f33855cf9301353ff2c7e4b344317b74`, `98e7a7b02877b0e1a1878664ac8ceda72aab6469`.
- No build-number change, IPA, TestFlight upload or merge to `main`.


## Phase B progress — messaging UI integration — 2026-12-30

- Added a repository change publisher to `FamilyMessagingRepository`; the local adapter forwards the underlying `FamilyRepository.changePublisher`.
- `FamilyMessagingViewModel` now observes repository changes and refreshes its published messaging snapshot, while retaining generation protection against stale reads.
- `FamilyStore` exposes a messaging-adapter factory over its existing repository instance. This avoids creating a second store or bypassing the configured repository factory.
- Wired `FamilyMessagesView` and `FamilyChatView` to the same injected `FamilyMessagingViewModel`. Conversation lists, previews, unread counts, message bubbles, and read receipts now use the repository-backed view model instead of reading/mutating `FamilyStore` directly.
- Sending is asynchronous; the draft is cleared only after a successful send and only if the field still contains the exact submitted text. Newer text typed while a send is pending is preserved.
- Added a fake-repository regression test for an external repository change refreshing the visible message snapshot.
- The adapter remains local-only and explicitly reports `.localOnly`. The UI notice remains accurate. No CloudKit, cross-account messaging, push delivery or authenticated participant authorization is implemented.
- Source and tests were fetched back and inspected. XCTest/Xcode/CI have not been run or verified in this environment.
- Commits: `a39ad20a893fce40fbf6468ce7cacd0a730de901`, `f16c3429c798fb2247d4475aa687e4ffec72a878`, `e9251dfb8b5387a5a26576ec25ecd3d52be2de07`, `e83704e7c548bb3cf58590469713bfc8e6bc358d`, `19e54b295f16239aa66568be40afbf5ca0f75da6`, `94bdfd48b1a2ded5959f1f58456411fcc4434ca6`.
- No build-number change, IPA, TestFlight upload or merge to `main`.


## Messaging UI integration and source verification — 2026-12-30

- Wired `FamilyMessagesView` and `FamilyChatView` to a shared `FamilyMessagingViewModel`; the view model is restored as its own data-layer source file and is not duplicated into the view path.
- The view model observes `FamilyMessagingRepository.changePublisher` and refreshes snapshots with generation protection. The local adapter forwards the existing repository publisher.
- Async send preserves newer composer input and clears only the exact submitted draft after a successful operation.
- Added a repository-change regression test. The test source and view-model source were verified directly against the latest commit tree/blob.
- Latest branch HEAD: `c310964d1a5e59060130bfba442980ffecae7637`. GitHub reports zero check runs and zero status records for this commit; no XCTest/Xcode/CI result is verified.
- Local messaging remains local-only. CloudKit, cross-account identity, server authorization and push delivery are not implemented.


## Phase B hardening — operation-scoped local messaging outcomes — 2026-12-30

- Changed the FamilyRepository message commands to return an operation-scoped Result instead of relying on the shared persistenceError value after a void call.
- LocalFamilyStore.sendMessage now distinguishes missing family/owner configuration, invalid message input and a failed disk write. It rolls back the in-memory message on a failed write and returns the failure from that exact operation.
- LocalFamilyStore.markConversationRead returns success for a no-op, and returns a persistence failure only when the read-state write for that operation fails; failed writes restore the prior message snapshot.
- LocalFamilyMessagingRepositoryAdapter now maps the command result directly to a receipt or typed failure. It no longer reads persistenceError to infer whether a message operation succeeded.
- Added adapter regression tests for unconfigured sends, validation after a previous persistence failure, and a no-op read operation.
- Updated source and test files were fetched back from the active branch and inspected. XCTest/Xcode/CI have not been executed or verified; the new tests still require a real Xcode test run.
- Commit: 280f540dccb604e05e061a426fdd88a3093c3c0e. No CloudKit, build-number change, IPA, TestFlight upload or merge to main.


## Phase B messaging follow-up — precise mutation revisions — 2026-12-30

- Refined the local message command result to include whether a mutation actually changed persisted state. A no-op mark-as-read now returns success without advancing the local revision.
- Added regression coverage for failed read-state persistence and rollback, successful message persistence and receipt creation, and no-op revision stability. The adapter test file now contains five focused tests.
- Re-fetched and inspected the changed repository, store, adapter and test sources from the active branch. XCTest/Xcode/CI remain unexecuted or unverified in this environment.
- Latest source commit: f2f9331da04ff0eb7695acc2b7884b8621d0b379. No CloudKit, build-number change, IPA, TestFlight upload or merge to main.


## Phase C hardening — operation-scoped calendar outcomes — 2026-12-30

- Migrated the local calendar write boundary to operation-specific results for save, occurrence override, skip and delete. The adapter no longer reads the shared persistenceError flag to infer success.
- LocalFamilyStore now returns typed validation, configuration and persistence failures for calendar commands. Failed writes restore the affected calendar, recurrence and linked health-record state.
- Duplicate skip requests and missing delete targets are successful no-ops and do not advance the adapter's local revision.
- Added three LocalCalendarRepositoryAdapter regression tests covering stale persistence errors, failed-write rollback and duplicate-skip revision stability.
- The compatibility implementation for repositories that only expose the legacy void saveItem command now returns unavailable rather than falsely reporting a confirmed write.
- Source and tests were committed and re-fetched for inspection. No Xcode/XCTest run is available in this environment; GitHub reports no status checks for the commit. This change is not a build or TestFlight verification.
- Commit: bc437d773e503cda2f275312238078e7d41a8ce8. CloudKit, cross-account identity and remote sync remain unimplemented; main remains untouched.


## Phase D hardening — operation-scoped shopping outcomes — 2026-12-30

- Migrated shopping-list commands (add, check, delete, clear completed, clear all and favorite changes) to return operation-specific typed results from LocalFamilyStore.
- LocalShoppingRepositoryAdapter now maps each command result directly to a receipt or failure; it no longer reads the shared persistenceError flag to infer success.
- Failed disk writes restore the prior shopping/favorite state. Invalid input, missing items and unchanged state are represented as validation failures or successful no-ops as appropriate. No-op commands do not advance localRevision.
- Added three focused adapter regression tests for stale persistence errors, failed-write rollback and no-op revision stability.
- The compatibility defaults for older repository implementations return unavailable when they cannot confirm persistence, rather than fabricating a successful write.
- Commit: 60b03b46c60a979447be4d0b1ac2cca8f7084a9f. XCTest/Xcode/CI remain unexecuted or unverified; no CloudKit or TestFlight work is included.


## Phase E hardening — health mutations return typed outcomes — 2026-12-30

- Converted all ten health-data repository commands (record, prescription, pickup, profile information and reminder create/update/delete) to operation-scoped `Result<Bool, RepositoryFailure>` outcomes.
- LocalFamilyStore now distinguishes unconfigured family, invalid ownership/relationships, invalid fields, persistence failures and successful no-op deletes. Failed writes roll back all linked collections, including calendar items and reminders.
- FamilyStore now propagates typed outcomes, refreshes the authoritative snapshot after success or rollback, exposes `lastMutationError`, and reschedules local reminders only after a persisted mutation.
- Health editors now dismiss only after a successful repository result and display operation-specific validation/persistence messages rather than relying solely on a potentially stale shared persistence flag.
- Added five regression tests for invalid record validation, failed record/calendar-link rollback, missing-record delete no-op, facade error propagation and validation across the remaining health mutation types.
- Source changes and tests are committed for the active test branch. No Xcode/XCTest or physical-device verification has been performed; no TestFlight build is claimed.
- Commit: `1ec465ab7efa7550e9b18c4076f828ef8cfd98b9`.
