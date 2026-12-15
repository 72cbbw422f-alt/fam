# Family data ownership and CloudKit sharing matrix

Status: implementation gate / design audit. This document describes the current local model and the minimum conditions for later cross-account sharing. It does not enable CloudKit or authorize upload.

## Principles

1. A collection being exposed by `FamilyRepository` does not mean it is safe to put in the family-shared database.
2. Share only data with an explicit family-wide purpose and a validated family/member relationship.
3. Keep personal preferences and device presentation state in the account/device-local store unless a separate shared contract is designed.
4. Health-related data is excluded from automatic family-cloud upload. A local UI visibility flag is not cross-account consent.
5. Unknown or ambiguous ownership means **do not upload** until the model and product behavior are clarified.

## Collection-by-collection decision

| Current collection / model | Current ownership evidence | CloudKit decision | Gate before implementation |
|---|---|---|---|
| `Family` | One local family root; stable UUID and name | Shared family root, with owner-controlled `CKShare` | Verify root ownership and share scope on device |
| `FamilyMember` | Profiles belong to a family; roles are owner/member/child; legacy `linkedUserID` is not authentication | Share profile records | Validate familyID; keep authenticated participant mapping separate; child profiles never become account participants |
| `FamilyItem` calendar entries | Explicit familyID, member assignments, family-wide flag, responsible member and recurrence; health records can create linked calendar items | Share only when the calendar policy allows it | Validate all member references; require active family scope; keep health-linked items and kinds `healthVisit`, `dentist`, and `medication` local-only; inspect remaining content for sensitive details |
| `FamilyOccurrenceException` | Identifies a skipped recurring occurrence by series/date | Share only when its existing series passes the calendar sharing policy | Series must exist in the active family and be eligible for sharing; stable original-occurrence identity |
| `FamilyOccurrenceOverride` | Identifies a changed occurrence by series/date and replacement item | Share only when both series and replacement item pass the calendar sharing policy | Validate series and replacement item family scope; preserve original occurrence identity; do not allow an override to expose a health-linked or health-specific item |
| `ShoppingItem` | Has stable ID and listID but no familyID. The current local store creates items with `listID == family.id`, and the shopping view filters by that same value. `ShoppingList` is not used by the current repository flow. | Candidate shared collection, subject to a strict family-scope gate | Require `listID == activeFamily.id` for every item; reject mismatches. Do not treat the unused `ShoppingList` model as evidence of multiple supported lists |
| `favoriteShoppingItemTitles` | Plain title strings stored separately from shopping items; no user/account identity | Keep local/private for now | Decide whether favorites are per adult, per device, or intentionally family-wide; model stable normalized identifiers if shared |
| `GiftIdea` | References memberID and birthdayItemID, with title/note/order state | Candidate shared family collection | Validate member and birthday calendar references; ensure referenced event is not a private health item |
| `ChristmasGift` | Family-store collection; recipient is free text and responsibleMemberID is optional | Candidate shared family collection | Validate responsible member; clarify whether recipient free text can contain non-family/private data |
| `FamilyMessage` | No explicit familyID or conversation participant list; sender is currently always local owner; one readAt timestamp | Exclude from initial shared migration | Model authenticated sender, conversation membership, per-user read receipts, offline delivery and conflict behavior |
| `FamilyNotification` | ID/type/title/body/createdAt/readAt only; no familyID, recipient, actor or source record | Device-local only for now | Redesign ownership/targeting before considering shared notifications; local OS notifications remain device-local |
| `HealthRecord` | Explicit familyID/memberID; may include provider, clinic, location, address, coordinates, notes and appointment details | Private/local; never automatic shared upload | Separate informed consent and field-level projection are required; current visibility is not consent |
| `HealthPrescription` | Explicit familyID/memberID; medication name, validity, repeats, renewal state and notes | Private/local; never automatic shared upload | Separate informed consent and field-level projection are required |
| `MedicationPickup` | Explicit familyID/memberID; medication name, due date, status and prescription link | Private/local; never automatic shared upload | Separate informed consent and field-level projection are required |
| `HealthProfileInformation` | Explicit familyID/memberID; allergy/intolerance/important information/care contact and details | Private/local; never automatic shared upload | Separate informed consent and field-level projection are required |
| `HealthReminder` | Explicit familyID/memberID; title, target relationship, fire date and visibility | Private/local; never automatic shared upload | Keep local notification scheduling and health content private; consent alone must not expose raw reminder records |
| Local reminder settings / scheduled OS notifications | Device settings and operating-system scheduling | Device-local | Each device schedules its own notifications from authorized local/shared data |

