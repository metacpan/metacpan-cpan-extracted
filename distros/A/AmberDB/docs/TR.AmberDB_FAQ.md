[Ana Sayfa](index_tr.html) &nbsp;|&nbsp; [Hakkında](TR.AmberDB-Hakkinda.html) &nbsp;|&nbsp; [Tutorial](TR.AmberDB_Veritabani_Sistemi.html) &nbsp;|&nbsp; [Benchmark](TR.AmberDB-vs-SQLite_Benchmark.html) &nbsp;|&nbsp; [SQL Rehberi](TR.AmberDB-vs-SQL_Kullanim_Rehberi.html) &nbsp;|&nbsp; [SSS](TR.AmberDB_FAQ.html) &nbsp;|&nbsp; [English](EN.AmberDB_FAQ.html)

---

# AmberDB - Sorular ve Cevaplar (SSS)

Bu doküman, AmberDB hakkında en sık sorulan teknik ve mimari soruları ile doğrudan, gerçek üretim deneyimine dayanan yanıtları içerir.

> **English:** [Questions & Answers (`EN.AmberDB_FAQ.md`)](EN.AmberDB_FAQ.html)

---

## İçindekiler

- [Genel ve Konumlandırma](#genel-ve-konumlandırma)
- [Veri Modeli, Şema ve İlişkiler](#veri-modeli-şema-ve-ilişkiler)
- [Depolama Motoru, Serializasyon ve DBI](#depolama-motoru-serializasyon-ve-dbi)
- [Eşzamanlılık, Dayanıklılık ve Yedekleme](#eşzamanlılık-dayanıklılık-ve-yedekleme)
- [İndeksleme, Toplu Aktarım ve Dışa Aktarım](#indeksleme-toplu-aktarım-ve-dışa-aktarım)

---

## Genel ve Konumlandırma

### 1. Neden AmberDB kullanalım?

- **Perl'e gömülüdür:** Ek bir sürücü, wrapper veya SQL katmanı gerektirmeden doğrudan Perl verileriyle çalışır.
- **Sıfır harici servis bağımlılığı:** Başka bir veritabanı motoru, ORM veya ekstra CPAN modülü gerektirmez.
- **Kullanışlı ve zengin özellikler:** Slug üretimi, AJAX otomatik tamamlama (suggestion), facet filtreleri, sıcak/soğuk katmanlama gibi özellikleri yerleşik sunar.
- **Yüksek hız:** 600K kayıtlı testlerde dar aramalarda 1 ms'nin altında sonuç verdi; 400K gibi büyük offset değerlerinde bile B-tree sunucularının yaşadığı darboğaza girmeden hızını korudu.
- **Opsiyonel RAM katmanı:** RAM ve fiziksel disk arasındaki senkronizasyonu otomatik yönetebilir.
- **Güçlü Full-Text Search:** Çeşitli dillerdeki aksanları ve apostrof (`'`) eklerini otomatik tanır.
- **Çok katmanlı veri koruması:** Strict-2PL-Locking ile ACID transaction sağlar, dosyaları dağıtık tutarak hasar riskini azaltır. Günlük journal dosyaları tamamlanmış hiçbir kaydın kaybolmamasını sağlar; `keep_deleted` aktif edilen tablolarda silinen kayıtlar `.del` dosyalarında korunur ve tek komutla geri alınabilir.

### 2. AmberDB güvenilir mi? Daha önce üretimde kullanıldı mı?

2005'ten beri geliştirilmekte ve aktif olarak kullanılmaktadır. Haber portalları, e-ticaret sistemleri (B2B ve B2C), tedarik zinciri yazılımları ve muhasebe programları gibi gerçek üretim projelerinde çalışmıştır.

### 3. AmberDB'de neden ayrı bir daemon yok?

AmberDB, Perl'e gömülü bir veritabanıdır. `use AmberDB; my $adb = AmberDB->new();` dediğiniz anda `$adb` doğrudan programınızın bir parçası olur. Ayrıca tüm işlemler `amberdb` komut satırı aracıyla da yapılabilir (ör. `amberdb read table_name 154` komutu `table_name` tablosundaki `154` numaralı kaydı getirir).

### 4. Ağ sunucusu olarak kullanılabilir mi?

Şu anda yerleşik ağ bağlantısı desteği bulunmamaktadır.

---

## Veri Modeli, Şema ve İlişkiler

### 5. AmberDB "NoSQL" mi yoksa ilişkisel mi?

AmberDB NoSQL'dir ama bu ilişkisel yetenekleri olmadığı anlamına gelmez. Şemalarda tabloları tanımlarken SQL'de olduğu gibi kolonları dış tablolara (`rdbm`) bağlayabilirsiniz. Bu durumda AmberDB motoru dış tabloları sanki iç blokmuş gibi otomatik birleştirir ve `JOIN` ihtiyacını ortadan kaldırır.

### 6. Şema tanımlamak zorunlu mu, yoksa şemasız da çalışıyor mu?

Şema tanımlamak zorunlu değildir; CRUD işlemlerini doğrudan şemasız kullanabilirsiniz. Şemayı sonradan da ekleyebilirsiniz. Ancak sonradan şema tanımlarsanız başlangıçtaki blok düzeniyle uyumlu olduğundan emin olmalısınız, aksi takdirde blok kayması oluşur.

### 7. Şemayı sonradan değiştirebilir miyim?

Bu tavsiye edilmez. Şemanın sonuna yeni blok eklemek genelde güvenlidir; ancak mevcut blokları kaydıracaksanız veri dosyanızı yeni şemaya uyarlayan bir geçiş scripti yazmanız gerekir. Şemada `repeat_blocks` kullanılıyorsa sonuna ekleme yapmak da güvenli değildir.

### 8. Kayıtlar neden Hash yerine Array (dizi) tabanlı tutuluyor?

Array serializasyonu hem daha hızlıdır hem de diskte daha az yer kaplar. Kayıtları hash yapısında tutmak her blokta değerle birlikte anahtarı da saklamayı gerektireceğinden veritabanını gereksiz yere büyütür.

### 9. Ama ben Array yerine Hash olarak kullanmak istiyorum, mümkün mü?

Evet. AmberDB'de ORM yerine kullanılan `inflate`/`deflate` metodları ile kayıtlarınızı şemadaki blok tanımlarına göre hash yapısına çevirip geri döndürebilirsiniz.

### 10. Otomatik SEO/slug üretimi opsiyonel mi?

Elbette opsiyoneldir. Şemada bir tablo için slug üretmek isterseniz `slug_block => [ 2, 5, 4 ]` gibi blok sırası vermeniz yeterlidir.

---

## Depolama Motoru, Serializasyon ve DBI

### 11. Neden Berkeley DB (`DB_File`) tercih edildi?

`DB_File`, eskiden beri Perl standart paketi içinde yer alan, kendini kanıtlamış ve güçlü bir modüldür. Yapılan benchmarklarda "random point read" sorgularında AmberDB'nin alt düzey `table_readid` fonksiyonu SQLite'tan 8-10 kat daha hızlı sonuç vermiştir.

### 12. Hangi Berkeley DB sürümü kullanılıyor? Oracle mı libc mi?

AmberDB, Perl standart paketi içinde yer alan **Berkeley DB 1.x (libc)** sürümünü kullanır.

### 13. Neden `Storable` yerine kendi serializasyonunuzu yazdınız?

`Storable` ikili serializasyona göre bir miktar daha hızlı olabilir; ancak bu fark mikrosaniye düzeyindedir ve ihmal edilebilir. Buna karşılık `Storable`, Perl sürümüne bağımlıdır ve önceki kullanımlarda yedekleme ile sistemler arası migrasyonda uyumsuzluk sorunları çıkarmıştır.

### 14. Neden AmberDB'ye bir DBI sürücüsü (`DBD::AmberDB`) yazmıyorsunuz?

- **AmberDB zaten perl:** DBI'nin amacı farklı veritabanlarını Perl'de kullanılabilir hale getirmektir. AmberDB zaten bir Perl objesi olarak uygulamanıza dahil olur.
- **Hız avantajını öldürür:** `AmberDB`'nin gücü `DB_File` üzerinden doğrudan `read_id` erişimindedir (random point read'de SQLite'tan 8-10 kat hızlı olmasının sebebi budur). Araya SQL parser, `prepare`/`execute` döngüsü ve DBI soyutlama katmanı koymak, mikrosaniyelik erişimi gereksiz yere yavaşlatır.
- **Veri kaybına neden olabilir:** AmberDB satırları düz SQL sütunları değildir; array blokları, repeat_blocks, slug_block, facet filtreleri, RAM-disk katmanları (R0-R4), keep_deleted ve aksana duyarlı Full-Text Search gibi standart SQL'de karşılığı olmayan native yapılar içerir. Bunları SQL'e çevirip kayıpsız geri almak mümkün değildir.

---

## Eşzamanlılık, Dayanıklılık ve Yedekleme

### 15. Eşzamanlı yazma isteklerinde (PSGI/Apache) ne olur?

Strict-2PL-Locking (Strict Two-Phase Locking) koruması devreye girerek yazma işlemlerinin çakışmasını önler.

### 16. Yazma sırasında elektrik kesilirse veya süreç çökerse ne olur?

Veri bozulmaz. Sonraki ilk işlemde tamamlanmamış journal kayıtları otomatik olarak tersine (LIFO rollback) uygulanır.

### 17. Yanlışlıkla silinen bir kaydı geri getirebilir miyim?

Evet. Önemli tabloların şemasında `keep_deleted => 1` bayrağını aktif etmeniz yeterlidir; o tabloda silinen hiçbir kayıt yok olmaz ve `.del` dosyalarında korunur.

### 18. `cp`/`tar` gibi araçlarla yedekleme yapmak güvenli mi?

Kullanılabilir; ancak AmberDB'nin kendi `dump`/`restore` komutunu (`amberdb` CLI üzerinden) kullanmak daha güvenlidir. Bu araç aynı zamanda migrasyon da yapar; örneğin Windows'tan Linux'a taşırken oluşabilecek `DB_File` uyumsuzluklarını çözer.

---

## İndeksleme, Toplu Aktarım ve Dışa Aktarım

### 19. İndeksler her yazmada mı güncelleniyor?

Evet, indeksler yazma anında otomatik güncellenir. İstediğiniz zaman `set_index()` çağırarak indeksleri baştan da oluşturabilirsiniz.

### 20. Toplu veri (CSV) aktarırken yavaşlama olur mu?

Aktarım miktarına ve yönüne bağlıdır. Dışa aktarım (export) çok hızlıdır; yalnızca ana dosyalar CSV'ye dönüştürülür, indeksler aktarılmaz. İçe aktarımda (import) ise veri hem ana tablolara hem şemadaki indekslere yazılır. 600K IMDb verisi (5 tablo ve indeksler) Linux Ubuntu (8 GB RAM, 4 çekirdek) üzerinde 120 saniyede içe aktarılmıştır.

### 21. Verileri dışa aktarmak (CSV, JSON, SQL) kolay mı?

Yerleşik olarak CSV aktarımı (export/import) mevcuttur. Misk Framework ile birlikte Excel aktarımı da desteklenir (Misk, Excel kayıtlarını CSV'ye dönüştürür). XML, JSON ve SQL dışa aktarımı şu an yerleşik değildir.

---

## İlgili Rehberler

- [AmberDB Hakkında](TR.AmberDB-Hakkinda.html)
- [Geliştirici Kılavuzu](TR.AmberDB_Veritabani_Sistemi.html)
- [SQL Karşılaştırmalı Kullanım Rehberi](TR.AmberDB-vs-SQL_Kullanim_Rehberi.html)
- [Büyük Benchmark Raporu (600K Film)](TR.AmberDB-vs-SQLite_Benchmark.html)
- [AmberDB::Locale Rehberi](TR.AmberDB-Locale_Kullanim_Rehberi.html)
