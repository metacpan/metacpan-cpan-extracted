# FNA 0.72 · Scambio di chiave post-quantistico

> Questa è la specifica del profilo 0.72 con chiavi pubbliche precondivise e direzioni fisse. Nella 0.80 il dimostratore Perl incluso usa il nuovo profilo per impostazione predefinita. Per riprodurre il v2 con la 0.80, imposta `record_profile => 'fixed'` nelle opzioni delle due parti. Per il percorso continuo e il numero di lunghezza variabile, vedi la [guida TOFU](Guida_FNA_0.80_TOFU.md).

Procedura tecnica per Mario Rossano · Profilo FNA v2 · 3 dicembre 2026

## Accordo diretto tra Bob e Alice

Bob e Alice vogliono usare la stessa lista ordinata di direzioni senza concordare in anticipo una password e senza spedire gli angoli. La 0.72 affida due compiti distinti a due primitive su reticoli modulari. **ML-KEM-768** dà ai due peer un segreto comune. **ML-DSA-65** permette a ciascuno di riconoscere l’identità che ha prodotto i messaggi dello scambio. Dal segreto, dai sali e dal contenuto della conversazione la classe ricava gli angoli FNA.

| Materiale | Chi lo crea | Durata e funzione |
|---|---|---|
| Coppia di identità ML-DSA-65 | Una per Bob e una per Alice | Dura nel tempo. La privata firma, la pubblica verificata identifica il peer. |
| Coppia effimera ML-KEM-768 | Bob | Una per scambio. La pubblica arriva ad Alice, la privata serve a Bob per una decapsulazione. |
| Capsula e segreto condiviso | Alice, usando la pubblica effimera di Bob | Alice invia la capsula e conserva il segreto. Bob ricava lo stesso segreto dalla capsula. |
| Direzioni e chiavi di conferma | Entrambi, localmente | Sono derivate per questa sessione. Sulla rete passano le conferme, gli angoli restano ai due peer. |

**Che cosa cambia dalla 0.71.** Il nuovo accordo usa un meccanismo di incapsulamento. Alice opera sulla chiave pubblica effimera di Bob e gli restituisce una capsula. P-256 ed Ed25519 appartengono al profilo precedente. I quattro metodi Perl conservano gli stessi nomi e argomenti. Per migrare si aggiornano entrambi i peer, si generano le nuove identità ML-DSA-65 e si verificano le rispettive chiavi pubbliche. I messaggi v1 vengono rifiutati senza negoziare un ripiego.

**Che cosa identifica una persona.** Prima del primo scambio, ciascuno associa al peer atteso la sua chiave pubblica ML-DSA-65. Può verificarne l’impronta insieme al titolare su un canale già autenticato. Questo rende possibile lo scambio diretto anche senza un server centrale. La chiave di identità e quella effimera hanno ruoli e cicli di vita differenti.

## Come funzionano le due primitive

### ML-KEM-768 concorda un segreto

**KeyGen.** Bob genera una coppia. In forma semplificata, la costruzione contiene relazioni del tipo `t = A·s + e` su vettori di polinomi con coefficienti modulari. La matrice è ricostruibile da dati pubblici. Il vettore segreto e il piccolo errore introdotto nascondono la relazione esatta. La difficoltà di distinguere questi dati da dati casuali è collegata al problema *Module Learning With Errors*.

**Encaps.** Alice usa la pubblica di Bob e casualità fresca per produrre insieme una capsula `C` di 1.088 byte e un segreto `Z` di 32 byte. La capsula è destinata a Bob. Il segreto alimenta la derivazione di sessione. I 768 del nome indicano il profilo dei parametri, mentre la lunghezza del segreto è 256 bit.

