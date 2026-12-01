# Calendar OCR import

## Current behavior
- The calendar editor accepts image selections through the iOS photo picker and PDF files through the system Files importer.
- Vision recognizes Swedish and English text locally on the device; image/PDF data is not uploaded.
- PDFs with an embedded text layer use that text directly. Scanned PDFs are rendered page-by-page and passed through Vision OCR.
- PDF processing is limited to 20 pages to bound memory and processing time. Invalid, empty, oversized and unreadable PDFs produce specific error messages.
- Recognized text is retained in the event details so the user can inspect the source.
- The reader suggests a health-event title, an explicit date and time, and a family member when their name is present.
- The reader now also recognizes a location when a line is explicitly labeled `Plats`, `Adress`, `Besöksadress`, `Mottagning`, or `Location`.
- Suggestions only prefill the editable form. The user must review and save; OCR never creates a calendar event automatically. OCR does not replace a date already present on an existing event or a date the user has manually changed in the editor.
- A date is not suggested unless a clock time is also recognized. Invalid calendar dates are rejected.

## Verification
- Parsing extracted text is separated from Vision image recognition so parsing rules can be tested without image fixtures.
- Unit tests cover Swedish date/time and labeled location extraction, family-member matching, no inferred time, invalid dates, empty OCR output, embedded PDF text, invalid PDFs, the 20-page limit and unreadable PDFs.
- CI is enabled for `feature/calendar-ocr-import`.

## Remaining work
- PDF extraction uses a dedicated PDFKit reader, embedded text when available and on-device Vision OCR for scanned pages. CI build/test verification and real scanned-PDF testing on an iOS device are still required.
- Location extraction is intentionally conservative and only accepts explicitly labeled lines; unlabelled addresses remain for manual review.
- Real screenshots and both text-based/scanned PDFs from different appointment providers, plus physical-device OCR quality, still need testing.
- The editor remains the review surface; no automatic save or silent field overwrite is permitted. OCR date suggestions are applied only to a new event while its date field is untouched.
