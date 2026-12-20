use v5.24;
use warnings;
use Test::More;
use Crypt::MLDSA;

my $info = Crypt::MLDSA->backend_info;
like $info->{implementation}, qr/\A(?:portable C|AVX2|NEON(?:\+SHA3)?)\z/, $info->{implementation};
is $info->{rng}, 'Crypt::SysRandom';
is_deeply $info->{parameter_sets}, [qw(ML-DSA-44 ML-DSA-65 ML-DSA-87)];
my %sizes = (44 => [1312, 2420], 65 => [1952, 3309], 87 => [2592, 4627]);
my $octets = pack 'C*', 0..255;

for my $level (sort keys %sizes) {
    my $set = "ML-DSA-$level";
    my ($pklen, $siglen) = $sizes{$level}->@*;
    my $sk = Crypt::MLDSA::PrivateKey->generate($set);
    my $seed = $sk->export_seed;
    is length($seed), 32;
    my $pk = $sk->public_key;
    my $raw = $pk->export_raw;
    is length($raw), $pklen;
    my $copy = Crypt::MLDSA::PrivateKey->from_seed($set, $seed);
    is $copy->public_key->export_raw, $raw;
    my $imported = Crypt::MLDSA::PublicKey->from_raw($set, $raw);
    is $_->parameter_set, $set, 'parameter set' for $sk, $copy, $pk, $imported;

    for my $n (0, 1, 135, 136, 137, 167, 168, 169, 256, 1048576) {
        my $msg = substr($octets x (1 + int($n / 256)), 0, $n);
        my $sig = $copy->sign($msg);
        is length($sig), $siglen;
        ok !utf8::is_utf8($sig);
        ok $pk->verify($sig, $msg, ''), "$level message $n";
        ok !$pk->verify($sig, "$msg\0");
    }

    for my $n (0, 1, 254, 255) {
        my $ctx = substr($octets, 0, $n);
        my $sig = $sk->sign($octets, $ctx);
        ok $imported->verify($sig, $octets, $ctx), "$level context $n";
        ok !$pk->verify($sig, $octets, 'wrong');
        my $upgraded = $octets;
        utf8::upgrade($_) for $upgraded, $ctx, $sig;
        ok $pk->verify($sig, $upgraded, $ctx);
        ok utf8::is_utf8($upgraded) && utf8::is_utf8($ctx) && utf8::is_utf8($sig);
        is $upgraded, $octets;
    }

    my $sig = $sk->sign('');
    undef $sk;
    ok $pk->verify($sig, '');
    for ('', substr($sig, 0, 1), substr($sig, 0, -1), "$sig\0") {
        ok !$pk->verify($_, ''), 'wrong signature length';
    }
    for ('', substr($raw, 0, -1), "$raw\0") {
        eval { Crypt::MLDSA::PublicKey->from_raw($set, $_) };
        like $@, qr/public key length/;
    }
}

{
    my $seed = 'a' x 32;
    my $alias = $seed;
    my %prefix;
    for my $set ($info->{parameter_sets}->@*) {
        my $sk = Crypt::MLDSA::PrivateKey->from_seed($set, $seed);
        ok $sk->export_seed eq $alias, "$set seed round trip";
        my $pk = $sk->public_key;
        ++$prefix{substr($pk->export_raw, 0, 32)};
        ok $pk->verify($sk->sign(0), '0'), 'numeric scalar';
    }
    ok $alias eq 'a' x 32 && $seed eq $alias, 'seed cleanup preserves shared Perl data';
    is scalar(keys %prefix), 3, 'parameter set separates seed derivation';
}

done_testing;
