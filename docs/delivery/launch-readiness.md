# Reprise | Vad som återstår före lansering

Läge den 30 december 2026, läst mot revision `e0febe1`. Hinder 5 och funktion 3 är uppdaterade efter leveransen av revision `bf0fe2f` senare samma natt, och hinder 6 samt funktion 1, 2 och 10 efter `de9e7f9`. Kvällens [verifiering](context-plan.md#evening-verification-30-december-2026) gäller till och med `f6eec21`. Dokumentet säger vad som skiljer appen i dag från en version som en annan person kan installera. [Granskningen inför release](release-review.md) och [arbetsplanen](context-plan.md) gäller fortfarande.

## Slutsats

Reprise kan inte ges till en annan person i dag. Grundfunktionerna (arbetsytor, koppling, zoner, Krans, byte och återöppning) fungerar på ägarens dator enligt planens mätningar. Det som saknas ligger till största delen utanför dem: en build som är signerad med Developer ID och notariserad, en första start som en ny användare klarar, releasebygget i vardagsbruk och ett prov på ett rent konto. Mac App Store är uteslutet för den här koden.

Min bedömning är 40 till 65 timmar agentarbete fram till en sluten testversion för några få personer. Därtill kommer fyra steg som kräver ägaren själv (hinder 1, 2, 8 och 11) och besluten i tabellen längst ned. En öppen lansering kräver dessutom felsökningsunderlag, ett sätt att uppdatera och beslut om språk, pris och namn.

Fyra ord håller isär påståendena. **Kontrollerat**: jag läste eller körde det i koden vid `e0febe1`. **Källa**: den länkade förstahandskällan anger det, läst på webben i dag. **Slutsats**: min tolkning. **Förslag**: min rekommendation. Storlek är uppskattade timmar av en kodagents arbete.

## Hinder, i den ordning de bör åtgärdas

1. **Medlemskap och certifikat. Kräver ägaren.**
   - Källa: notarisering kräver signatur med ett Developer ID-certifikat och godtar varken ad hoc eller lokalt certifikat ([Apple, notarisering](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution)).
   - Källa: bara kontoinnehavaren kan skapa certifikatet. Om medlemskapet upphör fungerar redan signerade appar, men nya certifikat kräver medlemskap ([Apple, certifikat](https://developer.apple.com/help/account/certificates/create-developer-id-certificates)). Programmet kostar 99 USD per år ([Apple, anslutning](https://developer.apple.com/programs/enroll/)).
   - Förslag: börja här, eftersom hinder 3 och 8 väntar på certifikatet.

2. **Identitet före första signerade build. Kräver ägaren.**
   - Kontrollerat: `Packaging/Info.plist` har version 0.1.2 (3) och en bundle-identifierare som bygger på GitHub-kontots namn.
   - Källa: macOS känner igen en app för sparade behörigheter genom dess designated requirement, där identifierare och team ingår ([Apple TN3127](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements)).
   - Slutsats: ett byte av identifierare efter lanseringen tvingar varje användare att ge behörigheten på nytt.
   - Kontrollerat: sparade data ligger i mappen `Reprise` under Application Support och följer inte identifieraren. Värden i user defaults följer den, bland annat det sparade animationsvärdet.

3. **Releaseskript. 4 till 6 timmar.**
   - Kontrollerat: `Scripts/build-app.sh` signerar ad hoc utan tidsstämpel och sätter märket `RepriseLocalBuild`. `Scripts/verify-distribution.sh` granskar en färdig release, men inget skript bygger en, anropar `notarytool` eller fäster en notariseringsbiljett.
   - Åtgärd: ett skript som signerar hjälparen och sedan appen med Developer ID, hardened runtime och tidsstämpel, skickar en zip till `notarytool`, fäster biljetten vid appen med `stapler`, packar en signerad skivavbild och kör verifieraren.
   - Källa: stegen står i [anpassat notariseringsflöde](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow) och [paketering](https://developer.apple.com/documentation/xcode/packaging-mac-software-for-distribution).

4. **Releasebygget i vardagsbruk. 2 till 3 timmar, och några dagars användning.**
   - Kontrollerat: `Scripts/check-source.sh` kör testerna bara i debugläge och prövar releasebinären bara med `--configuration-schema` och `--preview-layout`.
   - Enligt planen och projektets minnesanteckning är den installerade appen ett debugbygge som sätts ihop för hand och signeras med ett lokalt certifikat.
   - Slutsats: optimerad kod har aldrig styrt riktiga fönster över tid, och appen har många tidsberoende regler.
   - Åtgärd: låt det lokala bytesskriptet installera releasebygget, och behåll debugbygget bara för `--check`-lägena.

5. **Återställning vid start och zoner efter skärmbyte. Levererat, prov i vardagsbruk återstår.**
   - Kontrollerat: ändringen från `bf0fe2f` ingår i `f6eec21`. Fönster får sina kopplingar tillbaka från en egen anteckning, fönster som bara hör till andra arbetsytor läggs undan vid start och kopplade fönster läggs tillbaka i sina zoner efter skärmbyte och vila.
   - Kontrollerat: testsviten går utan varningar, och de synliga fönstren var desamma före och efter installationen.
   - Inte provat: urkoppling av skärm, vila, låsning och omstart av datorn med riktiga fönster. 1 timme av ägaren.

6. **Första start för en ny användare. Levererat, prov på rent konto återstår.**
   - Kontrollerat: revision `de9e7f9` har en [guide vid första start](../first-run.md). Den förklarar behörigheten före systemets fråga, låter användaren namnge arbetsytorna, välja modifierare för alla kortkommandon och pröva koppling, byte och drag med Shift. Den öppnas av sig själv bara när datamappen är tom, och senare från **Inställningar → Allmänt**.
   - I den installerade versionen `c8bf92f` öppnades guiden från Allmänt och hamnade överst. Automatisk första start och behörighetsfrågan återstår på rent konto (hinder 8).

7. **Apple Events till projektets eget Edge-fönster. 3 till 6 timmar, eller 1 till 2 för att dölja funktionen.**
   - Kontrollerat: `BrowserDelivery.swift` skickar Apple Events med flaggan som förbjuder systemets fråga, och `docs/delivery/native.md` säger att tillståndet måste finnas i förväg. `Info.plist` saknar `NSAppleEventsUsageDescription`, och verifieraren godkänner inga entitlements.
   - Källa: nyckeln krävs för appar som skickar Apple Events ([Apple, nyckeln](https://developer.apple.com/documentation/bundleresources/information-property-list/nsappleeventsusagedescription)), och en entitlement avgör om appen får be om lov ([Apple, entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.automation.apple-events)).
   - Slutsats, inte provad: en ny användare har inget sätt att ge tillståndet, så länkleveransen fungerar inte hos någon annan.
   - Förslag: leverera länkar genom en andra start med samma datamapp, som [utredningen om egna sessioner](../app-sessions.md) anger som uppmätt för Edge. Då behövs varken nyckel eller entitlement.

8. **Prov på rent konto. Kräver ägaren i 1 till 2 timmar, och 2 agenttimmar för checklistan.**
   - Källa: från macOS 27.3 är behörigheten delad i två inställningar. Användaren kan ge åtkomst för enskilda appar eller låta systemet fråga varje gång, och Apple uppmanar utvecklare att tåla begränsad åtkomst ([Apple, 16 november 2026](https://developer.apple.com/news/?id=oqng0zjk)).
   - Kontrollerat: `AccessRequest.swift` öppnar sidan `Privacy_Accessibility`, och koden läser ett enda globalt svar från `AXIsProcessTrusted`. [`SECURITY.md`](../../SECURITY.md) anger att begränsad åtkomst kan lämna funktioner otillgängliga.
   - Åtgärd: provet omfattar nedladdad app genom Gatekeeper, start från hämtningsmappen, tom datamapp, behörighetsfrågan, begränsad åtkomst, start vid inloggning och avinstallation. Räkna med 4 till 8 timmar för det som provet visar.

9. **Systemkrav. 1 till 3 timmar.**
   - Kontrollerat: `Package.swift` och `Info.plist` anger macOS 14, och bygget görs bara för värddatorns arkitektur, som är arm64. Enligt planen har appen körts på macOS 27.4 på en dator.
   - Källa: Xcode 27 körs bara på Apple-chip och kan bygga universella appar för macOS 12 och senare ([Apple, Xcode 27](https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes)).
   - Slutsats: appen har inte styrt riktiga fönster på macOS 14 till 26 eller på Intel. Enligt planen har bara testsviten gått på macOS 26, i GitHub Actions.
   - Förslag: ange Apple-chip och macOS 27 i första versionen, och höj `LSMinimumSystemVersion` till det som är provat.

10. **Material för användaren. 4 till 6 timmar.**
    - Kontrollerat: `README.md` säger att ingen binär release stöds, och `SECURITY.md` är skriven på engelska för granskare.
    - Det saknas en svensk bruksanvisning, en kort text om personuppgifter, en beskrivning av avinstallation och ett sätt att rapportera fel.
    - Kontrollerat: de fyra mål som ingår i appen och hjälparen innehåller ingen kod som använder nätverk (sökning efter nätverks-API:er), så texten om personuppgifter blir kort.

11. **Prov av nattens ändringar. 2 till 3 agenttimmar, och 1 till 2 timmar av ägaren.**
    - Planen för 30 december listar det som levererades utan att prövas i appen: start vid inloggning, Om, reparationsknapparna, avslut med öppen dialog, frågan efter en krasch, frågor från en assistent, låst skärm, Finder-fönster, Krans på liten skärm och VoiceOver.
    - De öppna raderna i P7 kvarstår också.

12. **Oberoende granskning. 6 till 8 timmar.**
    - `release-review.md` kräver en granskare som inte skrev koden för kodvägarna med hög behörighet.
    - Förslag: en agent som inte har deltagit granskar kontrollsockeln, skrivningar genom Accessibility, start av appar och signaturkontroller på releasekandidaten.

## Vad Apple och Sparkle anger

- Notarisering kräver hardened runtime, säker tidsstämpel och att `get-task-allow` saknas. En zip kan notariseras, men biljetten fästs vid appen eller skivavbilden ([notarisering](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution), [anpassat flöde](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)).
- Apples lista över entitlements för hardened runtime innehåller ingen för Accessibility ([Apple](https://developer.apple.com/documentation/security/hardened-runtime)). Användaren ger åtkomsten, och `AXIsProcessTrustedWithOptions` kan be systemet att informera användaren ([Apple](https://developer.apple.com/documentation/applicationservices/1459186-axisprocesstrustedwithoptions)). Slutsats: fönsterstyrningen behöver inga entitlements.
- `SMAppService` finns från macOS 13, och `mainApp` avser appen själv som inloggningsobjekt ([Apple](https://developer.apple.com/documentation/servicemanagement/smappservice)). Kontrollerat: `LoginItem.swift` använder just den.
- Mac App Store kräver sandlåda och förbjuder egna uppdateringsmekanismer ([riktlinje 2.4.5](https://developer.apple.com/app-store/review/guidelines/)). Systemet förbjuder i sandlådan bland annat Accessibility-API:er i hjälpmedelsappar, Apple Events till godtyckliga appar och ändring av andra appars inställningar ([Apple, App Sandbox](https://developer.apple.com/documentation/security/protecting-user-data-with-app-sandbox)). Kontrollerat: Reprise gör alla tre, i `ManagedWindow.swift`, `BrowserDelivery.swift` och `AnimationSettings.swift`.
- App Store kräver en länk till en integritetspolicy (riktlinje 5.1.1). Kravet på angivna skäl för vissa API:er gäller iOS, iPadOS, tvOS, visionOS och watchOS ([Apple, privacy manifest](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files)). Slutsats: vid direkt distribution ställer Apple inget av kraven. Dataskyddsförordningen gäller ändå om en uppdateringskontroll eller en felrapport skickas till ägarens server.
- macOS 27 är den sista versionen med Rosetta för vanliga appar ([Apple, 1 september 2026](https://developer.apple.com/news/?id=w5ngl9k2)). Apples lista för macOS 27 namnger bara Apple-chip ([Apple](https://support.apple.com/en-us/127255)). Listan för macOS 26 har kvar fyra modeller från 2019 och 2020 ([Apple](https://support.apple.com/en-us/122867)), som enligt min kännedom har Intel-processor.
- Utan notarisering kan macOS inte bekräfta att appen är fri från skadlig kod, och användaren måste själv välja att öppna den under Integritet och säkerhet ([Apple Support](https://support.apple.com/en-us/102445)).
- Sparkle läggs in som paket eller inbäddat ramverk och kräver en EdDSA-nyckel i `Info.plist`, ett flöde över HTTPS och helst en notariserad skivavbild ([Sparkle](https://sparkle-project.org/documentation/)). Kontrollerat: `check-source.sh` vägrar externa paket och kräver exakt fem filer i appen, så Sparkle ändrar två regler.

## Funktioner att bygga, rangordnade efter värde för insatsen

| Rang | Funktion | Storlek | Underlag och svagaste punkt |
| --- | --- | --- | --- |
| 1 | Första start med guide (hinder 6) | Levererat | Provet på rent konto återstår. |
| 2 | Byt modifierare för alla kortkommandon på en gång | Levererat | Finns i guiden och i fliken Kortkommandon. Standardvärdena är oförändrade. |
| 3 | Kopplingar tillbaka vid start och zoner efter skärmbyte (hinder 5) | Levererat | Prov med skärmbyte, vila och omstart av datorn återstår. |
| 4 | Menyvalen Sök efter ny version och Rapportera problem, som öppnar en webbsida | 1 till 2 h | Appen förblir utan nätverkskod. Användaren jämför versionen själv. |
| 5 | Felsökningsunderlag: begränsad lokal logg utan namn, och Kopiera felsökningsrapport | 6 till 10 h | Kontrollerat: appen loggar ingenting. Fel hos andra kan då inte utredas. |
| 6 | Koppla alla synliga fönster i en app när anteckning saknas, till exempel efter omstart av datorn | Delvis levererat | `RestoreLinks.linksEveryWindow` omfattar synliga vanliga fönster när appen har en enda sparad arbetsyta. Flera arbetsytor kräver fortfarande en entydig koppling. |
| 7 | Anslut en assistent från inställningarna, med kommandot färdigt att kopiera per klient | 3 till 5 h | Kontrollerat: appen visar ingen sökväg till hjälparen. [Assistentstyrningen](../ai-control.md) kräver en absolut sökväg. |
| 8 | Kvitto på att ett kortkommando når appen | 2 till 3 h | macOS rapporterar ingen krock med en annan app (uppmätt enligt planen). |
| 9 | En tidsgräns per kommando | 6 till 10 h | Vid ett byte läses kopplade fönster i en app som inte svarar fortfarande ett i taget. |
| 10 | Symbol på alla notiser och ordet arbetsyta överallt | Levererat, utom notiser som skapas i fönsterlogiken | Enligt planen saknar de fortfarande symbol. |
| 11 | Återställ och avinstallera från appen | 3 till 4 h | Visa dolda fönster, återställ animationsvärdet, ta bort inloggningsobjektet och visa datamappen. |
| 12 | Engelsk översättning | 20 till 30 h | Kontrollerat: texterna står som fasta svenska strängar i källkoden, och ingen lokalisering finns. |
| 13 | Egen session per app genom recept, först Visual Studio Code | 20 till 30 h | Utredningen anger 1 100 till 1 500 rader källkod. På utvecklingsdatorn gäller den två appar. |
| 14 | Behörighet per klient, och teman och kortkommandon för assistenter (AGENT-02, CFG-01) | 10 till 16 h | I dag finns en enda omkopplare, och varje program under samma användare kan ansluta till sockeln. |

## Det ägaren har bett om och som inte är klart

- En arbetsytas egen session av en app är utredd men inte byggd utöver Edge (funktion 13).
- Edge-profiler önskas bara om de kopplas automatiskt eller visas med sina riktiga namn. Inget är byggt.
- Färdigheten för OpenClaw är skriven men inte publicerad i registret. Publicering når andra människor och kräver ägarens ord.
- Codex har genomfört arbetsytebyten via MCP. ChatGPT och Gemini återstår att prova som klienter. Texten i `AssistantControl.swift` nämner fortfarande bara Claude som provad.
- Av produktmålen saknas byte per skärm (WS-04, jag hittade ingen kod för det) och filtrering av Command + Tab, som dokumenten anger som en gräns i macOS.
- Tre svar väntar på ägaren: om koppling beter sig lika på alla arbetsytor, om raden med öppna appar fungerar, och om ett fönster som bara kommer fram ska skriva om den sparade kopplingen.

## Lämna utanför första versionen

- Mac App Store, av skälen ovan.
- Sparkle och annan automatisk uppdatering. Funktion 4 räcker för en sluten testversion.
- Engelska, Intel och macOS före 27.
- Egna sessioner för fler appar, Edge-profiler, ersättning av Command + Tab och byte per skärm.
- Funktioner med många delar och lite prov med riktiga fönster: Word-dokument, projektets eget Edge-fönster, Planera fönster med AI och konfiguration via urklipp. Förslag: lägg dem bakom en omkopplare för experimentella funktioner, 3 till 5 timmar.
- Assistentstyrning som påslagen funktion. Den finns kvar, avstängd från början och märkt som experimentell.

## Beslut som bara ägaren kan ta

| Beslut | Förslag | Skäl |
| --- | --- | --- |
| Anslutning som privatperson eller organisation | Privatperson | Organisation kräver D-U-N-S-nummer och webbplats på egen domän (Apple). Slutsats: certifikatet innehåller då ägarens juridiska namn. |
| Behålla eller byta bundle-identifierare | Behåll, om inte ett företag ska stå som utgivare | Se hinder 2. Beslutet måste tas före första signerade build. |
| Namnet Reprise | Ägaren söker själv efter varumärken och appar med samma namn före öppen lansering | Jag har inte sökt, eftersom projektets namn inte fick lämna datorn. |
| Pris och licens | Gratis under MIT i första versionen | Kontrollerat: `LICENSE` är MIT, och ingen licenshantering finns i koden. |
| Versionsnummer | 0.2.0 för den slutna testversionen och 1.0.0 vid öppen lansering | `AGENTS.md` säger att nummer sätts först när produkten är klar. Verifieraren kräver tre delar. |
| Språk | Svenska i första versionen | Se funktion 12. |
| Systemkrav | Apple-chip och macOS 27 | Se hinder 9. |
| Standardmodifierare för nya installationer | Control + Option för nya, och befintliga val skrivs till fil innan standarden ändras | Planen varnar för att en ändrad standard annars byter tangenter för den som aldrig har sparat. |
| Uppdateringar | Menyval som öppnar nedladdningssidan | Sparkle kräver undantag från regeln om inga externa paket. |
| Kanal för nedladdning och felrapporter | GitHub Releases och Issues | Förrådet är redan publikt enligt `release-review.md`. |
| Assistentstyrning i första versionen | Av från början, märkt experimentell, och bara provade klienter nämns | Varje program under samma användare kan ansluta till sockeln medan läget är på (`SECURITY.md`). |
| Ett ord för sparad layout | Layout överallt, och mall bara som inskrivet kommando | Gränssnittet blandar i dag layout, mall och rutnät enligt planen. |
| Vad som räknas som oberoende granskning | Agentgranskning före sluten test, en utomstående person före öppen lansering | Se hinder 12. |

## Det jag inte kunde kontrollera

- Jag startade inte appen och körde inte testsviten. Allt om beteende kommer från koden, planen och dokumenten.
- Signering med Developer ID, notarisering, Gatekeeper och `SMAppService` med en sådan build kan inte prövas utan certifikat.
- Behörighetsfrågan i macOS 27.3 på ett nytt konto, vilken av de två inställningarna som gäller för en fönsterhanterare, och om en entitlement behövs.
- Slutsatsen om Apple Events i hinder 7 kommer från koden och Apples texter och är inte provad i en installerad build.
- macOS 14 till 26 och Intel.
- Den osammanfogade grenen i hinder 5 läste jag bara som commitlista.
- Forumtråden som `release-review.md` länkar om sandlådan gick inte att hämta. Påståendet stöds i stället av Apples dokument om App Sandbox.
- Väntetiden för anslutning hos Apple, och om notarisering godtar byggen från den Xcode-beta som projektet använder.
- Det som sägs om dataskyddsförordningen är min bedömning och ingen juridisk rådgivning.

## Ändrat och nästa steg

Ändrat: hinder 5 och 6 och funktion 1, 2, 3 och 10 har levererats sedan dokumentet skrevs. Nästa steg är ägarens beslut om anslutning och identitet (hinder 1 och 2). Under tiden kan hinder 4 och 7 åtgärdas, eftersom inget av dem kräver certifikatet.
