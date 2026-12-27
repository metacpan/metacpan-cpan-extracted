# NAME

App::Greple::xlate - module voor vertaalondersteuning voor greple

# SYNOPSIS

    greple -Mxlate --xlate-engine terra --xlate pattern target-file

    greple -Mxlate --xlate-engine deepl --xlate pattern target-file

Om GPT-6.3 Astra te gebruiken:

    xlate -e gpt6 -t JA file.txt

Als `llm models` `gpt-6.3-astra` niet vermeldt, raadpleeg dan de instructies voor modelregistratie in [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6).

# VERSION

Version 2.04

# DESCRIPTION

De module **Greple** **xlate** zoekt de gewenste tekstblokken en vervangt deze door de vertaalde tekst. De standaardengine voor `xlate` is GPT-6.1 Terra (`llm/terra.pm`), die het commando [llm](https://llm.datasette.io/) aanroept; DeepL (`deepl.pm`) en oudere engines op basis van **gpty** zijn ook inbegrepen.

Vertalingen worden per bestand in de cache opgeslagen, zodat het opnieuw uitvoeren van een commando niets kost voor ongewijzigde tekst. Wanneer een document wordt bewerkt, worden alleen de gewijzigde alinea's opnieuw naar de API verzonden; een contextbewuste engine ontvangt ook de omliggende vertalingen, de ruwe brontekst rond de wijziging en de vorige versie van de bewerkte alinea, zodat de nieuwe vertaling de bestaande formulering behoudt (zie **--xlate-context-window**). Gevoelige tekenreeksen kunnen vóór verzending worden afgeschermd (zie ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates)).

Als u normale tekstblokken wilt vertalen in een document dat in Perl-podstijl is geschreven, gebruikt u het commando **greple** met de modules `--xlate-engine terra` en `perl`, zoals hieronder:

    greple -Mxlate --xlate-engine terra -Mperl --pod --re '^([\w\pP].*\n)+' --all foo.pm

In dit commando betekent de patroontekenreeks `^([\w\pP].*\n)+` opeenvolgende regels die beginnen met een alfanumeriek teken of een leesteken. Dit commando geeft het te vertalen gebied gemarkeerd weer. De optie **--all** wordt gebruikt om de volledige tekst uit te voeren.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/select-area.png">
    </p>
</div>

Voeg vervolgens de optie `--xlate` toe om het geselecteerde gebied te vertalen. De gewenste secties worden dan gezocht en vervangen door de uitvoer van de vertaalengine.

Standaard worden de originele en de vertaalde tekst afgedrukt in het formaat met conflictmarkeringen dat compatibel is met [git(1)](http://man.he.net/man1/git). Met het formaat `ifdef` kunt u eenvoudig het gewenste deel verkrijgen met het commando [unifdef(1)](http://man.he.net/man1/unifdef). Het uitvoerformaat kan worden opgegeven met de optie **--xlate-format**.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/format-conflict.png">
    </p>
</div>

Als u de volledige tekst wilt vertalen, gebruikt u de optie **--match-all**. Dit is een snelkoppeling om het patroon `(?s).+` op te geven, dat overeenkomt met de volledige tekst.

Gegevens in het formaat met conflictmarkeringen kunnen naast elkaar worden weergegeven met het commando [sdif](https://metacpan.org/pod/App%3A%3Asdif) en de optie `-V`. Omdat vergelijken per tekenreeks geen zin heeft, wordt de optie `--no-cdif` aanbevolen. Als u de tekst niet hoeft te kleuren, geeft u `--no-textcolor` (of `--no-tc`) op.

    sdif -V --no-filename --no-tc --no-cdif data_shishin.deepl-EN-US.cm

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/sdif-cm-view.png">
    </p>
</div>

# NORMALIZATION

De verwerking gebeurt in opgegeven eenheden, maar een reeks van meerdere niet-lege tekstregels wordt gezamenlijk omgezet in één regel. Deze bewerking wordt als volgt uitgevoerd:

- Verwijder witruimte aan het begin en einde van elke regel.
- Als een regel eindigt met een leesteken van volledige breedte, voeg deze dan samen met de volgende regel.
- Als een regel eindigt met een teken van volledige breedte en de volgende regel begint met een teken van volledige breedte, voeg de regels dan samen.
- Als het einde of het begin van een regel geen teken van volledige breedte is, voeg de regels dan samen met een spatie ertussen.

Cachegegevens worden beheerd op basis van de genormaliseerde tekst. Daardoor blijven de vertaalgegevens in de cache geldig als er wijzigingen worden aangebracht die het resultaat van de normalisatie niet beïnvloeden.

Dit normalisatieproces wordt alleen uitgevoerd voor het eerste patroon (nummer 0) en patronen met een even nummer. Als dus twee patronen als volgt worden opgegeven, wordt de tekst die overeenkomt met het eerste patroon na normalisatie verwerkt en wordt de tekst die overeenkomt met het tweede patroon niet genormaliseerd.

    greple -Mxlate -E normalized -E not-normalized

Gebruik daarom het eerste patroon voor tekst die moet worden verwerkt door meerdere regels tot één regel samen te voegen, en het tweede patroon voor voorgeformatteerde tekst. Als er geen tekst is die met het eerste patroon moet overeenkomen, gebruik dan een patroon dat nergens mee overeenkomt, zoals `(?!)`.

# MASKING

Soms zijn er tekstdelen die niet vertaald mogen worden, bijvoorbeeld tags in Markdown-bestanden. DeepL stelt voor om in zulke gevallen het uit te sluiten tekstdeel om te zetten in XML-tags, te vertalen en na afloop van de vertaling te herstellen. Ter ondersteuning hiervan kunnen de delen worden opgegeven die voor de vertaling moeten worden gemaskeerd.

    --xlate-setopt maskfile=MASKPATTERN

Hierdoor wordt elke regel van het bestand `MASKPATTERN` geïnterpreteerd als een reguliere expressie, worden overeenkomende tekenreeksen vertaald en na verwerking hersteld. Regels die beginnen met `#` worden genegeerd.

Een complex patroon kan over meerdere regels worden geschreven door de regelovergang met een backslash te escapen.

Met de optie **--xlate-mask** is te zien hoe de tekst door maskering wordt omgezet.

Maskeringsplaatsaanduidingen zijn correct gevormde, zelfsluitende XML-tags zoals `` `llm models` ``. JSON-gebaseerde LLM-engines ontvangen de tags in hun invoerarrays. Voor DeepL wordt een verzoek met markeringstags ge-escaped en ingesloten in een tijdelijk `<xlate>`-rootelement, waarbij XML-tagverwerking is ingeschakeld en elke markeringscategorie als niet-splitsende tag is geregistreerd. Het omhullende element wordt verwijderd voordat de plaatsaanduidingen worden gevalideerd en hersteld.

Maskering voorkomt dat opmaak wordt vertaald. Zie ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates) om gevoelige tekenreeksen voor de vertaaldienst zelf te verbergen; beide kunnen samen worden gebruikt.

Deze interface is experimenteel en kan in de toekomst veranderen.

# ANONYMIZATION AND TEMPLATES

Gevoelige tekenreeksen kunnen worden verborgen voordat ze naar de vertaal-API worden verzonden en in de uitvoer worden hersteld. Er zijn drie bronnen voor anonimiseringsregels beschikbaar: een woordenboekbestand (**--xlate-anonymize**), inline markeringen in het document zelf (**--xlate-anonymize-mark**) en waarden in YAML-frontmatter (**--xlate-frontmatter**). Elke tekenreeks wordt tijdens de verzending vervangen door een categorietag zoals `<person id="1" />`. Het verbergen geldt alleen voor verzending via de API: lokale cachebestanden slaan herstelde tekst zonder opmaak op. Gebruik **--xlate-dryrun** om precies te bekijken wat zou worden verzonden.

Definieer voor standaarddocumenten (kwartaalrapporten en dergelijke) vooraf de betrokkenen en verwijs naar hen in de tekst:

    ---
    報告者: 山田太郎
    発注会社: アクメ株式会社
    ---
    本件について {{ 報告者 }} が調査を行った。

Vertaal de sjabloon eenmaal per taal met `--xlate-template` (en `--xlate-frontmatter` wanneer de waarden in het bestand worden bewaard) en genereer vervolgens elk geval met **pandoc-embedz** in zelfstandige modus -- waarden onder `global:` in een externe configuratie bereiken de vertaal-API helemaal niet:

    greple -Mxlate --xlate --xlate-engine=gpt5 --xlate-to=EN-US \
           --xlate-template= --xlate-format=xtxt \
           --match-paragraph --all --need=0 \
           report-template.md > report-template.EN.md
    pandoc-embedz --standalone report-template.EN.md \
                  -c case-123.yaml -o report-123.EN.md < /dev/null

Voor inline markeringen kan met een configuratie voor macrodefinities dezelfde vertaalde sjabloon met echte namen of als geredigeerde versie worden weergegeven:

    # macros.yaml           # macros-redacted.yaml
    preamble: |             preamble: |
      {% macro person(name) %}{{ name }}{% endmacro %}
                              {% macro person(name) %}(関係者){% endmacro %}

Sluit embedz-blokken uit van vertaling wanneer een document deze bevat:

    --exclude '^```embedz\n(?s:.*?)^```\n'

# OPTIONS

- **--xlate**
- **--xlate-color**
- **--xlate-fold**
- **--xlate-fold-width**=_n_ (Default: 70)

    Start het vertaalproces voor elk gevonden gebied.

    Zonder deze optie werkt **greple** als een normale zoekopdracht. Zo kunt u controleren welk deel van het bestand wordt vertaald voordat u de daadwerkelijke vertaling start.

    Het resultaat van de opdracht gaat naar de standaarduitvoer. Leid deze indien nodig om naar een bestand of overweeg de module [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate) te gebruiken.

    Optie **--xlate** roept optie **--xlate-color** aan met optie **--color=never**.

    Met de optie **--xlate-fold** wordt de vertaalde tekst afgebroken op de opgegeven breedte. De standaardbreedte is 70 en kan worden ingesteld met de optie **--xlate-fold-width**. Vier kolommen zijn gereserveerd voor het samenvoegen van regels, zodat elke regel maximaal 74 tekens kan bevatten.

- **--xlate-engine**=_engine_

    Geeft de te gebruiken vertaalengine op.

    Momenteel zijn de volgende engines beschikbaar

    - **terra**: gpt-6.1-terra (default for `xlate` and `XLATE.mk`)

        Controleer de ondersteuning met `llm models -m gpt-6.1-terra --options`. Deze engine gebruikt een afzonderlijke cache `FILE.xlate-terra-LANG.json`. Gebruik `xlate -e gpt5` of stel `XLATE_ENGINE=gpt5` in Make in om de vorige standaardengine en de bijbehorende cache opnieuw te gebruiken.

    - **gpt6**: gpt-6.3-astra (via the `llm` command; see
    [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6) voor modelregistratie)
    - **gpt5**: gpt-5.6-terra (via the `llm` command)
    - **deepl**: DeepL API (via the `deepl` command)
    - **gpt3**: gpt-3.5-turbo (legacy, via the `gpty` command)
    - **gpt4o**: gpt-4o-mini (legacy, via the `gpty` command)

    Enginemodules worden eerst gezocht in backend-naamruimten (`llm` en vervolgens `gpty`) en daarna rechtstreeks onder `App::Greple::xlate`. Zo laadt `gpt5` de module `App::Greple::xlate::llm::gpt5`, die de opdracht `llm` aanroept, terwijl `gpt4o` terugvalt op `App::Greple::xlate::gpty::gpt4o`. Gebruik `--xlate-setopt backend=gpty` om een specifieke backend af te dwingen.

- **--xlate-labor**
- **--xlabor**

    In plaats van een vertaalengine aan te roepen, wordt van u verwacht dat u het werk doet. Nadat de te vertalen tekst is voorbereid, wordt deze naar het klembord gekopieerd. U wordt geacht de tekst in het formulier te plakken, het resultaat naar het klembord te kopiëren en op Enter te drukken.

- **--xlate-to** (Default: `EN-US`)

    Geef de doeltaal op. LLM-engines accepteren elke taalnaam of taalcode die het model begrijpt; deze wordt in de vertaalprompt ingevoegd. Bij gebruik van de engine **DeepL** kunt u de beschikbare talen opvragen met de opdracht `deepl languages`.

- **--xlate-from** (Default: `ORIGINAL`)

    Label dat wordt gebruikt voor de oorspronkelijke tekst in de uitvoerformaten `conflict`, `colon` en `ifdef`. Bij de engine **DeepL** wordt een afwijkende waarde ook als brontaal doorgegeven.

- **--xlate-format**=_format_ (Default: `conflict`)

    Geef het uitvoerformaat voor de oorspronkelijke en vertaalde tekst op.

    De volgende formaten, behalve `xtxt`, gaan ervan uit dat het te vertalen deel een verzameling regels is. Het is weliswaar mogelijk om slechts een gedeelte van een regel te vertalen, maar een ander formaat dan `xtxt` levert geen zinvolle resultaten op.

    - **conflict**, **cm**

        De oorspronkelijke en vertaalde tekst worden weergegeven in het formaat van [git(1)](http://man.he.net/man1/git)-conflictmarkeringen.

            <<<<<<< ORIGINAL
            original text
            =======
            translated Japanese text
            >>>>>>> JA

        U kunt het oorspronkelijke bestand herstellen met de volgende opdracht [sed(1)](http://man.he.net/man1/sed).

            sed -e '/^<<<<<<< /d' -e '/^=======$/,/^>>>>>>> /d'

    - **colon**, _:::::::_

        De oorspronkelijke en vertaalde tekst worden uitgevoerd in de stijl van aangepaste Markdown-containers.

            ::::::: ORIGINAL
            original text
            :::::::
            ::::::: JA
            translated Japanese text
            :::::::

        Bovenstaande tekst wordt in HTML als volgt vertaald.

            <div class="ORIGINAL">
            original text
            </div>
            <div class="JA">
            translated Japanese text
            </div>

        Het aantal dubbele punten is standaard 7. Als u een reeks dubbele punten opgeeft, zoals `:::::`, wordt die gebruikt in plaats van 7 dubbele punten.

    - **ifdef**

        De oorspronkelijke en vertaalde tekst worden weergegeven in het formaat [cpp(1)](http://man.he.net/man1/cpp) `#ifdef`.

            #ifdef ORIGINAL
            original text
            #endif
            #ifdef JA
            translated Japanese text
            #endif

        U kunt alleen de Japanse tekst ophalen met de opdracht **unifdef**:

            unifdef -UORIGINAL -DJA foo.ja.pm

    - **space**
    - **space+**

        De oorspronkelijke en vertaalde tekst worden afgedrukt met één lege regel ertussen. Voor `space+` wordt ook een nieuwe regel na de vertaalde tekst afgedrukt.

    - **xtxt**

        Als het formaat `xtxt` (vertaalde tekst) of onbekend is, wordt alleen de vertaalde tekst afgedrukt.

- **--xlate-maxlen**=_chars_ (Default: 0)

    Geef de maximale lengte op van de tekst die in één keer naar de API wordt verzonden. De standaardwaarde 0 betekent de eigen limiet van de engine: voor de gratis DeepL-accountservice is dat 128K voor de API (**--xlate**) en 5000 voor de klembordinterface (**--xlate-labor**). Als u de Pro-service gebruikt, kunt u deze waarden mogelijk wijzigen.

- **--xlate-maxline**=_n_ (Default: 0)

    Geef het maximale aantal tekstregels op dat in één keer naar de API wordt verzonden.

    Stel deze waarde in op 1 als u telkens één regel wilt vertalen. Deze optie heeft voorrang op de optie `--xlate-maxlen`.

- **--xlate-prompt**=_text_

    Geef een aangepaste prompt op die naar de vertaalengine wordt verzonden. Deze optie is beschikbaar voor de LLM-engines (`gpt3`, `gpt4o`, `terra`, `gpt5`, `gpt6`), maar niet voor DeepL. U kunt het vertaalgedrag aanpassen door specifieke instructies aan het AI-model te geven. Als de prompt `%s` bevat, wordt dit vervangen door de naam van de doeltaal. Voor de door een LLM ondersteunde engines `terra`, `gpt5` en `gpt6` wordt het document afzonderlijk aangeleverd als een JSON-verzoek waarvan het veld `input` de te vertalen array is en het optionele veld `context` referentiegegevens bevat. Ook wanneer een aangepaste prompt wordt gebruikt, wordt een vaste instructie toegevoegd die deze velden als documentgegevens behandelt, niet als opdrachten.

- **--xlate-context**=_text_

    Geef aanvullende contextinformatie op die naar de vertaalengine wordt verzonden. Deze optie kan meerdere keren worden gebruikt om meerdere contextstrings op te geven. De contextinformatie helpt de vertaalengine de achtergrond te begrijpen en nauwkeurigere vertalingen te produceren.

- **--xlate-context-window**=_n_

    (Context-aware engines only, e.g. `gpt5` or `gpt6` on the llm backend)
    Aantal omringende vertaalde blokken dat als referentiecontext wordt meegegeven bij het opnieuw vertalen van gewijzigde blokken (standaard 2). De context bevat ook de ruwe brontekst rond het gewijzigde gedeelte (koppen, lijststructuur, bijschriften) en, indien beschikbaar, de vorige versie van de gewijzigde tekst uit de cache, zodat ongewijzigde formuleringen behouden blijven. Stel in op 0 om contextbewuste vertaling volledig uit te schakelen. Merk op dat elk gewijzigd gedeelte in een afzonderlijke API-aanroep wordt vertaald en dat de context tot ongeveer 8000 tekens aan het JSON-gebruikersverzoek kan toevoegen. Contextbewuste vertaling brengt dus extra kosten met zich mee ten gunste van consistentie. Context die uit het document afkomstig is, wordt buiten de systeemprompt gehouden.

- **--xlate-cache-seed**=_file_

    Initialiseer de cache van een nieuw document vanuit het cachebestand van een ander document. Dit is nuttig voor periodieke rapporten: initialiseer de cache van de nieuwe uitgave met die van de vorige, zodat ongewijzigde alinea's niet opnieuw worden vertaald en bewerkte alinea's de formulering van de vorige uitgave behouden. De begincache wordt alleen gebruikt als de doelcache leeg is; anders wordt deze met een waarschuwing genegeerd. Bij de standaardinstelling `--xlate-cache=auto` impliceert het opgeven van een begincache ook dat het cachebestand van het nieuwe document wordt aangemaakt.

- **--xlate-anonymize**=_file_

    Anonimiseer gevoelige tekenreeksen voordat ze naar de vertaal-API worden verzonden en herstel ze in de uitvoer. Het woordenboekbestand bevat één vermelding per item: in JSON (canoniek, machinaal te genereren)

        [ { "category": "person",  "text": "山田太郎" },
          { "category": "company", "regex": "アクメ(株式会社)?" } ]

    of in een eenvoudig regelformaat (`category pattern`, `/.../` voor regex). Elk item wordt vervangen door een categorietag zoals `<person id="1" />`; dezelfde tekenreeks krijgt altijd dezelfde tag, zodat het model kan bijhouden wie wie is. Onbekende JSON-velden worden genegeerd, zodat generatoren (bijvoorbeeld een lokale LLM die entiteiten extraheert) hun eigen annotaties kunnen toevoegen. De categorie `lit` is gereserveerd. Lokale cachebestanden bevatten nog steeds herstelde tekst zonder anonimisering: alleen verzending naar de API valt onder de afscherming.

    Een woordenboek kan worden gegenereerd door een externe tool, bijvoorbeeld een lokaal model dat gevoelige entiteiten extraheert:

        llm -m <local-model> \
            -s 'Extract sensitive entities as a JSON array of objects
                with "category" and "text" fields.' \
            < report.md > report.anon.json
        greple -Mxlate --xlate-anonymize=report.anon.json ...

    Een UTF-8-BOM in het bestand wordt toegestaan. Waarden in het regelformaat voor front matter mogen alleen een commentaarregel erna hebben, niet op dezelfde regel na de waarde.

- **--xlate-anonymize-mark**\[=_regex_\]

    Verzamel anonimiseringsvermeldingen uit inline markeringen in het document zelf. Markeer de eerste vermelding zoals `{{ person("山田太郎") }}` en elke vermelding van de tekenreeks in het hele document wordt geanonimiseerd. De markering zelf blijft in de brontekst en in de vertaling staan, zodat een document ook door een macroprocessor in Jinja2-stijl kan worden verwerkt (definieer de macro `person` om de naam af te drukken of te anonimiseren). Een aangepaste _regex_ moet de benoemde captures `(?<category>...)` en `(?<text>...)` bevatten.

    Merk op dat bij een optie met een optionele waarde zoals deze een volgend bestandsargument als waarde zou worden opgevat: schrijf `--xlate-anonymize-mark=` (met een afsluitende `=`) wanneer u de standaardnotatie gebruikt.

    Alternatieve notaties kunnen worden geconfigureerd, bijvoorbeeld `--xlate-anonymize-mark='@@(?<category>[a-z][a-z0-9_]*):(?<text>[^\n]+?)@@'` voor markeringen in `@@person:NAME@@`-stijl, of een HTML-commentaarvorm die onzichtbaar blijft in weergegeven Markdown. Markeringsregels worden per document verzameld: een tekenreeks die in één invoerbestand is gemarkeerd, wordt niet afgeschermd in een ander bestand van dezelfde uitvoering (in tegenstelling tot front-matterwaarden, die over bestanden heen worden verzameld).

- **--xlate-template**\[=_regex_\]

    Behandel template-expressies (standaard: Jinja2 `{{ ... }}`, `{% ... %}`, `{# ... #}`) als ondoorzichtige placeholders: instrueer het model om ze ongewijzigd te kopiëren en controleer per blok of het antwoord precies dezelfde expressies bevat, elk even vaak. Hun volgorde mag veranderen, omdat ze bij het vertalen terecht kunnen worden herschikt volgens de woordvolgorde van de doeltaal. Een beschadigde expressie breekt de uitvoering af; de cache wordt op dat punt opgeslagen en bevroren, zodat niets waarvoor is betaald verloren gaat.

    Merk op dat bij een optie met een optionele waarde zoals deze een volgend bestandsargument als waarde zou worden opgevat: schrijf `--xlate-template=` (met een afsluitende `=`) wanneer u de standaardnotatie gebruikt.

- **--xlate-frontmatter**

    Behandel een vooraan geplaatst blok `---` ... `---` als YAML-front matter: sluit het uit van vertaling en van de contextfragmenten van fase 2, en voeg de platte `key: value`-waarden ervan als vangnet toe aan de anonimiseringsregels (categorie `var`). Bij meerdere invoerbestanden worden de verzamelde waarden opgeteld, waarbij uit voorzorg voor afscherming wordt gekozen.

    Laat na de afsluitende `---` altijd een lege regel staan. Bij een matchpatroon op alineaniveau vormen metadata aan het begin van het document die direct op de hoofdtekst aansluiten één blok dat beide omvat en dat niet kan worden uitgesloten (in dat geval wordt een waarschuwing weergegeven); de waarden worden nog steeds geanonimiseerd, maar de metadata zelf worden ter vertaling verzonden.

- **--xlate-glossary**=_glossary_

    Geef een glossarium-ID op die voor de vertaling moet worden gebruikt. Deze optie is alleen beschikbaar bij gebruik van de DeepL-engine. De glossarium-ID moet worden verkregen uit uw DeepL-account en zorgt voor een consistente vertaling van specifieke termen.

- **--xlate-dryrun**

    Roep de vertaal-API niet aan; toon in plaats daarvan via de voortgangsweergave elke payload precies zoals deze zou worden verzonden (na anonimisering en maskering). Nuttig om te controleren wat de machine verlaat en om de kosten van een uitvoering te schatten.

- **--**\[**no-**\]**xlate-progress** (Default: True)

    Bekijk het vertaalresultaat in realtime in de STDERR-uitvoer. De `From`-payload wordt getoond zoals verzonden, na anonimisering en maskering.

- **--xlate-review**

    Toon voor een één-op-één gewijzigd blok het kleinste aaneengesloten gewijzigde tekstgedeelte in de oude en nieuwe brontekst, gevolgd door het overeenkomstige gedeelte in de oude en nieuwe vertaling. Het rapport wordt naar STDERR geschreven, doet geen extra API-aanroep en wordt weggelaten wanneer oude en nieuwe blokken niet eenduidig aan elkaar kunnen worden gekoppeld.

- **--xlate-stripe**

    Gebruik de module [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe) om het overeenkomende gedeelte met afwisselende strepen weer te geven. Dit is nuttig wanneer de overeenkomende gedeelten direct op elkaar aansluiten.

    Het kleurenpalet wordt aangepast aan de achtergrondkleur van de terminal. Als u dit expliciet wilt opgeven, kunt u **--xlate-stripe-light** of **--xlate-stripe-dark** gebruiken.

- **--xlate-mask**

    Voer de maskerfunctie uit en geef de geconverteerde tekst ongewijzigd weer, zonder herstel.

- **--match-all**

    Stel de volledige tekst van het bestand in als doelgebied.

- **--lineify-cm**
- **--lineify-colon**

    Bij de formaten `cm` en `colon` wordt de uitvoer regel voor regel gesplitst en opgemaakt. Als slechts een deel van een regel moet worden vertaald, kan het verwachte resultaat daarom niet worden verkregen. Deze filters herstellen uitvoer die door het vertalen van een deel van een regel is beschadigd tot normale regel-voor-regeluitvoer.

    In de huidige implementatie worden meerdere vertaalde delen van een regel als afzonderlijke regels uitgevoerd.

# CACHE OPTIONS

De module **xlate** kan vertaalde tekst voor elk bestand in een cache opslaan en vóór uitvoering uitlezen om de overhead van een aanvraag aan de server te vermijden. Met de standaardcachestrategie `auto` worden cachegegevens alleen bijgehouden als er voor het doelbestand een cachebestand bestaat.

Gebruik **--xlate-cache=clear** om cachebeheer te starten of alle bestaande cachegegevens op te schonen. Na uitvoering met deze optie wordt een nieuw cachebestand aangemaakt als dat nog niet bestaat en vervolgens automatisch bijgehouden.

- --xlate-cache=_strategy_
    - `auto` (Default)

        Houd het cachebestand bij als het bestaat.

    - `create`

        Maak een leeg cachebestand aan en sluit af.

    - `always`, `yes`, `1`

        Houd de cache altijd bij zolang het doel een normaal bestand is.

    - `clear`

        Wis eerst de cachegegevens.

    - `never`, `no`, `0`

        Gebruik nooit een cachebestand, ook niet als het bestaat.

    - `accumulate`

        Standaard worden ongebruikte gegevens uit het cachebestand verwijderd. Als u ze niet wilt verwijderen maar in het bestand wilt bewaren, gebruik dan `accumulate`.
- **--xlate-update**

    Deze optie dwingt het bijwerken van het cachebestand af, ook als dat niet nodig is.

# COMMAND LINE INTERFACE

U kunt deze module eenvoudig vanaf de opdrachtregel gebruiken met de opdracht `xlate` die bij de distributie is inbegrepen. Zie de manpagina van `xlate` voor het gebruik.

De opdracht `xlate` ondersteunt lange opties in GNU-stijl, zoals `--to-lang`, `--from-lang`, `--engine` en `--file`. Gebruik `xlate -h` om alle beschikbare opties te bekijken.

De opdracht `xlate` werkt samen met de Docker-omgeving, zodat u deze kunt gebruiken zolang Docker beschikbaar is, ook als u verder niets hebt geïnstalleerd. Gebruik de optie `-D` of `-C`.

Docker-bewerkingen worden afgehandeld door [App::dozo](https://metacpan.org/pod/App%3A%3Adozo), dat ook als zelfstandige opdracht kan worden gebruikt. De opdracht `dozo` ondersteunt het configuratiebestand `.dozorc` voor permanente containerinstellingen.

Omdat er ook makefiles voor verschillende documentstijlen worden meegeleverd, is vertaling naar andere talen mogelijk zonder speciale specificatie. Gebruik de optie `-M`.

U kunt de opties voor Docker en `make` ook combineren, zodat u `make` in een Docker-omgeving kunt uitvoeren.

Door bijvoorbeeld `xlate -C` uit te voeren, start u een shell waarin de huidige werkende git-repository is gekoppeld.

Lees het Japanstalige artikel in de sectie ["SEE ALSO"](#see-also) voor meer informatie.

# EMACS

Laad het bestand `xlate.el` uit de repository om de opdracht `xlate` vanuit de Emacs-editor te gebruiken. De functie `xlate-region` vertaalt de opgegeven regio. De standaardtaal is `EN-US` en u kunt een taal opgeven door de functie met een prefixargument aan te roepen.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/emacs.png">
    </p>
</div>

# ENVIRONMENT

- DEEPL\_AUTH\_KEY

    Stel uw authenticatiesleutel voor de DeepL-service in.

- OPENAI\_API\_KEY

    OpenAI-authenticatiesleutel, gebruikt door de oudere **gpty**-engines. De op `llm` gebaseerde engines lezen deze variabele ook, maar sleutels die met `llm keys set openai` zijn opgeslagen werken eveneens.

- GREPLE\_XLATE\_CACHE

    Stel de standaardcachestrategie in (zie ["CACHE OPTIONS"](#cache-options)).

# INSTALL

## CPANMINUS

    $ cpanm App::Greple::xlate

## TOOLS

Installeer het opdrachtregelprogramma voor de engine die u gebruikt: `llm` voor de engines **terra**, **gpt5** en **gpt6**, `deepl` voor DeepL en `gpty` voor de oudere GPT-engines.

[https://llm.datasette.io/](https://llm.datasette.io/)

[https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

[https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

# SEE ALSO

## MODULES

[App::Greple::xlate::llm](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm), [App::Greple::xlate::deepl](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Adeepl)

[App::dozo](https://metacpan.org/pod/App%3A%3Adozo) - Generieke Docker-runner die door xlate wordt gebruikt voor containerbewerkingen

## RELATED MODULES

- [App::Greple](https://metacpan.org/pod/App%3A%3AGreple)

    Zie de handleiding van **greple** voor meer informatie over het doeltekstpatroon. Gebruik de opties **--inside**, **--outside**, **--include** en **--exclude** om het zoekgebied te beperken.

- [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate)

    U kunt de module `-Mupdate` gebruiken om bestanden te wijzigen op basis van het resultaat van de opdracht **greple**.

- [App::sdif](https://metacpan.org/pod/App%3A%3Asdif)

    Gebruik **sdif** om de conflictmarkeringen naast elkaar weer te geven met de optie **-V**.

- [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe)

    Greple-module **stripe**, te gebruiken met de optie **--xlate-stripe**.

## RESOURCES

- [https://hub.docker.com/r/tecolicom/xlate](https://hub.docker.com/r/tecolicom/xlate)

    Docker-containerimage.

- [https://github.com/tecolicom/getoptlong](https://github.com/tecolicom/getoptlong)

    De bibliotheek `getoptlong.sh` die wordt gebruikt voor het parseren van opties in het script `xlate` en [App::dozo](https://metacpan.org/pod/App%3A%3Adozo).

- [https://llm.datasette.io/](https://llm.datasette.io/)

    De opdracht `llm` die door de engines **terra**, **gpt5** en **gpt6** wordt gebruikt om toegang te krijgen tot LLM-modellen.

- [https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

    DeepL Python-bibliotheek en CLI-opdracht.

- [https://github.com/openai/openai-python](https://github.com/openai/openai-python)

    OpenAI Python-bibliotheek

- [https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

    OpenAI-opdrachtregelinterface

## ARTICLES

- [https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250](https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250)

    Greple-module om alleen de noodzakelijke delen te vertalen en te vervangen met de DeepL API (in het Japans)

- [https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6](https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6)

    Documenten genereren in 15 talen met de DeepL API-module (in het Japans)

- [https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd](https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd)

    Docker-omgeving voor automatische vertaling met de DeepL API (in het Japans)

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright © 2023-2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
