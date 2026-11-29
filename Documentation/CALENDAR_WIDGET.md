# Familjen calendar widget

## Architecture
- The app remains the sole owner of its existing local family database.
- The app publishes a separate, minimal JSON snapshot to the App Group container group.se.familjen.shared.
- The widget extension reads only that snapshot; it never opens the app's private Application Support database.
- Snapshot writes are atomic. Widget refresh failures do not block or roll back calendar saves.
- Widget timelines refresh on app-side data refresh and request a 30-minute fallback refresh.

## Privacy
- The snapshot contains event title, start time, category label and symbol, and assigned member display names.
- It does not contain event notes, location, coordinates, reminders, messages, shopping data, health records, prescriptions, or medication pickup details.
- Calendar entries linked to personal health records are filtered out before projection.
- Widget content can be visible on the Home Screen and Lock Screen. Users should consider that before adding sensitive event titles.

## Sizes
- Small: current date and the next upcoming event.
- Medium: today's and tomorrow's events.
- Large: up to seven upcoming events.

## Verification status
- Unit tests cover sorting, family-member labels, shopping/past-event exclusion, family-wide versus unassigned events, and JSON round-trip.
- CI build and simulator tests are required before this feature can be called verified.
- Physical-device widget installation and App Group entitlement behavior require a signed build and remain outstanding until signing credentials are available.
