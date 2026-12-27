# NAME

App::Greple::xlate - modul de suport pentru traducere pentru greple

# SYNOPSIS

    greple -Mxlate --xlate-engine terra --xlate pattern target-file

    greple -Mxlate --xlate-engine deepl --xlate pattern target-file

Pentru a utiliza GPT-6.3 Astra:

    xlate -e gpt6 -t JA file.txt

Dacă `llm models` nu listează `gpt-6.3-astra`, consultați instrucțiunile de înregistrare a modelului din [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6).

# VERSION

Version 2.04

# DESCRIPTION

Modulul **Greple** **xlate** găsește blocurile de text dorite și le înlocuiește cu textul tradus. Motorul `xlate` implicit este GPT-6.1 Terra (`llm/terra.pm`), care apelează comanda [llm](https://llm.datasette.io/); sunt incluse și DeepL (`deepl.pm`), precum și motoare mai vechi bazate pe **gpty**.

Traducerile sunt stocate în cache pentru fiecare fișier, astfel încât rularea din nou a unei comenzi nu implică niciun cost pentru textul nemodificat. Când un document este editat, numai paragrafele modificate sunt trimise din nou către API; un motor care ține cont de context primește și traducerile din jur, textul sursă brut din jurul modificării și versiunea anterioară a paragrafului editat, astfel încât noua traducere să păstreze formulările stabilite (consultați **--xlate-context-window**). Șirurile sensibile pot fi ascunse înainte de transmitere (consultați ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates)).

Dacă doriți să traduceți blocuri de text obișnuite dintr-un document scris în stilul POD al Perl, utilizați comanda **greple** cu modulele `--xlate-engine terra` și `perl`, astfel:

    greple -Mxlate --xlate-engine terra -Mperl --pod --re '^([\w\pP].*\n)+' --all foo.pm

În această comandă, șirul de tipar `^([\w\pP].*\n)+` desemnează linii consecutive care încep cu un caracter alfanumeric sau cu un semn de punctuație. Această comandă afișează evidențiată zona care urmează să fie tradusă. Opțiunea **--all** este utilizată pentru a afișa întregul text.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/select-area.png">
    </p>
</div>

Apoi adăugați opțiunea `--xlate` pentru a traduce zona selectată. Aceasta va găsi secțiunile dorite și le va înlocui cu rezultatul motorului de traducere.

