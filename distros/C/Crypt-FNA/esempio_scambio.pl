#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/lib";
use Crypt::FNA 0.72;

die "Uso: perl esempio_scambio.pl bob.pem alice.pub.pem alice.pem bob.pub.pem [direzioni]\n"
    unless @ARGV == 4 || @ARGV == 5;
my ($bob_private, $alice_public, $alice_private, $bob_public, $directions) = @ARGV;

# Simulazione locale con identita' di prova. In rete ciascuno esegue solo il
# proprio ruolo e invia soltanto offerta, risposta, conferma e record.
my %opzioni_bob = (private_key => $bob_private, peer_public_key => $alice_public);
$opzioni_bob{directions} = $directions if defined $directions;
my ($attesa_bob, $offerta) = Crypt::FNA->start_exchange(\%opzioni_bob);

my ($attesa_alice, $risposta) = Crypt::FNA->answer_exchange($offerta, {
    private_key => $alice_private, peer_public_key => $bob_public,
});
my ($bob, $conferma) = Crypt::FNA->finish_exchange($attesa_bob, $risposta);
my $alice = Crypt::FNA->confirm_exchange($attesa_alice, $conferma);

my $messaggio = "Ciao Alice, sono Bob!\0\xff";
my $record = $bob->seal_message($messaggio);
die "Contenuto diverso\n" unless $alice->open_message($record) eq $messaggio;
my $record_due = $bob->seal_message($messaggio);
die "Errore nella seconda consegna\n" unless $alice->open_message($record_due) eq $messaggio;
my $ritorno = $alice->seal_message("Ricevuto, Bob.");
die "Risposta diversa\n" unless $bob->open_message($ritorno) eq "Ricevuto, Bob.";

printf "Scambio ML-KEM-768 e ML-DSA-65 completato con %d direzioni. Offerta %d byte, risposta %d, conferma %d.\n",
    $alice->direction_count, length($offerta), length($risposta), length($conferma);
printf "Due cifrature dello stesso messaggio hanno prodotto record %s.\n",
    $record eq $record_due ? 'identici' : 'diversi';
print "Messaggio binario e risposta recuperati integralmente.\n";
