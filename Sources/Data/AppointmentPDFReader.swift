import Foundation
import PDFKit
import UIKit

/// Reads PDF appointment documents locally. Embedded text is preferred;
/// scanned pages use the existing on-device Vision image reader.
enum AppointmentPDFReader {
    private static let maximumPageCount = 20

    static func read(data: Data, familyMembers: [FamilyMember]) async throws -> AppointmentImageReadResult {
        guard data.starts(with: Data("%PDF".utf8)),
              let document = PDFDocument(data: data) else {
            throw ReaderError.invalidPDF
        }
        guard document.pageCount > 0 else { throw ReaderError.emptyPDF }
        guard document.pageCount <= maximumPageCount else { throw ReaderError.tooManyPages }

        var pages: [String] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let embedded = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !embedded.isEmpty {
                pages.append(embedded)
                continue
            }

            let bounds = page.bounds(for: .mediaBox)
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let scale = min(2_200 / bounds.width, 2_800 / bounds.height)
            let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            let image = page.thumbnail(of: size, for: .mediaBox)
            guard let imageData = image.jpegData(compressionQuality: 0.92) else {
                throw ReaderError.pageRenderingFailed(page: index + 1)
            }
            do {
                let result = try await AppointmentImageReader.read(data: imageData, familyMembers: [])
                pages.append(result.text)
            } catch AppointmentImageReader.ReaderError.noText {
                // A blank scanned page is harmless; other pages may contain the appointment.
                continue
            } catch {
                throw ReaderError.ocrFailed(page: index + 1)
            }
        }

        let text = pages.joined(separator: "\n\n")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ReaderError.noReadableText
        }
        return try AppointmentImageReader.parseRecognizedText(text, familyMembers: familyMembers)
    }

    enum ReaderError: LocalizedError {
        case invalidPDF
        case emptyPDF
        case tooManyPages
        case pageRenderingFailed(page: Int)
        case ocrFailed(page: Int)
        case noReadableText

        var errorDescription: String? {
            switch self {
            case .invalidPDF: return "Filen är inte en giltig PDF."
            case .emptyPDF: return "PDF-filen innehåller inga sidor."
            case .tooManyPages: return "PDF-filen får innehålla högst 20 sidor."
            case .pageRenderingFailed(let page): return "Sida \(page) kunde inte förberedas för läsning."
            case .ocrFailed(let page): return "Textigenkänningen misslyckades på sida \(page)."
            case .noReadableText: return "Ingen läsbar text hittades i PDF-filen."
            }
        }
    }
}
