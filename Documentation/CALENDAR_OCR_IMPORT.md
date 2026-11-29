# Calendar OCR import

## Current behavior
- The calendar editor accepts image selections through the iOS photo picker.
- Vision recognizes Swedish and English text locally on the device; image data is not uploaded.
- Recognized text is retained in the event details so the user can inspect the source.
- The reader suggests a health-event title, an explicit date and time, and a family member when their name is present.
- The reader now also recognizes a location when a line is explicitly labeled `Plats`, `Adress`, `Besöksadress`, `Mottagning`, or `Location`.
- Suggestions only prefill the editable form. The user must review and save; OCR never creates a calendar event automatically.
- A date is not suggested unless a clock time is also recognized. Invalid calendar dates are rejected.

## Verification
- Parsing extracted text is separated from Vision image recognition so parsing rules can be tested without image fixtures.
- Unit tests cover Swedish date/time and labeled location extraction, family-member matching, no inferred time, invalid dates, and empty OCR output.
- CI is enabled for `feature/calendar-ocr-import`.

## Remaining work
- PDF input is not implemented yet.
- Location extraction is intentionally conservative and only accepts explicitly labeled lines; unlabelled addresses remain for manual review.
- Real screenshots from different appointment providers and physical-device OCR quality still need testing.
- The editor remains the review surface; no automatic save or silent field overwrite is permitted.
