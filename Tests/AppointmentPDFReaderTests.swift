import XCTest
import PDFKit
import UIKit
@testable import Familjen

final class AppointmentPDFReaderTests: XCTestCase {
    func testReadsEmbeddedPDFTextAndSuggestsHealthAppointment() async throws {
        let pdf = makePDF(text: "Folktandvården Hudiksvall\n3 december 2026 kl 14:30\nNiklas")
        let result = try await AppointmentPDFReader.read(data: pdf, familyMembers: [])

        XCTAssertTrue(result.text.contains("Folktandvården"))
        XCTAssertEqual(result.title, "Tandläkare")
        XCTAssertTrue(result.isHealthVisit)
        XCTAssertNotNil(result.date)
    }

    func testRejectsDataThatIsNotPDF() async {
        do {
            _ = try await AppointmentPDFReader.read(data: Data("not a pdf".utf8), familyMembers: [])
            XCTFail("Expected invalid PDF error")
        } catch let error as AppointmentPDFReader.ReaderError {
            if case .invalidPDF = error { } else { XCTFail("Unexpected error: \(error)") }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testRejectsPDFWithMoreThanTwentyPages() async {
        let pdf = makePDF(pageCount: 21, text: "Appointment")
        do {
            _ = try await AppointmentPDFReader.read(data: pdf, familyMembers: [])
            XCTFail("Expected page limit error")
        } catch let error as AppointmentPDFReader.ReaderError {
            if case .tooManyPages = error { } else { XCTFail("Unexpected error: \(error)") }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testSkipsBlankScannedPageAndReadsTextFromFollowingPage() async throws {
        let pdf = makePDF(pageCount: 2, text: "Folktandvården Hudiksvall\n3 december 2026 kl 14:30", blankFirstPage: true)
        let result = try await AppointmentPDFReader.read(data: pdf, familyMembers: [])
        XCTAssertTrue(result.text.contains("Folktandvården"))
        XCTAssertEqual(result.title, "Tandläkare")
    }

    func testRejectsPDFWithoutReadableText() async {
        let pdf = makePDF(text: nil)
        do {
            _ = try await AppointmentPDFReader.read(data: pdf, familyMembers: [])
            XCTFail("Expected no readable text error")
        } catch let error as AppointmentPDFReader.ReaderError {
            if case .noReadableText = error { } else { XCTFail("Unexpected error: \(error)") }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    private func makePDF(pageCount: Int = 1, text: String?, blankFirstPage: Bool = false) -> Data {
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        return renderer.pdfData { context in
            for pageIndex in 0..<pageCount {
                context.beginPage()
                if let text, !(blankFirstPage && pageIndex == 0) {
                    (text as NSString).draw(
                        at: CGPoint(x: 40, y: 40),
                        withAttributes: [.font: UIFont.systemFont(ofSize: 20)]
                    )
                }
            }
        }
    }
}
