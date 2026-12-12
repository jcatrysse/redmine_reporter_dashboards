# Punt 2: rapportwidget op het projectdashboard

Mockups op een echte **Redmine 7.0-stable-GEOxyz** (578730a, productie, PostgreSQL, Chromium) met
deze plugin op `redmine70-migration`, gebruiker `manager`, 1440 breed, deviceScaleFactor 2.
**Geen plugincode gewijzigd.** De varianten zijn klonen van de echte widget (zelfde `srcdoc`, zelfde
sandbox); alleen CSS en de titeltekst zijn vervangen. Alleen Redmine 7.0 is gedraaid.

Widget overal: tab "Charts", sjabloon **Status charts** (`starters/chart-report.liquid`) op de
opgeslagen query **UX open issues** (38 issues).

## De beelden

**1. [explain.png](explain.png): wie tekent wat.**
Blauw tekent de plugin (titelbalk, buitenkader, rapportkader, standaardopmaak), oranje het sjabloon
(kop, telregel, secties, welke grafieken en tabellen).
Gestreept is samenwerk: het sjabloon vraagt het element, de plugin geeft het zijn standaardopmaak.

**2. [layout.png](layout.png): indeling bestaat al.**
Boven: het dashboard vandaag, rijen van 1, 2 en 3 widgets, met de bestaande knoppen omhoog, omlaag,
links, rechts en verwijderen (hier vast zichtbaar, in Redmine bij hover).
Onder: "3 grafieken naast elkaar" uit het vorige voorstel ging over de grafieken binnen één widget, niet over de widgetindeling.

**3. [title-variants.png](title-variants.png): drie titels, PDF-knop blijft.**
(a) alleen de query met aantal, (b) sjabloon · query (vorig voorstel), (c) de titel van vandaag.
Ingekort tot de bovenkant; de rest van de widget is gelijk.

**4. [corners.png](corners.png): randen.**
(a) exact core `.mypage-box`, (b) lichtere rand en 6px hoek, (c) geen rand, 6px hoek, zachte schaduw, plus een echt blok van core Mijn pagina.
Titel (a), rapportkader weg, sjablooninhoud ongewijzigd; onderaan de linkerbovenhoek 8x vergroot.

**5. [font.png](font.png): lettertype in het rapport.**
(a) Noto Sans zoals Redmine 7 het meelevert, (b) systeemlettertype (`system-ui`, hier Inter), (c) vandaag (Helvetica/Arial, hier Liberation Sans).
Alleen het lettertype verschilt, ook in de grafieken; zie de haalbaarheid onderaan.

**6. [simple.png](simple.png): de eenvoudigste versie, naast vandaag.**
Titel = query (a), Noto Sans, Redmine-kleuren en tabelstijl als standaard, buitenkader zoals core (a), geen iframe-rand en geen kaartranden.
De inhoud is wat het sjabloon schreef: de kop "Issue report — E2E project", "38 issues in scope", de grafieken en de tabel blijven staan.

## Toewijzing, nagekeken in de code (explain.png)

