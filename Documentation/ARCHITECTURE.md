# Architecture

## Local-first beta
The current beta stores all family data in the iOS app's Application Support directory as an atomic JSON snapshot. No account, backend, network service or cross-device sync is required.

- Domain models remain provider-neutral.
- LocalFamilyStore is the single source of truth for family, members, calendar items, shopping items and the in-app notification inbox.
- Appointment screenshots are processed on-device with Apple Vision. Images are not uploaded.
- The family calendar is a standalone in-app calendar. It does not read, import, write or export Apple Calendar events; the app has no EventKit dependency in this beta.
- Calendar entries use Familjen's built-in category model and category icons. User-created categories and custom icon selection are a possible later enhancement, not part of the initial beta.
- Local reminders are scheduled on each iPhone with UserNotifications.
- Family and direct-message conversations are stored locally in the JSON snapshot for UI and interaction testing. They do not sync between devices in this beta.

Each installation has its own independent data set. Changes made on one phone do not appear on another phone in this beta.

## Calendar recurrence and timezone semantics

Recurring calendar series are currently projected using a Gregorian calendar configured with the device's current timezone. Skipped occurrences and single-occurrence overrides are matched to generated occurrences by local calendar day in that same current timezone. Their persisted dates are absolute `Date` values, while snapshot duplicate validation also derives local start-of-day keys.

This implementation detail is not yet a settled product contract. The behavior expected when a family changes timezone remains undecided: recurrence may follow the device's current local timezone, or preserve the timezone in which the series was created. Do not change recurrence identity or migrate stored exceptions until that decision is made. Cross-timezone recurrence, skip and override behavior remains an explicit verification item in `LOCAL_FEATURE_TEST_PLAN.md`.

## Future CloudKit integration
When Apple Developer access is ready, introduce a CloudKit-backed repository and private/shared databases with CKShare. Before enabling sharing, implement and verify:
- export/import and migration of local data
- family/member identity mapping
- event date/time and timezone preservation
- shopping-list item state
- message threads, sender identity, read state and delivery semantics
- sharing permissions and conflict resolution

Do not add a cloud dependency to the local beta.
