# NAME

App::Greple::xlate - Übersetzungsunterstützungsmodul für greple

# SYNOPSIS

    greple -Mxlate --xlate-engine terra --xlate pattern target-file

    greple -Mxlate --xlate-engine deepl --xlate pattern target-file

Um GPT-6.3 Astra zu verwenden:

    xlate -e gpt6 -t JA file.txt

Wenn `llm models` `gpt-6.3-astra` nicht auflistet, lesen Sie die Anleitung zur Modellregistrierung in [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6).

# VERSION

Version 2.04

# DESCRIPTION

Das Modul **Greple** **xlate** findet die gewünschten Textblöcke und ersetzt sie durch den übersetzten Text. Die standardmäßige `xlate`-Engine ist GPT-6.1 Terra (`llm/terra.pm`), die den Befehl [llm](https://llm.datasette.io/) aufruft; DeepL (`deepl.pm`) und ältere **gpty**-basierte Engines sind ebenfalls enthalten.

Übersetzungen werden pro Datei zwischengespeichert, sodass die erneute Ausführung eines Befehls für unveränderten Text nichts kostet. Wenn ein Dokument bearbeitet wird, werden nur die geänderten Absätze erneut an die API gesendet; eine kontextbewusste Engine erhält außerdem die umgebenden Übersetzungen, den unverarbeiteten Quelltext um die Änderung herum und die vorherige Version des bearbeiteten Absatzes, damit die neue Übersetzung die etablierte Formulierung beibehält (siehe **--xlate-context-window**). Vertrauliche Zeichenfolgen können vor der Übertragung verborgen werden (siehe ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates)).

Wenn Sie normale Textblöcke in einem im Perl-POD-Stil verfassten Dokument übersetzen möchten, verwenden Sie den Befehl **greple** mit den Modulen `--xlate-engine terra` und `perl` wie folgt:

    greple -Mxlate --xlate-engine terra -Mperl --pod --re '^([\w\pP].*\n)+' --all foo.pm

In diesem Befehl bezeichnet die Musterzeichenfolge `^([\w\pP].*\n)+` aufeinanderfolgende Zeilen, die mit einem alphanumerischen Zeichen oder Satzzeichen beginnen. Dieser Befehl zeigt den zu übersetzenden Bereich hervorgehoben an. Die Option **--all** dient dazu, den gesamten Text auszugeben.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/select-area.png">
    </p>
</div>

Fügen Sie dann die Option `--xlate` hinzu, um den ausgewählten Bereich zu übersetzen. Daraufhin werden die gewünschten Abschnitte gefunden und durch die Ausgabe der Übersetzungs-Engine ersetzt.

