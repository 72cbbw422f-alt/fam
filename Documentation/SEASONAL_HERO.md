# Seasonal family hero

## Advent artwork

The Advent illustration is rendered locally by `SeasonalFamilyHero` in SwiftUI and remains available offline. The four detached green dots have been removed. The candle base now uses a restrained evergreen garland with small red berry clusters, while the existing dynamic Advent candle count remains controlled by `SeasonalSceneResolver.adventLitCount(for:)`.

## Scope

- Changed: `Sources/SeasonalFamilyHero.swift`
- The photographic screenshot is a visual reference only; it has not been added as a bundled image asset.
- Other seasonal scenes and date-selection logic are unchanged.

## Verification

- Workflow run #1043 completed successfully, including XcodeGen generation, unit tests, simulator build, unsigned iPhone build and IPA packaging.
- Workflow run #1044 was cancelled after a newer run superseded it.
- Later full verification on the current branch head is recorded in `Documentation/CALENDAR_WIDGET.md`.
- Physical-device appearance has not been verified.
