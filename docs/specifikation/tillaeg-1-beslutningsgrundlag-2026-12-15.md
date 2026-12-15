# Tillæg 1 til specifikationen: politikredse, nummerstruktur, afdelinger og udstyr

- **Kilde:** projektejerens beslutningsgrundlag "Flådesystem – politikredse, kaldesignaler, afdelinger og udstyr",
  modtaget 15. december 2026 (gengivet nedenfor, konverteret fra .docx).
- **Status:** grundlag for F7. Det er et tillæg til specifikation v1.0, ikke en ny arkitektur og ingen bestilling på
  at omskrive flådesystemet. Projektejerens præciseringer og de fundne konflikter står i ADR-0014.

---

OVERDRAGELSE TIL EKSISTERENDE PROJEKTCHAT

Flådesystem

Politikredse, kaldesignaler, afdelinger og udstyr

Formål: Samle de seneste beslutninger til videreudvikling af det
eksisterende FiveM-flådesystem. Dokumentet er et tillæg til projektet,
ikke en ny systemarkitektur eller en bestilling på at omskrive
flådestyringen.

## 1. Grundprincipper

- Realistisk dansk RP som standard, men alle regler og sammenhænge skal
  kunne ændres i config.

- Genbrug eksisterende indkøb, flådestyring, køretøjsregistrering og
  automatisk nummeroptælling. Undgå unødvendige nye menuer og
  arbejdsgange.

- Spilleren vælger afdeling, køretøj og eventuelt ekstraudstyr.
  Politikreds, bogstavkode og enhedsnummer tildeles automatisk.

- Flådesystemet ejer de registrerede køretøjsoplysninger. Bifrost og
  andre scripts kan læse dem via valgfrie integrationer.

## 2. Automatisk kaldesignal

| **Bogstavkode**         | **Kredsnummer**           | **Enhedsnummer**           |
|-------------------------|---------------------------|----------------------------|
| B                       | 11                        | 01                         |
| Fra køretøjets kategori | Fra indkøbsstedets config | Fra eksisterende optælling |

Eksempel: B 11 01 (Bravo 11 01). Et andet eksempel er MK 09 26 (Mike
Kilo 09 26). Formatet skal være konfigurerbart, herunder eventuelle
foranstillede nuller.

Brugerens observationer fra politioptagelser omfatter Bravo 09 1 og Mike
Kilo 09 26. Det understøtter den valgte RP-struktur, men er ikke bevis
for samtlige bogstavkoders officielle betydning.

## 3. Indkøbsflow

Åbn eksisterende indkøb → vælg afdeling → vælg blandt tilladte køretøjer
→ vælg kompatibelt ekstraudstyr → bekræft køb → registrér automatisk
kaldesignal, kreds, afdeling, udstyr og Radio ID.

Enhedsnummeret skal først tildeles ved det gennemførte køb efter den
eksisterende logik. Der indføres ikke en ny separat optællingsmodel uden
gennemgang af den nuværende implementering.

02 / ORGANISATION

# Politikredse og kategorier

Alle 12 danske kredse kan medfølge i config. Standardopsætningen til
København-baserede servere anvender især kreds 07–11. Kredsnummeret
hentes fra det konkrete indkøbssted, ikke fra et manuelt valg eller
spillerens aktuelle position.

| **Kreds** | **Politikreds**                         | **Forslag til GTA-indkøbssted**   |
|-----------|-----------------------------------------|-----------------------------------|
| 01        | Nordjyllands Politi                     | Valgfrit                          |
| 02        | Østjyllands Politi                      | Valgfrit                          |
| 03        | Midt- og Vestjyllands Politi            | Valgfrit                          |
| 04        | Sydøstjyllands Politi                   | Valgfrit                          |
| 05        | Syd- og Sønderjyllands Politi           | Valgfrit                          |
| 06        | Fyns Politi                             | Valgfrit                          |
| 07        | Sydsjællands og Lolland-Falsters Politi | Davis / sydlige Los Santos        |
| 08        | Midt- og Vestsjællands Politi           | Sandy Shores / Harmony            |
| 09        | Nordsjællands Politi                    | Paleto Bay / nordlige områder     |
| 10        | Københavns Vestegns Politi              | Vespucci / vestlige Los Santos    |
| 11        | Københavns Politi                       | Mission Row / centrale Los Santos |
| 12        | Bornholms Politi                        | Valgfrit                          |

Kredsnumrene er fra Danmarks Statistiks gældende kredsinddeling.
GTA-placeringerne er forslag, ikke fastlagte geografiske grænser eller
virkelige kaldesignalregler.

## Afdeling som filter

Afdelingsvalg bevares i det eksisterende købsvindue. Vælges
Hundeafdelingen, vises kun køretøjer i de tilladte Hotel-kategorier.
Færdsel kan have flere kategorier. En kategori kan genbruges på tværs af
afdelinger, og forskellige kategorier kan dele bogstavkode (fx Bravo).

Kunden kan selv oprette, omdøbe, aktivere og deaktivere kredse,
indkøbssteder, afdelinger og kategorier i config.

03 / STANDARDKONFIGURATION

# Afdelinger og ekstraudstyr

Nedenstående er den foreløbige standard til dansk RP. De udtrykkeligt
aftalte ANPG-regler har forrang. Andre udstyrsforslag og
ikke-verificerede kodebetydninger kan justeres, når der er bedre
dokumentation.

