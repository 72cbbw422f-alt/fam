import XCTest
@testable import Familjen

final class HealthCloudSharingPolicyTests: XCTestCase {
    func testPersonalHealthDataRemainsLocalOnly() {
        XCTAssertEqual(
            HealthCloudSharingPolicy.disposition(for: .personal),
            .localOnly
        )
        XCTAssertFalse(
            HealthCloudSharingPolicy.mayAutomaticallyUploadToFamilyCloud(.personal)
        )
    }

    func testSharedSummaryRequiresSeparateConsentBeforeCloudUpload() {
        XCTAssertEqual(
            HealthCloudSharingPolicy.disposition(for: .sharedSummary),
            .requiresExplicitConsent
        )
        XCTAssertFalse(
            HealthCloudSharingPolicy.mayAutomaticallyUploadToFamilyCloud(.sharedSummary)
        )
    }
}
