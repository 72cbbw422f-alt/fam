# OCR 2.0 – datum- och tidsparsning

## Genomfört i första delsteget
- Gjort datumparsningen åtkomlig för enhetstester utan att exponera den publikt.
- Gjort referensdag och tidszon injicerbara så tester inte beror på aktuell dag eller maskinens tidszon.
- Stödjer svenska numeriska datum, ISO-datum och svenska utskrivna månadsnamn.
- Kräver uttrycklig klocktid innan ett datum föreslås; inget standardklockslag skapas.
- Validerar kalenderdatum och klockslag genom komponentjämförelse efter datumkonstruktion.
- Fortsätter till nästa datumkandidat om ett tidigare OCR-datum är ogiltigt.

## Tester
- Numeriskt svenskt datum med punkt/kolonformat för tid.
- ISO-datum.
- Svenskt månadsnamn med injicerat referensår.
- Datum utan tid avvisas.
- Omöjligt datum avvisas.
- Ogiltig klocktid avvisas.
- Ogiltig första datumkandidat hindrar inte en senare giltig kandidat.

## Avgränsning
Detta delsteg ändrar inte sparflödet. OCR-resultatet är fortsatt ett förslag som användaren granskar innan sparning. PDF-import och plats-/vårdgivarförslag ingår inte i denna commit.
