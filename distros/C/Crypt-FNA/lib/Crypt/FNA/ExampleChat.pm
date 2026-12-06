# Trasporto TCP e interfaccia da terminale condivisi da Alice e Bob.
# Copyright Mario Rossano. Vedi LICENSE.
package Crypt::FNA::ExampleChat;

use strict;
use warnings;
use Crypt::FNA 0.80;
use Encode qw(decode FB_CROAK LEAVE_SRC);
use Getopt::Long qw(GetOptions :config no_auto_abbrev no_ignore_case);
use IO::Handle;
use IO::Select;
use Socket qw(SOCK_STREAM);
use File::Spec ();
use base 'Exporter';

our @EXPORT_OK = qw(avvia_peer prepara_peer opzioni_scambio invia_scambio ricevi_scambio chat);
use constant MAX_TESTO => 4096;
use constant MAX_RECORD => 512 * 1024;
use constant ATTESA_RETE => 60;

sub avvia_peer {
    my ($ruolo, $base) = @_;
    my $cfg = prepara_peer($ruolo, $base);
    my $alice = $ruolo eq 'A';
    my $socket;
    require IO::Socket::IP;
    if ($alice) {
        my $listener = IO::Socket::IP->new(
            LocalHost => $cfg->{indirizzo}, LocalPort => $cfg->{porta}, Type => SOCK_STREAM,
            Listen => 1, ReuseAddr => 1, GetAddrInfoFlags => 0,
        ) or die "Cannot listen on $cfg->{indirizzo}, port $cfg->{porta}: $@ $!\n";
        printf STDERR "Alice is listening on %s, port %d. Waiting for Bob.\n",
            $listener->sockhost, $listener->sockport;
        $socket = $listener->accept or die "Accept: $!\n";
        close $listener;
    } else {
        $socket = IO::Socket::IP->new(
            PeerHost => $cfg->{indirizzo}, PeerPort => $cfg->{porta}, Type => SOCK_STREAM,
            Timeout => 15, GetAddrInfoFlags => 0,
        ) or die "Cannot connect to Alice at $cfg->{indirizzo}, port $cfg->{porta}: $@ $!\n";
    }

    binmode $socket, ':raw';
    my $sessione;
    {
        # Il timeout include l'eventuale conferma dell'impronta al primo contatto.
        local $SIG{ALRM} = sub { die "FNA handshake timed out.\n" };
        alarm(exists $cfg->{tofu} ? 300 : 60);
        my $opzioni = opzioni_scambio($cfg, $socket);
        if ($alice) {
            my $offerta = ricevi_scambio($socket, 4531);
            my ($stato, $risposta) = Crypt::FNA->answer_exchange($offerta, $opzioni);
            invia_scambio($socket, $risposta);
            my $conferma = ricevi_scambio($socket, 37);
            $sessione = Crypt::FNA->confirm_exchange($stato, $conferma);
        } else {
            my ($stato, $offerta) = Crypt::FNA->start_exchange($opzioni);
            invia_scambio($socket, $offerta);
            my $risposta = ricevi_scambio($socket, 4466);
            my $conferma;
            ($sessione, $conferma) = Crypt::FNA->finish_exchange($stato, $risposta);
            invia_scambio($socket, $conferma);
        }
        alarm 0;
    }
    chat($socket, $sessione, $cfg->{peer});
}

