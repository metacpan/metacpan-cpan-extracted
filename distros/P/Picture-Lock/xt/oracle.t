#!perl
use 5.010;
use strict;
use warnings;
use Test::More;

# tools/oracle/oracle.py works the key schedule, the header and the stored
# password out with tools that have nothing to do with this dist: python's
# hashlib for BLAKE2b, and the openssl command for Argon2id, ChaCha20 and
# Poly1305. Here every vector file that ships is put to it. tools/ is kept
# beside the source and is not in the tarball.

my $oracle = 'tools/oracle/oracle.py';
plan skip_all => "$oracle is not here" unless -f $oracle;

sub found {
    my ($tool) = @_;
    my ($where) = grep { -x "$_/$tool" } split /:/, $ENV{PATH} // '';
    return $where;
}
plan skip_all => 'python3 is not here' unless found('python3');
plan skip_all => 'openssl is not here' unless found('openssl');
plan skip_all => 'this openssl has no Argon2id (3.2 or later is needed)'
    unless `openssl list -kdf-algorithms 2>&1` =~ /ARGON2ID/i;

my $proved = `python3 "$oracle" selftest 2>&1`;
is($?, 0, 'the oracle proves its own pieces against the published vectors') or diag $proved;

for my $file ('t/data/oracle.txt', 't/data/keys.txt', 't/data/password.txt') {
    my $said = `python3 "$oracle" check "$file" 2>&1`;
    is($?, 0, "the oracle gives every line of $file") or diag $said;
    like($said, qr/\d/, 'and says how many it checked');
    note $said =~ /\A(.{0,400})/s;
}

done_testing;
