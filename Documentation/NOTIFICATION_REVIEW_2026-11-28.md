# Lokal notisgranskning – 2026-11-28

## Omfattning
Granskningen följer behörighetsflödet, kalender- och hälsoärendenas schemaläggning, integritetsfiltrering och återställning av väntande notiser på grenen `feature/calendar-reminder-sync`.

## Bekräftat i källkoden
- Notisbehörighet begärs först när användaren uttryckligen aktiverar **Lokala påminnelser** i inställningarna. Appstart och återgång till aktivt läge begär inte ny behörighet.
- Vid appstart, återgång till aktivt läge och systemets tidszonsändring synkroniseras redan aktiverade påminnelser. Om iOS rapporterar nekad eller saknad behörighet stängs appens lokala påminnelseinställning av och Familjens hanterade notiser rensas.
- Kalender- och hälsoändringar via `FamilyStore` uppdaterar notiskön efter lyckad lagring. Kalenderns redigering av enskilda återkommande förekomster använder den samordnade vägen i `FamilyCalendarViewModel`.
- Privata hälsoärenden som har en länkad kalenderpost filtreras bort från kalendernotiserna. Hälsoärendens egna notiser använder neutrala rubriker och meddelandetexter och visar inte läkemedelsnamn, vårdgivare eller ärendetitel.
- Kalender- och hälsonotiser delar en gemensam gräns på 60 väntande kandidater. De närmaste tidpunkterna väljs först.
- Föråldrade hanterade notiser tas bort först när alla önskade notiser har lagts till utan fel. Notiser från andra appar påverkas inte.

## Kvarstående begränsningar och risker
- Källkod och CI kan inte bekräfta att iOS faktiskt levererar notiser på en fysisk iPhone, att användarens behörighetsval visas korrekt i alla lägen eller att leveransen fungerar efter omstart. Detta kräver enhetsprov.
- Local-first-betan har ännu ingen autentiserad identitet eller fleranvändarbehörighet. Synlighetsnivåer filtrerar gemensamma appvyer och privata kalendernotiser, men är inte åtkomstkontroll mellan personer på en gemensam olåst enhet.
- Valet mellan att bevara lokal väggklocktid och absolut tidpunkt vid tidszonsbyte är fortfarande ett produktbeslut. Ingen ändring av återkomstsemantik har gjorts.

## Ändringar i denna granskning
- Ingen produktionskod eller testkod ändrades. Endast denna granskningsanteckning tillkommer.
- Berörda källor som granskats: `Sources/LocalReminderScheduler.swift`, `Sources/RootView.swift`, `Sources/FamilySettingsView.swift`, `Sources/Data/FamilyStore.swift`, `Sources/Data/FamilyCalendarViewModel.swift`, `Sources/Domain/HealthModels.swift` och `Tests/LocalReminderSchedulerTests.swift`.

## Verifiering
- PR #11:s senaste head före denna dokumentationsanteckning: `9fe7991cff31a28003298b99b844abce90cad682`.
- GitHub Actions run #958 (ID `46196251597`) avslutades med lyckat resultat för både iOS Simulator-jobbet inklusive XCTest och unsigned iPhone-jobbet inklusive IPA-paketering och uppladdning.
- IPA-artefakten är osignerad och inte en signerad distributionsversion.
- Ingen fysisk iPhone-testning, ingen merge och ingen produktionsrelease har genomförts.
