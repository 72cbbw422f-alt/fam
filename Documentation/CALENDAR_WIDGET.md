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
- Unit tests cover sorting, family-member labels, shopping/past-event exclusion, family-wide versus unassigned events, duplicate member IDs, the 30-event snapshot limit, and JSON round-trip.
- Workflow run 1034: XcodeGen generation and unsigned physical-device build/package passed. Simulator test compilation reached app and widget code, but simulator installation failed because the extension placeholder still lacked a bundle version.
- Commit 9069981 replaces the generated-plist CFBundleVersion overrides with Xcode's standard CURRENT_PROJECT_VERSION and MARKETING_VERSION build settings, applied to both the app and widget extension.
- Workflow runs #1035 and #1036 both passed: unit tests, iOS Simulator build, unsigned iPhone build, IPA packaging and artifact upload. The standard CURRENT_PROJECT_VERSION and MARKETING_VERSION settings resolved the extension placeholder metadata failure.
- Workflow run #1045 passed after the seasonal hero and app Info.plist URL-scheme configuration changes.
- Workflow run #1050 passed on branch head `5a6538c`: unit tests, iOS Simulator build, unsigned iPhone build, IPA packaging and artifact upload. This run includes the duplicate-member-ID and 30-event-limit tests.
- Widget deep links use the `familjen://calendar` URL scheme, registered in the app Info.plist and handled by the calendar tab shell.
- Snapshot member-name mapping keeps the first record when duplicate member IDs occur, avoiding a dictionary-construction crash.
- Physical-device widget installation and App Group entitlement behavior require a signed build and remain outstanding until signing credentials are available.
