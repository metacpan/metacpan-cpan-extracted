# NAME

App::Greple::xlate - modul dukungan terjemahan untuk greple

# SYNOPSIS

    greple -Mxlate --xlate-engine terra --xlate pattern target-file

    greple -Mxlate --xlate-engine deepl --xlate pattern target-file

Untuk menggunakan GPT-6.3 Astra:

    xlate -e gpt6 -t JA file.txt

Jika `llm models` tidak mencantumkan `gpt-6.3-astra`, lihat petunjuk pendaftaran model di [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6).

# VERSION

Version 2.04

# DESCRIPTION

Modul **Greple** **xlate** menemukan blok teks yang diinginkan dan menggantinya dengan teks terjemahan. Mesin `xlate` default adalah GPT-6.1 Terra (`llm/terra.pm`), yang memanggil perintah [llm](https://llm.datasette.io/); DeepL (`deepl.pm`) dan mesin lama berbasis **gpty** juga disertakan.

Terjemahan disimpan dalam cache per berkas, sehingga menjalankan ulang perintah tidak memerlukan biaya untuk teks yang tidak berubah. Saat dokumen diedit, hanya paragraf yang berubah yang dikirim ulang ke API; mesin yang sadar konteks juga menerima terjemahan di sekitarnya, teks sumber mentah di sekitar perubahan, dan versi sebelumnya dari paragraf yang diedit, sehingga terjemahan baru mempertahankan pilihan kata yang sudah digunakan (lihat **--xlate-context-window**). String sensitif dapat disembunyikan sebelum pengiriman (lihat ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates)).

Untuk menerjemahkan blok teks biasa dalam dokumen yang ditulis dengan gaya pod Perl, gunakan perintah **greple** dengan modul `--xlate-engine terra` dan `perl` seperti berikut:

    greple -Mxlate --xlate-engine terra -Mperl --pod --re '^([\w\pP].*\n)+' --all foo.pm

Dalam perintah ini, string pola `^([\w\pP].*\n)+` berarti baris-baris berurutan yang dimulai dengan karakter alfanumerik atau tanda baca. Perintah ini menampilkan area yang akan diterjemahkan dengan penyorotan. Opsi **--all** digunakan untuk menghasilkan seluruh teks.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/select-area.png">
    </p>
</div>

Kemudian tambahkan opsi `--xlate` untuk menerjemahkan area yang dipilih. Selanjutnya, perintah ini akan menemukan bagian yang diinginkan dan menggantinya dengan keluaran mesin terjemahan.

