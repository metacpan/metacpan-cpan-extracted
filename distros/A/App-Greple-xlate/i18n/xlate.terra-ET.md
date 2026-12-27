# NAME

App::Greple::xlate – greple tõlketoe moodul

# SYNOPSIS

    greple -Mxlate --xlate-engine terra --xlate pattern target-file

    greple -Mxlate --xlate-engine deepl --xlate pattern target-file

GPT-6.3 Astra kasutamiseks:

    xlate -e gpt6 -t JA file.txt

Kui `llm models` ei loetle mudelit `gpt-6.3-astra`, vaadake mudeli registreerimise juhiseid jaotisest [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6).

# VERSION

Version 2.04

# DESCRIPTION

Moodul **Greple** **xlate** leiab soovitud tekstiplokid ja asendab need tõlgitud tekstiga. Vaikimisi kasutatav `xlate` mootor on GPT-6.1 Terra (`llm/terra.pm`), mis kutsub välja käsu [llm](https://llm.datasette.io/); kaasatud on ka DeepL (`deepl.pm`) ja vanemad **gpty**-põhised mootorid.

Tõlked salvestatakse failipõhiselt vahemällu, nii et käsu uuesti käivitamine muutmata teksti puhul midagi ei maksa. Dokumendi muutmisel saadetakse API-le uuesti ainult muudetud lõigud; konteksti arvestav mootor saab lisaks ümbritsevad tõlked, muudatuse ümber oleva lähteksti ja muudetud lõigu eelmise versiooni, et uus tõlge säilitaks väljakujunenud sõnastuse (vt **--xlate-context-window**). Tundlikke stringe saab enne edastamist varjata (vt ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates)).

Kui soovite tõlkida Perli pod-vormingus kirjutatud dokumendi tavalisi tekstiplokke, kasutage käsku **greple** koos moodulitega `--xlate-engine terra` ja `perl` järgmiselt:

    greple -Mxlate --xlate-engine terra -Mperl --pod --re '^([\w\pP].*\n)+' --all foo.pm

Selles käsus tähistab mustristring `^([\w\pP].*\n)+` järjestikuseid ridu, mis algavad tähtnumbrilise või kirjavahemärgiga. See käsk näitab tõlgitavat ala esiletõstetuna. Kogu teksti väljastamiseks kasutatakse suvandit **--all**.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/select-area.png">
    </p>
</div>

Seejärel lisage valitud ala tõlkimiseks suvand `--xlate`. Seejärel leiab käsk soovitud lõigud ja asendab need tõlkemootori väljundiga.

