# Familjen – kvalitetsstatus 2026-11-29

Detta dokument skiljer mellan automatiskt verifierad kod, implementerade men ej enhetsverifierade beteenden och produktbegränsningar. Det ersätter inte roadmapen; det är en aktuell kontrollpunkt för nästa utvecklingsinsats.

## Repository och arbetsläge

- Repository: `72cbbw422f-alt/fam`
- Arbetsgren: `feature/calendar-reminder-sync`
- Pull request: [#11 – Reschedule reminders after calendar occurrence changes](https://github.com/72cbbw422f-alt/fam/pull/11)
- PR-status: öppen, Draft. Ingen merge har utförts.
- Basgren: `feature/calendar-event-details`
- Senast dokumenterade branch-head före denna statusnotering: `34ca3383d04c2367316a9698d260fb9d31a42e01`

## Verifierat i GitHub Actions

### Run #1004 – versionerad IPA

- Run: [46250302910](https://github.com/72cbbw422f-alt/fam/actions/runs/46250302910)
- Kodcommit: `ec92eccdc002aaf5f5b8dff16f04d1ca5af60ba3`
- XCTest: 146 tester, 0 fel.
- iOS Simulator-test och build: godkända.
- Unsigned iPhone-build, IPA-paketering och uppladdning: godkända.
- Appversion i Info.plist: `1.0.1004`.
- Buildnummer: `1004`.
- IPA: `Familjen-v1.0.1004-build1004-unsigned.ipa`.
- Artifact SHA-256: `d38b3384b9703a2b8e703d30b00ae0de7dcd32aef227e07885e8b0798fa4cad8`.
- Artifact-ID: `15306476356`; giltig till 2026-12-13.

### Run #1005 – dokumentationscommit

- Run: [46252063745](https://github.com/72cbbw422f-alt/fam/actions/runs/46252063745)
- Commit: `34ca3383d04c2367316a9698d260fb9d31a42e01`.
- Simulatorjobb: tester och simulatorbygge godkända.
- iPhone-jobb: unsigned build, IPA-paketering och artifactuppladdning godkända.
- Detta är en grön körning på dokumentationscommiten; den föregående run #1004 innehåller den explicita loggverifieringen av Info.plist-versionen.

## Implementerat och automatiskt testat

- Lokal familje-, kalender- och inköpslistedata med repository-abstraktion.
- Kalenderposter med återkommande serier, enskilda förekomständringar och överhoppade förekomster.
- Vecko- och månadsåterkomst med regressionstäckning för svensk sommartid.
- Påminnelseomplanering efter relevanta kalender- och hälsoändringar.
- Gemensam kapacitetsgräns för kalender- och hälsopåminnelser samt filtrering av privata hälsohändelser.
- Injicerbar notisadapter och tester för behörighetsstatus, schemaläggning, felhantering och säker borttagning.
- Versionsmärkning av varje CI-IPA enligt `1.0.<run_number>` och build `<run_number>`.

## Ej verifierat på fysisk enhet

Följande ska inte betraktas som färdigverifierat enbart på grund av grön CI:

- Verklig notisleverans på iPhone.
- Behörighetsövergångar i iOS-inställningar och appens reaktion efter omstart.
- Omplanering efter att appen varit avstängd och efter tidszonsbyte.
- Kalenderns scrollning, datumval och visuella hierarki på fysisk iPhone.
- Födelsedagsflöde, personkopplingar och övriga UI-flöden på fysisk iPhone.
- Installerad appversion på fysisk enhet.

## Kända distributions- och produktbegränsningar

- IPA-filerna från CI är osignerade och inte direkt installationsklara.
- Fysisk iPhone-installation och notisleverans är inte verifierade i denna arbetsgren.
- Local-first-betan har separat lokal data per telefon. Familjedelning, CloudKit/CKShare, gemensam synk och molnbackup är inte implementerade.
- Hälsovyn visar kalenderbaserade poster, inte journaldata eller en verifierad läkemedels-/doseringsfunktion.

## Nästa prioriterade steg

1. Håll PR #11 Draft tills den är granskad och integrationen är godkänd; slå inte ihop automatiskt.
2. Lös signerad sideload-/installationsväg innan en ny IPA presenteras som testbar på användarens iPhone.
3. Genomför en strukturerad fysisk enhetstestning av notisbehörighet, leverans, omstart, tidszon och kalenderinteraktion när en signerad installation finns.
4. Ta därefter nästa UI-arbete från roadmapen, med fokus på den dokumenterade polish-listan för startsida och kalender.
5. Planera CloudKit/CKShare separat. Påbörja inte datamigrering utan ett uttryckligt arkitekturbeslut.

## Kvalitetsregel

En grön CI-körning bekräftar endast de bygg- och teststeg som faktiskt körts. Den bekräftar inte fysisk installation, visuellt beteende, verklig notisleverans eller tvåtelefonssynk. Dessa statusar ska rapporteras separat.