Secara default, teks asli dan terjemahan dicetak dalam format "conflict marker" yang kompatibel dengan [git(1)](http://man.he.net/man1/git). Dengan menggunakan format `ifdef`, Anda dapat memperoleh bagian yang diinginkan dengan mudah menggunakan perintah [unifdef(1)](http://man.he.net/man1/unifdef). Format keluaran dapat ditentukan dengan opsi **--xlate-format**.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/format-conflict.png">
    </p>
</div>

Jika ingin menerjemahkan seluruh teks, gunakan opsi **--match-all**. Ini adalah cara singkat untuk menentukan pola `(?s).+` yang cocok dengan seluruh teks.

Data berformat conflict marker dapat dilihat secara berdampingan dengan perintah [sdif](https://metacpan.org/pod/App%3A%3Asdif) menggunakan opsi `-V`. Karena perbandingan per string tidak bermakna, opsi `--no-cdif` disarankan. Jika tidak perlu mewarnai teks, tentukan `--no-textcolor` (atau `--no-tc`).

    sdif -V --no-filename --no-tc --no-cdif data_shishin.deepl-EN-US.cm

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/sdif-cm-view.png">
    </p>
</div>

# NORMALIZATION

Pemrosesan dilakukan dalam unit yang ditentukan, tetapi rangkaian beberapa baris teks yang tidak kosong dikonversi bersama menjadi satu baris. Operasi ini dilakukan sebagai berikut:

- Hapus spasi di awal dan akhir setiap baris.
- Jika sebuah baris berakhir dengan karakter tanda baca lebar penuh, gabungkan dengan baris berikutnya.
- Jika sebuah baris berakhir dengan karakter lebar penuh dan baris berikutnya dimulai dengan karakter lebar penuh, gabungkan kedua baris tersebut.
- Jika akhir atau awal baris bukan karakter lebar penuh, gabungkan keduanya dengan menyisipkan karakter spasi.

Data cache dikelola berdasarkan teks yang dinormalisasi, sehingga meskipun dilakukan perubahan yang tidak memengaruhi hasil normalisasi, data terjemahan dalam cache tetap berlaku.

Proses normalisasi ini hanya dilakukan untuk pola pertama (ke-0) dan pola bernomor genap. Jadi, jika dua pola ditentukan seperti berikut, teks yang cocok dengan pola pertama akan diproses setelah normalisasi, dan tidak ada proses normalisasi yang dilakukan pada teks yang cocok dengan pola kedua.

    greple -Mxlate -E normalized -E not-normalized

Oleh karena itu, gunakan pola pertama untuk teks yang akan diproses dengan menggabungkan beberapa baris menjadi satu baris, dan gunakan pola kedua untuk teks yang sudah diformat. Jika tidak ada teks yang cocok dengan pola pertama, gunakan pola yang tidak cocok dengan apa pun, seperti `(?!)`.

# MASKING

Terkadang, ada bagian teks yang tidak ingin diterjemahkan. Misalnya, tag dalam berkas markdown. DeepL menyarankan agar dalam kasus tersebut, bagian teks yang akan dikecualikan diubah menjadi tag XML, diterjemahkan, lalu dipulihkan setelah penerjemahan selesai. Untuk mendukung hal ini, bagian yang akan disamarkan dari penerjemahan dapat ditentukan.

    --xlate-setopt maskfile=MASKPATTERN

Ini akan menafsirkan setiap baris dalam berkas `MASKPATTERN` sebagai ekspresi reguler, menerjemahkan string yang cocok dengannya, dan mengembalikannya setelah pemrosesan. Baris yang diawali dengan `#` diabaikan.

Pola yang kompleks dapat ditulis dalam beberapa baris dengan karakter baris baru yang di-escape menggunakan garis miring terbalik.

Bagaimana teks diubah oleh penyamaran dapat dilihat dengan opsi **--xlate-mask**.

Placeholder penyamaran adalah tag XML penutup otomatis yang terbentuk dengan benar, seperti `` `llm models` ``. Engine LLM berbasis JSON menerima tag tersebut dalam array inputnya. Untuk DeepL, permintaan yang berisi tag penanda di-escape dan dibungkus dalam root sementara `<xlate>`, dengan penanganan tag XML diaktifkan dan setiap kategori penanda didaftarkan sebagai tag non-pemisah. Pembungkus tersebut dihapus sebelum placeholder divalidasi dan dipulihkan.

Penyamaran melindungi markup agar tidak diterjemahkan. Untuk menyembunyikan string sensitif dari layanan penerjemahan itu sendiri, lihat ["ANONYMIZATION AND TEMPLATES"](#anonymization-and-templates); keduanya dapat digunakan bersama.

Antarmuka ini bersifat eksperimental dan dapat berubah di masa mendatang.

# ANONYMIZATION AND TEMPLATES

String sensitif dapat disembunyikan sebelum dikirim ke API penerjemahan dan dipulihkan dalam output. Tersedia tiga sumber aturan anonimisasi: berkas kamus (**--xlate-anonymize**), tanda inline dalam dokumen itu sendiri (**--xlate-anonymize-mark**), dan nilai front matter YAML (**--xlate-frontmatter**). Setiap string diganti dengan tag kategori seperti `<person id="1" />` selama transmisi. Penyembunyian hanya berlaku untuk transmisi API: berkas cache lokal menyimpan teks biasa yang telah dipulihkan. Gunakan **--xlate-dryrun** untuk memeriksa dengan tepat apa yang akan dikirim.

Untuk dokumen formulir (laporan triwulanan dan sejenisnya), tentukan aktor terlebih dahulu dan rujuk mereka dalam isi dokumen:

    ---
    報告者: 山田太郎
    発注会社: アクメ株式会社
    ---
    本件について {{ 報告者 }} が調査を行った。

Terjemahkan templat sekali untuk setiap bahasa dengan `--xlate-template` (dan `--xlate-frontmatter` jika nilainya disimpan dalam berkas), lalu render setiap kasus dengan mode mandiri **pandoc-embedz** -- nilai di bawah `global:` dalam konfigurasi eksternal sama sekali tidak dikirim ke API penerjemahan:

    greple -Mxlate --xlate --xlate-engine=gpt5 --xlate-to=EN-US \
           --xlate-template= --xlate-format=xtxt \
           --match-paragraph --all --need=0 \
           report-template.md > report-template.EN.md
    pandoc-embedz --standalone report-template.EN.md \
                  -c case-123.yaml -o report-123.EN.md < /dev/null

Untuk tanda inline, konfigurasi definisi makro memungkinkan templat terjemahan yang sama dirender dengan nama asli atau versi yang disunting:

    # macros.yaml           # macros-redacted.yaml
    preamble: |             preamble: |
      {% macro person(name) %}{{ name }}{% endmacro %}
                              {% macro person(name) %}(関係者){% endmacro %}

Kecualikan blok embedz dari terjemahan jika dokumen memuatnya:

    --exclude '^```embedz\n(?s:.*?)^```\n'

# OPTIONS

- **--xlate**
- **--xlate-color**
- **--xlate-fold**
- **--xlate-fold-width**=_n_ (Default: 70)

    Jalankan proses penerjemahan untuk setiap area yang cocok.

    Tanpa opsi ini, **greple** berperilaku seperti perintah pencarian biasa. Dengan demikian, Anda dapat memeriksa bagian file yang akan diterjemahkan sebelum menjalankan proses sebenarnya.

    Hasil perintah dikirim ke keluaran standar, jadi alihkan ke file jika perlu, atau pertimbangkan untuk menggunakan modul [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate).

    Opsi **--xlate** memanggil opsi **--xlate-color** dengan opsi **--color=never**.

    Dengan opsi **--xlate-fold**, teks hasil konversi dilipat sesuai lebar yang ditentukan. Lebar default adalah 70 dan dapat diatur dengan opsi **--xlate-fold-width**. Empat kolom dicadangkan untuk operasi run-in, sehingga setiap baris dapat memuat paling banyak 74 karakter.

- **--xlate-engine**=_engine_

    Menentukan mesin penerjemahan yang akan digunakan.

    Saat ini, mesin berikut tersedia

    - **terra**: gpt-6.1-terra (default for `xlate` and `XLATE.mk`)

        Periksa dukungan dengan `llm models -m gpt-6.1-terra --options`. Mesin ini menggunakan cache `FILE.xlate-terra-LANG.json` terpisah. Untuk menggunakan kembali mesin default sebelumnya dan cache-nya, gunakan `xlate -e gpt5` atau atur `XLATE_ENGINE=gpt5` di Make.

    - **gpt6**: gpt-6.3-astra (via the `llm` command; see
    [App::Greple::xlate::llm::gpt6](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm%3A%3Agpt6) untuk pendaftaran model)
    - **gpt5**: gpt-5.6-terra (via the `llm` command)
    - **deepl**: DeepL API (via the `deepl` command)
    - **gpt3**: gpt-3.5-turbo (legacy, via the `gpty` command)
    - **gpt4o**: gpt-4o-mini (legacy, via the `gpty` command)

    Modul mesin dicari terlebih dahulu di namespace backend (`llm`, lalu `gpty`), kemudian langsung di bawah `App::Greple::xlate`. Jadi `gpt5` memuat `App::Greple::xlate::llm::gpt5` yang memanggil perintah `llm`, sedangkan `gpt4o` beralih ke `App::Greple::xlate::gpty::gpt4o`. Gunakan `--xlate-setopt backend=gpty` untuk memaksakan penggunaan backend tertentu.

- **--xlate-labor**
- **--xlabor**

    Alih-alih memanggil mesin penerjemahan, Anda diharapkan mengerjakannya sendiri. Setelah teks yang akan diterjemahkan disiapkan, teks tersebut disalin ke papan klip. Anda diharapkan menempelkannya ke formulir, menyalin hasilnya ke papan klip, lalu menekan Enter.

- **--xlate-to** (Default: `EN-US`)

    Tentukan bahasa target. Mesin LLM menerima nama atau kode bahasa apa pun yang dipahami model; nilai tersebut disisipkan ke dalam prompt penerjemahan. Anda dapat memperoleh daftar bahasa yang tersedia dengan perintah `deepl languages` saat menggunakan mesin **DeepL**.

- **--xlate-from** (Default: `ORIGINAL`)

    Label yang digunakan untuk teks asli dalam format keluaran `conflict`, `colon`, dan `ifdef`. Dengan mesin **DeepL**, nilai selain default juga diteruskan sebagai bahasa sumber.

- **--xlate-format**=_format_ (Default: `conflict`)

    Tentukan format keluaran untuk teks asli dan terjemahan.

    Format berikut selain `xtxt` mengasumsikan bahwa bagian yang akan diterjemahkan adalah kumpulan baris. Sebenarnya, hanya sebagian dari sebuah baris dapat diterjemahkan, tetapi menentukan format selain `xtxt` tidak akan menghasilkan keluaran yang bermakna.

    - **conflict**, **cm**

        Teks asli dan hasil konversi dicetak dalam format penanda konflik [git(1)](http://man.he.net/man1/git).

            <<<<<<< ORIGINAL
            original text
            =======
            translated Japanese text
            >>>>>>> JA

        Anda dapat memulihkan file asli dengan perintah [sed(1)](http://man.he.net/man1/sed) berikut.

            sed -e '/^<<<<<<< /d' -e '/^=======$/,/^>>>>>>> /d'

    - **colon**, _:::::::_

        Teks asli dan terjemahan dikeluarkan dalam gaya kontainer kustom Markdown.

            ::::::: ORIGINAL
            original text
            :::::::
            ::::::: JA
            translated Japanese text
            :::::::

        Teks di atas akan diterjemahkan menjadi bentuk berikut dalam HTML.

            <div class="ORIGINAL">
            original text
            </div>
            <div class="JA">
            translated Japanese text
            </div>

        Jumlah tanda titik dua secara default adalah 7. Jika Anda menentukan urutan tanda titik dua seperti `:::::`, urutan tersebut digunakan sebagai pengganti 7 tanda titik dua.

    - **ifdef**

        Teks asli dan hasil konversi dicetak dalam format [cpp(1)](http://man.he.net/man1/cpp) `#ifdef`.

            #ifdef ORIGINAL
            original text
            #endif
            #ifdef JA
            translated Japanese text
            #endif

        Anda dapat mengambil hanya teks Jepang dengan perintah **unifdef**:

            unifdef -UORIGINAL -DJA foo.ja.pm

    - **space**
    - **space+**

        Teks asli dan hasil konversi dicetak dengan dipisahkan oleh satu baris kosong. Untuk `space+`, baris baru juga ditambahkan setelah teks hasil konversi.

    - **xtxt**

        Jika formatnya adalah `xtxt` (teks terjemahan) atau tidak dikenal, hanya teks terjemahan yang dicetak.

- **--xlate-maxlen**=_chars_ (Default: 0)

    Tentukan panjang maksimum teks yang dikirim ke API sekaligus. Nilai default 0 berarti batas bawaan mesin: untuk layanan akun DeepL gratis, batasnya adalah 128K untuk API (**--xlate**) dan 5000 untuk antarmuka clipboard (**--xlate-labor**). Anda mungkin dapat mengubah nilai ini jika menggunakan layanan Pro.

- **--xlate-maxline**=_n_ (Default: 0)

    Tentukan jumlah baris teks maksimum yang dikirim ke API sekaligus.

    Tetapkan nilai ini ke 1 jika Anda ingin menerjemahkan satu baris setiap kali. Opsi ini didahulukan daripada opsi `--xlate-maxlen`.

- **--xlate-prompt**=_text_

    Tentukan prompt khusus yang akan dikirim ke mesin penerjemahan. Opsi ini tersedia untuk mesin LLM (`gpt3`, `gpt4o`, `terra`, `gpt5`, `gpt6`), tetapi tidak untuk DeepL. Anda dapat menyesuaikan perilaku penerjemahan dengan memberikan instruksi khusus kepada model AI. Jika prompt berisi `%s`, bagian tersebut akan diganti dengan nama bahasa sasaran. Untuk mesin `terra`, `gpt5`, dan `gpt6` yang didukung LLM, dokumen diberikan secara terpisah sebagai permintaan JSON yang anggota `input`-nya adalah array yang akan diterjemahkan dan anggota opsional `context`-nya berisi data referensi. Instruksi tetap yang memperlakukan anggota tersebut sebagai data dokumen, bukan perintah, ditambahkan meskipun prompt khusus digunakan.

- **--xlate-context**=_text_

    Tentukan informasi konteks tambahan yang akan dikirim ke mesin penerjemahan. Opsi ini dapat digunakan beberapa kali untuk memberikan beberapa string konteks. Informasi konteks membantu mesin penerjemahan memahami latar belakang dan menghasilkan terjemahan yang lebih akurat.

- **--xlate-context-window**=_n_

    (Context-aware engines only, e.g. `gpt5` or `gpt6` on the llm backend)
    Jumlah blok terjemahan di sekitarnya yang diteruskan sebagai konteks referensi saat menerjemahkan ulang blok yang berubah (default 2). Konteks juga mencakup teks sumber mentah di sekitar bagian yang berubah (judul, struktur daftar, keterangan) dan, jika tersedia, versi sebelumnya dari teks yang berubah yang diambil dari cache, agar susunan kata yang tidak berubah tetap dipertahankan. Tetapkan ke 0 untuk menonaktifkan penerjemahan yang mempertimbangkan konteks sepenuhnya. Perhatikan bahwa setiap bagian yang berubah diterjemahkan dalam pemanggilan API tersendiri dan konteks dapat menambahkan hingga sekitar 8000 karakter ke permintaan pengguna JSON, sehingga penerjemahan yang mempertimbangkan konteks menambah biaya demi konsistensi. Konteks yang berasal dari dokumen tidak disertakan dalam prompt sistem.

- **--xlate-cache-seed**=_file_

    Inisialisasi cache dokumen baru dari file cache dokumen lain. Berguna untuk laporan berkala: isi cache edisi baru dengan cache edisi sebelumnya, agar paragraf yang tidak berubah tidak diterjemahkan ulang dan paragraf yang diedit tetap menggunakan susunan kata edisi sebelumnya. Data awal hanya digunakan jika cache target kosong; jika tidak, data tersebut diabaikan dan peringatan diberikan. Dengan `--xlate-cache=auto` default, penentuan data awal juga berarti pembuatan file cache dokumen baru.

- **--xlate-anonymize**=_file_

    Anonimkan string sensitif sebelum dikirim ke API penerjemahan, lalu pulihkan dalam output. File kamus berisi satu entri per item: dalam JSON (kanonis, dapat dibuat secara otomatis)

        [ { "category": "person",  "text": "山田太郎" },
          { "category": "company", "regex": "アクメ(株式会社)?" } ]

    atau dalam format baris sederhana (`category pattern`, `/.../` untuk regex). Setiap item diganti dengan tag kategori seperti `<person id="1" />`; string yang sama selalu mendapat tag yang sama, sehingga model dapat membedakan siapa adalah siapa. Field JSON yang tidak dikenal diabaikan, sehingga generator (misalnya LLM lokal yang mengekstrak entitas) dapat menambahkan anotasinya sendiri. Kategori `lit` dicadangkan. File cache lokal tetap menyimpan teks biasa yang telah dipulihkan: penyembunyian hanya ditujukan untuk transmisi API.

    Kamus dapat dibuat oleh alat eksternal -- misalnya model lokal yang mengekstrak entitas sensitif:

        llm -m <local-model> \
            -s 'Extract sensitive entities as a JSON array of objects
                with "category" and "text" fields.' \
            < report.md > report.anon.json
        greple -Mxlate --xlate-anonymize=report.anon.json ...

    BOM UTF-8 dalam file diperbolehkan. Nilai dalam format baris front matter hanya dapat memiliki komentar di akhir pada baris tersendiri, bukan setelah nilai.

- **--xlate-anonymize-mark**\[=_regex_\]

    Kumpulkan entri anonimisasi dari penanda inline dalam dokumen itu sendiri. Tandai kemunculan pertama seperti `{{ person("山田太郎") }}` dan setiap kemunculan string tersebut di seluruh dokumen akan dianonimkan. Penanda itu sendiri tetap ada dalam sumber dan terjemahan, sehingga dokumen juga dapat diproses oleh pemroses makro bergaya Jinja2 (definisikan makro `person` untuk mencetak atau menyamarkan nama). _regex_ kustom harus berisi capture bernama `(?<category>...)` dan `(?<text>...)`.

    Perhatikan bahwa dengan opsi bernilai opsional seperti ini, argumen file setelahnya akan dianggap sebagai nilai: tulis `--xlate-anonymize-mark=` (dengan `=` di akhir) saat menggunakan notasi default.

    Notasi alternatif dapat dikonfigurasi, misalnya `--xlate-anonymize-mark='@@(?<category>[a-z][a-z0-9_]*):(?<text>[^\n]+?)@@'` untuk penanda bergaya `@@person:NAME@@`, atau bentuk komentar HTML yang tetap tidak terlihat dalam Markdown yang dirender. Aturan penanda dikumpulkan per dokumen: string yang ditandai dalam satu file input tidak disembunyikan dalam file lain pada proses yang sama (tidak seperti nilai front matter, yang terakumulasi antarfile).

- **--xlate-template**\[=_regex_\]

    Perlakukan ekspresi template (default: Jinja2 `{{ ... }}`, `{% ... %}`, `{# ... #}`) sebagai placeholder opak: instruksikan model untuk menyalinnya tanpa perubahan dan verifikasi, per blok, bahwa respons berisi ekspresi yang persis sama, masing-masing dengan jumlah kemunculan yang sama. Urutannya dapat berubah, karena penerjemahan memang dapat mengurutkannya ulang agar sesuai dengan urutan kata bahasa target. Ekspresi yang rusak membatalkan proses; cache disimpan sebagai checkpoint dan dibekukan, sehingga tidak ada hasil berbayar yang hilang.

    Perhatikan bahwa dengan opsi bernilai opsional seperti ini, argumen file setelahnya akan dianggap sebagai nilai: tulis `--xlate-template=` (dengan `=` di akhir) saat menggunakan notasi default.

- **--xlate-frontmatter**

    Perlakukan blok `---` ... `---` di awal sebagai front matter YAML: kecualikan dari penerjemahan dan potongan konteks fase 2, lalu tambahkan nilai datar `key: value` ke aturan anonimisasi (kategori `var`) sebagai pengaman. Dengan beberapa file input, nilai yang dikumpulkan akan terakumulasi (mengutamakan penyembunyian jika ada keraguan).

    Selalu sisakan satu baris kosong setelah `---` penutup. Dengan pola pencocokan bergaya paragraf, front matter yang langsung diikuti teks isi membentuk satu blok yang melintasi keduanya sehingga tidak dapat dikecualikan (peringatan akan ditampilkan dalam kasus tersebut); nilainya tetap dianonimkan, tetapi front matter itu sendiri akan dikirim untuk diterjemahkan.

- **--xlate-glossary**=_glossary_

    Tentukan ID glosarium yang akan digunakan untuk penerjemahan. Opsi ini hanya tersedia saat menggunakan mesin DeepL. ID glosarium harus diperoleh dari akun DeepL Anda dan memastikan penerjemahan istilah tertentu secara konsisten.

- **--xlate-dryrun**

    Jangan panggil API penerjemahan; sebagai gantinya, tampilkan melalui tampilan progres setiap payload persis seperti yang akan dikirim (setelah anonimisasi dan masking). Berguna untuk memeriksa apa yang keluar dari mesin dan memperkirakan biaya satu kali proses.

- **--**\[**no-**\]**xlate-progress** (Default: True)

    Lihat hasil penerjemahan secara real time pada keluaran STDERR. Payload `From` ditampilkan seperti yang dikirim, setelah anonimisasi dan masking.

- **--xlate-review**

    Untuk blok yang berubah dengan korespondensi satu-ke-satu, tampilkan rentang perubahan berurutan terkecil dalam sumber lama dan baru, diikuti rentang yang sesuai dalam terjemahan lama dan baru. Laporan ditulis ke STDERR, tidak melakukan panggilan API tambahan, dan tidak ditampilkan jika blok lama dan baru tidak dapat dipasangkan secara pasti.

- **--xlate-stripe**

    Gunakan modul [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe) untuk menampilkan bagian yang cocok dengan pola garis zebra. Ini berguna ketika bagian-bagian yang cocok terhubung secara berurutan.

    Palet warna diubah sesuai dengan warna latar belakang terminal. Jika ingin menentukannya secara eksplisit, Anda dapat menggunakan **--xlate-stripe-light** atau **--xlate-stripe-dark**.

- **--xlate-mask**

    Jalankan fungsi masking dan tampilkan teks yang dikonversi apa adanya tanpa pemulihan.

- **--match-all**

    Tetapkan seluruh teks file sebagai area target.

- **--lineify-cm**
- **--lineify-colon**

    Dalam format `cm` dan `colon`, keluaran dipisah dan diformat baris demi baris. Oleh karena itu, jika hanya sebagian baris yang akan diterjemahkan, hasil yang diharapkan tidak dapat diperoleh. Filter ini memperbaiki keluaran yang rusak akibat penerjemahan sebagian baris menjadi keluaran normal baris demi baris.

    Dalam implementasi saat ini, jika beberapa bagian dari satu baris diterjemahkan, bagian-bagian tersebut dikeluarkan sebagai baris terpisah.

# CACHE OPTIONS

Modul **xlate** dapat menyimpan cache teks terjemahan untuk setiap file dan membacanya sebelum eksekusi untuk menghilangkan overhead permintaan ke server. Dengan strategi cache default `auto`, modul ini hanya memelihara data cache ketika file cache untuk file target ada.

Gunakan **--xlate-cache=clear** untuk memulai pengelolaan cache atau membersihkan semua data cache yang ada. Setelah dijalankan dengan opsi ini, file cache baru akan dibuat jika belum ada, lalu dipelihara secara otomatis setelahnya.

- --xlate-cache=_strategy_
    - `auto` (Default)

        Pelihara file cache jika ada.

    - `create`

        Buat file cache kosong dan keluar.

    - `always`, `yes`, `1`

        Tetap pelihara cache selama target berupa file biasa.

    - `clear`

        Bersihkan data cache terlebih dahulu.

    - `never`, `no`, `0`

        Jangan pernah gunakan file cache meskipun ada.

    - `accumulate`

        Secara default, data yang tidak digunakan dihapus dari file cache. Jika Anda tidak ingin menghapusnya dan ingin menyimpannya dalam file, gunakan `accumulate`.
- **--xlate-update**

    Opsi ini memaksa pembaruan file cache meskipun tidak diperlukan.

# COMMAND LINE INTERFACE

Anda dapat menggunakan modul ini dengan mudah dari baris perintah menggunakan perintah `xlate` yang disertakan dalam distribusi. Lihat halaman man `xlate` untuk penggunaannya.

Perintah `xlate` mendukung opsi panjang bergaya GNU seperti `--to-lang`, `--from-lang`, `--engine`, dan `--file`. Gunakan `xlate -h` untuk melihat semua opsi yang tersedia.

Perintah `xlate` bekerja bersama lingkungan Docker, sehingga meskipun Anda tidak memiliki apa pun yang terinstal, Anda dapat menggunakannya selama Docker tersedia. Gunakan opsi `-D` atau `-C`.

Operasi Docker ditangani oleh [App::dozo](https://metacpan.org/pod/App%3A%3Adozo), yang juga dapat digunakan sebagai perintah mandiri. Perintah `dozo` mendukung file konfigurasi `.dozorc` untuk pengaturan kontainer yang persisten.

Selain itu, karena makefile untuk berbagai gaya dokumen disediakan, penerjemahan ke bahasa lain dapat dilakukan tanpa spesifikasi khusus. Gunakan opsi `-M`.

Anda juga dapat menggabungkan opsi Docker dan `make` sehingga dapat menjalankan `make` di lingkungan Docker.

Menjalankan perintah seperti `xlate -C` akan meluncurkan shell dengan repositori git kerja saat ini terpasang.

Baca artikel berbahasa Jepang di bagian ["SEE ALSO"](#see-also) untuk detailnya.

# EMACS

Muat file `xlate.el` yang disertakan dalam repositori untuk menggunakan perintah `xlate` dari editor Emacs. Fungsi `xlate-region` menerjemahkan wilayah yang ditentukan. Bahasa default adalah `EN-US` dan Anda dapat menentukan bahasa dengan memanggilnya menggunakan argumen prefiks.

<div>
    <p>
    <img width="750" src="https://raw.githubusercontent.com/kaz-utashiro/App-Greple-xlate/main/images/emacs.png">
    </p>
</div>

# ENVIRONMENT

- DEEPL\_AUTH\_KEY

    Atur kunci autentikasi Anda untuk layanan DeepL.

- OPENAI\_API\_KEY

    Kunci autentikasi OpenAI, yang digunakan oleh mesin **gpty** lama. Mesin berbasis `llm` juga membaca variabel ini, tetapi kunci yang disimpan dengan `llm keys set openai` juga dapat digunakan.

- GREPLE\_XLATE\_CACHE

    Atur strategi cache default (lihat ["CACHE OPTIONS"](#cache-options)).

# INSTALL

## CPANMINUS

    $ cpanm App::Greple::xlate

## TOOLS

Instal alat baris perintah untuk mesin yang Anda gunakan: `llm` untuk mesin **terra**, **gpt5**, dan **gpt6**, `deepl` untuk DeepL, `gpty` untuk mesin GPT lama.

[https://llm.datasette.io/](https://llm.datasette.io/)

[https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

[https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

# SEE ALSO

## MODULES

[App::Greple::xlate::llm](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Allm), [App::Greple::xlate::deepl](https://metacpan.org/pod/App%3A%3AGreple%3A%3Axlate%3A%3Adeepl)

[App::dozo](https://metacpan.org/pod/App%3A%3Adozo) - Pelaksana Docker generik yang digunakan oleh xlate untuk operasi kontainer

## RELATED MODULES

- [App::Greple](https://metacpan.org/pod/App%3A%3AGreple)

    Lihat manual **greple** untuk detail tentang pola teks target. Gunakan opsi **--inside**, **--outside**, **--include**, **--exclude** untuk membatasi area pencocokan.

- [App::Greple::update](https://metacpan.org/pod/App%3A%3AGreple%3A%3Aupdate)

    Anda dapat menggunakan modul `-Mupdate` untuk memodifikasi file berdasarkan hasil perintah **greple**.

- [App::sdif](https://metacpan.org/pod/App%3A%3Asdif)

    Gunakan **sdif** untuk menampilkan format penanda konflik secara berdampingan dengan opsi **-V**.

- [App::Greple::stripe](https://metacpan.org/pod/App%3A%3AGreple%3A%3Astripe)

    Modul Greple **stripe** yang digunakan dengan opsi **--xlate-stripe**.

## RESOURCES

- [https://hub.docker.com/r/tecolicom/xlate](https://hub.docker.com/r/tecolicom/xlate)

    Image kontainer Docker.

- [https://github.com/tecolicom/getoptlong](https://github.com/tecolicom/getoptlong)

    Pustaka `getoptlong.sh` yang digunakan untuk penguraian opsi dalam skrip `xlate` dan [App::dozo](https://metacpan.org/pod/App%3A%3Adozo).

- [https://llm.datasette.io/](https://llm.datasette.io/)

    Perintah `llm` yang digunakan oleh mesin **terra**, **gpt5**, dan **gpt6** untuk mengakses model LLM.

- [https://github.com/DeepLcom/deepl-python](https://github.com/DeepLcom/deepl-python)

    Pustaka Python dan perintah CLI DeepL.

- [https://github.com/openai/openai-python](https://github.com/openai/openai-python)

    Pustaka Python OpenAI

- [https://github.com/tecolicom/App-gpty](https://github.com/tecolicom/App-gpty)

    Antarmuka baris perintah OpenAI

## ARTICLES

- [https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250](https://qiita.com/kaz-utashiro/items/1c1a51a4591922e18250)

    Modul Greple untuk menerjemahkan dan mengganti hanya bagian yang diperlukan dengan API DeepL (dalam bahasa Jepang)

- [https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6](https://qiita.com/kaz-utashiro/items/a5e19736416ca183ecf6)

    Membuat dokumen dalam 15 bahasa dengan modul API DeepL (dalam bahasa Jepang)

- [https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd](https://qiita.com/kaz-utashiro/items/1b9e155d6ae0620ab4dd)

    Lingkungan Docker untuk penerjemahan otomatis dengan API DeepL (dalam bahasa Jepang)

# AUTHOR

Kazumasa Utashiro

# LICENSE

Copyright © 2023-2026 Kazumasa Utashiro.

This library is free software; you can redistribute it and/or modify
it under the same terms as Perl itself.