sub prepara_peer {
    my ($ruolo, $base) = @_;
    my ($io, $peer) = $ruolo eq 'A' ? qw(Alice Bob) : qw(Bob Alice);
    my $indirizzo = '127.0.0.1';
    my $porta = 4072;
    my $privata = "$base/chiavi/" . lc($io) . '.pem';
    my ($contatto, $archivio, $fissa, $fd, $direzioni, $direzioni_fisse, $profilo, $aiuto);
    my $listener = $ruolo eq 'A';
    # I nomi italiani restano alias per i comandi già in uso con la 0.73.
    GetOptions(
        ($listener ? 'listen|ascolta=s' : 'host=s') => \$indirizzo,
        'port|porta=i' => \$porta, 'private-key|privata=s' => \$privata, 'peer-public-key|pubblica-peer=s' => \$fissa,
        'contact|contatto=s' => \$contatto, 'trust-dir|archivio=s' => \$archivio,
        'fixed-directions|direzioni-fisse' => \$direzioni_fisse,
        'record-profile|profilo=s' => \$profilo,
        'passphrase-fd=i' => \$fd, 'help|h' => \$aiuto,
        ($listener ? () : ('directions|direzioni=i' => \$direzioni)),
    ) or die uso($ruolo);
    if ($aiuto) { print uso($ruolo); exit 0 }
    die uso($ruolo) if @ARGV || $porta < ($listener ? 0 : 1) || $porta > 65535;
    die uso($ruolo) if defined($profilo) && ($profilo !~ /\A(?:path|ratchet|fixed)\z/
        || ($direzioni_fisse && $profilo ne 'fixed'));
    $profilo = 'fixed' if $direzioni_fisse;
    die "Directions must be between 4 and 32.\n"
        if defined($direzioni) && ($direzioni < 4 || $direzioni > 32);
    die "--peer-public-key selects a verified PEM. --contact and --trust-dir select TOFU.\n"
        if defined($fissa) && (defined($contatto) || defined($archivio));
    die "Invalid contact name.\n" if defined($contatto)
        && $contatto !~ /\A[A-Za-z0-9][A-Za-z0-9._-]{0,127}\z/;

    binmode STDIN, ':raw';
    binmode STDOUT, ':raw';
    STDOUT->autoflush(1);
    $SIG{PIPE} = 'IGNORE';
    die "Cannot read the local private key: $privata\n" unless -f $privata && -r _;
    my %locale = (private_key => $privata);
    if (defined $fd) {
        die "Use a separate file descriptor (3 or higher) for the passphrase.\n" if $fd < 3;
        open my $pass, '<&=', $fd or die "Passphrase file descriptor: $!\n";
        binmode $pass, ':raw';
        my $riga = <$pass>;
        close $pass;
        die "Missing passphrase.\n" unless defined $riga;
        $riga =~ s/\r?\n\z//;
        $locale{passphrase} = $riga;
    }
    my $cfg = { ruolo => $ruolo, io => $io, peer => $peer, indirizzo => $indirizzo,
                porta => $porta, locale => \%locale, direzioni => $direzioni, profilo => $profilo };
    if (defined $fissa) {
        die "Cannot read the verified public key for $peer: $fissa\n" unless -f $fissa && -r _;
        $cfg->{fissa} = $fissa;
        return $cfg;
    }
    unless (defined $archivio) {
        die "HOME is unset. Use --trust-dir DIR.\n" unless defined($ENV{HOME}) && length($ENV{HOME});
        $archivio = File::Spec->catdir($ENV{HOME}, '.fna-known-peers');
    }
    my $id = $listener ? 'in:bob' : 'out:[' . lc($indirizzo) . ']:' . $porta;
    $id = ($listener ? 'in:alias:' : 'out:alias:') . $contatto if defined $contatto;
    my $tofu = { peer_id => $id, directory => $archivio, accept_first => \&chiedi_fiducia };
    # Anche un PEM già verificato con la 0.72 deve corrispondere al primo contatto.
    my $precedente = "$base/chiavi/" . lc($peer) . '.pub.pem';
    $tofu->{expected_public_key} = $precedente if -e $precedente || -l $precedente;
    $cfg->{tofu} = $tofu;
    $cfg->{hello} = Crypt::FNA->identity_hello($ruolo, \%locale);
    return $cfg;
}

sub chiedi_fiducia {
    my ($id, $impronta) = @_;
    open my $tty, '+<', '/dev/tty' or die "First contact with $id requires a terminal to accept $impronta.\n";
    $tty->autoflush(1);
    print {$tty} "First contact: $id\nPeer ML-DSA-65 fingerprint: $impronta\n",
        "You can compare this fingerprint with the peer over a trusted channel. Save it? [yes/NO] "
        or die "Terminal: $!\n";
    my $riga = <$tty>;
    close $tty;
    return defined($riga) && $riga =~ /\A(?:yes|si)\r?\n\z/i;
}

sub opzioni_scambio {
    my ($cfg, $sock) = @_;
    my %opzioni = %{$cfg->{locale}};
    delete $cfg->{locale};
    $opzioni{record_profile} = $cfg->{profilo} if defined $cfg->{profilo};
    $opzioni{directions} = $cfg->{direzioni} if defined $cfg->{direzioni};
    if (exists $cfg->{fissa}) {
        $opzioni{peer_public_key} = $cfg->{fissa};
    } else {
        my $hello = $cfg->{hello};
        print STDERR "Local fingerprint for $cfg->{io}: ", Crypt::FNA->identity_fingerprint($hello), "\n";
        my $bob = $cfg->{ruolo} eq 'B';
        invia_scambio($sock, $hello) if $bob;
        my $remoto = ricevi_scambio($sock, length($hello));
        my $kind = $bob ? 'FNI3A' : 'FNI3B';
        die "Invalid peer identity announcement.\n" unless substr($remoto,0,5) eq $kind;
        invia_scambio($sock, $hello) unless $bob;
        $opzioni{tofu} = { %{$cfg->{tofu}}, peer_hello => $remoto };
    }
    return \%opzioni;
}

