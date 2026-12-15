import Foundation

/// CloudKit policy for health data.
///
/// The existing `HealthVisibility` value controls presentation inside the
/// current local app. It is not, by itself, consent to upload health data to a
/// family-shared CloudKit database. Keep this decision explicit until the
/// family-sharing experience has a separate, informed consent flow.
enum HealthCloudSharingDisposition: Equatable {
    /// The record must remain on the device owner's private/local side.
    case localOnly

    /// The record is marked for a family overview in the app, but must not be
    /// uploaded until a separate sharing-consent decision is implemented.
    case requiresExplicitConsent
}

enum HealthCloudSharingPolicy {
    static func disposition(for visibility: HealthVisibility) -> HealthCloudSharingDisposition {
        switch visibility {
        case .personal:
            return .localOnly
        case .sharedSummary:
            return .requiresExplicitConsent
        }
    }

    /// No health model is currently eligible for automatic family-cloud upload.
    static func mayAutomaticallyUploadToFamilyCloud(_ visibility: HealthVisibility) -> Bool {
        false
    }
}