| Label | Wie | Waar |
|---|---|---|
| Titelbalk: naam sjabloon | plugin | `app/views/reporter_project_pages/_report.html.erb:44-45` |
| Titelbalk: "(project \| query)" als link | plugin | `_report.html.erb:47-55` |
| Titelbalk: aantal | plugin | `_report.html.erb:57` (`widget.outcome.total_count`) |
| Titelbalk: PDF | plugin | `_report.html.erb:64-68` |
| Buitenkader | plugin zet de **core**-klasse `.mypage-box`; de stijl is van Redmine | `app/helpers/reporter_project_pages_helper.rb:116`; `redmine/app/assets/stylesheets/application.css:2063-2072` |
| Rapportkader: `<iframe>` | plugin | `_report.html.erb:88-89` → `lib/redmine_reporter_dashboards/report_frame.rb:217-223` (sandbox `:45`, CSP `:103-105`, klasse `:136`) |
| 2px rand van het kader | browserstandaard voor `<iframe>`, door de plugin niet uitgezet (gemeten: `2px inset`) | geen regel in `assets/stylesheets/redmine_reporter_dashboards.css:74-78, :89-91` |
| Sleepgreep rechtsonder | plugin | `redmine_reporter_dashboards.css:77` (`resize: vertical`) |
| Standaardopmaak in het kader | plugin, één stylesheet voor scherm en PDF | `lib/redmine_reporter_dashboards/report_document.rb:70-80` voegt `ReportStylesheet` toe |
| ↳ lettertype Helvetica/Arial | plugin | `report_stylesheet.rb:78` = `charts/svg_renderer.rb:49` |
| ↳ groottes, kleuren, onderstreepte links | plugin | `report_stylesheet.rb:154-164, :172-202` |
| ↳ tabellijnen | plugin | `report_stylesheet.rb:210-233` |
| ↳ kaartrand `.rrd-card` | plugin | `report_stylesheet.rb:255-261` |
| Grafiek: wat, data, titel | sjabloon (`{% chart %}`) | `starters/chart-report.liquid:38, :44-45, :52-53`; de tag schrijft alleen een plaatshouder-`div`, geen opmaak (`lib/redmine_reporter_dashboards/liquid/tags/chart_tag.rb:13-15`, commentaar), de emitter wel, met een inline layoutstijl (`chartjs_emitter.rb:111`) |
| Grafiek: tekenen, 640 px, kleuren, font | plugin (Chart.js) | `charts/chartjs_emitter.rb:90-91, :111, :137`; breedte `charts/chart_spec.rb:48` (sjabloon mag `width:` meegeven); kleuren `charts/palette.rb:38, :66-75`; alleen fontgroottes `chartjs_emitter.rb:227-287`, geen familie, dus Chart.js' eigen standaard |
| Eigen kop "Issue report — E2E project" | sjabloon | `starters/chart-report.liquid:34` |
| Telregel "38 issues in scope" | sjabloon | `chart-report.liquid:35` |
| Secties (`div.rrd-card`) | sjabloon; de rand is plugin-CSS | `chart-report.liquid:37, :41, :48, :56` |
| Tabel: kolommen en rijen | sjabloon | `chart-report.liquid:58-73` |

Een sjabloon mag een eigen `<style>` meegeven: de CSP van het kader staat inline-stijl toe
(`report_frame.rb:104`, `style-src 'unsafe-inline'`). De standaardopmaak is dus een standaard, geen
grens. Jan's punt klopt: wat er in de widget staat bepaalt het sjabloon. Het vorige voorstel verborg
de kop en de telregel van het sjabloon in de widget; dat is geschrapt. In simple.png blijven ze staan.

Indeling (layout.png): rijen zijn flex-lijnen (`redmine_reporter_dashboards.css:34-36`); de knoppen
komen uit `reporter_project_pages_helper.rb:106-114, :121-139`, de logica uit
`lib/redmine_reporter_dashboards/row_layout.rb:90-126` (links/rechts wisselt in de rij, op/neer sluit aan
bij de rij erboven of eronder, of maakt een nieuwe rij); een nieuwe widget komt bovenaan in een eigen
rij (`row_layout.rb:65-68`). Core verbergt de knoppen tot hover (`application.css:2074-2075`). Er is
geen maximum per rij in de code; drie is wat de seed toont.

Titel zonder query: een widget zonder opgeslagen query telt "de zichtbare issues van dit project"
(commentaar in `app/views/reporter_project_pages/report_blocks/_report_by_issues.erb:10-13`; code `:31`). Dan heeft (a) geen querynaam; voorstel: dan de
sjabloonnaam.

## Randen (corners.png)

Core 7.0, gemeten op Mijn pagina: `1px solid #ced4da` (`--oc-gray-4`), `border-radius: 3px`,
`box-shadow: 0 1px 2px rgba(33,37,41,.05)` (`application.css:2063-2072`). Het dashboard gebruikt
dezelfde klasse, dus (a) is vandaag al het buitenkader. Wat hard oogt is vooral het **binnenkader**:
de 2px `inset`-rand van de iframe en de vierkante kaartranden. Zonder die twee is (a) al zacht; (b)
en (c) wijken af van Mijn pagina.