| **Afdeling / køretøjskategori**    | **Kode** | **Bifrost** | **ANPG** | **Trip Track** |
|------------------------------------|----------|-------------|----------|----------------|
| Beredskab – uniformeret            | B        | Standard    | Nej      | Nej            |
| Hunde – hundevogn                  | H        | Standard    | Nej      | Nej            |
| Færdsel – uniformeret              | B        | Standard    | Tilvalg  | Tilvalg        |
| Færdsel – civil                    | MK       | Standard    | Nej      | Tilvalg        |
| Færdsel – motorcykel               | M        | Nej         | Nej      | Nej            |
| Ledelse – ledelseskøretøj          | L        | Standard    | Nej      | Nej            |
| Efterforskning – civil             | K        | Tilvalg     | Nej      | Nej            |
| Efterforskning – civil specialvogn | KL       | Tilvalg     | Nej      | Nej            |
| Luftstøtte – helikopter            | F        | Nej         | Nej      | Nej            |

B = Bravo, H = Hotel, MK = Mike Kilo, M = Mike, L = Lima, K = Kilo, KL =
Kilo Lima, F = Foxtrot. Bogstavkoderne er konfigurerbare. Den specifikke
placering af især K/KL samt Trip Track og Bifrost er et foreløbigt
RP-forslag.

## Aftalte regler for ANPG

- Beredskab har ikke adgang til ANPG i standardconfig.

- Kun godkendte uniformerede færdselsvogne kan få ANPG som tilvalg. Det
  monteres ikke automatisk.

- Civile køretøjer må ikke have ANPG i standardconfig, heller ikke
  civile færdselsvogne.

- ANPG kan monteres ved køb eller efterfølgende gennem eksisterende
  flådestyring. Afmontering skal også være mulig.

## Kompatibilitet og administration

Kontrollér både afdeling og køretøjskategori, når ekstraudstyr vises
eller monteres. En individuel køretøjsmodel kan desuden begrænses gennem
config, hvis den ikke understøtter udstyret. Det skal ikke kræve et
separat værkstedssystem.

Standard betyder installeret ved køb; tilvalg betyder tilladt, men ikke
installeret som udgangspunkt; nej betyder ikke tilgængeligt i
standardconfig. Kunden kan ændre alle tre tilstande.

04 / TEKNISK OVERDRAGELSE

# Integration og implementering

## Flådesystemet og Bifrost

Kaldesignal og politikreds er primært oplysninger til flådesystemet. Bil
Radio ID er en særskilt køretøjsoplysning, som Bifrost kan hente fra
flådesystemet, når integrationen er aktiveret. Radio ID må ikke antages
at være det samme som kaldesignalet.

SINE anvender syvcifrede ISSI-numre. Det præcise indhold af
Bifrost-feltet Bil Radio ID og forholdet mellem radio-ID og kaldesignal
er ikke verificeret. Behold derfor separat, unik radioidentifikation i
RP-systemet uden at hardcode en afledningsregel.

| **Med flådesystem**                                                          | **Uden flådesystem**                                          |
|------------------------------------------------------------------------------|---------------------------------------------------------------|
| Bifrost læser Bil Radio ID og eventuelt installeret udstyr via et åbent API. | Bifrost anvender sin eksisterende selvstændige konfiguration. |
| ANPG er kun tilgængeligt, hvis monteret på den aktuelle bil.                 | Bifrost/ANPG anvender egne kompatibilitets- og udstyrsregler. |

## Config og eksisterende data

Config skal kunne styre kredse, indkøbsstedernes kreds, afdelinger,
tilladte kategorier, bogstavkoder, køretøjsmodeller, standard- og
ekstraudstyr, priser (hvor relevant) samt integrationer. Bevar
eksisterende datafelter, optælling, købslogik og identifikatorer, hvor
det er muligt.

## Opgave til videre udvikling

- Gennemgå eksisterende flådesystem og config før ændringer. Find den
  nuværende nummeroptælling og købsproces.

- Udvid den eksisterende løsning med afdelingsfilter, automatisk kreds
  og bogstavkode samt udstyrsregler. Valider reglerne server-side ved
  køb og eftermontering.

- Gem kun nødvendige nye oplysninger, undgå dobbeltregistrering, og
  bevar kompatibilitet med eksisterende flåde. Afklar migration og Radio
  ID-tildeling ud fra nuværende kode.

- Test køb af Bravo, Hotel og Mike Kilo, kredsbestemmelse, eksisterende
  optælling, afvisning af ANPG på civil/beredskab og eftermontering på
  uniformeret færdsel. Test Bifrost med og uden integration.

## Kilder og afgrænsning

Danmarks Statistik – Politikredse i Danmark, v1:2007:
https://www.dst.dk/da/Statistik/dokumentation/nomenklaturer/politikredse

Center for Beredskabskommunikation – Nettets opbygning:
https://sikkerhedsnet.dk/om-sine/nettets-opbygning/

Dokumentet opsummerer denne samtale. Eksisterende kildekode er ikke
gennemgået her; ingen ændringer er implementeret. Eksempler og
foreløbige standarder er RP-design, ikke en verificeret gengivelse af
politiets interne systemer.
