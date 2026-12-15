# Familjen – utvecklingslogg

> Levande arbetslogg för beslut, implementation, buggar, testresultat och kvarstående risker. Uppdateras i samma utvecklingsgren som koden. Datum anges enligt svensk tid.

## 2026-11-22 – regressionstester för återkommande kalenderhändelser

**Granskning**
- Veckovis och månadsvis återkomst finns redan i datamodellen, redigeraren och projektionen. Kalendern erbjuder också val mellan att ändra ett enskilt tillfälle och hela serien.
- Fortsättningen fokuserade därför på att täcka dessa befintliga flöden med regressionstester, inte att implementera funktionen en gång till.

**Ändrat**
- Lade till test som redigerar klockslag på en veckovis respektive månadsvis serie och verifierar att ursprungligt datumankare och återkomstfrekvens bevaras.
- Lade till test som redigerar en enskild veckoförekomst och verifierar att efterföljande förekomst och grundserien förblir oförändrade.
- Berörd fil: `Tests/LocalFamilyStoreTests.swift`.
- Kodcommit: `3db2592d6dde9427988cc46a3ce9652b071058da`.

**Verifiering**
- Testerna är incheckade men ännu inte körda i CI vid dokumentationstillfället.
- Ingen fysisk iPhone-testning har genomförts för dessa nya testfall.
- Nästa kvalitetsgrind är en avslutad grön CI-körning på dokumentationscommiten, inklusive simulatorns enhetstester och unsigned iPhone-bygge.

## Projektstatus – 2026-11-16