- (b) `border-color: #dee2e6` (`--oc-gray-3`), `border-radius: 6px`, zelfde schaduw.
- (c) `border: 0`, `border-radius: 6px`, `box-shadow: 0 1px 3px rgba(33,37,41,.10), 0 2px 8px rgba(33,37,41,.06)`.

Een andere rand op het dashboard dan op Mijn pagina is plugin-CSS op een core-klasse
(`#reporter-project-page .mypage-box`). Het gate-script `script/gates/chrome_no_design_tokens.sh`
weigert in die CSS elke `border*`, `border-radius`, `box-shadow`, `font*` en kleur (header `:24-26`,
regex `:190`). (b) en (c) kunnen dus alleen met een uitzondering op die gate, en de gate heeft bewust
geen uitzonderingen: dat is een beslissing voor Jan. (a) is de core-stijl en heeft geen CSS nodig.
Ook "geen rand op de iframe" mag niet als `border: 0` in die CSS; wel als attribuut op het element in
`report_frame.rb` (`frameborder="0"`, of een inline `style`), dat de gate niet scant.

## Lettertype: haalbaarheid (font.png)

**Vandaag.** Het kader heeft `default-src 'none'` en geen `font-src` (`report_frame.rb:103-105`). Het
kan dus geen enkel lettertypebestand laden; de tekst valt terug op Helvetica/Arial (op Windows Arial,
op Linux Liberation Sans). Wie Noto Sans lokaal geïnstalleerd heeft, krijgt het wel, als de
stylesheet het als eerste noemt: lokale lettertypen vallen niet onder `font-src`.

**Redmine's eigen bestand laden: gemeten in Chromium 158.**
1. Een `font-src` met Redmine's eigen origin laat de aanvraag door de CSP. (`font-src 'self'` werkte
   hier ook, maar wat `'self'` betekent in een sandboxed `srcdoc` is per browser niet zeker: schrijf
   de origin uit.)
2. Daarna blokkeert **CORS**: een sandboxed kader zonder `allow-same-origin` vraagt lettertypen aan met
   `Origin: null`, en Redmine antwoordt op `/assets/NotoSans-Regular-*.woff2` zonder
   `Access-Control-Allow-Origin`. Resultaat: `NetworkError`, terug naar Arial.
3. Met `Access-Control-Allow-Origin: *` op het lettertypebestand laadt het wel (gemeten met een
   testserver).

Dus: `font-src` alleen is niet genoeg. De plugin moet de lettertypebestanden zelf serveren via een
eigen route met `Access-Control-Allow-Origin: *` en lange cache (dezelfde bestanden die Redmine
meelevert, OFL-licentie), en de CSP wordt
`font-src https://<redmine-host>/<pad-van-die-route>/`. Een pad in `font-src` beperkt het tot die
map, niet tot heel Redmine. De origin komt uit het verzoek (`request.base_url`), niet uit
`Setting.host_name`, die achter een proxy kan afwijken.

**Veiligheid.** Alleen lettertypen, alleen van dezelfde server, alleen uit één map. Het kader blijft
een opaque origin: de aanvraag gaat zonder cookies, een sjabloon kan er niets mee lezen en niets naar
buiten sturen. Wat er bij komt: (1) de CSP is niet langer één constante maar per verzoek opgebouwd, en
de tests op die string veranderen mee; (2) de browser parseert een lettertypebestand van de eigen
server. Zonder pad in `font-src` zou dat elk bestand onder `/assets` of een bijlage kunnen zijn. Het
pad beperkt alleen aanvragen zonder redirect: na een redirect kijkt CSP enkel naar de origin. De route
moet dus een vaste lijst bestandsnamen serveren en nooit doorverwijzen (ook niet naar login of met
een slash erbij); dat hoort in de tests en in de review. Dit raakt INV-9 (de sandbox) en vraagt een
onafhankelijke review.

