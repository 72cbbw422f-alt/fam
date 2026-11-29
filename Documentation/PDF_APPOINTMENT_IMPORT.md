# PDF-import i kalendern

## Syfte
Kalenderredigeraren kan läsa både bilder och PDF-dokument som underlag för ett kalenderförslag. Importen sker lokalt på enheten och sparar aldrig en kalenderpost automatiskt.

## Flöde
1. Användaren väljer **Välj PDF-dokument** i kalenderredigeraren.
2. iOS dokumentväljare begränsas till PDF.
3. PDFKit läser in dokumentet. Inbäddad text används när den finns.
4. Sidor utan extraherbar text renderas lokalt och skickas till den befintliga Vision-baserade OCR-läsaren.
5. Den extraherade texten går genom samma försiktiga förslagslogik som bildimporten: rubrik, vårdkategori, familjemedlem och datum/tid.
6. Förslagen och den avlästa texten läggs i redigeraren. Användaren måste kontrollera och trycka **Spara**.

## Säkerhets- och kvalitetsgränser
- Högst 20 sidor per PDF för att begränsa minnes- och bearbetningskostnad.
- Ogiltiga, tomma och oläsbara PDF-filer ger ett begripligt felmeddelande.
- PDF-filer med lösenordsskydd eller skadad struktur kan inte garanteras kunna läsas.
- Datum föreslås bara när den befintliga datumtolkningen hittar både ett giltigt datum och en uttrycklig klocktid.
- Plats föreslås bara när dokumentet uttryckligen märker ut en plats-/adressrad; lösa orts- eller kliniknamn tolkas inte som adress.
- Importen gör inga nätverksanrop och skickar inte dokumentinnehåll till en extern tjänst.
- Ingen kalenderpost skapas förrän användaren själv sparar.

## Berörda filer
- `Sources/Data/AppointmentPDFReader.swift`: PDFKit-extraktion, Vision-fallback och sidgräns.
- `Sources/Data/AppointmentImageReader.swift`: gemensam tolkning av extraherad text.
- `Sources/FamilyCalendarView.swift`: PDF-väljare och granskat importflöde i kalenderredigeraren.
- `Tests/AppointmentPDFReaderTests.swift`: regressionstester för textbaserad PDF, ogiltig fil, tom fil och sidgräns.
- `Tests/AppointmentImageReaderTests.swift`: tester för uttryckligt märkta platsrader och skydd mot gissningar.

## Verifiering
CI ska köra PDF-testerna tillsammans med hela XCTest-sviten och bygga både iOS Simulator och unsigned iPhone-IPA. Skannade PDF-sidor använder samma Vision OCR som bildimporten; fysisk enhetskontroll av dokumentväljare och representativa skannade PDF-filer återstår efter CI.
