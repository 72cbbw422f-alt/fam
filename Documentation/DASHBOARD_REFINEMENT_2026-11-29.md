# Dashboard refinement – 2026-11-29

## Change
- Updated the dashboard family-profile row to render every stored family member instead of limiting the row to the first two profiles.
- Kept the existing horizontal scrolling behavior, avatar styling, profile symbols, names, spacing, and visual identity.
- This prevents children or additional adults from being silently omitted when a household has more than two profiles.

## Scope
- Source: `Sources/DashboardView.swift`
- Documentation: `Documentation/DASHBOARD_REFINEMENT_2026-11-29.md`
- Branch: `feature/calendar-reminder-sync`
- Base remains the existing open Draft PR #11; no merge or production-branch change.

## Verification
- Previous baseline CI #1006 passed both the unsigned iPhone build/package/upload and the iOS Simulator test/build jobs.
- This source change is newly committed and requires its own CI run. No test result is claimed for this change until that run completes.
- Physical iPhone visual verification remains outstanding.

## Follow-up
- Review the full dashboard hierarchy on a physical iPhone after CI passes.
- Continue with calendar readability and event-detail hierarchy only after this dashboard change is verified.
