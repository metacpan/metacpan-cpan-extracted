#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Crypt::Symmetric::Primitives;

sub bytes { $_[0] eq '-' ? '' : pack 'H*', $_[0] }

my $key = pack 'C*', 0 .. 31;

is(unpack('H*', Crypt::Symmetric::Primitives::_chacha20($key, pack('H*', '000000090000004a00000000'), 1, "\0" x 64)),
    '10f1e7e4d13b5915500fdd1fa32071c4c7d1f4c733c068030422aa9ac3d46c4e'
  . 'd2826446079faa0914c2d705d98b02a2b5129cd1de164eb9cbd083e8a2503c4e',
    'the RFC 8439 section 2.3.2 block');

my $sunscreen = "Ladies and Gentlemen of the class of '99: If I could offer you "
              . 'only one tip for the future, sunscreen would be it.';
my $nonce = pack 'H*', '000000000000004a00000000';
my $cipher = Crypt::Symmetric::Primitives::_chacha20($key, $nonce, 1, $sunscreen);
is(unpack('H*', $cipher),
    '6e2e359a2568f98041ba0728dd0d6981e97e7aec1d4360c20a27afccfd9fae0b'
  . 'f91b65c5524733ab8f593dabcd62b3571639d624e65152ab8f530c359f0861d8'
  . '07ca0dbf500d6a6156a38e088a22b65e52bc514d16ccf806818ce91ab7793736'
  . '5af90bbf74a35be6b40b8eedf2785e42874d',
    'the RFC 8439 section 2.4.2 encryption');
is(Crypt::Symmetric::Primitives::_chacha20($key, $nonce, 1, $cipher), $sunscreen, 'and the same call decrypts it');

is(unpack('H*', Crypt::Symmetric::Primitives::_chacha20("\0" x 32, "\0" x 12, 0, "\0" x 64)),
    '76b8e0ada0f13d90405d6ae55386bd28bdd219b8a08ded1aa836efcc8b770dc7'
  . 'da41597c5157488d7724e03fb8d84a376a43b8f41518a11cc387b669b2ee6586',
    'the RFC 8439 appendix A.1 first block, all zeros');

open my $fh, '<', 't/data/chacha20poly1305.txt' or die "cannot read the vectors: $!";
my (@bad, $rows);
while (my $line = <$fh>) {
    chomp $line;
    my ($kind, $k, $n, $counter, $in, $out) = split /\t/, $line;
    next unless $kind eq 'chacha';
    $rows++;
    push @bad, "line $." if unpack('H*', Crypt::Symmetric::Primitives::_chacha20(bytes($k), bytes($n), $counter, bytes($in))) ne $out;
}
close $fh;
is($rows, 32, 'the pinned keystream rows are all there');
is_deeply(\@bad, [], 'every one agrees, across block edges and at a high counter');

is(Crypt::Symmetric::Primitives::_chacha20($key, $nonce, 5, ''), '', 'nothing in, nothing out');
{
    my $long = Crypt::Symmetric::Primitives::_chacha20($key, $nonce, 0, "\0" x 200);
    my $tail = Crypt::Symmetric::Primitives::_chacha20($key, $nonce, 2, "\0" x 72);
    is(substr($long, 128), $tail, 'a counter of 2 starts at the third block');
}

is(length Crypt::Symmetric::Primitives::_chacha20($key, $nonce, 0xFFFFFFFF, "\0" x 64), 64, 'the last block of a nonce can be used');
for my $case ([ 0xFFFFFFFF, 65 ], [ 0xFFFFFFFE, 129 ]) {
    my ($counter, $length) = @$case;
    my $lived = eval { Crypt::Symmetric::Primitives::_chacha20($key, $nonce, $counter, "\0" x $length); 1 };
    ok(!$lived, "$length bytes from counter $counter would wrap and is refused");
    like($@, qr/\Ainvalid argument/, 'and the refusal is an argument error');
}

for my $case ([ 'k' x 31, $nonce, 'a key of 31 bytes' ], [ $key, 'n' x 13, 'a nonce of 13 bytes' ]) {
    my ($k, $n, $name) = @$case;
    my $lived = eval { Crypt::Symmetric::Primitives::_chacha20($k, $n, 0, 'x'); 1 };
    ok(!$lived, "$name is refused");
    like($@, qr/\A_chacha20 takes a 32 byte key and a 12 byte nonce at /, 'and the refusal says what is taken');
}

done_testing;
