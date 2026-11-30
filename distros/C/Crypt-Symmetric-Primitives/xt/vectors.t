#!perl
use 5.010;
use strict;
use warnings;
use Test::More;

# A vector file that a script in tools/ writes is written again here and held
# to the one that ships. tools/ is kept beside the source and is not in the
# tarball.

plan skip_all => 'tools/ is not here' unless -d 'tools';

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

# Two of the files name the OpenSSL that wrote them. That line changes with
# the OpenSSL on the path and is left out of the comparing.
sub but_who_wrote_it {
    my ($bytes) = @_;
    $bytes =~ s/^# [^\n]*\b[Ff]rom OpenSSL [^\n]*\n//m;
    return $bytes;
}

my $openssl = $ENV{OPENSSL} || 'openssl';
my $version = `$openssl version 2>&1` // '';
my ($major, $minor) = $version =~ /^OpenSSL (\d+)\.(\d+)/;
my ($python) = grep { -x } map { "$_/python3" } split /:/, $ENV{PATH} // '';

my @written = (
    [ 't/data/blake2b.txt', 'tools/blake2b-vectors.py', $python,
        $python ? '' : 'python3 is not on the path' ],
    [ 't/data/argon2id.txt', 'tools/argon2id-vectors.pl', $^X,
        defined $major && ($major > 3 || ($major == 3 && $minor >= 2)) ? '' : 'OpenSSL 3.2 or later is not on the path' ],
    [ 't/data/chacha20poly1305.txt', 'tools/chacha-vectors.pl', $^X,
        defined $major && $major >= 3 ? '' : 'OpenSSL 3 is not on the path' ],
);
for my $case (@written) {
    my ($kept, $script, $with, $missing) = @$case;
    SKIP: {
        skip "$script is not here", 2 unless -f $script;
        skip $missing, 2 if $missing;
        my $made = `"$with" "$script"`;
        is($?, 0, "$script runs");
        ok(but_who_wrote_it($made) eq but_who_wrote_it(slurp($kept)), "and writes $kept as it ships, byte for byte");
    }
}

done_testing;
