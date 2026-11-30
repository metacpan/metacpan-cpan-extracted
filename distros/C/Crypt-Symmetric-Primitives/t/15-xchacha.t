#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Crypt::Symmetric::Primitives;

is(unpack('H*', Crypt::Symmetric::Primitives::_hchacha20(pack('C*', 0 .. 31), pack('H*', '000000090000004a0000000031415927'))),
    '82413b4227b27bfed30e42508a877d73a0f9e4d58a74a853c12ec41326d3ecdc',
    'the HChaCha20 vector of draft-irtf-cfrg-xchacha section 2.2.1');

my $plain = "Ladies and Gentlemen of the class of '99: If I could offer you "
          . 'only one tip for the future, sunscreen would be it.';
my $data  = pack 'H*', '50515253c0c1c2c3c4c5c6c7';
my $key   = pack 'C*', 0x80 .. 0x9f;
my $nonce = pack 'C*', 0x40 .. 0x57;

my $sealed = Crypt::Symmetric::Primitives::seal($key, $nonce, $plain, $data);
is(unpack('H*', $sealed),
    'bd6d179d3e83d43b9576579493c0e939572a1700252bfaccbed2902c21396cbb'
  . '731c7f1b0b4aa6440bf3a82f4eda7e39ae64c6708c54c216cb96b72e1213b452'
  . '2f8c9ba40db5d945b11b69b982c1bb9e3f3fac2bc369488f76b2383565d3fff9'
  . '21f9664c97637da9768812f615c68b13b52e'
  . 'c0875924c1c7987947deafd8780acf49',
    'the XChaCha20-Poly1305 vector of draft-irtf-cfrg-xchacha appendix A.3.1');
is(Crypt::Symmetric::Primitives::open_sealed($key, $nonce, $sealed, $data), $plain, 'and it opens');

{
    my @bad;
    for my $round (1 .. 40) {
        my ($k, $n) = (Crypt::Symmetric::Primitives::random_bytes(32), Crypt::Symmetric::Primitives::random_bytes(24));
        my ($p, $d) = (Crypt::Symmetric::Primitives::random_bytes(int rand 300), Crypt::Symmetric::Primitives::random_bytes(int rand 40));
        my $subkey = Crypt::Symmetric::Primitives::_hchacha20($k, substr $n, 0, 16);
        my $built  = Crypt::Symmetric::Primitives::_chacha20poly1305($subkey, "\0\0\0\0" . substr($n, 16), $p, $d);
        push @bad, $round if Crypt::Symmetric::Primitives::seal($k, $n, $p, $d) ne $built;
    }
    is_deeply(\@bad, [], 'seal is the RFC 8439 AEAD under the HChaCha20 subkey, 40 random times');
}

{
    my $other = $nonce;
    substr($other, 0, 1) = "\x41";
    isnt(Crypt::Symmetric::Primitives::seal($key, $other, $plain, $data), $sealed, 'the first nonce byte matters');
    $other = $nonce;
    substr($other, 15, 1) = "\0";
    isnt(Crypt::Symmetric::Primitives::seal($key, $other, $plain, $data), $sealed, 'the sixteenth nonce byte matters');
    $other = $nonce;
    substr($other, 16, 1) = "\0";
    isnt(Crypt::Symmetric::Primitives::seal($key, $other, $plain, $data), $sealed, 'the seventeenth nonce byte matters');
    $other = $nonce;
    substr($other, 23, 1) = "\0";
    isnt(Crypt::Symmetric::Primitives::seal($key, $other, $plain, $data), $sealed, 'the last nonce byte matters');
}

for my $case ([ 'k' x 33, 'n' x 16, 'a key of 33 bytes' ], [ 'k' x 32, 'n' x 15, 'a nonce of 15 bytes' ]) {
    my ($k, $n, $name) = @$case;
    my $lived = eval { Crypt::Symmetric::Primitives::_hchacha20($k, $n); 1 };
    ok(!$lived, "$name is refused");
    like($@, qr/\A_hchacha20 takes a 32 byte key and a 16 byte nonce at /, 'and the refusal says what is taken');
}

done_testing;
