# NAME

App::Greple::xlate - greple için çeviri desteği modülü

# SYNOPSIS

    greple -Mxlate --xlate-engine terra --xlate pattern target-file

    greple -Mxlate --xlate-engine deepl --xlate pattern target-file

GPT-6.3 Astra'yı kullanmak için:

    xlate -e gpt6 -t JA file.txt

`llm models`, `gpt-6.3-astra` modelini listelemiyorsa [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6) içindeki model kaydı talimatlarına bakın.

# VERSION

Version 2.04

# DESCRIPTION

**Greple** **xlate** modülü, istenen metin bloklarını bulur ve bunları çevrilmiş metinle değiştirir. Varsayılan `xlate` motoru, [llm](https://llm.datasette.io/) komutunu çağıran GPT-6.1 Terra'dır (`llm/terra.pm`); DeepL (`deepl.pm`) ve eski **gpty** tabanlı motorlar da dahildir.

Çeviriler dosya bazında önbelleğe alınır; böylece bir komutu yeniden çalıştırmanın değişmemiş metinler için maliyeti olmaz. Bir belge düzenlendiğinde yalnızca değişen paragraflar API'ye yeniden gönderilir; bağlamı dikkate alan bir motor, yeni çevirinin yerleşik ifadeleri koruması için çevredeki çevirileri, değişikliğin çevresindeki ham kaynak metni ve düzenlenen paragrafın önceki sürümünü de alır (bkz. **--xlate-context-window**). Hassas dizeler gönderilmeden önce gizlenebilir (bkz. ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates)).

Perl'in pod stilinde yazılmış bir belgedeki normal metin bloklarını çevirmek istiyorsanız **greple** komutunu `--xlate-engine terra` ve `perl` modülüyle şöyle kullanın:

    greple -Mxlate --xlate-engine terra -Mperl --pod --re '^([\w\pP].*\n)+' --all foo.pm

Bu komutta `^([\w\pP].*\n)+` kalıp dizesi, alfasayısal veya noktalama karakteriyle başlayan ardışık satırlar anlamına gelir. Bu komut çevrilecek alanı vurgulanmış olarak gösterir. **--all** seçeneği metnin tamamını üretmek için kullanılır.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/select-area.png">
    </p>
</div>

Ardından seçili alanı çevirmek için `--xlate` seçeneğini ekleyin. Böylece istenen bölümler bulunur ve çeviri motorunun çıktısıyla değiştirilir.

Varsayılan olarak, özgün metin ve çeviri [git(1)](http://man.he.net/man1/git) ile uyumlu "çakışma işaretçisi" biçiminde yazdırılır. `ifdef` biçimini kullanarak istediğiniz bölümü [unifdef(1)](http://man.he.net/man1/unifdef) komutuyla kolayca alabilirsiniz. Çıktı biçimi **--xlate-format** seçeneğiyle belirtilebilir.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/format-conflict.png">
    </p>
</div>

Metnin tamamını çevirmek istiyorsanız **--match-all** seçeneğini kullanın. Bu, metnin tamamıyla eşleşen `(?s).+` kalıbını belirtmenin kısa yoludur.

Çakışma işaretçisi biçimindeki veriler, [sdif](https://metacpan.org/pod/App%3A%3Asdif) komutu `-V` seçeneğiyle kullanılarak yan yana görüntülenebilir. Dize bazında karşılaştırma yapmak anlamlı olmadığından `--no-cdif` seçeneği önerilir. Metni renklendirmeniz gerekmiyorsa `--no-textcolor` (veya `--no-tc`) belirtin.

    sdif -V --no-filename --no-tc --no-cdif data_shishin.deepl-EN-US.cm

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/sdif-cm-view.png">
    </p>
</div>

# NORMALIZATION

İşleme belirtilen birimler halinde yapılır, ancak boş olmayan birden fazla metin satırı art arda geldiğinde bunlar birlikte tek bir satıra dönüştürülür. Bu işlem şu şekilde yapılır:

- Her satırın başındaki ve sonundaki boşlukları kaldırın.
- Bir satır tam genişlikli bir noktalama karakteriyle bitiyorsa sonraki satırla birleştirin.
- Bir satır tam genişlikli bir karakterle bitiyor ve sonraki satır tam genişlikli bir karakterle başlıyorsa satırları birleştirin.
- Bir satırın sonundaki veya diğer satırın başındaki karakter tam genişlikli değilse araya bir boşluk karakteri ekleyerek satırları birleştirin.

Önbellek verileri normalleştirilmiş metne göre yönetilir; bu nedenle normalleştirme sonuçlarını etkilemeyen değişiklikler yapılsa bile önbelleğe alınmış çeviri verileri geçerliliğini korur.

Bu normalleştirme işlemi yalnızca ilk (0. sıradaki) ve çift numaralı örüntüler için gerçekleştirilir. Dolayısıyla, aşağıdaki gibi iki örüntü belirtilirse, ilk örüntüyle eşleşen metin normalleştirildikten sonra işlenir ve ikinci örüntüyle eşleşen metne normalleştirme işlemi uygulanmaz.

    greple -Mxlate -E normalized -E not-normalized

Bu nedenle, birden fazla satırın tek bir satırda birleştirilmesiyle işlenecek metin için ilk örüntüyü, önceden biçimlendirilmiş metin için ise ikinci örüntüyü kullanın. İlk örüntüde eşleştirilecek bir metin yoksa `(?!)` gibi hiçbir şeyle eşleşmeyen bir örüntü kullanın.

# MASKING

Bazen metnin çevrilmesini istemediğiniz bölümleri olabilir. Örneğin, markdown dosyalarındaki etiketler. DeepL, bu gibi durumlarda dışlanacak metin bölümünün XML etiketlerine dönüştürülmesini, çevirinin yapılmasını ve ardından çeviri tamamlandıktan sonra bu bölümün geri yüklenmesini önerir. Bunu desteklemek için çeviriden maskelenecek bölümler belirtilebilir.

    --xlate-setopt maskfile=MASKPATTERN

Bu işlem, `MASKPATTERN` dosyasının her satırını bir düzenli ifade olarak yorumlar, bu ifadeyle eşleşen dizeleri çevirir ve işlemden sonra geri yükler. `#` ile başlayan satırlar yok sayılır.

Karmaşık örüntüler, ters eğik çizgiyle kaçırılmış yeni satır karakteri kullanılarak birden fazla satıra yazılabilir.

Metnin maskeleme ile nasıl dönüştürüldüğü **--xlate-mask** seçeneğiyle görülebilir.

Maske yer tutucuları, `` `llm models` `` gibi iyi biçimlendirilmiş, kendiliğinden kapanan XML etiketleridir. JSON tabanlı LLM motorları, etiketleri giriş dizilerinde alır. DeepL için işaretçi etiketleri içeren bir istek kaçırılır ve geçici bir `<xlate>` kökü içine alınır; XML etiket işleme etkinleştirilir ve her işaretçi kategorisi bölünmeyen etiket olarak kaydedilir. Yer tutucular doğrulanıp geri yüklenmeden önce sarmalayıcı kaldırılır.

Maskeleme, işaretlemenin çevrilmesini önler. Hassas dizeleri çeviri hizmetinin kendisinden gizlemek için ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates) bölümüne bakın; ikisi birlikte kullanılabilir.

Bu arayüz deneyseldir ve gelecekte değişebilir.

# ANONYMIZATION AND TEMPLATES

Hassas dizeler çeviri API'sine gönderilmeden önce gizlenebilir ve çıktıda geri yüklenebilir. Anonimleştirme kuralları için üç kaynak kullanılabilir: bir sözlük dosyası (**--xlate-anonymize**), belgenin kendisindeki satır içi işaretler (**--xlate-anonymize-mark**) ve YAML ön bilgi değerleri (**--xlate-frontmatter**). Her dize, iletim sırasında `<person id="1" />` gibi bir kategori etiketiyle değiştirilir. Gizleme yalnızca API iletimini kapsar: yerel önbellek dosyaları geri yüklenmiş düz metni saklar. Tam olarak neyin iletileceğini incelemek için **--xlate-dryrun** kullanın.

Form belgeleri (üç aylık raporlar ve benzerleri) için aktörleri önceden tanımlayın ve gövdede bunlara başvurun:

    ---
    報告者: 山田太郎
    発注会社: アクメ株式会社
    ---
    本件について {{ 報告者 }} が調査を行った。

Şablonu her dil için `--xlate-template` ile (değerler dosyada tutuluyorsa `--xlate-frontmatter` ile birlikte) bir kez çevirin, ardından her durumu **pandoc-embedz** bağımsız moduyla oluşturun -- harici bir yapılandırmada `global:` altında bulunan değerler çeviri API'sine hiç ulaşmaz:

    greple -Mxlate --xlate --xlate-engine=gpt5 --xlate-to=EN-US \
           --xlate-template= --xlate-format=xtxt \
           --match-paragraph --all --need=0 \
           report-template.md > report-template.EN.md
    pandoc-embedz --standalone report-template.EN.md \
                  -c case-123.yaml -o report-123.EN.md < /dev/null

Satır içi işaretler için bir makro tanımı yapılandırması sağlandığında, aynı çevrilmiş şablon gerçek adlarla veya bilgileri gizlenmiş bir sürüm olarak oluşturulabilir:

    # macros.yaml           # macros-redacted.yaml
    preamble: |             preamble: |
      {% macro person(name) %}{{ name }}{% endmacro %}
                              {% macro person(name) %}(関係者){% endmacro %}

Bir belge embedz blokları içeriyorsa bunları çevirinin dışında tutun:

    --exclude '^```embedz\n(?s:.*?)^```\n'

# OPTIONS

- **--xlate**
- **--xlate-color**
- **--xlate-fold**
- **--xlate-fold-width**=_n_ (Default: 70)

    Eşleşen her alan için çeviri işlemini başlatın.

    Bu seçenek olmadan **greple** normal bir arama komutu gibi davranır. Böylece asıl işlemi başlatmadan önce dosyanın hangi bölümünün çevrileceğini kontrol edebilirsiniz.

    Komutun sonucu standart çıktıya gönderilir; bu nedenle gerekirse bir dosyaya yönlendirin veya [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate) modülünü kullanmayı düşünün.

    **--xlate** seçeneği, **--xlate-color** seçeneğini **--color=never** seçeneğiyle çağırır.

    **--xlate-fold** seçeneğiyle dönüştürülen metin belirtilen genişlikte satırlara bölünür. Varsayılan genişlik 70'tir ve **--xlate-fold-width** seçeneğiyle ayarlanabilir. Birleştirme işlemi için dört sütun ayrıldığından her satır en fazla 74 karakter içerebilir.

- **--xlate-engine**=_engine_

    Kullanılacak çeviri motorunu belirtir.

    Şu anda aşağıdaki motorlar kullanılabilir

    - **terra**: gpt-6.1-terra (default for `xlate` and `XLATE.mk`)

        Desteği `llm models -m gpt-6.1-terra --options` ile kontrol edin. Bu motor ayrı bir `FILE.xlate-terra-LANG.json` önbelleği kullanır. Önceki varsayılan motoru ve önbelleğini yeniden kullanmak için `xlate -e gpt5` kullanın veya Make içinde `XLATE_ENGINE=gpt5` ayarını yapın.

    - **gpt6**: gpt-6.3-astra (via the `llm` command; see
    Model kaydı için [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6))
    - **gpt5**: gpt-5.6-terra (via the `llm` command)
    - **deepl**: DeepL API (via the `deepl` command)
    - **gpt3**: gpt-3.5-turbo (legacy, via the `gpty` command)
    - **gpt4o**: gpt-4o-mini (legacy, via the `gpty` command)

    Motor modülleri önce arka uç ad alanlarında (`llm`, ardından `gpty`), sonra doğrudan `App::Greple::xlate` altında aranır. Dolayısıyla `gpt5`, `llm` komutunu çağıran `App::Greple::xlate::llm::gpt5` modülünü yüklerken `gpt4o`, `App::Greple::xlate::gpty::gpt4o` modülüne geri döner. Belirli bir arka ucu zorunlu kılmak için `--xlate-setopt backend=gpty` kullanın.

- **--xlate-labor**
- **--xlabor**

    Çeviri motorunu çağırmak yerine işi sizin yapmanız beklenir. Çevrilecek metin hazırlandıktan sonra panoya kopyalanır. Metni forma yapıştırmanız, sonucu panoya kopyalamanız ve Enter tuşuna basmanız beklenir.

- **--xlate-to** (Default: `EN-US`)

    Hedef dili belirtin. LLM motorları, modelin anladığı herhangi bir dil adını veya kodunu kabul eder; bu değer çeviri istemine yerleştirilir. **DeepL** motorunu kullanırken kullanılabilir dilleri `deepl languages` komutuyla öğrenebilirsiniz.

- **--xlate-from** (Default: `ORIGINAL`)

    `conflict`, `colon` ve `ifdef` çıktı biçimlerinde özgün metin için kullanılan etiket. **DeepL** motorunda varsayılan olmayan bir değer kaynak dil olarak da aktarılır.

- **--xlate-format**=_format_ (Default: `conflict`)

    Özgün ve çevrilmiş metin için çıktı biçimini belirtin.

    Aşağıdaki `xtxt` dışındaki biçimler, çevrilecek bölümün bir satır koleksiyonu olduğunu varsayar. Aslında bir satırın yalnızca bir bölümünü çevirmek mümkündür, ancak `xtxt` dışında bir biçim belirtmek anlamlı sonuçlar üretmez.

    - **conflict**, **cm**

        Özgün ve dönüştürülmüş metin [git(1)](http://man.he.net/man1/git) çakışma işaretçisi biçiminde yazdırılır.

            <<<<<<< ORIGINAL
            original text
            =======
            translated Japanese text
            >>>>>>> JA

        Özgün dosyayı aşağıdaki [sed(1)](http://man.he.net/man1/sed) komutuyla geri yükleyebilirsiniz.

            sed -e '/^<<<<<<< /d' -e '/^=======$/,/^>>>>>>> /d'

    - **colon**, _:::::::_

        Özgün ve çevrilmiş metin, Markdown'un özel kapsayıcı stilinde çıktı olarak verilir.

            ::::::: ORIGINAL
            original text
            :::::::
            ::::::: JA
            translated Japanese text
            :::::::

        Yukarıdaki metin HTML'de aşağıdaki gibi çevrilecektir.

            <div class="ORIGINAL">
            original text
            </div>
            <div class="JA">
            translated Japanese text
            </div>

        İki nokta üst üste işaretlerinin sayısı varsayılan olarak 7'dir. `:::::` gibi bir iki nokta üst üste dizisi belirtirseniz 7 işaret yerine bu dizi kullanılır.

    - **ifdef**

        Özgün ve dönüştürülmüş metin [cpp(1)](http://man.he.net/man1/cpp) `#ifdef` biçiminde yazdırılır.

            #ifdef ORIGINAL
            original text
            #endif
            #ifdef JA
            translated Japanese text
            #endif

        **unifdef** komutuyla yalnızca Japonca metni alabilirsiniz:

            unifdef -UORIGINAL -DJA foo.ja.pm

    - **space**
    - **space+**

        Özgün metin ve dönüştürülmüş metin, aralarında tek bir boş satır olacak şekilde yazdırılır. `space+` için dönüştürülmüş metinden sonra da bir satır sonu yazdırılır.

    - **xtxt**

        Biçim `xtxt` (çevrilmiş metin) ise veya bilinmiyorsa, yalnızca çevrilmiş metin yazdırılır.

- **--xlate-maxlen**=_chars_ (Default: 0)

    API'ye bir seferde gönderilecek metnin en büyük uzunluğunu belirtir. Varsayılan 0 değeri, motorun kendi sınırı anlamına gelir: ücretsiz DeepL hesap hizmetinde bu sınır API (**--xlate**) için 128K, pano arayüzü (**--xlate-labor**) için 5000'dir. Pro hizmetini kullanıyorsanız bu değerleri değiştirebilirsiniz.

- **--xlate-maxline**=_n_ (Default: 0)

    API'ye bir seferde gönderilecek metnin en fazla kaç satır olacağını belirtir.

    Her seferinde bir satır çevirmek istiyorsanız bu değeri 1 olarak ayarlayın. Bu seçenek `--xlate-maxlen` seçeneğine göre önceliklidir.

- **--xlate-prompt**=_text_

    Çeviri motoruna gönderilecek özel bir istem belirtir. Bu seçenek LLM motorları (`gpt3`, `gpt4o`, `terra`, `gpt5`, `gpt6`) için kullanılabilir, ancak DeepL için kullanılamaz. Yapay zekâ modeline özel talimatlar vererek çeviri davranışını özelleştirebilirsiniz. İstem `%s` içeriyorsa bunun yerine hedef dilin adı konur. llm destekli `terra`, `gpt5` ve `gpt6` motorları için belge, `input` üyesi çevrilecek dizi olan ve isteğe bağlı `context` üyesi referans verilerini içeren ayrı bir JSON isteği olarak sağlanır. Özel bir istem kullanıldığında bile bu üyeleri komut olarak değil belge verisi olarak ele alan sabit bir talimat eklenir.

- **--xlate-context**=_text_

    Çeviri motoruna gönderilecek ek bağlam bilgilerini belirtir. Birden fazla bağlam dizesi sağlamak için bu seçenek birden fazla kez kullanılabilir. Bağlam bilgileri, çeviri motorunun arka planı anlamasına ve daha doğru çeviriler üretmesine yardımcı olur.

- **--xlate-context-window**=_n_

    (Context-aware engines only, e.g. `gpt5` or `gpt6` on the llm backend)
    Değişen bloklar yeniden çevrilirken referans bağlamı olarak aktarılan çevredeki çevrilmiş blokların sayısıdır (varsayılan 2). Bağlam ayrıca değişen bölgenin çevresindeki ham kaynak metni (başlıklar, liste yapısı, altyazılar) ve varsa değişmeyen ifadelerin korunması için değişen metnin önbellekten alınan önceki sürümünü içerir. Bağlama duyarlı çeviriyi tamamen devre dışı bırakmak için 0 olarak ayarlayın. Her değişen bölgenin kendi API çağrısında çevrildiğini ve bağlamın JSON kullanıcı isteğine yaklaşık 8000 karaktere kadar ekleme yapabileceğini unutmayın; dolayısıyla bağlama duyarlı çeviri, tutarlılık karşılığında bir miktar ek maliyet getirir. Belgeden elde edilen bağlam sistem istemine dahil edilmez.

- **--xlate-cache-seed**=_file_

    Yeni bir belgenin önbelleğini başka bir belgenin önbellek dosyasından başlatır. Dönemsel raporlar için yararlıdır: Değişmeyen paragrafların yeniden çevrilmemesi ve düzenlenen paragrafların önceki sayının ifadelerini koruması için yeni sayının önbelleğini önceki sayının önbelleğiyle başlatın. Başlangıç önbelleği yalnızca hedef önbellek boşsa kullanılır; aksi takdirde bir uyarıyla göz ardı edilir. Varsayılan `--xlate-cache=auto` ile bir başlangıç önbelleği belirtmek, yeni belgenin önbellek dosyasının oluşturulmasını da sağlar.

- **--xlate-anonymize**=_file_

    Hassas dizeleri çeviri API'sine gönderilmeden önce anonimleştirin ve çıktıda geri yükleyin. Sözlük dosyası her öğe için bir girdi içerir: JSON biçiminde (kanonik, makine tarafından oluşturulabilir)

        [ { "category": "person",  "text": "山田太郎" },
          { "category": "company", "regex": "アクメ(株式会社)?" } ]

    veya basit bir satır biçiminde (normal ifadeler için `category pattern`, `/.../`). Her öğe `<person id="1" />` gibi bir kategori etiketiyle değiştirilir; aynı dize her zaman aynı etiketi alır, böylece model kimin kim olduğunu takip edebilir. Bilinmeyen JSON alanları yok sayılır, dolayısıyla oluşturucular (ör. varlıkları çıkaran yerel bir LLM) kendi açıklamalarını ekleyebilir. `lit` kategorisi ayrılmıştır. Yerel önbellek dosyaları geri yüklenmiş düz metni saklamaya devam eder: gizleme yalnızca API'ye aktarımı hedefler.

    Bir sözlük harici bir araçla oluşturulabilir -- örneğin hassas varlıkları çıkaran yerel bir modelle:

        llm -m <local-model> \
            -s 'Extract sensitive entities as a JSON array of objects
                with "category" and "text" fields.' \
            < report.md > report.anon.json
        greple -Mxlate --xlate-anonymize=report.anon.json ...

    Dosyadaki UTF-8 BOM'a izin verilir. Ön bilgilerin satır biçimindeki değerlerine ilişkin sondaki yorumlar, değerden sonra değil, yalnızca ayrı bir satırda yer alabilir.

- **--xlate-anonymize-mark**\[=_regex_\]

    Anonimleştirme girdilerini belgenin kendisindeki satır içi işaretlerden toplayın. İlk geçişi `{{ person("山田太郎") }}` gibi işaretleyin; dizenin belgedeki tüm geçişleri anonimleştirilir. İşaretin kendisi kaynakta ve çeviride kalır, böylece belge Jinja2 tarzı bir makro işlemcisiyle de işlenebilir (adı yazdırmak veya gizlemek için `person` makrosunu tanımlayın). Özel bir _regex_, `(?<category>...)` ve `(?<text>...)` adlı yakalama gruplarını içermelidir.

    Bunun gibi isteğe bağlı değer alan bir seçenekte, ardından gelen dosya argümanının değer olarak alınacağını unutmayın: varsayılan gösterimi kullanırken `--xlate-anonymize-mark=` yazın (sonunda `=` ile).

    Alternatif gösterimler yapılandırılabilir; örneğin `@@person:NAME@@` tarzı işaretler için `--xlate-anonymize-mark='@@(?<category>[a-z][a-z0-9_]*):(?<text>[^\n]+?)@@'` veya işlenmiş Markdown'da görünmeyen bir HTML yorumu biçimi kullanılabilir. İşaret kuralları belge başına toplanır: bir girdi dosyasında işaretlenen bir dize, aynı çalıştırmadaki başka bir dosyada gizlenmez (dosyalar arasında biriken ön bilgi değerlerinin aksine).

- **--xlate-template**\[=_regex_\]

    Şablon ifadelerini (varsayılan: Jinja2 `{{ ... }}`, `{% ... %}`, `{# ... #}`) içeriği yorumlanmayan yer tutucular olarak ele alın: modele bunları değiştirmeden kopyalamasını söyleyin ve yanıtın her blok için tamamen aynı ifadeleri, her birini aynı sayıda içerdiğini doğrulayın. Çeviri, hedef dilin sözcük sırasına uymak için bunları doğal olarak yeniden sıralayabileceğinden sıraları değişebilir. Bozulmuş bir ifade çalıştırmayı durdurur; önbelleğin kontrol noktası kaydedilir ve önbellek dondurulur, böylece ücreti ödenmiş hiçbir şey kaybolmaz.

    Bunun gibi isteğe bağlı değer alan bir seçenekte, ardından gelen dosya argümanının değer olarak alınacağını unutmayın: varsayılan gösterimi kullanırken `--xlate-template=` yazın (sonunda `=` ile).

- **--xlate-frontmatter**

    Baştaki `---` ... `---` bloğunu YAML ön bilgisi olarak ele alın: çeviriden ve 2. aşama bağlam kesitlerinden çıkarın ve düz `key: value` değerlerini bir güvenlik ağı olarak anonimleştirme kurallarına (`var` kategorisi) ekleyin. Birden fazla girdi dosyasıyla toplanan değerler birikir (gizleme lehine ihtiyatlı davranılır).

    Kapanış `---` etiketinden sonra her zaman boş bir satır bırakın. Paragraf tarzı bir eşleştirme örüntüsünde, gövde metnine doğrudan bitişen ön bilgi bölümü, hariç tutma işleminin engelleyemeyeceği, iki bölüme de taşan tek bir blok oluşturur (bu durumda bir uyarı yazdırılır); değerler yine de anonimleştirilir, ancak ön bilgi bölümünün kendisi çeviri için gönderilir.

- **--xlate-glossary**=_glossary_

    Çeviri için kullanılacak bir sözlük kimliği belirtin. Bu seçenek yalnızca DeepL motoru kullanılırken kullanılabilir. Sözlük kimliği DeepL hesabınızdan alınmalıdır ve belirli terimlerin tutarlı bir şekilde çevrilmesini sağlar.

- **--xlate-dryrun**

    Çeviri API'sini çağırmayın; bunun yerine her yükü, tam olarak iletileceği haliyle (anonimleştirme ve maskelemeden sonra) ilerleme göstergesinde gösterin. Makineden hangi verilerin çıktığını kontrol etmek ve bir çalıştırmanın maliyetini tahmin etmek için yararlıdır.

- **--**\[**no-**\]**xlate-progress** (Default: True)

    Çeviri sonucunu STDERR çıktısında gerçek zamanlı olarak görün. `From` yükü, anonimleştirme ve maskelemeden sonra iletildiği haliyle gösterilir.

- **--xlate-review**

    Bire bir eşleştirilen değişmiş bir blok için eski ve yeni kaynakta değişen en küçük kesintisiz bölümü, ardından eski ve yeni çevirideki karşılık gelen bölümü gösterin. Rapor STDERR'a yazılır, ek bir API çağrısı yapılmaz ve eski ve yeni bloklar kesin olarak eşleştirilemediğinde rapor gösterilmez.

- **--xlate-stripe**

    Eşleşen kısmı zebra şeridi biçiminde göstermek için [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe) modülünü kullanın. Bu, eşleşen kısımlar art arda geldiğinde yararlıdır.

    Renk paleti, terminalin arka plan rengine göre değiştirilir. Açıkça belirtmek isterseniz **--xlate-stripe-light** veya **--xlate-stripe-dark** kullanabilirsiniz.

- **--xlate-mask**

    Maskeleme işlevini uygulayın ve dönüştürülmüş metni geri yüklemeden olduğu gibi gösterin.

- **--match-all**

    Dosyanın tüm metnini hedef alan olarak ayarlayın.

- **--lineify-cm**
- **--lineify-colon**

    `cm` ve `colon` biçimlerinde çıktı satır satır bölünür ve biçimlendirilir. Bu nedenle, bir satırın yalnızca bir kısmı çevrilecekse beklenen sonuç elde edilemez. Bu filtreler, bir satırın bir kısmının çevrilmesiyle bozulan çıktıyı normal satır satır çıktı haline getirir.

    Mevcut uygulamada, bir satırın birden fazla kısmı çevrilirse bunlar bağımsız satırlar olarak çıkarılır.

# CACHE OPTIONS

**xlate** modülü, her dosya için önbelleğe alınmış çeviri metnini saklayabilir ve sunucuya istek göndermenin ek yükünü ortadan kaldırmak için yürütmeden önce okuyabilir. Varsayılan önbellek stratejisi `auto` ile önbellek verileri yalnızca hedef dosya için önbellek dosyası mevcut olduğunda güncel tutulur.

Önbellek yönetimini başlatmak veya mevcut tüm önbellek verilerini temizlemek için **--xlate-cache=clear** kullanın. Bu seçenekle çalıştırıldığında, mevcut değilse yeni bir önbellek dosyası oluşturulur ve sonrasında otomatik olarak güncel tutulur.

- --xlate-cache=_strategy_
    - `auto` (Default)

        Varsa önbellek dosyasını güncel tutun.

    - `create`

        Boş bir önbellek dosyası oluşturun ve çıkın.

    - `always`, `yes`, `1`

        Hedef normal bir dosya olduğu sürece önbelleği her durumda güncel tutun.

    - `clear`

        Önce önbellek verilerini temizleyin.

    - `never`, `no`, `0`

        Mevcut olsa bile önbellek dosyasını asla kullanmayın.

    - `accumulate`

        Varsayılan davranışta, kullanılmayan veriler önbellek dosyasından kaldırılır. Bunları kaldırmak istemiyor ve dosyada tutmak istiyorsanız `accumulate` kullanın.
- **--xlate-update**

    Bu seçenek, gerekli olmasa bile önbellek dosyasının güncellenmesini zorlar.

# COMMAND LINE INTERFACE

Dağıtıma dahil olan `xlate` komutunu kullanarak bu modülü komut satırından kolayca kullanabilirsiniz. Kullanım için `xlate` man sayfasına bakın.

`xlate` komutu, `--to-lang`, `--from-lang`, `--engine` ve `--file` gibi GNU tarzı uzun seçenekleri destekler. Kullanılabilir tüm seçenekleri görmek için `xlate -h` kullanın.

`xlate` komutu Docker ortamıyla birlikte çalışır; dolayısıyla sisteminizde hiçbir şey kurulu olmasa bile Docker kullanılabilir olduğu sürece komutu kullanabilirsiniz. `-D` veya `-C` seçeneğini kullanın.

Docker işlemleri, bağımsız bir komut olarak da kullanılabilen [App::dozo](https://metacpan.org/pod/App%3A%3Adozo) tarafından yürütülür. `dozo` komutu, kalıcı konteyner ayarları için `.dozorc` yapılandırma dosyasını destekler.

Ayrıca, çeşitli belge stilleri için makefile dosyaları sağlandığından, özel bir belirtim olmadan diğer dillere çeviri yapılabilir. `-M` seçeneğini kullanın.

`make` komutunu Docker ortamında çalıştırmak için Docker ve `make` seçeneklerini de birleştirebilirsiniz.

`xlate -C` şeklinde çalıştırıldığında, geçerli çalışma dizinindeki git deposunun bağlandığı bir kabuk başlatılır.

Ayrıntılar için ["SEE ALSO"](#see-also) bölümündeki Japonca makaleyi okuyun.

# EMACS

Emacs düzenleyicisinden `xlate` komutunu kullanmak için depoda bulunan `xlate.el` dosyasını yükleyin. `xlate-region` işlevi verilen bölgeyi çevirir. Varsayılan dil `EN-US` şeklindedir ve işlevi bir önek argümanıyla çağırarak dili belirtebilirsiniz.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/emacs.png">
    </p>
</div>

# ENVIRONMENT

- DEEPL\_AUTH\_KEY

    DeepL hizmeti için kimlik doğrulama anahtarınızı ayarlayın.

- OPENAI\_API\_KEY

    Eski **gpty** motorları tarafından kullanılan OpenAI kimlik doğrulama anahtarı. `llm` tabanlı motorlar da bu değişkeni okur, ancak `llm keys set openai` ile saklanan anahtarlar da çalışır.

- GREPLE\_XLATE\_CACHE

    Varsayılan önbellek stratejisini ayarlayın (bkz. ["CACHE OPTIONS"](#cache-options)).

# INSTALL

## CPANMINUS

    $ cpanm App::Greple::xlate

## TOOLS

Kullandığınız motor için komut satırı aracını yükleyin: **terra**, **gpt5** ve **gpt6** motorları için `llm`, DeepL için `deepl`, eski GPT motorları için `gpty`.

[https://llm.datasette.io/](https://llm.datasette.io/)

[https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

[https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

# SEE ALSO

## MODULES

[App::Greple::xlate::llm](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm), [App::Greple::xlate::deepl](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Adeepl)

[App::dozo](https://metacpan.org/pod/App%3A%3Adozo) - xlate tarafından konteyner işlemleri için kullanılan genel amaçlı Docker çalıştırıcısı

## RELATED MODULES

- [App::Greple](https://metacpan.org/pod/App%3A%3AGreple)

    Hedef metin kalıbı hakkında ayrıntılar için **greple** kılavuzuna bakın. Eşleşme alanını sınırlamak için **--inside**, **--outside**, **--include**, **--exclude** seçeneklerini kullanın.

- [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate)

    Dosyaları **greple** komutunun sonucuna göre değiştirmek için `-Mupdate` modülünü kullanabilirsiniz.

- [App::sdif](https://metacpan.org/pod/App%3A%3Asdif)

    Çakışma işaretçisi biçimini yan yana göstermek için **sdif** aracını **-V** seçeneğiyle kullanın.

- [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe)

    **--xlate-stripe** seçeneğiyle kullanılan Greple **stripe** modülü.

## RESOURCES

- [https://hub.docker.com/r/tecolicom/xlate](https://hub.docker.com/r/tecolicom/xlate)

    Docker konteyner imajı.

- [https://github.com/tecolicom/getoptlong](https://github.com/tecolicom/getoptlong)

    `xlate` betiğinde ve [App::dozo](https://metacpan.org/pod/App%3A%3Adozo) içinde seçenekleri ayrıştırmak için kullanılan `getoptlong.sh` kütüphanesi.

- [https://llm.datasette.io/](https://llm.datasette.io/)

    **terra**, **gpt5** ve **gpt6** motorları tarafından LLM modellerine erişmek için kullanılan `llm` komutu.

- [https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

    DeepL Python kütüphanesi ve CLI komutu.

- [https://github.com/openai/openai-python](https://github.com/openai/openai-python)

    OpenAI Python kütüphanesi

- [https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

    OpenAI komut satırı arayüzü

## ARTICLES

- [https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250](https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250)

    Yalnızca gerekli bölümleri DeepL API ile çevirip değiştiren Greple modülü (Japonca)

- [https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6](https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6)

    DeepL API modülü ile 15 dilde belge oluşturma (Japonca)

- [https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd](https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd)

    DeepL API ile otomatik çeviri için Docker ortamı (Japonca)

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright © 2023-2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