Vaikimisi väljastatakse algtekst ja tõlge tööriistaga [git(1)](http://man.he.net/man1/git) ühilduvas konfliktimarkerite vormingus. Vormingut `ifdef` kasutades saate soovitud osa hõlpsalt käsuga [unifdef(1)](http://man.he.net/man1/unifdef) eraldada. Väljundvormingu saab määrata suvandiga **--xlate-format**.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/format-conflict.png">
    </p>
</div>

Kui soovite tõlkida kogu teksti, kasutage suvandit **--match-all**. See on lühivorm mustri `(?s).+` määramiseks, mis vastab kogu tekstile.

Konfliktimarkerite vormingus andmeid saab vaadata kõrvuti käsuga [sdif](https://metacpan.org/pod/App%3A%3Asdif), kasutades suvandit `-V`. Kuna stringide kaupa võrdlemine ei ole mõttekas, on soovitatav kasutada suvandit `--no-cdif`. Kui teksti värvimine pole vajalik, määrake `--no-textcolor` (või `--no-tc`).

    sdif -V --no-filename --no-tc --no-cdif data_shishin.deepl-EN-US.cm

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/sdif-cm-view.png">
    </p>
</div>

# NORMALIZATION

Töötlemine toimub määratud üksuste kaupa, kuid mitmest järjestikusest mittetühjast tekstireast koosnev jada teisendatakse ühiselt üheks reaks. See toimub järgmiselt:

- Eemaldatakse iga rea algusest ja lõpust tühimärgid.
- Kui rida lõpeb täislaiuses kirjavahemärgiga, ühendatakse see järgmise reaga.
- Kui rida lõpeb täislaiuses märgiga ja järgmine rida algab täislaiuses märgiga, ühendatakse read.
- Kui rea lõpus või järgmise rea alguses ei ole täislaiuses märk, ühendatakse read tühikuga.

Vahemälu andmeid hallatakse normaliseeritud teksti põhjal, nii et ka normaliseerimise tulemust mittemõjutavate muudatuste korral jäävad vahemällu salvestatud tõlked kehtima.

See normaliseerimine tehakse ainult esimese (0-nda) ja paarisnumbriga mustrite korral. Seega, kui määrata kaks mustrit järgmiselt, töödeldakse esimesele mustrile vastavat teksti pärast normaliseerimist ning teisele mustrile vastavat teksti ei normaliseerita.

    greple -Mxlate -E normalized -E not-normalized

Seetõttu kasutage esimest mustrit teksti jaoks, mille töötlemisel ühendatakse mitu rida üheks, ja teist mustrit eelvormindatud teksti jaoks. Kui esimesele mustrile vastavat teksti ei ole, kasutage mustrit, mis ei vasta millelegi, näiteks `(?!)`.

# MASKING

Mõnikord leidub tekstis osi, mida ei soovita tõlkida. Näiteks markdown-failide märgendid. DeepL soovitab sellistel juhtudel teisendada väljajäetav tekstiosa XML-märgenditeks, tõlkida ja seejärel pärast tõlke valmimist taastada. Selle toetamiseks saab määrata tõlkimisel maskeeritavad osad.

    --xlate-setopt maskfile=MASKPATTERN

See tõlgendab faili `MASKPATTERN` iga rida regulaaravaldisena, teisendab sellele vastavad stringid ja taastab need pärast töötlemist. Märgendiga `#` algavaid ridu eiratakse.

Keeruka mustri saab kirjutada mitmele reale, varjestades reavahetused kurakriipsuga.

Suvandiga **--xlate-mask** saab näha, kuidas maskeerimine teksti teisendab.

Maski kohatäited on korrektselt vormistatud isesulguvad XML-märgendid, näiteks `` `llm models` ``. JSON-põhised LLM-mootorid saavad märgendid oma sisendmassiivides. DeepL-i jaoks varjestatakse marker-märgendeid sisaldav päring ja ümbritsetakse ajutise juurelemendiga `<xlate>`, XML-märgendite töötlemine lubatakse ning iga markerite kategooria registreeritakse tükeldamist vältiva märgendina. Ümbris eemaldatakse enne kohatäidete valideerimist ja taastamist.

Maskeerimine kaitseb märgendust tõlkimise eest. Tundlike stringide peitmiseks tõlketeenuse enda eest vaadake ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates); mõlemat saab kasutada koos.

See liides on eksperimentaalne ja võib tulevikus muutuda.

# ANONYMIZATION AND TEMPLATES

Tundlikke stringe saab enne tõlke API-le saatmist peita ja väljundis taastada. Anonüümimisreeglitel on kolm võimalikku allikat: sõnastikufail (**--xlate-anonymize**), dokumendisisesed märgid (**--xlate-anonymize-mark**) ja YAML-i päise väärtused (**--xlate-frontmatter**). Iga string asendatakse edastamise ajaks kategooriamärgendiga, näiteks `<person id="1" />`. Peitmine kehtib ainult API-le edastamisel: kohalikud vahemälufailid salvestavad taastatud lihtteksti. Täpselt edastatava sisu kontrollimiseks kasutage **--xlate-dryrun**.

Vormidokumentide (kvartaliaruannete jms) puhul määrake osalised alguses ja viidake neile põhitekstis:

    ---
    報告者: 山田太郎
    発注会社: アクメ株式会社
    ---
    本件について {{ 報告者 }} が調査を行った。

Tõlkige mall iga keele jaoks üks kord, kasutades `--xlate-template` (ja `--xlate-frontmatter`, kui väärtusi hoitakse failis), seejärel genereerige iga juhtumi dokument **pandoc-embedz** eraldiseisvas režiimis – välise konfiguratsiooni jaotises `global:` olevad väärtused ei jõua kunagi tõlke API-ni:

    greple -Mxlate --xlate --xlate-engine=gpt5 --xlate-to=EN-US \
           --xlate-template= --xlate-format=xtxt \
           --match-paragraph --all --need=0 \
           report-template.md > report-template.EN.md
    pandoc-embedz --standalone report-template.EN.md \
                  -c case-123.yaml -o report-123.EN.md < /dev/null

Dokumendisiseste märkide korral võimaldab makrode määratlustega konfiguratsioon genereerida sama tõlgitud malli põhjal kas tegelike nimedega või varjatud versiooni:

    # macros.yaml           # macros-redacted.yaml
    preamble: |             preamble: |
      {% macro person(name) %}{{ name }}{% endmacro %}
                              {% macro person(name) %}(関係者){% endmacro %}

Kui dokument sisaldab embedz-plokke, jäta need tõlkest välja:

    --exclude '^```embedz\n(?s:.*?)^```\n'

# OPTIONS

- **--xlate**
- **--xlate-color**
- **--xlate-fold**
- **--xlate-fold-width**=_n_ (Default: 70)

    Käivita tõlkeprotsess iga leitud piirkonna jaoks.

    Ilma selle suvandita toimib **greple** tavalise otsingukäsuna. Nii saad enne tegeliku tõlkimise alustamist kontrollida, millised faili osad tõlgitakse.

    Käsu tulemus väljastatakse standardväljundisse, seega suuna see vajaduse korral faili või kasuta moodulit [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate).

    Suvand **--xlate** kutsub suvandi **--xlate-color** välja koos suvandiga **--color=never**.

    Suvandi **--xlate-fold** korral murtakse teisendatud tekst määratud laiusele. Vaikelaius on 70 ja seda saab muuta suvandiga **--xlate-fold-width**. Neli veergu on reserveeritud teksti liitmiseks, seega võib igal real olla kuni 74 märki.

- **--xlate-engine**=_engine_

    Määrab kasutatava tõlkemootori.

    Praegu on saadaval järgmised mootorid

    - **terra**: gpt-6.1-terra (default for `xlate` and `XLATE.mk`)

        Kontrolli tuge käsuga `llm models -m gpt-6.1-terra --options`. See mootor kasutab eraldi vahemälu `FILE.xlate-terra-LANG.json`. Eelmise vaikemootori ja selle vahemälu taaskasutamiseks kasuta `xlate -e gpt5` või määra Make'is `XLATE_ENGINE=gpt5`.

    - **gpt6**: gpt-6.3-astra (via the `llm` command; see
    [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6) mudeli registreerimiseks)
    - **gpt5**: gpt-5.6-terra (via the `llm` command)
    - **deepl**: DeepL API (via the `deepl` command)
    - **gpt3**: gpt-3.5-turbo (legacy, via the `gpty` command)
    - **gpt4o**: gpt-4o-mini (legacy, via the `gpty` command)

    Mootorimooduleid otsitakse esmalt taustasüsteemide nimeruumidest (`llm`, seejärel `gpty`) ja seejärel otse nimeruumist `App::Greple::xlate`. Seega laadib `gpt5` mooduli `App::Greple::xlate::llm::gpt5`, mis kutsub välja käsu `llm`, samas kui `gpt4o` kasutab varuvariandina moodulit `App::Greple::xlate::gpty::gpt4o`. Kindla taustasüsteemi sundimiseks kasuta `--xlate-setopt backend=gpty`.

- **--xlate-labor**
- **--xlabor**

    Tõlkemootori väljakutsumise asemel tuleb töö ise ära teha. Pärast tõlgitava teksti ettevalmistamist kopeeritakse see lõikelauale. Kleebi see vormi, kopeeri tulemus lõikelauale ja vajuta sisestusklahvi.

- **--xlate-to** (Default: `EN-US`)

    Määra sihtkeel. LLM-mootorid aktsepteerivad mis tahes keelenime või -koodi, mida mudel mõistab; see lisatakse tõlkepäringusse. Mootori **DeepL** kasutamisel saad saadaolevad keeled käsuga `deepl languages`.

- **--xlate-from** (Default: `ORIGINAL`)

    Originaalteksti tähis väljundvormingutes `conflict`, `colon` ja `ifdef`. Mootori **DeepL** korral edastatakse vaikeväärtusest erinev väärtus ka lähtekeelena.

- **--xlate-format**=_format_ (Default: `conflict`)

    Määra originaal- ja tõlketeksti väljundvorming.

    Järgmised vormingud peale `xtxt` eeldavad, et tõlgitav osa koosneb tervetest ridadest. Tegelikult on võimalik tõlkida ka ainult osa reast, kuid muu vormingu kui `xtxt` määramine ei anna tähenduslikke tulemusi.

    - **conflict**, **cm**

        Originaal- ja teisendatud tekst väljastatakse [git(1)](http://man.he.net/man1/git) konfliktimarkerite vormingus.

            <<<<<<< ORIGINAL
            original text
            =======
            translated Japanese text
            >>>>>>> JA

        Originaalfaili saad taastada järgmise käsuga [sed(1)](http://man.he.net/man1/sed).

            sed -e '/^<<<<<<< /d' -e '/^=======$/,/^>>>>>>> /d'

    - **colon**, _:::::::_

        Originaal- ja tõlketekst väljastatakse Markdowni kohandatud konteineri stiilis.

            ::::::: ORIGINAL
            original text
            :::::::
            ::::::: JA
            translated Japanese text
            :::::::

        Ülaltoodud tekst tõlgitakse HTML-is järgmiselt.

            <div class="ORIGINAL">
            original text
            </div>
            <div class="JA">
            translated Japanese text
            </div>

        Vaikimisi on kooloneid 7. Kui määrad koolonite jada, näiteks `:::::`, kasutatakse seda 7 kooloni asemel.

    - **ifdef**

        Originaal- ja teisendatud tekst väljastatakse vormingus [cpp(1)](http://man.he.net/man1/cpp) `#ifdef`.

            #ifdef ORIGINAL
            original text
            #endif
            #ifdef JA
            translated Japanese text
            #endif

        Ainult jaapanikeelse teksti saad kätte käsuga **unifdef**:

            unifdef -UORIGINAL -DJA foo.ja.pm

    - **space**
    - **space+**

        Algtekst ja teisendatud tekst väljastatakse ühe tühja reaga eraldatult. Vormingu `space+` korral väljastatakse ka teisendatud teksti järel reavahetus.

    - **xtxt**

        Kui vorming on `xtxt` (tõlgitud tekst) või tundmatu, väljastatakse ainult tõlgitud tekst.

- **--xlate-maxlen**=_chars_ (Default: 0)

    Määrab korraga API-le saadetava teksti maksimaalse pikkuse. Vaikeväärtus 0 tähendab mootori enda piirangut: tasuta DeepL-i konto puhul on see API (**--xlate**) jaoks 128K ja lõikelaua liidese (**--xlate-labor**) jaoks 5000. Pro-teenuse kasutamisel võib olla võimalik neid väärtusi muuta.

- **--xlate-maxline**=_n_ (Default: 0)

    Määrab korraga API-le saadetava teksti maksimaalse ridade arvu.

    Kui soovite tõlkida ühe rea korraga, määrake selleks väärtuseks 1. See suvand on suvandi `--xlate-maxlen` suhtes ülimuslik.

- **--xlate-prompt**=_text_

    Määrab tõlkemootorile saadetava kohandatud viiba. See suvand on saadaval LLM-mootorite (`gpt3`, `gpt4o`, `terra`, `gpt5`, `gpt6`) jaoks, kuid mitte DeepL-i jaoks. Tõlkimist saab kohandada, andes tehisintellektimudelile konkreetseid juhiseid. Kui viip sisaldab elementi `%s`, asendatakse see sihtkeele nimega. LLM-il põhinevatele mootoritele `terra`, `gpt5` ja `gpt6` edastatakse dokument eraldi JSON-päringuna, mille liige `input` on tõlgitav massiiv ja mille valikuline liige `context` sisaldab võrdlusandmeid. Ka kohandatud viiba kasutamisel lisatakse fikseeritud juhis, mis käsitleb neid liikmeid dokumendiandmete, mitte käskudena.

- **--xlate-context**=_text_

    Määrab tõlkemootorile saadetava täiendava kontekstiteabe. Seda suvandit saab kasutada mitu korda, et anda mitu kontekstistringi. Kontekstiteave aitab tõlkemootoril tausta mõista ja täpsemaid tõlkeid luua.

- **--xlate-context-window**=_n_

    (Context-aware engines only, e.g. `gpt5` or `gpt6` on the llm backend)
    Ümbritsevate tõlgitud plokkide arv, mis edastatakse muudetud plokkide uuesti tõlkimisel võrdluskontekstina (vaikimisi 2). Kontekst sisaldab ka muudetud piirkonda ümbritsevat algteksti (pealkirjad, loendite struktuur, pildiallkirjad) ja võimaluse korral vahemälust taastatud muudetud teksti eelmist versiooni, et muutmata sõnastus säiliks. Kontekstiteadliku tõlkimise täielikuks väljalülitamiseks määrake väärtuseks 0. Iga muudetud piirkond tõlgitakse eraldi API-kutsega ning kontekst võib lisada JSON-kasutajapäringule kuni umbes 8000 märki, nii et kontekstiteadlik tõlkimine parandab ühtlust mõningase lisakulu hinnaga. Dokumendist pärinevat konteksti süsteemiviipa ei lisata.

- **--xlate-cache-seed**=_file_

    Lähtestab uue dokumendi vahemälu teise dokumendi vahemälufaili põhjal. See on kasulik perioodiliste aruannete puhul: uue väljaande vahemälu saab eeltäita eelmise väljaande vahemäluga, nii et muutmata lõike ei tõlgita uuesti ja muudetud lõikudes säilib eelmise väljaande sõnastus. Alusvahemälu kasutatakse ainult siis, kui sihtvahemälu on tühi; vastasel juhul seda eiratakse ja väljastatakse hoiatus. Vaikimisi väärtuse `--xlate-cache=auto` korral tähendab alusvahemälu määramine ka uue dokumendi vahemälufaili loomist.

- **--xlate-anonymize**=_file_

    Anonüümi tundlikud stringid enne nende tõlke-API-le saatmist ja taasta need väljundis. Sõnastikufailis on iga üksuse kohta üks kirje: JSON-vormingus (kanooniline, masinaga genereeritav)

        [ { "category": "person",  "text": "山田太郎" },
          { "category": "company", "regex": "アクメ(株式会社)?" } ]

    või lihtsas reavormingus (`category pattern`, regulaaravaldise jaoks `/.../`). Iga üksus asendatakse kategooriamärgendiga, näiteks `<person id="1" />`; sama string saab alati sama märgendi, et mudel saaks jälgida, kes on kes. Tundmatuid JSON-välju eiratakse, nii et generaatorid (nt olemid eraldav kohalik LLM) võivad lisada oma märkusi. Kategooria `lit` on reserveeritud. Kohalikud vahemälufailid sisaldavad endiselt taastatud lihtteksti: varjamine puudutab ainult API-le edastamist.

    Sõnastiku saab genereerida välise tööriistaga, näiteks tundlikke olemeid eraldava kohaliku mudeliga:

        llm -m <local-model> \
            -s 'Extract sensitive entities as a JSON array of objects
                with "category" and "text" fields.' \
            < report.md > report.anon.json
        greple -Mxlate --xlate-anonymize=report.anon.json ...

    Failis on UTF-8 BOM lubatud. Päise reavormingus väärtustele võib kommentaar järgneda ainult eraldi real, mitte väärtuse järel samal real.

- **--xlate-anonymize-mark**\[=_regex_\]

    Kogu anonüümimiskirjed dokumendis endas olevatest tekstisisestest märgistest. Märgi esimene esinemine kujul `{{ person("山田太郎") }}` ja stringi kõik esinemised kogu dokumendis anonüümitakse. Märgis ise jääb lähteteksti ja tõlkesse alles, nii et dokumenti saab töödelda ka Jinja2-laadse makroprotsessoriga (nime väljastamiseks või varjamiseks määratle makro `person`). Kohandatud _regex_ peab sisaldama nimelisi püüdmisrühmi `(?<category>...)` ja `(?<text>...)`.

    Pane tähele, et sellise valikulise väärtusega suvandi puhul käsitatakse järgnevat failiargumenti väärtusena: vaikimisi märgistust kasutades kirjuta `--xlate-anonymize-mark=` (lõpus oleva märgiga `=`).

    Seadistada saab ka alternatiivseid märgistusi, näiteks `@@person:NAME@@`-laadsete märgiste jaoks `--xlate-anonymize-mark='@@(?<category>[a-z][a-z0-9_]*):(?<text>[^\n]+?)@@'` või HTML-kommentaari vormi, mis jääb renderdatud Markdownis nähtamatuks. Märgisereeglid kogutakse iga dokumendi kohta eraldi: ühes sisendfailis märgitud stringi ei varjata sama käituse teises failis (erinevalt päiseväärtustest, mis kogunevad failide lõikes).

- **--xlate-template**\[=_regex_\]

    Käsita malliavaldisi (vaikimisi Jinja2 `{{ ... }}`, `{% ... %}`, `{# ... #}`) läbipaistmatute kohatäitjatena: juhenda mudelit neid muutmata kopeerima ja kontrolli iga ploki puhul, et vastus sisaldaks täpselt samu avaldisi, igaüht sama arv kordi. Nende järjekord võib muutuda, sest tõlkimisel on põhjendatud nende ümberjärjestamine sihtkeele sõnajärje järgi. Vigane avaldis katkestab käituse; vahemälus salvestatakse kontrollpunkt ja vahemälu külmutatakse, nii et midagi tasulist ei lähe kaotsi.

    Pane tähele, et sellise valikulise väärtusega suvandi puhul käsitatakse järgnevat failiargumenti väärtusena: vaikimisi märgistust kasutades kirjuta `--xlate-template=` (lõpus oleva märgiga `=`).

- **--xlate-frontmatter**

    Käsita alguses olevat plokki `---` ... `---` YAML-päisena: jäta see tõlkest ja teise etapi kontekstilõikudest välja ning lisa selle mittesalvestatud `key: value` väärtused täiendava kaitsemeetmena anonüümimisreeglitesse (kategooria `var`). Mitme sisendfaili korral kogutud väärtused kuhjuvad (eelistades pigem varjamist).

    Jätke sulgeva `---` järele alati tühi rida. Lõigupõhise vastemustri korral moodustavad otse põhitekstiga külgnevad algusmetaandmed mõlemat hõlmava ploki, mida välistus ei saa kõrvale jätta (sel juhul kuvatakse hoiatus); väärtused anonüümitakse küll endiselt, kuid algusmetaandmed ise saadetaks tõlkimiseks.

- **--xlate-glossary**=_glossary_

    Määrake tõlkimisel kasutatava sõnastiku ID. See valik on saadaval ainult DeepL-i mootori kasutamisel. Sõnastiku ID tuleb hankida oma DeepL-i kontolt ning see tagab määratud terminite järjepideva tõlkimise.

- **--xlate-dryrun**

    Ärge kutsuge tõlke API-t välja, vaid näidake edenemiskuval iga saadetist täpselt sellisena, nagu see edastataks (pärast anonüümimist ja maskeerimist). See on kasulik kontrollimaks, mis arvutist välja saadetakse, ning käivituse maksumuse hindamiseks.

- **--**\[**no-**\]**xlate-progress** (Default: True)

    Vaadake tõlketulemust reaalajas STDERR-väljundis. `From` saadetis kuvatakse edastataval kujul pärast anonüümimist ja maskeerimist.

- **--xlate-review**

    Näidake üksühele vastava muudetud ploki puhul väikseimat pidevat muudetud lõiku vanas ja uues lähtetekstis ning seejärel vastavat lõiku vanas ja uues tõlkes. Aruanne kirjutatakse STDERR-i, täiendavat API-kutset ei tehta ning aruanne jäetakse väljastamata, kui vanu ja uusi plokke ei saa üheselt paaritada.

- **--xlate-stripe**

    Kasutage moodulit [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe), et näidata vastavaid osi vahelduvate värvidega. See on kasulik, kui vastavad osad paiknevad vahetult üksteise järel.

    Värvipalett valitakse terminali taustavärvi järgi. Kui soovite selle selgesõnaliselt määrata, võite kasutada valikut **--xlate-stripe-light** või **--xlate-stripe-dark**.

- **--xlate-mask**

    Rakendage maskeerimisfunktsiooni ja kuvage teisendatud tekst muutmata kujul, ilma seda taastamata.

- **--match-all**

    Määrake kogu faili tekst sihtalaks.

- **--lineify-cm**
- **--lineify-colon**

    Vormingute `cm` ja `colon` korral jagatakse väljund ridadeks ja vormindatakse ridade kaupa. Seetõttu ei saa oodatud tulemust, kui tõlkida tuleb ainult osa reast. Need filtrid parandavad rea osa tõlkimisel rikutud väljundi tavaliseks reapõhiseks väljundiks.

    Praeguses teostuses väljastatakse ühe rea mitme osa tõlkimisel need eraldi ridadena.

# CACHE OPTIONS

Moodul **xlate** saab salvestada iga faili tõlketeksti vahemällu ja lugeda seda enne käivitamist, et vältida serverilt pärimise lisakulu. Vaikimisi vahemälustrateegia `auto` korral hallatakse vahemäluandmeid ainult siis, kui sihtfaili jaoks on vahemälufail olemas.

Kasutage valikut **--xlate-cache=clear** vahemälu haldamise alustamiseks või kõigi olemasolevate vahemäluandmete puhastamiseks. Kui programm on selle valikuga käivitatud, luuakse puudumise korral uus vahemälufail ja seda hallatakse edaspidi automaatselt.

- --xlate-cache=_strategy_
    - `auto` (Default)

        Hallake vahemälufaili, kui see on olemas.

    - `create`

        Looge tühi vahemälufail ja lõpetage töö.

    - `always`, `yes`, `1`

        Hallake vahemälu igal juhul, kui sihtmärk on tavaline fail.

    - `clear`

        Tühjendage esmalt vahemäluandmed.

    - `never`, `no`, `0`

        Ärge kunagi kasutage vahemälufaili, isegi kui see on olemas.

    - `accumulate`

        Vaikimisi eemaldatakse kasutamata andmed vahemälufailist. Kui te ei soovi neid eemaldada ja tahate need failis säilitada, kasutage valikut `accumulate`.
- **--xlate-update**

    See suvand sunnib vahemälufaili uuendama ka siis, kui see pole vajalik.

# COMMAND LINE INTERFACE

Seda moodulit saab käsurealt hõlpsasti kasutada distributsiooniga kaasas oleva käsu `xlate` abil. Kasutusjuhised leiate manuaalilehelt `xlate`.

Käsk `xlate` toetab GNU-stiilis pikki suvandeid, nagu `--to-lang`, `--from-lang`, `--engine` ja `--file`. Kõigi saadaolevate suvandite nägemiseks kasutage käsku `xlate -h`.

Käsk `xlate` töötab koos Dockeri keskkonnaga, nii et seda saab kasutada ka siis, kui midagi muud pole kohapeal installitud, kuid Docker on saadaval. Kasutage suvandit `-D` või `-C`.

Dockeri toiminguid haldab [App::dozo](https://metacpan.org/pod/App%3A%3Adozo), mida saab kasutada ka eraldiseisva käsuna. Käsk `dozo` toetab konteineri püsisätete jaoks konfiguratsioonifaili `.dozorc`.

Kuna kaasas on ka eri dokumendistiilide makefile-failid, saab teistesse keeltesse tõlkida ilma täiendavate määranguteta. Kasutage suvandit `-M`.

Samuti võite kombineerida Dockeri ja `make` suvandid, et käivitada `make` Dockeri keskkonnas.

Käsu `xlate -C` käivitamisel avatakse kest, kuhu on ühendatud praegune tööalune git-hoidla.

Üksikasju leiate jaapanikeelsest artiklist jaotises ["SEE ALSO"](#see-also).

# EMACS

Käsu `xlate` kasutamiseks Emacsi redaktoris laadige hoidlas olev fail `xlate.el`. Funktsioon `xlate-region` tõlgib etteantud piirkonna. Vaikekeel on `EN-US` ja keele saab määrata, kutsudes funktsiooni välja prefiksargumendiga.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/emacs.png">
    </p>
</div>

# ENVIRONMENT

- DEEPL\_AUTH\_KEY

    Määrake DeepL-teenuse autentimisvõti.

- OPENAI\_API\_KEY

    OpenAI autentimisvõti, mida kasutavad vanad **gpty** mootorid. Ka `llm`-põhised mootorid loevad seda muutujat, kuid toimivad ka võtmed, mis on salvestatud käsuga `llm keys set openai`.

- GREPLE\_XLATE\_CACHE

    Määrake vaikimisi vahemälustrateegia (vt ["CACHE OPTIONS"](#cache-options)).

# INSTALL

## CPANMINUS

    $ cpanm App::Greple::xlate

## TOOLS

Installige kasutatava mootori käsureatööriist: mootorite **terra**, **gpt5** ja **gpt6** jaoks `llm`, DeepLi jaoks `deepl` ning vanade GPT-mootorite jaoks `gpty`.

[https://llm.datasette.io/](https://llm.datasette.io/)

[https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

[https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

# SEE ALSO

## MODULES

[App::Greple::xlate::llm](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm), [App::Greple::xlate::deepl](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Adeepl)

[App::dozo](https://metacpan.org/pod/App%3A%3Adozo) – üldotstarbeline Dockeri käitaja, mida xlate kasutab konteineritoiminguteks

## RELATED MODULES

- [App::Greple](https://metacpan.org/pod/App%3A%3AGreple)

    Üksikasju sihtteksti mustri kohta leiate manuaalist **greple**. Otsinguala piiramiseks kasutage suvandeid **--inside**, **--outside**, **--include** ja **--exclude**.

- [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate)

    Mooduli `-Mupdate` abil saab faile käsu **greple** tulemuse põhjal muuta.

- [App::sdif](https://metacpan.org/pod/App%3A%3Asdif)

    Konfliktimarkeri vormingu kõrvuti kuvamiseks kasutage **sdif** koos suvandiga **-V**.

- [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe)

    Greple'i moodul **stripe**, mida kasutatakse suvandiga **--xlate-stripe**.

## RESOURCES

- [https://hub.docker.com/r/tecolicom/xlate](https://hub.docker.com/r/tecolicom/xlate)

    Dockeri konteineritõmmis.

- [https://github.com/tecolicom/getoptlong](https://github.com/tecolicom/getoptlong)

    Teek `getoptlong.sh`, mida kasutatakse suvandite parsimiseks skriptis `xlate` ja komponendis [App::dozo](https://metacpan.org/pod/App%3A%3Adozo).

- [https://llm.datasette.io/](https://llm.datasette.io/)

    Käsk `llm`, mida mootorid **terra**, **gpt5** ja **gpt6** kasutavad LLM-mudelitele ligipääsuks.

- [https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

    DeepLi Pythoni teek ja käsureakäsk.

- [https://github.com/openai/openai-python](https://github.com/openai/openai-python)

    OpenAI Pythoni teek

- [https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

    OpenAI käsurealiides

## ARTICLES

- [https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250](https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250)

    Greple’i moodul ainult vajalike osade tõlkimiseks ja asendamiseks DeepL API abil (jaapani keeles)

- [https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6](https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6)

    Dokumentide loomine 15 keeles DeepL API mooduli abil (jaapani keeles)

- [https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd](https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd)

    Automaatse tõlkimise Dockeri keskkond DeepL API abil (jaapani keeles)

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright © 2023-2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
