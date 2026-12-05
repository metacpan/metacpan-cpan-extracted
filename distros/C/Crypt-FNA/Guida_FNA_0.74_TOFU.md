# Crypt::FNA 0.74 su due VM con TOFU

Alice ascolta su TCP. Bob apre la connessione. Ogni macchina conserva la propria privata **ML-DSA-65**. I due programmi si inviano le pubbliche d'identità, verificano le firme dello scambio e associano ciascuna identità a un contatto locale. Il primo collegamento richiede la tua conferma in entrambi i terminali. Ai collegamenti successivi la verifica è automatica. **Una chiave cambiata interrompe la chat prima dello scambio dei messaggi.**

**Requisiti.** Su ciascuna VM servono Perl, `IO::Socket::IP` e la CLI **OpenSSL 3.5.10**, oppure una successiva versione compatibile, con ML-KEM-768 e ML-DSA-65 abilitati. I comandi sotto sono per Bash su Linux. La conferma interattiva usa `/dev/tty`, il backend OpenSSL usa `/dev/stdin` e `/dev/stdout`. Conserva i dati di fiducia su un filesystem locale POSIX con supporto agli hard link.

## 1. Selezionare OpenSSL

Se hai già compilato OpenSSL per la 0.72, esegui in **ogni terminale**:

```bash
export PATH="$HOME/.local/opt/openssl-3.5.10/bin:$PATH"
command -v openssl
openssl version
openssl list -kem-algorithms | grep -i 'ML-KEM-768'
openssl list -signature-algorithms | grep -i 'ML-DSA-65'
```

Per l'installazione descritta qui, il primo comando di verifica deve trovare il binario nella tua home, il secondo deve riportare `OpenSSL 3.5.10` e gli ultimi due devono mostrare i nomi degli algoritmi. Se hai già una versione adatta nel PATH, puoi usare quella.

### Installazione nella home su Ubuntu 24.04

Su una VM nuova, prima installa gli strumenti:

```bash
sudo apt update && sudo apt install build-essential perl curl ca-certificates libio-socket-ip-perl
```

Esegui il blocco come utente normale. Il checksum viene verificato prima dell'estrazione. Il prefisso è dedicato al test FNA.

```bash
(
  set -eu
  mkdir -p "$HOME/fna-build"
  cd "$HOME/fna-build"
  archivio=openssl-3.5.10.tar.gz
  url=https://github.com/openssl/openssl/releases/download/openssl-3.5.10
  prefisso="$HOME/.local/opt/openssl-3.5.10"
  curl -fL --retry 3 -o "$archivio" "$url/$archivio"
  curl -fsSL --retry 3 -o "$archivio.sha256" "$url/$archivio.sha256"
  sha256sum -c "$archivio.sha256"
  tar -xzf "$archivio"
  cd openssl-3.5.10
  ./Configure no-shared --prefix="$prefisso" --openssldir="$prefisso/ssl"
  make -j2
  make install_sw
  "$prefisso/bin/openssl" version
)
```

