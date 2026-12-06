use strict;
use warnings;
use Crypt::FNA 0.80;
use Digest::SHA qw(sha256_hex);
$| = 1;

my ($role,$own,$peer,$profile) = @ARGV;
my %options = (private_key => $own, peer_public_key => $peer, record_profile => $profile);
sub send_hex { print unpack('H*',$_[0]), "\n" }
sub read_hex {
    my $line = <STDIN>;
    die 'missing test frame' unless defined $line;
    chomp $line;
    die 'invalid test frame' unless $line =~ /\A(?:[0-9a-f]{2})+\z/;
    return pack('H*',$line);
}

my $session;
if ($role eq 'B') {
    my ($pending,$offer) = Crypt::FNA->start_exchange({%options, directions=>16});
    send_hex($offer);
    my ($bob,$finish) = Crypt::FNA->finish_exchange($pending,read_hex());
    send_hex($finish);
    $session = $bob;
} elsif ($role eq 'A') {
    my ($pending,$answer) = Crypt::FNA->answer_exchange(read_hex(),\%options);
    send_hex($answer);
    $session = Crypt::FNA->confirm_exchange($pending,read_hex());
} else {
    die 'unknown test role';
}

my $plain = "round trip\x00\xff";
for (1 .. ($profile eq 'fixed' ? 1 : 2)) {
    my (undef,$seed) = $session->_record_keys('send');
    my $wire = $session->seal_message($plain);
    send_hex($wire);
    # This digest is exchanged only between local test processes.
    my $angles = $session->_record_angles($seed,substr($wire,0,5));
    my @ticks = $profile eq 'path' ? map {int($_*100 + 0.5)} @$angles : @$angles;
    print sha256_hex(pack('n*',@ticks)), "\n";
}
if ($profile ne 'ratchet') {
    die 'return record mismatch' unless $session->open_message(read_hex()) eq $plain;
}
