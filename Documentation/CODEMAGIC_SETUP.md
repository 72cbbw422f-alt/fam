# Codemagic setup for Familjen

This repository contains two Codemagic workflows:

- `familjen-tests`: generates the Xcode project, runs the iOS Simulator test suite and builds the simulator app without signing.
- `familjen-testflight`: signs an App Store IPA and uploads it to TestFlight.

## One-time Codemagic setup

1. Add the GitHub repository `72cbbw422f-alt/fam` to Codemagic.
2. Open **Team settings → Integrations → Developer Portal** (App Store Connect integration).
3. Create an App Store Connect API key in App Store Connect. Use an account role that can manage certificates, profiles and TestFlight uploads. Store the key in Codemagic's integration; never commit the .p8 file or its private key.
4. Name the Codemagic integration exactly `familjen-app-store-connect`. This name is referenced by `codemagic.yaml`.
5. In the Apple Developer account, register the explicit App ID `se.familjen.app` and confirm that the App Store Connect app record uses the same bundle identifier.
6. Confirm the app record exists in App Store Connect before running the TestFlight workflow.
7. Run `familjen-tests` first. Only after tests and simulator build pass, configure automatic App Store distribution signing in Codemagic and run `familjen-testflight`.

## Important capability boundary

The current XcodeGen project does not yet include iCloud/CloudKit entitlements or a CloudKit container. Do not enable CloudKit in the Apple Developer portal or add a guessed container identifier to the app. First create/confirm the container under the correct Team, then add its exact identifier to the project and test the signed app's effective entitlements.

Likewise, push notifications, Sign in with Apple and EventKit must be configured and tested as separate capabilities. The TestFlight workflow does not imply those features are implemented.

## Secrets and safety

- Do not upload certificates, provisioning profiles, API keys, passwords or private keys to GitHub.
- Keep signing assets and App Store Connect credentials in Codemagic's secure integration/signing configuration.
- Do not change the app bundle identifier to work around signing errors; fix the App ID, team and profile alignment.
- The TestFlight workflow is a separate, explicit workflow. It is not triggered by ordinary branch pushes.
- A successful TestFlight upload still requires installation and feature testing on two physical iPhones with separate Apple IDs before CloudKit sharing can be considered ready.

## Current repository state

- Bundle identifier: `se.familjen.app`
- Minimum iOS: `17.0`
- Project generation: XcodeGen via `project.yml`
- CloudKit runtime and CKShare: not yet implemented
- CloudKit container identifier: not yet confirmed
- TestFlight signing credentials: must be configured in Codemagic