Al termine seleziona il binario con il comando `export PATH` sopra e verifica entrambi gli algoritmi. Il sito OpenSSL pubblica sorgenti, checksum e firme. [Download ufficiali](https://openssl-library.org/source/)

## 2. Estrarre FNA e generare l'identità locale

Su ogni VM, dalla cartella che contiene il tar.gz, esegui:

```bash
tar -xzf Crypt-FNA-0.74.tar.gz
cd Crypt-FNA-0.74/examples
```

Puoi lanciare gli script dalla distribuzione estratta. Trovano i moduli Perl in `../lib/`. Puoi anche installare la distribuzione dalla sua radice con `perl Makefile.PL`, `make test`, `make install`.

**Sulla VM di Alice** imposta `ruolo=alice`. **Sulla VM di Bob** imposta `ruolo=bob`. Esegui poi il seguente blocco una volta su ciascuna macchina, nella cartella `examples/`. Per una prova con due terminali sulla stessa macchina eseguilo una volta per ciascun ruolo.

```bash
(
  set -eu
  case "${ruolo:-}" in alice|bob) ;; *) echo 'Imposta ruolo=alice oppure ruolo=bob'; exit 1 ;; esac
  umask 077
  mkdir -p chiavi
  destinazione="chiavi/$ruolo.pem"
  if [ -e "$destinazione" ] || [ -L "$destinazione" ]; then
    echo "Esiste già $destinazione. Puoi riusare la tua identità."
    exit 0
  fi
  temporanea=$(mktemp "chiavi/.fna-key.XXXXXXXX")
  trap 'rm -f -- "$temporanea"' EXIT
  openssl genpkey -algorithm ML-DSA-65 -out "$temporanea"
  ln -T -- "$temporanea" "$destinazione"
  echo "Creata $destinazione"
)
```

Il risultato è `chiavi/alice.pem` su Alice e `chiavi/bob.pem` su Bob. **La privata resta sulla VM che l'ha generata.** Lo script ne estrae la pubblica a ogni avvio. Se hai già una privata ML-DSA-65 della 0.72 su quella VM, riusala con `--private-key /percorso/alice.pem` oppure `--private-key /percorso/bob.pem`. Con una privata già in uso evita di generarne una nuova a ogni sessione.

Per usare una privata cifrata, aggiungi `-aes-256-cbc` a `openssl genpkey` e scegli una passphrase. In fase di avvio puoi passarla sul descrittore 3. Ad esempio, per Bob:

```bash
IFS= read -r -s -p 'Passphrase di Bob: ' pass_bob
printf '\n'
perl bob.pl --host 192.168.1.20 --passphrase-fd 3 3<<<"$pass_bob"
unset pass_bob
```

## 3. Avviare il test remoto

In questo esempio Alice ha IP `192.168.1.20` e Bob può raggiungerla sulla porta TCP `4072`. Sostituisci l'IP di esempio con l'IP reale di Alice **in entrambi i comandi**. Bob usa una connessione in uscita. Una prova sulla stessa VM usa i valori predefiniti `127.0.0.1:4072`. Alice accetta una connessione per esecuzione.

**Sul terminale della VM di Alice**, dalla cartella `examples/`:

```bash
export PATH="$HOME/.local/opt/openssl-3.5.10/bin:$PATH"
perl alice.pl --listen 192.168.1.20 --port 4072
```

**Sul terminale della VM di Bob**, dalla cartella `examples/`:

```bash
export PATH="$HOME/.local/opt/openssl-3.5.10/bin:$PATH"
perl bob.pl --host 192.168.1.20 --port 4072 --directions 16
```

1. Entrambi vedono la propria impronta locale. Alice vede per prima l'impronta del peer Bob. Per identificare Bob sin dal primo collegamento, confrontala con l'impronta locale che Bob legge sul proprio terminale, ad esempio in una telefonata con una persona che riconosci.
2. Se la chiave è quella attesa, Alice digita `yes` e preme Invio. Bob riceve la richiesta analoga per Alice e decide a sua volta. Un semplice Invio, un rifiuto o la mancanza di un terminale con cui autorizzare una nuova identità interrompono il collegamento. Il tempo a disposizione per lo scambio TOFU è cinque minuti.
3. Dopo la verifica, in uno dei due terminali scrivi `ciao`. Il destinatario vede tutte le coordinate ricevute in ordine `x1 y1 x2 y2 …` su una riga logica, separate da uno spazio. Sulla riga seguente compare il mittente e il testo decifrato. Puoi inviare più messaggi di seguito da entrambi i lati. Una finestra stretta manda a capo la rappresentazione sullo schermo.
4. Scrivi `/quit` da uno dei due terminali per chiudere entrambi. Ctrl-D termina solo l'invio locale. Per riprovare, rilancia i due script con gli stessi parametri. Le impronte conosciute vengono confrontate automaticamente e ML-KEM-768 stabilisce una nuova chiave di sessione.

Per visualizzare in autonomia l'impronta della tua chiave, dalla cartella `examples/` seleziona `ruolo=alice` oppure `ruolo=bob` ed esegui:

```bash
( set -o pipefail
  openssl pkey -in "chiavi/$ruolo.pem" -pubout -outform DER | openssl dgst -sha256
)
```

Confronta le 64 cifre esadecimali con quelle dopo `SHA256:` nel terminale del peer. La fiducia al primo uso, senza confronto indipendente, è vulnerabile a un intermediario presente proprio in quel primo collegamento. Le firme provano il possesso della privata corrispondente alla pubblica presentata.

## 4. Contatti salvati e cambio di chiave

- I pin sono impronte SHA-256 della pubblica ML-DSA-65 in formato DER SubjectPublicKeyInfo. Il percorso predefinito è `~/.fna-known-peers/`. Con `--trust-dir DIR` puoi scegliere una directory privata diversa. Usa un parent di cui controlli la scrittura. La directory è creata con permessi 0700, ciascun file di contatto con 0600.
- Per Bob il contatto predefinito è `out:[host]:porta`, derivato dall'host richiesto in minuscolo e dalla porta di destinazione. Per Alice è `in:bob`, il singolo interlocutore previsto dal dimostratore, indipendente dalla porta effimera o dall'indirizzo sorgente di Bob. Per più interlocutori o per indirizzi variabili scegli fin dal primo avvio un nome locale stabile con `--contact NOME` (per esempio `--contact bob-ufficio` su Alice e `--contact alice-ufficio` su Bob). I due nomi sono locali e possono essere diversi. Cambiare nome, host o porta può selezionare un altro contatto.
- Ogni file `.pin` contiene tre campi separati da tabulazioni: `FNA-TOFU-1`, ID locale e impronta. Il nome del file è lo SHA-256 esadecimale dell'ID locale seguito da `.pin`. Gli alias vengono distinti per verso con `in:alias:` oppure `out:alias:`. È possibile leggere i file per sapere a chi corrispondono.
- Se una chiave salvata cambia, il programma segnala `TOFU key changed`, l'impronta attesa, quella ricevuta e il percorso del pin. Interrompe la connessione e conserva la chiave già riconosciuta. In caso di rotazione intenzionale, ferma le sessioni, verifica col titolare la nuova impronta tramite un canale già fidato, sposta in backup **solo** il file `.pin` di quel contatto e ripeti il primo collegamento. Se avevi anche una pubblica verificata della 0.72, aggiorna quella copia dopo averla controllata. Un archivio illeggibile o con permessi inadeguati genera un errore.
- Con `--peer-public-key FILE` si sceglie esplicitamente il modo a PEM precondivisi compatibile con 0.72. Entrambi i peer devono usare quel modo. In modalità TOFU una `chiavi/bob.pub.pem` già presente accanto al programma di Alice, o una `chiavi/alice.pub.pem` accanto a quello di Bob, è trattata come una pubblica già verificata e deve coincidere. Al primo uso confermi comunque l'associazione a quel contatto locale, anche quando la pubblica coincide. In una directory nuova puoi conservare questa fiducia copiandovi la **pubblica già verificata** dalla precedente installazione sullo stesso computer. Il normale TOFU parte dalla sola privata locale.

## Formato dello scambio

Ogni messaggio TCP è preceduto dalla lunghezza su 4 byte big endian. Bob invia `FNI3B` e i 1.952 byte della sua pubblica ML-DSA-65. Alice risponde con `FNI3A` e i 1.952 byte della propria. Entrambi gli annunci misurano 1.957 byte. Le chiavi nei due annunci sono ancora da autenticare.

Seguono l'offerta firmata `FNA2B` (4.531 byte), la risposta firmata con conferma `FNA2A` (4.466 byte) e la conferma `FNA2F` (37 byte). Nel profilo TOFU il prefisso che apre la firma di Bob e il calcolo del transcript è la concatenazione di `Crypt::FNA/ML-KEM-768+ML-DSA-65/HKDF-SHA256/TOFU/v3`, un byte NUL, la pubblica grezza di Bob e quella di Alice. Il transcript così ottenuto entra nella firma di Alice, nella derivazione HKDF e in entrambi i tag di conferma. I campi KEM, le etichette interne e il record `FNAM1` seguono la procedura 0.72 inclusa nella distribuzione. L'applicazione sceglie il profilo localmente. Il cambio di profilo non viene negoziato sulla rete.

Alice chiede l'approvazione dopo aver verificato l'offerta firmata e validato la chiave KEM. Memorizza il pin dopo aver verificato la conferma finale di Bob. Bob chiede l'approvazione e memorizza il pin dopo la verifica della firma e della conferma di Alice, prima di inviare la propria conferma. Una perdita di rete dopo tale punto può lasciare il pin soltanto sul lato di Bob. Il collegamento successivo ripete le verifiche e permette ad Alice di completare la sua registrazione. Una nuova impronta viene pubblicata con un hard link atomico senza sovrascrivere un eventuale pin creato da un'altra connessione.

ML-KEM-768 stabilisce il segreto, ML-DSA-65 autentica lo scambio. Il sale e il contatore dei messaggi restano gestiti dai programmi. La riservatezza del cifrario simmetrico frattale resta sperimentale.

## Verifica nella VM di destinazione

Dalla radice `Crypt-FNA-0.74/`, con il PATH già impostato:

```bash
openssl version
perl Makefile.PL && make test
python3 xt/tofu_chat.py
```

Il test Python opzionale usa solo la libreria standard su Linux. Esegue gli script reali via TCP su loopback, crea identità e archivi temporanei separati e verifica primo contatto, riconnessione, cambio di chiave, rifiuto, messaggi nei due versi e chiusura. La prova con due VM verifica anche il percorso di rete reale.
