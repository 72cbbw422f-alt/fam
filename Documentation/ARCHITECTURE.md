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

## Future CloudKit integration
When Apple Developer access is ready, introduce a CloudKit-backed repository and private/shared databases with CKShare. Before enabling sharing, implement and verify:
- export/import and migration of local data
- family/member identity mapping
- event date/time and timezone preservation
- shopping-list item state
- message threads, sender identity, read state and delivery semantics
- sharing permissions and conflict resolution

Do not add a cloud dependency to the local beta.