În mod implicit, textul original și cel tradus sunt afișate în formatul „conflict marker”, compatibil cu [git(1)](http://man.he.net/man1/git). Utilizând formatul `ifdef`, puteți obține cu ușurință partea dorită prin comanda [unifdef(1)](http://man.he.net/man1/unifdef). Formatul de ieșire poate fi specificat prin opțiunea **--xlate-format**.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/format-conflict.png">
    </p>
</div>

Dacă doriți să traduceți întregul text, utilizați opțiunea **--match-all**. Aceasta este o prescurtare pentru specificarea tiparului `(?s).+`, care corespunde întregului text.

Datele în format „conflict marker” pot fi vizualizate alăturat cu ajutorul comenzii [sdif](https://metacpan.org/pod/App%3A%3Asdif) și al opțiunii `-V`. Deoarece nu are sens să se compare șir cu șir, se recomandă opțiunea `--no-cdif`. Dacă nu aveți nevoie de colorarea textului, specificați `--no-textcolor` (sau `--no-tc`).

    sdif -V --no-filename --no-tc --no-cdif data_shishin.deepl-EN-US.cm

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/sdif-cm-view.png">
    </p>
</div>

# NORMALIZATION

Procesarea se efectuează în unitățile specificate, dar, în cazul unei secvențe de mai multe linii de text nevide, acestea sunt convertite împreună într-o singură linie. Această operațiune se efectuează după cum urmează:

- Eliminați spațiile albe de la începutul și sfârșitul fiecărei linii.
- Dacă o linie se termină cu un semn de punctuație de lățime completă, concatenați-o cu linia următoare.
- Dacă o linie se termină cu un caracter de lățime completă și linia următoare începe cu un caracter de lățime completă, concatenați liniile.
- Dacă sfârșitul unei linii sau începutul liniei următoare nu este un caracter de lățime completă, concatenați liniile inserând un spațiu.

Datele din cache sunt gestionate pe baza textului normalizat, astfel încât, chiar dacă se fac modificări care nu afectează rezultatele normalizării, datele de traducere din cache rămân valabile.

Acest proces de normalizare este efectuat numai pentru primul tipar (cu indicele 0) și pentru tiparele cu indice par. Astfel, dacă sunt specificate două tipare după cum urmează, textul care corespunde primului tipar va fi procesat după normalizare, iar textul care corespunde celui de-al doilea tipar nu va fi normalizat.

    greple -Mxlate -E normalized -E not-normalized

Prin urmare, utilizați primul tipar pentru textul care trebuie procesat prin combinarea mai multor rânduri într-unul singur și al doilea tipar pentru textul preformatat. Dacă nu există text care să corespundă primului tipar, utilizați un tipar care nu corespunde niciunui text, precum `(?!)`.

# MASKING

Uneori, există porțiuni de text pe care nu doriți să le traduceți. De exemplu, etichetele din fișierele Markdown. DeepL sugerează ca, în astfel de cazuri, porțiunea de text care trebuie exclusă să fie convertită în etichete XML, tradusă și apoi restaurată după finalizarea traducerii. În acest scop, se pot specifica porțiunile care trebuie mascate pentru a nu fi traduse.

    --xlate-setopt maskfile=MASKPATTERN

Aceasta va interpreta fiecare rând al fișierului `MASKPATTERN` ca expresie regulată, va traduce șirurile care corespund acesteia și le va restaura după procesare. Rândurile care încep cu `#` sunt ignorate.

Un tipar complex poate fi scris pe mai multe rânduri, folosind o bară oblică inversă pentru a eluda caracterul de sfârșit de rând.

Modul în care este transformat textul prin mascare poate fi observat cu opțiunea **--xlate-mask**.

Substituenții de mascare sunt etichete XML autoînchise, corect formate, precum `` `llm models` ``. Motoarele LLM bazate pe JSON primesc etichetele în tablourile de intrare. Pentru DeepL, o cerere care conține etichete de marcaj este eludată și încadrată într-un element rădăcină temporar `<xlate>`, cu procesarea etichetelor XML activată și fiecare categorie de marcaje înregistrată ca etichetă fără separare. Elementul de încadrare este eliminat înainte ca substituenții să fie validați și restaurați.

Mascarea împiedică traducerea marcajelor. Pentru a ascunde șirurile sensibile de serviciul de traducere însuși, consultați ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates); ambele pot fi utilizate împreună.

Această interfață este experimentală și poate fi modificată în viitor.

# ANONYMIZATION AND TEMPLATES

Șirurile sensibile pot fi ascunse înainte de a fi trimise către API-ul de traducere și restaurate în rezultatul final. Sunt disponibile trei surse de reguli de anonimizare: un fișier dicționar (**--xlate-anonymize**), marcaje inline în documentul însuși (**--xlate-anonymize-mark**) și valori din antetul YAML (**--xlate-frontmatter**). Fiecare șir este înlocuit cu o etichetă de categorie precum `<person id="1" />` în timpul transmiterii. Ascunderea vizează numai transmiterea către API: fișierele cache locale stochează textul simplu restaurat. Utilizați **--xlate-dryrun** pentru a verifica exact ce ar fi transmis.

Pentru documentele tipizate (rapoarte trimestriale și altele asemenea), definiți actorii în prealabil și faceți referire la ei în corpul documentului:

    ---
    報告者: 山田太郎
    発注会社: アクメ株式会社
    ---
    本件について {{ 報告者 }} が調査を行った。

Traduceți șablonul o singură dată pentru fiecare limbă cu `--xlate-template` (și `--xlate-frontmatter` când valorile sunt păstrate în fișier), apoi generați fiecare caz cu **pandoc-embedz** în modul autonom -- valorile de sub `global:` dintr-o configurație externă nu ajung deloc la API-ul de traducere:

    greple -Mxlate --xlate --xlate-engine=gpt5 --xlate-to=EN-US \
           --xlate-template= --xlate-format=xtxt \
           --match-paragraph --all --need=0 \
           report-template.md > report-template.EN.md
    pandoc-embedz --standalone report-template.EN.md \
                  -c case-123.yaml -o report-123.EN.md < /dev/null

Pentru marcajele inline, furnizarea unei configurații cu definiții de macrocomenzi permite ca același șablon tradus să fie generat fie cu numele reale, fie într-o versiune redactată:

    # macros.yaml           # macros-redacted.yaml
    preamble: |             preamble: |
      {% macro person(name) %}{{ name }}{% endmacro %}
                              {% macro person(name) %}(関係者){% endmacro %}

Excludeți blocurile embedz de la traducere atunci când un document le conține:

    --exclude '^```embedz\n(?s:.*?)^```\n'

# OPTIONS

- **--xlate**
- **--xlate-color**
- **--xlate-fold**
- **--xlate-fold-width**=_n_ (Default: 70)

    Invocă procesul de traducere pentru fiecare zonă corespunzătoare.

    Fără această opțiune, **greple** se comportă ca o comandă de căutare obișnuită. Astfel, puteți verifica ce parte a fișierului va fi tradusă înainte de a începe traducerea propriu-zisă.

    Rezultatul comenzii este trimis la ieșirea standard, așadar redirecționați-l către un fișier dacă este necesar sau luați în considerare utilizarea modulului [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate).

    Opțiunea **--xlate** apelează opțiunea **--xlate-color** împreună cu opțiunea **--color=never**.

    Cu opțiunea **--xlate-fold**, textul convertit este împărțit în linii la lățimea specificată. Lățimea implicită este de 70 și poate fi stabilită prin opțiunea **--xlate-fold-width**. Patru coloane sunt rezervate pentru operația de îmbinare, astfel încât fiecare linie poate conține cel mult 74 de caractere.

- **--xlate-engine**=_engine_

    Specifică motorul de traducere care va fi utilizat.

    În prezent, sunt disponibile următoarele motoare

    - **terra**: gpt-6.1-terra (default for `xlate` and `XLATE.mk`)

        Verificați suportul cu `llm models -m gpt-6.1-terra --options`. Acest motor utilizează un cache `FILE.xlate-terra-LANG.json` separat. Pentru a reutiliza motorul implicit anterior și cache-ul său, utilizați `xlate -e gpt5` sau setați `XLATE_ENGINE=gpt5` în Make.

    - **gpt6**: gpt-6.3-astra (via the `llm` command; see
    [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6) pentru înregistrarea modelului)
    - **gpt5**: gpt-5.6-terra (via the `llm` command)
    - **deepl**: DeepL API (via the `deepl` command)
    - **gpt3**: gpt-3.5-turbo (legacy, via the `gpty` command)
    - **gpt4o**: gpt-4o-mini (legacy, via the `gpty` command)

    Modulele de motor sunt căutate mai întâi în spațiile de nume ale backendurilor (`llm`, apoi `gpty`), apoi direct sub `App::Greple::xlate`. Astfel, `gpt5` încarcă `App::Greple::xlate::llm::gpt5`, care apelează comanda `llm`, în timp ce `gpt4o` recurge la `App::Greple::xlate::gpty::gpt4o`. Utilizați `--xlate-setopt backend=gpty` pentru a impune un anumit backend.

- **--xlate-labor**
- **--xlabor**

    În locul apelării motorului de traducere, se așteaptă ca dumneavoastră să efectuați traducerea. După pregătirea textului de tradus, acesta este copiat în clipboard. Trebuie să îl lipiți în formular, să copiați rezultatul în clipboard și să apăsați Enter.

- **--xlate-to** (Default: `EN-US`)

    Specifică limba țintă. Motoarele LLM acceptă orice nume sau cod de limbă pe care modelul îl înțelege; acesta este interpolat în promptul de traducere. Puteți obține limbile disponibile cu comanda `deepl languages` atunci când utilizați motorul **DeepL**.

- **--xlate-from** (Default: `ORIGINAL`)

    Eticheta utilizată pentru textul original în formatele de ieșire `conflict`, `colon` și `ifdef`. Cu motorul **DeepL**, o valoare diferită de cea implicită este transmisă și ca limbă sursă.

- **--xlate-format**=_format_ (Default: `conflict`)

    Specifică formatul de ieșire pentru textul original și cel tradus.

    Următoarele formate, altele decât `xtxt`, presupun că partea de tradus este o colecție de linii. De fapt, este posibil să traduceți doar o porțiune a unei linii, dar specificarea unui alt format decât `xtxt` nu va produce rezultate semnificative.

    - **conflict**, **cm**

        Textul original și cel convertit sunt afișate în formatul de marcatori de conflict [git(1)](http://man.he.net/man1/git).

            <<<<<<< ORIGINAL
            original text
            =======
            translated Japanese text
            >>>>>>> JA

        Puteți recupera fișierul original cu următoarea comandă [sed(1)](http://man.he.net/man1/sed).

            sed -e '/^<<<<<<< /d' -e '/^=======$/,/^>>>>>>> /d'

    - **colon**, _:::::::_

        Textul original și cel tradus sunt afișate în stilul containerelor personalizate Markdown.

            ::::::: ORIGINAL
            original text
            :::::::
            ::::::: JA
            translated Japanese text
            :::::::

        Textul de mai sus va fi transformat în următorul cod HTML.

            <div class="ORIGINAL">
            original text
            </div>
            <div class="JA">
            translated Japanese text
            </div>

        Numărul implicit de semne două puncte este 7. Dacă specificați o secvență de semne două puncte precum `:::::`, aceasta este utilizată în locul celor 7 semne două puncte.

    - **ifdef**

        Textul original și cel convertit sunt afișate în formatul [cpp(1)](http://man.he.net/man1/cpp) `#ifdef`.

            #ifdef ORIGINAL
            original text
            #endif
            #ifdef JA
            translated Japanese text
            #endif

        Puteți obține doar textul japonez cu comanda **unifdef**:

            unifdef -UORIGINAL -DJA foo.ja.pm

    - **space**
    - **space+**

        Textul original și cel convertit sunt afișate separate printr-un singur rând gol. Pentru `space+`, este afișat și un rând nou după textul convertit.

    - **xtxt**

        Dacă formatul este `xtxt` (text tradus) sau necunoscut, este afișat doar textul tradus.

- **--xlate-maxlen**=_chars_ (Default: 0)

    Specifică lungimea maximă a textului trimis la API într-o singură solicitare. Valoarea implicită 0 înseamnă limita proprie a motorului: pentru serviciul DeepL cu cont gratuit, aceasta este de 128K pentru API (**--xlate**) și de 5000 pentru interfața clipboard (**--xlate-labor**). Aceste valori pot fi modificate dacă utilizați serviciul Pro.

- **--xlate-maxline**=_n_ (Default: 0)

    Specifică numărul maxim de rânduri de text trimise la API într-o singură solicitare.

    Setați această valoare la 1 dacă doriți să traduceți câte un rând. Această opțiune are prioritate față de opțiunea `--xlate-maxlen`.

- **--xlate-prompt**=_text_

    Specifică un prompt personalizat care va fi trimis motorului de traducere. Această opțiune este disponibilă pentru motoarele LLM (`gpt3`, `gpt4o`, `terra`, `gpt5`, `gpt6`), dar nu și pentru DeepL. Puteți personaliza comportamentul traducerii furnizând instrucțiuni specifice modelului AI. Dacă promptul conține `%s`, acesta va fi înlocuit cu numele limbii țintă. Pentru motoarele bazate pe LLM `terra`, `gpt5` și `gpt6`, documentul este furnizat separat ca o cerere JSON al cărei membru `input` este tabloul de tradus și al cărei membru opțional `context` conține date de referință. O instrucțiune fixă care tratează acești membri ca date ale documentului, nu drept comenzi, este adăugată chiar și atunci când se utilizează un prompt personalizat.

- **--xlate-context**=_text_

    Specifică informații contextuale suplimentare care vor fi trimise motorului de traducere. Această opțiune poate fi utilizată de mai multe ori pentru a furniza mai multe șiruri de context. Informațiile contextuale ajută motorul de traducere să înțeleagă contextul și să producă traduceri mai precise.

- **--xlate-context-window**=_n_

    (Context-aware engines only, e.g. `gpt5` or `gpt6` on the llm backend)
    Numărul de blocuri traduse din vecinătate transmise ca referință contextuală la retraducerea blocurilor modificate (implicit 2). Contextul include și textul sursă brut din jurul regiunii modificate (titluri, structura listelor, legende) și, când este disponibilă, versiunea anterioară a textului modificat, recuperată din cache, astfel încât formulările nemodificate să fie păstrate. Setați la 0 pentru a dezactiva complet traducerea contextuală. Rețineți că fiecare regiune modificată este tradusă într-un apel API separat, iar contextul poate adăuga până la aproximativ 8000 de caractere la cererea JSON a utilizatorului, astfel încât traducerea contextuală implică un cost suplimentar în schimbul consecvenței. Contextul derivat din document nu este inclus în promptul de sistem.

- **--xlate-cache-seed**=_file_

    Inițializează cache-ul unui document nou din fișierul cache al altui document. Util pentru rapoarte periodice: inițializați cache-ul noii ediții cu cel al ediției anterioare, astfel încât paragrafele nemodificate să nu fie retraduse, iar cele editate să păstreze formulările ediției anterioare. Cache-ul sursă este utilizat numai când cache-ul țintă este gol; în caz contrar, este ignorat și se emite un avertisment. Cu valoarea implicită `--xlate-cache=auto`, specificarea unui cache sursă implică și crearea fișierului cache al noului document.

- **--xlate-anonymize**=_file_

    Anonimizează șirurile sensibile înainte de a le trimite către API-ul de traducere și le restabilește în rezultat. Fișierul dicționar conține câte o intrare pentru fiecare element: în JSON (canonic, care poate fi generat automat)

        [ { "category": "person",  "text": "山田太郎" },
          { "category": "company", "regex": "アクメ(株式会社)?" } ]

    sau într-un format simplu, bazat pe linii (`category pattern`, `/.../` pentru expresii regulate). Fiecare element este înlocuit cu o etichetă de categorie precum `<person id="1" />`; același șir primește întotdeauna aceeași etichetă, astfel încât modelul să poată distinge cine este cine. Câmpurile JSON necunoscute sunt ignorate, astfel încât generatoarele (de exemplu, un LLM local care extrage entități) pot adăuga propriile adnotări. Categoria `lit` este rezervată. Fișierele cache locale stochează în continuare textul simplu restabilit: ascunderea vizează numai transmiterea către API.

    Un dicționar poate fi generat de un instrument extern -- de exemplu, un model local care extrage entități sensibile:

        llm -m <local-model> \
            -s 'Extract sensitive entities as a JSON array of objects
                with "category" and "text" fields.' \
            < report.md > report.anon.json
        greple -Mxlate --xlate-anonymize=report.anon.json ...

    Este acceptat un BOM UTF-8 în fișier. În formatul front matter bazat pe linii, un comentariu poate apărea numai pe o linie proprie, nu după valoare.

- **--xlate-anonymize-mark**\[=_regex_\]

    Colectează intrările de anonimizare din marcajele inline din document. Marcați prima apariție ca `{{ person("山田太郎") }}`, iar fiecare apariție a șirului în întregul document este anonimizată. Marcajul rămâne în sursă și în traducere, astfel încât documentul poate fi procesat și de un procesor de macrocomenzi de tip Jinja2 (definiți macrocomanda `person` pentru a afișa sau a masca numele). Un _regex_ personalizat trebuie să conțină capturile denumite `(?<category>...)` și `(?<text>...)`.

    Rețineți că, pentru o astfel de opțiune cu valoare opțională, un argument de fișier care urmează ar fi considerat drept valoare: scrieți `--xlate-anonymize-mark=` (cu un `=` la sfârșit) când utilizați notația implicită.

    Pot fi configurate notații alternative, de exemplu `--xlate-anonymize-mark='@@(?<category>[a-z][a-z0-9_]*):(?<text>[^\n]+?)@@'` pentru marcaje de tip `@@person:NAME@@` sau o formă de comentariu HTML care rămâne invizibilă în Markdown-ul randat. Regulile de marcare sunt colectate separat pentru fiecare document: un șir marcat într-un fișier de intrare nu este ascuns într-un alt fișier din aceeași rulare (spre deosebire de valorile front matter, care se acumulează între fișiere).

- **--xlate-template**\[=_regex_\]

    Tratează expresiile de șablon (implicit: Jinja2 `{{ ... }}`, `{% ... %}`, `{# ... #}`) ca substituenți opaci: instruiește modelul să le copieze nemodificate și verifică, pentru fiecare bloc, că răspunsul conține exact aceleași expresii, fiecare de același număr de ori. Ordinea lor se poate schimba, deoarece traducerea le reordonează în mod legitim pentru a respecta ordinea cuvintelor în limba țintă. O expresie deteriorată întrerupe rularea; memoria cache este salvată într-un punct de control și înghețată, astfel încât nimic din ceea ce a fost plătit să nu se piardă.

    Rețineți că, pentru o astfel de opțiune cu valoare opțională, un argument de fișier care urmează ar fi considerat drept valoare: scrieți `--xlate-template=` (cu un `=` la sfârșit) când utilizați notația implicită.

- **--xlate-frontmatter**

    Tratează un bloc `---` ... `---` de la început ca front matter YAML: îl exclude din traducere și din fragmentele de context din faza a doua și adaugă valorile sale nenestate `key: value` la regulile de anonimizare (categoria `var`), ca măsură de siguranță. În cazul mai multor fișiere de intrare, valorile colectate se acumulează (optând pentru ascundere în caz de incertitudine).

    Lăsați întotdeauna un rând gol după `---` de închidere. Cu un șablon de potrivire de tip paragraf, o secțiune preliminară urmată imediat de textul corpului formează un singur bloc care le cuprinde pe ambele și pe care excluderea nu îl poate elimina (în acest caz se afișează un avertisment); valorile sunt totuși anonimizate, dar secțiunea preliminară în sine ar fi trimisă pentru traducere.

- **--xlate-glossary**=_glossary_

    Specificați un ID de glosar care să fie utilizat pentru traducere. Această opțiune este disponibilă numai când se utilizează motorul DeepL. ID-ul glosarului trebuie obținut din contul DeepL și asigură traducerea consecventă a anumitor termeni.

- **--xlate-dryrun**

    Nu apelați API-ul de traducere; în schimb, afișați în indicatorul de progres fiecare conținut exact așa cum ar fi transmis (după anonimizare și mascare). Este util pentru a verifica ce părăsește calculatorul și pentru a estima costul unei rulări.

- **--**\[**no-**\]**xlate-progress** (Default: True)

    Vizualizați rezultatul traducerii în timp real în ieșirea STDERR. Conținutul `From` este afișat așa cum este transmis, după anonimizare și mascare.

- **--xlate-review**

    Pentru un bloc modificat cu o corespondență unu-la-unu, afișați cea mai mică secvență contiguă modificată din sursa veche și cea nouă, urmată de secvența corespunzătoare din traducerea veche și cea nouă. Raportul este scris în STDERR, nu se efectuează niciun apel API suplimentar, iar raportul este omis când blocurile vechi și noi nu pot fi asociate fără ambiguitate.

- **--xlate-stripe**

    Utilizați modulul [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe) pentru a afișa părțile potrivite cu benzi alternante. Acest lucru este util când părțile potrivite sunt alăturate.

    Paleta de culori este schimbată în funcție de culoarea de fundal a terminalului. Dacă doriți să o specificați explicit, puteți utiliza **--xlate-stripe-light** sau **--xlate-stripe-dark**.

- **--xlate-mask**

    Aplicați funcția de mascare și afișați textul convertit ca atare, fără restaurare.

- **--match-all**

    Setați întregul text al fișierului ca zonă țintă.

- **--lineify-cm**
- **--lineify-colon**

    În cazul formatelor `cm` și `colon`, ieșirea este împărțită și formatată rând cu rând. Prin urmare, dacă trebuie tradusă doar o parte a unui rând, rezultatul așteptat nu poate fi obținut. Aceste filtre corectează ieșirea deteriorată prin traducerea unei părți a unui rând, transformând-o în ieșire normală, rând cu rând.

    În implementarea actuală, dacă sunt traduse mai multe părți ale unui rând, acestea sunt afișate ca rânduri separate.

# CACHE OPTIONS

Modulul **xlate** poate stoca în cache textul traducerii pentru fiecare fișier și îl poate citi înainte de execuție, eliminând astfel costul suplimentar al interogării serverului. Cu strategia implicită de cache `auto`, acesta menține datele în cache numai când există un fișier cache pentru fișierul țintă.

Utilizați **--xlate-cache=clear** pentru a iniția gestionarea cache-ului sau pentru a șterge toate datele existente din cache. După o execuție cu această opțiune, va fi creat un fișier cache nou dacă nu există deja unul, iar apoi acesta va fi menținut automat.

- --xlate-cache=_strategy_
    - `auto` (Default)

        Mențineți fișierul cache dacă există.

    - `create`

        Creați un fișier cache gol și încheiați execuția.

    - `always`, `yes`, `1`

        Mențineți cache-ul în orice caz, atât timp cât ținta este un fișier obișnuit.

    - `clear`

        Ștergeți mai întâi datele din cache.

    - `never`, `no`, `0`

        Nu utilizați niciodată fișierul cache, chiar dacă există.

    - `accumulate`

        În mod implicit, datele neutilizate sunt eliminate din fișierul cache. Dacă nu doriți să le eliminați și vreți să le păstrați în fișier, utilizați `accumulate`.
- **--xlate-update**

    Această opțiune forțează actualizarea fișierului cache chiar și atunci când nu este necesar.

# COMMAND LINE INTERFACE

Puteți utiliza cu ușurință acest modul din linia de comandă folosind comanda `xlate` inclusă în distribuție. Consultați pagina de manual `xlate` pentru instrucțiuni de utilizare.

Comanda `xlate` acceptă opțiuni lungi în stil GNU, precum `--to-lang`, `--from-lang`, `--engine` și `--file`. Utilizați `xlate -h` pentru a vedea toate opțiunile disponibile.

Comanda `xlate` funcționează împreună cu mediul Docker, astfel încât o puteți utiliza chiar dacă nu aveți nimic instalat local, atât timp cât Docker este disponibil. Utilizați opțiunea `-D` sau `-C`.

Operațiunile Docker sunt gestionate de [App::dozo](https://metacpan.org/pod/App%3A%3Adozo), care poate fi utilizat și ca o comandă independentă. Comanda `dozo` acceptă fișierul de configurare `.dozorc` pentru setări persistente ale containerului.

De asemenea, deoarece sunt furnizate fișiere makefile pentru diverse stiluri de documente, traducerea în alte limbi este posibilă fără specificații speciale. Utilizați opțiunea `-M`.

Puteți combina și opțiunile Docker și `make`, astfel încât să puteți rula `make` într-un mediu Docker.

Rularea unei comenzi precum `xlate -C` va lansa un shell cu depozitul git de lucru curent montat.

Pentru detalii, citiți articolul în japoneză din secțiunea ["SEE ALSO"](#see-also).

# EMACS

Încărcați fișierul `xlate.el` inclus în depozit pentru a utiliza comanda `xlate` din editorul Emacs. Funcția `xlate-region` traduce regiunea specificată. Limba implicită este `EN-US` și puteți specifica limba apelând funcția cu un argument prefix.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/emacs.png">
    </p>
</div>

# ENVIRONMENT

- DEEPL\_AUTH\_KEY

    Setați cheia de autentificare pentru serviciul DeepL.

- OPENAI\_API\_KEY

    Cheia de autentificare OpenAI, utilizată de motoarele **gpty** vechi. Motoarele bazate pe `llm` citesc și ele această variabilă, dar funcționează și cheile stocate cu `llm keys set openai`.

- GREPLE\_XLATE\_CACHE

    Setați strategia implicită de cache (consultați ["CACHE OPTIONS"](#cache-options)).

# INSTALL

## CPANMINUS

    $ cpanm App::Greple::xlate

## TOOLS

Instalați instrumentul de linie de comandă pentru motorul utilizat: `llm` pentru motoarele **terra**, **gpt5** și **gpt6**, `deepl` pentru DeepL, `gpty` pentru motoarele GPT vechi.

[https://llm.datasette.io/](https://llm.datasette.io/)

[https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

[https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

# SEE ALSO

## MODULES

[App::Greple::xlate::llm](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm), [App::Greple::xlate::deepl](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Adeepl)

[App::dozo](https://metacpan.org/pod/App%3A%3Adozo) - Executor Docker generic utilizat de xlate pentru operațiunile cu containere

## RELATED MODULES

- [App::Greple](https://metacpan.org/pod/App%3A%3AGreple)

    Consultați manualul **greple** pentru detalii despre modelul textului țintă. Utilizați opțiunile **--inside**, **--outside**, **--include**, **--exclude** pentru a limita zona de potrivire.

- [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate)

    Puteți utiliza modulul `-Mupdate` pentru a modifica fișierele pe baza rezultatului comenzii **greple**.

- [App::sdif](https://metacpan.org/pod/App%3A%3Asdif)

    Utilizați **sdif** pentru a afișa formatul cu marcatori de conflict alăturat, folosind opțiunea **-V**.

- [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe)

    Modulul Greple **stripe** utilizat prin opțiunea **--xlate-stripe**.

## RESOURCES

- [https://hub.docker.com/r/tecolicom/xlate](https://hub.docker.com/r/tecolicom/xlate)

    Imagine de container Docker.

- [https://github.com/tecolicom/getoptlong](https://github.com/tecolicom/getoptlong)

    Biblioteca `getoptlong.sh` utilizată pentru parsarea opțiunilor în scriptul `xlate` și în [App::dozo](https://metacpan.org/pod/App%3A%3Adozo).

- [https://llm.datasette.io/](https://llm.datasette.io/)

    Comanda `llm` utilizată de motoarele **terra**, **gpt5** și **gpt6** pentru a accesa modele LLM.

- [https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

    Biblioteca Python și comanda CLI DeepL.

- [https://github.com/openai/openai-python](https://github.com/openai/openai-python)

    Biblioteca Python OpenAI

- [https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

    Interfața de linie de comandă OpenAI

## ARTICLES

- [https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250](https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250)

    Modul Greple pentru traducerea și înlocuirea doar a părților necesare cu API-ul DeepL (în japoneză)

- [https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6](https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6)

    Generarea documentelor în 15 limbi cu modulul API DeepL (în japoneză)

- [https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd](https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd)

    Mediu Docker pentru traducere automată cu API-ul DeepL (în japoneză)

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright © 2023-2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
