import Foundation
import PDFKit
import UIKit

/// Extracts appointment details from a PDF without uploading document contents.
/// Text-based PDFs use their embedded text; scanned PDFs fall back to on-device Vision OCR.
enum AppointmentPDFReader {
    private static let maximumPageCount = 20

    static func read(data: Data, familyMembers: [FamilyMember]) async throws -> AppointmentImageReadResult {
        guard let document = PDFDocument(data: data) else {
            throw ReaderError.invalidPDF
        }
        guard document.pageCount > 0 else {
            throw ReaderError.emptyPDF
        }
        guard document.pageCount <= maximumPageCount else {
            throw ReaderError.tooManyPages
        }

        var extractedPages: [String] = []
        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            let embeddedText = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !embeddedText.isEmpty {
                extractedPages.append(embeddedText)
                continue
            }

            let bounds = page.bounds(for: .mediaBox)
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let scale = min(2_200 / bounds.width, 2_800 / bounds.height)
            let imageSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            let image = page.thumbnail(of: imageSize, for: .mediaBox)
            guard let imageData = image.jpegData(compressionQuality: 0.92) else {
                throw ReaderError.pageRenderingFailed(page: pageIndex + 1)
            }
            do {
                let recognized = try await AppointmentImageReader.read(data: imageData, familyMembers: [])
                extractedPages.append(recognized.text)
            } catch AppointmentImageReader.ReaderError.noText {
                // A blank or non-text page is allowed; other pages may still contain the appointment.
                continue
            }
        }

        let text = extractedPages.joined(separator: "\n\n")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ReaderError.noReadableText
        }
        return try AppointmentImageReader.read(text: text, familyMembers: familyMembers)
    }

    enum ReaderError: LocalizedError {
        case invalidPDF
        case emptyPDF
        case tooManyPages
        case pageRenderingFailed(page: Int)
        case noReadableText

        var errorDescription: String? {
            switch self {
            case .invalidPDF: return "Filen är inte en giltig PDF."
            case .emptyPDF: return "PDF-filen innehåller inga sidor."
            case .tooManyPages: return "PDF-filen får innehålla högst 20 sidor."
            case .pageRenderingFailed(let page): return "Sida \(page) kunde inte läsas."
            case .noReadableText: return "Ingen läsbar text hittades i PDF-filen."
            }
        }
    }
}
