#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use Crypt::Symmetric::Primitives;

my $openssl = $ENV{OPENSSL} || 'openssl';
my $version = `$openssl version 2>&1` // '';
plan skip_all => 'OpenSSL 3.2 or later is not on the path'
    unless $version =~ /^OpenSSL (\d+)\.(\d+)/ && ($1 > 3 || ($1 == 3 && $2 >= 2));

sub theirs {
    my (%in) = @_;
    my @opt = ('hexpass:' . unpack('H*', $in{password}), 'hexsalt:' . unpack('H*', $in{salt}),
        "iter:$in{passes}", "memcost:$in{memory}", "lanes:$in{lanes}", 'threads:1');
    push @opt, 'hexsecret:' . unpack 'H*', $in{secret} if length $in{secret};
    push @opt, 'hexad:' . unpack 'H*', $in{data}       if length $in{data};
    my $out = `$openssl kdf -keylen $in{bytes} @{[ map { "-kdfopt $_" } @opt ]} ARGON2ID 2>&1`;
    $out =~ s/[:\s]//g;
    return lc $out;
}

my @bad;
for my $round (1 .. 60) {
    my $lanes = 1 + int rand 4;
    my %in = (
        password => Crypt::Symmetric::Primitives::random_bytes(int rand 80),
        salt     => Crypt::Symmetric::Primitives::random_bytes(8 + int rand 40),
        secret   => Crypt::Symmetric::Primitives::random_bytes(int rand 3 ? 0 : 1 + int rand 40),
        data     => Crypt::Symmetric::Primitives::random_bytes(int rand 3 ? 0 : 1 + int rand 40),
        lanes    => $lanes,
        memory   => 8 * $lanes + int rand 700,
        passes   => 1 + int rand 4,
        bytes    => 4 + int rand 140,
    );
    my $ours = unpack 'H*', Crypt::Symmetric::Primitives::argon2id(%in);
    next if $ours eq theirs(%in);
    push @bad, join ' ', map { "$_=" . ($in{$_} =~ /\A\d+\z/ ? $in{$_} : unpack 'H*', $in{$_}) } sort keys %in;
}
is_deeply(\@bad, [], '60 random small derivations agree with OpenSSL');

SKIP: {
    skip 'set SYMPRIM_HEAVY to derive once at 256 MiB and 3 passes', 1 unless $ENV{SYMPRIM_HEAVY};
    my %in = (password => 'the default cost', salt => 'sixteen byte salt', secret => '', data => '',
        memory => 262144, passes => 3, lanes => 1, bytes => 32);
    is(unpack('H*', Crypt::Symmetric::Primitives::argon2id(%in)), theirs(%in), 'a derivation at 256 MiB and 3 passes agrees with OpenSSL');
}

done_testing;