sub chat {
    my ($socket, $sessione, $nome) = @_;
    printf STDERR "Verified %s's identity. FNA session with %d directions.\n", $nome, $sessione->direction_count;
    print STDERR "Type a line and press Enter. /quit closes the chat. Ctrl-D stops sending and lets you keep receiving.\n";
    conversa($socket, $sessione, $nome);
    close $socket;
    print STDERR "Chat closed.\n";
}

sub uso {
    my ($ruolo) = @_;
    my $comando = $ruolo eq 'A' ? 'alice.pl [--listen IP]' : 'bob.pl [--host HOST] [--directions 4..32]';
    return <<"USO";
Usage: perl $comando [--port N] [--private-key FILE] [--passphrase-fd N]
       [--contact NAME] [--trust-dir DIR] or [--peer-public-key FILE]
The default address is 127.0.0.1 and the port is 4072. The private key is in chiavi/ next to the script.
On first contact, confirm the peer's fingerprint at the terminal. Later connections check the saved key.
--trust-dir DIR uses a private fingerprint directory (default ~/.fna-known-peers).
--contact NAME sets a stable local name for the peer.
--peer-public-key FILE uses a previously verified public PEM.
--record-profile path|ratchet|fixed selects 0.80 (default), 0.75 or fixed directions.
--fixed-directions selects the 0.74 record format when connecting to an older peer.
--passphrase-fd N reads the passphrase from a separate file descriptor (3 or higher).
Send one UTF-8 line per message (up to 4096 bytes). /quit closes the chat. Press Ctrl-D to stop sending and continue receiving.
Each received message displays space-separated coordinates on one line, then the decrypted text.
USO
}

# Ogni messaggio TCP inizia con la lunghezza a 32 bit in ordine di rete.
sub incornicia {
    my ($dati) = @_;
    my $n = length($dati);
    die "Invalid frame size ($n).\n" unless $n > 0 && $n <= MAX_RECORD;
    return pack('N', $n) . $dati;
}

sub leggi_esatti {
    my ($sock, $n) = @_;
    my $buf = '';
    while (length($buf) < $n) {
        my $letti = sysread($sock, $buf, $n-length($buf), length($buf));
        next if !defined($letti) && $!{EINTR};
        die "Handshake read: $!\n" unless defined $letti;
        die "Connection closed during the FNA handshake.\n" if $letti == 0;
    }
    return $buf;
}

sub ricevi_scambio {
    my ($sock, $attesi) = @_;
    my $n = unpack('N', leggi_esatti($sock, 4));
    die "Unexpected handshake message length ($n, expected $attesi).\n" unless $n == $attesi;
    return leggi_esatti($sock, $n);
}

sub invia_scambio {
    my ($sock, $dati) = @_;
    my $frame = incornicia($dati);
    my $pos = 0;
    while ($pos < length($frame)) {
        my $n = syswrite($sock, $frame, length($frame)-$pos, $pos);
        next if !defined($n) && $!{EINTR};
        die "Handshake write: $!\n" unless defined($n) && $n > 0;
        $pos += $n;
    }
}

sub controlla_testo {
    my ($byte) = @_;
    die "The line exceeds the 4096-byte limit.\n" if length($byte) > MAX_TESTO;
    my $testo = decode('UTF-8', $byte, FB_CROAK | LEAVE_SRC);
    die "The text contains a control character.\n" if $testo =~ /[\x00-\x08\x0A-\x1F\x7F-\x9F]/;
}

# Il tipo e il contatore per verso viaggiano DENTRO il record autenticato.
# T = testo, F = fine del proprio invio, Q = richiesta di chiusura di entrambi.
sub prepara_record {
    my ($sessione, $tipo, $seq, $testo) = @_;
    die "Message counter exhausted. Start a new session.\n" if $seq > 0xffffffff;
    controlla_testo($testo) if $tipo eq 'T';
    return incornicia($sessione->seal_message(pack('aN', $tipo, $seq) . $testo));
}

sub ricevi_record {
    my ($sessione, $record, $atteso, $nome) = @_;
    my $chiaro = $sessione->open_message($record);
    die "Chat record is too short.\n" if length($chiaro) < 5;
    my ($tipo, $seq) = unpack('aN', $chiaro);
    die "Received sequence $seq, expected $atteso.\n" if $seq != $atteso;
    my $testo = substr($chiaro, 5);
    if ($tipo eq 'T') {
        controlla_testo($testo);
        # Entrambi i formati hanno 5 byte di intestazione e due tag da 32 byte.
        my $coordinate = substr($record, 5, -2 * 32);
        chop $coordinate;   # LF finale delle coordinate
        $coordinate =~ tr/\n/ /;
        print STDOUT "FNA ciphertext from $nome> ", $coordinate, "\n",
                     "$nome> ", $testo, "\n" or die "Chat output: $!\n";
    } else {
        die "Invalid chat control record.\n" unless ($tipo eq 'F' || $tipo eq 'Q') && $testo eq '';
    }
    return $tipo;
}