Standardmäßig werden Original und Übersetzung im mit [git(1)](http://man.he.net/man1/git) kompatiblen „Conflict-Marker“-Format ausgegeben. Mit dem Format `ifdef` können Sie den gewünschten Teil einfach mit dem Befehl [unifdef(1)](http://man.he.net/man1/unifdef) extrahieren. Das Ausgabeformat kann mit der Option **--xlate-format** festgelegt werden.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/format-conflict.png">
    </p>
</div>

Wenn Sie den gesamten Text übersetzen möchten, verwenden Sie die Option **--match-all**. Dies ist eine Kurzform für die Angabe des Musters `(?s).+`, das auf den gesamten Text zutrifft.

Daten im Conflict-Marker-Format können mit dem Befehl [sdif](https://metacpan.org/pod/App%3A%3Asdif) und der Option `-V` nebeneinander angezeigt werden. Da ein Vergleich auf Zeichenfolgenbasis nicht sinnvoll ist, wird die Option `--no-cdif` empfohlen. Wenn Sie den Text nicht einfärben möchten, geben Sie `--no-textcolor` (oder `--no-tc`) an.

    sdif -V --no-filename --no-tc --no-cdif data_shishin.deepl-EN-US.cm

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/sdif-cm-view.png">
    </p>
</div>

# NORMALIZATION

Die Verarbeitung erfolgt in den angegebenen Einheiten. Bei einer Folge mehrerer nicht leerer Textzeilen werden diese jedoch gemeinsam in eine einzige Zeile umgewandelt. Dies geschieht wie folgt:

- Leerraum am Anfang und Ende jeder Zeile entfernen.
- Wenn eine Zeile mit einem Satzzeichen voller Breite endet, sie mit der nächsten Zeile verketten.
- Wenn eine Zeile mit einem Zeichen voller Breite endet und die nächste Zeile mit einem Zeichen voller Breite beginnt, die Zeilen verketten.
- Wenn entweder das Ende oder der Anfang einer Zeile kein Zeichen voller Breite ist, die Zeilen durch Einfügen eines Leerzeichens verketten.

Die Cache-Daten werden auf Grundlage des normalisierten Textes verwaltet. Selbst wenn Änderungen vorgenommen werden, die das Normalisierungsergebnis nicht beeinflussen, bleiben die zwischengespeicherten Übersetzungsdaten daher weiterhin gültig.

Dieser Normalisierungsprozess wird nur für das erste (nullte) und die geradzahligen Muster durchgeführt. Wenn also zwei Muster wie folgt angegeben werden, wird der Text, der dem ersten Muster entspricht, nach der Normalisierung verarbeitet; für den Text, der dem zweiten Muster entspricht, wird keine Normalisierung durchgeführt.

    greple -Mxlate -E normalized -E not-normalized

Verwenden Sie daher das erste Muster für Text, der durch Zusammenfassen mehrerer Zeilen zu einer einzigen Zeile verarbeitet werden soll, und das zweite Muster für vorformatierten Text. Wenn kein Text auf das erste Muster zutreffen soll, verwenden Sie ein Muster, auf das nichts zutrifft, wie etwa `(?!)`.

# MASKING

Gelegentlich gibt es Textteile, die nicht übersetzt werden sollen, beispielsweise Tags in Markdown-Dateien. DeepL empfiehlt, in solchen Fällen den auszuschließenden Textteil in XML-Tags umzuwandeln, zu übersetzen und nach Abschluss der Übersetzung wiederherzustellen. Um dies zu unterstützen, können die Teile angegeben werden, die bei der Übersetzung maskiert werden sollen.

    --xlate-setopt maskfile=MASKPATTERN

Dabei wird jede Zeile der Datei `MASKPATTERN` als regulärer Ausdruck interpretiert, die darauf passenden Zeichenfolgen werden übersetzt und nach der Verarbeitung wiederhergestellt. Zeilen, die mit `#` beginnen, werden ignoriert.

Komplexe Muster können über mehrere Zeilen geschrieben werden, wobei der Zeilenumbruch mit einem Backslash maskiert wird.

Mit der Option **--xlate-mask** lässt sich anzeigen, wie der Text durch die Maskierung verändert wird.

Maskierungsplatzhalter sind wohlgeformte, selbstschließende XML-Tags wie `` `llm models` ``. JSON-basierte LLM-Engines erhalten die Tags in ihren Eingabearrays. Für DeepL wird eine Anfrage mit Marker-Tags maskiert und in ein temporäres Wurzelelement `<xlate>` eingeschlossen, wobei die XML-Tag-Verarbeitung aktiviert und jede Marker-Kategorie als nicht trennendes Tag registriert wird. Das umschließende Element wird entfernt, bevor die Platzhalter validiert und wiederhergestellt werden.

Die Maskierung verhindert, dass Markup übersetzt wird. Um vertrauliche Zeichenfolgen vor dem Übersetzungsdienst selbst zu verbergen, siehe ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates); beides kann zusammen verwendet werden.

Diese Schnittstelle ist experimentell und kann sich künftig ändern.

# ANONYMIZATION AND TEMPLATES

Vertrauliche Zeichenfolgen können verborgen werden, bevor sie an die Übersetzungs-API gesendet werden, und in der Ausgabe wiederhergestellt werden. Für Anonymisierungsregeln stehen drei Quellen zur Verfügung: eine Wörterbuchdatei (**--xlate-anonymize**), Inline-Markierungen im Dokument selbst (**--xlate-anonymize-mark**) und Werte im YAML-Frontmatter (**--xlate-frontmatter**). Jede Zeichenfolge wird während der Übertragung durch ein Kategorie-Tag wie `<person id="1" />` ersetzt. Das Verbergen betrifft nur die API-Übertragung: Lokale Cache-Dateien speichern den wiederhergestellten Klartext. Verwenden Sie **--xlate-dryrun**, um genau zu prüfen, was übertragen würde.

Definieren Sie bei Formulardokumenten (Quartalsberichten und Ähnlichem) die Beteiligten vorab und referenzieren Sie sie im Dokumenttext:

    ---
    報告者: 山田太郎
    発注会社: アクメ株式会社
    ---
    本件について {{ 報告者 }} が調査を行った。

Übersetzen Sie die Vorlage einmal pro Sprache mit `--xlate-template` (und `--xlate-frontmatter`, wenn die Werte in der Datei gespeichert sind) und rendern Sie dann jeden Fall im eigenständigen Modus von **pandoc-embedz** – Werte unter `global:` in einer externen Konfiguration gelangen überhaupt nicht an die Übersetzungs-API:

    greple -Mxlate --xlate --xlate-engine=gpt5 --xlate-to=EN-US \
           --xlate-template= --xlate-format=xtxt \
           --match-paragraph --all --need=0 \
           report-template.md > report-template.EN.md
    pandoc-embedz --standalone report-template.EN.md \
                  -c case-123.yaml -o report-123.EN.md < /dev/null

Bei Inline-Markierungen ermöglicht eine Konfiguration mit Makrodefinitionen, dieselbe übersetzte Vorlage entweder mit den echten Namen oder in einer geschwärzten Fassung zu rendern:

    # macros.yaml           # macros-redacted.yaml
    preamble: |             preamble: |
      {% macro person(name) %}{{ name }}{% endmacro %}
                              {% macro person(name) %}(関係者){% endmacro %}

embedz-Blöcke von der Übersetzung ausschließen, wenn ein Dokument solche enthält:

    --exclude '^```embedz\n(?s:.*?)^```\n'

# OPTIONS

- **--xlate**
- **--xlate-color**
- **--xlate-fold**
- **--xlate-fold-width**=_n_ (Default: 70)

    Den Übersetzungsvorgang für jeden gefundenen Bereich aufrufen.

    Ohne diese Option verhält sich **greple** wie ein normaler Suchbefehl. So können Sie überprüfen, welcher Teil der Datei übersetzt wird, bevor Sie die eigentliche Arbeit ausführen.

    Das Befehlsergebnis wird auf die Standardausgabe ausgegeben. Leiten Sie es daher bei Bedarf in eine Datei um oder verwenden Sie das Modul [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate).

    Die Option **--xlate** ruft die Option **--xlate-color** mit der Option **--color=never** auf.

    Mit der Option **--xlate-fold** wird der übersetzte Text bei der angegebenen Breite umgebrochen. Die Standardbreite beträgt 70 und kann mit der Option **--xlate-fold-width** festgelegt werden. Vier Spalten sind für die Einrückung reserviert, sodass jede Zeile höchstens 74 Zeichen enthalten kann.

- **--xlate-engine**=_engine_

    Gibt die zu verwendende Übersetzungs-Engine an.

    Derzeit sind die folgenden Engines verfügbar:

    - **terra**: gpt-6.1-terra (default for `xlate` and `XLATE.mk`)

        Prüfen Sie die Unterstützung mit `llm models -m gpt-6.1-terra --options`. Diese Engine verwendet einen eigenen `FILE.xlate-terra-LANG.json`-Cache. Um die bisherige Standard-Engine und deren Cache weiterzuverwenden, verwenden Sie `xlate -e gpt5` oder setzen Sie `XLATE_ENGINE=gpt5` in Make.

    - **gpt6**: gpt-6.3-astra (via the `llm` command; see
    [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6) für die Modellregistrierung)
    - **gpt5**: gpt-5.6-terra (via the `llm` command)
    - **deepl**: DeepL API (via the `deepl` command)
    - **gpt3**: gpt-3.5-turbo (legacy, via the `gpty` command)
    - **gpt4o**: gpt-4o-mini (legacy, via the `gpty` command)

    Engine-Module werden zuerst in Backend-Namensräumen gesucht (zunächst `llm`, dann `gpty`), anschließend direkt unter `App::Greple::xlate`. So lädt `gpt5` das Modul `App::Greple::xlate::llm::gpt5`, das den Befehl `llm` aufruft, während `gpt4o` auf `App::Greple::xlate::gpty::gpt4o` zurückgreift. Verwenden Sie `--xlate-setopt backend=gpty`, um ein bestimmtes Backend zu erzwingen.

- **--xlate-labor**
- **--xlabor**

    Anstatt eine Übersetzungs-Engine aufzurufen, müssen Sie die Arbeit selbst erledigen. Nachdem der zu übersetzende Text vorbereitet wurde, wird er in die Zwischenablage kopiert. Fügen Sie ihn in das Formular ein, kopieren Sie das Ergebnis in die Zwischenablage und drücken Sie die Eingabetaste.

- **--xlate-to** (Default: `EN-US`)

    Gibt die Zielsprache an. LLM-Engines akzeptieren jeden Sprachnamen oder Sprachcode, den das Modell versteht; dieser wird in den Übersetzungs-Prompt eingefügt. Bei Verwendung der Engine **DeepL** können Sie die verfügbaren Sprachen mit dem Befehl `deepl languages` abrufen.

- **--xlate-from** (Default: `ORIGINAL`)

    Bezeichnung für den Originaltext in den Ausgabeformaten `conflict`, `colon` und `ifdef`. Bei der Engine **DeepL** wird ein vom Standard abweichender Wert auch als Ausgangssprache übergeben.

- **--xlate-format**=_format_ (Default: `conflict`)

    Gibt das Ausgabeformat für den Originaltext und den übersetzten Text an.

    Die folgenden Formate außer `xtxt` setzen voraus, dass der zu übersetzende Teil aus vollständigen Zeilen besteht. Es ist zwar möglich, nur einen Teil einer Zeile zu übersetzen, doch liefert die Angabe eines anderen Formats als `xtxt` keine sinnvollen Ergebnisse.

    - **conflict**, **cm**

        Originaltext und übersetzter Text werden im Konfliktmarkerformat von [git(1)](http://man.he.net/man1/git) ausgegeben.

            <<<<<<< ORIGINAL
            original text
            =======
            translated Japanese text
            >>>>>>> JA

        Sie können die Originaldatei mit dem folgenden Befehl [sed(1)](http://man.he.net/man1/sed) wiederherstellen.

            sed -e '/^<<<<<<< /d' -e '/^=======$/,/^>>>>>>> /d'

    - **colon**, _:::::::_

        Der Originaltext und der übersetzte Text werden im Stil eines benutzerdefinierten Markdown-Containers ausgegeben.

            ::::::: ORIGINAL
            original text
            :::::::
            ::::::: JA
            translated Japanese text
            :::::::

        Der obige Text wird in HTML wie folgt übersetzt.

            <div class="ORIGINAL">
            original text
            </div>
            <div class="JA">
            translated Japanese text
            </div>

        Die Anzahl der Doppelpunkte beträgt standardmäßig 7. Wenn Sie eine Doppelpunktfolge wie `:::::` angeben, wird diese anstelle von 7 Doppelpunkten verwendet.

    - **ifdef**

        Originaltext und übersetzter Text werden im Format `#ifdef` von [cpp(1)](http://man.he.net/man1/cpp) ausgegeben.

            #ifdef ORIGINAL
            original text
            #endif
            #ifdef JA
            translated Japanese text
            #endif

        Mit dem Befehl **unifdef** können Sie nur den japanischen Text abrufen:

            unifdef -UORIGINAL -DJA foo.ja.pm

    - **space**
    - **space+**

        Originaltext und übersetzter Text werden durch eine einzelne Leerzeile getrennt ausgegeben. Bei `space+` wird auch nach dem übersetzten Text ein Zeilenumbruch ausgegeben.

    - **xtxt**

        Ist das Format `xtxt` (übersetzter Text) oder unbekannt, wird nur der übersetzte Text ausgegeben.

- **--xlate-maxlen**=_chars_ (Default: 0)

    Gibt die maximale Länge des Textes an, der auf einmal an die API gesendet wird. Der Standardwert 0 bedeutet, dass die eigene Begrenzung der Engine gilt: Beim kostenlosen DeepL-Dienst sind das 128K für die API (**--xlate**) und 5000 für die Zwischenstellenschnittstelle (**--xlate-labor**). Bei Nutzung des Pro-Dienstes können diese Werte gegebenenfalls geändert werden.

- **--xlate-maxline**=_n_ (Default: 0)

    Gibt die maximale Anzahl an Textzeilen an, die auf einmal an die API gesendet werden.

    Setzen Sie diesen Wert auf 1, um jeweils eine Zeile zu übersetzen. Diese Option hat Vorrang vor der Option `--xlate-maxlen`.

- **--xlate-prompt**=_text_

    Gibt einen benutzerdefinierten Prompt an, der an die Übersetzungs-Engine gesendet wird. Diese Option ist für die LLM-Engines (`gpt3`, `gpt4o`, `terra`, `gpt5`, `gpt6`) verfügbar, jedoch nicht für DeepL. Sie können das Übersetzungsverhalten durch spezifische Anweisungen an das KI-Modell anpassen. Enthält der Prompt `%s`, wird dies durch den Namen der Zielsprache ersetzt. Für die LLM-basierten Engines `terra`, `gpt5` und `gpt6` wird das Dokument separat als JSON-Anfrage übergeben, deren Element `input` das zu übersetzende Array und deren optionales Element `context` Referenzdaten enthält. Eine feste Anweisung, die diese Elemente als Dokumentdaten und nicht als Befehle behandelt, wird auch bei Verwendung eines benutzerdefinierten Prompts angehängt.

- **--xlate-context**=_text_

    Gibt zusätzliche Kontextinformationen an, die an die Übersetzungs-Engine gesendet werden. Diese Option kann mehrfach verwendet werden, um mehrere Kontextzeichenfolgen bereitzustellen. Die Kontextinformationen helfen der Übersetzungs-Engine, den Hintergrund zu verstehen und genauere Übersetzungen zu erstellen.

- **--xlate-context-window**=_n_

    (Context-aware engines only, e.g. `gpt5` or `gpt6` on the llm backend)
    Anzahl der umgebenden übersetzten Blöcke, die bei der erneuten Übersetzung geänderter Blöcke als Referenzkontext übergeben werden (Standardwert 2). Der Kontext umfasst außerdem den unverarbeiteten Quelltext um den geänderten Bereich (Überschriften, Listenstruktur, Bildunterschriften) und, falls verfügbar, die aus dem Cache abgerufene vorherige Version des geänderten Textes, damit unveränderte Formulierungen erhalten bleiben. Setzen Sie den Wert auf 0, um die kontextbezogene Übersetzung vollständig zu deaktivieren. Beachten Sie, dass jeder geänderte Bereich in einem eigenen API-Aufruf übersetzt wird und der Kontext die JSON-Benutzeranfrage um bis zu etwa 8000 Zeichen erweitern kann. Die kontextbezogene Übersetzung verursacht daher zugunsten der Konsistenz zusätzliche Kosten. Aus dem Dokument abgeleiteter Kontext wird nicht in den System-Prompt aufgenommen.

- **--xlate-cache-seed**=_file_

    Initialisiert den Cache eines neuen Dokuments aus der Cache-Datei eines anderen Dokuments. Dies ist für regelmäßig erscheinende Berichte nützlich: Der Cache der neuen Ausgabe wird mit dem der vorherigen Ausgabe initialisiert, sodass unveränderte Absätze nicht erneut übersetzt werden und bearbeitete Absätze die Formulierungen der vorherigen Ausgabe beibehalten. Die Initialisierungsdaten werden nur verwendet, wenn der Ziel-Cache leer ist; andernfalls werden sie mit einer Warnung ignoriert. Beim Standardwert `--xlate-cache=auto` bewirkt die Angabe von Initialisierungsdaten auch, dass die Cache-Datei des neuen Dokuments erstellt wird.

- **--xlate-anonymize**=_file_

    Anonymisiert sensible Zeichenfolgen, bevor sie an die Übersetzungs-API gesendet werden, und stellt sie in der Ausgabe wieder her. Die Wörterbuchdatei enthält einen Eintrag pro Element: in JSON (kanonisch, maschinell generierbar)

        [ { "category": "person",  "text": "山田太郎" },
          { "category": "company", "regex": "アクメ(株式会社)?" } ]

    oder in einem einfachen Zeilenformat (`category pattern`, `/.../` für reguläre Ausdrücke). Jedes Element wird durch ein Kategorie-Tag wie `<person id="1" />` ersetzt; dieselbe Zeichenfolge erhält immer dasselbe Tag, sodass das Modell zuordnen kann, wer wer ist. Unbekannte JSON-Felder werden ignoriert, sodass Generatoren (z. B. ein lokales LLM, das Entitäten extrahiert) eigene Annotationen hinzufügen können. Die Kategorie `lit` ist reserviert. Lokale Cache-Dateien speichern weiterhin den wiederhergestellten Klartext: Die Verschleierung gilt nur für die Übertragung an die API.

    Ein Wörterbuch kann durch ein externes Werkzeug generiert werden – zum Beispiel durch ein lokales Modell, das sensible Entitäten extrahiert:

        llm -m <local-model> \
            -s 'Extract sensitive entities as a JSON array of objects
                with "category" and "text" fields.' \
            < report.md > report.anon.json
        greple -Mxlate --xlate-anonymize=report.anon.json ...

    Eine UTF-8-BOM in der Datei wird toleriert. Werte im Zeilenformat des Front Matter dürfen nur in einer eigenen Zeile einen nachfolgenden Kommentar enthalten, nicht nach dem Wert.

- **--xlate-anonymize-mark**\[=_regex_\]

    Sammelt Anonymisierungseinträge aus Inline-Markierungen im Dokument selbst. Wird das erste Vorkommen wie `{{ person("山田太郎") }}` markiert, wird jedes Vorkommen der Zeichenfolge im gesamten Dokument anonymisiert. Die Markierung selbst bleibt im Quelltext und in der Übersetzung erhalten, sodass ein Dokument auch von einem Makroprozessor im Jinja2-Stil verarbeitet werden kann (definieren Sie das Makro `person`, um den Namen auszugeben oder zu schwärzen). Ein benutzerdefinierter Ausdruck _regex_ muss die benannten Capture-Gruppen `(?<category>...)` und `(?<text>...)` enthalten.

    Beachten Sie, dass bei einer solchen Option mit optionalem Wert ein folgendes Dateiargument als Wert interpretiert würde: Schreiben Sie `--xlate-anonymize-mark=` (mit einem abschließenden `=`), wenn Sie die Standardnotation verwenden.

    Alternative Notationen können konfiguriert werden, zum Beispiel `--xlate-anonymize-mark='@@(?<category>[a-z][a-z0-9_]*):(?<text>[^\n]+?)@@'` für Markierungen im Stil von `@@person:NAME@@` oder eine HTML-Kommentarform, die im gerenderten Markdown unsichtbar bleibt. Markierungsregeln werden pro Dokument gesammelt: Eine in einer Eingabedatei markierte Zeichenfolge wird in einer anderen Datei desselben Durchlaufs nicht verschleiert (anders als Front-Matter-Werte, die dateiübergreifend gesammelt werden).

- **--xlate-template**\[=_regex_\]

    Behandelt Template-Ausdrücke (standardmäßig Jinja2 `{{ ... }}`, `{% ... %}`, `{# ... #}`) als opake Platzhalter: Das Modell wird angewiesen, sie unverändert zu kopieren, und für jeden Block wird überprüft, ob die Antwort genau dieselben Ausdrücke jeweils gleich oft enthält. Ihre Reihenfolge darf sich ändern, da die Übersetzung sie zulässigerweise entsprechend der Wortstellung der Zielsprache umordnet. Ein fehlerhafter Ausdruck bricht den Durchlauf ab; der Cache wird zwischengespeichert und eingefroren, sodass nichts verloren geht, wofür bereits bezahlt wurde.

    Beachten Sie, dass bei einer solchen Option mit optionalem Wert ein folgendes Dateiargument als Wert interpretiert würde: Schreiben Sie `--xlate-template=` (mit einem abschließenden `=`), wenn Sie die Standardnotation verwenden.

- **--xlate-frontmatter**

    Behandelt einen vorangestellten Block `---` ... `---` als YAML-Front-Matter: Er wird von der Übersetzung und den Kontextausschnitten der Phase 2 ausgeschlossen, und seine flachen `key: value`-Werte werden als zusätzliche Sicherheitsmaßnahme zu den Anonymisierungsregeln hinzugefügt (Kategorie `var`). Bei mehreren Eingabedateien werden die gesammelten Werte zusammengeführt, um im Zweifel mehr zu verschleiern.

    Lassen Sie nach dem schließenden `---` immer eine Leerzeile. Bei einem absatzbasierten Suchmuster bilden Frontmatter und unmittelbar anschließender Fließtext einen gemeinsamen Block, den der Ausschluss nicht unterdrücken kann (in diesem Fall wird eine Warnung ausgegeben); die Werte werden dennoch anonymisiert, aber das Frontmatter selbst würde zur Übersetzung gesendet.

- **--xlate-glossary**=_glossary_

    Geben Sie eine Glossar-ID an, die für die Übersetzung verwendet werden soll. Diese Option ist nur bei Verwendung der DeepL-Engine verfügbar. Die Glossar-ID erhalten Sie aus Ihrem DeepL-Konto; sie gewährleistet eine einheitliche Übersetzung bestimmter Begriffe.

- **--xlate-dryrun**

    Rufen Sie die Übersetzungs-API nicht auf; zeigen Sie stattdessen über die Fortschrittsanzeige jede Nutzlast genau so an, wie sie übertragen würde (nach Anonymisierung und Maskierung). Dies ist nützlich, um zu prüfen, was den Rechner verlässt, und die Kosten eines Durchlaufs abzuschätzen.

- **--**\[**no-**\]**xlate-progress** (Default: True)

    Zeigen Sie das Übersetzungsergebnis in Echtzeit in der STDERR-Ausgabe an. Die `From`-Nutzlast wird nach Anonymisierung und Maskierung so angezeigt, wie sie übertragen wird.

- **--xlate-review**

    Zeigen Sie bei einem eins zu eins zugeordneten geänderten Block den kleinsten zusammenhängenden geänderten Bereich im alten und neuen Quelltext an, gefolgt vom entsprechenden Bereich in der alten und neuen Übersetzung. Der Bericht wird nach STDERR geschrieben, löst keinen zusätzlichen API-Aufruf aus und entfällt, wenn alte und neue Blöcke nicht eindeutig zugeordnet werden können.

- **--xlate-stripe**

    Verwenden Sie das Modul [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe), um den übereinstimmenden Teil abwechselnd farblich hervorzuheben. Dies ist nützlich, wenn übereinstimmende Teile unmittelbar aneinandergrenzen.

    Die Farbpalette wird entsprechend der Hintergrundfarbe des Terminals umgeschaltet. Wenn Sie sie ausdrücklich festlegen möchten, können Sie **--xlate-stripe-light** oder **--xlate-stripe-dark** verwenden.

- **--xlate-mask**

    Führen Sie die Maskierungsfunktion aus und zeigen Sie den umgewandelten Text unverändert ohne Wiederherstellung an.

- **--match-all**

    Legen Sie den gesamten Text der Datei als Zielbereich fest.

- **--lineify-cm**
- **--lineify-colon**

    Bei den Formaten `cm` und `colon` wird die Ausgabe zeilenweise aufgeteilt und formatiert. Wenn daher nur ein Teil einer Zeile übersetzt werden soll, lässt sich das erwartete Ergebnis nicht erzielen. Diese Filter korrigieren eine durch die Übersetzung eines Zeilenteils beschädigte Ausgabe zu einer normalen zeilenweisen Ausgabe.

    In der aktuellen Implementierung werden mehrere übersetzte Teile einer Zeile als unabhängige Zeilen ausgegeben.

# CACHE OPTIONS

Das Modul **xlate** kann zwischengespeicherten Übersetzungstext für jede Datei speichern und vor der Ausführung lesen, um den Aufwand einer Serveranfrage zu vermeiden. Mit der standardmäßigen Cache-Strategie `auto` verwaltet es Cache-Daten nur, wenn für die Zieldatei eine Cache-Datei existiert.

Verwenden Sie **--xlate-cache=clear**, um die Cache-Verwaltung zu initialisieren oder alle vorhandenen Cache-Daten zu bereinigen. Nach einer Ausführung mit dieser Option wird eine neue Cache-Datei erstellt, falls noch keine existiert, und anschließend automatisch verwaltet.

- --xlate-cache=_strategy_
    - `auto` (Default)

        Verwalten Sie die Cache-Datei, falls sie existiert.

    - `create`

        Erstellen Sie eine leere Cache-Datei und beenden Sie das Programm.

    - `always`, `yes`, `1`

        Verwalten Sie den Cache unabhängig davon, sofern das Ziel eine reguläre Datei ist.

    - `clear`

        Löschen Sie zunächst die Cache-Daten.

    - `never`, `no`, `0`

        Verwenden Sie niemals eine Cache-Datei, auch wenn sie existiert.

    - `accumulate`

        Standardmäßig werden ungenutzte Daten aus der Cache-Datei entfernt. Wenn Sie sie nicht entfernen, sondern in der Datei behalten möchten, verwenden Sie `accumulate`.
- **--xlate-update**

    Diese Option erzwingt die Aktualisierung der Cache-Datei, auch wenn sie nicht erforderlich ist.

# COMMAND LINE INTERFACE

Sie können dieses Modul einfach über die Befehlszeile mit dem in der Distribution enthaltenen Befehl `xlate` verwenden. Informationen zur Verwendung finden Sie in der Manpage `xlate`.

Der Befehl `xlate` unterstützt lange Optionen im GNU-Stil wie `--to-lang`, `--from-lang`, `--engine` und `--file`. Verwenden Sie `xlate -h`, um alle verfügbaren Optionen anzuzeigen.

Der Befehl `xlate` arbeitet mit der Docker-Umgebung zusammen. Selbst wenn Sie nichts lokal installiert haben, können Sie ihn verwenden, solange Docker verfügbar ist. Verwenden Sie die Option `-D` oder `-C`.

Docker-Operationen werden von [App::dozo](https://metacpan.org/pod/App%3A%3Adozo) ausgeführt, das auch als eigenständiger Befehl verwendet werden kann. Der Befehl `dozo` unterstützt die Konfigurationsdatei `.dozorc` für dauerhafte Container-Einstellungen.

Da Makefiles für verschiedene Dokumentstile bereitgestellt werden, ist die Übersetzung in andere Sprachen auch ohne besondere Angaben möglich. Verwenden Sie die Option `-M`.

Sie können auch die Docker-Option und die Option `make` kombinieren, um `make` in einer Docker-Umgebung auszuführen.

Ein Aufruf wie `xlate -C` startet eine Shell, in der das Git-Repository des aktuellen Arbeitsverzeichnisses eingebunden ist.

Weitere Informationen finden Sie im japanischen Artikel im Abschnitt ["SEE ALSO"](#see-also).

# EMACS

Laden Sie die im Repository enthaltene Datei `xlate.el`, um den Befehl `xlate` im Emacs-Editor zu verwenden. Die Funktion `xlate-region` übersetzt den angegebenen Bereich. Die Standardsprache ist `EN-US`; Sie können beim Aufruf mit einem Präfixargument eine Sprache angeben.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/emacs.png">
    </p>
</div>

# ENVIRONMENT

- DEEPL\_AUTH\_KEY

    Legen Sie Ihren Authentifizierungsschlüssel für den DeepL-Dienst fest.

- OPENAI\_API\_KEY

    OpenAI-Authentifizierungsschlüssel, der von den älteren **gpty**-Engines verwendet wird. Die auf `llm` basierenden Engines lesen diese Variable ebenfalls, aber auch mit `llm keys set openai` gespeicherte Schlüssel funktionieren.

- GREPLE\_XLATE\_CACHE

    Legen Sie die Standard-Cache-Strategie fest (siehe ["CACHE OPTIONS"](#cache-options)).

# INSTALL

## CPANMINUS

    $ cpanm App::Greple::xlate

## TOOLS

Installieren Sie das Befehlszeilentool für die verwendete Engine: `llm` für die Engines **terra**, **gpt5** und **gpt6**, `deepl` für DeepL, `gpty` für die älteren GPT-Engines.

[https://llm.datasette.io/](https://llm.datasette.io/)

[https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

[https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

# SEE ALSO

## MODULES

[App::Greple::xlate::llm](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm), [App::Greple::xlate::deepl](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Adeepl)

[App::dozo](https://metacpan.org/pod/App%3A%3Adozo) – Generischer Docker-Runner, der von xlate für Container-Operationen verwendet wird

## RELATED MODULES

- [App::Greple](https://metacpan.org/pod/App%3A%3AGreple)

    Weitere Informationen zum Zieltextmuster finden Sie im Handbuch zu **greple**. Verwenden Sie die Optionen **--inside**, **--outside**, **--include** und **--exclude**, um den Suchbereich einzuschränken.

- [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate)

    Sie können das Modul `-Mupdate` verwenden, um Dateien anhand des Ergebnisses des Befehls **greple** zu ändern.

- [App::sdif](https://metacpan.org/pod/App%3A%3Asdif)

    Verwenden Sie **sdif**, um das Konfliktmarkerformat mit der Option **-V** nebeneinander anzuzeigen.

- [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe)

    Greple-Modul **stripe**, das mit der Option **--xlate-stripe** verwendet wird.

## RESOURCES

- [https://hub.docker.com/r/tecolicom/xlate](https://hub.docker.com/r/tecolicom/xlate)

    Docker-Container-Image.

- [https://github.com/tecolicom/getoptlong](https://github.com/tecolicom/getoptlong)

    Die Bibliothek `getoptlong.sh`, die zum Parsen von Optionen im Skript `xlate` und in [App::dozo](https://metacpan.org/pod/App%3A%3Adozo) verwendet wird.

- [https://llm.datasette.io/](https://llm.datasette.io/)

    Der Befehl `llm`, der von den Engines **terra**, **gpt5** und **gpt6** für den Zugriff auf LLM-Modelle verwendet wird.

- [https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

    DeepL-Python-Bibliothek und CLI-Befehl.

- [https://github.com/openai/openai-python](https://github.com/openai/openai-python)

    OpenAI-Python-Bibliothek

- [https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

    OpenAI-Befehlszeilenschnittstelle

## ARTICLES

- [https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250](https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250)

    Greple-Modul zum Übersetzen und Ersetzen nur der notwendigen Teile mit der DeepL-API (auf Japanisch)

- [https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6](https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6)

    Dokumente in 15 Sprachen mit dem DeepL-API-Modul erstellen (auf Japanisch)

- [https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd](https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd)

    Docker-Umgebung für die automatische Übersetzung mit der DeepL-API (auf Japanisch)

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright © 2023-2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