## Important model findings

### Shopping ownership: current default list is family-scoped

The current `LocalFamilyStore` creates every shopping item with `listID == family.id`; `ShoppingListViewModel` filters items using that same family UUID. The standalone `ShoppingList` model is not used by the current repository flow, and the repository does not expose a collection of list records. Therefore the current one-list behavior has a concrete family-scope convention, but it is not encoded as a `familyID` field on `ShoppingItem`. A future CloudKit adapter must enforce `listID == activeFamily.id` on every read/write and reject mismatches; it must not generalize this convention into support for arbitrary multiple lists.

### Favorites are not the shopping list

Favorite titles are stored as a separate array of strings. They are preference state, not item records, and there is no account/member owner. They must stay local until product behavior decides whether favorites belong to each adult or the whole family.

### Calendar content needs a health boundary

The general calendar model can contain appointment and health-related event kinds. Health records may also be linked to calendar items through `calendarItemID`. A generic calendar sync must not automatically disclose a linked health appointment or sensitive title/details/location. The first implementation needs a clear rule for excluding health-derived calendar items or sharing only an explicitly approved minimal projection.

### Calendar privacy is independent of local visibility

The local calendar view filters out health records marked `personal`, but may show a linked health appointment when its visibility is `sharedSummary`. The local health model can also create a `FamilyItem` of kind `healthVisit` linked by `calendarItemID`. This is a presentation choice, not authorization for cross-account upload. The new `CalendarCloudSharingPolicy` therefore keeps every health-linked calendar item local-only regardless of visibility, and also excludes the health-specific kinds `healthVisit`, `dentist`, and `medication` even if they have no linked health record. Recurrence exceptions and overrides are eligible only when their parent series and replacement item pass the same policy. Ordinary family calendar entries remain candidates, subject to family/member validation and content review.

### Gift relationships need validation

Gift ideas point to both a family member and a birthday calendar item. Christmas gifts use a free-text recipient and optional responsible member. These may be suitable for family sharing, but only after references are validated and the recipient field's intended use is clear.

## First shared migration allowlist (provisional)

The only reasonable initial candidates are:

- Family root and family member profiles.
- Ordinary family calendar entries accepted by `CalendarCloudSharingPolicy`, plus recurrence exceptions/overrides whose series and replacement item pass the same policy.
- Shopping items only when `listID` exactly matches the active family UUID and the sharing policy accepts the record.
- Gift ideas and Christmas gifts only after member/event references are validated.

This is a **provisional allowlist**, not permission to upload today. Messages, notifications, favorites, and all health collections remain excluded. Any ambiguous or invalid record is held back and reported; it must not be silently dropped from the local archive.

## Required pre-upload checks

- Every shared record is scoped to the active family root.
- Every member reference resolves to a member in that family.
- Every recurrence exception/override resolves to a valid recurring series, has a finite original date, uses a unique series-plus-local-day identity, and does not conflict with a skipped date. Overrides must retain the series ID and active family scope, remain non-recurring replacements, and reference existing family members.
- Shopping list ownership is proven rather than inferred.
- Health-linked calendar records are excluded or transformed through a separately approved projection.
- No message, notification, favorite, or health record enters the initial shared payload.
- Local recovery archive remains complete and unchanged until two-device validation is complete.

## Audit scope and limitations

This matrix was derived from the current domain models, repository contract and local persistence snapshot shape. It is a design-level ownership audit, not a complete field-by-field security review of every UI entry point. The current app still uses local persistence; no CloudKit fetch, upload, share invitation, account linking, or remote deletion is implemented.
