#! /usr/bin/perl
use strict;
use warnings;

use Test::More tests => 19;
BEGIN { use_ok('Crypt::PK::ECC::Schnorr') };

use Digest::SHA qw(sha256);

my $pk = Crypt::PK::ECC::Schnorr->new;
$pk->generate_key("secp256k1");

my $message = sha256("Some message");
my $sign = $pk->sign_message($message);

my $pk2 = Crypt::PK::ECC::Schnorr->new;
$pk2->import_key_raw($pk->export_key_raw("public_compressed"), "secp256k1");
ok($pk2->verify_message($message, $sign));

# signature must be exactly 64 bytes
is(length($sign), 64, "signature length");
my @warnings;
{
    local $SIG{__WARN__} = sub { push @warnings, @_ };
    ok(!$pk2->verify_message($message, $sign . "\x00"), "signature with extra byte rejected");
    ok(!$pk2->verify_message($message, $sign . $sign), "signature with tail rejected");
    ok(!$pk2->verify_message($message, substr($sign, 0, 63)), "truncated signature rejected");
    ok(!$pk2->verify_message($message, substr($sign, 0, 32)), "signature without s rejected");
    ok(!$pk2->verify_message($message, substr($sign, 0, 1)), "one byte signature rejected");
    ok(!$pk2->verify_message($message, ""), "empty signature rejected");
    ok(!$pk2->verify_message($message, undef), "undefined signature rejected");
}
is(scalar(@warnings), 0, "no warnings on malformed signatures") or diag(@warnings);

# a short string must not be padded with whatever follows it in memory
cmp_ok(Crypt::PK::ECC::Schnorr::_int("\x01\x02"), "==", 0x0102, "_int reads only the bytes given");

# without aux the nonce is derived from fresh random data on every call
my $sign2 = $pk->sign_message($message);
isnt(substr($sign2, 0, 32), substr($sign, 0, 32), "signatures without aux use different nonces");
ok($pk2->verify_message($message, $sign2), "second signature without aux is valid");

# with aux the signature is deterministic
my $aux = "\x5a" x 32;
is($pk->sign_message($message, $aux), $pk->sign_message($message, $aux), "signature with aux is deterministic");

# BIP-340 test vectors: secret key, auxiliary data, message, signature
my @vectors = (
    [
        '0000000000000000000000000000000000000000000000000000000000000003',
        '0000000000000000000000000000000000000000000000000000000000000000',
        '0000000000000000000000000000000000000000000000000000000000000000',
        'E907831F80848D1069A5371B402410364BDF1C5F8307B0084C55F1CE2DCA8215' .
        '25F66A4A85EA8B71E482A74F382D2CE5EBEEE8FDB2172F477DF4900D310536C0',
    ],
    [
        'B7E151628AED2A6ABF7158809CF4F3C762E7160F38B4DA56A784D9045190CFEF',
        '0000000000000000000000000000000000000000000000000000000000000001',
        '243F6A8885A308D313198A2E03707344A4093822299F31D0082EFA98EC4E6C89',
        '6896BD60EEAE296DB48A229FF71DFE071BDE413E6D43F917DC8DCF8C78DE3341' .
        '8906D11AC976ABCCB20B091292BFF4EA897EFCB639EA871CFA95F6DE339E4B0A',
    ],
);
for my $i (0 .. $#vectors) {
    my ($seckey, $vec_aux, $vec_msg, $vec_sig) = map { pack("H*", $_) } @{$vectors[$i]};
    my $key = Crypt::PK::ECC::Schnorr->new;
    $key->import_key_raw($seckey, "secp256k1");
    is(uc unpack("H*", $key->sign_message($vec_msg, $vec_aux)), uc unpack("H*", $vec_sig), "BIP-340 vector $i signature");
    ok($key->verify_message($vec_msg, $vec_sig), "BIP-340 vector $i verification");
}
