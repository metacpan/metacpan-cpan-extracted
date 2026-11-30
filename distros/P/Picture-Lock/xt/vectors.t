#!perl
use 5.010;
use strict;
use warnings;
use Test::More;
use File::Copy ();
use File::Temp ();

# A vector file that a script in tools/ writes is written again here and held
# to the one that ships, and the checks that go with a reference are run.
# tools/ is kept beside the source and is not in the tarball.

plan skip_all => 'tools/ is not here' unless -d 'tools';

my $dir = File::Temp::tempdir(CLEANUP => 1);

sub slurp {
    my ($path) = @_;
    open my $in, '<:raw', $path or die "cannot read $path: $!";
    local $/;
    my $bytes = <$in>;
    close $in;
    return $bytes // '';
}

sub run {
    my (@command) = @_;
    my $line = join ' ', map { qq{"$_"} } $^X, @command;
    my $said = `$line 2>&1`;
    return ($? == 0, $said);
}

my @written = (
    [ 't/data/lz4.txt',    'tools/lz4-vectors.pl',    sub { ('t/lz4-reference.pl', $_[0]) } ],
    [ 't/data/clicks.txt', 'tools/make-click-vectors.pl', sub { ($_[0], 't/picture-reference.pl') } ],
    [ 't/data/locked-v1.piclock', 'tools/make-container.pl', sub { ($_[0]) } ],
);
for my $case (@written) {
    my ($kept, $script, $arguments) = @$case;
    SKIP: {
        skip "$script is not here", 2 unless -f $script;
        (my $name = $kept) =~ s{.*/}{};
        my ($fine, $said) = run($script, $arguments->("$dir/$name"));
        ok($fine, "$script runs") or diag $said;
        ok(-f "$dir/$name" && slurp("$dir/$name") eq slurp($kept), "and writes $kept as it ships, byte for byte");
    }
}

for my $check ('tools/check-tolerance.pl', 'tools/check-places.pl') {
    SKIP: {
        skip "$check is not here", 1 unless -f $check;
        my ($fine, $said) = run($check, 't/picture-reference.pl');
        ok($fine, "$check holds t/picture-reference.pl to the rules") or diag $said;
    }
}

# The vectors of the key schedule and of the stored password are written by
# scripts that work every value with tools from outside this dist. Each looks
# for its reading beside itself, so script and reading are put side by side
# in a folder of their own, and what is written is held to what ships.
my $outside = (grep { -x "$_/python3" } split /:/, $ENV{PATH} // '')
    && `openssl list -kdf-algorithms 2>&1` =~ /ARGON2ID/i;

for my $case ([ 'tools/keys', 'make-key-vectors.pl', 't/keys-reference.pl', 't/data/keys.txt' ],
        [ 'tools/password', 'make-password-vectors.pl', 't/password-reference.pl', 't/data/password.txt' ]) {
    my ($tools, $script, $reading, $kept) = @$case;
    SKIP: {
        skip "$tools/$script is not here", 2 unless -f "$tools/$script";
        skip 'python3, or an openssl with Argon2id, is not here', 2 unless $outside;
        my $side = File::Temp::tempdir(CLEANUP => 1);
        for my $file (glob("$tools/*.pl"), $reading, 't/picture-reference.pl') {
            File::Copy::copy($file, $side) or die "cannot copy $file: $!";
        }
        my ($fine, $said) = run("$side/$script", "$side/written.txt");
        ok($fine, "$tools/$script runs") or diag $said;
        ok(-f "$side/written.txt" && slurp("$side/written.txt") eq slurp($kept), "and writes $kept as it ships, byte for byte");
    }
}

SKIP: {
    my $oracle = 'tools/oracle/oracle.py';
    skip "$oracle is not here", 2 unless -f $oracle;
    skip 'python3, or an openssl with Argon2id, is not here', 2 unless $outside;
    my $said = `python3 "$oracle" make "$dir/oracle.txt" 2>&1`;
    is($?, 0, "$oracle writes its vectors") or diag $said;
    ok(-f "$dir/oracle.txt" && slurp("$dir/oracle.txt") eq slurp('t/data/oracle.txt'), 'and writes t/data/oracle.txt as it ships, byte for byte');
}

done_testing;