- Repository: `72cbbw422f-alt/fam`
- Arbetsgren: `local-first-beta`
- Pull request: [#1 – Convert Familjen to local-first iOS beta](https://github.com/72cbbw422f-alt/fam/pull/1)
- PR-status vid senaste kontroll: öppen, draft.
- Senast verifierade commit: `309834fdd78bf7feac2cf06fc8ced03111297017`
- Jämförelse mot `main`: 147 commits före, 0 bakom vid senaste kontroll.
- CI: Run `43939559116` på commit `309834fdd78bf7feac2cf06fc8ced03111297017` är verifierad grön. Simulatorjobb och unsigned iPhone-bygge lyckades. Samtliga 18 enhetstester passerade (14 LocalFamilyStoreTests + 4 LocalReminderSchedulerTests). IPA-artefakten `Familjen-unsigned-IPA` skapades och laddades upp; den är osignerad och fysisk iPhone-test är inte genomförd. Två ytterligare regressionstester för redigering av återkommande födelsedagar har lagts till i commit `701de43a89dbafffa2545cb5523a366be2f692ad`; dessa inväntar CI-verifiering.
- Fysisk iPhone-test: inte genomförd/verifierad.
- Tvåtelefonssynk: inte implementerad i local-first-betan. Varje enhet har separat lokal data.

## Produktmål och tekniska ramar

Familjen är en native SwiftUI-app med Scandinavian Premium / Modern iOS-uttryck i champagne, sand och marinblått. Kärnfunktionerna är familjekalender, bokningar, vårdbesök, födelsedagar, kommande händelser, delad inköpslista och familjemeddelanden.

- Inga hushållssysslor eller generella att-göra-listor.
- Barn kan ha profiler utan egna konton.
- Nuvarande beta använder lokal lagring på respektive enhet.
- Ingen fungerande gemensam familjesynk, CloudKit-delning eller kontobaserad inloggning i denna beta.
- Utvecklingsmiljö: användaren saknar Mac och Apple Developer-konto. CI och unsigned IPA är därför viktiga steg, men unsigned IPA är inte samma sak som signerad och verifierad app på fysisk iPhone.

## Arkitektur och genomförda delar

### Local-first-lagring
- `LocalFamilyStore` implementerar `FamilyRepository` och sparar familj, medlemmar, kalenderposter, inköpslista, notiser och meddelanden som JSON lokalt.
- Lagringsfilens URL kan injiceras för isolerade tester.
- Ogiltiga familje-/ägarnamn och barnprofiler valideras.
- Familj kan inte skapas om igen på ett sätt som ersätter befintliga data.
- Inköpsposter kan inte skapas utan en familj.
- Ägarprofilen kan inte byta namn eller raderas via medlemsoperationerna.
- Om JSON-snapshot är korrupt försöker appen bevara originalet som en `.corrupt-<UUID>`-fil. Om bevarandet misslyckas blockeras framtida skrivningar för att undvika att skriva över den enda återstående kopian.

### Repository-gräns och UI
- `FamilyRepository` definierar kontraktet mellan funktioner och lagringsprovider.
- `FamilyRepositoryFactory` väljer för närvarande `LocalFamilyStore`.
- `FamilyStore` fungerar som observerbar UI-fasad och exponerar snapshots till SwiftUI.
- Dashboard-, kalender-, inköpsliste- och notis-ViewModels använder repository-kontraktet.
- Familjeprofiler, meddelanden, inställningar, onboarding, app-root och dashboard har migrerats till fasaden.
- Detta gör framtida providerbyte lättare, men innebär inte att CloudKit redan finns.

### Kalender och påminnelser
- Kalenderposter kan skapas, redigeras och tas bort.
- Årliga födelsedagar projiceras till nästa förekomst.
- 29 februari visas den 28 februari under icke-skottår.
- Påminnelseval finns per aktivitet: en vecka, en dag, en timme, 15 minuter och vid start.
- Lokala iOS-notiser schemaläggs på enheten.
- Schemaläggaren väljer högst 60 framtida påminnelser, sorterade efter närmast tid.
- Apple Kalender kan läsas in via EventKit; importerade poster visas separat och ändras inte av Familjens redigeringar.
- OCR sker lokalt på enheten.

## Utvecklingshistorik

### 2026-11-16 – robusthet, bakåtkompatibilitet och tidszon

**Genomfört**
- Lade till regressionstest för äldre JSON-snapshot där fältet `messages` saknas. Förväntat beteende är att meddelandehistoriken blir tom och att filen fortfarande finns kvar.
- Ändrade födelsedagsprojektionen till att uttryckligen använda en gregoriansk kalender med enhetens lokala tidszon.
- Uppdaterade roadmap så att dessa kontroller finns dokumenterade.
- Commit `69597183aa9f20bc20d95157848c317b86cad804`: test för legacy-snapshot.
- Commit `2ff1cae97c76753bda8ddee3951e92d0048a3ca3`: lokal tidszon i födelsedagsprojektion.
- Commit `2c533c79804337b06aca1d565f42b2c186e230b4`: dokumentation/roadmap.

**Granskning och fynd**
- `Snapshot.messages` är optional och laddas med tom array om fältet saknas. Det ger bakåtkompatibilitet för äldre snapshot som saknar meddelanden.
- Födelsedagsprojektionen använder nu lokal tidszon. Kalendergränser och sommartidsövergångar bör fortfarande testas mer systematiskt.
- Påminnelseschemaläggaren rensar befintliga Familjen-notiser och lägger sedan in de 60 närmaste framtida kandidaterna.
- Påminnelse-ID byggs av aktivitetens UUID och offset. Två identiska offsets på samma aktivitet kan därför ge samma identifierare; indata bör normaliseras eller dedupliceras.
- Schemaläggningen tar bort befintliga notiser före nya notiser läggs till. Om ett eller flera nya tillägg misslyckas kan enheten tillfälligt få färre notiser än tidigare. Detta är ett förbättringsområde.
- Standardvärdet för poster där `reminderOffsets` är nil är 24 timmar och 1 timme. Detta behöver vara ett medvetet kompatibilitetsbeslut och testas mot äldre poster.
- Påminnelser är lokala till enheten och är inte pushnotiser eller familjesynk.

**CI-status**
- Run `43920508546` var `queued` vid senaste avläsning.
- Jobb: `Build Familjen (iOS Simulator)` och `Build unsigned IPA (iPhone)`, båda köade.
- Inga tester eller byggen markeras som godkända i denna logg förrän körningen har avslutats med verifierad status och relevanta loggar har granskats.

### 2026-11-16 – korrigera MainActor-standardargument i ViewModels

**Fynd**
- CI-run `43922355483` misslyckades i både `Build unsigned IPA (iPhone)` och `Build Familjen (iOS Simulator)`.
- Xcode rapporterade fyra kompilatorfel: `FamilyRepositoryFactory.makeDefault()` är MainActor-isolerad men användes direkt i standardargumentet till fyra synkrona initialiserare. Standardargumentets uttryck utvärderas i en icke-isolerad kontext.
- Berörda filer: `DashboardViewModel.swift`, `NotificationsViewModel.swift`, `FamilyCalendarViewModel.swift` och `ShoppingListViewModel.swift`.

**Åtgärd**
- Ändrade initialiserarna till valfri injicerad repository med standardvärdet `nil`.
- Repository-fabriken anropas nu i initialiserarens kropp, där ViewModel-klassen redan är isolerad till MainActor.
- Behåller testbar dependency injection: tester kan fortfarande skicka in ett explicit repository.
- Commits:
  - `eb3996b90da351dfe6feb6f2b45c7f2fb44cc54b` – dashboard.
  - `b67308809e56bd38ed5c3fed153e1ac990aa1228` – notiser.
  - `47967ca2a1c8ead8b27e8469ab4bef22b38b9b44` – kalender.
  - `8aa354fc8aab8ca09af3ac64cc9988f7c6801ddb` – inköpslista.

**Verifiering**
- CI-loggarna identifierade felet entydigt i samtliga fyra filer.
- Korrigeringen är incheckad, men ännu inte verifierad av en ny CI-körning.
- Ingen IPA har skapats eller delats från den misslyckade körningen; paketeringssteget hoppades över.

### 2026-11-16 – verifierad CI efter MainActor-korrigering\n\n**Resultat**\n- Workflow run: `43939559116` – [öppna körningen](https://github.com/72cbbw422f-alt/fam/actions/runs/43939559116).\n- Commit: `309834fdd78bf7feac2cf06fc8ced03111297017`.\n- `Build Familjen (iOS Simulator)`: lyckades.\n- `Run unit tests`: lyckades; 18 tester, 0 fel. `LocalFamilyStoreTests`: 14/14. `LocalReminderSchedulerTests`: 4/4.\n- `Build for iOS Simulator`: lyckades.\n- `Build unsigned IPA (iPhone)`: lyckades. Appens bundle identifier verifierades som `se.familjen.app`, plattform `iPhoneOS` och minsta iOS-version 17.0.\n- Artefakt: `Familjen-unsigned-IPA`, artifact ID `14262816270`, SHA-256 `b87ab32cd933d629012621a7e1bdb358e5956b32926edbc0ac03dc1e0e6ecb91`. Artefakten finns till 2026-11-30.\n\n**Bedömning och begränsningar**\n- MainActor-standardargumentfelet är verifierat åtgärdat genom lyckad kompilering i båda byggspåren.\n- Detta verifierar kompilering och befintliga automatiserade tester, inte appens visuella beteende eller fysisk installation/notisleverans.\n- IPA:n är uttryckligen osignerad; den får inte beskrivas som signerad eller distributionsklar.\n- Nästa steg: utöka testtäckningen för kalenderredigering, radering, tidszon/DST och repository-fasadens uppdateringar; därefter fysisk installationstest via tillgänglig sideload-process.\n\n### 2026-11-16 – regressionstester för redigering av återkommande födelsedagar\n\n**Ändring**\n- Lade till test som verifierar att redigering av en projicerad återkommande födelsedag behåller det ursprungliga födelseåret samtidigt som redigerad klocktid sparas.\n- Lade till test som verifierar att en oförändrad 29 februari-födelsedag, projicerad till 28 februari under ett icke-skottår, fortfarande sparas som 29 februari i det ursprungliga födelseåret.\n- Fil: `Tests/LocalFamilyStoreTests.swift`.\n- Commit: `701de43a89dbafffa2545cb5523a366be2f692ad`.\n\n**Verifiering**\n- Testerna är incheckade men väntar på ny simulator-CI. De ska inte räknas som godkända förrän körningen passerat.\n\n**Känd UX-begränsning att bevaka**\n- För en 29 februari-födelsedag går det med nuvarande datumvärde inte att skilja mellan att användaren lämnar den projicerade 28 februari-dagen oförändrad och att användaren avsiktligt ändrar födelsedagen till 28 februari. Nuvarande beteende prioriterar att bevara ursprungligt 29 februari-datum. Om UI ska stödja avsiktlig ändring till 28 februari behövs en tydligare ändringssignal eller separat val.\n\n### Tidigare local-first-arbete – sammanfattning

- Native SwiftUI local-first-beta sattes upp med lokala familjeprofiler, kalender, inköpslista, meddelanden och notiser.
- Repository-abstraktion och UI-fasad infördes för att minska kopplingen till lokal lagring.
- CI-workflow byggdes ut med simulatorjobb och unsigned iPhone IPA-jobb.
- Testfall har lagts till för CRUD, persistens, validering, ägarskydd, upprepade onboardingförsök, födelsedagsprojektion, påminnelsepersistens, korrupt snapshot och observerbar fasad.
- CI har tidigare haft avbrutna körningar på grund av concurrency/cancel-in-progress. Det är en historisk orsak till att enskilda avbrutna körningar inte ska räknas som testfel eller godkända tester.
- Ett tidigare verktygsproblem gjorde att workflow-run-resultat för push-triggers inte alltid syntes via den använda commit-run-listningen. Därför kontrolleras run-ID och jobb separat när de finns tillgängliga.

## Kända buggar, risker och öppna frågor

| ID | Område | Fynd / risk | Status / nästa åtgärd |
|---|---|---|---|
| FAM-001 | CI | Tidigare körningar har avbrutits av concurrency-inställningen. | Öppen: verifiera aktuell körning och justera endast om problemet återkommer. |
| FAM-002 | CI-rapportering | Connectorns commit-run-listning har inte alltid visat push-triggade körningar. | Känd begränsning i rapportvägen: använd run-ID/jobs när det finns. |
| FAM-003 | Påminnelser | Dubblett-offsets kunde skapa samma notis-ID. | Åtgärdad i kod: offsets dedupliceras per aktivitet; enhetstester tillagda. CI-verifiering återstår. |
| FAM-004 | Påminnelser | Tidigare togs gamla notiser bort före nya tillägg. | Förbättrad i kod: nya/uppdaterade notiser läggs till först; därefter tas bara inaktuella ID:n bort. CI-verifiering återstår. |
| FAM-005 | Påminnelser | Högst 60 framtida notiser schemaläggs. | Begränsningen kvarstår; kandidatfunktionen sorterar och testar urvalet av de 60 närmaste. UI-kommunikation kan förbättras senare. |
| FAM-006 | Påminnelser | Nil-offsets ger standardpåminnelser 24 h och 1 h. | Test tillagt för fallbacken; CI-verifiering återstår. |
| FAM-007 | Tidszon | Födelsedagsprojektion har lokal tidszon, men gränsfall vid sommartid är inte fullständigt testade. | Öppen: lägg till tester för datum/tid nära DST-skiften och midnatt. |
| FAM-008 | Familjedata | Varje telefon har separat lokal databas. | Känd produktbegränsning: CloudKit/CKShare krävs för gemensam data. |
| FAM-009 | Enhetskvalitet | Ingen verifierad fysisk iPhone-test ännu. | Öppen: testa installation, persistens, notisbehörighet och notisleverans på enheten. |
| FAM-010 | Signering | Unsigned IPA är inte direkt likvärdig med signerad distributionsklar app. | Känd begränsning: signera och testa via tillgänglig sideload-process; Apple Developer senare. |
| FAM-011 | Swift concurrency | MainActor-isolerad repository-fabrik anropades i default arguments för fyra ViewModels, vilket stoppade simulator- och device-kompilering. | Åtgärdad och verifierad: båda byggspåren gröna i run `43939559116`. |\n| FAM-012 | Födelsedagsredigering | Regressionstäckningen saknade kontroll av att projicerade födelsedagar behåller födelseåret och att 29 februari bevaras vid oförändrad projicering. | Två regressionstester tillagda i `701de43`; CI-verifiering inväntas. Känd UX-tvetydighet för avsiktlig ändring 29→28 februari dokumenterad ovan. |
| FAM-013 | Familjeprofiler / kalenderhistorik | Att ta bort en familjemedlem raderade tidigare alla kalenderhändelser som var kopplade till profilen. | Åtgärdad i kod: behåll händelserna och rensa endast personkopplingen. Regressionstest tillagt; CI-verifiering inväntas. |
| FAM-014 | Swift-kompilering | En extra escapad backslash i två nya key-path-uttryck stoppade simulatorns kompilering innan testerna startade. | Korrigerat i commits `3212c077` och `7c8c2ee`; ny CI-verifiering inväntas. |


### 2026-11-16 – korrigering av legacy-snapshot-test

**Fynd**
- Vid kodgranskning upptäcktes att testet för äldre snapshot hade två omvända snedstreck före UUID-uttrycket i den temporära katalognamnet. Swift interpolerade därför inte UUID:t. Flera testkörningar kunde använda samma katalog och påverka varandra.

**Åtgärd**
- Korrigerade strängen till riktig Swift-interpolering så varje test får en unik temporär katalog.
- Fil: `Tests/LocalFamilyStoreTests.swift`
- Commit: `6d826dc3e2c864e32eb5bf7fb3e83cbaa21077fa`

**Verifiering**
- Källtexten är korrigerad och uppdaterad på `local-first-beta`.
- CI behöver köras på den nya committen innan testet kan markeras som godkänt.


### 2026-11-16 – robustare lokal påminnelseschemaläggning

**Ändringar**
- Bröt ut kandidatgenereringen till en ren, deterministisk funktion som kan enhetstestas utan iOS-notiscenter.
- Dubblett-offsets dedupliceras per aktivitet.
- Negativa offsets och påminnelser som redan har passerat filtreras bort.
- Kandidater sorteras med stabil ordning och begränsas till de 60 närmaste.
- Nil-offsets behåller den befintliga kompatibilitetsfallbacken på 24 timmar och 1 timme.
- Schemaläggaren lägger nu till/uppdaterar önskade notiser innan inaktuella tas bort. Om ett tillägg misslyckas tas en befintlig notis med samma ID inte bort.
- Filer: `Sources/LocalReminderScheduler.swift`, `Tests/LocalReminderSchedulerTests.swift`.
- Commit `a0562f087eaeaeb035a88975128f5fda598fd91f`: schemaläggare.
- Commit `f9f799d20a0892a20c812ec2bfe64e6f289bcdf3`: fyra enhetstester.

**Tester tillagda**
- Dubblett-offsets ger en kandidat per offset.
- Tidigare tidpunkter och negativa offsets filtreras bort.
- Nil-offsets använder fallbackvärdena.
- Endast de 60 närmaste kandidaterna väljs.

**Verifiering**
- Källkod och tester är incheckade.
- Testerna är ännu inte verifierade i CI; bygg- och testresultat rapporteras separat när workflow-körningen avslutats.


### 2026-11-16 – CI: eliminera dubbla workflow-körningar

**Fynd**
- Varje commit på arbetsgrenen startade två körningar med samma SHA: en från `push` och en från `pull_request`.
- Körningarna låg samtidigt i kö och tidigare uppdateringar avbröts ofta innan jobb hann starta. Det gjorde CI-resultaten svårtolkade och slösade byggkapacitet.

**Åtgärd**
- Behöll `push` för `main` och `local-first-beta` samt manuell `workflow_dispatch`.
- Tog bort den redundanta `pull_request`-triggern. Push-körningen är fortfarande kopplad till samma commit som PR:n.
- Förenklade concurrency-gruppen till workflow-ref så körningar på samma gren hanteras konsekvent.
- Fil: `.github/workflows/ios-build.yml`.
- Commit: `97053bc5bb3dafa99aa8ca024e0344e84dced0b5`.

**Verifiering**
- Workflow-konfigurationen är uppdaterad på arbetsgrenen.
- Ny körning ska kontrolleras separat; inga bygg- eller testresultat är ännu godkända.


### 2026-11-16 – explicit lokal kalender för notistriggers

**Fynd och åtgärd**
- Påminnelsernas absoluta tidpunkt beräknas korrekt som en `Date`, men kalenderkomponenterna som skickas till iOS-notiscentret förlitade sig tidigare på implicit kalender-/tidszonskontext.
- Schemaläggaren använder nu uttryckligen enhetens aktuella kalender och lokala tidszon när år, månad, dag och klockslag skapas för `UNCalendarNotificationTrigger`.
- Fil: `Sources/LocalReminderScheduler.swift`.
- Commit: `a4a91351f1adcd1e956ae566d20d6e6c60032543`.

**Verifiering**
- Källändringen är incheckad.
- Simulator-CI måste verifiera kompilering och tester; fysisk notisleverans och sommartidsgränser återstår att prova på enhet.


### 2026-11-16 – serialisering av påminnelseuppdateringar

**Fynd**
- Kalenderändringar kan trigga flera asynkrona schemaläggningar tätt efter varandra. Utan serialisering kunde en äldre schemaläggning i teorin slutföras efter en nyare och skriva tillbaka ett gammalt triggerdatum för samma notis-ID.

**Åtgärd**
- Schemaläggning och rensning körs nu i en gemensam serialiserad uppgiftskö på main actor.
- En ny operation väntar in föregående operation innan den läser, lägger till eller tar bort notiser.
- Påminnelsetesterna körs på main actor eftersom schemaläggaren nu har uttrycklig actor-isolering.
- Filer: `Sources/LocalReminderScheduler.swift`, `Tests/LocalReminderSchedulerTests.swift`.
- Commit `cae238ab6cc34638b3c8768095663acc6b3e84fd`: serialisering av schemaläggare.
- Commit `35efb44669d3758bbef65c861d420def560de88d`: testisolering.

**Verifiering**
- Ändringarna är incheckade.
- CI-kompilering och testresultat återstår. Fysisk notisleverans måste också verifieras på iPhone.

## Test- och leveransregler

- Ett test räknas som godkänt först när CI-resultat/logg visar att det passerat.
- Simulatorbuild, unsigned device IPA, signerad IPA och fysisk enhetstest är fyra olika verifieringsnivåer och ska rapporteras separat.
- Skapa inte eller dela en ny IPA som fungerande innan aktuell build har verifierats och artefakten har kontrollerats.
- Ändra inte default branch, mergea inte PR och påbörja inte CloudKit-migrering utan uttryckligt beslut.
- För varje kodändring: kontrollera aktuell filversion/SHA före uppdatering, dokumentera ändringen och notera commit.
- Buggar ska få ID, reproduktionssteg när de är kända, förväntat/observerat beteende, status och verifieringsresultat.
- Om ett fynd visar sig vara felaktigt ska det markeras som avfärdat med förklaring, inte raderas ur historiken.

## Arbetslogg – mall för kommande pass

### YYYY-MM-DD – kort rubrik
**Mål**
- 

**Ändringar**
- Filer:
- Commit:

**Buggar/fynd**
- ID:
- Reproduktionssteg:
- Förväntat:
- Observerat:

**Tester**
- Kommando/workflow:
- Resultat:
- Logg/artefakt:

**Kvarstår**
- 

**Beslut**
-

### 2026-11-16 – produktbeslut: koppla kalenderhändelser till familjemedlemmar

**Användarbehov**
- Familjens vuxna och barn ska kunna läggas upp som profiler under Inställningar.
- När en kalenderhändelse skapas eller redigeras ska användaren kunna välja vem eller vilka händelsen gäller: exempelvis en vuxen, ett visst barn eller flera familjemedlemmar.
- Det ska finnas ett tydligt alternativ för **Hela familjen**.
- Kalendern ska kunna filtreras på hela familjen, en enskild person eller flera personer.

**Produkt- och UX-beslut**
- Barnprofiler ska inte kräva egna användarkonton.
- Personkoppling ska vara synlig och lätt att förstå i kalendern, exempelvis genom diskreta färgmarkeringar/profilchips.
- En familjeomfattande händelse ska modelleras uttryckligen och inte blandas ihop med en händelse där ingen person har valts.
- Inställningar ska vara den naturliga platsen för att hantera familjens profiler; befintlig profilhantering ska återanvändas i stället för att skapa dubbla system.
- Funktionen ska hålla sig till familjekalenderns syfte. Inga sysslor eller generella att-göra-listor läggs till.

**Teknisk påverkan att utreda före implementation**
- Nuvarande kalenderpost använder en enskild memberID. För flera personer behöver modellen, repository-kontraktet, lagringslagret, ViewModels och kalenderformuläret stödja flera medlems-ID:n.
- Bakåtkompatibel avkodning krävs så befintliga lokala JSON-snapshots och kalenderhändelser inte går förlorade.
- Skilj mellan explicit familjeomfattning och valda personer; exempelvis ett separat scope/flagga eller motsvarande tydlig modell.
- Kalenderfilter ska byggas på den nya tilldelningsmodellen och testas för både enskilda och kombinerade val.

**Prioriterad implementationsordning**
1. Granska befintlig profilhantering och kalenderdatamodell.
2. Utforma bakåtkompatibel datamodell och repository-API för flera personer.
3. Bygg/återanvänd profilhantering i Inställningar.
4. Lägg till personval och valet Hela familjen i skapa/redigera-händelse.
5. Lägg till kalenderfilter och diskreta visuella personmarkeringar.
6. Lägg till regressionstester för legacy-data, flera personer, familjehändelser och filter.
7. Uppdatera roadmap och denna logg med implementation, buggar, commits och verifierad CI.

**Status**
- Beslut och krav är dokumenterade i Documentation/ROADMAP.md.
- Detta är planerat arbete, inte implementerad funktionalitet.
- Ingen befintlig kalenderdata ska migreras eller skrivas om förrän kompatibilitetsstrategin är testad.

### 2026-11-16 – produktgranskning mot Cozi, TimeTree och FamilyWall

**Syfte**
- Jämföra Familjens funktioner och produktinriktning med etablerade familjeappar för att identifiera viktiga luckor innan mer funktionalitet byggs.
- Granskningen fokuserade på Cozi, TimeTree och FamilyWall.

**Fynd i befintlig kod**
- Familjeprofiler för vuxna och barn finns redan i `FamilyMembersView`. Återanvänd befintlig profilhantering; bygg inte ett parallellt inställningssystem.
- `FamilyCalendarView` har aktivitetskategorifilter, lokal påminnelsehantering och visar importerade Apple Kalender-poster separat.
- `AppleCalendarImport` använder EventKit och läser kommande händelser från Apple Kalender. Det är en läsvy/import, inte synkronisering av Familjens egna poster tillbaka till Apple Kalender.
- `FamilyItem` har i nuläget ett enda valfritt `memberID`. Det räcker inte för att ange flera berörda familjemedlemmar eller skilja mellan deltagare och ansvarig.
- Händelsedetaljer består i nuläget av titel, valfri text och datum/tid. Plats/adress och bilagor saknas som separata fält.
- OCR finns redan i projektet. Det mest värdefulla nästa steget är ett granskat arbetsflöde från bild/PDF till föreslagen kalenderpost, inte att skapa en separat OCR-modul.
- Kalendern har stöd för årliga födelsedagar, men inte ett generellt återkommande schema för aktiviteter.
- Local-first-betan har fortfarande separat data på varje telefon. Gemensam synk och säkerhetskopiering är en grundläggande framtida förutsättning för verklig familjeanvändning.

**Prioriterade produktbeslut**
1. P0: slutför verifiering av befintliga regressionstester och fortsätt kvalitetssäkra lokal persistens, kalender och notiser. Senaste kända CI-run `43941033673` avbröts och får inte räknas som godkänd.
2. P1: färdigställ familjekalenderns kärna med flera personer per händelse, explicit val för Hela familjen, personfilter samt åtskillnad mellan berörda personer och ansvarig vuxen. Gör datamodellsändringen bakåtkompatibel från nuvarande `memberID`.
3. P1: förbättra händelsedetaljer med plats/adress och utred bilagor först när lagring och integritet är definierade.
4. P1/P2: utöka återkommande aktiviteter från enbart årliga födelsedagar till veckovis/månadsvis med möjlighet att ändra en förekomst eller hela serien.
5. P2: bygg vidare på befintlig OCR till bild/PDF → förslag → manuell granskning → personval → sparad händelse.
6. P2: widget och snabbregistrering; undersök därefter extern iCal/ICS-import.
7. P3: aktivitetsflöde när synk finns; flera inköpslistor kan utvärderas senare.
8. Gemensam synk/backup kräver separat CloudKit/CKShare-plan med migrering, behörigheter och konfliktlösning. Ingen CloudKit-migrering påbörjas utan uttryckligt beslut.

**Medvetet bortprioriterat**
- Hushållssysslor, poängsystem och generella att-göra-listor.
- GPS-spårning/ankomstaviseringar, budgetering, recept-/måltidsplanering och separat socialt fotoalbum.

**Produktprinciper**
- Varje funktion ska lösa ett verkligt och återkommande familjebehov.
- Importerade dokument ska bara skapa ett granskningsförslag; användaren måste bekräfta innan en händelse sparas.
- Lokal, importerad och gemensamt synkroniserad information ska kunna särskiljas tydligt.
- Roadmapen är uppdaterad med prioriteringarna. Inga av dessa nya funktioner markeras som implementerade.


### 2026-11-16 – bevara kalenderhistorik när familjeprofil tas bort

**Fynd (FAM-013)**
- `LocalFamilyStore.deleteMember` raderade alla kalenderposter vars `memberID` pekade på profilen som togs bort.
- Detta innebar oavsiktlig dataförlust: exempelvis kunde tandläkarbesök och andra historiska händelser försvinna när en barnprofil togs bort.

**Åtgärd**
- Ändrade borttagningen så att profilen tas bort men befintliga kalenderposter behålls. `memberID` rensas på de poster som pekade på profilen.
- Uppdaterade bekräftelsetexten i `FamilyMembersView` så att användaren får korrekt information före borttagningen.
- Lade till regressionstest som verifierar att händelsen, titel, ID och övrig data finns kvar efter borttagningen och efter omladdning från JSON-snapshot.
- Filer: `Sources/Data/LocalFamilyStore.swift`, `Sources/FamilyMembersView.swift`, `Tests/LocalFamilyStoreTests.swift`.
- Commits: `66a32505a3700fe22599b435085745231176aec3`, `8ac2168913a93a7d6354e6443d3a8d4aaac9afc8`, `af37923fb9f804205744cb4c634240f6acc5ea59`.

**Verifiering**
- Regressionstestet är incheckat men ännu inte verifierat i CI.
- Nästa CI-körning ska kontrollera simulatorbuild och hela enhetstestsviten.


### 2026-11-16 – bakåtkompatibel datamodell för flera personer i kalendern

**Mål**
- Förbereda kalendern för flera berörda familjemedlemmar, en separat ansvarig vuxen och ett uttryckligt val för Hela familjen utan att bryta äldre lokala snapshots.

**Ändringar**
- FamilyItem har nu memberIDs för noll eller flera berörda personer.
- isForEveryone skiljer en familjeomfattande händelse från en händelse utan personkoppling.
- responsibleMemberID lagrar separat vem som ansvarar för samordningen.
- Den äldre memberID-egenskapen finns kvar som kompatibilitetsaccessor för befintliga anropsställen.
- Avkodning läser äldre member_id när member_ids saknas. Kodning skriver den nya modellen och behåller även legacy-nyckeln member_id med första valda personen.
- Filer: Sources/Domain/FamilyModels.swift, Tests/LocalFamilyStoreTests.swift.
- Commits: 602be874532bb8131ecad79f0b7b33d4d5e9860e (modell), 25313e264d6b8a9ff7b2dae191f3392e8b991365 (tester).

**Tester tillagda**
- Äldre JSON med enbart member_id avkodas till en deltagare.
- Ny JSON med flera member_ids och separat ansvarig person överlever encode/decode.
- Hela familjen hålls åtskilt från ingen tilldelning.

**Avgränsning**
- Detta är datamodellens första steg. Kalenderformuläret, repository-metoderna och filtreringen använder ännu inte de nya fälten.
- memberID-kompatibiliteten håller befintliga anropsställen fungerande under övergången; den nya UI-implementationen ska använda de explicita fälten.
- CI-verifiering inväntas. Inga tester markeras som godkända innan simulatorjobbet har passerat.


### 2026-11-16 – familjemedlemmar i kalendern: första implementationen

**Mål**
- Göra kalenderhändelser tilldelningsbara till flera familjemedlemmar, med explicit familjeomfattning och separat ansvarig vuxen.

**Implementation**
- Utökade FamilyRepository med saveCalendarItem och behöll äldre saveItem som kompatibilitetsväg.
- LocalFamilyStore sparar flera deltagare, Hela familjen och ansvarig vuxen. Okända medlems-ID:n och dubbletter filtreras bort; ansvarig måste vara en befintlig vuxenprofil.
- Vid borttagning av profil tas endast den personens deltagarkoppling bort. Om personen var ansvarig rensas ansvarigfältet. Kalenderhändelsen och övriga deltagare bevaras.
- FamilyCalendarView har nu flerval av deltagare, ett särskilt Hela familjen-val och separat ansvarig vuxen. Personfilter kan kombineras och familjeomfattande händelser visas även vid personfilter.
- Kalenderlistan och dashboardens kommande tider visar deltagare/familjeomfattning och ansvarig när det finns.
- OCR-förslag på person lägger till personen i urvalet utan att skriva över andra deltagare.
- Filer: Sources/Data/FamilyRepository.swift, Sources/Data/LocalFamilyStore.swift, Sources/Data/FamilyStore.swift, Sources/Data/FamilyCalendarViewModel.swift, Sources/FamilyCalendarView.swift, Sources/DashboardView.swift, Tests/LocalFamilyStoreTests.swift.

**Tester tillagda**
- Persistens av flera deltagare, deduplicering och ansvarig vuxen.
- Hela familjen rensar deltagarurvalet men kan behålla ansvarig vuxen.
- Personfilter matchar valda personer och inkluderar familjeomfattande händelser; tomt filter visar allt.
- Borttagning av en profil rensar endast den personens koppling och ansvar, utan att ta bort kalenderhistorik eller andra deltagare.
- Tidigare tester verifierar även avkodning av äldre member_id-snapshots och round-trip för den nya modellen.

**Commits**
- 936f50f7 – repository-kontrakt.
- 6590f1fe – lokal lagring och borttagningshantering.
- 7f1a6f0f – FamilyStore-fasad.
- 4b9b8618 – ViewModel och filterlogik.
- 808a5cdd – kalenderformulär och personfilter.
- 7c85e21f – deterministisk deduplicering av medlems-ID:n.
- 438fb160 – grundläggande regressionstester.
- bb522145 – deltagare i dashboardens kommande tider.
- bb4aec2b – regressionstest för borttagning av deltagare/ansvarig.

**Verifiering och begränsningar**
- CI för senaste kodcommit bb4aec2b är köad; simulatorjobb och testresultat inväntas.
- Ett tidigare iPhone unsigned-build-jobb lyckades på samma utvecklingsserie, men den slutliga samlade implementationen ska verifieras i CI innan den räknas som bygggodkänd.
- Ingen fysisk iPhone-testning har utförts. IPA är osignerad.
- Personfilter använder OR-semantik: händelsen visas om den gäller minst en vald person. Familjeomfattande händelser visas alltid när ett personfilter är aktivt.
- Detta är första funktionsversionen. Ingen CloudKit-synk eller delning mellan telefoner ingår.


### 2026-11-16 – FAM-014: korrigering av Swift-nyckelvägar efter första CI-körningen

**Fynd**
- Simulator-CI för commit 565440fa misslyckades under kompilering innan testerna kunde köras.
- Loggen pekade ut en felaktigt escapad key path i dashboardens deltagarvisning (`DashboardView.swift`). Samma typ av extra backslash fanns i ett nytt filtertest.

**Åtgärd**
- Korrigerade båda uttrycken till giltig Swift key-path-syntax.
- Filer: Sources/DashboardView.swift och Tests/LocalFamilyStoreTests.swift.
- Commits: 3212c0779f9bf8de3f01d10dce27ae732b080643 och 7c8c2ee14793032d77e5b8f5cdf5ced243513e43.

**Verifiering**
- Källorna har kontrollerats igen för dubbla backslash-tecken före key-path-uttryck.
- Ny CI-körning för commit 7c8c2ee inväntas. Felet räknas inte som åtgärdat/verifierat förrän simulatorbygget och testerna passerar.



### 2026-11-16 – FAM-015: förenkla SwiftUI-kalenderns toolbar efter CI-kompileringsfel

**Fynd**
- CI-run `43944814343` (commit `092908268fd865030124a14082d5d7e6ea238e08`) misslyckades i både simulator- och iPhone-bygget.
- Simulatorloggen pekade på `Sources/FamilyCalendarView.swift:160`: Swift kunde inte typkontrollera det sammansatta SwiftUI-uttrycket inom rimlig tid. Testerna startade därför aldrig; detta var ett kompileringsfel, inte ett konstaterat testfel.

**Åtgärd**
- Flyttade toolbarens `ToolbarItem` till en separat beräknad `some ToolbarContent`-egenskap (`calendarToolbar`) och lät vyn använda den egenskapen. Syftet är att minska typinferensens komplexitet utan att ändra beteendet.
- Fil: `Sources/FamilyCalendarView.swift`.
- Commit: `b1f831efe8af4470d310b1c39217119e3395a36a`.

**Verifiering**
- Ändringen är incheckad. En ny CI-körning krävs för att avgöra om uttrycket nu kompilerar och om enhetstesterna passerar.
- Ingen IPA skapades i run `43944814343`; paketerings- och uppladdningsstegen hoppades över efter byggfelet.
- Ingen fysisk iPhone-testning är utförd.



### 2026-11-16 – FAM-016: förenklad toolbar och korrigerad ansvarig-etikett

**Fynd**
- CI-run `43948780418` misslyckades åter i Swift-kompileringen på `FamilyCalendarView.swift`, nu vid användningen av den separata toolbar-egenskapen. Det visar att första uppdelningen i FAM-015 inte räckte.
- Samma körning gav en varning i `DashboardView.swift`: ansvarigprofilen hämtades men användes inte. Orsaken var en felaktigt escapad stränginterpolation, vilket gjorde att etiketten inte visade namnet.

**Åtgärd**
- Förenklade toolbaren ytterligare: själva plusknappen är nu en separat `some View`-egenskap och placeras direkt i `ToolbarItem`.
- Korrigerade stränginterpolationen för ansvarig vuxen i dashboarden så att profilens namn visas i stället för en bokstavlig interpolationstext.
- Filer: `Sources/FamilyCalendarView.swift`, `Sources/DashboardView.swift`.
- Commits: `d03fa2d2f1de223db08f8145997cc0118733b635`, `52ee91e2e013648908d2ffb0782e4569e39fd5a1`.

**Verifiering**
- Korrigeringarna är incheckade. Ny CI krävs; varken simulator-/enhetstester eller iPhone-bygget är ännu godkända för dessa commits.
- Run `43948780418` skapade ingen IPA eftersom iPhone-bygget avbröts före paketering.



### 2026-11-16 – FAM-017: bryt ut kalenderns filtersektion efter fortsatt SwiftUI type-check-fel

**Fynd**
- CI-run `43949276257` misslyckades under kompilering vid personfilterchipen i `FamilyCalendarView.swift` (rad 82). Toolbarens tidigare fel var inte längre den rapporterade felplatsen; kompilatorn fastnade nu i det stora List/Section-uttrycket för filter.
- Varken enhetstester eller iPhone-paketering kunde slutföras eftersom appmålet inte kompilerade.

**Åtgärd**
- Flyttade kalenderns påminnelse- och filterinnehåll till en separat beräknad `calendarFilterSection`.
- Lade till en liten typad hjälpfunktion för personfilterchip så att den nästlade `ForEach`-closure inte behöver bygga hela uttrycket direkt i List-buildern.
- Fil: `Sources/FamilyCalendarView.swift`.
- Commit: `aa38e9d0a9a2c4d7c44fd16a4fab983d36833b18`.

**Verifiering**
- Ändringen är incheckad. Ny CI krävs innan den kan räknas som kompilerings- eller testgodkänd.
- Run `43949276257` skapade ingen IPA; iPhone-bygget misslyckades före paketering.


### 2026-11-17 – FAM-018: synliggör fel vid lokal datalagring

**Fynd**
- `LocalFamilyStore.saveToDisk()` ignorerade tidigare både JSON-kodningsfel och skrivfel med `try?`.
- Appen kunde därför visa en ändring i minnet utan att användaren fick veta att den inte hade sparats på enheten.
- Skapandet av katalogen för snapshot ignorerade också fel. Vid misslyckad återställning av en korrupt snapshot spärrades skrivningar, men orsaken visades inte i gränssnittet.

**Åtgärd**
- Lägg till `persistenceError` i repository-kontraktet med ett kompatibelt standardvärde för andra implementationer.
- `LocalFamilyStore` fångar nu katalog-, kodnings- och skrivfel och exponerar ett begripligt felmeddelande. Ett lyckat atomiskt skrivande rensar felet.
- Om en korrupt snapshot inte kan flyttas till återställningsfil blockeras skrivningar fortfarande, och ett tydligt fel exponeras.
- `FamilyStore` vidarebefordrar statusen och dashboarden visar en varning om data inte kunde sparas.
- Test tillagt: en fil används avsiktligt som föräldrakatalog så att katalog-/skrivning misslyckas; testet verifierar att felet exponeras och att blockeringsfilen inte skrivs över.
- Filer: `Sources/Data/LocalFamilyStore.swift`, `Sources/Data/FamilyRepository.swift`, `Sources/Data/FamilyStore.swift`, `Sources/DashboardView.swift`, `Tests/LocalFamilyStoreTests.swift`.
- Commits: `8299b4bb`, `5f132df8`, `ea039751`, `90a29dce`, `9be8d112`.

**Verifiering**
- CI-run `43980622324` på SHA `15ee43038b66781429a8e57d251f50c86365485d` passerade både simulator- och unsigned iPhone-build.
- Simulatorlogg: 28/28 tester passerade (24 LocalFamilyStoreTests + 4 LocalReminderSchedulerTests); `TEST SUCCEEDED`.
- Unsigned IPA-artifact `Familjen-unsigned-IPA`, artifact ID `14282708762`, SHA-256 `17e7550317a296949a0c919cfee8f8b7cd0da90d6bcdf4da3f450c04c51f3e`, giltig till 2026-11-30. IPA är osignerad; fysisk installation är inte verifierad.
- FAM-018 är därmed verifierad i CI på ovanstående SHA. Senare kalender-/påminnelseändringar FAM-019 och FAM-020 inväntar egen CI.
- Fysisk iPhone-testning är fortfarande inte utförd.

**Kvarstående risk**
- Vid skrivfel behålls den senaste ändringen i appens minne och användaren varnas; ändringen kan försvinna om appen stängs innan lagringen fungerar igen. Full transaktionell rollback av varje mutation är inte införd i denna ändring.


### 2026-11-17 – FAM-019: rensa inaktuella levererade påminnelser

**Fynd**
- Schemaläggaren tog tidigare bara bort inaktuella väntande notiser. En notis som redan levererats kunde ligga kvar i iOS notiscenter efter att kalenderhändelsen raderats eller ändrats.
- Att stänga av Familjens lokala påminnelser rensade också bara väntande notiser, inte redan levererade notiser.

**Åtgärd**
- Läser nu både väntande och levererade notiser som tillhör Familjens identifierarprefix.
- Vid omschemaläggning tas endast inaktuella Familjen-notiser bort från båda samlingarna; aktuella notiser och andra appars notiser lämnas orörda.
- När användaren stänger av påminnelser rensas både väntande och levererade notiser som ägs av Familjen.
- Ny ren hjälpfunktion väljer inaktuella identifierare deterministiskt och ett regressionstest verifierar att främmande appnotiser och fortfarande önskade notiser bevaras.
- Filer: `Sources/LocalReminderScheduler.swift`, `Tests/LocalReminderSchedulerTests.swift`.
- Commits: `972e1bbc` (schemaläggare), testcommit `bfd54284`.

**Verifiering**
- Källkod och regressionstest är incheckade.
- CI-verifiering inväntas för FAM-019.
- Fysisk leverans/rensning i iOS notiscenter behöver fortfarande provas på en iPhone.

### 2026-11-17 – FAM-020: rensa borttagna profiler ur aktiva kalenderfilter

**Fynd**
- Personfilter lagras som UUID:n i vyernas lokala state. Om en profil togs bort medan kalendern fortfarande var aktiv kunde filtret behålla ett UUID som inte längre motsvarade någon familjemedlem. Det gav ett föråldrat filterläge tills användaren manuellt valde om filter.

**Åtgärd**
- Kalendern observerar nu medlems-ID-listan och tar bort valda ID:n som inte längre finns i medlemslistan.
- Om inga valda personer återstår återgår filtret till Alla personer, vilket är det befintliga och avsedda beteendet.
- Fil: `Sources/FamilyCalendarView.swift`.
- Commit: `ff4bd3c3`.

**Verifiering**
- Källändringen är incheckad; CI-verifiering inväntas.


### 2026-11-17 – FAM-021: återställ kalenderändringar när lokal lagring misslyckas

**Fynd**
- FAM-018 gjorde lagringsfel synliga, men en kalenderändring kunde fortfarande ligga kvar i minnet trots att snapshot-filen inte uppdaterades.
- Det kunde ge en missvisande kalender under pågående session och förlust av ändringen när appen stängdes.

**Åtgärd**
- Kalenderns skapa/uppdatera- och raderingsflöden sparar nu föregående kalenderlista och återställer den om atomisk snapshot-skrivning misslyckas.
- Borttagning av familjeprofil återställer både medlemslistan och kalenderns deltagar-/ansvarskopplingar om skrivningen misslyckas.
- Lagringsfunktionen returnerar nu ett resultat så kalenderflödena kan skilja på lyckad och misslyckad persistens. Det befintliga lagringsfelet behålls och visas via repository.
- Nya regressionstester täcker misslyckad kalenderuppdatering, radering och profilborttagning. Testerna använder en blockerande fil som ersätter snapshot-katalogen för att deterministiskt framkalla skrivfel.
- Filer: Sources/Data/LocalFamilyStore.swift, Tests/LocalFamilyStoreTests.swift.
- Commits: 9d4fe9c6, ebc13c5d.

**Verifiering**
- Källkod och tester är incheckade. Ny CI-verifiering inväntas.
- Den tidigare CI-körningen 43981913051 stod kvar med simulatorns teststeg som pågående trots att iPhone-bygget skapade IPA. Den nya commitserien behöver en färsk, avslutad CI-körning.
- Fysisk iPhone-testning är inte utförd.

**Avgränsning**
- Denna korrigering omfattar kalenderposter och profilborttagning som påverkar kalenderkopplingar. Övriga lokala mutationer har ännu inte fått samma transaktionella rollback.


### 2026-11-17 – FAM-022: strukturerad plats för kalenderhändelser

**Fynd**
- Kalenderhändelser kunde ha anteckningar men saknade ett separat plats-/adressfält. Det gjorde det svårt att snabbt se var ett vårdbesök, en aktivitet eller en bokning äger rum.

**Åtgärd**
- Lade till ett valfritt platsfält i kalenderns datamodell med bakåtkompatibel avkodning av äldre snapshots.
- Plats kan anges och redigeras separat från anteckningar.
- Platsen visas diskret i kalenderlistan och sparas genom repository, FamilyStore och LocalFamilyStore.
- Äldre save-anrop fortsätter att fungera utan platsvärde.
- Regressionstest täcker persistens efter omladdning och äldre poster utan platsfält.
- Filer: Sources/Domain/FamilyModels.swift, Sources/Data/FamilyRepository.swift, Sources/Data/FamilyStore.swift, Sources/Data/LocalFamilyStore.swift, Sources/Data/FamilyCalendarViewModel.swift, Sources/FamilyCalendarView.swift, Tests/LocalFamilyStoreTests.swift.
- Commits: 17bc3b98, 02e6b5e4, c4de61df, 9d148ea3, e1329f50, f14e8f3c, 5d41e93c, 36e8d882, a72b6848, 7581772d, 26d83621.

**Verifiering**
- Källkod och regressionstest är incheckade. CI-verifiering inväntas.
- Äldre snapshots får location = nil och fortsätter därför att kunna läsas.
- Fysisk iPhone-testning är inte utförd.


### 2026-11-17 – FAM-023: årlig återkomst för fler kalenderhändelser än födelsedagar

**Fynd**
- Årlig återkomst var tidigare kopplad till födelsedagskategorin. Återkommande årsdagar, skolavslutningar, traditioner och familjeevenemang kunde därför inte använda samma funktion.

**Åtgärd**
- Flyttade den årliga återkomstinställningen till alla kalenderkategorier.
- Dashboardens och kalenderns projektion visar nästa kommande årsdatum även för andra återkommande händelser.
- Redigering av en projicerad händelse bevarar seriens ursprungliga år och datumankare men sparar den ändrade klocktiden.
- Skottdagslogiken bevaras: 29 februari visas 28 februari under år som inte är skottår.
- Regressionstest täcker projektion och redigering av en årligen återkommande vanlig kalenderhändelse.
- Filer: Sources/Data/LocalFamilyStore.swift, Sources/Data/DashboardViewModel.swift, Sources/Data/FamilyCalendarViewModel.swift, Sources/FamilyCalendarView.swift, Tests/LocalFamilyStoreTests.swift.
- Commits: 9f3e3fe3, 7d7d701c, f47afc59, 299bedcc, 104032a0, 9ea404b4, 81fe4ac8.

**Verifiering**
- Källkod och regressionstest är incheckade. CI-verifiering inväntas.
- Veckovis och månadsvis återkomst ingår inte i denna ändring. De kräver en mer omfattande modell för serier och redigering av en enskild förekomst kontra hela serien.


### 2026-11-17 – FAM-024: visa tydligt när kalendern inte kunde sparas

**Fynd**
- Efter FAM-021 återställdes kalenderns data vid skrivfel, men kalenderns view model kunde ändå rapportera att sparandet lyckats och stänga redigeraren.
- Misslyckad radering kunde också återställas utan att kalenderlistan visade ett fel.

**Åtgärd**
- View model kontrollerar nu repositoryts persistenceError efter spara och returnerar misslyckande till redigeraren i stället för att stänga den.
- Raderingsflödet visar samma lagringsfel i kalenderns felområde.
- Ett lyckat sparande rensar föregående view model-fel.
- Regressionstest verifierar att sparande rapporteras som misslyckat, posten ligger kvar, redigeraren får ett felresultat och radering inte tar bort posten när snapshot-skrivning misslyckas.
- Filer: Sources/Data/FamilyCalendarViewModel.swift, Tests/LocalFamilyStoreTests.swift.
- Commits: 1baf1672, 94d12b7d.

**Verifiering**
- Källkod och regressionstest är incheckade. CI-verifiering inväntas.


## 2026-11-22 – UX-förbättringar: översiktsnavigation och svensk kalender

**Ändringar**
- Skapade separat arbetsgren `feature/ux-navigation-shopping` från den aktuella hälsogrenens commit `4489fcbd0c73892f764ab4de152b1ed3ab664833`. Pågående PR #2 lämnades orörd och ommergad.
- Översiktsfliken får nu ett nytt navigations-ID när den trycks. Dashboardens `NavigationStack` återskapas därmed och återgår till startsidan även om Översikt redan är vald och en undersida ligger ovanpå.
- Kalenderns datumformat använder nu explicit svensk locale (`sv_SE`) i stället för att förlita sig på enhetens aktuella språkval.
- Veckodagsrubrikerna i månadsvyn använder svenska tvåbokstavsförkortningar: Må, Ti, On, To, Fr, Lö, Sö.


- Uppdaterade `.github/workflows/ios-build.yml` så att pushar på `feature/ux-navigation-shopping` också kör simulatorns enhetstester/build och unsigned iPhone-build. Detta gör att den separata UX-grenen får samma CI-kvalitetsgrind.

**Berörda filer**
- `Sources/RootView.swift`
- `Sources/FamilyCalendarView.swift`
- `Documentation/DEVELOPMENT_LOG.md`

**Verifiering**
- Källändringarna är incheckade på `feature/ux-navigation-shopping`.
- Inga lokala Xcode-tester kan köras i den tillgängliga miljön.
- CI har ännu inte verifierat dessa commits. Ingen IPA har skapats från denna arbetsgren.
- Navigationen behöver dessutom verifieras visuellt/interaktivt på iPhone när nästa IPA finns.

**Kvarstår**
- Fortsatt UX-arbete med Bring-inspirerad inköpslista. Datamodell, lokal persistens, äldre snapshots och regressionstester ska granskas innan kategorier och övriga listfunktioner implementeras.


## 2026-11-22 – Bring-inspirerad inköpslista: kategorier och handlat-status

**Ändringar**
- Lade till sju inköpskategorier med svenska namn och symboler: Frukt & grönt, Mejeri, Kött & fisk, Skafferi, Frys, Hushåll och Övrigt.
- Kategorin sparas per vara i den befintliga lokala JSON-snapshoten. Äldre varor utan kategorifält avkodas fortsatt och visas under Övrigt.
- Snabbtillägg behålls med ett separat kategorival. Aktiva varor grupperas per kategori.
- Att bocka av en vara raderar den inte längre. Den flyttas till Handlat och kan återställas med ett tryck. Manuell borttagning via svep finns kvar.
- Repository-kontraktet har en kompatibel standardimplementation för kategoriserat tillägg, så alternativa repository-adaptrar som ännu inte stöder kategorier fortsätter att kompilera.

**Berörda filer**
- Sources/Domain/ShoppingModels.swift
- Sources/Data/FamilyRepository.swift
- Sources/Data/LocalFamilyStore.swift
- Sources/Data/FamilyStore.swift
- Sources/Data/ShoppingListViewModel.swift
- Sources/ShoppingListView.swift
- Tests/LocalFamilyStoreTests.swift

**Tester**
- Tillagt regressionstest för avkodning av äldre inköpsvaror utan kategori.
- Tillagt persistensprov för kategori och avbockad status efter omladdning.
- Testerna är incheckade men ännu inte körda. CI-resultat inväntas.

**Begränsningar**
- Kvantitet och anteckning per vara ingår inte i denna iteration.
- Ingen synk mellan flera enheter; listan använder fortsatt lokal lagring.
- Ingen IPA har verifierats från denna arbetsgren.


## 2026-11-23 – CI-fel: svensk locale i kalenderdetaljer

**Fynd**
- GitHub Actions visade att simulatorns testjobb stoppades under kompilering och att iPhone-bygget föll på tre fel i `FamilyCalendarView.swift`: `swedishLocale` användes i `FamilyCalendarItemDetailView`, men egenskapen var privat i en annan vytyp.
- Enhetstesterna hann därför inte köras; teststeget avbröts på grund av kompileringsfelet. Ikonrenderingen och XcodeGen-projektgenereringen passerade.

**Åtgärd**
- Lade till en egen lokal `swedishLocale`-egenskap i `FamilyCalendarItemDetailView`. Det behåller svensk datum- och tidsformatering utan att ändra den andra vytypens åtkomstnivå.

**Berörd fil**
- `Sources/FamilyCalendarView.swift`

**Commit**
- `5a4a17c6fa7f13570e47a2ddb511757128c8280c` på `feature/ux-navigation-shopping`.

**Verifiering**
- Kodändringen är incheckad. Ny CI-körning inväntas.
- Appikonens asset catalog och renderingssteget finns, men visning av ikonen i en installerad iOS-notis är ännu inte verifierad på fysisk enhet.
- Ingen ny IPA är tillgänglig från denna commit ännu.


## 2026-11-23 – CI: iPhone-paketering passerar, regressionstest korrigerat

**Resultat från körning 45128667578**
- Ikonrendering och XcodeGen-projektgenerering passerade.
- Byggsteget för fysisk iPhone passerade och skapade ett unsigned IPA-artifact (run 45128667578, artifact 14797345612).
- Simulatorns testjobb stoppades före testkörning på ett syntaxfel i slutet av `Tests/LocalFamilyStoreTests.swift`: en bokstavlig `\\n` hade råkat hamna efter klassens avslutande klammer.

**Åtgärd**
- Tog bort den felaktiga escape-sekvensen så testfilen avslutas korrekt.
- Fil: `Tests/LocalFamilyStoreTests.swift`.
- Commit: `533e9d376d5a9c26057dd3773dae770be201c5dd`.

**Verifiering / kvarstår**
- En ny CI-körning startas automatiskt av committen. Simulatorns testresultat måste inväntas.
- IPA-artifactet från föregående körning byggdes från commit `344d0cef1180e19bd9ea16e64047e15986d8495d`, alltså före denna testfix. Det distribueras inte som verifierad version.
- Notisikonens utseende behöver fortfarande kontrolleras på fysisk iPhone efter en fullständigt godkänd bygg- och testkörning.


## 2026-11-23 – CI-stabilisering för parallella pushar

**Fynd**
- CI-körning 45137385951 avbröts under installationen av byggverktyg innan ikonrendering, projektgenerering, test eller byggen hann starta.
- Workflow-konfigurationen hade `cancel-in-progress: true`. En efterföljande dokumentationscommit på samma gren kunde därför avbryta den pågående verifieringen.
- Granskning av testfilen visade att testmetoden och testklassen avslutades med två klamrar på samma rad. Det var giltig Swift-syntax, men avslutningen har nu formaterats tydligare.

**Åtgärder**
- Ändrade CI-concurrency till `cancel-in-progress: false` så att en ny push inte avbryter en pågående bygg- och testkörning. Senare körningar köas i stället.
- Formaterade avslutningen av shoppinglistans regressionstest.

**Berörda filer**
- `.github/workflows/ios-build.yml`
- `Tests/LocalFamilyStoreTests.swift`
- `Documentation/DEVELOPMENT_LOG.md`

**Verifiering**
- Ändringarna är incheckade på `feature/ux-navigation-shopping`.
- Ny CI-verifiering inväntas. Inga nya testresultat eller IPA-artifact har ännu verifierats efter ändringarna.
- PR #4 är fortsatt öppen som draft och har inte slagits ihop.

**Kvarstår**
- Bekräfta gröna simulatorstester och unsigned iPhone-build.
- Kontrollera att appikonen finns i den paketerade appen.
- Installera och testa navigering, kalender och inköpslista på fysisk iPhone.


## 2026-11-23 – Fullständig CI-verifiering och IPA-inspektion

**CI-resultat**
- GitHub Actions-körning: [45138536295](https://github.com/72cbbw422f-alt/fam/actions/runs/45138536295).
- Simulatorjobbet passerade: ikonrendering, XcodeGen, Swift package resolution, samtliga 79 enhetstester och simulatorbygget.
- Testresultat: 79 tester, 0 fel.
- iPhone-jobbet passerade: Release-build för `iphoneos`, paketering och uppladdning av unsigned IPA.
- En varning kvarstår i `Tests/LocalFamilyStoreTests.swift:518` om tvetydig `Optional<FamilyRecurrenceFrequency>.none`. Den blockerar inte bygget eller testerna och bör städas separat.

**IPA-inspektion**
- Artifact: `Familjen-unsigned-IPA`, ID `14801676082`.
- Byggd från commit `90cf866028dd93a9dae714f8c0c1d9f4169b2a85`.
- Arkivet innehåller `Payload/Familjen.app`, körbar binär, `Assets.car`, appikonfiler och `Info.plist`.
- Bundle ID: `se.familjen.app`.
- Minimum iOS: `17.0`.
- Plattform: `iPhoneOS`.
- Info.plist deklarerar `AppIcon` som primär appikon. Att ikonen finns i appbundle är verifierat; visuellt utseende i iOS-notiser är inte verifierat på fysisk iPhone.
- IPA är osignerad. Den behöver signeras/installationshanteras av FlareStore eller motsvarande innan enheten kan installera den.

**Berörda filer**
- `Documentation/DEVELOPMENT_LOG.md`

**Kvarstår**
- Installera via FlareStore och kontrollera appstart, navigation, kalender och inköpslista på fysisk iPhone.
- Kontrollera notisikonens utseende på enheten.
- Åtgärda den icke-blockerande Swift-varningen i ett separat litet underhållsarbete.
- PR #4 hålls fortsatt öppen som draft; ingen merge har gjorts.


## 2026-11-23 – Städa Swift-varning efter grön CI

**Fynd**
- Senaste CI-körningen `45159145961` passerade med 79 tester utan fel samt simulator- och iPhone Release-bygge.
- Kompilatorn rapporterade en icke-blockerande varning i `Tests/LocalFamilyStoreTests.swift:518`: `.none` tolkades som `Optional.none` i stället för enumvärdet.

**Åtgärd**
- Kvalificerade värdet med den explicita typen `FamilyRecurrenceFrequency.none` för att undanröja tvetydigheten.

**Berörda filer**
- `Tests/LocalFamilyStoreTests.swift`
- `Documentation/DEVELOPMENT_LOG.md`

**Verifiering**
- Ändringen är incheckad och ny CI-körning startar automatiskt.
- Föregående kodcommit har 79/79 godkända tester och en godkänd unsigned iPhone-build. Denna lilla varningsfix måste också passera CI innan den betraktas som verifierad.

**Kvarstår**
- Installera senaste IPA via FlareStore och testa funktionerna på fysisk iPhone.
- Kontrollera notisikon visuellt på enheten.
- PR #4 lämnas öppen som draft.


## 2026-11-23 – Fullständig CI-verifiering efter varningsfix

**CI-resultat**
- GitHub Actions-körning: [45163360241](https://github.com/72cbbw422f-alt/fam/actions/runs/45163360241).
- Verifierad kodcommit: `821161440687b98eb388e8cedc3d89eda259b8e2` på `feature/ux-navigation-shopping`.
- Simulatorjobbet passerade ikonrendering, XcodeGen, Swift package resolution, enhetstester och simulatorbygge.
- Testresultat: 79 tester, 0 fel. Xcode-loggen avslutades med `TEST SUCCEEDED`.
- iPhone-jobbet passerade Release-build, paketering och uppladdning av osignerad IPA.
- Den tidigare tvetydiga `.none`-varningen i `Tests/LocalFamilyStoreTests.swift` återfinns inte i den nya testloggen efter att värdet kvalificerats som `FamilyRecurrenceFrequency.none`.
- Xcode rapporterar fortfarande en icke-blockerande App Intents-metadata-varning eftersom appen inte har någon `AppIntents.framework`-dependency.

**IPA**
- Artifact: `Familjen-unsigned-IPA`, ID `14814400977`.
- Byggd från verifierad kodcommit `821161440687b98eb388e8cedc3d89eda259b8e2`.
- Storlek: 2 646 272 byte.
- Artifact-länk: [GitHub Actions 45163360241](https://github.com/72cbbw422f-alt/fam/actions/runs/45163360241).
- Artefakten är osignerad och behöver installeras/signeras via FlareStore eller motsvarande. Fysisk iPhone-installation är inte verifierad.

**Berörda filer i denna dokumentationsuppdatering**
- `Documentation/DEVELOPMENT_LOG.md`

**Kvarstår**
- Fysisk iPhone-testning av appstart, översiktsnavigation, svensk kalender och inköpslistans kategorier/Handlat-flöde.
- Verifiera appikonens och notisikonens visuella utseende på enheten.
- PR #4 hålls öppen som draft; ingen merge har gjorts.


## 2026-11-23 – Inköpslista: helradstryck och svenska tidsformat

**Ändringar**
- Hela inköpsvarans rad är nu en tryckyta. Tryck var som helst på raden markerar varan som handlad; ett nytt tryck i Handlat återställer den. Svep för manuell borttagning finns kvar.
- Startsidan använder nu explicit `sv_SE` för klockslag, datum, veckodagar och relativa tidsangivelser. Detta åtgärdar engelska värden som "Tuesday" och "13 seconds ago" när telefonens språkregion inte är svenska.
- Varuförslag har lagts till för en första svensk katalog med vanliga livsmedel och hushållsvaror. Matchning ignorerar skiftläge/diakritiska skillnader, prioriterar prefix och filtrerar bort redan aktiva varor. Val av förslag lägger till varan i föreslagen kategori.
- Regressionstester tillagda för sökträffar, kategori och filtrering av redan tillagda varor.

**Berörda filer**
- `Sources/Domain/ShoppingModels.swift`
- `Sources/Data/ShoppingListViewModel.swift`
- `Sources/ShoppingListView.swift`
- `Sources/DashboardView.swift`
- `Tests/LocalFamilyStoreTests.swift`

**Verifiering**
- Kod incheckad på `feature/ux-navigation-shopping`.
- CI-körning `45167892315` för commit `1bc3edecc2943aa28cac29457678cb524bc8eb6d` startade men är ännu inte avslutad vid dokumentationstillfället. Den täcker varuförslag och svensk datumformatering.
- Helradstryck lades till i efterföljande commit och behöver ingå i nästa gröna CI-körning.
- Fysisk iPhone-testning krävs fortfarande för att kontrollera känslan i interaktionen och datumvisningen.

**Vintrig toppbild**
- En ny vinterbild har genererats som designunderlag. Den har ännu inte lagts in i appens asset catalog eller kopplats till `SeasonalFamilyHero`. Ingen bildväxling i appen ska betraktas som färdig innan asseten är incheckad och CI-byggd.


**Säsongsbanner – vinter**
- Ändrade säsongslogiken så att november också använder vinterscenen, med fortsatt prioritet för advent, Lucia och jul.
- Uppdaterade vinterscenen med snötäckta granar, måne och snöflingor i den befintliga vektorbaserade SwiftUI-illustrationen.
- Den genererade fotorealistiska vinterbilden användes som visuellt inspirationsunderlag men är inte incheckad som bildasset. Bannerbytet är därför en uppdaterad inbyggd illustration, inte ett foto.
- Fil: `Sources/SeasonalFamilyHero.swift`.
- Ändringen inväntar CI-verifiering.


## 2026-11-23 – Säsongsbanner: datumuppdatering och regressionstester

**Ändringar**
- Flyttade datumlogiken till den testbara SeasonalSceneResolver, med explicita gränser för årstider, advent, Lucia och jul.
- Startsidan uppdaterar nu sitt datum när kalenderdagen ändras, vid betydande tidsändring och när appen återgår till aktivt läge.
- Adventsberäkningen är separerad och hanterar datum före första advent som noll tända ljus.
- Säkerställde att advent kan börja redan i november; Lucia har fortsatt företräde den 13 december och julscenen gäller 24 december–6 januari.
- Lade till regressionstester för säsongs-/högtidsgränser och de fyra adventssöndagarna.

**Berörda filer**
- Sources/SeasonalFamilyHero.swift
- Tests/LocalFamilyStoreTests.swift
- Documentation/DEVELOPMENT_LOG.md

**Verifiering**
- Källkod och tester är incheckade på feature/ux-navigation-shopping.
- CI-verifiering inväntas. Inga nya testresultat eller IPA är ännu godkända från dessa ändringar.
- Fotorealistiska säsongsbilder är fortfarande inte integrerade; befintliga SwiftUI-illustrationer används tills riktiga bildassets har lagts in.

**Nästa steg**
- Granska CI-loggarna och korrigera eventuella kompilerings-/testfel.
- Därefter ta fram separata säsongs- och högtidsbilder som riktiga assets, med offline-fallback.
- PR #4 förblir öppen som draft; ingen merge.

- Efter kodgranskning lades UIKit-import till för den explicita UIApplication-tidsändringsnotisen och SeasonalScene deklarerades uttryckligen Equatable för stabila tester.

- Utökade datumtester med flera kalenderår där första advent infaller 1 december (2024) respektive 30 november (2025), och bytte scenassertions till direkt Equatable-jämförelse.


## 2026-11-24 – regressionstester för inköpslistans autocomplete

**Granskning**
- Bring-liknande förslag finns redan i `ShoppingItemSuggestion`: minst två tecken, svensk case-/diakritikokänslig matchning, prefixprioritering, exkludering av redan listade varor och högst sex förslag.
- Hela inköpsraden är redan en knapp som växlar mellan aktiv och handlad; handlade varor visas separat under **Handlat**.
- Dashboardens `SeasonalFamilyHero` är en lokalt renderad säsongsillustration som växlar automatiskt; november använder vinter/advent-logik enligt datum.

**Ändrat**
- Lade till `Tests/ShoppingItemSuggestionTests.swift` med regressionstäckning för minsta söklängd, svensk accent-/skiftlägesmatchning, prefixsortering, dubblettexkludering, resultatgräns och kategorimappning.
- Förfinade testerna för att använda verkliga svenska katalogposter, bland annat `Crème fraiche`.
- Commits: `674c5c5b1d477d29275c05044cc6ef717020d662` (första testfilen), `8db0b213addc057cf5fae2d0d29cb91ba8a7f824` (slutlig testversion).

**Verifiering**
- Testerna är incheckade på `feature/ux-navigation-shopping`.
- Ingen workflow-run har ännu rapporterats för commit `8db0b213addc057cf5fae2d0d29cb91ba8a7f824`; testresultat och byggstatus är därför ej verifierade.
- Nästa steg är att invänta/utlösa CI och granska resultatet innan funktionen markeras verifierad.
- Fysisk iPhone-testning av autocomplete, radtryck och säsongsillustration återstår.


## 2026-11-24 – korrigera CI-kompileringsfel i dashboardens datumformat

**CI-fynd**
- Workflow run `45441598539` på commit `3f611236699e4ae6983f54a5a03306bbd15533d4` misslyckades i unsigned iPhone-bygget. Simulatorjobbet avbröts innan det kunde ge testresultat.
- Kompilatorfelet var i `Sources/DashboardView.swift`: `Date.FormatStyle.Symbol.Month` saknar medlemmen `.long` i uttrycket `month(.long)`.
- Det här var ett befintligt kompileringsfel i den aktiva utvecklingsgrenen, inte ett fel i autocomplete-testernas logik.

**Åtgärd**
- Bytte till det giltiga formatalternativet `.month(.wide)`, vilket behåller avsikten att visa månadens fullständiga namn.
- Fil: `Sources/DashboardView.swift`.
- Commit: `130841df113291459fc8b8390a6a7df01eb531c5`.

**Verifiering**
- Korrigeringen är incheckad. Ny CI-körning för denna commit inväntas; bygget och de sex nya autocomplete-testerna är ännu inte verifierade.


## 2026-11-25 – inköpslista: hopfällbar handlat-sektion och större varukatalog

**Produktbeslut**
- Handlade varor visas i en hopfällbar sektion med antal; sektionen är stängd som standard.
- Varor kan återställas genom att trycka på dem när sektionen öppnas.
- Inköpslistans meny erbjuder både `Rensa handlade` och `Rensa hela listan`; båda kräver bekräftelse.
- Rensning av hela listan tar bort både aktiva och handlade varor. Ingen automatisk tidsbaserad rensning införs.

**Varukatalog**
- Utökade den lokala svenska katalogen från 47 till 342 förslag, fördelade på frukt & grönt, mejeri, kött & fisk, skafferi, frys och hushåll.
- Katalogen kontrollerades för unika sök-ID:n; inga dubbletter hittades.
- Behöll befintlig svensk tecken-/diakritikokänslig sökning, dubblettfiltrering och högst sex relevanta förslag åt gången.

**Teknik och test**
- Lade till repository-operationer för att rensa handlade respektive samtliga inköpsvaror.
- Lokal lagring återställer föregående lista i minnet om skrivningen misslyckas.
- Lade till regressionstester för rensning, persistens, rollback vid skrivfel och katalogens storlek/unikhet.
- Berörda filer: `Sources/Domain/ShoppingModels.swift`, `Sources/Data/FamilyRepository.swift`, `Sources/Data/LocalFamilyStore.swift`, `Sources/Data/ShoppingListViewModel.swift`, `Sources/ShoppingListView.swift`, `Tests/LocalFamilyStoreTests.swift`.

**GitHub**
- Gren: `feature/ux-navigation-shopping`.
- Bas-commit vid arbetets start: `479ddbb5171d1bea14c3a58fe02b44bc08fe4aa9`.
- Senaste kodcommit för denna ändring: `95f9784b55749919a7f052a2c13869ab81825c17`.
- Ingen merge till huvudgren genomförd.

**Verifiering**
- CI-tester och simulator-/iPhone-bygge ska köras på slutlig branch-head innan funktionerna betraktas som verifierade.
- Fysisk iPhone-kontroll återstår.


## 2026-11-25 – inköpslista: godis, snacks, dryck, glass och fika

**Varukatalog**
- Utökade den svenska katalogen från 342 till 723 unika förslag.
- Nya kategorier: Godis, Chips & snacks, Dryck, Glass samt Fika & sötsaker.
- Lade till svenska vardagsprodukter och välkända produkt-/märkesvarianter, inklusive choklad, lösgodis, chips, dipp, läsk, mineralvatten, juice, saft, energidryck, glasspinnar, glasspaket, bullar, kakor och tårtor.
- Kategorierna är separata i både förslagsrader och kategoriindelningen i inköpslistan.
- Befintliga kategorier och gamla varor utan sparad kategori behålls kompatibla.

**Kvalitet**
- Kontrollerade att katalogen inte innehåller dubbla normaliserade titlar: inga dubbletter hittades.
- Lade till regressionstester för att verifiera att nya kategorier och representativa varor finns i katalogen.
- Behöll befintlig sökordning, svensk diakritikhantering, filtrering av redan tillagda varor och sex synliga förslag.

**Filer**
- `Sources/Domain/ShoppingModels.swift`
- `Tests/LocalFamilyStoreTests.swift`
- `Documentation/DEVELOPMENT_LOG.md`

**GitHub**
- Gren: `feature/ux-navigation-shopping`.
- Senaste kod-/testcommit: `b82d85a73debb7a9d10628c8713aa7b71ccfc705`.
- Ingen merge till huvudgren genomförd.

**Verifiering**
- CI ska verifiera kompilering och regressionstester innan katalogutökningen betraktas som färdig.
- Ingen IPA byggd för denna ändring ännu.

 
## 2026-11-25 – inköpslista: aliasbaserad sökning

**Ändringar**
- Lade till valfria sökalias per katalogvara. Alias påverkar sökträffar men skapar inte separata produkter eller dubbletter i listan.
- Normaliserar sökord genom svensk case-/diakritikhantering och skiljeteckensnormalisering, så exempelvis ”Coca Cola”, ”Coca-Cola” och ”coke” kan hitta samma kanoniska produkt.
- Prioriterar titelprefix, därefter aliasprefix och sedan delträffar. Behåller gränsen på sex förslag.
- Lade till alias för Coca-Cola-varianter som första konkreta aliasgrupp.

**Berörda filer**
- Sources/Domain/ShoppingModels.swift
- Tests/ShoppingItemSuggestionTests.swift
- Documentation/DEVELOPMENT_LOG.md

**Tester**
- Regressionstester tillagda för alias, skiljetecken, skiftläge, prioritering och filtrering när kanonisk vara redan finns.
- Testerna är ännu inte körda; CI-verifiering inväntas.

**GitHub**
- Arbetsgren: feature/shopping-search-aliases.
- Baserad på feature/ux-navigation-shopping vid commit 47c228a49fe82448ffb1f8ef1b2f860b748a7469.
- Ingen merge genomförd.


## 2026-11-25 – CI-trigger för aliasgrenen

**Fynd**
- Granskning av `.github/workflows/ios-build.yml` visade att workflow endast lyssnade på push till `main`, `local-first-beta`, `feature/health-foundation` och `feature/ux-navigation-shopping`.
- `feature/shopping-search-aliases` saknades i listan. Därför startades ingen GitHub Actions-körning för aliascommitten; tom CI-status var ett konfigurations-/triggerproblem, inte ett godkänt testresultat.

**Åtgärd**
- Lade till `feature/shopping-search-aliases` i workflowets push-brancher.
- Fil: `.github/workflows/ios-build.yml`.
- Commit: `9903ca7008290a657860b119ec04b9f5bcc3376c`.

**Verifiering**
- Workflow-filen är uppdaterad och incheckad på aliasgrenen.
- Vid första kontrollen efter committen hade GitHub ännu inte exponerat någon workflow-run eller statuskontroll för SHA:n. Test och bygg är därför fortfarande ej verifierade.
- Nästa kontroll: bekräfta att simulatorjobb, enhetstester och unsigned iPhone-build faktiskt startar och slutförs för aktuell branch-head.
- Ingen merge och ingen IPA-distribution har genomförts.


## 2026-11-25 – inköpslista: favoritvaror

**Ändringar**
- Införde en lokal, beständig lista över favoritvaror i inköpskatalogen.
- Favoriter kan markeras direkt i sökförslagen med stjärnikon.
- En separat sektion **Favoriter** visar sparade katalogvaror och låter användaren lägga till dem i inköpslistan med ett tryck.
- Favoriter kan tas bort från sektionen och sorteras alfabetiskt.
- Favoritlistan sparas i samma lokala snapshot som övriga familjedata. Det nya snapshotfältet är valfritt vid avkodning för bakåtkompatibilitet med äldre installationer.
- Dubbletter förhindras med skiftlägesokänslig jämförelse. Skrivfel vid persistens återställer föregående favoritlista.

**Berörda filer**
- `Sources/Data/FamilyRepository.swift`
- `Sources/Data/LocalFamilyStore.swift`
- `Sources/Data/ShoppingListViewModel.swift`
- `Sources/ShoppingListView.swift`
- `Tests/LocalFamilyStoreTests.swift`
- `.github/workflows/ios-build.yml`

**Tester**
- Tillagt persistens-/reload-test som även kontrollerar dubblettskydd och borttagning.
- Testet är incheckat men ännu inte kört. CI-resultat inväntas.
- Fysisk iPhone-testning av stjärnknappar och favoritsektionen återstår.

**GitHub**
- Gren: `feature/shopping-favorites`, baserad på `feature/shopping-search-aliases`.
- CI-triggern utökad till den nya grenen.
- Ingen merge genomförd.


### 2026-11-25 – korrigera ett för strikt söktest

**Fynd**
- CI på commit `e6a42f2d745311d6f9d19c964d62da55c078e398` visade 1 fel av 97 tester: `ShoppingItemSuggestionTests.testExistingItemsAreExcludedWithoutCaseOrDiacriticSensitivity`.
- Felet låg i testets förväntan att både `Mellanmjölk` och `Lättmjölk` alltid skulle synas i samma breda sökning. Sökfunktionen har avsiktligt en sexresultatsgräns och prioriterar prefixträffar; därför var förväntan inte stabil när katalogen växte.

**Åtgärd**
- Behöll kontrollen att befintlig vara `MJÖLK` exkluderas utan skiftlägeskänslighet.
- Verifierar nu suffixvarorna med separata, fokuserade sökningar (`mellan` respektive `lätt`) i stället för att anta att båda ryms i samma begränsade resultatlista.
- Fil: `Tests/ShoppingItemSuggestionTests.swift`.
- Commit: `eefe4903d2a50610ceea194431496b19076777d1`.

**Verifiering**
- Ny CI-körning krävs på den här committen. Ingen test- eller simulatorbyggstatus markeras som godkänd ännu.
- Unsigned iPhone-bygget och IPA-paketeringen lyckades i föregående körning, men det ersätter inte simulatorns testsvit.

## 2026-11-25 – kvalitetssäkring av favoritvaror

**Granskning och ändring**
- Granskning av favoritlagringen visade att repository-metoden kunde anropas innan en familj hade skapats. UI-flödet exponerar normalt inte detta, men lagringslagret ska själv upprätthålla invarianten.
- Begränsade därför favoritändringar till ett initierat familjeutrymme. Ogiltiga anrop före familjeuppläggning lämnar favoritlistan orörd.
- Lade till regressionstest som provar anrop före familjeskapande och verifierar att favorit kan sparas efteråt.

**Berörda filer**
- `Sources/Data/LocalFamilyStore.swift`
- `Tests/LocalFamilyStoreTests.swift`
- `.github/workflows/ios-build.yml`

**Verifiering**
- Nytt regressionstest är incheckat; CI för denna arbetsgren inväntas.
- Senaste verifierade bas är PR #7, commit `14a4475c6f5fec20b46ee5db97496ee2de8252b0`, där simulatorns testjobb och osignerade iPhone-bygget passerade.
- Fysisk iPhone-testning återstår.

**GitHub**
- Arbetsgren: `feature/shopping-recurring-items`, skapad från `feature/shopping-favorites`.
- PR #7 lämnas öppen som Draft. Ingen merge genomförd.


## 2026-11-25 – avstämning av kalenderns översikt och aktivitetsdetaljer

**Granskning**
- Roadmapens kvarstående punkter för månadsöversikt, aktivitetsdetaljer och kontextmeny jämfördes med den aktuella implementationen.
- Funktionerna finns redan i `FamilyCalendarView.swift`: månadsrutnät med svenska veckonummer och aktivitetsmarkeringar, separat detaljvy vid tryck samt kontextmeny med Redigera/Radera och svep för radering.
- Detaljvyn visar datum, tid, berörda personer, ansvarig, plats, anteckningar, påminnelser och återkomst. Kartlänk visas när koordinater finns.

**Dokumentation**
- Markerade dessa tre roadmap-punkter som implementerade och förtydligade att fysisk iPhone-verifiering återstår.
- Berörd fil: `Documentation/ROADMAP.md`.
- Ingen produktkod ändrades i denna avstämning. Workflowen `.github/workflows/ios-build.yml` uppdaterades så att den nya grenen omfattas av push-CI.

**Verifiering och begränsningar**
- Kodgranskning av `Sources/FamilyCalendarView.swift` genomförd.
- CI körs på grenen efter att push-triggern lagts till; verifiering av den slutliga commiten inväntas.
- Interaktionerna är inte fysiskt verifierade på iPhone i denna arbetsinsats; särskilt långtryck/context menu, listscroll och månadsväljaren behöver kontrolleras på enheten.
- Arbetsgren: `feature/calendar-event-details`.


## 2026-12-01 – integrationstest för redigering av en återkommande förekomst

**Ändring**
- Lade till ett ViewModel-nära regressionstest som går igenom det faktiska flödet för att redigera ett enskilt veckotillfälle.
- Testet verifierar att originalseriens ankardatum och veckofrekvens bevaras, att en förekomstoverride lagras med den nya tiden och påminnelseinställningen samt att nästa ordinarie veckotillfälle fortfarande projiceras.
- Berörd fil: `Tests/CalendarRecurrenceProjectionTests.swift`.
- Kodcommit med de två nya flödestesterna och interpoleringskorrigeringen: `5b8ea3965ec7b1a9d85d6bb9e8b26a040d6e0809`.
- Den tillfälliga ändringen av Actions push-triggern återställdes eftersom Actions är avstängt; grenen innehåller nu endast relevanta test- och dokumentationsändringar.

**Verifiering**
- Testet är incheckat men inte kört. GitHub Actions är avstängt för det privata repot enligt projektbeslutet.
- Ingen simulatorbyggning eller fysisk iPhone-testning har genomförts i denna arbetsinsats.
- Kodgranskning har bekräftat att testet använder befintliga publika modell-/repositorymetoder och den befintliga projektionsfunktionen.

**Nästa steg**
- Lade även till test för en månadsvis förekomst som flyttas till ett tidigare datum: den flyttade förekomsten visas före sitt nya datum, försvinner efter att datumet passerat och den ordinarie månadsserien fortsätter därefter.
- Vid månadsskiftet görs samlad bygg- och testverifiering.

## 2026-12-01 – regressionstester för omplanering av lokala påminnelser

**Granskning**
- Granskade Sources/LocalReminderScheduler.swift tillsammans med kalenderns förekomstoverride- och undantagsflöden.
- Schemaläggaren bygger identifieraren av serie-/aktivitets-ID, förekomstens starttid och påminnelseoffset. En flyttad förekomst får därmed ett nytt notis-ID.
- Schemaläggaren lägger in önskade notiser innan den rensar gamla Familjen-notiser. Om ett tillägg misslyckas behålls gamla notiser för att undvika att tappa påminnelser.
- Kandidatgenereringen deduplicerar offsets och ignorerar negativa offsets. Endast nästa projicerade förekomst per serie schemaläggs; det är nuvarande avsiktliga kapacitetsmodell, inte en fullständig långtidskö för alla framtida upprepningar.

**Ändrat**
- Lade till tester för att en flyttad förekomst får nytt identifierar-ID och att det gamla ID:t blir inaktuellt.
- Lade till test för ändrade påminnelseoffsets: borttagna offsets ska rensas, medan kvarvarande påminnelser och andra appars notiser ska skyddas.
- Lade till test för att dubbla och negativa offsets inte skapar dubbla eller ogiltiga kandidater.
- Berörd fil: Tests/LocalReminderSchedulerTests.swift.
- Testcommit: bbdd3c675ed0819355c7a55165271154e30a5b53.

**Verifiering**
- Källkod och testflöde är granskade mot schemaläggarens faktiska identifierar- och avstädningslogik.
- Testerna är incheckade men inte körda. GitHub Actions är avstängt och ingen lokal Xcode-miljö finns tillgänglig i denna arbetsinsats.
- Ingen fysisk iPhone-testning av faktisk notisleverans har genomförts.
- Vid den samlade bygg-/testomgången i slutet av december ska hela testsviten köras, följt av enhetskontroll av flyttad, ändrad, överhoppad och raderad kalenderförekomst.
## 2026-12-01 – radering av återkommande kalender-serier

**Granskning**
- LocalFamilyStore.deleteItem tar bort själva serien, samtliga undantag och samtliga förekomstöverskrivningar med samma serie-ID.
- Om snapshot-skrivningen misslyckas återställs serier, undantag, overrides och länkade hälsoärenden i minnet. Kalenderns ViewModel laddar sedan om från store och exponerar persistenceError.
- FamilyCalendarView observerar ändringar i sourceItems, skippedOccurrences och occurrenceOverrides och begär då en ny lokal påminnelsesynkronisering. Schemaläggaren tar bort inaktuella Familjen-notiser efter att önskade notiser har lagts till.

**Ändrat**
- Lade till persistensprov som tar bort en serie med både ett överhoppat tillfälle och en ändrad förekomst och verifierar att all metadata försvinner även efter omladdning.
- Lade till felprov som blockerar snapshot-skrivningen och verifierar att serie, undantag och override återställs.
- Berörd fil: Tests/OccurrenceOverrideTests.swift.
- Testcommit: d5e9e80ac792d978b7941821282d18433246f9c2.

**Verifiering**
- Granskning av lagringsoperation, rollback och SwiftUI-observation genomförd.
- Testerna är incheckade men inte körda. GitHub Actions är avstängt; ingen lokal Xcode-byggmiljö finns tillgänglig.
- Fysisk iPhone-verifiering av att redan levererade notiser tas bort och att väntande notiser uppdateras återstår.
## 2026-12-01 – tidszon och sommartid i återkommande kalenderhändelser

**Granskning**
- Recurrence-projektionen använde tidigare Calendar.current implicit genom TimeZone.current. Det gjorde tidszonsberoendet svårt att isolera i tester.
- Veckofrekvensen beräknas genom kalenderdagar, inte genom ett fast intervall på 7 × 24 timmar. Det är rätt grund för att behålla lokal klocktid när UTC-offset ändras, men behöver regressionstester kring svenska DST-datum.

**Ändrat**
- Gjorde tidszonen explicit injicerbar i DashboardViewModel.project med standardvärdet .current. Befintliga anrop behåller därmed nuvarande beteende.
- Lade till deterministiska tester med Europe/Stockholm för veckovis återkomst över vårens CET→CEST-övergång och höstens CEST→CET-övergång. Båda ska behålla lokal tid 09:15 trots att UTC-offset ändras.
- Berörda filer: Sources/Data/DashboardViewModel.swift och Tests/CalendarRecurrenceProjectionTests.swift.
- Senaste kod-/testcommit: c0cc8da9a3d4c9a946a119d78f40f69f5033115b (tidszonsparameter i föregående commit b032c2c9ef620761296896b90691422f8d0b294d).

**Verifiering**
- Testfallen är incheckade men inte körda. GitHub Actions är avstängt och ingen lokal Xcode-miljö finns tillgänglig.
- Ingen fysisk enhetskontroll av kalenderhändelser eller notisleverans över sommartidsbytet har genomförts.
- Samlad bygg-/testomgång vid månadsskiftet ska inkludera dessa två DST-regressioner.

## 2026-12-07 – påminnelser över sommartidsbyte

**Granskning**
- Kalendereditorn erbjuder uttryckligen "En vecka före" och "En dag före" tillsammans med tim- och minutbaserade alternativ.
- Påminnelseschemaläggaren räknade tidigare samtliga alternativ som fasta sekunder. Det kan flytta en dag-/veckopåminnelse en timme på lokal klocka när Sverige byter mellan CET och CEST.

**Ändrat**
- Dagbaserade val (7 dagar och 1 dag) beräknas nu med kalenderaritmetik och behåller därmed händelsens lokala klockslag över DST.
- Timme, 15 minuter och övriga offsetvärden behåller elapsed-time-semantik och räknas fortsatt som faktiska sekunder.
- Lade till tre regressionstester: vårövergång, höstövergång samt att tim-/minutpåminnelser fortfarande är fasta tidsintervall.
- Berörda filer: Sources/LocalReminderScheduler.swift och Tests/LocalReminderSchedulerTests.swift.
- Senaste commit för påminnelseändringen: e9314443c2a2fa85d2ee5d54b842b449966dbb5f.

**Verifiering**
- Koden och testfallen är incheckade men inte körda.
- Ingen byggning eller IPA har gjorts. Byggning pausas tills användaren har Apple Developer-konto.
- GitHub Actions är avstängt; faktisk testkörning återstår till senare samlad verifiering.

## 2026-12-07 – födelsedagsålder och skottdagsdatum

**Granskning**
- Födelsedagsvyn beräknade ålder direkt i SwiftUI-vyn genom att subtrahera födelseåret från det projicerade födelseårets kalenderår.
- Den befintliga återkomstprojektionen klämmer 29 februari till 28 februari under icke-skottår och återgår till 29 februari under skottår. Åldersvisningen ska följa just den projicerade födelsedagsförekomsten.

**Ändrat**
- Flyttade åldersberäkningen till den fristående BirthdayDateLogic.age-funktionen i Sources/FamilyBirthdaysView.swift.
- Födelsedagsvyn använder nu samma logik och skickar in en uttrycklig gregoriansk kalender med enhetens tidszon.
- Lade till regressionstest för 29 februari 2008: ålder 17 vid den projicerade födelsedagen 2025-02-28, ålder 20 vid 2028-02-29 samt ingen ålder före födelseåret.
- Berörda filer: Sources/FamilyBirthdaysView.swift och Tests/CalendarRecurrenceProjectionTests.swift.
- Senaste commit: c9f9f891d4a2bd9f839c0cd50af3f61c06b8663a.

**Verifiering**
- Ändring och test är incheckade men inte körda.
- Ingen byggning, simulator eller IPA har körts/skapat. Detta är pausat tills Apple Developer-kontot finns.
## 2026-12-07 – integritet mellan födelsedagar och presentidéer

**Granskning**
- Presentidéer lagras separat men refererar till en födelsedag via birthdayItemID.
- LocalFamilyStore.deleteItem tog bort kalenderposten men rensade inte presentidéer som pekade på en borttagen födelsedag. De blev därmed kvar i lagringen utan en nåbar födelsedagsvy.

**Ändrat**
- När en födelsedag tas bort rensas dess kopplade presentidéer i samma lokala lagringsoperation.
- Om snapshot-skrivningen misslyckas återställs även presentidéerna tillsammans med kalenderposter, återkomstundantag, överskrivningar och hälsohistorik.
- Lade till test som tar bort födelsedag, kontrollerar att tillhörande presentidéer försvinner och verifierar resultatet efter omladdning.
- Berörda filer: Sources/Data/LocalFamilyStore.swift och Tests/LocalFamilyStoreTests.swift.
- Senaste commit: 6842c12c1425b03e0188482e346c6a788eb83f66.

**Verifiering**
- Kod och regressionstest incheckade men inte körda.
- Ingen byggning eller IPA har gjorts; byggning inväntar Apple Developer-konto.

## 2026-12-07 – familjemedlem och kopplade presentdata

**Granskning**
- Radering av en familjeprofil rensade kalenderhändelsernas person- och ansvarskopplingar, men lämnade presentidéer kopplade till den borttagna profilen.
- Julklappar kunde också behålla en ansvarig medlemsreferens som inte längre gick att slå upp.

**Ändrat**
- Vid borttagning rensas presentidéer som ägs av den borttagna familjemedlemmen.
- Julklappar och mottagaruppgifter bevaras, men ansvarig medlemskoppling nollställs om personen tas bort.
- Rensningen ingår i samma snapshot-skrivning som profil- och kalenderändringen.
- Vid skrivfel återställs profiler, kalenderposter, presentidéer och julklappar tillsammans.
- Regressionstest kontrollerar även att resultatet finns kvar efter omladdning.

**Verifiering**
- Kod och regressionstest incheckade men inte körda.
- Ingen byggning, simulator eller IPA har körts/skapat. Detta är pausat tills Apple Developer-kontot finns.


## 2026-12-07 – transaktionssäker inköpslista

**Granskning**
- Radering och tömning av inköpslistan återställde redan minnesläget om snapshot-skrivningen misslyckades.
- Lägg till vara och ändra avbockningsstatus saknade motsvarande rollback och kunde därför visa en ändring som inte hade sparats.

**Ändrat**
- Lägg till vara och ändra avbockningsstatus återställer nu föregående inköpslista om den atomära snapshot-skrivningen misslyckas.
- Regressionstester simulerar skrivfel och kontrollerar att både minnesläget och den blockerande filen förblir oförändrade.

**Verifiering**
- Kod och regressionstester incheckade men inte körda.
- Ingen byggning, simulator eller IPA har körts/skapat. Detta är pausat tills Apple Developer-kontot finns.


## 2026-12-07 – integritet för hälsodata vid borttagning av familjemedlem

**Granskning**
- En borttagen familjemedlem kunde lämna kvar vårdposter, recept, uthämtningshistorik, profilinformation och påminnelser i den lokala snapshot-filen.
- Kalenderposter som skapats från personens vårdbesök kunde också ligga kvar utan ägare.

**Ändrat**
- Borttagning rensar nu all hälsodata som ägs av profilen, inklusive genererade och egna hälsopåminnelser.
- Kalenderposter som är direkt länkade till personens vårdposter tas bort tillsammans med sina återkomstundantag och förekomstöverskrivningar.
- Övriga familjemedlemmars vårdposter och kalenderhistorik bevaras.
- Presentidéer rensas och julklappar bevaras med ansvarig koppling nollställd, i samma lagringsoperation.
- Om snapshot-skrivningen misslyckas återställs samtliga berörda samlingar i minnet.
- Två regressionstester täcker lyckad rensning efter omladdning samt rollback vid lagringsfel.

**Verifiering**
- Kod och regressionstester incheckade men inte körda.
- Ingen byggning, simulator eller IPA har körts/skapat. Detta är pausat tills Apple Developer-kontot finns.


## 2026-12-07 – transaktionssäker familjeprofilhantering

**Granskning**
- Skapande och namnbyte av familj samt tillägg av familjeprofiler ändrade minnesläget även när snapshot-skrivningen misslyckades.
- Det kunde visa en familj eller profil som inte fanns beständigt sparad.

**Ändrat**
- Familjeskapande återställer hela tidigare lokala tillståndet om skrivningen misslyckas.
- Familjenamn återställs vid skrivfel.
- Tillägg av barn och övriga familjemedlemmar återställer medlemslistan vid skrivfel.
- Tre regressionstester täcker misslyckad familjeinitialisering, namnbyte och profilskapande.

**Verifiering**
- Kod och regressionstester incheckade men inte körda.
- Ingen byggning, simulator eller IPA har körts/skapat. Detta är pausat tills Apple Developer-kontot finns.


## 2026-12-07 – rollback för presentlistor och meddelanden

**Granskning**
- Skapande av presentidéer, julklappar och meddelanden samt ändring av konversationsläst status saknade återställning om snapshot-skrivningen misslyckades.
- Det kunde visa lokala ändringar som inte hade sparats på disk.

**Ändrat**
- Presentidéer, julklappar och meddelanden återställs nu vid skrivfel.
- Ändring av läst status i en konversation återställs om skrivningen misslyckas.
- Markering av en notis som läst återställer nu även den enskilda notisens tidigare tillstånd vid skrivfel.
- Två regressionstester täcker rollback för presentdata och meddelanden.

**Verifiering**
- Kod och regressionstester incheckade men inte körda.
- Ingen byggning, simulator eller IPA har körts/skapat. Detta är pausat tills Apple Developer-kontot finns.


## 2026-12-07 – validering av kalenderundantag

**Granskning**
- Lagringsgränsen för enskilda återkommande kalenderhändelser litade på att anroparen skickade rätt serie-ID, familje-ID och koordinater.
- En felaktig eller manipulerad payload kunde skapa en override som inte hörde till den återkommande serien eller innehöll ogiltig platsdata.

**Ändrat**
- En override måste nu tillhöra en befintlig återkommande serie, använda samma händelse-ID och familje-ID samt peka på ett faktiskt förekomstdatum i serien.
- Datum före seriens ankare och fristående datum som inte matchar återkomstmönstret avvisas.
- Override-händelsen får inte själv vara återkommande.
- Rubrik, datum och koordinater valideras innan någon lagringsändring görs.
- Deltagare och ansvarig person filtreras mot aktuella familjemedlemmar.
- Påminnelseintervall dedupliceras och negativa värden tas bort.
- Regressionstester täcker identitetsavvikelse, ogiltiga koordinater och datum utanför återkomstmönstret.

**Verifiering**
- Kod och regressionstest incheckade men inte körda.
- Ingen byggning, simulator eller IPA har körts/skapat. Detta är pausat tills Apple Developer-kontot finns.


## 2026-12-07 – uppdatera lokala påminnelser vid återkomst till appen

**Granskning**
- Kalenderns återkommande aktiviteter projiceras till nästa förekomst när påminnelser schemaläggs.
- Appens första laddning schemalade påminnelser, men en återkomst från bakgrunden körde inte samma uppdatering igen. Nästa återkommande förekomst kunde därför bli oschemalagd efter att föregående påminnelse passerat.

**Ändrat**
- Appen kontrollerar nu scenläget och schemalägger om lokala kalender- och hälsopåminnelser när appen blir aktiv.
- Första-startens behörighetsflöde återanvänder samma schemaläggningsmetod.
- Avstängda lokala påminnelser lämnas orörda.

**Verifiering**
- Kod incheckad men inte byggd eller körd.
- Kontroll på fysisk iPhone krävs för att verifiera återkomst från bakgrunden och leverans av nästa återkommande påminnelse.


## 2026-12-07 – städning av hälsopåminnelser och kalenderundantag

**Granskning**
- När ett vårdbesök raderades från Hälsa togs den länkade kalenderposten bort, men eventuella undantag och förekomstöverskrivningar för en återkommande serie kunde bli kvar i snapshoten.
- När en kalenderpost för ett vårdbesök raderades behölls hälsoposten som avbokad historik, men dess postbundna påminnelse kunde fortsätta vara schemalagd.

**Ändrat**
- Radering av en hälsopost tar nu bort dess länkade kalenderpost, serieundantag och förekomstöverskrivningar i samma transaktion.
- Om lagringen misslyckas återställs även dessa samlingar.
- Radering av en kalenderpost avbokar fortsatt den länkade hälsoposten och bevarar historiken, men tar bort påminnelser som hör till det avbokade besöket.
- Rollback omfattar även hälsopåminnelser.

**Regressionstester**
- Täcker radering av hälsopost med kopplad återkommande kalenderdata och kontroll efter omladdning.
- Täcker att avbokad kalenderpost behåller historiken men inte en aktiv påminnelse.

**Verifiering**
- Kod och tester incheckade men inte körda.
- Ingen byggning, simulator eller IPA har körts. Detta är fortsatt pausat tills Apple Developer-kontot finns.


## 2026-12-07 – meddelanden uppdaterar lässtatus i öppet samtal

**Granskning**
- Samtalsvyn markerade meddelanden som lästa när den öppnades.
- Om ett nytt meddelande tillkom medan samtalet redan var öppet kördes inte läsmarkeringen igen förrän användaren lämnade och öppnade samtalet på nytt.

**Ändrat**
- Samtalsvyn markerar nu om den aktuella konversationen som läst när meddelandeantalet ändras.
- Uppdateringen är avgränsad till den öppna konversationen; privata och familjegemensamma samtal påverkar inte varandras lässtatus.

**Regressionstest**
- Verifierar att läsmarkering för familjechatten inte ändrar lässtatus för ett privat samtal, även efter omladdning av lokal lagring.

**Verifiering**
- Kod och regressionstest incheckade men inte körda.
- Meddelanden är fortsatt lokal testfunktion tills CloudKit-delning finns på plats.


## 2026-12-07 – familjeisolering för inköpslistan

**Granskning**
- Inköpslistans vy hämtade tidigare samtliga sparade poster utan att kontrollera att varje posts listID motsvarade den aktiva familjen.
- Ändrings- och rensningsoperationerna saknade samma avgränsning. En kvarliggande eller felaktigt importerad post från en annan lista kunde därför visas eller påverkas.

**Ändrat**
- Inköpsvyn filtrerar nu poster mot den aktiva familjens ID.
- Avbockning och individuell radering kräver att posten tillhör den aktiva familjens lista.
- Rensning av färdiga poster och hela listan påverkar endast poster med aktivt listID.
- Tomma rensningsoperationer gör ingen onödig snapshot-skrivning.
- Lade till regressionstest som manipulerar en sparad posts listID och verifierar att den varken visas eller kan ändras/raderas via den aktiva listan.

**Verifiering**
- Kod och regressionstest är incheckade men inte körda.
- Ingen byggning, simulator eller IPA har körts. GitHub Actions är fortsatt avstängt.


## 2026-12-07 – koppling mellan födelsedag och presentidé

**Granskning**
- Presentidéer validerade att både familjemedlemmen och födelsedagsposten fanns, men kontrollerade inte att födelsedagen faktiskt tillhörde den angivna personen.
- Uppdatering av en befintlig presentidé litade dessutom på inkommande modellvärden för medlems- och födelsedagskopplingen i stället för att låsa dessa till den ursprungliga posten.

**Ändrat**
- En presentidé kan bara skapas för en familjemedlem som är kopplad till den valda födelsedagsposten.
- Uppdatering kräver att presentidé-ID, medlems-ID och födelsedags-ID matchar den befintliga posten.
- Den befintliga kopplingen måste fortfarande vara giltig mot aktuell familjemedlem och födelsedag.
- Lade till regressionstest för att avvisa en presentidé för fel person och förhindra att en befintlig idé flyttas till en annan familjemedlem.

**Verifiering**
- Kod och regressionstest är incheckade men inte körda.
- Ingen byggning, simulator eller IPA har körts. GitHub Actions är fortsatt avstängt.

## 2026-12-07 – synkronisera presentidéer när födelsedagar ändras

**Granskning**
- Presentidéer är kopplade till både födelsedagspost och familjemedlem.
- När en befintlig födelsedag ändrade deltagare kunde idéer för den tidigare personen ligga kvar trots att personen inte längre var kopplad till födelsedagen.
- Om en födelsedag ändrades till en vanlig aktivitet kunde dess presentidéer också bli kvar utan giltig födelsedagskoppling.

**Ändrat**
- När en födelsedag får ändrad medlemslista rensas endast presentidéer för personer som tagits bort från posten. Idéer för kvarvarande deltagare bevaras.
- När posten ändras från födelsedag till annan aktivitet rensas samtliga presentidéer som hör till den.
- Rensningen sker i samma snapshot-transaktion som kalenderändringen och återställs vid skrivfel.
- Lade till regressionstester för ändrad ägare/deltagarlista samt konvertering till vanlig aktivitet.

**Verifiering**
- Kod och regressionstester är incheckade men inte körda.
- Ingen byggning, simulator eller IPA har körts. GitHub Actions är fortsatt avstängt.

## 2026-12-07 – säker radering från aktuell kalenderpost

**Granskning**
- Kalenderns raderingsmetod tog emot en modellkopia från vyn och använde dess aktivitetstyp för att avgöra vilken kopplad data som skulle rensas.
- En inaktuell vy-kopia kunde därför ha en annan aktivitetstyp än den sparade posten. Om en födelsedag exempelvis skickades in som en vanlig aktivitet kunde presentidéerna lämnas kvar.

**Ändrat**
- Raderingen slår nu först upp den kanoniska posten i den aktiva familjens lagring.
- Den sparade postens faktiska aktivitetstyp styr rensningen av presentidéer.
- Saknad post eller post från annan familj avvisas utan att något ändras.
- Lade till regressionstest där en föråldrad vy-kopia har fel aktivitetstyp men radering ändå städar födelsedagens kopplade presentidéer.

**Verifiering**
- Kod och regressionstest är incheckade men inte körda.
- Ingen byggning, simulator eller IPA har körts. GitHub Actions är fortsatt avstängt.

## 2026-12-07 – validera datum innan återkommande tillfälle hoppas över

**Granskning**
- Raderings-/hoppa över-flödet för en återkommande aktivitet litade på datumet i objektet som skickades från vyn.
- Till skillnad från redigering av en förekomst kontrollerades inte att datumet faktiskt tillhörde seriens återkomstmönster. Ett felaktigt eller manipulerat objekt kunde därför skapa ett undantag på ett datum som inte var ett giltigt tillfälle.

**Ändrat**
- Hoppa över-operationen slår nu upp den kanoniska serien i den aktiva familjen.
- Datumet måste vara ett faktiskt projicerat tillfälle i serien och vara ett giltigt tidsvärde.
- Undantaget sparas med det kanoniska projicerade datumet, och dubbletter kontrolleras mot samma datum.
- Ogiltiga datum avvisas utan att ändra undantagslistan.
- Lade till regressionstest för ogiltigt datum och ett giltigt tillfälle.

**Verifiering**
- Kod och regressionstest är incheckade men inte körda.
- Ingen byggning, simulator eller IPA har körts. GitHub Actions är fortsatt avstängt.

## 2026-12-07 – påminnelser för flyttade kalenderförekomster

**Granskning**
- Påminnelseschemaläggaren använder den projicerade kalenderposten efter att undantag och flyttade förekomster har applicerats.
- En flyttad enskild förekomst ska använda sina egna påminnelseval. En tom lista betyder att inga påminnelser ska skapas, även om den återkommande grundserien har påminnelser aktiverade.
- Kalenderns vy uppdaterar schemaläggningen när grundposter, överhoppade datum eller förekomstundantag ändras.

**Ändrat**
- Lade till regressionstest som säkerställer att en flyttad förekomst med uttryckligen tom påminnelselista inte ärver seriens påminnelser.
- Ingen produktionskod behövde ändras; befintlig projektion och schemaläggning hanterar fallet korrekt.

**Verifiering**
- Regressionstestet är incheckat men inte kört.
- Ingen byggning, simulator eller IPA har körts. GitHub Actions är fortsatt avstängt.

## 2026-12-07 – hoppa över en flyttad återkommande förekomst

**Granskning**
- En flyttad förekomst visas på sitt nya datum, men undantaget måste fortfarande kopplas till ursprungsdatumet i återkomstserien.
- Den tidigare kontrollen validerade det flyttade datumet direkt mot grundseriens veckodag. En flytt från exempelvis måndag till tisdag kunde därför inte hoppas över från kalendern.

**Ändrat**
- Hoppa över-operationen känner nu igen en sparad flyttad förekomst via dess nya datum.
- Den skapar undantaget på förekomstens ursprungliga datum och tar bort den flyttade override-posten i samma snapshot-skrivning.
- Vid skrivfel återställs både undantag och override tillsammans.
- Lade till regressionstest som flyttar en måndagsförekomst till tisdag och sedan hoppar över den från det flyttade datumet.

**Verifiering**
- Kod och regressionstest är incheckade men inte körda.
- Ingen byggning, simulator eller IPA har körts. GitHub Actions är fortsatt avstängt.


## 2026-12-07 – bevara giltiga undantag vid redigering av återkommande serie

**Granskning**
- En ändring av seriens startdatum eller återkomstfrekvens raderade tidigare samtliga överhoppade och överskrivna förekomster.
- Även om en ändring bara flyttade klockslaget samma dag kunde användarens individuella undantag försvinna, trots att datumen fortfarande tillhörde serien.

**Ändrat**
- Vid ändring av seriens ankare eller frekvens valideras nu varje sparat undantags ursprungsdatum mot den uppdaterade serien.
- Undantag som fortfarande är giltiga bevaras; endast datum som inte längre tillhör återkomstmönstret tas bort.
- En serie som ändras till icke återkommande får därmed inga kvarvarande förekomstundantag.

**Regressionstester**
- Verifierar att flytt av seriens klockslag bevarar ett giltigt överhoppat datum och en giltig flyttad förekomst.
- Verifierar att byte av veckodag rensar undantag som inte längre matchar serien.

**Verifiering**
- Kod och regressionstester är incheckade men inte körda.
- Ingen byggning, simulator eller IPA har körts. GitHub Actions är fortsatt avstängt.


## 2026-12-07 – redigera en redan flyttad förekomst

**Granskning**
- Kalendern visar en flyttad förekomst på dess nya datum, men förekomsten identifieras internt av sitt ursprungliga datum i återkomstserien.
- Redigeringsflödet skickade tidigare det synliga, flyttade datumet som ursprungsdatum till lagringen. Valideringen kunde då avvisa redigeringen eftersom det nya datumet inte nödvändigtvis följer seriens återkomstmönster.

**Ändrat**
- Kalendern slår nu upp den sparade override-posten via serie-ID och synligt datum.
- Vid ny redigering skickas override-postens ursprungliga förekomstdatum vidare. För vanliga, ej flyttade förekomster används fortfarande det synliga datumet.
- Detta gör att en flyttad förekomst kan öppnas och redigeras flera gånger utan att tappa kopplingen till sin serie.

**Verifiering**
- Befintligt lagringstest täcker att en befintlig flyttad override kan ersättas utan att skapa dubblett.
- UI-ändringen är incheckad men inte körd i simulator eller på enhet.
- Ingen byggning eller IPA har gjorts.


## 2026-12-07 – bevara hälsopåminnelser vid kalenderuppdatering

**Granskning**
- Kalenderns schemaläggning skickade bara kalenderposter, överhoppade datum och förekomstöverskrivningar.
- Schemaläggaren hanterar kalender- och hälsopåminnelser i samma identifieringsutrymme och tar bort hanterade notiser som inte längre finns i den önskade mängden. Ett kalenderanrop utan hälsopåminnelser kunde därför ta bort redan schemalagda hälsopåminnelser.

**Ändrat**
- Kalenderns uppdatering skickar nu även familjelagrets aktuella hälsopåminnelser till schemaläggaren.
- Kalenderändringar kan därmed uppdatera sina egna notiser utan att oavsiktligt rensa hälsopåminnelser.

**Verifiering**
- Koden är incheckad men inte körd på enhet. Faktisk notisleverans behöver verifieras vid kommande samlade test.
- Ingen byggning eller IPA har gjorts.


## 2026-12-07 – rensa gamla notiser när lokala påminnelser stängs av

**Granskning**
- Kalenderns uppdateringsfunktion returnerade direkt när huvudinställningen för lokala påminnelser var avstängd.
- Det stoppade nya schemaläggningar men tog inte bort notiser som redan låg kvar i iOS-notiscentret.

**Ändrat**
- När huvudinställningen är avstängd anropas nu schemaläggarens rensning av Familjens hanterade kalender- och hälsopåminnelser.
- När inställningen är aktiv fortsätter kalendern att schemalägga både kalenderposter och hälsopåminnelser tillsammans.

**Verifiering**
- Kodändringen är incheckad. iOS-notiscentrets faktiska pending/delivered-listor är inte verifierade i denna miljö.
- Ingen byggning eller IPA har gjorts.


## 2026-12-14 – förhindra krockar mellan flyttade återkommande tillfällen

**Problem**
- Två olika ursprungliga tillfällen i samma serie kunde flyttas till samma kalenderdag.
- Eftersom redigering och borttagning identifierar ett flyttat tillfälle via dess synliga datum kunde sådana krockar göra kopplingen till ursprungsdatumet tvetydig.

**Ändrat**
- Lagringen avvisar nu en flytt som skulle placera två olika tillfällen i samma serie på samma kalenderdag.
- Borttagning av ett flyttat tillfälle avbryts med ett tydligt fel om äldre data redan innehåller flera sådana träffar, i stället för att godtyckligt välja den första.
- Befintliga sparade ändringar lämnas orörda när en krock avvisas.

**Test**
- Regressionstest tillagt för att verifiera att den andra flytten avvisas och att den första ändringen finns kvar även efter omladdning.
- Testerna är inte körda i denna miljö.


**Extra skydd i kalendergränssnittet**
- Om äldre sparad data trots allt innehåller flera flyttade tillfällen på samma dag avbryts även redigering med ett tydligt fel. Gränssnittet väljer inte längre tyst den första träffen.


## 2026-12-14 – validera datum i flyttade återkommande tillfällen

Vid granskning av undantagshanteringen upptäcktes att originaldatumet validerades, men inte ersättningstillfällets start- och sluttid. Ett ogiltigt icke-ändligt datum kunde därför sparas som flyttad förekomst.

- Lagt till validering av att ersättningens starttid och eventuell sluttid är ändliga innan undantaget sparas.
- Lagt till regressionstest för NaN som starttid och oändlig sluttid; befintliga undantag ska förbli oförändrade.
- Testerna är tillagda men inte körda i denna arbetsmiljö. Ingen build eller IPA har skapats.


## 2026-12-14 – ta bort godtyckliga tidsgränser i återkommande kalenderprojektion

Granskningen visade att månadsserier bara sökte 20 år framåt, årsserier 20 år och undantagshanteringen stoppade efter 400 förekomster. Det kunde göra att giltiga framtida aktiviteter försvann vid längre tidsintervall eller många undantag.

- Månads- och årsprojektion söker nu vidare tills nästa giltiga datum hittas i stället för att använda ett fast 20-årstak.
- Undantagsloopen dimensioneras efter antalet relevanta sparade undantag i serien i stället för ett fast tak på 400.
- Regressionstester tillagda för månads- och årsserier mer än 20 år framåt samt över 400 veckoundantag.
- Tester är inte körda här; ingen build eller IPA har skapats.


## 2026-12-14 – visa alla återkommande tillfällen i vald kalendermånad

Granskningen visade att kalenderns vy-modell använde dashboardens projektion, som avsiktligt bara returnerar nästa tillfälle per serie. Därmed kunde månadsvyn sakna senare återkommande tillfällen under samma månad.

- Infört separat intervallprojektion för kalendern som returnerar samtliga förekomster mellan månadens första och sista ögonblick.
- Kalendern laddar nu om projektionen när användaren byter månad.
- Flyttade tillfällen inkluderas på sitt nya datum, medan ursprungsdatumet undertrycks. Överhoppade tillfällen förblir dolda.
- Dashboardens befintliga nästa-tillfälle-projektion är oförändrad.
- Regressionstester tillagda för veckoserier, flyttade tillfällen och överhoppade tillfällen i månadsvyn.
- Tester är inte körda här; ingen build eller IPA har skapats.


## 2026-12-14 – unik radidentitet för återkommande kalendertillfällen

Månadsvyn visar nu flera förekomster från samma återkommande serie. Dessa delar avsiktligt seriens lagrade UUID, vilket inte är en unik SwiftUI-radidentitet.

- Infört en beräknad visningsidentitet som kombinerar serie-ID och förekomstens starttid; datamodellens lagrade ID och persistensformat är oförändrade.
- Kalenderlistan använder förekomstidentiteten för raderna, så flera datum från samma serie kan renderas separat.
- Regressionstest kontrollerar att projekterade tillfällen behåller samma serie-ID men får unika radidentiteter.
- Testerna är tillagda men inte körda här; ingen build eller IPA har skapats.


## 2026-12-14 – redigera och radera flyttade återkommande tillfällen

Granskningen hittade ett scope-fel för enskilda tillfällen som flyttats från sin ursprungliga dag. Ersättningsposten har avsiktligt ingen egen upprepningsregel, men tillhör fortfarande en återkommande serie.

- Kalendern identifierar nu även flyttade ersättningsposter som återkommande tillfällen genom deras sparade override.
- Redigering visar därmed valet mellan bara tillfället och hela serien, i stället för att direkt ändra serieposten.
- Radering visar samma val och kan ta bort det flyttade tillfället utan att radera hela serien.
- Vid flera flyttade tillfällen på samma synliga datum blockeras fortsatt tvetydig redigering/radering av tillfället i lagringslagrets validering.
- Ingen build eller testkörning har gjorts här; ingen IPA har skapats.


## 2026-12-14 – regressionstest för att hoppa över flyttad förekomst

- Lagt till ett test som skapar en veckoserie, flyttar ett enskilt tillfälle och därefter tar bort just den flyttade förekomsten.
- Testet kontrollerar att override-posten tas bort, att undantaget sparas på ursprungsdatumet och att den återkommande serien finns kvar.
- Testet är inte kört här; ingen build eller IPA har skapats.


## 2026-12-14 – kontroll av påminnelser efter att flyttat tillfälle hoppas över

- Utökat regressionstestet för flyttade tillfällen med kontroll av påminnelseprojektionen efter att förekomsten tagits bort.
- Kontrollerar att påminnelsen för det flyttade datumet inte återkommer och att nästa ordinarie veckotillfälle fortfarande får seriens påminnelse.
- Testerna är inte körda här; ingen build eller IPA har skapats.


## 2026-12-14 – behåll vald månad efter kalenderändringar

Granskningen hittade att kalenderns spar-, flytt- och raderingsflöden laddade om modellen med standardintervallet från dagens datum. Om användaren arbetade i en annan månad kunde listan därför hoppa till fel period efter en ändring.

- Kalenderns vy-modell kommer nu ihåg senast begärda start- och slutdatum.
- Sparande av serie, flytt av enskilt tillfälle, överhoppning och radering laddar om samma visade intervall.
- Regressionstest tillagt för att flytta ett tillfälle i november och verifiera att novembervyn ligger kvar med samtliga fem veckotillfällen.
- Testerna är inte körda här; ingen build eller IPA har skapats.


## 2026-12-14 – blockera kollision mellan flyttad och ordinarie seriehändelse

- Flytt av en enskild återkommande förekomst validerar nu även destinationen mot seriens ordinarie förekomster.
- Kontroll sker från destinationens kalenderdagsstart, så en annan starttid samma dag inte kan kringgå spärren.
- Befintliga undantag och andra flyttade förekomster beaktas vid kontrollen.
- Regressionstest tillagt för att flytta ett veckotillfälle till datumet för nästa ordinarie veckotillfälle.
- Testerna är inte körda här; ingen build eller IPA har skapats.


## 2026-12-14 – tillåt återställning av flyttad förekomst till ursprungsdatum

- Kollisionstestet för flyttade seriehändelser undantar nu uttryckligen den förekomst som redigeras.
- Det förhindrar att en förekomst felaktigt kolliderar med sig själv när den flyttas tillbaka till sitt ursprungliga datum.
- Regressionstest tillagt för att först flytta en veckoförekomst och sedan återställa den till ursprungsdatumet.
- Testerna är inte körda här; ingen build eller IPA har skapats.


## 2026-12-14 – stabilisera kalenderprojektion efter bakåtflyttad förekomst

- Kalenderns månadsprojektion itererar nu på seriens ursprungliga återkommande datum i stället för att använda den flyttade förekomstens nya datum som nästa cursor.
- Flyttade ersättningsposter samlas separat och kopplas till ursprungsdatumet; framtida ordinarie förekomster fortsätter därför att visas även när ett tillfälle flyttas bakåt i månaden.
- Nytt regressionstest flyttar en veckoförekomst från 23 november till 20 november och kontrollerar att den ordinarie förekomsten 30 november fortfarande visas.
- Testerna är inte körda här; ingen build eller IPA har skapats.

## 2026-12-14 – regressionstester för månads- och årsprojektion i kalendern

- Utökat testerna för den separata intervallprojektionen som används av månadsvyn.
- Verifierar att en månadsserie med ankare den 31:a visas den sista dagen i februari och återgår till den 31:a i mars.
- Verifierar att en årsserie med ankare den 29 februari kläms till 28 februari under icke-skottår och återgår till 29 februari under skottår.
- Verifierar att veckoserier behåller lokal klocktid genom övergången till sommartid i Europe/Stockholm.
- Regressionstesterna är incheckade men inte körda. Ingen build eller IPA har skapats.

## 2026-12-14 – validera flyttade kalenderposter vid projektion

Granskningen visade att intervallprojektionen litade helt på sparade förekomstöverskrivningar. En gammal eller felaktig snapshot kunde därför visa en flyttad post trots att ursprungsdatumet inte längre tillhörde seriens återkomstmönster. Om samma datum dessutom fanns bland överhoppade tillfällen kunde ersättningen ändå visas.

- Projektionen validerar nu varje flyttad posts ursprungsdatum mot seriens faktiska återkomstschema.
- Överhoppade ursprungsdatum har företräde och undertrycker även en eventuell kvarvarande flyttad ersättning.
- Dubbletter för samma ursprungsdatum renderas inte flera gånger.
- Två regressionstester täcker ogiltigt ursprungsdatum och kombinationen överhoppat datum/flyttad ersättning.
- Tester är tillagda men inte körda. Ingen build eller IPA har skapats.

## 2026-12-14 – datumvalidera flyttade tillfällen oberoende av klockslag

- Kalenderprojektionen validerar nu override-datum från kalenderdygnets början i stället för från den sparade tidsstämpeln.
- Det gör att en giltig förekomst fortfarande känns igen även om undantagets tidsdel avviker från seriens klockslag, medan själva valideringen fortsatt kräver rätt kalenderdag.
- Regressionstest tillagt för en veckoförekomst vars ursprungsdatum har en senare klocktid än seriens ordinarie tid.
- Testerna är inte körda. Ingen build eller IPA har skapats.

## 2026-12-14 – konsekvent dygnsvalidering vid sparande och överhoppning

- Samma dygnsbaserade validering används nu när en flyttad förekomst sparas och när ett enskilt återkommande tillfälle hoppas över.
- Valideringen utgår från kalenderdygnets början, så en visad eller sparad förekomst med annan klocktid samma dag inte av misstag kopplas till nästa vecka.
- Två regressionstester tillagda: sparande av flyttad förekomst med avvikande klocktid på ursprungsdagen samt överhoppning av förekomst med senare klocktid samma dag.
- Testerna är tillagda men inte körda. Ingen build eller IPA har skapats.

## 2026-12-14 – validera flyttade tillfällen mot ursprungsserien

- Granskningen hittade ett fall där en flyttad förekomst kunde försvinna om den flyttades till ett datum före sitt ursprungsdatum.
- Orsaken var att valideringen använde samma override som den försökte validera. När ersättningsdatumet låg före ursprungsdatumet kunde nästa-förekomst-projektionen därför välja fel post.
- Valideringen kontrollerar nu ursprungsdatumet mot den oförändrade återkomstserien, utan att låta ersättningsposter påverka kontrollen.
- Regressionstest tillagt för flytt bakåt i tiden; det kontrollerar också att senare ordinarie förekomster finns kvar.
- Testerna är tillagda men inte körda. Ingen build eller IPA har skapats.

## 2026-12-14 – begränsa månads- och årsprojektion till visat kalenderintervall

- Månads- och årsprojektionen kunde fortsätta söka efter en förekomst även när ingen sådan kunde rymmas i det begärda intervallet.
- Beräkningen använder nu intervallets sista månad respektive år som övre gräns och undviker även tidigare force unwraps av datumkomponenter.
- Två regressionstester säkerställer att en månadshändelse senare i månaden och en årshändelse senare på året inte läcker in i ett kortare visningsintervall.
- Testerna är tillagda men inte körda. Ingen build eller IPA har skapats.

## 2026-12-14 — Preserve recurrence exceptions when validating edited series by calendar day

- Fixed recurrence-exception pruning in `LocalFamilyStore.saveCalendarItem`: validation now projects from the start of the exception's calendar day rather than its stored timestamp.
- This prevents a valid skipped occurrence or moved override later in a weekly/monthly/yearly series from being incorrectly discarded when the series start time changes.
- Added regression coverage for editing a weekly series' clock time while preserving a valid skipped occurrence.
- Tests added; execution remains pending in an Apple/Xcode build environment.

## 2026-12-14 — Align dashboard and reminder recurrence override validation

- Hardened the next-occurrence projection used by the dashboard and local reminder scheduler.
- Persisted occurrence overrides are now accepted only when their original calendar day still belongs to the series and is not explicitly skipped, matching the calendar-window projection.
- Added regression tests for invalid orphan overrides and skipped occurrences with lingering moved replacements.
- Tests added; execution remains pending in an Apple/Xcode build environment.


## 2026-12-15 — deterministic identity groundwork for CloudKit

- Added a CloudKit-independent identity mapper for UUID-backed family records, with stable type-prefixed record names.
- Added a stable family-scope key so CloudKit record mapping can consistently associate shared records with the family they belong to.
- Added occurrence-exception identity based on the original series ID and original local calendar day, not the moved replacement date or clock time.
- Added three focused tests for stable/type-scoped record names, occurrence identity across clock-time changes, and normalized family scope.
- This is identity groundwork only: no CloudKit container, entitlements, remote writes, sharing, or sync have been enabled. Tests have not been run; no build or IPA has been created.


## 2026-12-15 — family-scoped CloudKit identity and schema contract

- Extended the provider-neutral CloudKit identity helper with a record key containing record type, deterministic record name and explicit family scope.
- Added regression coverage proving that the same logical UUID maps to the same record name while remaining scoped to the correct family.
- Added `Documentation/CLOUDKIT_SCHEMA.md` describing the proposed private/shared database boundary, `CKShare` root, record mapping, common fields, conflict/deletion policy and safe local-data migration sequence.
- The schema document is a design contract, not an implementation. Health-data sharing, notification semantics, message delivery and ownership transfer remain explicit decisions.
- No CloudKit network operations or entitlements have been enabled. Tests have not been run; no build or IPA has been created.


## CloudKit migration preflight

- Added `FamilyCloudMigrationAudit`, a read-only inspection of the current `FamilyRepository` data surface.
- The audit records per-collection counts and checks for a missing family, missing owner profile, member profiles scoped to another family, calendar items scoped to another family, dangling calendar-member assignments, and duplicate UUIDs in the supported record collections.
- The audit does not export, mutate, or delete local data. It is a preflight diagnostic, not a CloudKit migration or proof that a remote upload is safe.
- Corrected `APPLE_PLATFORM_READINESS.md` to identify the active branch and accurately state that CloudKit, Xcode build verification, and physical-device tests remain outstanding.
- Verification: the new source and updated readiness document were fetched again from `test/calendar-recurrence-projection` after commit. No Xcode test/build was run in this environment.


## Local migration archive model

- Added `FamilyLocalMigrationArchive`, a Codable, versioned snapshot model populated from the provider-neutral repository contract.
- The archive includes every collection exposed by the current repository, including recurrence exceptions/overrides, favorites, gifts, notifications, messages and the complete health-data collections.
- Capture is refused when the migration audit reports an unsafe source. Encoding uses sorted JSON keys and ISO-8601 dates for a portable recovery artifact.
- This is intentionally not wired to CloudKit and does not write to the local store. Health records are included in the recovery archive but must be classified by visibility and privacy before any remote sharing.
- Strengthened the audit to check family/member references in health records and gift relationships. Audit metadata is now Codable so it can travel with the archive.
- Source files were fetched again after each commit. Xcode build and unit tests remain unrun in this environment.


## Migration archive validation

- Added post-decode validation for archive schema version, family identity, audit safety and every collection count recorded by the audit.
- Added a single `decodeAndValidate` entry point so recovery/import callers cannot accidentally treat decoded JSON as trusted without running validation.
- Added unit tests for successful JSON round-trip, collection-count mismatch and unsupported schema version.
- Tests are committed but have not been executed because this session has no Xcode build/test runtime. The files were re-fetched from the active branch after commits.


## 2026-12-15 — explicit health-data CloudKit boundary

- Inspected the health domain models, editors and family health overview. The existing `personal` / `sharedSummary` setting controls local app presentation; the UI itself warns that individual sign-in and cross-person authorization are not active yet.
- Added `HealthCloudSharingPolicy`: personal entries stay local, while entries shown in the family overview require a separate explicit consent decision. Neither setting currently authorizes automatic upload to the shared CloudKit database.
- Added tests for both visibility cases and documented the rule in the CloudKit schema contract. This prevents a local display preference from silently becoming cross-account disclosure of appointments, prescriptions, medication, allergies or notes.
- Full health records remain in the local recovery archive. No CloudKit upload code, local data mutation, build, test execution or IPA was performed.


## 2026-12-15 — message and notification sync prerequisites

- Reviewed the actual message and notification models, message views and local repository behavior.
- Found that a message has no explicit family ID or conversation participant list, the local sender is always the owner profile, and one shared `readAt` timestamp cannot represent separate read receipts on two adult accounts.
- Found that notifications have no family ID, recipient, actor or source-record relationship. They are currently best treated as device-local presentation state.
- Updated the CloudKit contract to block shared message and notification upload until those identity and ownership semantics are modeled. The first shared-data migration should focus on approved family collections and exclude messages, notifications and health data.
- No local records were changed. No CloudKit operations, build, test execution or IPA were performed.

## 2026-12-15 — explicit adult account-linking and authorization contract

- Audited the current FamilyMember model and local family-creation flow. The optional linkedUserID field is serialized as user_id but is only a local UUID; it is not a verified CloudKit participant identity. New owner, adult and child profiles are currently created without a linked account.
- Documented a four-stage adult account lifecycle: unlinked, invitation issued, accepted participant, and revoked/removed. These states are separate from the existing owner/member/child profile roles.
- Added authorization invariants: child profiles never become Apple account participants; owner role alone is not authentication; accepted participants must be checked against the active share and family scope; removal revokes access without silently deleting profiles or transferring ownership.
- Added a migration rule forbidding guessed identity backfills. The second adult is linked only after accepting the share under their own Apple account.
- Documentation only. No app behavior, local data, CloudKit configuration, build, tests or IPA were changed/performed.

## 2026-12-15 — adult membership-link validation groundwork

- Added a CloudKit-independent AdultMembershipLink model with explicit invitation-pending, accepted and revoked states. The participant identity is stored separately from the legacy FamilyMember.linkedUserID field.
- Added a validation policy that rejects cross-family links, child-profile links, empty participant identities, multiple active links for one adult profile, and one participant linked to multiple adult profiles in the same family. Revoked links do not block a later invitation.
- Added seven focused unit tests covering the allowed path and each invariant.
- This is a domain contract only: no Apple identity is resolved, no share invitation is sent, and no existing member data is migrated or modified. Tests are committed but not executed; no Xcode build or IPA was produced.


## 2026-12-15 — family data ownership and sharing matrix

- Audited the current shopping, calendar, gift, message, notification and health domain models against the repository and local persistence surface.
- Added `Documentation/FAMILY_DATA_OWNERSHIP.md` with a collection-by-collection sharing decision, required validation gates and a provisional first-migration allowlist.
- Identified two concrete blockers: shopping items carry a listID but no familyID and the repository does not expose ShoppingList records; favorite shopping titles are unowned preference strings and should remain local until their intended scope is decided.
- Flagged health-linked calendar entries as a disclosure risk even when the general calendar collection is shared. These entries must be excluded or transformed through a separately approved minimal projection.
- Confirmed messages, notifications and all health collections remain excluded from the initial shared payload. Gift collections remain conditional on validating their member/event references.
- Documentation only. No local data, app behavior, CloudKit configuration, build, tests or IPA were changed/performed. The new document was fetched again from the active branch after commit.


## 2026-12-15 — shopping family-scope guard

- Traced the active shopping flow end to end. The current local store creates each shopping item with `listID == family.id`, and the shopping view model reads only items matching that family UUID. The standalone `ShoppingList` model is not used by this repository flow.
- Added `ShoppingCloudSharingPolicy`: items are eligible only when their listID exactly matches the active family ID; mismatched records are rejected. Favorite title strings remain local-only because they have no adult/account owner.
- Extended `FamilyCloudMigrationAudit` to report shopping items whose listID does not match the active family, so a malformed legacy/imported record blocks migration preflight instead of being silently shared.
- Added three focused tests for the allowed family-scoped item, cross-family rejection and local-only favorites.
- Corrected `FAMILY_DATA_OWNERSHIP.md` to distinguish the current one-list family-ID convention from the unused standalone ShoppingList model. New source, tests and docs were fetched again from the active branch after commits.
- Tests are committed but not executed; no Xcode build, CloudKit operation, local-data mutation or IPA was performed.


## 2026-12-15 — calendar health-data sharing boundary

- Traced the calendar view model and local health-record persistence. Health appointments can create a linked `FamilyItem` using the health record's calendarItemID; local calendar visibility may show a `sharedSummary` appointment, but that is only a local presentation preference.
- Added `CalendarCloudSharingPolicy`. It keeps all health-linked calendar entries local-only regardless of visibility and excludes the health-specific kinds `healthVisit`, `dentist` and `medication` even when no linked health record is present.
- Added policy checks for recurring exceptions and overrides: their series must exist and pass the calendar policy, and an override replacement must also remain in the active family scope and pass the policy.
- Added seven focused test cases covering ordinary family events, cross-family rejection, linked shared-summary health appointments, standalone health-specific kinds, missing recurrence series and valid/invalid overrides.
- Updated `FAMILY_DATA_OWNERSHIP.md` to distinguish local calendar visibility from cross-account sharing authorization. Source, tests and documentation were fetched again from the active branch after commits.
- Tests are committed but not executed; no Xcode build, CloudKit operation, local-data mutation or IPA was performed.


## 2026-12-15 — recurrence integrity checks in migration preflight

- Extended the read-only migration audit to validate skipped occurrences and moved overrides against an existing recurring series in the active family.
- Occurrence identity is normalized to the original local calendar day, so different clock times cannot hide duplicates.
- The audit now flags orphaned/non-recurring series references, non-finite dates, duplicate skipped or moved days, a day that is both skipped and moved, replacement items with the wrong series/family identity, recurring replacements, and dangling member assignments.
- Added focused tests for valid records, orphaned/non-recurring references, same-day duplicates with different times, invalid replacement identity and skipped/moved conflicts.
- Source, tests and ownership documentation were fetched again from the active branch after commits. Tests have not been executed; no Xcode build, CloudKit operation, local-data mutation or IPA was performed.
