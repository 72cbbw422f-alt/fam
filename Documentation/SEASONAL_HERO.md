# Seasonal family hero

## Advent artwork

The Advent illustration is rendered locally by `SeasonalFamilyHero` in SwiftUI and remains available offline. The four detached green dots have been removed. The candle base now uses a restrained evergreen garland with small red berry clusters, while the existing dynamic Advent candle count remains controlled by `SeasonalSceneResolver.adventLitCount(for:)`.

## Scope

- Changed: `Sources/SeasonalFamilyHero.swift`
- The generated photographic screenshot is a visual reference only; it has not been added as a bundled image asset.
- Other seasonal scenes and date-selection logic are unchanged.

## Verification

- CI workflow runs #1043 and #1044 were triggered after the related project and artwork changes; final results are pending.
- Physical-device appearance has not been verified.
