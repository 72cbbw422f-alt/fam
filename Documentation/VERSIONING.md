# Versionshantering för Familjen

## Automatiska versionsnummer för CI-IPA

Varje GitHub Actions-körning får ett unikt `github.run_number`. Byggflödet använder detta nummer till både appens versionsmetadata och IPA-filens namn:

- **Appversion (`CFBundleShortVersionString`)**: `1.0.<run_number>`
- **Buildnummer (`CFBundleVersion`)**: `<run_number>`
- **IPA-fil**: `Familjen-v1.0.<run_number>-build<run_number>-unsigned.ipa`
- **GitHub-artifact**: `Familjen-v<run_number>-build<run_number>-unsigned-IPA`

Exempel: workflow-körning 1002 ger appversion `1.0.1002`, buildnummer `1002` och filnamnet `Familjen-v1.0.1002-build1002-unsigned.ipa`.

Versionsvärdena sätts vid Xcode-bygget, så de finns i appens Info.plist och kan läsas av iOS/FlareStore. Paketeringssteget skriver ut båda värdena och artifactnamnet gör versionen synlig i GitHub Actions.

GitHub run number är monotont stigande per workflow. Misslyckade eller avbrutna körningar kan därför ge luckor i nummerserien; nummer återanvänds inte. En IPA från en misslyckad körning ska inte betraktas som godkänd.

## Viktig begränsning

CI producerar fortfarande en **osignerad** IPA. Versionsmärkningen ändrar inte signerings- eller distributionsstatus. En IPA får endast rekommenderas för installation när rätt CI-körning har passerat samtliga relevanta tester och byggsteg.