**Decaps.** Bob usa la propria privata per recuperare il materiale da cui deriva `Z` e per verificare internamente la coerenza della capsula. Per una capsula della lunghezza prevista ma internamente incoerente, ML-KEM prevede il rifiuto implicito e produce un valore sostitutivo. Nel protocollo FNA una conferma calcolata con un segreto diverso fallisce e la sessione viene respinta. [NIST FIPS 203, §§ 5–8](https://csrc.nist.gov/pubs/fips/203/final)

### ML-DSA-65 autentica il mittente e i dati firmati

Ogni identità ha una privata per firmare e una pubblica per verificare. Durante la firma, l’algoritmo genera un vettore di mascheramento e un valore iniziale di impegno. Da questo valore e dal messaggio ricava, con una funzione hash, una *sfida*. Combina quindi la sfida con il proprio segreto per formare una risposta. Scarta i tentativi fuori dai limiti previsti, così la risposta pubblicata non rivela informazioni indebite sulla privata. Il verificatore usa la pubblica, il messaggio e la firma per ricostruire e controllare la sfida. Una modifica al messaggio fa fallire la verifica. [NIST FIPS 204, §§ 5–6](https://csrc.nist.gov/pubs/fips/204/final)

| Dimensioni standard in byte | Pubblica grezza | Privata espansa | Risultato trasmissibile |
|---|---:|---:|---|
| ML-KEM-768 | 1.184 | 2.400 | Capsula di 1.088 byte |
| ML-DSA-65 | 1.952 | 4.032 | Firma di 3.309 byte |

I due profili appartengono alla categoria di sicurezza NIST 3. Le dimensioni in tabella sono quelle degli algoritmi. I file PEM o DER includono una codifica e possono rappresentare la privata anche mediante un seme. Le primitive standardizzate sono eseguite dal provider OpenSSL. [FIPS 203, tabelle 2 e 3](https://doi.org/10.6028/NIST.FIPS.203) · [FIPS 204, tabelle 1 e 2](https://doi.org/10.6028/NIST.FIPS.204)

## I tre messaggi, i sali e le direzioni

| Passo | Cosa viaggia | Cosa fa il destinatario |
|---|---|---|
| 1. Bob → Alice, 4.531 byte | Offerta con numero di direzioni, sale di Bob, pubblica KEM effimera e firma di Bob. | Alice verifica la firma con l’identità attesa, convalida la pubblica KEM e incapsula il segreto. |
| 2. Alice → Bob, 4.466 byte | Risposta con sale di Alice, capsula, firma di Alice e conferma del segreto. | Bob verifica la firma, che copre anche la conferma. Poi decapsula e controlla di aver ottenuto il segreto atteso. |
| 3. Bob → Alice, 37 byte | Conferma finale di Bob, specifica per questa conversazione. | Alice controlla la conferma usando il proprio stato e rende disponibile la sessione. |

I tre messaggi occupano in tutto **9.034 byte** prima della codifica di trasporto. Le firme collegano le due identità, i ruoli e i dati effimeri. Le conferme provano il possesso delle chiavi derivate. Gli oggetti Perl di attesa e di sessione restano in memoria presso il peer che li ha creati. Sulla rete si inviano solo le stringhe binarie. Su un trasporto testuale è possibile codificarle in Base64.

**Sale di sessione.** Ogni peer genera 32 byte casuali. I due sali sono pubblici e autenticati. Il digest SHA-256 della loro concatenazione, nell’ordine Bob poi Alice, è il sale di HKDF-Extract. L’input segreto di HKDF è il valore di 32 byte fornito da ML-KEM. Il digest SHA-384 della conversazione collega le successive derivazioni a quello scambio preciso. [RFC 5869, §§ 2–3](https://www.rfc-editor.org/rfc/rfc5869.html)

**Dalle chiavi agli angoli.** Bob può indicare da 4 a 32 direzioni. Omettendo il parametro, Bob ne estrae il numero uniformemente in quell’intervallo. Il numero è pubblico. Dal seme comune ciascun peer genera parole di 16 bit, accetta quelle minori di 65.520, calcola il resto modulo 360 e salta i duplicati. La lista ordinata si ferma al numero richiesto. Gli altri risultati di HKDF sono due chiavi per le conferme e due chiavi per autenticare i record nei due versi.

**Sale di messaggio.** Ogni chiamata a `seal_message` antepone 16 byte casuali freschi al chiaro prima del percorso FNA, anche per un messaggio vuoto. Il destinatario li rimuove in `open_message`. La sessione mantiene la geometria della 0.71 e la sua interfaccia a byte. Per testo Unicode, l’applicazione applica UTF-8 prima della cifratura e lo decodifica dopo la ricezione.

## Eseguire lo scambio in Perl

Serve la CLI **OpenSSL 3.5 o successiva** con ML-KEM-768 e ML-DSA-65 disponibili, su POSIX con `/dev/stdin` e `/dev/stdout`. Il pacchetto comprende la classe, `Crypt::FNA::Validation`, il dimostratore e i test. Dalla directory estratta si può lavorare direttamente con `perl -Ilib`. Per verificare il provider si possono eseguire `openssl list -kem-algorithms` e `openssl list -signature-algorithms` e cercare i due algoritmi. I comandi qui sotto creano identità temporanee per una prova locale.

```sh
umask 077
chiavi_demo=$(mktemp -d)
for peer in bob alice; do
  openssl genpkey -algorithm ML-DSA-65 -out "$chiavi_demo/$peer.pem"
  openssl pkey -in "$chiavi_demo/$peer.pem" -pubout \
    -out "$chiavi_demo/$peer.pub.pem"
done
perl esempio_scambio.pl "$chiavi_demo/bob.pem" "$chiavi_demo/alice.pub.pem" \
  "$chiavi_demo/alice.pem" "$chiavi_demo/bob.pub.pem" 16
```

Su due macchine ciascuno genera e conserva la propria privata. Per confrontare l’impronta si usa la codifica DER della pubblica, ad esempio `openssl pkey -pubin -in bob.pub.pem -outform DER | openssl dgst -sha256`. Per una privata protetta aggiungere `-aes-256-cbc` al comando di generazione e fornire al metodo Perl l’opzione `passphrase`, letta da una fonte riservata. La passphrase locale protegge il file della privata.

```perl
use Crypt::FNA 0.72;
my ($st_b, $offerta) = Crypt::FNA->start_exchange({
    private_key => 'bob.pem', peer_public_key => 'alice.pub.pem',
    directions => 16,
});
my ($st_a, $risposta) = Crypt::FNA->answer_exchange($offerta, {
    private_key => 'alice.pem', peer_public_key => 'bob.pub.pem',
});
my ($bob, $conferma) = Crypt::FNA->finish_exchange($st_b, $risposta);
my $alice = Crypt::FNA->confirm_exchange($st_a, $conferma);

my $record = $bob->seal_message("Ciao Alice!\0\xff");
my $chiaro = $alice->open_message($record);
```

I metodi segnalano gli errori sollevando un’eccezione Perl. Bob verifica la firma di Alice prima di consumare la privata KEM effimera. Dopo una risposta con firma valida, quella privata viene usata una sola volta. Se la successiva conferma fallisce, si riparte con una nuova offerta. Il dimostratore riunisce i due ruoli in un unico processo e verifica anche la risposta da Alice a Bob.

## Formato binario per riprodurre la sessione

Tutte le concatenazioni uniscono byte. Le stringhe tra virgolette sono ASCII. `NUL` vale un byte zero. `I_B` e `I_A` sono le pubbliche grezze ML-DSA-65 delle due identità, in questo ordine. `ek` è la pubblica grezza ML-KEM-768. `u8` è un byte, `u16be` un intero di 16 bit big endian. La firma è ML-DSA-65 pura con contesto FIPS vuoto. La separazione del protocollo si trova nei byte firmati.

```text
D      = "Crypt::FNA/ML-KEM-768+ML-DSA-65/HKDF-SHA256/v2" || NUL
prefix = D || I_B || I_A
ob     = "FNA2B" || u8(n) || sale_B || ek
offer  = ob || Sign_B(prefix || "offer" || NUL || ob)

(Z, C) = ML-KEM-768.Encaps(ek)              # Alice
ab     = "FNA2A" || sale_A || C
T      = SHA384(prefix || "transcript" || NUL || offer || ab)
PRK    = HKDF-Extract-SHA256(SHA256(sale_B || sale_A), Z)
info(L)= D || L || NUL || T
K(L)   = HKDF-Expand-SHA256(PRK, info(L), 32)
tagA   = HMAC-SHA256(K("confirm/A"), T)
reply  = ab || Sign_A(D || "answer" || NUL || T || tagA) || tagA

Z_B    = ML-KEM-768.Decaps(dk_B, C)         # Bob
final  = "FNA2F" || HMAC-SHA256(K("confirm/B"), T)
```

Bob calcola `T` dai propri dati e dalla risposta ricevuta, verifica la firma, ricava `Z_B` e applica la stessa derivazione. Confronta `tagA` prima di produrre `final`. Alice confronta il tag di `final` con quello che ha calcolato localmente. Il segreto ML-KEM e le chiavi HKDF non compaiono sul filo.

**Generazione degli angoli.** Il seme è `K("FNA-direzioni-v2")`. La pagina con indice `i`, a partire da zero, è `HKDF-Expand-SHA256(seme, info("angles/" || u16be(i)), 64)`. Si leggono le pagine in ordine, due byte big endian per volta. Le chiavi per i record sono `K("record/B")` in invio da Bob e `K("record/A")` in invio da Alice.

**Dimensioni dei corpi.** Prima della firma, `ob` misura 1.222 byte e `ab` ne misura 1.125. Le firme occupano 3.309 byte e i tag di conferma 32 byte. Ogni messaggio dell’accordo viene controllato per tipo e lunghezza esatta. I record applicativi mantengono la struttura `FNAM1` e usano le nuove chiavi derivate dalla sessione v2.

## Verifiche riproducibili e fonti

Dalla directory estratta, il primo comando esegue la suite Perl. Per verificare anche il pacchetto installabile si possono eseguire nell’ordine `perl Makefile.PL` e `make test`. Il secondo avvia due scambi con una controparte scritta separatamente in Python. L’opzione Python richiede `cryptography` con i moduli `mlkem` e `mldsa` e un backend che supporti le primitive.

```sh
prove -l t
python3 xt/interoperabilita.py
```

| Verifica | Esito della 0.72 |
|---|---|
| Funzioni Perl, scambio e uso della sessione | 84 test superati su Linux con Perl 5.40.1 e OpenSSL 3.5.9. Comprendono identità protetta da passphrase, record vuoto e messaggio contenente tutti i 256 valori di byte. |
| Autenticazione e versione | Rifiutati identità errata, chiave Ed25519, firma o capsula modificata, messaggio v1 e risposta appartenente a un’altra offerta. |
| Conferme e uso della privata effimera | Un messaggio firmato dal peer di test ma con capsula e conferma incoerenti fallisce. Lo stato consumato impedisce una seconda decapsulazione. |
| Interoperabilità nei due ruoli | Perl Bob con Python Alice e Python Bob con Perl Alice. Coincidono firme verificate, conferme, tutte le 16 direzioni e tag applicativi. Python usa `cryptography` 50.0.0 con backend OpenSSL 4.0.1. |

La controparte Python costruisce e interpreta da sé i messaggi dell’accordo, esegue le primitive PQC tramite la propria libreria e ricalcola la derivazione. Per il controllo dei tag applicativi riutilizza coordinate generate da Perl. La suite Perl verifica separatamente il percorso completo di andata e ritorno. Questi sono test di correttezza e interoperabilità del profilo FNA. La standardizzazione NIST riguarda ML-KEM e ML-DSA.

### Riferimenti tecnici

- [NIST FIPS 203 · ML-KEM](https://csrc.nist.gov/pubs/fips/203/final). Generazione, incapsulamento, decapsulamento, parametri e dimensioni.
- [NIST FIPS 204 · ML-DSA](https://csrc.nist.gov/pubs/fips/204/final). Generazione delle identità, firma, verifica e categorie.
- [NIST SP 800-227 · Key-Encapsulation Mechanisms](https://csrc.nist.gov/pubs/sp/800/227/final). Impiego dei KEM nei protocolli di stabilimento delle chiavi.
- [RFC 5869 · HKDF](https://www.rfc-editor.org/rfc/rfc5869.html). Derivazione delle chiavi con HMAC.
- [OpenSSL 3.5 · pkeyutl](https://docs.openssl.org/3.5/man1/openssl-pkeyutl/). Interfaccia per firme e operazioni KEM usata dalla classe Perl.