# Un solo processo per peer. Una scrittura parziale non impedisce la lettura
# dal socket; se stdin e' una pipe, l'EOF lascia aperta la ricezione.
sub conversa {
    my ($sock, $sessione, $nome) = @_;
    defined($sock->blocking(0)) or die "Cannot set nonblocking socket mode: $!\n";
    my ($tastiera, $rete, $uscita) = ('', '', '');
    my ($seq_tx, $seq_rx, $eof_stdin) = (0, 0, 0);
    my ($fine_locale, $fine_peer) = ('', '');

    while (1) {
        # Prepara al massimo un frame in uscita, per non accumulare record cifrati.
        if ($uscita eq '' && !$fine_locale) {
            my ($tipo, $riga) = ('', '');
            my $a_capo = index($tastiera, "\n");
            if ($fine_peer eq 'Q') {
                $tipo = 'F';          # riscontro autenticato alla chiusura remota
            } elsif ($a_capo >= 0 || ($eof_stdin && length($tastiera))) {
                my $n = $a_capo >= 0 ? $a_capo + 1 : length($tastiera);
                $riga = substr($tastiera, 0, $n, '');
                $riga =~ s/\r?\n\z//;
                $tipo = ($riga eq '/quit' || $riga eq '/fine') ? 'Q' : 'T';
            } elsif ($eof_stdin) {
                $tipo = 'F';
            } elsif (length($tastiera) > MAX_TESTO + 1) {
                die "The line exceeds the 4096-byte limit.\n";
            }
            if ($tipo) {
                $uscita = prepara_record($sessione, $tipo, $seq_tx++, $tipo eq 'T' ? $riga : '');
                $fine_locale = $tipo if $tipo ne 'T';
            }
        }
        last if $fine_peer && $fine_locale && $uscita eq '';

        my $lettura = IO::Select->new;
        $lettura->add($sock) unless $fine_peer;
        $lettura->add(\*STDIN) unless $eof_stdin || $fine_locale || $fine_peer eq 'Q' || length($uscita);
        my $scrittura = IO::Select->new;
        $scrittura->add($sock) if length($uscita);
        my $timeout = (length($rete) || length($uscita) || $fine_locale eq 'Q') ? ATTESA_RETE : undef;
        $! = 0;
        my ($pronti, $scrivibili) = IO::Select->select($lettura, $scrittura, undef, $timeout);
        unless ($pronti) {
            next if $!{EINTR};
            die $! ? "Select: $!\n" : "Timed out during transfer or shutdown.\n";
        }

        for my $fh (@$pronti) {
            my $da_peer = fileno($fh) == fileno($sock);
            my $n = sysread($fh, my $blocco, $da_peer ? 16384 : 4096);
            next if !defined($n) && ($!{EAGAIN} || $!{EWOULDBLOCK} || $!{EINTR});
            die "Chat read: $!\n" unless defined $n;
            unless ($da_peer) {
                $tastiera .= $blocco if $n;
                $eof_stdin = 1 unless $n;
                next;
            }
            die "Connection lost before authenticated shutdown.\n" unless $n;
            $rete .= $blocco;
            while (length($rete) >= 4) {
                my $lunghezza = unpack('N', $rete);
                die "Invalid record length ($lunghezza).\n" unless $lunghezza > 0 && $lunghezza <= MAX_RECORD;
                last if length($rete) < 4 + $lunghezza;
                substr($rete, 0, 4, '');
                my $record = substr($rete, 0, $lunghezza, '');
                my $tipo = ricevi_record($sessione, $record, $seq_rx++, $nome);
                if ($tipo ne 'T') {
                    die "Data received after the peer closed its stream.\n" if length($rete);
                    $fine_peer = $tipo;
                    print STDERR "$nome has finished sending. You can still reply.\n"
                        if $tipo eq 'F' && !$fine_locale;
                }
            }
        }
        if (@$scrivibili && length($uscita)) {
            my $n = syswrite($sock, $uscita);
            next if !defined($n) && ($!{EAGAIN} || $!{EWOULDBLOCK} || $!{EINTR});
            die "Chat write: $!\n" unless defined($n) && $n > 0;
            substr($uscita, 0, $n, '');
        }
    }
}

1;