**Kosten.**

| | Bytes per pagina | Cache | Tekens |
|---|---|---|---|
| Eigen route + `font-src` | 0 in de HTML; eenmalig ~215 KB per gewicht (normaal, vet), daarna uit cache | ja | alle tekens van Noto Sans |
| Subset inbedden (`font-src data:`) | gemeten: Latin-subset normaal + vet = 39,7 KB woff2, **53 KB base64 per kader**, bij elke pagina, maal het aantal rapportwidgets (5 widgets = ~265 KB) | nee (`srcdoc`) | alleen Latin: Pools, Hongaars, Russisch en Chinees (4 van de 12 locales) vallen terug |
| Systeemlettertype | 0 | n.v.t. | alles, maar niet Redmine's letter (Windows: Segoe UI) |

**Aanbeveling: eigen route + `font-src` naar die ene map op Redmine's eigen host.** Het is Redmine's
letter, het kost per pagina niets na de eerste keer, het werkt voor alle 12 talen, en het risico is
klein en afgebakend. Als terugval blijft `"Noto Sans", system-ui, sans-serif` in de stylesheet staan,
zodat een geblokkeerd bestand eindigt in het systeemlettertype en niet in Arial.

Twee dingen die erbij horen: (1) `ReportStylesheet` is één stylesheet voor scherm en PDF, en zijn
`FONT_FAMILY` is dezelfde waarde als die van de SVG-grafieken in de PDF (`report_stylesheet.rb:78`,
`svg_renderer.rb:49`). Wie de PDF ongewijzigd wil, heeft een aparte lettertypeset voor het scherm
nodig; wie de PDF ook in Noto Sans wil, moet het lettertype in de PDF-engines beschikbaar maken. Dat
is een keuze. (2) De Chart.js-grafieken krijgen vandaag geen lettertypefamilie van de plugin; daarvoor
moet de emitter (`chartjs_emitter.rb:227-287`) of `Chart.defaults.font` de familie zetten.
Inschatting: 1 tot 1,5 dag, plus review.

## Aanbeveling, alles samen (simple.png)

1. **Titel = querynaam (aantal) + PDF**; zonder query de sjabloonnaam.
2. **Redmine's lettertype** via de eigen route (hierboven).
3. **Buitenkader zoals core (a)**; geen rand op de iframe, geen sleepgreep, geen kaartranden in de
   widgetweergave. Dat haalt het harde gevoel weg zonder af te wijken van Mijn pagina. Wil Jan toch
   zachter: (b).
4. **Inhoud zoals het sjabloon ze schreef.** De plugin verbergt niets meer. Alleen de standaardopmaak
   volgt Redmine (Noto Sans, `#212529` tekst, links `#1864ab` zonder onderstreping, tabellen in de
   kleuren van `table.list`). De PDF houdt zijn printstijl; dat vraagt een schermvariant van de
   stylesheet naast de printvariant (zie Lettertype).
5. **Geen widgetindeling bouwen**: die bestaat (layout.png). Grafieken naast elkaar is een keuze van
   het sjabloon, bijvoorbeeld in de starters, niet iets wat de plugin oplegt.

## Opnieuw maken

```bash
REDMINE_REPO_URL=https://github.com/jcatrysse/redmine ./.codex/redmine_clone.sh 7.0-stable-GEOxyz
./.codex/test_setup.sh && ./.codex/start_server.sh
(cd redmine && RAILS_ENV=production bundle exec rails runner ../docs/ux-review-2026-11/mockup/seed.rb)
node docs/ux-review-2026-11/item2/capture.mjs        # of: capture.mjs explain font ...
python3 -I docs/ux-review-2026-11/item2/compose.py   # layout.png, corners.png, 256 kleuren
```

`redmine_clone.sh` heeft `rsync` nodig; in deze container moest dat eerst geïnstalleerd worden.
De capture gebruikt `bypassCSP` alleen om CSS in het kader te zetten; het Noto-lettertype gaat
daarvoor als data-URL mee, wat het echte kader niet kan.
